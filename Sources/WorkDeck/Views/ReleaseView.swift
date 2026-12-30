import SwiftUI
import AppKit

private enum ReleaseSubTab: String, CaseIterable, Identifiable {
    case nodes = "节点状态"
    case orchestrate = "发布编排"
    case console = "执行日志"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .nodes: return "server.rack"
        case .orchestrate: return "paperplane.fill"
        case .console: return "terminal.fill"
        }
    }
}

private enum NodeStatusFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case running = "运行中"
    case stopped = "已停止"
    var id: String { rawValue }
}

struct ReleaseView: View {
    @ObservedObject var vm: ReleaseManager

    @State private var activeTab: ReleaseSubTab = .nodes
    @State private var statusFilter: NodeStatusFilter = .all
    @State private var searchText: String = ""
    @State private var showConfirmRelease: Bool = false
    @State private var showConfirmBuildRun: Bool = false
    @State private var customDepModule: String = ""
    @State private var expandedDepEditorIDs: Set<UUID> = []
    @State private var overrideDepDrafts: [UUID: String] = [:]

    private var filteredStatus: [ServiceStatusItem] {
        var items = vm.statusItems
        switch statusFilter {
        case .all: break
        case .running: items = items.filter { $0.isRunning }
        case .stopped: items = items.filter { !$0.isRunning }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return items }
        return items.filter { item in
            item.service.lowercased().contains(q)
                || item.module.lowercased().contains(q)
                || item.host.lowercased().contains(q)
                || item.cluster.lowercased().contains(q)
                || item.version.lowercased().contains(q)
                || item.status.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar
            subTabBar

            switch activeTab {
            case .nodes:
                nodesDashboardTab
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .orchestrate:
                ScrollView {
                    controlCard
                        .padding(.bottom, 12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .console:
                consoleTab
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if activeTab != .console && (vm.taskState.isRunning || vm.taskState != .idle) {
                taskActivityBanner
            }
        }
        .padding(18)
        .background(AppTheme.canvasBackground)
        .onAppear {
            if vm.statusItems.isEmpty && !vm.isLoadingStatus && vm.cliPath != nil {
                Task {
                    await vm.loadTopology()
                    await vm.refreshStatus()
                }
            }
        }
        .sheet(isPresented: $vm.showSettingsSheet) {
            ReleaseSettingsSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showYAMLPreviewSheet) {
            YAMLPreviewSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showExcelImportSheet) {
            ExcelImportSheet(vm: vm)
        }
        .sheet(item: $vm.activeLogTarget, onDismiss: {
            vm.stopServiceLogStream()
        }) { target in
            ServiceLogSheet(vm: vm, target: target)
        }
        .alert("确认执行一键发布？", isPresented: $showConfirmRelease) {
            Button("取消", role: .cancel) {}
            Button("确认发布") {
                vm.runRelease()
                activeTab = .console
            }
        } message: {
            let envLabel = vm.selectedEnvironment?.label ?? vm.selectedEnvID.uppercased()
            let clusterLabel = vm.selectedCluster.isEmpty ? "全部集群" : vm.selectedCluster
            if vm.mode == .single {
                Text("将在 \(envLabel) (\(clusterLabel)) 执行完整发布：\(vm.selectedModule) @ \(vm.versionText)（分支: \(vm.branchText)）。")
            } else {
                Text("将在 \(envLabel) (\(clusterLabel)) 执行编排发布：\(vm.enabledDependencyCount) 个公共依赖 + \(vm.enabledServiceCount) 个业务服务（构建 → 共享拉包 → 目标机重启）。")
            }
        }
        .alert("确认执行仅构建 (make run)？", isPresented: $showConfirmBuildRun) {
            Button("取消", role: .cancel) {}
            Button("开始构建") {
                vm.runBuildSubcommand("run", label: "构建(run)")
                activeTab = .console
            }
        } message: {
            if vm.mode == .single {
                Text("将对 \(vm.selectedModule) @ \(vm.versionText) 执行 MR/Tag/Jenkins 构建并等待完成（不执行制品拉包和目标机重启）。")
            } else {
                Text("将对 \(vm.enabledDependencyCount) 个公共依赖和 \(vm.enabledServiceCount) 个业务服务执行完整构建链（不执行制品拉包和目标机重启）。")
            }
        }
    }

    // MARK: - Sub-Tab Bar & Activity Banner

    private var subTabBar: some View {
        HStack(spacing: 6) {
            ForEach(ReleaseSubTab.allCases) { tab in
                let isSelected = activeTab == tab
                Button {
                    activeTab = tab
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(tab.rawValue)
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))

                        if tab == .nodes && !vm.statusItems.isEmpty {
                            Text("\(vm.runningCount)/\(vm.statusItems.count)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(isSelected ? Color.white.opacity(0.22) : AppTheme.connectedGreen.opacity(0.14)))
                                .foregroundStyle(isSelected ? .white : AppTheme.connectedGreen)
                        } else if tab == .orchestrate && vm.mode == .orchestrator && !vm.planItems.isEmpty {
                            Text("\(vm.enabledDependencyCount + vm.enabledServiceCount)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(isSelected ? Color.white.opacity(0.22) : Color(red: 0.42, green: 0.30, blue: 0.94).opacity(0.15)))
                                .foregroundStyle(isSelected ? .white : Color(red: 0.42, green: 0.30, blue: 0.94))
                        } else if tab == .console && vm.taskState.isRunning {
                            ProgressView().controlSize(.small).scaleEffect(0.6)
                        } else if tab == .console && !vm.logLines.isEmpty {
                            Circle()
                                .fill(vm.taskState.badgeColor)
                                .frame(width: 6, height: 6)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSelected ? Color(red: 0.36, green: 0.34, blue: 0.94) : Color.primary.opacity(0.05))
                    )
                    .foregroundStyle(isSelected ? .white : .primary)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            if activeTab == .nodes, let updated = vm.lastStatusUpdate {
                Text("上次刷新 \(updated.formatted(date: .omitted, time: .standard))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var taskActivityBanner: some View {
        HStack(spacing: 10) {
            if vm.taskState.isRunning {
                ProgressView().controlSize(.small).scaleEffect(0.75)
            } else {
                Circle().fill(vm.taskState.badgeColor).frame(width: 8, height: 8)
            }
            Text(vm.taskState.badgeText)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(vm.taskState.badgeColor)
            if let lastLine = vm.logLines.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                Text(lastLine)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button("查看执行日志") {
                activeTab = .console
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            if vm.taskState.isRunning {
                Button(role: .destructive) {
                    vm.cancelCurrentTask()
                } label: {
                    Text("停止")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(vm.taskState.badgeColor.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(vm.taskState.badgeColor.opacity(0.25), lineWidth: 1)
        )
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(
                        colors: [Color(red: 0.42, green: 0.30, blue: 0.94), Color(red: 0.16, green: 0.56, blue: 0.96)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .frame(width: 38, height: 38)
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("服务发布")
                        .font(.system(size: 18, weight: .bold))
                    if let artHost = vm.topology?.artifact_host, !artHost.isEmpty {
                        Text("共享包: \(artHost)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                            .foregroundStyle(.secondary)
                    }
                }
                Text("依赖/服务可视编排 · GitLab Tag · Jenkins 构建 · 共享制品拉包 · 多机启停")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !vm.environments.isEmpty {
                Picker("环境", selection: Binding(
                    get: { vm.selectedEnvID },
                    set: { vm.switchEnvironment($0) }
                )) {
                    ForEach(vm.environments) { env in
                        Text(env.label).tag(env.id)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: CGFloat(max(vm.environments.count, 2) * 58))
            }

            Picker("集群", selection: $vm.selectedCluster) {
                Text("全部集群").tag("")
                ForEach(vm.availableClusters, id: \.self) { cluster in
                    Text(cluster).tag(cluster)
                }
            }
            .labelsHidden()
            .frame(width: 112)
            .onChange(of: vm.selectedCluster) { _, _ in
                Task { await vm.refreshStatus() }
            }

            Button {
                Task { await vm.refreshStatus() }
            } label: {
                HStack(spacing: 5) {
                    if vm.isLoadingStatus {
                        ProgressView().controlSize(.small).scaleEffect(0.75)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                    Text("刷新状态")
                }
                .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .disabled(vm.isLoadingStatus)

            Button {
                vm.showSettingsSheet = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 13))
            }
            .buttonStyle(.bordered)
            .help("发布工作目录与配置")
        }
    }

    // MARK: - Control Card

    private var controlCard: some View {
        CardContainer(padding: 15) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Picker("发布模式", selection: $vm.mode) {
                        ForEach(ReleaseMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)

                    if vm.mode == .orchestrator {
                        Text("\(vm.enabledDependencyCount) 依赖 · \(vm.enabledServiceCount) 服务")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color(red: 0.42, green: 0.30, blue: 0.94).opacity(0.12)))
                            .foregroundStyle(Color(red: 0.42, green: 0.30, blue: 0.94))
                    }

                    Spacer()

                    Toggle("预演 Dry-Run", isOn: $vm.dryRun)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))

                    Toggle("跳过构建", isOn: $vm.skipBuild)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))

                    Toggle("跳过拉包", isOn: $vm.skipFetch)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                }

                if vm.mode == .single {
                    singleServiceForm
                } else {
                    visualOrchestratorSection
                }

                Divider()

                actionToolbar
            }
        }
    }

    private var singleServiceForm: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("服务模块")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Picker("", selection: $vm.selectedModule) {
                    ForEach(vm.availableModules, id: \.self) { mod in
                        Text(mod).tag(mod)
                    }
                }
                .labelsHidden()
                .frame(minWidth: 200)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("分支 (Branch)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("main", text: $vm.branchText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("版本号 (Tag)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("v1.2.0-beta.2", text: $vm.versionText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(width: 150)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("MR 编号(可选)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("留空跳过", text: $vm.mrNumberText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(width: 82)
            }
        }
    }

    // MARK: - Visual Orchestrator (Dependencies + Services)

    private var visualOrchestratorSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Defaults & Import/Export Bar
            HStack(spacing: 8) {
                Text("默认:")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("版本号", text: $vm.versionText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(width: 126)
                TextField("源分支", text: $vm.branchText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(width: 135)
                Image(systemName: "arrow.right")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                TextField("目标分支", text: $vm.targetBranchText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(width: 120)

                Button("同步到全部") {
                    vm.applyDefaultsToPlan()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(vm.planItems.isEmpty)
                .help("将默认版本号和分支批量应用到下方所有条目")

                Spacer()

                Button {
                    vm.importProjectsYAML()
                } label: {
                    Label("导入 YAML", systemImage: "square.and.arrow.down")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    vm.showExcelImportSheet = true
                } label: {
                    Label("拉取 Excel", systemImage: "tablecells")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    vm.showYAMLPreviewSheet = true
                } label: {
                    Label("预览 YAML", systemImage: "doc.plaintext")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(vm.planItems.isEmpty)

                if !vm.planItems.isEmpty {
                    Button(role: .destructive) {
                        vm.clearPlanItems()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("清空编排列表")
                }
            }

            // Section 1: Dependencies
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Label("1. 公共依赖 (dependency)", systemImage: "cube.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(red: 0.08, green: 0.54, blue: 0.78))
                    Text("先合并 MR → 打 Tag，并自动注入下方所有服务的 go.mod")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                }

                // Quick dependency preset chips (remembered from user inputs/imports) + custom input
                HStack(spacing: 6) {
                    if !vm.dependencyPresets.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(vm.dependencyPresets) { preset in
                                    let exists = vm.planItems.contains(where: { $0.type == .dependency && $0.module == preset.module })
                                    Button {
                                        vm.addDependency(module: preset.module)
                                    } label: {
                                        HStack(spacing: 3) {
                                            Image(systemName: exists ? "checkmark" : "plus")
                                                .font(.system(size: 9, weight: .bold))
                                            Text(preset.label)
                                                .font(.system(size: 10.5, weight: .medium))
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(
                                            Capsule().fill(exists
                                                ? Color(red: 0.08, green: 0.54, blue: 0.78).opacity(0.18)
                                                : Color.primary.opacity(0.05))
                                        )
                                        .foregroundStyle(exists ? Color(red: 0.08, green: 0.54, blue: 0.78) : .primary)
                                    }
                                    .buttonStyle(.plain)
                                    .help(preset.module)
                                }
                            }
                        }
                    } else {
                        Text("输入公共依赖的 Go module 路径，添加后会自动记住为快捷项")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }

                    Spacer()

                    TextField("自定义依赖 module...", text: $customDepModule)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(width: 190)
                        .onSubmit {
                            vm.addDependency(module: customDepModule)
                            customDepModule = ""
                        }
                    Button("添加") {
                        vm.addDependency(module: customDepModule)
                        customDepModule = ""
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(customDepModule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                let depIndices = vm.planItems.indices.filter { vm.planItems[$0].type == .dependency }
                if depIndices.isEmpty {
                    Text("无公共依赖（若本次未改公共库可直接跳过）")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    VStack(spacing: 5) {
                        ForEach(depIndices, id: \.self) { idx in
                            planDependencyRow(index: idx)
                        }
                    }
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(red: 0.08, green: 0.54, blue: 0.78).opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color(red: 0.08, green: 0.54, blue: 0.78).opacity(0.14), lineWidth: 1)
            )

            // Section 2: Services
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Label("2. 业务服务 (service)", systemImage: "server.rack")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(red: 0.42, green: 0.30, blue: 0.94))
                    Text("合并 MR → 更新 go.mod 依赖 → 打 Tag → Jenkins 构建 → 拉包重启")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)

                    Spacer()

                    Menu {
                        ForEach(vm.availableModules, id: \.self) { mod in
                            Button(mod) {
                                vm.addService(module: mod)
                            }
                        }
                    } label: {
                        Label("添加服务", systemImage: "plus")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .controlSize(.small)

                    Button("全部加入") {
                        vm.addAllTopologyServices()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(vm.availableModules.isEmpty)
                }

                let svcIndices = vm.planItems.indices.filter { vm.planItems[$0].type == .service }
                if svcIndices.isEmpty {
                    Text("点击右上角「添加服务」或「全部加入」，也可导入已有 YAML / 从 GitLab 拉取 Excel")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    VStack(spacing: 6) {
                        ForEach(svcIndices, id: \.self) { idx in
                            planServiceRow(index: idx)
                        }
                    }
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(red: 0.42, green: 0.30, blue: 0.94).opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color(red: 0.42, green: 0.30, blue: 0.94).opacity(0.14), lineWidth: 1)
            )
        }
    }

    private func planDependencyRow(index idx: Int) -> some View {
        let item = vm.planItems[idx]
        return HStack(spacing: 8) {
            Toggle("", isOn: $vm.planItems[idx].enabled)
                .toggleStyle(.checkbox)
                .labelsHidden()

            TextField("module", text: $vm.planItems[idx].module)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5, design: .monospaced))
                .frame(minWidth: 220)

            TextField("版本", text: $vm.planItems[idx].version)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5, design: .monospaced))
                .frame(width: 120)

            TextField("源分支", text: $vm.planItems[idx].sourceBranch)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 115)

            Image(systemName: "arrow.right")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)

            TextField("目标分支", text: $vm.planItems[idx].targetBranch)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 100)

            TextField("MR", text: $vm.planItems[idx].mrNumber)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 52)
                .help("MR 编号（可选，留空跳过合并）")

            Button {
                vm.removePlanItem(id: item.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .opacity(item.enabled ? 1.0 : 0.45)
    }

    private func planServiceRow(index idx: Int) -> some View {
        let item = vm.planItems[idx]
        let effectiveDeps = vm.effectiveDependencies(for: item)
        let isExpanded = expandedDepEditorIDs.contains(item.id)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Toggle("", isOn: $vm.planItems[idx].enabled)
                    .toggleStyle(.checkbox)
                    .labelsHidden()

                Text(item.module)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .frame(minWidth: 185, alignment: .leading)
                    .lineLimit(1)

                TextField("版本", text: $vm.planItems[idx].version)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(width: 120)

                TextField("源分支", text: $vm.planItems[idx].sourceBranch)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 115)

                Image(systemName: "arrow.right")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)

                TextField("目标分支", text: $vm.planItems[idx].targetBranch)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 100)

