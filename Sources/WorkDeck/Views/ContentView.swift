import SwiftUI

enum SidebarSelection: Hashable {
    case activeConnections
    case dnsSwitcher
    case cloudPrint
    case serviceRelease
    case profile(UUID)
}

@MainActor
final class NavigationRouter: ObservableObject {
    @Published var selection: SidebarSelection?
}

struct ContentView: View {
    @ObservedObject var store: ProfileStore
    @ObservedObject var tunnelManager: TunnelManager
    @ObservedObject var dnsManager: DNSSwitcherManager
    @ObservedObject var printManager: CloudPrintManager
    @ObservedObject var releaseManager: ReleaseManager
    @ObservedObject var updateManager: UpdateManager
    @ObservedObject var router: NavigationRouter

    @State private var searchText: String = ""
    @State private var sudoAlertTitle: String = ""
    @State private var sudoAlertMessage: String = ""
    @State private var showSudoAlert: Bool = false

    private var filteredProfiles: [TunnelProfile] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.profiles }
        return store.profiles.filter { profile in
            profile.name.lowercased().contains(q)
                || profile.subtitle.lowercased().contains(q)
                || profile.hops.contains(where: { $0.host.lowercased().contains(q) })
                || profile.targets.contains(where: { $0.address.lowercased().contains(q) || $0.label.lowercased().contains(q) })
        }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 245, ideal: 268, max: 320)
        } detail: {
            switch router.selection {
            case .activeConnections:
                ActiveConnectionsView(
                    store: store,
                    tunnelManager: tunnelManager,
                    onSelectProfile: { id in
                        store.selectedProfileId = id
                        router.selection = .profile(id)
                    }
                )
            case .dnsSwitcher:
                DNSSwitcherView(dnsManager: dnsManager)
            case .cloudPrint:
                CloudPrintView(vm: printManager)
            case .serviceRelease:
                ReleaseView(vm: releaseManager)
            case .profile(let selectedId):
                if let idx = store.profiles.firstIndex(where: { $0.id == selectedId }) {
                    ProfileDetailView(
                        profile: Binding(
                            get: { store.profiles[idx] },
                            set: { store.update($0) }
                        ),
                        tunnelManager: tunnelManager
                    )
                } else {
                    emptyDetail
                }
            case .none:
                if let firstId = store.profiles.first?.id,
                   let idx = store.profiles.firstIndex(where: { $0.id == firstId }) {
                    ProfileDetailView(
                        profile: Binding(
                            get: { store.profiles[idx] },
                            set: { store.update($0) }
                        ),
                        tunnelManager: tunnelManager
                    )
                } else {
                    emptyDetail
                }
            }
        }
        .onAppear {
            if router.selection == nil, let id = store.selectedProfileId ?? store.profiles.first?.id {
                router.selection = .profile(id)
            }
        }
        .onChange(of: store.selectedProfileId) { _, newId in
            if let newId {
                router.selection = .profile(newId)
            }
        }
        .onChange(of: router.selection) { _, newSel in
            if case .profile(let id) = newSel {
                store.selectedProfileId = id
            }
        }
        .sheet(item: $tunnelManager.activePrompt) { prompt in
            InteractivePromptSheet(
                prompt: prompt,
                onSubmit: { response in
                    tunnelManager.submitPromptResponse(response)
                },
                onCancel: {
                    tunnelManager.cancelPrompt()
                }
            )
        }
        .sheet(isPresented: $updateManager.showUpdateSheet) {
            UpdateSheet(updateManager: updateManager, tunnelManager: tunnelManager)
        }
        .alert(sudoAlertTitle, isPresented: $showSudoAlert) {
            Button("好的", role: .cancel) {}
        } message: {
            Text(sudoAlertMessage)
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            // App Brand Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Color(red: 0.30, green: 0.36, blue: 0.96), Color(red: 0.08, green: 0.70, blue: 0.72)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .frame(width: 30, height: 30)
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("WorkDeck")
                        .font(.system(size: 14.5, weight: .bold))
                    Text(tunnelManager.activeCount > 0 ? "\(tunnelManager.activeCount) 条隧道运行中" : "隧道 · DNS · 云打印 · 发布")
                        .font(.system(size: 10.5))
                        .foregroundStyle(tunnelManager.activeCount > 0 ? AppTheme.connectedGreen : .secondary)
                }

                Spacer()

                Button {
                    _ = store.addProfile()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("新建隧道配置")
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            // Search box
            if store.profiles.count > 2 || !searchText.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("搜索通道、IP、跳板...", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }

            // Profile list
            List(selection: $router.selection) {
                Section("工作台") {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill((tunnelManager.activeOrConnectingCount > 0 ? AppTheme.connectedGreen : Color.secondary).opacity(0.15))
                                .frame(width: 30, height: 30)
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(tunnelManager.activeOrConnectingCount > 0 ? AppTheme.connectedGreen : .secondary)
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            Text("已建立的连接")
                                .font(.system(size: 13, weight: .semibold))
                            Text(tunnelManager.activeCount > 0 ? "\(tunnelManager.activeCount) 条活动隧道" : "查看活动隧道与 TCP")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        if tunnelManager.activeOrConnectingCount > 0 {
                            Text("\(tunnelManager.activeOrConnectingCount)")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(AppTheme.connectedGreen))
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(SidebarSelection.activeConnections)

                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(dnsManager.state.badgeColor.opacity(0.15))
                                .frame(width: 30, height: 30)
                            Image(systemName: dnsManager.state.iconSymbol)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(dnsManager.state.badgeColor)
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            Text("DNS 解析切换")
                                .font(.system(size: 13, weight: .semibold))
                            Text(dnsManager.state == .proxy ? dnsManager.config.proxyIP : (dnsManager.state == .domain ? dnsManager.config.domainIP : "管理 /etc/hosts"))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Text(dnsManager.state.shortLabel)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(dnsManager.state.badgeColor.opacity(0.16)))
                            .foregroundStyle(dnsManager.state.badgeColor)
                    }
                    .padding(.vertical, 3)
                    .tag(SidebarSelection.dnsSwitcher)

                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill((printManager.serverOnline ? Color(red: 0.14, green: 0.52, blue: 0.96) : Color.secondary).opacity(0.15))
                                .frame(width: 30, height: 30)
                            Image(systemName: "printer.filled.and.paper")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(printManager.serverOnline ? Color(red: 0.14, green: 0.52, blue: 0.96) : .secondary)
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            Text("云打印")
                                .font(.system(size: 13, weight: .semibold))
                            Text(printManager.loggedIn ? "\(printManager.username) · \(printManager.serverIP)" : (printManager.serverOnline ? "在线 · 未登录" : "服务器离线"))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        if printManager.loggedIn && !printManager.jobs.isEmpty {
                            Text("\(printManager.jobs.count)")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color(red: 0.14, green: 0.52, blue: 0.96)))
                                .foregroundStyle(.white)
                        } else {
                            Circle()
                                .fill(printManager.serverOnline ? AppTheme.connectedGreen : Color.secondary.opacity(0.4))
                                .frame(width: 7, height: 7)
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(SidebarSelection.cloudPrint)

                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(red: 0.42, green: 0.30, blue: 0.94).opacity(0.15))
                                .frame(width: 30, height: 30)
                            Image(systemName: "shippingbox.fill")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Color(red: 0.42, green: 0.30, blue: 0.94))
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            Text("服务发布")
                                .font(.system(size: 13, weight: .semibold))
                            Text(releaseManager.taskState.isRunning
                                 ? releaseManager.taskState.badgeText
                                 : "\(releaseManager.selectedEnvironment?.label ?? "SIT") · 一键发布与重启")
                                .font(.system(size: 10.5))
                                .foregroundStyle(releaseManager.taskState.isRunning ? AppTheme.connectingAmber : .secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        if releaseManager.taskState.isRunning {
                            ProgressView().controlSize(.small).scaleEffect(0.65)
                        } else if let env = releaseManager.selectedEnvironment {
                            Text(env.label)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color(red: 0.42, green: 0.30, blue: 0.94).opacity(0.14)))
                                .foregroundStyle(Color(red: 0.42, green: 0.30, blue: 0.94))
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(SidebarSelection.serviceRelease)
                }

                Section("隧道配置") {
                    ForEach(filteredProfiles) { profile in
                        SidebarProfileRow(
                            profile: profile,
                            state: tunnelManager.state(for: profile.id),
                            onToggle: { tunnelManager.toggle(profile) }
                        )
                        .tag(SidebarSelection.profile(profile.id))
                        .contextMenu {
                            let isActive = tunnelManager.state(for: profile.id).isActive
                            Button(isActive ? "断开连接" : "立即连接") {
                                tunnelManager.toggle(profile)
                            }
                            Divider()
                            Button("复制配置") {
                                store.duplicate(profile)
                            }
                            Button("删除配置", role: .destructive) {
                                if isActive {
                                    tunnelManager.disconnect(profileId: profile.id)
                                }
                                store.delete(profile.id)
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            // Footer utility bar
            VStack(spacing: 8) {
                if tunnelManager.sshuttlePath == nil {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text("未检测到 sshuttle，请运行 brew install sshuttle")
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack(spacing: 8) {
                    Button {
                        if tunnelManager.passwordlessSudoConfigured {
                            sudoAlertTitle = "已配置免密 sudo"
                            sudoAlertMessage = "检测到 /etc/sudoers.d/sshuttle_auto 已存在，启动隧道时无需输入本机 sudo 密码。"
                            showSudoAlert = true
                        } else {
                            let res = tunnelManager.installPasswordlessSudo()
                            sudoAlertTitle = res.success ? "配置成功" : "配置未完成"
                            sudoAlertMessage = res.message
                            showSudoAlert = true
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tunnelManager.passwordlessSudoConfigured ? "checkmark.shield.fill" : "lock.shield")
                                .font(.system(size: 11.5))
                            Text(tunnelManager.passwordlessSudoConfigured ? "免密 sudo 已就绪" : "配置免密 sudo")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(tunnelManager.passwordlessSudoConfigured ? AppTheme.connectedGreen.opacity(0.13) : Color.orange.opacity(0.14))
                        )
                        .foregroundStyle(tunnelManager.passwordlessSudoConfigured ? AppTheme.connectedGreen : .orange)
                    }
                    .buttonStyle(.plain)
                    .help("一键将 sshuttle 加入 /etc/sudoers.d/sshuttle_auto，连接时免输本机密码")

                    Menu {
                        Button {
                            Task { await updateManager.checkForUpdates(userInitiated: true) }
                        } label: {
                            Label("检查更新 (v\(updateManager.currentVersion))...", systemImage: "arrow.down.circle")
                        }
                        Divider()
                        Button {
                            _ = store.importProfiles()
                        } label: {
                            Label("导入配置 (JSON)...", systemImage: "square.and.arrow.down")
                        }
                        Button {
                            store.exportProfiles()
                        } label: {
                            Label("导出全部配置 (JSON)...", systemImage: "square.and.arrow.up")
                        }
                        Divider()
                        Button {
                            tunnelManager.refreshSudoersStatus()
                        } label: {
                            Label("刷新环境检测", systemImage: "arrow.clockwise")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 15))
                            .frame(width: 28, height: 26)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 28)
                }

                // Version & Update Status Bar
                Button {
                    if updateManager.hasUpdateAvailable {
                        updateManager.showUpdateSheet = true
                    } else {
                        Task { await updateManager.checkForUpdates(userInitiated: true) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if let rel = updateManager.phase.availableRelease {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11, weight: .semibold))
                            Text("发现新版本 v\(rel.version)")
                                .font(.system(size: 11, weight: .semibold))
                            Spacer()
                            Text("去更新")
                                .font(.system(size: 10.5, weight: .semibold))
                        } else {
                            Image(systemName: "arrow.down.circle")
                                .font(.system(size: 11))
                            Text("v\(updateManager.currentVersion)")
                                .font(.system(size: 11, design: .monospaced))
                            Spacer()
                            Text(updateManager.phase == .checking ? "检查中..." : "检查更新")
                                .font(.system(size: 10.5))
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(updateManager.hasUpdateAvailable
                                  ? Color(red: 0.14, green: 0.52, blue: 0.96).opacity(0.16)
                                  : Color.primary.opacity(0.04))
                    )
                    .foregroundStyle(updateManager.hasUpdateAvailable ? Color(red: 0.14, green: 0.52, blue: 0.96) : .secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(12)
        }
    }

    private var emptyDetail: some View {
        VStack(spacing: 14) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 42))
                .foregroundStyle(.tertiary)
            Text("选择一个隧道配置，或新建一条通道")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
            Button {
                _ = store.addProfile()
            } label: {
                Label("新建隧道配置", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SidebarProfileRow: View {
    let profile: TunnelProfile
    let state: ConnectionState
    let onToggle: () -> Void

    @State private var hovered = false

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(profile.accent.color.opacity(state.isConnected ? 0.22 : 0.12))
                    .frame(width: 32, height: 32)
                Image(systemName: profile.icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(profile.accent.color)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(profile.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text("\(profile.hops.count) 跳 · \(profile.enabledTargets.count) 个目标")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if hovered || state.isActive {
                Button(action: onToggle) {
                    Image(systemName: state.isActive ? "stop.circle.fill" : "play.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(state.isActive ? AppTheme.errorRed : profile.accent.color)
                }
                .buttonStyle(.plain)
                .help(state.isActive ? "断开" : "连接")
            } else {
                PulsingStatusDot(state: state, size: 7)
            }
        }
        .padding(.vertical, 4)
        .onHover { hovered = $0 }
    }
}
