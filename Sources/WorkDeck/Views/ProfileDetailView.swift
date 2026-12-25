import SwiftUI
import AppKit

struct ProfileDetailView: View {
    @Binding var profile: TunnelProfile
    @ObservedObject var tunnelManager: TunnelManager

    @State private var editingHopIndex: Int?
    @State private var addingNewHop: Bool = false
    @State private var showAppearancePopover: Bool = false
    @State private var showLogs: Bool = true
    @State private var copiedCommand: Bool = false

    private var state: ConnectionState {
        tunnelManager.state(for: profile.id)
    }

    private var profileLogs: [LogEntry] {
        tunnelManager.logs(for: profile.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 16) {
                    heroHeader
                    validationBanner
                    HopTopologyView(
                        profile: $profile,
                        state: state,
                        onAddHop: { addingNewHop = true },
                        onEditHop: { idx in editingHopIndex = idx },
                        onDeleteHop: { idx in
                            guard profile.hops.indices.contains(idx) else { return }
                            profile.hops.remove(at: idx)
                        },
                        onMoveHop: { from, to in
                            guard profile.hops.indices.contains(from),
                                  profile.hops.indices.contains(to) else { return }
                            let item = profile.hops.remove(at: from)
                            profile.hops.insert(item, at: to)
                        }
                    )
                    TargetsSectionView(profile: $profile, isLocked: state.isActive)
                    advancedOptionsCard
                    commandPreviewCard
                }
                .padding(20)
            }

            Divider()

