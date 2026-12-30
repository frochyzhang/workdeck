import SwiftUI
import AppKit

struct MenuBarView: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var store: ProfileStore
    @ObservedObject var tunnelManager: TunnelManager
    @ObservedObject var dnsManager: DNSSwitcherManager
    @ObservedObject var printManager: CloudPrintManager
    @ObservedObject var releaseManager: ReleaseManager
    @ObservedObject var updateManager: UpdateManager
    @ObservedObject var router: NavigationRouter

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top bar
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("WorkDeck")
                        .font(.system(size: 13.5, weight: .bold))
                    Text(tunnelManager.activeCount > 0 ? "已建立 \(tunnelManager.activeCount) 条 sshuttle 隧道" : "隧道 · DNS · 云打印 · 发布")
                        .font(.system(size: 11))
                        .foregroundStyle(tunnelManager.activeCount > 0 ? AppTheme.connectedGreen : .secondary)
                }
                Spacer()
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                } label: {
                    Text("主界面")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(12)

            Divider()

            // Quick DNS Switch Section
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Label("DNS 解析", systemImage: dnsManager.state.iconSymbol)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(dnsManager.state.badgeColor)
                    Spacer()
                    Text(dnsManager.state == .proxy ? dnsManager.config.proxyIP : (dnsManager.state == .domain ? dnsManager.config.domainIP : dnsManager.state.shortLabel))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    dnsMiniButton("代理", active: dnsManager.state == .proxy, tint: Color(red: 0.14, green: 0.52, blue: 0.96)) {
                        dnsManager.switchToProxy()
                    }
                    dnsMiniButton("域名", active: dnsManager.state == .domain, tint: AppTheme.connectedGreen) {
                        dnsManager.switchToDomain()
                    }
                    dnsMiniButton("移除", active: dnsManager.state == .unset, tint: .orange) {
                        dnsManager.removeManagedOverrides()
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .onAppear {
                dnsManager.refresh()
            }

            Divider()

            // Quick Cloud Print Strip
            HStack(spacing: 8) {
                Image(systemName: "printer.filled.and.paper")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(printManager.serverOnline ? Color(red: 0.14, green: 0.52, blue: 0.96) : .secondary)

                VStack(alignment: .leading, spacing: 1) {
                    Text(printManager.loggedIn ? "云打印 · \(printManager.username)" : "云打印")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(printManager.loggedIn
                         ? "\(printManager.jobs.count) 个待打印任务 (\(printManager.serverOnline ? "在线" : "离线"))"
                         : (printManager.serverOnline ? "在线 · 点击打开登录" : "服务器离线"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if printManager.loggedIn {
                    Button {
                        Task { await printManager.refreshQueue() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(printManager.isLoading)
                    .help("刷新云打印队列")
                }

                Button("队列") {
                    router.selection = .cloudPrint
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider()

            // Quick Service Release Strip
            HStack(spacing: 8) {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(red: 0.42, green: 0.30, blue: 0.94))

                VStack(alignment: .leading, spacing: 1) {
                    Text("服务发布 · \(releaseManager.selectedEnvironment?.label ?? "SIT")")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(releaseManager.taskState.isRunning
                         ? releaseManager.taskState.badgeText
                         : (releaseManager.statusItems.isEmpty
                            ? "一键构建 · 共享拉包 · 多机重启"
                            : "运行中 \(releaseManager.runningCount) · 已停止 \(releaseManager.stoppedCount)"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(releaseManager.taskState.isRunning ? AppTheme.connectingAmber : .secondary)
                        .lineLimit(1)
                }

                Spacer()

                Button("发布台") {
                    router.selection = .serviceRelease
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider()

            // Tunnels List
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(store.profiles) { profile in
                        let st = tunnelManager.state(for: profile.id)
                        HStack(spacing: 10) {
                            PulsingStatusDot(state: st, size: 7)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .lineLimit(1)
                                Text(summaryLine(for: profile))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer()

                            Button {
                                tunnelManager.toggle(profile)
                            } label: {
                                Text(st.isActive ? "断开" : "连接")
                                    .font(.system(size: 11, weight: .semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule()
                                            .fill(st.isActive ? AppTheme.errorRed.opacity(0.16) : profile.accent.color.opacity(0.16))
                                    )
                                    .foregroundStyle(st.isActive ? AppTheme.errorRed : profile.accent.color)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.03)))
                    }
                }
                .padding(10)
            }
            .frame(maxHeight: 240)

            Divider()

            HStack {
                if let rel = updateManager.phase.availableRelease {
                    Button {
                        updateManager.showUpdateSheet = true
                        NSApp.activate(ignoringOtherApps: true)
                        openWindow(id: "main")
                    } label: {
                        Label("更新 v\(rel.version)", systemImage: "arrow.down.circle.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.14, green: 0.52, blue: 0.96))
                    }
                    .buttonStyle(.plain)
                } else if tunnelManager.activeCount > 0 {
                    Button("全部断开") {
                        for profile in store.profiles where tunnelManager.state(for: profile.id).isActive {
                            tunnelManager.disconnect(profileId: profile.id)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.errorRed)
                } else {
                    Button("检查更新") {
                        NSApp.activate(ignoringOtherApps: true)
                        openWindow(id: "main")
                        Task { await updateManager.checkForUpdates(userInitiated: true) }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Button("退出 WorkDeck") {
                    tunnelManager.disconnectAllAndWait()
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .frame(width: 325)
    }

    private func dnsMiniButton(_ title: String, active: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if active {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(active ? tint.opacity(0.18) : Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(active ? tint.opacity(0.45) : Color.clear, lineWidth: 1))
            .foregroundStyle(active ? tint : .primary)
        }
        .buttonStyle(.plain)
        .disabled(dnsManager.isBusy)
    }

    private func summaryLine(for profile: TunnelProfile) -> String {
        let hopsText = profile.hops.map(\.host).filter { !$0.isEmpty }.joined(separator: " → ")
        if hopsText.isEmpty {
            return "未配置跳板机"
        }
        return hopsText
    }
}
