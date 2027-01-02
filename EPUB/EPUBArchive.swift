import Darwin
import Foundation
import zlib

/// Immutable ZIP index. Positional reads let panes share a file without sharing a seek cursor.
struct EPUBArchive: Sendable {
    private struct Entry {
        let offset: Int
        let compressedSize: Int
        let size: Int
        let crc: Int
        let method: Int
        let flags: Int
    }

    private let file: FileHandle
    private let directoryOffset: Int
    private let entries: [String: Entry]

    init(url: URL) throws {
        try Task.checkCancellation()
        let file = try FileHandle(forReadingFrom: url)
        let size = try Int(file.seekToEnd())
        guard size >= 22 else { throw EPUBBookError.invalidPackage }

        // A classic ZIP ends with a 22-byte directory record and up to 65535 bytes of comment.
        let start = max(0, size - 22 - Int(UInt16.max))
        let tail = try file.zipBytes(at: start, count: size - start)
        guard let end = stride(from: tail.count - 22, through: 0, by: -1).first(where: {
            tail.zip32($0) == 0x06054b50 && $0 + 22 + tail.zip16($0 + 20) == tail.count
        }) else { throw EPUBBookError.invalidPackage }
        let count = tail.zip16(end + 10)
        let length = tail.zip32(end + 12)
        let offset = tail.zip32(end + 16)
        guard tail.zip32(end + 4) == 0, tail.zip16(end + 8) == count,
              offset != Int(UInt32.max), length != Int(UInt32.max) else { throw EPUBBookError.unsupportedFormat }
        guard length <= 16 << 20 else { throw EPUBBookError.resourceTooLarge }
        guard count > 0, count * 46 <= length, offset + length == start + end else {
            throw EPUBBookError.invalidPackage
        }

        let directory = try file.zipBytes(at: offset, count: length)
        var entries: [String: Entry] = [:]
        entries.reserveCapacity(count)
        var cursor = 0
        for _ in 0..<count {
            try Task.checkCancellation()
            guard cursor + 46 <= length, directory.zip32(cursor) == 0x02014b50,
                  directory.zip16(cursor + 34) == 0 else { throw EPUBBookError.invalidPackage }
            let nameStart = cursor + 46
            let nameEnd = nameStart + directory.zip16(cursor + 28)
            let next = nameEnd + directory.zip16(cursor + 30) + directory.zip16(cursor + 32)
            guard next <= length,
                  let name = String(bytes: directory[nameStart..<nameEnd], encoding: .utf8),
                  Self.validPath(name) else { throw EPUBBookError.invalidPackage }
            let entry = Entry(
                offset: directory.zip32(cursor + 42),
                compressedSize: directory.zip32(cursor + 20),
                size: directory.zip32(cursor + 24),
                crc: directory.zip32(cursor + 16),
                method: directory.zip16(cursor + 10),
                flags: directory.zip16(cursor + 8)
            )
            // Encryption, strong encryption and masked headers are not supported by OCF.
            guard entry.flags & 0x2041 == 0 else { throw EPUBBookError.protectedContent }
            guard entry.method == 0 || entry.method == 8 else { throw EPUBBookError.unsupportedFormat }
            guard entry.offset + 30 + entry.compressedSize <= offset else { throw EPUBBookError.invalidPackage }
            if !name.hasSuffix("/") {
                guard entries.updateValue(entry, forKey: name) == nil else { throw EPUBBookError.invalidPackage }
            }
            cursor = next
        }
        guard cursor == length else { throw EPUBBookError.invalidPackage }
        self.file = file
        self.directoryOffset = offset
        self.entries = entries
    }

    func contains(_ path: String) -> Bool { entries[path] != nil }

    func data(at path: String, limit: Int) throws -> Data {
        try Task.checkCancellation()
        guard let index = entries.index(forKey: path) else { throw EPUBBookError.invalidPackage }
        let (path, entry) = entries[index]
        // Bound input work as well as output. A stream can contain arbitrarily many empty blocks.
        guard entry.size <= min(limit, 128 << 20), entry.compressedSize <= entry.size + (1 << 20) else {
            throw EPUBBookError.resourceTooLarge
        }
        let header = try file.zipBytes(at: entry.offset, count: 30 + path.utf8.count)
        let start = entry.offset + header.count + header.zip16(28)
        guard header.zip32(0) == 0x04034b50, header.zip16(6) == entry.flags,
              header.zip16(8) == entry.method, start + entry.compressedSize <= directoryOffset,
              header.zip16(26) == path.utf8.count, header.dropFirst(30).elementsEqual(path.utf8),
              entry.flags & 8 != 0 || header.zip32(14) == entry.crc else {
            throw EPUBBookError.invalidPackage
        }
        let data: Data
        if entry.method == 0 {
            guard entry.compressedSize == entry.size else { throw EPUBBookError.invalidPackage }
            data = try file.zipBytes(at: start, count: entry.size)
        } else {
            data = try inflateEntry(entry, at: start)
        }
        let crc = data.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)) }
        guard crc == entry.crc else { throw EPUBBookError.invalidPackage }
        return data
    }

    private func inflateEntry(_ entry: Entry, at start: Int) throws -> Data {
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw EPUBBookError.invalidPackage
        }
        defer { inflateEnd(&stream) }
        // The extra byte lets inflate consume a final end marker and detects an understated size.
        var data = Data(count: entry.size + 1)
        try data.withUnsafeMutableBytes { output in
            stream.next_out = output.bindMemory(to: Bytef.self).baseAddress
            stream.avail_out = uInt(output.count)
            var position = start
            let end = start + entry.compressedSize
            while position < end {
                var input = try file.zipBytes(at: position, count: min(65536, end - position))
                position += input.count
                let status = input.withUnsafeMutableBytes { bytes in
                    stream.next_in = bytes.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_in = uInt(bytes.count)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                if status == Z_STREAM_END, position == end, stream.avail_in == 0, stream.total_out == entry.size {
                    return
                }
                guard status == Z_OK, stream.avail_in == 0, stream.avail_out > 0 else { break }
            }
            throw EPUBBookError.invalidPackage
        }
        data.removeLast()
        return data
    }

    private static func validPath(_ name: String) -> Bool {
        let path = name.hasSuffix("/") ? name.dropLast() : name[...]
        return !path.utf8.contains(where: { $0 < 32 || $0 == 58 || $0 == 92 }) &&
            path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
                !$0.isEmpty && $0 != "." && $0 != ".."
            }
    }
}

private extension FileHandle {
    func zipBytes(at offset: Int, count: Int) throws -> Data {
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { bytes in
            var read = 0
            while read < count {
                try Task.checkCancellation()
                let result = pread(fileDescriptor, bytes.baseAddress! + read, count - read, off_t(offset + read))
                if result < 0 && errno == EINTR { continue }
                guard result > 0 else { throw EPUBBookError.invalidPackage }
                read += result
            }
        }
        return data
    }
}

private extension Data {
    func zip16(_ offset: Int) -> Int {
        withUnsafeBytes { Int(UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self))) }
    }

    func zip32(_ offset: Int) -> Int {
        withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
    }
}