            logConsoleDrawer
        }
        .background(AppTheme.canvasBackground)
        .sheet(isPresented: $addingNewHop) {
            HopEditorSheet(
                title: "添加跳板机节点",
                isFinalHop: true,
                hop: JumpHop(name: "跳板 \(profile.hops.count + 1)", host: "", port: 22, username: NSUserName())
            ) { newHop in
                profile.hops.append(newHop)
            }
        }
        .sheet(isPresented: Binding(
            get: { editingHopIndex != nil },
            set: { if !$0 { editingHopIndex = nil } }
        )) {
            if let idx = editingHopIndex, profile.hops.indices.contains(idx) {
                HopEditorSheet(
                    title: "编辑跳板机 · 第 \(idx + 1) 跳",
                    isFinalHop: idx == profile.hops.count - 1,
                    hop: profile.hops[idx]
                ) { updated in
                    profile.hops[idx] = updated
                }
            }
        }
    }

    // MARK: - Hero Header

    private var heroHeader: some View {
        CardContainer(padding: 18) {
            HStack(spacing: 16) {
                Button {
                    showAppearancePopover.toggle()
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(profile.accent.color.gradient)
                            .frame(width: 50, height: 50)
                            .shadow(color: profile.accent.color.opacity(0.32), radius: 8, y: 3)
                        Image(systemName: profile.icon)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .buttonStyle(.plain)
                .help("修改图标与主题色")
                .popover(isPresented: $showAppearancePopover) {
                    appearancePicker
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        TextField("配置名称", text: $profile.name)
                            .textFieldStyle(.plain)
                            .font(.system(size: 19, weight: .bold))
                            .disabled(state.isActive)
                        StatusPill(state: state)
                    }
                    TextField("添加简短说明...", text: $profile.subtitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .disabled(state.isActive)
                }

                Spacer()

                HStack(spacing: 10) {
                    Button {
                        tunnelManager.testJumpChain(for: profile) { suggestedPy in
                            if profile.remotePython.trimmingCharacters(in: .whitespaces).isEmpty {
                                profile.remotePython = suggestedPy
                            }
                        }
                        showLogs = true
                    } label: {
                        if tunnelManager.testingProfileIds.contains(profile.id) {
                            ProgressView()
                                .controlSize(.small)
                                .frame(width: 14, height: 14)
                        } else {
                            Label("测试链路", systemImage: "antenna.radiowaves.left.and.right")
                                .font(.system(size: 12.5, weight: .medium))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(profile.hops.isEmpty || tunnelManager.testingProfileIds.contains(profile.id))
                    .help("通过免密 SSH 测试跳板连通性并探测终点机 Python 3")

                    Button {
                        tunnelManager.toggle(profile)
                        if !state.isActive {
                            showLogs = true
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: state.isActive ? "stop.fill" : "play.fill")
                                .font(.system(size: 12, weight: .bold))
                            Text(state.isActive ? "断开连接" : "立即连接")
                                .font(.system(size: 13.5, weight: .semibold))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .foregroundStyle(.white)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(state.isActive ? AppTheme.errorRed.gradient : profile.accent.color.gradient)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!state.isActive && !profile.validationErrors.isEmpty)
                    .keyboardShortcut("r", modifiers: .command)
                }
            }
        }
    }

    private var appearancePicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("主题色")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(ProfileAccent.allCases) { accent in
                    Circle()
                        .fill(accent.color.gradient)
                        .frame(width: 24, height: 24)
                        .overlay(
                            Circle()
                                .stroke(Color.primary, lineWidth: profile.accent == accent ? 2 : 0)
                                .padding(-3)
                        )
                        .onTapGesture { profile.accent = accent }
                }
            }

            Divider()

            Text("图标")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(34)), count: 4), spacing: 8) {
                ForEach(TunnelProfile.availableIcons, id: \.self) { iconName in
                    Button {
                        profile.icon = iconName
                    } label: {
                        Image(systemName: iconName)
                            .font(.system(size: 15))
                            .frame(width: 32, height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(profile.icon == iconName ? profile.accent.color.opacity(0.2) : Color.primary.opacity(0.05))
                            )
                            .foregroundStyle(profile.icon == iconName ? profile.accent.color : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
    }

    // MARK: - Validation / Error Banner

    @ViewBuilder
    private var validationBanner: some View {
        if case .failed(let message) = state {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.octagon.fill")
                    .foregroundStyle(AppTheme.errorRed)
                Text(message)
                    .font(.system(size: 12.5))
                    .lineLimit(3)
                Spacer()
                Button("查看日志") { showLogs = true }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(AppTheme.errorRed.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(AppTheme.errorRed.opacity(0.25), lineWidth: 1)
            )
        } else if !profile.validationErrors.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.orange)
                Text(profile.validationErrors.joined(separator: "；"))
                    .font(.system(size: 12.5))
                Spacer()
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.orange.opacity(0.10))
            )
        }
    }

    // MARK: - Advanced Options

    private var advancedOptionsCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 14) {
                Label("远端环境与高级选项", systemImage: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .semibold))

                // Remote Python
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("终点机 Python 3 路径 (--python)")
                            .font(.system(size: 12.5, weight: .medium))
                        Spacer()
                        HStack(spacing: 6) {
                            ForEach([("自动", ""), ("python3", "python3"), ("python3.6m", "python3.6m"), ("/usr/bin/python3", "/usr/bin/python3")], id: \.0) { label, val in
                                Button(label) {
                                    profile.remotePython = val
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .tint(profile.remotePython == val ? profile.accent.color : .secondary)
                                .disabled(state.isActive)
                            }
                        }
                    }

                    TextField("留空自动探测，例如 python3 或 /usr/bin/python3.6m", text: $profile.remotePython)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                        .disabled(state.isActive)
                }

                Divider()

                HStack(spacing: 24) {
                    Toggle(isOn: $profile.forwardDNS) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("转发 DNS 请求 (--dns)")
                                .font(.system(size: 12.5, weight: .medium))
                            Text("通过远端跳板解析内网域名")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(state.isActive)

                    Toggle(isOn: $profile.autoNets) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动路由远端网段 (-N)")
                                .font(.system(size: 12.5, weight: .medium))
                            Text("自动拉取终点机路由表")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(state.isActive)

                    Spacer()
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("额外 sshuttle 参数（可选）")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("例如：-v --no-latency-control", text: $profile.extraArgs)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .disabled(state.isActive)
                }
            }
        }
    }

    // MARK: - Command Preview

    private var commandPreviewCard: some View {
        let cmd = SshuttleCommandBuilder.buildDisplayCommand(for: profile)
        return CardContainer(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("等效命令预览", systemImage: "terminal")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(cmd, forType: .string)
                        copiedCommand = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copiedCommand = false
                        }
                    } label: {
                        Label(copiedCommand ? "已复制" : "复制命令", systemImage: copiedCommand ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Text(cmd)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.primary.opacity(0.04))
                    )
            }
        }
    }

    // MARK: - Live Log Console Drawer

    private var logConsoleDrawer: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showLogs.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showLogs ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                        Image(systemName: "text.alignleft")
                            .font(.system(size: 11))
                        Text("运行日志")
                            .font(.system(size: 12, weight: .semibold))
                        if !profileLogs.isEmpty {
                            Text("\(profileLogs.count)")
                                .font(.system(size: 10, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.secondary.opacity(0.15)))
                        }
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                if showLogs && !profileLogs.isEmpty {
                    Button {
                        let allText = profileLogs.map { "[\(formatTime($0.timestamp))] \($0.message)" }.joined(separator: "\n")
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(allText, forType: .string)
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)

                    Button {
                        tunnelManager.clearLogs(for: profile.id)
                    } label: {
                        Label("清空", systemImage: "trash")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 8)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor))

            if showLogs {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            if profileLogs.isEmpty {
                                Text("点击「立即连接」或「测试链路」后，实时日志将显示在这里...")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(.secondary.opacity(0.7))
                                    .padding(.vertical, 8)
                            } else {
                                ForEach(profileLogs) { entry in
                                    HStack(alignment: .top, spacing: 8) {
                                        Text(formatTime(entry.timestamp))
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                        Text(entry.message)
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .foregroundStyle(color(for: entry.level))
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .id(entry.id)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                    .frame(height: 150)
                    .background(Color(nsColor: .textBackgroundColor))
                    .onChange(of: profileLogs.count) { _, _ in
                        if let lastId = profileLogs.last?.id {
                            withAnimation {
                                proxy.scrollTo(lastId, anchor: .bottom)
                            }
                        }
                    }
                }
            }
        }
    }

    private func color(for level: LogEntry.Level) -> Color {
        switch level {
        case .info: return .secondary
        case .success: return AppTheme.connectedGreen
        case .warning: return AppTheme.connectingAmber
        case .error: return AppTheme.errorRed
        case .output: return .primary
        }
    }

    private func formatTime(_ date: Date) -> String {
        Self.timeFormatter.string(from: date)
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()
}
