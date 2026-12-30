import Foundation
import CryptoKit
import Darwin

/// GitHub Releases based updater for direct-distributed Serein builds.
struct AppUpdateService: Sendable {
    static let defaultOwner = "Yalyenea"
    static let defaultRepo = "serein-pdf"
    static let dmgNamePrefix = "Serein-"
    static let dmgNameSuffix = ".dmg"

    struct ReleaseInfo: Equatable, Sendable {
        var tagName: String
        var version: String
        var assetName: String
        var assetID: Int
        var browserDownloadURL: URL
        var size: Int64?
        var digest: String?
        var body = ""
        var htmlURL: URL? = nil
    }

    enum CheckResult: Equatable, Sendable {
        case upToDate(ReleaseInfo)
        case updateAvailable(ReleaseInfo)
    }

    enum ServiceError: Error, LocalizedError, Equatable {
        case invalidResponse
        case httpStatus(Int)
        case noReleaseAsset
        case invalidVersion(String)
        case downloadFailed(String)
        case installFailed(String)
        case missingGitHubToken

        var errorDescription: String? {
            switch self {
            case .invalidResponse:
                L10n.text("GitHub returned an invalid response.", "GitHub 返回的响应无效。")
            case let .httpStatus(code):
                if code == 404 {
                    L10n.text("Release not found. For a private repo, set [updates] github_token in config.toml.", "未找到发布版本。私有仓库请在 config.toml 的 [updates] 下设置 github_token。")
                } else {
                    L10n.text("GitHub request failed (HTTP \(code)).", "GitHub 请求失败（HTTP \(code)）。")
                }
            case .noReleaseAsset:
                L10n.text("Latest release has no Serein-*.dmg asset.", "最新版本中没有 Serein-*.dmg 安装文件。")
            case let .invalidVersion(value):
                L10n.text("Invalid version string: \(value)", "版本号无效：\(value)")
            case let .downloadFailed(detail):
                L10n.text("Download failed: \(detail)", "下载失败：\(detail)")
            case let .installFailed(detail):
                L10n.text("Installation failed: \(detail)", "安装失败：\(detail)")
            case .missingGitHubToken:
                L10n.text("This repository is private. Add a GitHub token under [updates] github_token.", "此仓库为私有仓库。请在 [updates] github_token 中添加 GitHub 令牌。")
            }
        }
    }

    typealias ProgressHandler = @Sendable (Double) -> Void

    // Async download(for:) owns the download delegate callbacks. Observe its
    // task instead. Each delegate is used for one request on the session queue.
    private final class DownloadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let report: ProgressHandler
        private var observation: NSKeyValueObservation?

