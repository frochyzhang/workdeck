import Foundation
import Darwin
import AppKit

private final class ActiveTunnelSession {
    let profileId: UUID
    let process: Process
    let stdinPipe: Pipe
    let outputPipe: Pipe
    let readSource: DispatchSourceRead
    let tempSSHConfigURL: URL?
    var outputBuffer: String = ""
    var stoppingManually: Bool = false

    init(
        profileId: UUID,
        process: Process,
        stdinPipe: Pipe,
        outputPipe: Pipe,
        readSource: DispatchSourceRead,
        tempSSHConfigURL: URL?
    ) {
        self.profileId = profileId
        self.process = process
        self.stdinPipe = stdinPipe
        self.outputPipe = outputPipe
        self.readSource = readSource
        self.tempSSHConfigURL = tempSSHConfigURL
    }

    func sendRaw(_ bytes: [UInt8]) {
        let fd = stdinPipe.fileHandleForWriting.fileDescriptor
        guard fd >= 0 else { return }
        _ = bytes.withUnsafeBytes { rawBuf in
            Darwin.write(fd, rawBuf.baseAddress, rawBuf.count)
        }
    }

    func sendLine(_ text: String) {
        guard let data = (text + "\n").data(using: .utf8) else { return }
        sendRaw(Array(data))
    }

