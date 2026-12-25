import Foundation
import SwiftUI
import AppKit

struct CloudPrintConfig: Codable {
    var server_ip: String
    var server_port: Int
    var username: String
    var password: String?
    var auto_login: Bool
    var logged_in: Bool
    var os_user: String
}

struct CloudPrintJob: Codable, Identifiable, Hashable {
    var job_id: String
    var printer_name: String
    var os_user: String
    var username: String
    var computer_name: String
    var document_name: String
    var submit_time: Int64
    var paper_size: String
    var pages: Int
    var copies: Int
    var total_pages: Int
    var cost: Double
    var color: Int
    var duplex: Int
    var paper_dim: String
    var status_flags: UInt32
    var status_text: String
    var paper_id: Int

    var id: String { job_id }

    var isColor: Bool { color == 2 }
    var isDuplex: Bool { duplex != 0 }
    var colorText: String { isColor ? "彩色" : "黑白" }
    var duplexText: String { isDuplex ? "双面" : "单面" }

    var timeText: String {
        guard submit_time > 0 else { return "-" }
        return Self.dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(submit_time)))
    }

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        return df
    }()

    var fileIconName: String {
        let lower = document_name.lowercased()
        if lower.hasSuffix(".pdf") { return "doc.richtext.fill" }
        if lower.hasSuffix(".xlsx") || lower.hasSuffix(".xls") || lower.hasSuffix(".csv") { return "tablecells.fill" }
        if lower.hasSuffix(".docx") || lower.hasSuffix(".doc") || lower.hasSuffix(".rtf") { return "doc.text.fill" }
        if lower.hasSuffix(".pptx") || lower.hasSuffix(".ppt") { return "rectangle.on.rectangle.angled" }
        if lower.hasSuffix(".png") || lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") || lower.hasSuffix(".heic") {
            return "photo.fill"
        }
        return "doc.fill"
    }

    var fileIconColor: Color {
        let lower = document_name.lowercased()
        if lower.hasSuffix(".pdf") { return .red }
        if lower.hasSuffix(".xlsx") || lower.hasSuffix(".xls") || lower.hasSuffix(".csv") { return .green }
        if lower.hasSuffix(".docx") || lower.hasSuffix(".doc") { return .blue }
        if lower.hasSuffix(".pptx") || lower.hasSuffix(".ppt") { return .orange }
        if lower.hasSuffix(".png") || lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") || lower.hasSuffix(".heic") {
            return .purple
        }
        return .secondary
    }

    var statusColor: Color {
        if status_text.contains("已打印") { return AppTheme.connectedGreen }
        if status_text.contains("暂停") { return AppTheme.connectingAmber }
        if status_text.contains("审核") { return .yellow }
        return Color(red: 0.14, green: 0.52, blue: 0.96)
    }
}

struct CloudPrintQueueResult: Codable {
    var username: String
    var balance: Double
    var jobs: [CloudPrintJob]
}

struct CloudPrintCLIResponse: Codable {
    var ok: Bool
    var error: String?
    var config: CloudPrintConfig?
    var queue: CloudPrintQueueResult?
    var job_id: String?
}

struct PendingPrintFile: Identifiable {
    let id = UUID()
    let url: URL
}

@MainActor
final class CloudPrintManager: ObservableObject {
    @Published var serverIP: String = "127.0.0.1"
    @Published var serverPort: Int = 12600
    @Published var username: String = ""
    @Published var loggedIn: Bool = false
    @Published var serverOnline: Bool = false
    @Published var printerInstalled: Bool = false
    @Published var balance: Double = 0
    @Published var jobs: [CloudPrintJob] = []
    @Published var selectedJobIDs: Set<String> = []
    @Published var isLoading: Bool = false
    @Published var statusMessage: String = "就绪"
    @Published var errorMessage: String?

    @Published var showLoginSheet: Bool = false
    @Published var showServerSheet: Bool = false
    @Published var pendingPrintFile: PendingPrintFile?

