import SwiftUI

struct ActiveConnectionsView: View {
    @ObservedObject var store: ProfileStore
    @ObservedObject var tunnelManager: TunnelManager
    let onSelectProfile: (UUID) -> Void

    enum SessionTab: String, CaseIterable, Identifiable {
        case active = "当前活动"
        case history = "最近已关闭"
        var id: String { rawValue }
    }

    @State private var externalProcesses: [ExternalSshuttleProcess] = []
    @State private var isRefreshing: Bool = false
    @State private var sessionTab: SessionTab = .active
    @State private var filterText: String = ""
    @State private var currentPage: Int = 1
    @State private var pageSize: Int = 20

    private let pageSizeOptions = [20, 50, 100]

    private var activeProfiles: [TunnelProfile] {
        store.profiles.filter { tunnelManager.state(for: $0.id).isActive }
    }

    private var connectedProfiles: [TunnelProfile] {
        store.profiles.filter { tunnelManager.state(for: $0.id).isConnected }
    }

    private var totalTargetSubnets: Int {
        activeProfiles.reduce(0) { $0 + $1.enabledTargets.count }
    }

    private var activeTracked: [TrackedTunnelConnection] {
        tunnelManager.allActiveTrackedConnections
    }

    private var closedTracked: [TrackedTunnelConnection] {
        tunnelManager.allRecentClosedConnections
    }

    private var displayedSessions: [TrackedTunnelConnection] {
        let base = sessionTab == .active ? activeTracked : closedTracked
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { conn in
            let pName = profile(for: conn.profileId)?.name.lowercased() ?? ""
            return conn.remoteIP.contains(q)
                || conn.remotePort.contains(q)
                || conn.sourceEndpoint.contains(q)
                || conn.targetLabel.lowercased().contains(q)
                || pName.contains(q)
        }
    }

    private struct EndpointSummary: Identifiable {
        var id: String { endpoint }
        let endpoint: String
        let label: String
        let count: Int
    }

