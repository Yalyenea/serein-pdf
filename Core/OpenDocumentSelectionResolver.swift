import Foundation
import UniformTypeIdentifiers

enum OpenDocumentSelectionResolverError: Error, LocalizedError, Equatable {
    case noDocumentsFound
    case unreadableFolder(URL)

    var errorDescription: String? {
        switch self {
        case .noDocumentsFound:
            return L10n.text("No PDF or EPUB files found in the selection.", "所选文件或文件夹中未找到 PDF 或 EPUB 文件。")
        case let .unreadableFolder(url):
            return L10n.text("Unable to read folder at \(url.path)", "无法读取文件夹：\(url.path)")
        }
    }
}

struct OpenDocumentSelectionResolver {
    private let fileManager: FileManager

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    func resolve(_ selectedURLs: [URL]) throws -> [URL] {
        var resolvedURLs: [URL] = []
        var seenPaths: Set<String> = []

        for selectedURL in selectedURLs {
            let expandedURLs = try expand(selectedURL)
            for url in expandedURLs {
                let normalizedPath = normalizePath(url)
                guard seenPaths.insert(normalizedPath).inserted else { continue }
                resolvedURLs.append(url)
            }
        }

        guard resolvedURLs.isEmpty == false else {
            throw OpenDocumentSelectionResolverError.noDocumentsFound
        }

        return resolvedURLs
    }

    private func expand(_ selectedURL: URL) throws -> [URL] {
        let resourceValues = try selectedURL.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .contentTypeKey])
        if resourceValues.isDirectory == true {
            return try documentURLs(in: selectedURL)
        }
        guard resourceValues.isRegularFile == true else { return [] }
        return isSupported(selectedURL, resourceValues: resourceValues) ? [selectedURL] : []
    }

    private func documentURLs(in directoryURL: URL) throws -> [URL] {
        let resourceKeys: Set<URLResourceKey> = [.isRegularFileKey, .contentTypeKey]
        guard let enumerator = fileManager.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            throw OpenDocumentSelectionResolverError.unreadableFolder(directoryURL)
        }

        var urls: [URL] = []
        for case let url as URL in enumerator {
            let resourceValues = try url.resourceValues(forKeys: resourceKeys)
            guard resourceValues.isRegularFile == true else { continue }
            guard isSupported(url, resourceValues: resourceValues) else { continue }
            urls.append(url)
        }

        return urls.sorted { lhs, rhs in
            lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
        }
    }

    private func isSupported(_ url: URL, resourceValues: URLResourceValues) -> Bool {
        DocumentKind(supportedURL: url) != nil || resourceValues.contentType?.conforms(to: .pdf) == true
    }

    private func normalizePath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
