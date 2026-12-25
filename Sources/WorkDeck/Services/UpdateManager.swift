import Foundation
import AppKit
import CryptoKit
import Darwin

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
    case installing(GitHubReleaseInfo, step: String)
    case failed(String)

    var availableRelease: GitHubReleaseInfo? {
        switch self {
        case .available(let info),
             .downloading(let info, _, _, _),
             .verifying(let info),
             .installing(let info, _):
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

private struct LatestManifestDTO: Decodable {
    let tag_name: String
    let version: String
    let title: String?
    let notes: String?
    let published_at: String?
    let html_url: String?
    let asset_name: String
    let download_url: String
    let size: Int64?
    let sha256: String?
}

private final class RedirectCaptureDelegate: NSObject, URLSessionTaskDelegate {
    var redirectedLocation: URL?

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        redirectedLocation = request.url
        // Stop at the first redirect to `/releases/tag/<tag>` without downloading HTML body
        completionHandler(nil)
    }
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
    static let latestManifestURL = URL(string: "https://github.com/\(githubOwner)/\(githubRepo)/releases/latest/download/latest.json")!
    static let latestReleaseWebURL = URL(string: "https://github.com/\(githubOwner)/\(githubRepo)/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/\(githubOwner)/\(githubRepo)/releases")!

    @Published var phase: UpdatePhase = .idle
    @Published var showUpdateSheet: Bool = false
    @Published var lastCheckedAt: Date?

    let currentVersion: String
    let currentBuild: String

    private var activeSession: URLSession?
    private var activeTask: URLSessionDownloadTask?
    private var activeBridge: DownloadProgressBridge?

    var hasUpdateAvailable: Bool {
        phase.availableRelease != nil
    }

    init() {
        // Capture running bundle version once at launch so on-disk updates don't skew version checks
        self.currentVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
        self.currentBuild = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1"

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

        do {
            // Tier 1: Fetch `latest.json` directly from GitHub Release CDN (zero API rate limit, never 403)
            let info: GitHubReleaseInfo?
            if let manifestInfo = try await fetchFromLatestManifest() {
                info = manifestInfo
            } else {
                // Tier 2: Follow 302 redirect on `github.com/.../releases/latest` (also zero API rate limit)
                info = try await fetchFromWebRedirect()
            }

            lastCheckedAt = Date()
            guard let info else {
                if userInitiated {
                    phase = .upToDate(checkedAt: Date())
                } else {
                    phase = .idle
                }
                return
            }

            if Self.compareVersions(info.version, currentVersion) == .orderedDescending {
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

    private func fetchFromLatestManifest() async throws -> GitHubReleaseInfo? {
        var req = URLRequest(url: Self.latestManifestURL)
        req.timeoutInterval = 15
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("WorkDeck/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 404 {
            return nil
        }
        guard (200...299).contains(http.statusCode) else {
            return nil
        }

        let dto = try JSONDecoder().decode(LatestManifestDTO.self, from: data)
        guard let downloadURL = URL(string: dto.download_url) else { return nil }
        let htmlURL = dto.html_url.flatMap(URL.init(string:))
            ?? URL(string: "https://github.com/\(Self.githubOwner)/\(Self.githubRepo)/releases/tag/\(dto.tag_name)")!
        let shaURL = URL(string: "\(dto.download_url).sha256")
        let normalizedVersion = Self.normalizeVersion(dto.version.isEmpty ? dto.tag_name : dto.version)

        return GitHubReleaseInfo(
            tagName: dto.tag_name,
            version: normalizedVersion,
            title: (dto.title?.isEmpty == false ? dto.title! : "WorkDeck \(dto.tag_name)"),
            body: (dto.notes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                   ? dto.notes!.trimmingCharacters(in: .whitespacesAndNewlines)
                   : "本次发布未填写详细更新日志。"),
            htmlURL: htmlURL,
            publishedAt: Self.formatISODate(dto.published_at),
            assetName: dto.asset_name,
            downloadURL: downloadURL,
            assetSize: dto.size ?? 0,
            expectedSHA256: dto.sha256?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            sha256AssetURL: shaURL
        )
    }

    private func fetchFromWebRedirect() async throws -> GitHubReleaseInfo? {
        let delegate = RedirectCaptureDelegate()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var req = URLRequest(url: Self.latestReleaseWebURL)
        req.httpMethod = "HEAD"
        req.setValue("WorkDeck/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { return nil }

        let targetURL = delegate.redirectedLocation ?? http.url
        guard let path = targetURL?.path,
              let range = path.range(of: "/releases/tag/") else {
            if http.statusCode == 404 { return nil }
            throw NSError(domain: "WorkDeckUpdater", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "无法解析最新版本标签 (HTTP \(http.statusCode))"
            ])
        }

        let tag = String(path[range.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !tag.isEmpty else { return nil }

        let version = Self.normalizeVersion(tag)
        let assetName = "WorkDeck-\(version).zip"
        let baseDownload = "https://github.com/\(Self.githubOwner)/\(Self.githubRepo)/releases/download/\(tag)"
        guard let downloadURL = URL(string: "\(baseDownload)/\(assetName)"),
              let htmlURL = URL(string: "https://github.com/\(Self.githubOwner)/\(Self.githubRepo)/releases/tag/\(tag)") else {
            return nil
        }

        // Probe file size via HEAD (follows CDN redirect, zero API quota)
        var assetSize: Int64 = 0
        var headReq = URLRequest(url: downloadURL)
        headReq.httpMethod = "HEAD"
        headReq.timeoutInterval = 12
        headReq.setValue("WorkDeck/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        if let (_, headResp) = try? await URLSession.shared.data(for: headReq),
           let headHTTP = headResp as? HTTPURLResponse,
           (200...299).contains(headHTTP.statusCode),
           headHTTP.expectedContentLength > 0 {
            assetSize = headHTTP.expectedContentLength
        }

        return GitHubReleaseInfo(
            tagName: tag,
            version: version,
            title: "WorkDeck \(tag)",
            body: "点击「在 GitHub 查看」可查阅本次发布完整更新说明。",
            htmlURL: htmlURL,
            publishedAt: "",
            assetName: assetName,
            downloadURL: downloadURL,
            assetSize: assetSize,
            expectedSHA256: nil,
            sha256AssetURL: URL(string: "\(baseDownload)/\(assetName).sha256")
        )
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

            // 2. Extract using macOS `ditto -x -k` (preserves symlinks, permissions & signature, ~40ms)
            phase = .installing(release, step: "正在解压安装包...")
            let stagingDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("WorkDeckStaging_\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

            let extractOK = try await Task.detached(priority: .userInitiated) { () -> Bool in
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                proc.arguments = ["-x", "-k", zipURL.path, stagingDir.path]
                proc.standardInput = FileHandle.nullDevice
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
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

            // 4. Gracefully disconnect active sshuttle tunnels so macOS pf rules are restored cleanly
            if tunnelManager.activeOrConnectingCount > 0 {
                phase = .installing(release, step: "正在安全断开活动隧道并清理防火墙规则...")
                tunnelManager.disconnectAllAndWait()
            }

            phase = .installing(release, step: "正在替换应用并重启...")

            // 5. Spawn fully detached shell script to swap .app atomically (with backup rollback) and relaunch
            let currentPID = ProcessInfo.processInfo.processIdentifier
            let scriptURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("workdeck_apply_update_\(UUID().uuidString).sh")
            let backupPath = "\(targetAppPath).backup_\(currentPID)"

            let updaterScript = """
            #!/bin/sh
            PID=\(currentPID)
            TARGET=\(Self.shellQuote(targetAppPath))
            NEW_APP=\(Self.shellQuote(extractedApp.path))
            BACKUP=\(Self.shellQuote(backupPath))
            STAGING=\(Self.shellQuote(stagingDir.path))
            SELF_SCRIPT=\(Self.shellQuote(scriptURL.path))

            # Wait briefly for old WorkDeck PID to exit (typically <50ms via exit(0))
            i=0
            while /bin/kill -0 "$PID" 2>/dev/null && [ "$i" -lt 60 ]; do
                /bin/sleep 0.05
                i=$((i + 1))
            done

            # Atomic swap with automatic rollback on failure
            if [ -d "$TARGET" ]; then
                /bin/mv "$TARGET" "$BACKUP"
            fi

            if /bin/mv "$NEW_APP" "$TARGET"; then
                /usr/bin/xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
                /bin/rm -rf "$BACKUP" "$STAGING" "$SELF_SCRIPT"
                /usr/bin/open -n "$TARGET"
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
            launcher.arguments = ["-c", "/usr/bin/nohup \(Self.shellQuote(scriptURL.path)) </dev/null >/dev/null 2>&1 &"]
            launcher.standardInput = FileHandle.nullDevice
            launcher.standardOutput = FileHandle.nullDevice
            launcher.standardError = FileHandle.nullDevice
            try launcher.run()
            launcher.waitUntilExit()

            // Flush preferences and exit immediately (NSApp.terminate can be blocked by an open SwiftUI modal sheet)
            UserDefaults.standard.synchronize()
            showUpdateSheet = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                Darwin.exit(0)
            }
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