    func closeResources() {
        readSource.cancel()
        try? stdinPipe.fileHandleForWriting.close()
        try? outputPipe.fileHandleForReading.close()
        if let url = tempSSHConfigURL {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

@MainActor
final class TunnelManager: ObservableObject {
    @Published var states: [UUID: ConnectionState] = [:]
    @Published var logs: [UUID: [LogEntry]] = [:]
    @Published var trackedConnections: [UUID: [TrackedTunnelConnection]] = [:]
    @Published var recentClosedConnections: [UUID: [TrackedTunnelConnection]] = [:]
    @Published var activePrompt: InteractivePrompt?
    @Published var passwordlessSudoConfigured: Bool = false
    @Published var sshuttlePath: String? = SshuttleCommandBuilder.resolveSshuttlePath()
    @Published var testingProfileIds: Set<UUID> = []

    private var sessions: [UUID: ActiveTunnelSession] = [:]
    private let sudoersFilePath = "/etc/sudoers.d/sshuttle_auto"

    var allActiveTrackedConnections: [TrackedTunnelConnection] {
        trackedConnections.values.flatMap { $0 }.sorted { $0.openedAt > $1.openedAt }
    }

    var allRecentClosedConnections: [TrackedTunnelConnection] {
        recentClosedConnections.values.flatMap { $0 }.sorted { ($0.closedAt ?? $0.openedAt) > ($1.closedAt ?? $1.openedAt) }
    }

    func activeTrackedConnections(for profileId: UUID) -> [TrackedTunnelConnection] {
        trackedConnections[profileId] ?? []
    }

    func clearClosedHistory() {
        recentClosedConnections.removeAll()
    }

    init() {
        refreshSudoersStatus()
    }

    var activeCount: Int {
        states.values.filter { $0.isConnected }.count
    }

    var activeOrConnectingCount: Int {
        states.values.filter { $0.isActive }.count
    }

    var ownedPIDs: Set<Int32> {
        Set(sessions.values.map { $0.process.processIdentifier })
    }

    func processPID(for profileId: UUID) -> Int32? {
        sessions[profileId]?.process.processIdentifier
    }

    func stopExternalProcess(pid: Int32) {
        kill(pid, SIGINT)
    }

    var anyConnecting: Bool {
        states.values.contains {
            if case .connecting = $0 { return true }
            return false
        }
    }

    func state(for profileId: UUID) -> ConnectionState {
        states[profileId] ?? .disconnected
    }

    func logs(for profileId: UUID) -> [LogEntry] {
        logs[profileId] ?? []
    }

    func clearLogs(for profileId: UUID) {
        logs[profileId] = []
    }

    func appendLog(profileId: UUID, level: LogEntry.Level, message: String) {
        let cleaned = stripANSI(message).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        var list = logs[profileId] ?? []
        list.append(LogEntry(level: level, message: cleaned))
        if list.count > 500 {
            list.removeFirst(list.count - 500)
        }
        logs[profileId] = list
    }

    func toggle(_ profile: TunnelProfile) {
        let current = state(for: profile.id)
        if current.isActive {
            disconnect(profileId: profile.id)
        } else {
            connect(profile)
        }
    }

    func connect(_ profile: TunnelProfile) {
        guard !state(for: profile.id).isActive else { return }

        let errors = profile.validationErrors
        if let firstError = errors.first {
            states[profile.id] = .failed(firstError)
            appendLog(profileId: profile.id, level: .error, message: firstError)
            return
        }

        do {
            let built = try SshuttleCommandBuilder.build(for: profile, writeConfig: true)
            states[profile.id] = .connecting
            appendLog(profileId: profile.id, level: .info, message: "启动通道: \(built.displayCommand)")

            let stdinPipe = Pipe()
            let outputPipe = Pipe()

            // Wrap sshuttle with macOS `/usr/bin/script -q /dev/null` so the child runs
            // in a fresh session with a real controlling terminal (/dev/tty) via setsid + TIOCSCTTY.
            // This allows both `sudo` and multi-hop `ssh` to prompt cleanly from a GUI app.
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
            process.arguments = ["-q", "/dev/null", built.executablePath] + built.arguments
            process.standardInput = stdinPipe
            process.standardOutput = outputPipe
            process.standardError = outputPipe

            var env = ProcessInfo.processInfo.environment
            let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
            env["TERM"] = "dumb"
            env["LANG"] = "en_US.UTF-8"
            process.environment = env

            let outFD = outputPipe.fileHandleForReading.fileDescriptor
            let flags = fcntl(outFD, F_GETFL)
            _ = fcntl(outFD, F_SETFL, flags | O_NONBLOCK)

            let readQueue = DispatchQueue(label: "com.shuttledeck.pty.\(profile.id.uuidString)")
            let readSource = DispatchSource.makeReadSource(fileDescriptor: outFD, queue: readQueue)

            let session = ActiveTunnelSession(
                profileId: profile.id,
                process: process,
                stdinPipe: stdinPipe,
                outputPipe: outputPipe,
                readSource: readSource,
                tempSSHConfigURL: built.tempSSHConfigURL
            )
            sessions[profile.id] = session

            readSource.setEventHandler { [weak self, weak session] in
                guard let session = session else { return }
                let fd = session.outputPipe.fileHandleForReading.fileDescriptor
                var buf = [UInt8](repeating: 0, count: 4096)
                let count = Darwin.read(fd, &buf, buf.count)
                if count > 0 {
                    let chunk = String(decoding: buf[0..<count], as: UTF8.self)
                    Task { @MainActor [weak self] in
                        self?.handlePTYOutput(chunk, for: session, profile: profile)
                    }
                } else if count == 0 {
                    readSource.cancel()
                }
            }

            process.terminationHandler = { [weak self] proc in
                let status = proc.terminationStatus
                let reason = proc.terminationReason
                Task { @MainActor [weak self] in
                    self?.handleProcessExit(profileId: profile.id, status: status, reason: reason)
                }
            }

            try process.run()
            readSource.resume()
        } catch {
            states[profile.id] = .failed(error.localizedDescription)
            appendLog(profileId: profile.id, level: .error, message: error.localizedDescription)
        }
    }

    func disconnect(profileId: UUID) {
        guard let session = sessions[profileId] else {
            states[profileId] = .disconnected
            return
        }
        session.stoppingManually = true
        states[profileId] = .disconnecting
        appendLog(profileId: profileId, level: .info, message: "正在优雅断开隧道并清理防火墙规则...")

        if activePrompt?.profileId == profileId {
            activePrompt = nil
        }

        let pid = session.process.processIdentifier
        // Send Ctrl-C (\u{03}) through the PTY so sshuttle cleanly restores macOS pf rules
        session.sendRaw([0x03])
        kill(pid, SIGINT)

        // Fallback terminate if still alive after 3s
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if let stillRunning = self.sessions[profileId], stillRunning.process.isRunning {
                kill(stillRunning.process.processIdentifier, SIGTERM)
            }
        }
    }

    func disconnectAllAndWait() {
        for (id, session) in sessions {
            session.stoppingManually = true
            let pid = session.process.processIdentifier
            session.sendRaw([0x03])
            kill(pid, SIGINT)
            states[id] = .disconnected
        }
        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline, sessions.values.contains(where: { $0.process.isRunning }) {
            Thread.sleep(forTimeInterval: 0.05)
        }
        for (_, session) in sessions {
            if session.process.isRunning {
                session.process.terminate()
            }
            session.closeResources()
        }
        sessions.removeAll()
    }

    func submitPromptResponse(_ response: String) {
        guard let prompt = activePrompt else { return }
        activePrompt = nil
        guard let session = sessions[prompt.profileId] else { return }
        switch prompt.kind {
        case .password:
            appendLog(profileId: prompt.profileId, level: .info, message: "已提交密码认证响应")
        case .hostKeyConfirm:
            appendLog(profileId: prompt.profileId, level: .info, message: "主机指纹确认: \(response)")
        }
        session.outputBuffer = ""
        session.sendLine(response)
    }

    func cancelPrompt() {
        guard let prompt = activePrompt else { return }
        activePrompt = nil
        disconnect(profileId: prompt.profileId)
    }

    // MARK: - PTY Output Parsing

    private func handlePTYOutput(_ chunk: String, for session: ActiveTunnelSession, profile: TunnelProfile) {
        let cleanedChunk = stripANSI(chunk).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        session.outputBuffer += cleanedChunk

        // Flush complete lines to log
        while let newlineIdx = session.outputBuffer.firstIndex(of: "\n") {
            let line = String(session.outputBuffer[..<newlineIdx])
            session.outputBuffer = String(session.outputBuffer[session.outputBuffer.index(after: newlineIdx)...])
            processCompleteLine(line, profile: profile)
        }

        // Inspect remaining partial buffer for interactive prompts (which don't end with newline)
        let pending = session.outputBuffer.trimmingCharacters(in: .whitespaces)
        if !pending.isEmpty {
            detectInteractivePrompt(pending, profile: profile)
        }
    }

    private func processCompleteLine(_ line: String, profile: TunnelProfile) {
        let profileId = profile.id
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // 1. Track real-time forwarded TCP connections from `sshuttle -v`
        if parseAcceptTCPLine(trimmed, profile: profile) {
            appendLog(profileId: profileId, level: .output, message: trimmed)
            return
        }

        // 2. Track real-time closed TCP connections (`c : SW#12:192.168.x.x:61193: deleting (...)`)
        if parseDeletingSocketLine(trimmed, profileId: profileId) {
            // Keep raw log drawer clean from noisy socket GC messages
            return
        }

        let lower = trimmed.lowercased()
        if lower.contains("connected to server") || lower.contains("c : connected") {
            states[profileId] = .connected(Date())
            appendLog(profileId: profileId, level: .success, message: trimmed)
        } else if lower.contains("fatal:") || lower.contains("error") || lower.contains("permission denied") || lower.contains("importerror") {
            appendLog(profileId: profileId, level: .error, message: trimmed)
        } else if lower.contains("warning") {
            appendLog(profileId: profileId, level: .warning, message: trimmed)
        } else {
            appendLog(profileId: profileId, level: .output, message: trimmed)
        }
    }

    private static let acceptTCPRegex = try! NSRegularExpression(
        pattern: #"Accept TCP:\s+([^\s]+)\s+->\s+([^\s]+?)\.?\s*$"#
    )
    private static let deletingSocketRegex = try! NSRegularExpression(
        pattern: #"^(?:c\s*:\s*)?SW#\d+(?:,\d+)?:([^\s]+):\s+deleting\b"#
    )

    private func parseAcceptTCPLine(_ line: String, profile: TunnelProfile) -> Bool {
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let match = Self.acceptTCPRegex.firstMatch(in: line, range: range),
              let srcRange = Range(match.range(at: 1), in: line),
              let dstRange = Range(match.range(at: 2), in: line) else {
            return false
        }

        let src = String(line[srcRange])
        let dst = String(line[dstRange])
        guard let colon = dst.lastIndex(of: ":") else { return false }
        let remoteIP = String(dst[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let remotePort = String(dst[dst.index(after: colon)...])

        let label = IPv4CIDR.bestLabel(for: remoteIP, in: profile)
        let conn = TrackedTunnelConnection(
            profileId: profile.id,
            protocolName: "TCP",
            sourceEndpoint: src,
            remoteIP: remoteIP,
            remotePort: remotePort,
            openedAt: Date(),
            closedAt: nil,
            targetLabel: label
        )

        var list = trackedConnections[profile.id] ?? []
        list.removeAll { $0.sourceEndpoint == src }
        list.insert(conn, at: 0)
        if list.count > 500 {
            list.removeLast(list.count - 500)
        }
        trackedConnections[profile.id] = list
        return true
    }

    private func parseDeletingSocketLine(_ line: String, profileId: UUID) -> Bool {
        // Also swallow server-side `s : SW#...: deleting` noise without affecting client map
        if line.contains(": deleting (") && line.hasPrefix("s ") {
            return true
        }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let match = Self.deletingSocketRegex.firstMatch(in: line, range: range),
              let peerRange = Range(match.range(at: 1), in: line) else {
            return false
        }

        let peer = String(line[peerRange])
        if var list = trackedConnections[profileId],
           let idx = list.firstIndex(where: { $0.sourceEndpoint == peer }) {
            var closed = list.remove(at: idx)
            closed.closedAt = Date()
            trackedConnections[profileId] = list

            var history = recentClosedConnections[profileId] ?? []
            history.insert(closed, at: 0)
            if history.count > 120 {
                history.removeLast(history.count - 120)
            }
            recentClosedConnections[profileId] = history
        }
        return true
    }

    private func detectInteractivePrompt(_ pending: String, profile: TunnelProfile) {
        guard activePrompt == nil else { return }
        let lower = pending.lowercased()

        if lower.contains("[local sudo] password") || (lower.contains("password:") && lower.contains("sudo")) {
            activePrompt = InteractivePrompt(
                profileId: profile.id,
                title: "需要本机管理员密码 (sudo)",
                subtitle: "sshuttle 需要本机 sudo 权限配置 pf 路由规则。你也可以点击左下角「配置免密 sudo」免除每次输入。",
                rawPrompt: pending,
                kind: .password(isSudo: true)
            )
            NSApp.activate(ignoringOtherApps: true)
        } else if lower.contains("continue connecting (yes/no") {
            activePrompt = InteractivePrompt(
                profileId: profile.id,
                title: "确认 SSH 主机指纹",
                subtitle: "首次连接该主机，是否信任并加入 known_hosts？",
                rawPrompt: pending,
                kind: .hostKeyConfirm
            )
            NSApp.activate(ignoringOtherApps: true)
        } else if lower.hasSuffix("password:") || lower.contains("'s password:") || lower.contains("enter passphrase for key") {
            let isPassphrase = lower.contains("passphrase")
            activePrompt = InteractivePrompt(
                profileId: profile.id,
                title: isPassphrase ? "输入 SSH 私钥口令" : "输入 SSH 登录密码",
                subtitle: "目标提示：\(pending)",
                rawPrompt: pending,
                kind: .password(isSudo: false)
            )
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func handleProcessExit(profileId: UUID, status: Int32, reason: Process.TerminationReason) {
        let wasManual = sessions[profileId]?.stoppingManually ?? false
        sessions[profileId]?.closeResources()
        sessions.removeValue(forKey: profileId)
        trackedConnections[profileId] = []

        if activePrompt?.profileId == profileId {
            activePrompt = nil
        }

        if wasManual || status == 0 {
            states[profileId] = .disconnected
            appendLog(profileId: profileId, level: .info, message: "隧道已断开 (exit \(status))")
        } else {
            let lastError = logs[profileId]?.last(where: { $0.level == .error })?.message
            let msg = lastError ?? "进程异常退出 (exit \(status))"
            states[profileId] = .failed(msg)
            appendLog(profileId: profileId, level: .error, message: "隧道异常终止: \(msg)")
        }
    }

    // MARK: - Connectivity & Remote Python Probe

    func testJumpChain(for profile: TunnelProfile, onSuggestPython: @escaping (String) -> Void) {
        guard !profile.hops.isEmpty, !testingProfileIds.contains(profile.id) else { return }
        testingProfileIds.insert(profile.id)
        appendLog(profileId: profile.id, level: .info, message: "正在测试跳板链路与终点机 Python 3 环境...")

        Task {
            defer {
                Task { @MainActor in
                    self.testingProfileIds.remove(profile.id)
                }
            }
            do {
                let (cfgURL, finalAlias) = try SshuttleCommandBuilder.writeRuntimeSSHConfig(for: profile)
                defer { try? FileManager.default.removeItem(at: cfgURL) }

                let probeScript = """
                echo "HOST=$(hostname)"
                for cmd in python3 python3.12 python3.11 python3.10 python3.9 python3.8 python3.7 python3.6 python3.6m; do
                  p=$(command -v "$cmd" 2>/dev/null || true)
                  if [ -n "$p" ]; then
                    echo "PY=$p"
                    "$p" --version 2>&1
                    break
                  fi
                done
                """

                let output = try await runCommandAsync(
                    executable: "/usr/bin/ssh",
                    arguments: [
                        "-F", cfgURL.path,
                        "-o", "BatchMode=yes",
                        "-o", "StrictHostKeyChecking=accept-new",
                        finalAlias,
                        probeScript
                    ]
                )

                await MainActor.run {
                    if output.exitCode == 0 {
                        let text = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                        self.appendLog(profileId: profile.id, level: .success, message: "免密链路测试通过!\n\(text)")
                        if let pyLine = text.components(separatedBy: .newlines).first(where: { $0.hasPrefix("PY=") }) {
                            let foundPy = String(pyLine.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                            if !foundPy.isEmpty {
                                onSuggestPython(foundPy)
                            }
                        } else {
                            self.appendLog(profileId: profile.id, level: .warning, message: "终点机未检测到 python3，请手动指定 --python 路径或安装 python3")
                        }
                    } else {
                        let err = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                        if err.lowercased().contains("permission denied") {
                            self.appendLog(profileId: profile.id, level: .warning, message: "免密测试未通过（可能该跳板需要密码认证；直接点击「连接」会弹窗让你输入密码）：\(err)")
                        } else {
                            self.appendLog(profileId: profile.id, level: .error, message: "链路测试失败: \(err)")
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    self.appendLog(profileId: profile.id, level: .error, message: "链路测试异常: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Passwordless Sudo Helper

    func refreshSudoersStatus() {
        sshuttlePath = SshuttleCommandBuilder.resolveSshuttlePath()
        passwordlessSudoConfigured = FileManager.default.fileExists(atPath: sudoersFilePath)
    }

    func installPasswordlessSudo() -> (success: Bool, message: String) {
        guard let sshuttle = SshuttleCommandBuilder.resolveSshuttlePath() else {
            return (false, "未找到 sshuttle，请先运行 brew install sshuttle")
        }

        // Generate sudoers snippet via `sshuttle --sudoers-no-modify`
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: sshuttle)
        proc.arguments = ["--sudoers-no-modify"]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return (false, "执行 sshuttle --sudoers-no-modify 失败: \(error.localizedDescription)")
        }

        let content = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard content.contains("NOPASSWD") else {
            return (false, "未能生成有效的 sudoers 规则")
        }

        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("sshuttle_auto_\(UUID().uuidString)")
        do {
            try content.write(to: tmpURL, atomically: true, encoding: .utf8)
        } catch {
            return (false, "写入临时文件失败: \(error.localizedDescription)")
        }
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        // Validate with visudo and install via macOS native admin authorization dialog
        let shellCmd = "/usr/sbin/visudo -cf '\(tmpURL.path)' && /bin/cp '\(tmpURL.path)' '\(sudoersFilePath)' && /bin/chmod 440 '\(sudoersFilePath)' && /usr/sbin/chown root:wheel '\(sudoersFilePath)'"
        let escaped = shellCmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"\(escaped)\" with administrator privileges with prompt \"WorkDeck 请求配置 sshuttle 免密 sudo 规则\""

        let osa = Process()
        osa.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        osa.arguments = ["-e", appleScript]
        let errPipe = Pipe()
        osa.standardError = errPipe
        do {
            try osa.run()
            osa.waitUntilExit()
        } catch {
            return (false, "调用系统授权失败: \(error.localizedDescription)")
        }

        refreshSudoersStatus()
        if osa.terminationStatus == 0 {
            return (true, "已成功配置 /etc/sudoers.d/sshuttle_auto，后续连接无需输入本机 sudo 密码")
        } else {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (false, errText.isEmpty ? "用户取消了授权" : errText)
        }
    }

    // MARK: - Helpers

    private func runCommandAsync(executable: String, arguments: [String]) async throws -> (exitCode: Int32, stdout: String, stderr: String) {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    continuation.resume(returning: (proc.terminationStatus, out, err))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func stripANSI(_ string: String) -> String {
        string.replacingOccurrences(
            of: #"\u{001B}\[[0-9;?]*[ -/]*[@-~]"#,
            with: "",
            options: .regularExpression
        )
    }
}
