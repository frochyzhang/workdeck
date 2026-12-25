import Foundation
import AppKit
import CryptoKit

struct GitHubReleaseInfo: Identifiable, Equatable {
    var id: String { tagName }
    let tagName: String
    let version: String
    let title: String
    let body: String
    let htmlURL: URL
    let publishedAt: String
    let assetName: String
    let downloadURL: URL
    let assetSize: Int64
    let expectedSHA256: String?
    let sha256AssetURL: URL?
}

enum UpdatePhase: Equatable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case available(GitHubReleaseInfo)
    case downloading(GitHubReleaseInfo, progress: Double, received: Int64, total: Int64)
    case verifying(GitHubReleaseInfo)
    case installing(GitHubReleaseInfo)
    case failed(String)

    var availableRelease: GitHubReleaseInfo? {
        switch self {
        case .available(let info),
             .downloading(let info, _, _, _),
             .verifying(let info),
             .installing(let info):
            return info
        default:
            return nil
        }
    }

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .verifying, .installing:
            return true
        default:
            return false
        }
    }
}

private struct GHReleaseDTO: Decodable {
    struct AssetDTO: Decodable {
        let name: String
        let size: Int64
        let browser_download_url: String
        let digest: String?
    }

    let tag_name: String
    let name: String?
    let body: String?
    let html_url: String
    let published_at: String?
    let draft: Bool?
    let prerelease: Bool?
    let assets: [AssetDTO]
}

private final class DownloadProgressBridge: NSObject, URLSessionDownloadDelegate {
    var onProgress: ((Int64, Int64) -> Void)?
    var onComplete: ((Result<URL, Error>) -> Void)?
    private var completed = false

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        onProgress?(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // Move immediately to a stable temp file before URLSession deletes `location`
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkDeckUpdate_\(UUID().uuidString).zip")
        do {
            if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw NSError(domain: "WorkDeckUpdater", code: http.statusCode, userInfo: [
                    NSLocalizedDescriptionKey: "下载失败 (HTTP \(http.statusCode))"
                ])
            }
            try FileManager.default.moveItem(at: location, to: dest)
            completed = true
            onComplete?(.success(dest))
        } catch {
            completed = true
            onComplete?(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error, !completed {
            completed = true
            onComplete?(.failure(error))
        }
    }
}

@MainActor
final class UpdateManager: ObservableObject {
    static let githubOwner = "frochyzhang"
    static let githubRepo = "workdeck"
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(githubOwner)/\(githubRepo)/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/\(githubOwner)/\(githubRepo)/releases")!

    @Published var phase: UpdatePhase = .idle
    @Published var showUpdateSheet: Bool = false
    @Published var lastCheckedAt: Date?

    private var activeSession: URLSession?
    private var activeTask: URLSessionDownloadTask?
    private var activeBridge: DownloadProgressBridge?

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    var currentBuild: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1"
    }

    var hasUpdateAvailable: Bool {
        phase.availableRelease != nil
    }