        init(_ report: @escaping ProgressHandler) { self.report = report }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            observation = task.progress.observe(\.fractionCompleted) { [weak task, report] _, _ in
                guard let task, task.countOfBytesExpectedToReceive > 0 else { return }
                report(min(1, Double(task.countOfBytesReceived) / Double(task.countOfBytesExpectedToReceive)))
            }
        }
    }

    struct HTTPClient: Sendable {
        var download: @Sendable (URLRequest, ProgressHandler?) async throws -> (URL, URLResponse) = { request, progress in
            try await URLSession.shared.download(for: request, delegate: progress.map(DownloadProgress.init))
        }
        var data: @Sendable (URLRequest) async throws -> (Data, URLResponse)

        static let urlSession = HTTPClient { request in
            try await URLSession.shared.data(for: request)
        }
    }

    var owner: String = AppUpdateService.defaultOwner
    var repo: String = AppUpdateService.defaultRepo
    var githubToken: String?
    var currentVersion: String
    var httpClient: HTTPClient = .urlSession

    init(
        currentVersion: String,
        githubToken: String? = nil,
        owner: String = AppUpdateService.defaultOwner,
        repo: String = AppUpdateService.defaultRepo,
        httpClient: HTTPClient = .urlSession
    ) {
        self.currentVersion = currentVersion
        self.githubToken = Self.normalizedToken(githubToken)
        self.owner = owner
        self.repo = repo
        self.httpClient = httpClient
    }

    static func bundleShortVersion(from bundle: Bundle = .main) -> String {
        bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    // MARK: - Check

    func checkForUpdate() async throws -> CheckResult {
        let release = try await fetchLatestRelease()
        let comparison = try Self.compareVersions(currentVersion, release.version)
        if comparison >= 0 {
            return .upToDate(release)
        }
        return .updateAvailable(release)
    }

    func fetchLatestRelease() async throws -> ReleaseInfo {
        let url = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest")!
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        applyAuth(to: &request)

        let (data, response) = try await httpClient.data(request)
        try throwIfHTTPError(response)
        return try Self.parseLatestRelease(data: data)
    }

    static func parseLatestRelease(data: Data) throws -> ReleaseInfo {
        guard
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let tagName = root["tag_name"] as? String
        else {
            throw ServiceError.invalidResponse
        }

        let version = normalizeVersion(tagName)
        guard version.isEmpty == false else {
            throw ServiceError.invalidVersion(tagName)
        }

        guard let assets = root["assets"] as? [[String: Any]] else {
            throw ServiceError.noReleaseAsset
        }

        let dmgAssets = assets.compactMap { asset -> (name: String, id: Int, url: URL, size: Int64?, digest: String?)? in
            guard
                let name = asset["name"] as? String,
                name.hasPrefix(dmgNamePrefix),
                name.hasSuffix(dmgNameSuffix),
                let id = asset["id"] as? Int,
                let urlString = asset["browser_download_url"] as? String,
                let url = URL(string: urlString)
            else {
                return nil
            }
            let size = (asset["size"] as? NSNumber)?.int64Value
            let digest = asset["digest"] as? String
            return (name, id, url, size, digest)
        }

        guard let chosen = dmgAssets.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedDescending }).first else {
            throw ServiceError.noReleaseAsset
        }

        return ReleaseInfo(
            tagName: tagName,
            version: version,
            assetName: chosen.name,
            assetID: chosen.id,
            browserDownloadURL: chosen.url,
            size: chosen.size,
            digest: chosen.digest,
            body: root["body"] as? String ?? "",
            htmlURL: (root["html_url"] as? String).flatMap(URL.init(string:))
        )
    }

    func releasePageURL(for release: ReleaseInfo) -> URL {
        if let htmlURL = release.htmlURL { return htmlURL }
        let base = URL(string: "https://github.com/\(owner)/\(repo)/releases/tag")!
        return base.appendingPathComponent(release.tagName)
    }

    // MARK: - Download

    func downloadRelease(
        _ release: ReleaseInfo,
        to directory: URL,
        progress: ProgressHandler? = nil
    ) async throws -> URL {
        let fileManager = FileManager.default
        guard release.assetName.hasPrefix(Self.dmgNamePrefix),
              release.assetName.hasSuffix(Self.dmgNameSuffix),
              release.assetName.contains("/") == false else {
            throw ServiceError.downloadFailed(L10n.text("invalid asset name", "安装文件名称无效"))
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(release.assetName, isDirectory: false)

        var request: URLRequest
        if githubToken != nil {
            // Private release assets require the API asset endpoint + Accept: octet-stream.
            let apiURL = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/assets/\(release.assetID)")!
            request = URLRequest(url: apiURL)
            request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
            request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
            applyAuth(to: &request)
        } else {
            request = URLRequest(url: release.browserDownloadURL)
            request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        }

        let (temporaryURL, response) = try await httpClient.download(request, progress)
        defer { try? fileManager.removeItem(at: temporaryURL) }
        try throwIfHTTPError(response)
        try Task.checkCancellation()
        try Self.validateDownload(at: temporaryURL, release: release)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: temporaryURL, to: destination)
        progress?(1)
        return destination
    }

    private static func validateDownload(at url: URL, release: ReleaseInfo) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let byteCount = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard byteCount > 0 else {
            throw ServiceError.downloadFailed(L10n.text("empty body", "下载内容为空"))
        }
        if let expectedSize = release.size, byteCount != expectedSize {
            throw ServiceError.downloadFailed(L10n.text("asset size does not match the release", "安装文件大小与发布版本不符"))
        }
        guard let digest = release.digest else { return }
        guard digest.hasPrefix("sha256:"), digest.count == 71 else {
            throw ServiceError.downloadFailed(L10n.text("unsupported asset digest", "不支持的安装文件摘要格式"))
        }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1_048_576), chunk.isEmpty == false {
            try Task.checkCancellation()
            hasher.update(data: chunk)
        }
        let actualDigest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard actualDigest == digest.dropFirst(7).lowercased() else {
            throw ServiceError.downloadFailed(L10n.text("asset checksum does not match the release", "安装文件校验值与发布版本不符"))
        }
    }

    // MARK: - Install

    /// Mounts the validated DMG and copies `Serein.app` beside the destination before quitting.
    /// Staging in-process avoids slow DMG work after exit, where macOS may reap subordinate processes,
    /// and surfaces permission or mount errors while the app can still show an alert.
    func stageApp(fromDMG dmgURL: URL, destinationAppURL: URL) throws -> URL {
        let fileManager = FileManager.default
        let parentURL = destinationAppURL.deletingLastPathComponent()
        guard destinationAppURL.pathExtension == "app",
              fileManager.isWritableFile(atPath: parentURL.path) else {
            throw ServiceError.installFailed(L10n.text(
                "Cannot update Serein at this location. Move Serein.app to Applications and try again.",
                "无法在此位置更新 Serein。请将 Serein.app 移至「应用程序」后重试。"
            ))
        }

        let mountURL = fileManager.temporaryDirectory
            .appendingPathComponent("SereinUpdateMount-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: mountURL, withIntermediateDirectories: true)
        var mounted = false
        defer {
            if mounted {
                _ = try? Self.runTool(
                    executable: "/usr/bin/hdiutil",
                    arguments: ["detach", mountURL.path, "-force"]
                )
            }
            try? fileManager.removeItem(at: mountURL)
        }

        // The DMG's size and SHA-256 digest were already verified by validateDownload.
        try Self.runTool(
            executable: "/usr/bin/hdiutil",
            arguments: ["attach", dmgURL.path, "-nobrowse", "-readonly", "-noverify", "-mountpoint", mountURL.path]
        )
        mounted = true

        guard let sourceAppURL = Self.locateAppBundle(in: mountURL) else {
            throw ServiceError.installFailed(L10n.text(
                "Serein.app was not found in the disk image.",
                "磁盘映像中未找到 Serein.app。"
            ))
        }

        let stagingURL = parentURL
            .appendingPathComponent(".SereinUpdateStaging-\(UUID().uuidString).app", isDirectory: true)
        var staged = false
        defer {
            if !staged {
                try? fileManager.removeItem(at: stagingURL)
            }
        }

        try Self.runTool(
            executable: "/usr/bin/ditto",
            arguments: [sourceAppURL.path, stagingURL.path]
        )
        _ = try? Self.runTool(
            executable: "/usr/bin/xattr",
            arguments: ["-dr", "com.apple.quarantine", stagingURL.path]
        )
        staged = true
        return stagingURL
    }

    /// Stages the new bundle before exit, then spawns a detached helper to swap and relaunch once this PID exits.
    func scheduleInstallAndRelaunch(
        dmgURL: URL,
        destinationAppURL: URL,
        currentPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        relaunchExecutable: String = "/usr/bin/open"
    ) throws -> URL {
        let fileManager = FileManager.default
        let stagingURL = try stageApp(fromDMG: dmgURL, destinationAppURL: destinationAppURL)
        let workDir = fileManager.temporaryDirectory
            .appendingPathComponent("SereinUpdate-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: workDir, withIntermediateDirectories: true)
        var launched = false
        defer {
            if launched == false {
                try? fileManager.removeItem(at: stagingURL)
                try? fileManager.removeItem(at: workDir)
            }
        }

        let backupURL = destinationAppURL.deletingLastPathComponent()
            .appendingPathComponent(".SereinUpdateBackup-\(UUID().uuidString).app", isDirectory: true)
        let scriptURL = workDir.appendingPathComponent("install-and-relaunch.sh", isDirectory: false)
        let logURL = workDir.appendingPathComponent("install.log", isDirectory: false)

        let script = """
        #!/bin/bash
        set -euo pipefail
        trap '' HUP TERM
        LOG=\(shellEscape(logURL.path))
        exec >>"$LOG" 2>&1
        echo "Serein updater starting $(date)"
        PID=\(currentPID)
        WAIT_STEPS=0
        while kill -0 "$PID" 2>/dev/null; do
          sleep 0.05
          WAIT_STEPS=$((WAIT_STEPS + 1))
          if [[ "$WAIT_STEPS" -ge 600 ]]; then
            echo "Timed out waiting for Serein (PID $PID) to exit"
            exit 1
          fi
        done

        DEST=\(shellEscape(destinationAppURL.path))
        STAGING=\(shellEscape(stagingURL.path))
        BACKUP=\(shellEscape(backupURL.path))
        cleanup() {
          rm -rf "$STAGING"
        }
        trap cleanup EXIT

        \(Self.installationReplacementScript)
        \(shellEscape(relaunchExecutable)) "$DEST"
        echo "Serein updater finished $(date)"
        rm -rf \(shellEscape(workDir.path))
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        try Self.spawnDetached(executable: "/bin/bash", arguments: [scriptURL.path])
        launched = true

        // Staging succeeded and the swap helper is running; clean up the downloaded DMG now.
        try? fileManager.removeItem(at: dmgURL)
        try? fileManager.removeItem(at: dmgURL.deletingLastPathComponent())
        return scriptURL
    }

    static let installationReplacementScript = """
    if [[ -d "$DEST" ]]; then
      /bin/mv "$DEST" "$BACKUP"
    fi
    if ! /bin/mv "$STAGING" "$DEST"; then
      if [[ -d "$BACKUP" ]]; then
        /bin/mv "$BACKUP" "$DEST"
      fi
      exit 1
    fi
    rm -rf "$BACKUP"
    """

    private static func locateAppBundle(in mountURL: URL) -> URL? {
        let fileManager = FileManager.default
        let direct = mountURL.appendingPathComponent("Serein.app", isDirectory: true)
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: direct.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return direct
        }
        guard let enumerator = fileManager.enumerator(
            at: mountURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        for case let candidate as URL in enumerator {
            if candidate.lastPathComponent == "Serein.app",
               (try? candidate.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                return candidate
            }
            if enumerator.level >= 3 {
                enumerator.skipDescendants()
            }
        }
        return nil
    }

    private static func runTool(executable: String, arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let errorPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorPipe
        try process.run()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let detail = String(data: errorData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let fallback = "\(URL(fileURLWithPath: executable).lastPathComponent) exited with status \(process.terminationStatus)"
            throw ServiceError.installFailed(detail.isEmpty ? fallback : detail)
        }
    }

    /// Launches a process in its own session and process group so loginwindow's app-exit cleanup
    /// (`quitOrKillSubordinateProcesses`) does not interrupt the post-exit bundle swap.
    private static func spawnDetached(executable: String, arguments: [String]) throws {
        var attr: posix_spawnattr_t?
        guard posix_spawnattr_init(&attr) == 0 else {
            throw ServiceError.installFailed("posix_spawnattr_init failed (\(errno))")
        }
        defer { posix_spawnattr_destroy(&attr) }

        let flags = Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT)
        guard posix_spawnattr_setflags(&attr, flags) == 0 else {
            throw ServiceError.installFailed("posix_spawnattr_setflags failed (\(errno))")
        }

        var fileActions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&fileActions) == 0 else {
            throw ServiceError.installFailed("posix_spawn_file_actions_init failed (\(errno))")
        }
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)

        let argv = ([executable] + arguments).map { strdup($0) }
        defer { argv.forEach { free($0) } }
        var cArgs: [UnsafeMutablePointer<CChar>?] = argv + [nil]

        let envStrings = ProcessInfo.processInfo.environment.map { "\($0.key)=\($0.value)" }
        let envp = envStrings.map { strdup($0) }
        defer { envp.forEach { free($0) } }
        var cEnv: [UnsafeMutablePointer<CChar>?] = envp + [nil]

        var childPID: pid_t = 0
        let status = posix_spawn(&childPID, executable, &fileActions, &attr, &cArgs, &cEnv)
        guard status == 0 else {
            throw ServiceError.installFailed("posix_spawn failed (\(status))")
        }
    }

    // MARK: - Version helpers

    static func normalizeVersion(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.lowercased().hasPrefix("v") {
            value = String(value.dropFirst())
        }
        // Strip pre-release / build metadata for ordering of stable tags.
        if let dash = value.firstIndex(of: "-") {
            value = String(value[..<dash])
        }
        if let plus = value.firstIndex(of: "+") {
            value = String(value[..<plus])
        }
        return value
    }

    /// Returns -1 if lhs < rhs, 0 if equal, 1 if lhs > rhs.
    static func compareVersions(_ lhs: String, _ rhs: String) throws -> Int {
        let left = normalizeVersion(lhs)
        let right = normalizeVersion(rhs)
        let leftParts = try versionComponents(left)
        let rightParts = try versionComponents(right)
        let count = max(leftParts.count, rightParts.count)
        for index in 0..<count {
            let l = index < leftParts.count ? leftParts[index] : 0
            let r = index < rightParts.count ? rightParts[index] : 0
            if l < r { return -1 }
            if l > r { return 1 }
        }
        return 0
    }

    // MARK: - Private

    private static func versionComponents(_ version: String) throws -> [Int] {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.isEmpty == false else {
            throw ServiceError.invalidVersion(version)
        }
        return try parts.map { part in
            guard let value = Int(part), value >= 0 else {
                throw ServiceError.invalidVersion(version)
            }
            return value
        }
    }

    private static func normalizedToken(_ token: String?) -> String? {
        guard let token else { return nil }
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func applyAuth(to request: inout URLRequest) {
        if let githubToken {
            request.setValue("Bearer \(githubToken)", forHTTPHeaderField: "Authorization")
        }
    }

    private func throwIfHTTPError(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            throw ServiceError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 404, githubToken == nil {
                throw ServiceError.missingGitHubToken
            }
            throw ServiceError.httpStatus(http.statusCode)
        }
    }

    private func shellEscape(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
