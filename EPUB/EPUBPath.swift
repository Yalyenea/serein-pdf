import Foundation

public struct EPUBTarget: Hashable, Sendable {
    public let path: String
    public let fragment: String?

    public init(path: String, fragment: String? = nil) {
        self.path = path
        self.fragment = fragment
    }

    // Resolve inside the archive only. URL.standardized would silently clamp ".." at the root.
    static func resolve(_ href: String, relativeTo file: String) -> EPUBTarget? {
        guard href.utf8.count <= UInt16.max else { return nil }
        let ref = href.trimmingCharacters(in: .whitespacesAndNewlines)
        let resource = ref.prefix { $0 != "#" }
        var fragment: String?
        if resource.endIndex != ref.endIndex {
            let encoded = ref[ref.index(after: resource.endIndex)...]
            guard let decoded = encoded.removingPercentEncoding else { return nil }
            if !decoded.isEmpty { fragment = decoded }
        }

        let path = resource.prefix { $0 != "?" }
        if path.isEmpty {
            guard !file.isEmpty else { return nil }
            return EPUBTarget(path: file, fragment: fragment)
        }
        var parts = Array(file.split(separator: "/").dropLast())
        for segment in path.split(separator: "/", omittingEmptySubsequences: false) {
            guard !segment.isEmpty, let name = segment.removingPercentEncoding,
                  !name.utf8.contains(where: {
                      $0 < 32 || $0 == UInt8(ascii: "/") || $0 == UInt8(ascii: ":") || $0 == UInt8(ascii: "\\")
                  }) else { return nil }
            switch name {
            case ".": continue
            case "..":
                guard parts.popLast() != nil else { return nil }
            default: parts.append(name[...])
            }
        }
        guard !parts.isEmpty else { return nil }
        return EPUBTarget(path: parts.joined(separator: "/"), fragment: fragment)
    }
}