    init() {
        // Silent background check shortly after launch
        Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            await checkForUpdates(userInitiated: false)
        }
    }

    func checkForUpdates(userInitiated: Bool) async {
        guard !phase.isBusy else {
            if userInitiated { showUpdateSheet = true }
            return
        }
        phase = .checking
        if userInitiated { showUpdateSheet = true }

        var req = URLRequest(url: Self.latestReleaseAPI)
        req.timeoutInterval = 15
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("WorkDeck/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 404 {
                    lastCheckedAt = Date()
                    if userInitiated {
                        phase = .upToDate(checkedAt: Date())
                    } else {
                        phase = .idle
                    }
                    return
                }
                guard (200...299).contains(http.statusCode) else {
                    throw NSError(domain: "WorkDeckUpdater", code: http.statusCode, userInfo: [
                        NSLocalizedDescriptionKey: "GitHub API 返回状态码 \(http.statusCode)"
                    ])
                }
            }

            let dto = try JSONDecoder().decode(GHReleaseDTO.self, from: data)
            let remoteVersion = Self.normalizeVersion(dto.tag_name)
            lastCheckedAt = Date()

            // Find the WorkDeck .zip asset
            guard let zipAsset = dto.assets.first(where: {
                let lower = $0.name.lowercased()
                return lower.hasSuffix(".zip") && (lower.contains("workdeck") || lower.contains("macos"))
            }) ?? dto.assets.first(where: { $0.name.lowercased().hasSuffix(".zip") }),
                  let downloadURL = URL(string: zipAsset.browser_download_url),
                  let htmlURL = URL(string: dto.html_url) else {
                if Self.compareVersions(remoteVersion, currentVersion) == .orderedDescending {
                    phase = .failed("发现新版本 \(dto.tag_name)，但该 Release 中未附带 .zip 安装包")
                } else {
                    phase = .upToDate(checkedAt: Date())
                }
                return
            }

            // Extract SHA-256 from GitHub's asset `digest` ("sha256:...") or companion .sha256 asset
            var expectedSHA: String?
            if let digest = zipAsset.digest, digest.lowercased().hasPrefix("sha256:") {
                expectedSHA = String(digest.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
            let shaAssetURL = dto.assets.first(where: {
                let lower = $0.name.lowercased()
                return lower == "\(zipAsset.name.lowercased()).sha256" || lower == "sha256sums.txt"
            }).flatMap { URL(string: $0.browser_download_url) }

            let info = GitHubReleaseInfo(
                tagName: dto.tag_name,
                version: remoteVersion,
                title: (dto.name?.isEmpty == false ? dto.name! : dto.tag_name),
                body: (dto.body?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                       ? dto.body!.trimmingCharacters(in: .whitespacesAndNewlines)
                       : "本次发布未填写详细更新日志。"),
                htmlURL: htmlURL,
                publishedAt: Self.formatISODate(dto.published_at),
                assetName: zipAsset.name,
                downloadURL: downloadURL,
                assetSize: zipAsset.size,
                expectedSHA256: expectedSHA,
                sha256AssetURL: shaAssetURL
            )

            if Self.compareVersions(remoteVersion, currentVersion) == .orderedDescending {
                phase = .available(info)
            } else {
                phase = .upToDate(checkedAt: Date())
            }
        } catch {
            if userInitiated {
                phase = .failed("检查更新失败：\(error.localizedDescription)")
            } else {
                phase = .idle
            }
        }
    }

    func cancelDownload() {
        activeTask?.cancel()
        activeTask = nil
        activeSession?.invalidateAndCancel()
        activeSession = nil
        activeBridge = nil
        if let info = phase.availableRelease {
            phase = .available(info)
        } else {
            phase = .idle
        }
    }

    func downloadAndInstall(release: GitHubReleaseInfo, tunnelManager: TunnelManager) {
        guard case .available = phase else { return }
        phase = .downloading(release, progress: 0, received: 0, total: release.assetSize)

        let bridge = DownloadProgressBridge()
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        let session = URLSession(configuration: config, delegate: bridge, delegateQueue: nil)

        self.activeBridge = bridge
        self.activeSession = session

        bridge.onProgress = { [weak self] received, total in
            let effectiveTotal = total > 0 ? total : release.assetSize
            let pct = effectiveTotal > 0 ? min(1.0, Double(received) / Double(effectiveTotal)) : 0
            Task { @MainActor [weak self] in
                guard let self else { return }
                if case .downloading = self.phase {
                    self.phase = .downloading(release, progress: pct, received: received, total: effectiveTotal)
                }
            }
        }

        bridge.onComplete = { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.activeTask = nil
                self.activeSession?.finishTasksAndInvalidate()
                self.activeSession = nil
                self.activeBridge = nil

                switch result {
                case .failure(let err):
                    if (err as NSError).code == NSURLErrorCancelled {
                        self.phase = .available(release)
                    } else {
                        self.phase = .failed("下载更新包失败：\(err.localizedDescription)")
                    }
                case .success(let zipURL):
                    await self.verifyExtractAndReplace(zipURL: zipURL, release: release, tunnelManager: tunnelManager)
                }
            }
        }

        var req = URLRequest(url: release.downloadURL)
        req.setValue("WorkDeck/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: req)
        self.activeTask = task
        task.resume()
    }

    private func verifyExtractAndReplace(zipURL: URL, release: GitHubReleaseInfo, tunnelManager: TunnelManager) async {
        phase = .verifying(release)
        defer { try? FileManager.default.removeItem(at: zipURL) }

        do {
            // 1. Resolve expected SHA-256 (from GitHub digest or companion .sha256 file)
            var expectedHash = release.expectedSHA256
            if expectedHash == nil, let shaURL = release.sha256AssetURL {
                var req = URLRequest(url: shaURL)
                req.timeoutInterval = 15
                req.setValue("WorkDeck/\(currentVersion)", forHTTPHeaderField: "User-Agent")
                if let (shaData, resp) = try? await URLSession.shared.data(for: req),
                   let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                   let text = String(data: shaData, encoding: .utf8) {
                    expectedHash = Self.extractSHA256(from: text, assetName: release.assetName)
                }
            }

            if let expectedHash, !expectedHash.isEmpty {
                let actualHash = try await Task.detached(priority: .userInitiated) {
                    try Self.computeSHA256(fileURL: zipURL)
                }.value
                guard actualHash.lowercased() == expectedHash.lowercased() else {
                    phase = .failed("安装包 SHA-256 校验失败（可能下载不完整或文件被篡改）")
                    return
                }
            }

            // 2. Extract using macOS `ditto -x -k` (preserves symlinks, permissions & signature)
            phase = .installing(release)
            let stagingDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("WorkDeckStaging_\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

            let extractOK = try await Task.detached(priority: .userInitiated) { () -> Bool in
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                proc.arguments = ["-x", "-k", zipURL.path, stagingDir.path]
                proc.standardOutput = Pipe()
                proc.standardError = Pipe()
                try proc.run()
                proc.waitUntilExit()
                return proc.terminationStatus == 0
            }.value

            guard extractOK else {
                try? FileManager.default.removeItem(at: stagingDir)
                phase = .failed("解压更新包失败，请重试或前往 GitHub 手动下载")
                return
            }

            // Locate extracted WorkDeck.app
            let extractedApp = try Self.findExtractedApp(in: stagingDir)
            let executablePath = extractedApp.appendingPathComponent("Contents/MacOS/WorkDeck").path
            guard FileManager.default.isExecutableFile(atPath: executablePath) else {
                try? FileManager.default.removeItem(at: stagingDir)
                phase = .failed("解压后的安装包缺少可执行文件 WorkDeck")
                return
            }

            // 3. Determine destination .app path (prefer current running bundle if it's an .app, else /Applications/WorkDeck.app)
            let targetAppPath: String
            if Bundle.main.bundlePath.hasSuffix(".app") {
                targetAppPath = Bundle.main.bundlePath
            } else {
                targetAppPath = "/Applications/WorkDeck.app"
            }

            let targetParent = (targetAppPath as NSString).deletingLastPathComponent
            guard FileManager.default.isWritableFile(atPath: targetParent) else {
                try? FileManager.default.removeItem(at: stagingDir)
                phase = .failed("当前用户没有写入 \(targetParent) 的权限，请手动下载安装")
                return
            }

            // 4. Gracefully disconnect all active sshuttle tunnels so macOS pf rules are restored cleanly!
            tunnelManager.disconnectAllAndWait()

            // 5. Spawn detached shell script to swap .app atomically (with backup rollback) and relaunch
            let currentPID = ProcessInfo.processInfo.processIdentifier
            let scriptURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("workdeck_apply_update_\(UUID().uuidString).sh")
            let backupPath = "\(targetAppPath).backup_\(currentPID)"

            let updaterScript = """
            #!/bin/sh
            set -e
            PID=\(currentPID)
            TARGET=\(Self.shellQuote(targetAppPath))
            NEW_APP=\(Self.shellQuote(extractedApp.path))
            BACKUP=\(Self.shellQuote(backupPath))
            STAGING=\(Self.shellQuote(stagingDir.path))
            SELF_SCRIPT=\(Self.shellQuote(scriptURL.path))

            # Wait up to 10s for old WorkDeck to exit cleanly
            i=0
            while /bin/kill -0 "$PID" 2>/dev/null && [ "$i" -lt 100 ]; do
                /bin/sleep 0.1
                i=$((i + 1))
            done

            # Atomic swap with automatic rollback on failure
            if [ -d "$TARGET" ]; then
                /bin/mv "$TARGET" "$BACKUP"
            fi

            if /bin/mv "$NEW_APP" "$TARGET"; then
                /usr/bin/xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
                /bin/rm -rf "$BACKUP" "$STAGING" "$SELF_SCRIPT"
                /usr/bin/open "$TARGET"
            else
                if [ -d "$BACKUP" ]; then
                    /bin/mv "$BACKUP" "$TARGET"
                fi
                /bin/rm -rf "$STAGING" "$SELF_SCRIPT"
                exit 1
            fi
            """

            try updaterScript.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            let launcher = Process()
            launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
            launcher.arguments = ["-c", "/usr/bin/nohup \(Self.shellQuote(scriptURL.path)) >/dev/null 2>&1 &"]
            try launcher.run()
            launcher.waitUntilExit()

            // Quit current app so the updater script completes the swap & relaunch
            NSApp.terminate(nil)
        } catch {
            phase = .failed("安装更新失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Utilities

    static func normalizeVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("v") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = lhs.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let b = rhs.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av < bv { return .orderedAscending }
            if av > bv { return .orderedDescending }
        }
        return .orderedSame
    }

    nonisolated private static func computeSHA256(fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = handle.readData(ofLength: 1024 * 1024)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func extractSHA256(from text: String, assetName: String) -> String? {
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let parts = line.split(whereSeparator: { $0.isWhitespace })
            guard let first = parts.first, first.count == 64,
                  first.allSatisfy({ $0.isHexDigit }) else { continue }
            if parts.count == 1 || line.contains(assetName) {
                return String(first).lowercased()
            }
        }
        return nil
    }

    private static func findExtractedApp(in directory: URL) throws -> URL {
        let direct = directory.appendingPathComponent("WorkDeck.app")
        if FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }
        if let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator {
                if url.pathExtension == "app" {
                    return url
                }
            }
        }
        throw NSError(domain: "WorkDeckUpdater", code: 404, userInfo: [
            NSLocalizedDescriptionKey: "压缩包中未找到 .app 应用包"
        ])
    }

    private static func formatISODate(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "" }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: raw) {
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd HH:mm"
            return df.string(from: date)
        }
        return raw
    }

    private static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
