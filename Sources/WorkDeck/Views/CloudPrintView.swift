import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct CloudPrintView: View {
    @ObservedObject var vm: CloudPrintManager
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            // Top Hero Header
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Color(red: 0.14, green: 0.52, blue: 0.96), Color(red: 0.08, green: 0.68, blue: 0.72)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .frame(width: 48, height: 48)
                        .shadow(color: Color.blue.opacity(0.28), radius: 8, y: 3)
                    Image(systemName: "printer.filled.and.paper")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text("云打印 (PrintToCloud)")
                            .font(.system(size: 18, weight: .bold))

                        CloudPrintPill(
                            text: vm.serverOnline ? "\(vm.serverIP):\(vm.serverPort)" : "未连接 (\(vm.serverIP))",
                            color: vm.serverOnline ? AppTheme.connectedGreen : AppTheme.errorRed
                        )

                        CloudPrintPill(
                            text: vm.printerInstalled ? "虚拟打印机已就绪" : "虚拟打印机未安装",
                            color: vm.printerInstalled ? Color(red: 0.14, green: 0.52, blue: 0.96) : AppTheme.connectingAmber,
                            icon: vm.printerInstalled ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
                        )
                    }

                    HStack(spacing: 10) {
                        if vm.loggedIn {
                            HStack(spacing: 6) {
                                ZStack {
                                    Circle()
                                        .fill(LinearGradient(colors: [.blue, .cyan], startPoint: .topLeading, endPoint: .bottomTrailing))
                                        .frame(width: 18, height: 18)
                                    Text(vm.userInitial)
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                                Text(vm.username)
                                    .font(.system(size: 12, weight: .medium))
                            }
                            if vm.balance > 0 && vm.balance < 99999999 {
                                Text(String(format: "余额 ¥%.2f", vm.balance))
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text("未登录云打印账号")
                                .font(.system(size: 12))
                                .foregroundStyle(.orange)
                        }
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    if !vm.printerInstalled {
                        Button {
                            vm.installVirtualPrinter()
                        } label: {
                            Label("安装虚拟打印机", systemImage: "plus.circle.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(vm.isLoading)
                    } else {
                        Button {
                            vm.installVirtualPrinter()
                        } label: {
                            Label("重装驱动", systemImage: "wrench.and.screwdriver")
                        }
                        .buttonStyle(.bordered)
                        .disabled(vm.isLoading)
                        .help("更新或重新注册 macOS CUPS 虚拟打印机驱动")
                    }

                    Button {
                        vm.showServerSheet = true
                    } label: {
                        Label("服务器", systemImage: "network")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        vm.showLoginSheet = true
                    } label: {
                        Label(vm.loggedIn ? "切换用户" : "登录", systemImage: "person.crop.circle")
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(AppTheme.cardBackground)

            Divider()

            // Action Toolbar
            HStack(spacing: 8) {
                Button {
                    openFilePicker()
                } label: {
                    Label("打印文件", systemImage: "doc.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("o", modifiers: .command)
                .disabled(!vm.loggedIn || vm.isLoading)

                Button {
                    Task { await vm.refreshQueue() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(!vm.loggedIn || vm.isLoading)

                Divider().frame(height: 18).padding(.horizontal, 2)

                Group {
                    Button {
                        Task { await vm.performJobAction("pause") }
                    } label: {
                        Label("暂停", systemImage: "pause.fill")
                    }
                    .disabled(vm.selectedJobIDs.isEmpty || vm.isLoading)

                    Button {
                        Task { await vm.performJobAction("resume") }
                    } label: {
                        Label("继续", systemImage: "play.fill")
                    }
                    .disabled(vm.selectedJobIDs.isEmpty || vm.isLoading)

                    Button {
                        Task { await vm.performJobAction("bw") }
                    } label: {
                        Label("转黑白", systemImage: "circle.lefthalf.filled")
                    }
                    .disabled(vm.selectedJobIDs.isEmpty || vm.isLoading)

                    Button(role: .destructive) {
                        Task { await vm.performJobAction("delete") }
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                    .keyboardShortcut(.delete, modifiers: [])
                    .disabled(vm.selectedJobIDs.isEmpty || vm.isLoading)
                }
                .buttonStyle(.bordered)

                Spacer()

                if !vm.selectedJobIDs.isEmpty {
                    Text("已选 \(vm.selectedJobIDs.count) 项")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }

                Button(vm.selectedJobIDs.count == vm.jobs.count && !vm.jobs.isEmpty ? "取消全选" : "全选") {
                    if vm.selectedJobIDs.count == vm.jobs.count {
                        vm.selectedJobIDs.removeAll()
                    } else {
                        vm.selectedJobIDs = Set(vm.jobs.map { $0.id })
                    }
                }
                .buttonStyle(.bordered)
                .disabled(vm.jobs.isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))

            Divider()

            // Error banner
            if let err = vm.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(AppTheme.errorRed)
                    Text(err)
                        .font(.system(size: 12))
                        .lineLimit(2)
                    Spacer()
                    Button {
                        vm.errorMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(AppTheme.errorRed.opacity(0.10))
                Divider()
            }

            // Content Area
            ZStack {
                if !vm.loggedIn {
                    VStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(Color.blue.opacity(0.12))
                                .frame(width: 72, height: 72)
                            Image(systemName: "printer.filled.and.paper")
                                .font(.system(size: 32))
                                .foregroundStyle(.blue)
                        }
                        Text("欢迎使用云打印")
                            .font(.title3.weight(.semibold))
                        Text("请输入您的云打印用户名登录（密码可留空）")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button {
                            vm.showLoginSheet = true
                        } label: {
                            Label("立即登录", systemImage: "person.badge.key.fill")
                                .padding(.horizontal, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if vm.jobs.isEmpty {
                    VStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(Color.accentColor.opacity(0.10))
                                .frame(width: 72, height: 72)
                            Image(systemName: "tray.and.arrow.up.fill")
                                .font(.system(size: 30))
                                .foregroundStyle(Color.accentColor)
                        }
                        Text("当前没有待打印任务")
                            .font(.headline)
                        Text("将 PDF、图片、Word 或文本拖放到此处上传，或在任意应用按 ⌘P 选择「PrintToCloud 云打印」")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 460)
                        Button {
                            openFilePicker()
                        } label: {
                            Label("选择文件打印", systemImage: "doc.badge.plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Table(vm.jobs, selection: $vm.selectedJobIDs) {
                        TableColumn("文档名称") { job in
                            HStack(spacing: 8) {
                                Image(systemName: job.fileIconName)
                                    .foregroundStyle(job.fileIconColor)
                                    .font(.system(size: 14))
                                    .frame(width: 18)
                                Text(job.document_name)
                                    .font(.system(size: 13))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .padding(.vertical, 2)
                        }.width(min: 200, ideal: 290)

                        TableColumn("页数 / 份数") { job in
                            Text("\(job.pages) 页 × \(job.copies) 份")
                                .font(.system(size: 12, design: .rounded))
                        }.width(85)

                        TableColumn("色彩") { job in
                            CloudPrintTag(text: job.colorText, color: job.isColor ? .purple : .gray)
                        }.width(56)

                        TableColumn("单双面") { job in
                            CloudPrintTag(text: job.duplexText, color: job.isDuplex ? .indigo : .secondary)
                        }.width(58)

                        TableColumn("纸张") { job in
                            Text(job.paper_size)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }.width(52)

                        TableColumn("状态") { job in
                            CloudPrintPill(text: job.status_text, color: job.statusColor)
                        }.width(92)

                        TableColumn("提交时间") { job in
                            Text(job.timeText)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }.width(96)
                    }
                    .tableStyle(.inset(alternatesRowBackgrounds: true))
                }

                // Drag & Drop Glass Overlay
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8, 5]))
                        )
                        .overlay(
                            VStack(spacing: 10) {
                                Image(systemName: "arrow.up.doc.fill")
                                    .font(.system(size: 38))
                                    .foregroundStyle(Color.accentColor)
                                Text("松开鼠标发送到云打印机")
                                    .font(.title3.weight(.semibold))
                                Text("支持 PDF、图片、Word、TXT、HTML 等格式")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        )
                        .padding(14)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.15), value: isDropTargeted)
            .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
                guard let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url = url, !url.hasDirectoryPath else { return }
                    DispatchQueue.main.async {
                        vm.pendingPrintFile = PendingPrintFile(url: url)
                    }
                }
                return true
            }

            Divider()

            // Footer Status Bar
            HStack(spacing: 10) {
                if vm.isLoading {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Text(vm.statusMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("提示：在任意应用按 ⌘P 选择「PrintToCloud 云打印」可打印所有文档")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary.opacity(0.85))
                if vm.loggedIn {
                    Divider().frame(height: 12)
                    Button("退出登录") {
                        Task { await vm.logout() }
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(Color(nsColor: .controlBackgroundColor))
        }
        .background(AppTheme.canvasBackground)
        .sheet(isPresented: $vm.showServerSheet) {
            CloudPrintServerConfigSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showLoginSheet) {
            CloudPrintLoginSheet(vm: vm)
        }
        .sheet(item: $vm.pendingPrintFile) { item in
            CloudPrintOptionsSheet(vm: vm, fileURL: item.url)
        }
    }

    private func openFilePicker() {
        let panel = NSOpenPanel()
        var types: [UTType] = [.pdf, .image, .plainText, .rtf, .html]
        if let docx = UTType(filenameExtension: "docx") { types.append(docx) }
        if let doc = UTType(filenameExtension: "doc") { types.append(doc) }
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            vm.pendingPrintFile = PendingPrintFile(url: url)
        }
    }
}

// MARK: - Subcomponents

private struct CloudPrintPill: View {
    let text: String
    let color: Color
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
            } else {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
            }
            Text(text)
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.12))
        .clipShape(Capsule())
    }
}

private struct CloudPrintTag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

// MARK: - Modal Sheets

private struct CloudPrintServerConfigSheet: View {
    @ObservedObject var vm: CloudPrintManager
    @Environment(\.dismiss) private var dismiss
    @State private var ip: String = ""
    @State private var port: String = "12600"
    @State private var testStatus: String = ""
    @State private var testSuccess: Bool = false

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(Color.blue.opacity(0.12))
                        .frame(width: 48, height: 48)
                    Image(systemName: "server.rack")
                        .font(.system(size: 22))
                        .foregroundStyle(.blue)
                }
                Text("云打印服务器设置")
                    .font(.headline)
                Text("配置企业云打印服务器 IP 地址与端口")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Form {
                TextField("服务器 IP", text: $ip, prompt: Text("例如 10.0.10.39"))
                TextField("端口", text: $port, prompt: Text("默认 12600"))
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 112)

            if !testStatus.isEmpty {
                CloudPrintPill(text: testStatus, color: testSuccess ? AppTheme.connectedGreen : AppTheme.errorRed)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("测试并保存") {
                    let p = Int(port) ?? 12600
                    Task {
                        let ok = await vm.saveServer(ip: ip, port: p)
                        testSuccess = ok
                        testStatus = ok ? "连接成功并已保存" : "连接失败，请检查 IP 与网络"
                        if ok {
                            try? await Task.sleep(nanoseconds: 500_000_000)
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(ip.trimmingCharacters(in: .whitespaces).isEmpty || vm.isLoading)
            }
        }
        .padding(22)
        .frame(width: 380)
        .onAppear {
            ip = vm.serverIP
            port = "\(vm.serverPort)"
        }
    }
}

private struct CloudPrintLoginSheet: View {
    @ObservedObject var vm: CloudPrintManager
    @Environment(\.dismiss) private var dismiss
    @State private var user: String = ""
    @State private var password: String = ""

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(Color.blue.opacity(0.12))
                        .frame(width: 48, height: 48)
                    Image(systemName: "person.badge.key.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.blue)
                }
                Text("登录云打印账号")
                    .font(.headline)
                Text("服务器：\(vm.serverIP):\(vm.serverPort)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Form {
                TextField("用户名", text: $user, prompt: Text("输入姓名或工号"))
                SecureField("密码", text: $password, prompt: Text("可留空"))
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 112)

            if let err = vm.errorMessage {
                CloudPrintPill(text: err, color: AppTheme.errorRed)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("登录") {
                    Task { await vm.login(user: user, password: password) }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(user.trimmingCharacters(in: .whitespaces).isEmpty || vm.isLoading)
            }
        }
        .padding(22)
        .frame(width: 380)
        .onAppear {
            user = vm.username
        }
    }
}

private struct CloudPrintOptionsSheet: View {
    @ObservedObject var vm: CloudPrintManager
    let fileURL: URL
    @Environment(\.dismiss) private var dismiss
    @State private var copies: Int = 1
    @State private var isColor: Bool = false
    @State private var duplex: String = "none"
    @State private var paper: String = "A4"

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.12))
                        .frame(width: 48, height: 48)
                    Image(systemName: "printer.filled.and.paper")
                        .font(.system(size: 22))
                        .foregroundStyle(Color.accentColor)
                }
                Text("发送到云打印机")
                    .font(.headline)
                Text(fileURL.lastPathComponent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Form {
                Stepper("份数：\(copies)", value: $copies, in: 1...99)
                Picker("色彩", selection: $isColor) {
                    Text("黑白").tag(false)
                    Text("彩色").tag(true)
                }
                .pickerStyle(.segmented)
                Picker("单双面", selection: $duplex) {
                    Text("单面").tag("none")
                    Text("双面（长边翻页）").tag("long")
                    Text("双面（短边翻页）").tag("short")
                }
                Picker("纸张尺寸", selection: $paper) {
                    Text("A4").tag("A4")
                    Text("A3").tag("A3")
                    Text("A5").tag("A5")
                    Text("B5").tag("B5")
                    Text("Letter").tag("Letter")
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 196)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("上传打印") {
                    Task {
                        await vm.printFile(url: fileURL, copies: copies, color: isColor, duplex: duplex, paper: paper)
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 400)
    }
}