    private var groupedActiveEndpoints: [EndpointSummary] {
        var map: [String: (label: String, count: Int)] = [:]
        for conn in activeTracked {
            let key = conn.destinationEndpoint
            let prev = map[key]
            map[key] = (label: prev?.label.isEmpty == false ? prev!.label : conn.targetLabel, count: (prev?.count ?? 0) + 1)
        }
        return map.map { EndpointSummary(endpoint: $0.key, label: $0.value.label, count: $0.value.count) }
            .sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.endpoint < $1.endpoint
            }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                headerBar
                summaryStatsRow
                activeTunnelsSection
                liveTCPSessionsSection
                if !externalProcesses.isEmpty {
                    externalSessionsSection
                }
            }
            .padding(20)
        }
        .background(AppTheme.canvasBackground)
        .onAppear {
            refreshExternalProcesses()
        }
        .onChange(of: tunnelManager.activeCount) { _, _ in
            refreshExternalProcesses()
        }
        .onChange(of: sessionTab) { _, _ in
            currentPage = 1
        }
        .onChange(of: filterText) { _, _ in
            currentPage = 1
        }
        .onChange(of: pageSize) { _, _ in
            currentPage = 1
        }
    }

    private func profile(for id: UUID) -> TunnelProfile? {
        store.profiles.first(where: { $0.id == id })
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("已建立的连接")
                    .font(.system(size: 20, weight: .bold))
                Text("实时追踪通过 sshuttle 隧道建立的所有 TCP 连接与运行中通道（零延迟事件流）")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                refreshExternalProcesses()
            } label: {
                Label("刷新外部进程", systemImage: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(isRefreshing)

            if !activeProfiles.isEmpty {
                Button {
                    for p in activeProfiles {
                        tunnelManager.disconnect(profileId: p.id)
                    }
                } label: {
                    Label("全部断开", systemImage: "stop.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(AppTheme.errorRed.gradient))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Summary Cards

    private var summaryStatsRow: some View {
        HStack(spacing: 12) {
            statCard(
                icon: "network.badge.shield.half.filled",
                title: "运行中隧道",
                value: "\(connectedProfiles.count + externalProcesses.count)",
                subtitle: externalProcesses.isEmpty ? "全部由本应用托管" : "含 \(externalProcesses.count) 个外部终端隧道",
                tint: (connectedProfiles.count + externalProcesses.count) > 0 ? AppTheme.connectedGreen : .secondary
            )

            statCard(
                icon: "target",
                title: "已路由目标网段",
                value: "\(totalTargetSubnets)",
                subtitle: activeProfiles.isEmpty ? "当前无活动路由" : "覆盖 \(activeProfiles.count) 个隧道配置",
                tint: totalTargetSubnets > 0 ? Color(red: 0.25, green: 0.45, blue: 0.96) : .secondary
            )

            statCard(
                icon: "arrow.left.arrow.right.circle.fill",
                title: "实时转发连接",
                value: "\(activeTracked.count)",
                subtitle: "涉及 \(groupedActiveEndpoints.count) 个目标端点 · 历史 \(closedTracked.count) 条",
                tint: activeTracked.isEmpty ? .secondary : Color(red: 0.08, green: 0.68, blue: 0.68)
            )
        }
    }

    private func statCard(icon: String, title: String, value: String, subtitle: String, tint: Color) -> some View {
        CardContainer(padding: 14) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(tint.opacity(0.14))
                        .frame(width: 42, height: 42)
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(tint)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(value)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Section 1: Active Tunnels

    private var activeTunnelsSection: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("活动隧道", systemImage: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 14, weight: .semibold))
                    Text("\(activeProfiles.count)")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(AppTheme.connectedGreen.opacity(0.16)))
                        .foregroundStyle(AppTheme.connectedGreen)
                    Spacer()
                }

                if activeProfiles.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "bolt.horizontal.circle")
                            .font(.system(size: 28))
                            .foregroundStyle(.tertiary)
                        Text("当前没有正在运行的隧道")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                        if !store.profiles.isEmpty {
                            HStack(spacing: 8) {
                                ForEach(store.profiles.prefix(3)) { profile in
                                    Button {
                                        tunnelManager.connect(profile)
                                    } label: {
                                        Label("启动「\(profile.name)」", systemImage: "play.fill")
                                            .font(.system(size: 12, weight: .medium))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                } else {
                    VStack(spacing: 10) {
                        ForEach(activeProfiles) { profile in
                            activeTunnelCard(for: profile)
                        }
                    }
                }
            }
        }
    }

    private func activeTunnelCard(for profile: TunnelProfile) -> some View {
        let st = tunnelManager.state(for: profile.id)
        let pid = tunnelManager.processPID(for: profile.id)
        let connCount = tunnelManager.activeTrackedConnections(for: profile.id).count

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(profile.accent.color.gradient)
                        .frame(width: 38, height: 38)
                    Image(systemName: profile.icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(profile.name)
                            .font(.system(size: 14, weight: .bold))
                        StatusPill(state: st)
                        if let pid {
                            Text("PID \(pid)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
                                .foregroundStyle(.secondary)
                        }
                        if connCount > 0 {
                            Text("\(connCount) 个转发连接")
                                .font(.system(size: 10.5, weight: .medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.teal.opacity(0.15)))
                                .foregroundStyle(.teal)
                        }
                    }

                    HStack(spacing: 4) {
                        Text("本机")
                            .foregroundStyle(.secondary)
                        ForEach(profile.hops) { hop in
                            Image(systemName: "arrow.right")
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                            Text(hop.displayAddress)
                                .foregroundStyle(.primary)
                        }
                    }
                    .font(.system(size: 11.5, design: .monospaced))
                }

                Spacer()

                HStack(spacing: 8) {
                    Button("配置详情") {
                        onSelectProfile(profile.id)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        tunnelManager.disconnect(profileId: profile.id)
                    } label: {
                        Label("断开", systemImage: "stop.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppTheme.errorRed)
                    }
                    .buttonStyle(.bordered)
                    .tint(AppTheme.errorRed)
                    .controlSize(.small)
                }
            }

            if !profile.enabledTargets.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Text("路由目标:")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        ForEach(profile.enabledTargets) { target in
                            HStack(spacing: 4) {
                                Text(target.normalizedCIDR)
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                if !target.label.isEmpty {
                                    Text("· \(target.label)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6).fill(profile.accent.color.opacity(0.10)))
                            .foregroundStyle(profile.accent.color)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.025))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(st.isConnected ? AppTheme.connectedGreen.opacity(0.35) : AppTheme.subtleBorder, lineWidth: 1)
        )
    }

    // MARK: - Section 2: Real-Time Forwarded TCP Sessions

    private var liveTCPSessionsSection: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Label("隧道转发的 TCP 连接", systemImage: "arrow.left.arrow.right")
                        .font(.system(size: 14, weight: .semibold))

                    Picker("", selection: $sessionTab) {
                        Text("当前活动 (\(activeTracked.count))").tag(SessionTab.active)
                        Text("最近已关闭 (\(closedTracked.count))").tag(SessionTab.history)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 240)

                    Spacer()

                    if sessionTab == .history && !closedTracked.isEmpty {
                        Button("清空历史") {
                            tunnelManager.clearClosedHistory()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextField("过滤 IP / 端口 / 标签...", text: $filterText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(width: 195)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.05)))
                }

                // Aggregated endpoint summary chips when active connections exist (capped to top 15 for speed)
                if sessionTab == .active && !groupedActiveEndpoints.isEmpty {
                    let topEndpoints = Array(groupedActiveEndpoints.prefix(15))
                    let hiddenCount = max(0, groupedActiveEndpoints.count - topEndpoints.count)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Text("命中目标汇总:")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            ForEach(topEndpoints) { item in
                                Button {
                                    filterText = item.endpoint
                                } label: {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(AppTheme.connectedGreen)
                                            .frame(width: 6, height: 6)
                                        Text(item.endpoint)
                                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                        if !item.label.isEmpty {
                                            Text(item.label)
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(.secondary)
                                        }
                                        Text("×\(item.count)")
                                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(AppTheme.connectedGreen.opacity(0.18)))
                                            .foregroundStyle(AppTheme.connectedGreen)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                                }
                                .buttonStyle(.plain)
                            }
                            if hiddenCount > 0 {
                                Text("+\(hiddenCount) 个目标")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.03)))
                            }
                            if !filterText.isEmpty {
                                Button("清除过滤") { filterText = "" }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.blue)
                            }
                        }
                    }
                }

                let allSessions = displayedSessions
                let totalCount = allSessions.count
                let totalPages = max(1, (totalCount + pageSize - 1) / pageSize)
                let safePage = min(max(1, currentPage), totalPages)
                let startIdx = (safePage - 1) * pageSize
                let endIdx = min(startIdx + pageSize, totalCount)
                let pagedSessions = startIdx < endIdx ? Array(allSessions[startIdx..<endIdx]) : []

                if allSessions.isEmpty {
                    VStack(spacing: 6) {
                        Text(activeProfiles.isEmpty
                             ? "启动隧道后，所有经过 sshuttle 转发的 TCP 连接都会实时显示在这里"
                             : (sessionTab == .active ? "当前暂无活动转发连接，发起请求后将即时出现" : "暂无已关闭的连接记录"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                } else {
                    VStack(spacing: 6) {
                        HStack(spacing: 10) {
                            Text("协议")
                                .frame(width: 44, alignment: .leading)
                            Text("来源端点")
                                .frame(width: 170, alignment: .leading)
                            Text("目标地址 : 端口")
                                .frame(minWidth: 200, alignment: .leading)
                            Text(sessionTab == .active ? "持续时长" : "建立 / 时长")
                                .frame(width: 105, alignment: .trailing)
                            Spacer()
                            Text("所属隧道")
                                .frame(width: 130, alignment: .trailing)
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)

                        LazyVStack(spacing: 6) {
                            ForEach(pagedSessions) { conn in
                                let prof = profile(for: conn.profileId)
                                let accent = prof?.accent.color ?? .indigo

                                HStack(spacing: 10) {
                                    Text(conn.protocolName)
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill((conn.isActive ? AppTheme.connectedGreen : Color.secondary).opacity(0.15)))
                                        .foregroundStyle(conn.isActive ? AppTheme.connectedGreen : .secondary)
                                        .frame(width: 44, alignment: .leading)

                                    Text(conn.sourceEndpoint)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .frame(width: 170, alignment: .leading)

                                    HStack(spacing: 6) {
                                        Image(systemName: "arrow.right")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(conn.isActive ? AppTheme.connectedGreen : .secondary)
                                        Text(conn.destinationEndpoint)
                                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                            .textSelection(.enabled)
                                        if !conn.targetLabel.isEmpty {
                                            Text(conn.targetLabel)
                                                .font(.system(size: 10.5))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.05)))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .frame(minWidth: 200, alignment: .leading)

                                    LiveDurationCell(openedAt: conn.openedAt, closedAt: conn.closedAt)
                                        .frame(width: 105, alignment: .trailing)

                                    Spacer()

                                    Button {
                                        onSelectProfile(conn.profileId)
                                    } label: {
                                        Text(prof?.name ?? "已删除配置")
                                            .font(.system(size: 11, weight: .medium))
                                            .lineLimit(1)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Capsule().fill(accent.opacity(0.14)))
                                            .foregroundStyle(accent)
                                    }
                                    .buttonStyle(.plain)
                                    .frame(maxWidth: 130, alignment: .trailing)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.025)))
                            }
                        }

                        Divider()
                            .padding(.top, 4)

                        // Pagination Footer Bar
                        HStack(spacing: 12) {
                            Text("显示 \(startIdx + 1)–\(endIdx) 条，共 \(totalCount) 条")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()

                            HStack(spacing: 4) {
                                Text("每页")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                Picker("", selection: $pageSize) {
                                    ForEach(pageSizeOptions, id: \.self) { size in
                                        Text("\(size) 条").tag(size)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .controlSize(.small)
                                .frame(width: 78)
                            }

                            Spacer()

                            HStack(spacing: 6) {
                                Button {
                                    currentPage = 1
                                } label: {
                                    Image(systemName: "chevron.left.2")
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(safePage <= 1)
                                .help("首页")

                                Button {
                                    currentPage = max(1, safePage - 1)
                                } label: {
                                    Label("上一页", systemImage: "chevron.left")
                                        .font(.system(size: 11.5, weight: .medium))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(safePage <= 1)

                                Text("第 \(safePage) / \(totalPages) 页")
                                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                                    .monospacedDigit()
                                    .padding(.horizontal, 6)

                                Button {
                                    currentPage = min(totalPages, safePage + 1)
                                } label: {
                                    HStack(spacing: 3) {
                                        Text("下一页")
                                        Image(systemName: "chevron.right")
                                    }
                                    .font(.system(size: 11.5, weight: .medium))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(safePage >= totalPages)

                                Button {
                                    currentPage = totalPages
                                } label: {
                                    Image(systemName: "chevron.right.2")
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(safePage >= totalPages)
                                .help("末页")
                            }
                        }
                        .padding(.top, 2)
                    }
                }
            }
        }
    }

    // MARK: - Section 3: External Terminal sshuttle Processes

    private var externalSessionsSection: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("外部终端启动的 sshuttle 进程", systemImage: "terminal")
                        .font(.system(size: 14, weight: .semibold))
                    Text("\(externalProcesses.count)")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.orange.opacity(0.16)))
                        .foregroundStyle(.orange)
                    Spacer()
                }

                ForEach(externalProcesses) { ext in
                    HStack(spacing: 10) {
                        Text("PID \(ext.pid)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.14)))
                            .foregroundStyle(.orange)

                        Text(ext.elapsed)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)

                        Text(ext.command)
                            .font(.system(size: 11.5, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)

                        Spacer()

                        Button("停止") {
                            tunnelManager.stopExternalProcess(pid: ext.pid)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                                refreshExternalProcesses()
                            }
                        }
                        .buttonStyle(.bordered)
                        .tint(AppTheme.errorRed)
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.05)))
                }
            }
        }
    }

    private func refreshExternalProcesses() {
        guard !isRefreshing else { return }
        isRefreshing = true
        let owned = tunnelManager.ownedPIDs

        Task {
            let resolvedExts = await ConnectionInspector.fetchExternalSshuttleProcesses(ownedPIDs: owned)
            await MainActor.run {
                self.externalProcesses = resolvedExts
                self.isRefreshing = false
            }
        }
    }
}

/// Isolated lightweight duration text so ticking active rows never forces the parent view to re-layout.
private struct LiveDurationCell: View {
    let openedAt: Date
    let closedAt: Date?

    var body: some View {
        if let closedAt {
            Text(Self.formatDuration(from: openedAt, to: closedAt))
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(Self.formatDuration(from: openedAt, to: context.date))
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private static func formatDuration(from start: Date, to end: Date) -> String {
        let secs = max(0, Int(end.timeIntervalSince(start)))
        let h = secs / 3600
        let m = (secs % 3600) / 60
        let s = secs % 60
        if h > 0 {
            return String(format: "%02d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
