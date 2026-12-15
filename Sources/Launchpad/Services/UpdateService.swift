import AppKit
import Foundation

struct GitHubRelease: Decodable, Equatable, Sendable {
    struct Asset: Decodable, Equatable, Sendable {
        let name: String
        let browserDownloadURL: URL
        let size: Int

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
            case size
        }
    }

    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: URL
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case assets
    }

    var cleanVersion: String {
        tagName.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
    }

    var preferredAsset: Asset? {
        if let dmg = assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") }) {
            return dmg
        }
        if let zip = assets.first(where: { $0.name.lowercased().hasSuffix(".zip") }) {
            return zip
        }
        return nil
    }
}

enum UpdateStatus: Equatable {
    case idle
    case checking
    case upToDate
    case available(GitHubRelease)
    case downloading(progress: Double)
    case installing
    case failed(String)
}

@MainActor
final class UpdateService: ObservableObject {
    @Published private(set) var status: UpdateStatus = .idle
    @Published private(set) var availableRelease: GitHubRelease? = nil
    @Published private(set) var lastCheckedAt: Date? = nil

    let githubRepo: String
    let currentVersion: String

    private var periodicTimer: Timer?
    private var downloadDelegate: DownloadProgressDelegate?

    init() {
        self.githubRepo = (Bundle.main.infoDictionary?["GitHubRepo"] as? String) ?? "sangikousenuser/mac-launchpad"
        self.currentVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    func configureAutoCheck(enabled: Bool) {
        periodicTimer?.invalidate()
        periodicTimer = nil

        guard enabled else { return }

        // Quiet startup check after 3 seconds
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await self?.checkForUpdates(userInitiated: false)
        }

        // Re-check every 6 hours while running in the background
        periodicTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.checkForUpdates(userInitiated: false)
            }
        }
    }

    func checkForUpdates(userInitiated: Bool) async {
        if case .downloading = status { return }
        if case .installing = status { return }

        status = .checking
        let apiURLString = "https://api.github.com/repos/\(githubRepo)/releases/latest"
        guard let url = URL(string: apiURLString) else {
            status = .failed("リポジトリ URL が無効です")
            return
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MacLaunchpad/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                status = userInitiated ? .failed("通信エラーが発生しました") : .idle
                return
            }

            if http.statusCode == 404 {
                lastCheckedAt = Date()
                availableRelease = nil
                status = userInitiated ? .upToDate : .idle
                return
            }

            guard (200...299).contains(http.statusCode) else {
                status = userInitiated ? .failed("GitHub API エラー (HTTP \(http.statusCode))") : .idle
                return
            }

            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            lastCheckedAt = Date()

            if Self.isVersion(release.cleanVersion, newerThan: currentVersion) {
                availableRelease = release
                status = .available(release)
            } else {
                availableRelease = nil
                status = .upToDate
            }
        } catch {
            status = userInitiated ? .failed("確認に失敗しました: \(error.localizedDescription)") : .idle
        }
    }

    func downloadAndInstallUpdate() {
        guard let release = availableRelease else { return }
        guard let asset = release.preferredAsset else {
            NSWorkspace.shared.open(release.htmlURL)
            return
        }

        status = .downloading(progress: 0.0)

        Task { @MainActor in
            do {
                let downloadedURL = try await downloadAsset(asset)
                status = .installing

                let targetAppURL = Bundle.main.bundleURL
                guard targetAppURL.pathExtension.lowercased() == "app" else {
                    // Running via `swift run` during development — just open the DMG/ZIP in Finder
                    NSWorkspace.shared.open(downloadedURL)
                    status = .available(release)
                    return
                }

                let stagedAppURL = try await extractAppBundle(from: downloadedURL, assetName: asset.name)
                try launchReplacementHelperAndQuit(stagedApp: stagedAppURL, targetApp: targetAppURL, fallbackDMG: downloadedURL)
            } catch {
                status = .failed("更新に失敗しました: \(error.localizedDescription)")
            }
        }
    }

    func openReleasePage() {
        if let release = availableRelease {
            NSWorkspace.shared.open(release.htmlURL)
        } else if let url = URL(string: "https://github.com/\(githubRepo)/releases") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Download & Extraction

    private func downloadAsset(_ asset: GitHubRelease.Asset) async throws -> URL {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacLaunchpadUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let destURL = tempDir.appendingPathComponent(asset.name)

        return try await withCheckedThrowingContinuation { continuation in
            let delegate = DownloadProgressDelegate(
                destinationURL: destURL,
                onProgress: { [weak self] fraction in
                    Task { @MainActor [weak self] in
                        self?.status = .downloading(progress: fraction)
                    }
                },
                onComplete: { [weak self] result in
                    Task { @MainActor [weak self] in
                        self?.downloadDelegate = nil
                    }
                    continuation.resume(with: result)
                }
            )
            self.downloadDelegate = delegate

            let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
            var request = URLRequest(url: asset.browserDownloadURL)
            request.setValue("MacLaunchpad/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            let task = session.downloadTask(with: request)
            task.resume()
        }
    }

    private nonisolated func extractAppBundle(from archiveURL: URL, assetName: String) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let workDir = archiveURL.deletingLastPathComponent()
            let stagingDir = workDir.appendingPathComponent("staged", isDirectory: true)
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

            if assetName.lowercased().hasSuffix(".dmg") {
                let mountPoint = workDir.appendingPathComponent("mnt", isDirectory: true)
                try fm.createDirectory(at: mountPoint, withIntermediateDirectories: true)

                try Self.runProcess(
                    "/usr/bin/hdiutil",
                    arguments: ["attach", archiveURL.path, "-nobrowse", "-readonly", "-quiet", "-mountpoint", mountPoint.path]
                )
                defer {
                    _ = try? Self.runProcess("/usr/bin/hdiutil", arguments: ["detach", mountPoint.path, "-force", "-quiet"])
                }

                guard let appSource = try fm.contentsOfDirectory(at: mountPoint, includingPropertiesForKeys: nil)
                    .first(where: { $0.pathExtension.lowercased() == "app" }) else {
                    throw UpdateError.appBundleNotFound
                }

                let stagedApp = stagingDir.appendingPathComponent(appSource.lastPathComponent)
                try Self.runProcess("/usr/bin/ditto", arguments: [appSource.path, stagedApp.path])
                return stagedApp
            } else {
                try Self.runProcess("/usr/bin/ditto", arguments: ["-xk", archiveURL.path, stagingDir.path])
                guard let stagedApp = try fm.contentsOfDirectory(at: stagingDir, includingPropertiesForKeys: nil)
                    .first(where: { $0.pathExtension.lowercased() == "app" }) else {
                    throw UpdateError.appBundleNotFound
                }
                return stagedApp
            }
        }.value
    }

    private func launchReplacementHelperAndQuit(stagedApp: URL, targetApp: URL, fallbackDMG: URL) throws {
        let fm = FileManager.default
        let parentDir = targetApp.deletingLastPathComponent()

        // If target directory is not writable (e.g. root-owned folder), open the DMG so user can drag-install cleanly
        guard fm.isWritableFile(atPath: parentDir.path) else {
            NSWorkspace.shared.open(fallbackDMG)
            status = .idle
            return
        }

        let pid = ProcessInfo.processInfo.processIdentifier
        let scriptURL = stagedApp.deletingLastPathComponent().appendingPathComponent("apply_update.sh")
        let workDir = stagedApp.deletingLastPathComponent().deletingLastPathComponent()

        let script = """
        #!/bin/bash
        set -e
        TARGET_PID="\(pid)"
        STAGED_APP="\(stagedApp.path.replacingOccurrences(of: "\"", with: "\\\""))"
        TARGET_APP="\(targetApp.path.replacingOccurrences(of: "\"", with: "\\\""))"
        WORK_DIR="\(workDir.path.replacingOccurrences(of: "\"", with: "\\\""))"

        # Wait for current Launchpad process to exit cleanly
        for _ in $(seq 1 50); do
            if ! kill -0 "$TARGET_PID" 2>/dev/null; then
                break
            fi
            sleep 0.2
        done

        BACKUP_APP="${TARGET_APP}.backup"
        rm -rf "$BACKUP_APP"
        if [ -d "$TARGET_APP" ]; then
            mv "$TARGET_APP" "$BACKUP_APP"
        fi

        if mv "$STAGED_APP" "$TARGET_APP"; then
            rm -rf "$BACKUP_APP"
        else
            # Restore backup on failure
            if [ -d "$BACKUP_APP" ]; then
                mv "$BACKUP_APP" "$TARGET_APP"
            fi
            exit 1
        fi

        open -n "$TARGET_APP"
        rm -rf "$WORK_DIR"
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [scriptURL.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()

        NSApp.terminate(nil)
    }

    private nonisolated static func runProcess(_ path: String, arguments: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            throw UpdateError.commandFailed(path, proc.terminationStatus)
        }
    }

    // MARK: - Semver Comparison

    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let cParts = candidate.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let curParts = current.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let maxLen = max(cParts.count, curParts.count)
        for i in 0..<maxLen {
            let lhs = i < cParts.count ? cParts[i] : 0
            let rhs = i < curParts.count ? curParts[i] : 0
            if lhs != rhs {
                return lhs > rhs
            }
        }
        return false
    }
}

private enum UpdateError: LocalizedError {
    case appBundleNotFound
    case commandFailed(String, Int32)

    var errorDescription: String? {
        switch self {
        case .appBundleNotFound:
            return "ダウンロードしたパッケージ内に Launchpad.app が見つかりませんでした"
        case .commandFailed(let cmd, let code):
            return "\(cmd) の実行に失敗しました (終了コード: \(code))"
        }
    }
}

private final class DownloadProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destinationURL: URL
    private let onProgress: @Sendable (Double) -> Void
    private let onComplete: @Sendable (Result<URL, Error>) -> Void
    private var finished = false

    init(
        destinationURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void,
        onComplete: @escaping @Sendable (Result<URL, Error>) -> Void
    ) {
        self.destinationURL = destinationURL
        self.onProgress = onProgress
        self.onComplete = onComplete
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesExpectedToWrite > 0 {
            let progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            onProgress(min(1.0, max(0.0, progress)))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard !finished else { return }
        finished = true
        do {
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.moveItem(at: location, to: destinationURL)
            onComplete(.success(destinationURL))
        } catch {
            onComplete(.failure(error))
        }
        session.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, !finished else { return }
        finished = true
        onComplete(.failure(error))
        session.finishTasksAndInvalidate()
    }
}