    var userInitial: String {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "?" }
        return String(first).uppercased()
    }

    var cliPath: String {
        if let res = Bundle.main.resourcePath {
            let bundled = (res as NSString).appendingPathComponent("printtocloud-cli")
            if FileManager.default.isExecutableFile(atPath: bundled) {
                return bundled
            }
        }
        return (FileManager.default.currentDirectoryPath as NSString)
            .appendingPathComponent("Resources/printtocloud/printtocloud-cli")
    }

    init() {
        Task {
            await loadInitialState()
        }
    }

    func loadInitialState() async {
        checkPrinterInstalled()
        if let resp = await runCLI(["config", "--json"]), resp.ok, let cfg = resp.config {
            self.serverIP = cfg.server_ip
            self.serverPort = cfg.server_port
            self.username = cfg.username
            self.loggedIn = cfg.logged_in && !cfg.username.isEmpty
        }
        await checkServerStatus()
        if loggedIn {
            await refreshQueue()
        } else if !username.isEmpty && serverOnline {
            await login(user: username, password: "", silent: true)
        }
    }

    func checkPrinterInstalled() {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/lpstat")
        proc.arguments = ["-p", "PrintToCloud"]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            self.printerInstalled = (proc.terminationStatus == 0)
        } catch {
            self.printerInstalled = false
        }
    }

    func checkServerStatus() async {
        let resp = await runCLI(["status", "--server", serverIP, "--port", "\(serverPort)", "--json"])
        self.serverOnline = (resp?.ok == true)
    }

    func saveServer(ip: String, port: Int) async -> Bool {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        isLoading = true
        defer { isLoading = false }
        let st = await runCLI(["status", "--server", trimmed, "--port", "\(port)", "--json"])
        _ = await runCLI(["config", "--server", trimmed, "--port", "\(port)", "--json"])
        self.serverIP = trimmed
        self.serverPort = port
        self.serverOnline = (st?.ok == true)
        if self.serverOnline {
            self.statusMessage = "已连接到 \(trimmed):\(port)"
            self.errorMessage = nil
        } else {
            self.errorMessage = st?.error ?? "无法连接到 \(trimmed):\(port)"
        }
        return self.serverOnline
    }

    func login(user: String, password: String, silent: Bool = false) async {
        let u = user.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty else {
            errorMessage = "请输入用户名"
            return
        }
        isLoading = true
        defer { isLoading = false }
        var args = ["login", "--server", serverIP, "--port", "\(serverPort)", "--user", u, "--json"]
        if !password.isEmpty {
            args.append(contentsOf: ["--password", password])
        }
        let resp = await runCLI(args)
        if resp?.ok == true {
            self.username = u
            self.loggedIn = true
            self.serverOnline = true
            self.errorMessage = nil
            self.statusMessage = "已登录：\(u)"
            self.showLoginSheet = false
            await refreshQueue()
        } else if !silent {
            self.errorMessage = resp?.error ?? "登录失败，请检查用户名或服务器 IP"
        }
    }

    func logout() async {
        _ = await runCLI(["logout", "--json"])
        self.loggedIn = false
        self.jobs = []
        self.selectedJobIDs = []
        self.statusMessage = "已退出登录"
    }

    func refreshQueue() async {
        guard !username.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        let resp = await runCLI(["queue", "--user", username, "--json"])
        if resp?.ok == true, let q = resp?.queue {
            self.jobs = q.jobs
            self.balance = q.balance
            self.serverOnline = true
            self.errorMessage = nil
            self.statusMessage = "共 \(q.jobs.count) 个待打印任务"
            let validIDs = Set(q.jobs.map { $0.job_id })
            self.selectedJobIDs = self.selectedJobIDs.intersection(validIDs)
        } else {
            self.errorMessage = resp?.error ?? "刷新队列失败"
        }
    }

    func performJobAction(_ action: String) async {
        guard !selectedJobIDs.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        var failed: [String] = []
        for id in selectedJobIDs {
            let resp = await runCLI([action, "--user", username, "--job", id, "--json"])
            if resp?.ok != true {
                failed.append(resp?.error ?? id)
            }
        }
        if failed.isEmpty {
            self.errorMessage = nil
            self.statusMessage = "操作已完成"
        } else {
            self.errorMessage = failed.joined(separator: "; ")
        }
        await refreshQueue()
    }

    func printFile(url: URL, copies: Int, color: Bool, duplex: String, paper: String) async {
        guard loggedIn else {
            errorMessage = "请先登录用户"
            showLoginSheet = true
            return
        }
        isLoading = true
        defer { isLoading = false }
        var args = [
            "print",
            "--user", username,
            "--title", url.lastPathComponent,
            "--copies", "\(copies)",
            "--duplex", duplex,
            "--paper", paper,
            "--json"
        ]
        if color {
            args.append("--color")
        }
        args.append(url.path)
        let resp = await runCLI(args)
        if resp?.ok == true {
            self.errorMessage = nil
            self.statusMessage = "已上传至云打印：\(url.lastPathComponent)"
            await refreshQueue()
        } else {
            self.errorMessage = resp?.error ?? "上传打印任务失败"
        }
    }

    func installVirtualPrinter() {
        let fallbackDir = (FileManager.default.currentDirectoryPath as NSString)
            .appendingPathComponent("Resources/printtocloud")
        let resourceDir = Bundle.main.resourcePath ?? fallbackDir
        let backend = (resourceDir as NSString).appendingPathComponent("printtocloud-backend")
        let ppd = (resourceDir as NSString).appendingPathComponent("PrintToCloud.ppd")
        guard FileManager.default.fileExists(atPath: backend),
              FileManager.default.fileExists(atPath: ppd) else {
            errorMessage = "内置虚拟打印机驱动文件不完整"
            return
        }

        isLoading = true
        let cmd = """
        mkdir -p /usr/libexec/cups/backend /Library/Printers/PPDs/Contents/Resources /Users/Shared/PrintToCloud && \
        cp '\(backend)' /usr/libexec/cups/backend/printtocloud && \
        chown root:wheel /usr/libexec/cups/backend/printtocloud && \
        chmod 0700 /usr/libexec/cups/backend/printtocloud && \
        cp '\(ppd)' /Library/Printers/PPDs/Contents/Resources/PrintToCloud.ppd && \
        chmod 0644 /Library/Printers/PPDs/Contents/Resources/PrintToCloud.ppd && \
        chmod 0777 /Users/Shared/PrintToCloud && \
        lpadmin -p PrintToCloud -E -v printtocloud://default -P /Library/Printers/PPDs/Contents/Resources/PrintToCloud.ppd -D 'PrintToCloud 云打印' -L 'Cloud Print Server' -o printer-error-policy=abort-job && \
        cupsenable PrintToCloud && cupsaccept PrintToCloud
        """
        let script = "do shell script \"\(cmd.replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges with prompt \"WorkDeck 请求安装 macOS 云打印虚拟打印机驱动\""

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", script]
            let errPipe = Pipe()
            proc.standardError = errPipe
            var ok = false
            var errMsg = ""
            do {
                try proc.run()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                ok = (proc.terminationStatus == 0)
                errMsg = String(decoding: errData, as: UTF8.self)
            } catch {
                errMsg = error.localizedDescription
            }

            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                if ok {
                    self.printerInstalled = true
                    self.statusMessage = "虚拟打印机已安装就绪，在任意应用按 ⌘P 选择「PrintToCloud 云打印」"
                    self.errorMessage = nil
                } else if !errMsg.contains("User canceled") && !errMsg.contains("用户已取消") {
                    self.errorMessage = "安装虚拟打印机失败：\(errMsg.trimmingCharacters(in: .whitespacesAndNewlines))"
                }
            }
        }
    }

    private func runCLI(_ args: [String]) async -> CloudPrintCLIResponse? {
        let path = self.cliPath
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: path)
                proc.arguments = args
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                do {
                    try proc.run()
                    let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    if let decoded = try? JSONDecoder().decode(CloudPrintCLIResponse.self, from: data) {
                        cont.resume(returning: decoded)
                    } else {
                        let errStr = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                        cont.resume(returning: CloudPrintCLIResponse(ok: false, error: errStr.trimmingCharacters(in: .whitespacesAndNewlines)))
                    }
                } catch {
                    cont.resume(returning: CloudPrintCLIResponse(ok: false, error: error.localizedDescription))
                }
            }
        }
    }
}