                TextField("MR", text: $vm.planItems[idx].mrNumber)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 52)
                    .help("MR 编号（可选）")

                Spacer()

                Button {
                    if isExpanded {
                        expandedDepEditorIDs.remove(item.id)
                    } else {
                        expandedDepEditorIDs.insert(item.id)
                    }
                } label: {
                    Label(item.dependencies.isEmpty ? "依赖覆盖" : "覆盖(\(item.dependencies.count))",
                          systemImage: isExpanded ? "chevron.up" : "link")
                        .font(.system(size: 10.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button {
                    vm.removePlanItem(id: item.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            // Effective dependency preview chips
            if !effectiveDeps.isEmpty {
                HStack(spacing: 5) {
                    Text("生效依赖:")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 24)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(effectiveDeps, id: \.self) { dep in
                                let isOverride = item.dependencies.contains(dep)
                                let shortDep = shortDepLabel(dep)
                                HStack(spacing: 3) {
                                    Text(isOverride ? "覆盖 \(shortDep)" : shortDep)
                                        .font(.system(size: 10, design: .monospaced))
                                    if isOverride {
                                        Button {
                                            vm.removeOverrideDependency(from: item.id, depSpec: dep)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 8, weight: .bold))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule().fill(isOverride
                                        ? Color.orange.opacity(0.16)
                                        : Color(red: 0.08, green: 0.54, blue: 0.78).opacity(0.13))
                                )
                                .foregroundStyle(isOverride ? Color.orange : Color(red: 0.08, green: 0.54, blue: 0.78))
                                .help(dep)
                            }
                        }
                    }
                }
            }

            if isExpanded {
                HStack(spacing: 6) {
                    Text("添加单服务覆盖依赖:")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 24)
                    TextField("git.example.com/org/common-lib@v1.0.0", text: Binding(
                        get: { overrideDepDrafts[item.id] ?? "" },
                        set: { overrideDepDrafts[item.id] = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .onSubmit {
                        if let draft = overrideDepDrafts[item.id] {
                            vm.addOverrideDependency(to: item.id, depSpec: draft)
                            overrideDepDrafts[item.id] = ""
                        }
                    }
                    Button("加入覆盖") {
                        if let draft = overrideDepDrafts[item.id] {
                            vm.addOverrideDependency(to: item.id, depSpec: draft)
                            overrideDepDrafts[item.id] = ""
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(!(overrideDepDrafts[item.id] ?? "").contains("@"))
                }
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .controlBackgroundColor).opacity(0.75)))
        .opacity(item.enabled ? 1.0 : 0.45)
    }

    private func shortDepLabel(_ dep: String) -> String {
        let parts = dep.split(separator: "@", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return dep }
        let modShort = parts[0].components(separatedBy: "/").last ?? parts[0]
        return "\(modShort)@\(parts[1])"
    }

    // MARK: - Action Toolbar

    private var actionToolbar: some View {
        HStack(spacing: 8) {
            Button {
                if vm.dryRun {
                    vm.runRelease()
                    activeTab = .console
                } else {
                    showConfirmRelease = true
                }
            } label: {
                Label(vm.dryRun ? "预演发布" : "一键发布", systemImage: vm.dryRun ? "eye" : "paperplane.fill")
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(vm.dryRun ? Color.orange : Color(red: 0.36, green: 0.34, blue: 0.94))
            .disabled(vm.taskState.isRunning || vm.cliPath == nil)

            Button {
                showConfirmBuildRun = true
            } label: {
                Label("仅构建 (run)", systemImage: "hammer.fill")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .disabled(vm.taskState.isRunning || vm.cliPath == nil)
            .help("等价于 make run：依赖Tag → 更新go.mod → 服务Tag → Jenkins构建并等待（不拉包不重启）")

            Menu {
                Button("只创建 Tag (tag)") {
                    vm.runBuildSubcommand("tag", label: "创建Tag")
                    activeTab = .console
                }
                Button("只更新 go.mod 依赖 (deps)") {
                    vm.runBuildSubcommand("deps", label: "更新依赖")
                    activeTab = .console
                }
                Button("只触发 Jenkins 构建 (build)") {
                    vm.runBuildSubcommand("build", label: "触发构建")
                    activeTab = .console
                }
                Button("轮询检查 Jenkins 构建状态 (check)") {
                    vm.runBuildSubcommand("check", label: "检查构建")
                    activeTab = .console
                }
            } label: {
                Label("分步构建", systemImage: "ellipsis.circle")
                    .font(.system(size: 12, weight: .medium))
            }
            .disabled(vm.taskState.isRunning || vm.cliPath == nil)

            Divider().frame(height: 18)

            Button {
                vm.runRestart()
                activeTab = .console
            } label: {
                Label("纯重启", systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .disabled(vm.taskState.isRunning || vm.cliPath == nil)
            .help("不修改 .mk 版本号，直接 stop → start → status")

            Button {
                vm.runFetch()
                activeTab = .console
            } label: {
                Label("仅拉取制品", systemImage: "arrow.down.doc")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .disabled(vm.taskState.isRunning || vm.cliPath == nil)

            Button {
                vm.runDeploy()
                activeTab = .console
            } label: {
                Label("仅部署 / 回滚", systemImage: "arrow.uturn.backward.circle")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .disabled(vm.taskState.isRunning || vm.cliPath == nil)
            .help("跳过构建和拉包，将目标版本号写入 .mk 并重启（填旧版本即回滚）")

            Spacer()

            if vm.taskState.isRunning {
                Button(role: .destructive) {
                    vm.cancelCurrentTask()
                } label: {
                    Label("停止任务", systemImage: "stop.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - Tab 1: Full-Height Nodes Status Dashboard

    private var nodesDashboardTab: some View {
        CardContainer(padding: 15) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Picker("状态筛选", selection: $statusFilter) {
                        ForEach(NodeStatusFilter.allCases) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)

                    statusSummaryPill("运行中 \(vm.runningCount)", color: AppTheme.connectedGreen)
                    statusSummaryPill("已停止 \(vm.stoppedCount)", color: .secondary)
                    if vm.errorCount > 0 {
                        statusSummaryPill("异常 \(vm.errorCount)", color: AppTheme.errorRed)
                    }

                    Spacer()

                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextField("过滤服务 / IP / 集群 / 版本...", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .frame(width: 210)
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.05)))
                }

                if let err = vm.statusError, !err.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(AppTheme.errorRed)
                        Text(err)
                            .font(.system(size: 11.5))
                            .foregroundStyle(AppTheme.errorRed)
                            .textSelection(.enabled)
                        Spacer()
                        Button("打开配置") {
                            vm.showSettingsSheet = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(AppTheme.errorRed.opacity(0.08)))
                }

                if vm.isLoadingStatus && vm.statusItems.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.regular)
                        Text("正在并发探测全部节点状态...")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if filteredStatus.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "server.rack")
                            .font(.system(size: 28))
                            .foregroundStyle(.secondary.opacity(0.5))
                        Text(vm.statusItems.isEmpty ? "点击右上角「刷新状态」拉取节点运行情况" : "无匹配的服务记录")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            Text("HOST").frame(width: 118, alignment: .leading)
                            Text("CLUSTER").frame(width: 76, alignment: .leading)
                            Text("SERVICE").frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
                            Text("VERSION").frame(width: 122, alignment: .leading)
                            Text("STATUS").frame(width: 84, alignment: .leading)
                            Text("PID(PORT)").frame(width: 135, alignment: .leading)
                            Text("操作").frame(width: 148, alignment: .trailing)
                        }
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))

                        Divider().padding(.vertical, 2)

                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(Array(filteredStatus.enumerated()), id: \.element.id) { idx, item in
                                    statusRowView(item, isAlt: idx % 2 == 1)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func statusRowView(_ item: ServiceStatusItem, isAlt: Bool) -> some View {
        HStack(spacing: 10) {
            Text(item.host)
                .font(.system(size: 11.5, design: .monospaced))
                .frame(width: 118, alignment: .leading)

            Text(item.cluster)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
                .frame(width: 76, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.service)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                if item.module != item.service {
                    Text(item.module)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)

            Text(item.version)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 122, alignment: .leading)

            HStack(spacing: 5) {
                Circle()
                    .fill(item.statusColor)
                    .frame(width: 7, height: 7)
                Text(item.statusLabel)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(item.statusColor)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(item.statusColor.opacity(0.12)))
            .frame(width: 84, alignment: .leading)

            Text(item.instances)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(item.isError ? AppTheme.errorRed : .secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(item.instances)
                .frame(width: 135, alignment: .leading)

            HStack(spacing: 5) {
                Button("日志") {
                    vm.openServiceLogs(for: item)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button("重启") {
                    vm.runRestart(moduleOverride: item.module, clusterOverride: item.cluster == "-" ? "" : item.cluster)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(vm.taskState.isRunning)

                Button("发布") {
                    vm.mode = .single
                    vm.selectedModule = item.module
                    if item.version != "-" && !item.version.isEmpty {
                        vm.versionText = item.version
                    }
                    activeTab = .orchestrate
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            .frame(width: 148, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isAlt ? Color.primary.opacity(0.025) : Color.clear)
        )
    }

    private func statusSummaryPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
            .foregroundStyle(color)
    }

    // MARK: - Tab 3: Full-Height Execution Console

    private var consoleTab: some View {
        CardContainer(padding: 15) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("发布与运维执行日志")
                        .font(.system(size: 13.5, weight: .semibold))

                    HStack(spacing: 5) {
                        if vm.taskState.isRunning {
                            ProgressView().controlSize(.small).scaleEffect(0.65)
                        } else {
                            Circle().fill(vm.taskState.badgeColor).frame(width: 7, height: 7)
                        }
                        Text(vm.taskState.badgeText)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(vm.taskState.badgeColor)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(vm.taskState.badgeColor.opacity(0.12)))

                    Spacer()

                    if vm.taskState.isRunning {
                        Button(role: .destructive) {
                            vm.cancelCurrentTask()
                        } label: {
                            Label("停止任务", systemImage: "stop.circle.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Button {
                        vm.copyLogs()
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(vm.logLines.isEmpty)

                    Button {
                        vm.clearLogs()
                    } label: {
                        Label("清空", systemImage: "trash")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(vm.logLines.isEmpty || vm.taskState.isRunning)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            if vm.logLines.isEmpty {
                                Text("等待执行发布、构建、拉包或重启任务，输出将实时流式显示在这里...")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .padding(12)
                            } else {
                                ForEach(Array(vm.logLines.enumerated()), id: \.offset) { idx, line in
                                    Text(line.isEmpty ? " " : line)
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(logLineColor(line))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .id(idx)
                                }
                            }
                        }
                        .padding(12)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color(nsColor: .textBackgroundColor).opacity(0.9))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(AppTheme.subtleBorder, lineWidth: 1)
                    )
                    .onChange(of: vm.logLines.count) { _, newCount in
                        if newCount > 0 {
                            withAnimation(.easeOut(duration: 0.12)) {
                                proxy.scrollTo(newCount - 1, anchor: .bottom)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func logLineColor(_ line: String) -> Color {
        if line.contains("❌") || line.lowercased().contains("error") || line.contains("失败") {
            return AppTheme.errorRed
        }
        if line.contains("✅") || line.contains("🎉") || line.contains("SUCCESS") {
            return AppTheme.connectedGreen
        }
        if line.contains("[DRY-RUN]") || line.contains("⚠️") {
            return AppTheme.connectingAmber
        }
        if line.hasPrefix("$ ") || line.hasPrefix("====") {
            return Color(red: 0.32, green: 0.52, blue: 0.96)
        }
        return .primary
    }
}

// MARK: - Sheets

private struct YAMLPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var vm: ReleaseManager

    var body: some View {
        let yamlText = vm.renderProjectsYAML()
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("实时生成的 projects.yaml")
                    .font(.system(size: 16, weight: .bold))
                Spacer()
                Button("复制") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(yamlText, forType: .string)
                }
                .buttonStyle(.bordered)
                Button("导出保存...") {
                    vm.exportProjectsYAML()
                }
                .buttonStyle(.bordered)
                Button("关闭") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }

            ScrollView {
                Text(yamlText)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(minHeight: 280, maxHeight: 420)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(AppTheme.subtleBorder, lineWidth: 1))
        }
        .padding(20)
        .frame(width: 620)
    }
}

private struct ExcelImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var vm: ReleaseManager
    @State private var fileName: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("从 GitLab 拉取 Excel 编排")
                .font(.system(size: 16, weight: .bold))
            Text("从 config.yaml 中配置的 excel.repo 拉取发布单 Excel，自动解析为「公共依赖 + 业务服务」可视化列表。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            TextField("例如：deploy-v1.2.0.xlsx", text: $fileName)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5, design: .monospaced))

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.bordered)
                Button {
                    Task {
                        if await vm.importFromGitLabExcel(fileName: fileName) {
                            dismiss()
                        }
                    }
                } label: {
                    if vm.isImportingExcel {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("拉取并导入")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(fileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || vm.isImportingExcel)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

private struct ParsedLogKV: Identifiable {
    let key: String
    let value: String
    var id: String { key }
}

private struct ParsedServiceLogEntry: Identifiable {
    let id: Int
    let raw: String
    let isStructured: Bool
    let fullTimestamp: String
    let shortTime: String
    let level: String      // INFO / WARN / ERROR / DEBUG / RAW
    let caller: String
    let message: String
    let attrs: [ParsedLogKV]
    let rawJSON: String

    static func parse(index: Int, line: String) -> ParsedServiceLogEntry {
        // ag_log TSV format: <timestamp>\t<level>\t<caller>\t<msg>[\t<json>]
        let parts = line.components(separatedBy: "\t")
        if parts.count >= 4 {
            let ts = parts[0].trimmingCharacters(in: .whitespaces)
            let lvl = parts[1].trimmingCharacters(in: .whitespaces).uppercased()
            let validLevels: Set<String> = ["DEBUG", "INFO", "WARN", "WARNING", "ERROR", "FATAL", "DPANIC", "PANIC"]
            if validLevels.contains(lvl) {
                let caller = parts[2].trimmingCharacters(in: .whitespaces)
                let msg = parts[3].trimmingCharacters(in: .whitespaces)
                let jsonStr = parts.count >= 5 ? parts[4...].joined(separator: "\t").trimmingCharacters(in: .whitespaces) : ""
                let shortTime = extractShortTime(ts)
                let kvs = parseJSONAttrs(jsonStr)
                let normLvl = (lvl == "WARNING") ? "WARN" : lvl
                return ParsedServiceLogEntry(
                    id: index,
                    raw: line,
                    isStructured: true,
                    fullTimestamp: ts,
                    shortTime: shortTime,
                    level: normLvl,
                    caller: caller,
                    message: msg,
                    attrs: kvs,
                    rawJSON: jsonStr
                )
            }
        }
        return ParsedServiceLogEntry(
            id: index,
            raw: line,
            isStructured: false,
            fullTimestamp: "",
            shortTime: "",
            level: inferRawLevel(line),
            caller: "",
            message: line,
            attrs: [],
            rawJSON: ""
        )
    }

    private static func extractShortTime(_ ts: String) -> String {
        // "2026-12-30 21:23:56.526592018" -> "21:23:56.526"
        let timePart: String
        if let spaceIdx = ts.firstIndex(of: " ") {
            timePart = String(ts[ts.index(after: spaceIdx)...])
        } else if let tIdx = ts.firstIndex(of: "T") {
            timePart = String(ts[ts.index(after: tIdx)...])
        } else {
            timePart = ts
        }
        if let dotIdx = timePart.firstIndex(of: ".") {
            let prefix = timePart[..<dotIdx]
            let frac = timePart[timePart.index(after: dotIdx)...].prefix(3)
            return "\(prefix).\(frac)"
        }
        return String(timePart.prefix(12))
    }

    private static func inferRawLevel(_ line: String) -> String {
        let lower = line.lowercased()
        if lower.contains("panic") || lower.contains("fatal") || lower.contains("error") { return "ERROR" }
        if lower.contains("warn") { return "WARN" }
        return "RAW"
    }

    private static func parseJSONAttrs(_ jsonStr: String) -> [ParsedLogKV] {
        guard jsonStr.hasPrefix("{"), let data = jsonStr.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        // Put high-signal payment/routing keys first for effortless visual scanning
        let priority: [String: Int] = [
            "error": 0, "err": 0, "cluster": 1, "service": 2, "target": 3,
            "path": 4, "hash": 5, "stan": 6, "orderId": 7, "globalTraceNo": 8,
            "gtn": 8, "duration_ms": 9, "status": 10, "code": 11
        ]
        let sortedKeys = obj.keys.sorted { a, b in
            let pa = priority[a] ?? 100
            let pb = priority[b] ?? 100
            if pa != pb { return pa < pb }
            return a < b
        }
        return sortedKeys.map { k in
            let val: String
            if let s = obj[k] as? String {
                val = s
            } else if let n = obj[k] as? NSNumber {
                val = n.stringValue
            } else if let rawData = try? JSONSerialization.data(withJSONObject: obj[k] as Any),
                      let rawStr = String(data: rawData, encoding: .utf8) {
                val = rawStr
            } else {
                val = "\(obj[k] ?? "")"
            }
            return ParsedLogKV(key: k, value: val)
        }
    }

    var prettyJSON: String {
        guard !rawJSON.isEmpty, let data = rawJSON.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: pretty, encoding: .utf8) else {
            return rawJSON
        }
        return str
    }
}

private enum LogDisplayStyle: String, CaseIterable, Identifiable {
    case structured = "结构化"
    case raw = "原文"
    var id: String { rawValue }
}

private struct ServiceLogSheet: View {
    @ObservedObject var vm: ReleaseManager
    let target: ServiceLogTarget

    @State private var displayStyle: LogDisplayStyle = .structured
    @State private var filterText: String = ""
    @State private var errorsOnly: Bool = false
    @State private var autoScroll: Bool = true
    @State private var expandedRowIDs: Set<Int> = []

    private var filteredEntries: [ParsedServiceLogEntry] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var out: [ParsedServiceLogEntry] = []
        out.reserveCapacity(vm.serviceLogLines.count)
        for (idx, line) in vm.serviceLogLines.enumerated() {
            if !q.isEmpty && !line.lowercased().contains(q) {
                continue
            }
            let entry = ParsedServiceLogEntry.parse(index: idx, line: line)
            if errorsOnly && entry.level != "ERROR" && entry.level != "WARN" && entry.level != "FATAL" && entry.level != "PANIC" {
                continue
            }
            out.append(entry)
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Top Header
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("\(target.service) 运行日志")
                            .font(.system(size: 16, weight: .bold))
                        Text("\(target.host) · \(target.cluster)")
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                            .foregroundStyle(.secondary)
                        if vm.isStreamingServiceLog && vm.serviceLogFollow {
                            HStack(spacing: 4) {
                                Circle().fill(AppTheme.connectedGreen).frame(width: 7, height: 7)
                                Text("实时跟踪中")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(AppTheme.connectedGreen)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(AppTheme.connectedGreen.opacity(0.14)))
                        }
                    }
                    Text(vm.serviceLogFileName.isEmpty ? "正在定位远端日志文件..." : "~/apphome/logs/\(vm.serviceLogFileName)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Picker("视图", selection: $displayStyle) {
                    ForEach(LogDisplayStyle.allCases) { st in
                        Text(st.rawValue).tag(st)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 136)

                Button("关闭") {
                    vm.closeServiceLogs()
                }
                .buttonStyle(.borderedProminent)
            }

            // Controls Bar
            HStack(spacing: 10) {
                Picker("日志类型", selection: $vm.serviceLogKind) {
                    ForEach(ServiceLogKind.allCases) { k in
                        Text(k.rawValue).tag(k)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 230)
                .onChange(of: vm.serviceLogKind) { _, _ in
                    expandedRowIDs.removeAll()
                    vm.startServiceLogStream()
                }

                Picker("行数", selection: $vm.serviceLogTailLines) {
                    Text("100 行").tag(100)
                    Text("200 行").tag(200)
                    Text("500 行").tag(500)
                    Text("1000 行").tag(1000)
                }
                .labelsHidden()
                .frame(width: 88)
                .onChange(of: vm.serviceLogTailLines) { _, _ in
                    vm.startServiceLogStream()
                }

                Toggle("tail -f", isOn: $vm.serviceLogFollow)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                    .onChange(of: vm.serviceLogFollow) { _, _ in
                        vm.startServiceLogStream()
                    }

                Toggle("自动滚底", isOn: $autoScroll)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))

                Toggle("仅异常", isOn: $errorsOnly)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))

                Spacer()

                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("过滤关键字 / GTN / 订单号...", text: $filterText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .frame(width: 185)
                    if !filterText.isEmpty {
                        Button {
                            filterText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
            }

            if let err = vm.serviceLogError, !err.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(AppTheme.errorRed)
                    Text(err)
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppTheme.errorRed)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(AppTheme.errorRed.opacity(0.08)))
            }

            // Log Content Area
            let entries = filteredEntries
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if entries.isEmpty {
                            Text(vm.isStreamingServiceLog ? "正在加载日志..." : "无匹配的日志行")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 40)
                        } else if displayStyle == .structured {
                            ForEach(Array(entries.enumerated()), id: \.element.id) { rowPos, entry in
                                structuredRow(entry, isAlt: rowPos % 2 == 1)
                                    .id(entry.id)
                            }
                        } else {
                            ForEach(entries) { entry in
                                Text(entry.raw.isEmpty ? " " : entry.raw)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(levelColor(entry.level))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 2)
                                    .id(entry.id)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppTheme.subtleBorder, lineWidth: 1))
                .onChange(of: entries.last?.id) { _, lastID in
                    if autoScroll, let lastID {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }

            // Footer Bar
            HStack(spacing: 8) {
                Text("共 \(entries.count) / \(vm.serviceLogLines.count) 条 · 点击任意日志行可展开完整 JSON")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Spacer()

                if vm.isStreamingServiceLog {
                    Button {
                        vm.stopServiceLogStream()
                    } label: {
                        Label("暂停跟踪", systemImage: "pause.circle")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button {
                        vm.startServiceLogStream()
                    } label: {
                        Label("重新拉取", systemImage: "arrow.clockwise")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                }

                Button {
                    vm.copyServiceLogs(entries.map(\.raw))
                } label: {
                    Label("复制当前日志", systemImage: "doc.on.doc")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .disabled(entries.isEmpty)

                Button {
                    expandedRowIDs.removeAll()
                    vm.serviceLogLines.removeAll()
                } label: {
                    Label("清屏", systemImage: "trash")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .disabled(vm.serviceLogLines.isEmpty)
            }
        }
        .padding(18)
        .frame(minWidth: 1040, minHeight: 660)
    }

    @ViewBuilder
    private func structuredRow(_ entry: ParsedServiceLogEntry, isAlt: Bool) -> some View {
        let isExpanded = expandedRowIDs.contains(entry.id)
        let rowBg: Color = {
            if entry.level == "ERROR" || entry.level == "FATAL" || entry.level == "PANIC" {
                return AppTheme.errorRed.opacity(0.08)
            }
            if entry.level == "WARN" {
                return AppTheme.connectingAmber.opacity(0.07)
            }
            return isAlt ? Color.primary.opacity(0.025) : Color.clear
        }()

        if !entry.isStructured {
            Text(entry.raw.isEmpty ? " " : entry.raw)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(levelColor(entry.level))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 3)
                .background(rowBg)
        } else {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    // Time
                    Text(entry.shortTime)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 86, alignment: .leading)
                        .help(entry.fullTimestamp)

                    // Level Badge
                    Text(entry.level)
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(levelColor(entry.level))
                        .frame(width: 44)
                        .padding(.vertical, 1.5)
                        .background(RoundedRectangle(cornerRadius: 4).fill(levelColor(entry.level).opacity(0.15)))

                    // Message
                    Text(entry.message)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(isExpanded ? nil : 1)

                    // Inline KV chips (top attributes on the same line)
                    if !entry.attrs.isEmpty && !isExpanded {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                ForEach(entry.attrs) { kv in
                                    kvChip(kv)
                                }
                            }
                        }
                    } else {
                        Spacer(minLength: 8)
                    }

                    // Caller right-aligned
                    Text(entry.caller)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary.opacity(0.85))
                        .lineLimit(1)
                        .truncationMode(.head)
                        .frame(maxWidth: 195, alignment: .trailing)
                        .help(entry.caller)
                }

                if isExpanded {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("完整时间: \(entry.fullTimestamp)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("复制本条原文") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(entry.raw, forType: .string)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }

                        if !entry.prettyJSON.isEmpty {
                            Text(entry.prettyJSON)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                        }
                    }
                    .padding(.leading, 94)
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(rowBg)
            .contentShape(Rectangle())
            .onTapGesture {
                if isExpanded {
                    expandedRowIDs.remove(entry.id)
                } else {
                    expandedRowIDs.insert(entry.id)
                }
            }
            .overlay(alignment: .bottom) {
                Divider().opacity(0.35)
            }
        }
    }

    private func kvChip(_ kv: ParsedLogKV) -> some View {
        let accent: Color = {
            switch kv.key.lowercased() {
            case "error", "err": return AppTheme.errorRed
            case "cluster": return Color(red: 0.48, green: 0.36, blue: 0.98)
            case "target": return AppTheme.connectedGreen
            case "service": return Color(red: 0.16, green: 0.60, blue: 0.96)
            case "hash", "stan", "orderid", "globaltraceno", "gtn": return AppTheme.connectingAmber
            default: return .secondary
            }
        }()

        return HStack(spacing: 3) {
            Text(kv.key)
                .foregroundStyle(.secondary)
            Text("=")
                .foregroundStyle(.secondary.opacity(0.6))
            Text(kv.value)
                .foregroundStyle(accent == .secondary ? .primary : accent)
                .fontWeight(accent == .secondary ? .regular : .medium)
        }
        .font(.system(size: 11, design: .monospaced))
        .lineLimit(1)
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(accent == .secondary ? Color.primary.opacity(0.055) : accent.opacity(0.13))
        )
    }

    private func levelColor(_ level: String) -> Color {
        switch level {
        case "ERROR", "FATAL", "PANIC": return AppTheme.errorRed
        case "WARN": return AppTheme.connectingAmber
        case "INFO": return Color(red: 0.16, green: 0.60, blue: 0.96)
        case "DEBUG": return .secondary
        default: return .primary
        }
    }
}

private struct ReleaseSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var vm: ReleaseManager

    @State private var draftDir: String = ""
    @State private var customEnvName: String = ""
    @State private var pendingDeleteEnv: ReleaseEnvironment?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("发布工具配置")
                        .font(.system(size: 16, weight: .bold))
                    Text("管理 jenkins-build CLI、基础凭据 config.yaml 与各环境部署拓扑 deploy-*.yaml")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") {
                    let trimmed = draftDir.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty && trimmed != vm.workspaceDir {
                        vm.updateWorkspaceDir(trimmed)
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }

            if let okMsg = vm.settingsFeedback, !okMsg.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.connectedGreen)
                    Text(okMsg)
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppTheme.connectedGreen)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(AppTheme.connectedGreen.opacity(0.10)))
            }

            if let errMsg = vm.settingsError, !errMsg.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(AppTheme.errorRed)
                    Text(errMsg)
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppTheme.errorRed)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(AppTheme.errorRed.opacity(0.10)))
            }

            // 1. Workspace Directory
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("配置存储目录", systemImage: "folder.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                        Button("使用应用托管目录") {
                            vm.switchToManagedWorkspace()
                            draftDir = vm.workspaceDir
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(vm.workspaceDir == ReleaseManager.managedWorkspaceDir)

                        Button("Finder 打开") {
                            vm.openWorkspaceInFinder()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    HStack(spacing: 8) {
                        TextField("/path/to/jenkins-build", text: $draftDir)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .onSubmit {
                                vm.updateWorkspaceDir(draftDir)
                            }
                        Button("浏览...") {
                            vm.pickWorkspaceDirectory()
                            draftDir = vm.workspaceDir
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(4)
            }

            // 2. CLI Binary
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("jenkins-build CLI 二进制", systemImage: "terminal.fill")
                            .font(.system(size: 12.5, weight: .semibold))

                        Text(vm.cliSourceLabel)
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill((vm.cliPath != nil ? AppTheme.connectedGreen : AppTheme.errorRed).opacity(0.14)))
                            .foregroundStyle(vm.cliPath != nil ? AppTheme.connectedGreen : AppTheme.errorRed)

                        Spacer()

                        if vm.hasUploadedCLI && vm.bundledCLIPath != nil {
                            Button("恢复内置") {
                                vm.removeUploadedCLI()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        Button {
                            vm.uploadCLIBinary()
                        } label: {
                            Label("上传 CLI...", systemImage: "square.and.arrow.up")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    Text(vm.cliPath ?? "未找到可执行文件，请点击「上传 CLI...」导入")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                .padding(4)
            }

            // 3. Base config.yaml
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("基础凭据配置 (config.yaml)", systemImage: "key.fill")
                            .font(.system(size: 12.5, weight: .semibold))

                        Text(vm.hasConfigYaml ? "已配置" : "未配置")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill((vm.hasConfigYaml ? AppTheme.connectedGreen : AppTheme.connectingAmber).opacity(0.14)))
                            .foregroundStyle(vm.hasConfigYaml ? AppTheme.connectedGreen : AppTheme.connectingAmber)

                        Spacer()

                        if vm.hasConfigYaml {
                            Button("编辑") {
                                vm.openFileInEditor(vm.configYamlPath)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        Button {
                            vm.uploadConfigYAML()
                        } label: {
                            Label("上传 config.yaml...", systemImage: "square.and.arrow.up")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    Text(vm.configYamlPath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                .padding(4)
            }

            // 4. Environment Topology Files (deploy-*.yaml)
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Label("环境部署拓扑 (deploy-*.yaml)", systemImage: "server.rack")
                            .font(.system(size: 12.5, weight: .semibold))

                        Spacer()

                        TextField("环境名(可选, 如 sit/rc)", text: $customEnvName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 148)

                        Button {
                            vm.uploadDeployYAMLs(envNameOverride: customEnvName)
                            customEnvName = ""
                        } label: {
                            Label("上传环境配置...", systemImage: "square.and.arrow.up")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    if vm.environments.isEmpty {
                        Text("暂无环境配置，点击「上传环境配置...」导入 deploy-sit.yaml / deploy-rc.yaml（支持一次多选）")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    } else {
                        ScrollView {
                            VStack(spacing: 4) {
                                ForEach(vm.environments) { env in
                                    HStack(spacing: 8) {
                                        Text(env.label)
                                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color(red: 0.42, green: 0.30, blue: 0.94).opacity(0.14)))
                                            .foregroundStyle(Color(red: 0.42, green: 0.30, blue: 0.94))

                                        Text((env.filePath as NSString).lastPathComponent)
                                            .font(.system(size: 12, design: .monospaced))
                                            .lineLimit(1)

                                        Spacer()

                                        Button("编辑") {
                                            vm.openFileInEditor(env.filePath)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)

                                        Button(role: .destructive) {
                                            pendingDeleteEnv = env
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 11))
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.035)))
                                }
                            }
                        }
                        .frame(maxHeight: 140)
                    }
                }
                .padding(4)
            }
        }
        .padding(20)
        .frame(width: 640)
        .onAppear {
            draftDir = vm.workspaceDir
            vm.settingsFeedback = nil
            vm.settingsError = nil
        }
        .alert("确认删除环境配置？", isPresented: Binding(
            get: { pendingDeleteEnv != nil },
            set: { if !$0 { pendingDeleteEnv = nil } }
        )) {
            Button("取消", role: .cancel) { pendingDeleteEnv = nil }
            Button("删除", role: .destructive) {
                if let env = pendingDeleteEnv {
                    vm.deleteEnvironmentConfig(env)
                }
                pendingDeleteEnv = nil
            }
        } message: {
            if let env = pendingDeleteEnv {
                Text("将从当前目录删除 \((env.filePath as NSString).lastPathComponent)，此操作不可撤销。")
            }
        }
    }
}
