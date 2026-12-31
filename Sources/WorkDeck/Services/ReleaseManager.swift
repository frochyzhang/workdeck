import Foundation
import SwiftUI
import AppKit

struct ReleaseEnvironment: Identifiable, Hashable {
    let id: String       // e.g. "sit", "rc"
    let label: String    // e.g. "SIT", "RC"
    let filePath: String // full path to deploy-<id>.yaml
}

struct TopologyTargetInfo: Codable, Hashable, Identifiable {
    var host: String
    var cluster: String
    var services: [String]

    var id: String { "\(host):\(cluster):\(services.joined(separator: ","))" }
}

struct TopologyServiceDef: Codable, Hashable, Identifiable {
    var module: String
    var artifact: String
    var targets: [TopologyTargetInfo]

    var id: String { module }
}

struct TopologySummary: Codable {
    var artifact_host: String
    var artifact_dir: String
    var clusters: [String]
    var services: [TopologyServiceDef]
}

struct ServiceStatusItem: Codable, Identifiable, Hashable {
    var host: String
    var cluster: String
    var module: String
    var service: String
    var version: String
    var config_version: String?
    var status: String
    var instances: String
    var error: String?

    var id: String { "\(host):\(cluster):\(service)" }

    var isRunning: Bool { status == "RUNNING" }
    var isStopped: Bool { status == "STOPPED" }
    var isError: Bool { status == "ERROR" }

    var effectiveMkVersion: String {
        if let cfg = config_version, !cfg.isEmpty {
            return cfg
        }
        return version
    }

    var hasVersionDrift: Bool {
        guard isRunning, let cfg = config_version, !cfg.isEmpty, version != "-" else { return false }
        return version != cfg
    }

    var statusColor: Color {
        switch status {
        case "RUNNING": return AppTheme.connectedGreen
        case "STOPPED": return .secondary
        case "ERROR": return AppTheme.errorRed
        default: return AppTheme.connectingAmber
        }
    }

    var statusLabel: String {
        switch status {
        case "RUNNING": return "运行中"
        case "STOPPED": return "已停止"
        case "ERROR": return "异常"
        default: return status
        }
    }
}

enum ReleaseMode: String, CaseIterable, Identifiable {
    case single = "单服务快捷"
    case orchestrator = "可视编排"
    var id: String { rawValue }
}

enum ReleasePlanItemType: String, Codable, Hashable {
    case dependency
    case service
}

struct ReleasePlanItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var enabled: Bool = true
    var type: ReleasePlanItemType
    var module: String
    var version: String
    var sourceBranch: String
    var targetBranch: String
    var mrNumber: String = ""
    var dependencies: [String] = []

    var shortName: String {
        module.components(separatedBy: "/").last ?? module
    }
}

private struct CLIProjectJSON: Codable {
    var module: String
    var type: String?
    var mr_number: String?
    var version: String?
    var source_branch: String?
    var target_branch: String?
    var dependencies: [String]?
}

struct CommonDependencyPreset: Identifiable, Hashable {
    let label: String
    let module: String
    var id: String { module }

    init(module: String) {
        self.module = module
        self.label = module.split(separator: "/").last.map(String.init) ?? module
    }
}

enum ReleaseTaskState: Equatable {
    case idle
    case running(String)
    case succeeded(String)
    case failed(String)

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    var badgeText: String {
        switch self {
        case .idle: return "就绪"
        case .running(let title): return "执行中 · \(title)"
        case .succeeded(let title): return "已完成 · \(title)"
        case .failed(let title): return "失败 · \(title)"
        }
    }

    var badgeColor: Color {
        switch self {
        case .idle: return .secondary
        case .running: return AppTheme.connectingAmber
        case .succeeded: return AppTheme.connectedGreen
        case .failed: return AppTheme.errorRed
        }
    }
}

enum ServiceLogKind: String, CaseIterable, Identifiable {
    case appLog = "应用日志 (.log)"
    case stdoutLog = "启动输出 (.out)"
    var id: String { rawValue }
}

struct ServiceLogTarget: Identifiable, Hashable {
    let host: String
    let cluster: String
    let module: String
    let service: String // .mk name

    var id: String { "\(host):\(service)" }
}

struct SSHKeyInfo: Codable, Equatable {
    let private_path: String
    let public_path: String
    let exists: Bool
    let public_key: String?
    let generated: Bool?
}

struct SSHNodeCheckResult: Codable, Identifiable, Equatable {
    let host: String
    let port: Int
    let user: String
    let key_file: String?
    let roles: [String]?
    let clusters: [String]?
    let service_count: Int
    let status: String // OK | AUTH_FAILED | UNREACHABLE | INSTALLED | ALREADY_OK | FAILED
    let message: String?
    let error: String?

    var id: String { "\(user)@\(host):\(port)" }

    var isPasswordlessReady: Bool {
        status == "OK" || status == "INSTALLED" || status == "ALREADY_OK"
    }

    var isArtifactHost: Bool {
        (roles ?? []).contains("artifact")
    }

    var roleSummary: String {
        let r = roles ?? []
        if r.contains("artifact") && r.contains("target") { return "制品+业务" }
        if r.contains("artifact") { return "制品下载机" }
        return "业务节点"
    }

    var clusterSummary: String {
        let list = clusters ?? []
        return list.isEmpty ? "-" : list.joined(separator: ", ")
    }
}

struct SSHCheckReport: Codable, Equatable {
    let key: SSHKeyInfo
    let nodes: [SSHNodeCheckResult]
}

struct DeployedVersionEntry: Codable, Identifiable, Equatable {
    let version: String
    let size_bytes: Int64
    let mod_time: String

    var id: String { version }

    var sizeMBText: String {
        let mb = Double(size_bytes) / (1024.0 * 1024.0)
        return String(format: "%.1f MB", mb)
    }
}

struct DeployedVersionsReport: Codable, Equatable {
    let host: String
    let service: String
    let binary_name: String
    let config_version: String
    let versions: [DeployedVersionEntry]
}

struct GitBranchInfo: Codable, Identifiable, Equatable {
    let name: String
    let `default`: Bool?
    let commit_date: String?
    let commit_title: String?

    var id: String { name }
}

struct GitTagInfo: Codable, Identifiable, Equatable {
    let name: String
    let commit_date: String?
    let message: String?

    var id: String { name }
}

struct GitMRInfo: Codable, Identifiable, Equatable {
    let iid: Int
    let title: String
    let source_branch: String
    let target_branch: String

    var id: Int { iid }
}

struct GitRefsReport: Codable, Equatable {
    let module: String
    let project: String
    let branches: [GitBranchInfo]
    let tags: [GitTagInfo]
    let open_mrs: [GitMRInfo]?
    let latest_tag: String?
    let suggested_next_version: String?
}

private final class LockedLineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = ""

    func append(_ chunk: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        pending += chunk
        var completed: [String] = []
        while let nl = pending.firstIndex(of: "\n") {
            let line = String(pending[..<nl]).trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            completed.append(line)
            pending = String(pending[pending.index(after: nl)...])
        }
        return completed
    }

    func drain(withTail tail: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        let out = pending + tail
        pending = ""
        return out
    }
}

@MainActor
final class ReleaseManager: ObservableObject {
    private static let workspaceKey = "workdeck.release.workspaceDir"
    private static let branchKey = "workdeck.release.lastBranch"
    private static let targetBranchKey = "workdeck.release.lastTargetBranch"
    private static let versionKey = "workdeck.release.lastVersion"
    private static let envKey = "workdeck.release.selectedEnv"
    private static let planKey = "workdeck.release.planItems"
    private static let recentDepsKey = "workdeck.release.recentDependencies"

    static var managedWorkspaceDir: String {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("WorkDeck/release", isDirectory: true).path
    }

    private static func initialWorkspaceDir() -> String {
        if let saved = UserDefaults.standard.string(forKey: workspaceKey), !saved.isEmpty {
            return saved
        }
        return managedWorkspaceDir
    }

    @Published var workspaceDir: String {
        didSet {
            UserDefaults.standard.set(workspaceDir, forKey: Self.workspaceKey)
        }
    }
    @Published var environments: [ReleaseEnvironment] = []
    @Published var selectedEnvID: String {
        didSet {
            UserDefaults.standard.set(selectedEnvID, forKey: Self.envKey)
        }
    }
    @Published var topology: TopologySummary?
    @Published var selectedCluster: String = "" // empty = all clusters

    // Release form state
    @Published var mode: ReleaseMode = .single
    @Published var selectedModule: String = ""
    @Published var branchText: String {
        didSet { UserDefaults.standard.set(branchText, forKey: Self.branchKey) }
    }
    @Published var targetBranchText: String {
        didSet { UserDefaults.standard.set(targetBranchText, forKey: Self.targetBranchKey) }
    }
    @Published var versionText: String {
        didSet { UserDefaults.standard.set(versionText, forKey: Self.versionKey) }
    }
    @Published var mrNumberText: String = ""
    @Published var planItems: [ReleasePlanItem] = [] {
        didSet { savePlanItems() }
    }
    @Published var recentDependencies: [String] = [] {
        didSet { UserDefaults.standard.set(recentDependencies, forKey: Self.recentDepsKey) }
    }
    @Published var dryRun: Bool = false
    @Published var skipBuild: Bool = false
    @Published var skipFetch: Bool = false

    // Status dashboard state
    @Published var statusItems: [ServiceStatusItem] = []
    @Published var isLoadingStatus: Bool = false
    @Published var lastStatusUpdate: Date?
    @Published var statusError: String?

    // Live execution console state
    @Published var taskState: ReleaseTaskState = .idle
    @Published var currentCommandPreview: String = ""
    @Published var logLines: [String] = []
    @Published var showSettingsSheet: Bool = false
    @Published var showSSHSetupSheet: Bool = false
    @Published var showYAMLPreviewSheet: Bool = false
    @Published var showExcelImportSheet: Bool = false
    @Published var isImportingExcel: Bool = false
    @Published var settingsFeedback: String?
    @Published var settingsError: String?

    // SSH passwordless setup state
    @Published var sshReport: SSHCheckReport?
    @Published var isCheckingSSH: Bool = false
    @Published var isRunningSSHSetup: Bool = false
    @Published var sshSetupFeedback: String?
    @Published var sshSetupError: String?
    @Published var sshKeyOverride: String = ""

    // Live version & GitLab refs cache (branches, tags, open MRs, deployed binaries)
    @Published var gitRefsCache: [String: GitRefsReport] = [:]
    @Published var loadingGitRefsModules: Set<String> = []
    @Published var gitRefsError: String?
    @Published var deployedVersionsCache: [String: DeployedVersionsReport] = [:]
    @Published var isLoadingDeployedVersions: Bool = false
    @Published var deployedVersionsError: String?

    // Service remote log viewer state (independent of deploy console)
    @Published var activeLogTarget: ServiceLogTarget?
    @Published var serviceLogKind: ServiceLogKind = .appLog
    @Published var serviceLogTailLines: Int = 200
    @Published var serviceLogFollow: Bool = true
    @Published var serviceLogFileName: String = ""
    @Published var serviceLogLines: [String] = []
    @Published var isStreamingServiceLog: Bool = false
    @Published var serviceLogError: String?

    private var activeProcess: Process?
    private var currentRunID = UUID()
    private var logProcess: Process?
    private var currentLogSessionID = UUID()

    init() {
        self.workspaceDir = Self.initialWorkspaceDir()
        self.selectedEnvID = UserDefaults.standard.string(forKey: Self.envKey) ?? "sit"
        self.branchText = UserDefaults.standard.string(forKey: Self.branchKey) ?? "main"
        self.targetBranchText = UserDefaults.standard.string(forKey: Self.targetBranchKey) ?? "main"
        self.versionText = UserDefaults.standard.string(forKey: Self.versionKey) ?? "v1.0.0"
        self.planItems = Self.loadSavedPlanItems()
        self.recentDependencies = UserDefaults.standard.stringArray(forKey: Self.recentDepsKey) ?? []

        discoverEnvironments()
        Task {
            await loadTopology()
        }
    }

    var dependencyPresets: [CommonDependencyPreset] {
        var seen = Set<String>()
        var modules: [String] = []
        for mod in recentDependencies {
            let trimmed = mod.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, seen.insert(trimmed).inserted {
                modules.append(trimmed)
            }
        }
        for item in planItems where item.type == .dependency {
            let trimmed = item.module.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, seen.insert(trimmed).inserted {
                modules.append(trimmed)
            }
        }
        return modules.map { CommonDependencyPreset(module: $0) }
    }

    func rememberDependency(_ module: String) {
        let trimmed = module.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !recentDependencies.contains(trimmed) {
            recentDependencies.append(trimmed)
        }
    }

    func removeRecentDependency(_ module: String) {
        recentDependencies.removeAll { $0 == module }
    }

    var selectedEnvironment: ReleaseEnvironment? {
        environments.first(where: { $0.id == selectedEnvID }) ?? environments.first
    }

    var configYamlPath: String {
        (workspaceDir as NSString).appendingPathComponent("config.yaml")
    }

    var hasConfigYaml: Bool {
        FileManager.default.fileExists(atPath: configYamlPath)
    }

    var bundledCLIPath: String? {
        if let res = Bundle.main.resourcePath {
            let bundled = (res as NSString).appendingPathComponent("jenkins-build")
            if FileManager.default.isExecutableFile(atPath: bundled) {
                return bundled
            }
        }
        let devRes = (FileManager.default.currentDirectoryPath as NSString)
            .appendingPathComponent("Resources/jenkins-build/jenkins-build")
        if FileManager.default.isExecutableFile(atPath: devRes) {
            return devRes
        }
        return nil
    }

    var uploadedCLIPath: String {
        (workspaceDir as NSString).appendingPathComponent("jenkins-build")
    }

    var hasUploadedCLI: Bool {
        FileManager.default.isExecutableFile(atPath: uploadedCLIPath)
    }

    var cliPath: String? {
        if hasUploadedCLI {
            return uploadedCLIPath
        }
        let managedBin = (Self.managedWorkspaceDir as NSString).appendingPathComponent("jenkins-build")
        if FileManager.default.isExecutableFile(atPath: managedBin) {
            return managedBin
        }
        return bundledCLIPath
    }

    var cliSourceLabel: String {
        if hasUploadedCLI {
            return workspaceDir == Self.managedWorkspaceDir ? "已上传 CLI" : "工作目录 CLI"
        }
        let managedBin = (Self.managedWorkspaceDir as NSString).appendingPathComponent("jenkins-build")
        if FileManager.default.isExecutableFile(atPath: managedBin) {
            return "已上传 CLI"
        }
        if bundledCLIPath != nil {
            return "应用内置 CLI"
        }
        return "未找到"
    }

    var runningCount: Int {
        statusItems.filter { $0.isRunning }.count
    }

    var stoppedCount: Int {
        statusItems.filter { $0.isStopped }.count
    }

    var errorCount: Int {
        statusItems.filter { $0.isError }.count
    }

    var availableClusters: [String] {
        topology?.clusters ?? []
    }

    var availableModules: [String] {
        topology?.services.map(\.module) ?? []
    }

    // MARK: - Discovery & Topology

    func discoverEnvironments() {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: workspaceDir) else {
            environments = []
            return
        }
        var found: [ReleaseEnvironment] = []
        for name in entries {
            guard name.hasPrefix("deploy-"), name.hasSuffix(".yaml") else { continue }
            let envID = String(name.dropFirst("deploy-".count).dropLast(".yaml".count))
            guard !envID.isEmpty, envID != "example" else { continue }
            let full = (workspaceDir as NSString).appendingPathComponent(name)
            found.append(ReleaseEnvironment(id: envID, label: envID.uppercased(), filePath: full))
        }
        found.sort { a, b in
            let order = ["sit": 0, "rc": 1, "prod": 2]
            let oa = order[a.id.lowercased()] ?? 99
            let ob = order[b.id.lowercased()] ?? 99
            if oa != ob { return oa < ob }
            return a.id < b.id
        }
        self.environments = found
        if !found.contains(where: { $0.id == selectedEnvID }), let first = found.first {
            self.selectedEnvID = first.id
        }
    }

    func switchEnvironment(_ envID: String) {
        guard envID != selectedEnvID else { return }
        selectedEnvID = envID
        selectedCluster = ""
        statusItems = []
        statusError = nil
        Task {
            await loadTopology()
            await refreshStatus()
        }
    }

    func updateWorkspaceDir(_ dir: String) {
        let trimmed = dir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        workspaceDir = trimmed
        discoverEnvironments()
        Task {
            await loadTopology()
            await refreshStatus()
        }
    }

    func loadTopology() async {
        guard let cli = cliPath, let env = selectedEnvironment else {
            topology = nil
            statusError = cliPath == nil
                ? "未找到 jenkins-build 可执行文件，请在设置中检查目录"
                : "目录中未找到 deploy-*.yaml 配置文件"
            return
        }
        let workDir = workspaceDir
        let result = await runCapture(cli: cli, args: ["topology", "-d", env.filePath], workDir: workDir)
        guard result.exitCode == 0, let data = result.stdout.data(using: .utf8) else {
            statusError = result.stderr.isEmpty ? "读取拓扑配置失败" : result.stderr
            return
        }
        do {
            let decoded = try JSONDecoder().decode(TopologySummary.self, from: data)
            self.topology = decoded
            self.statusError = nil
            if !decoded.services.contains(where: { $0.module == selectedModule }),
               let first = decoded.services.first?.module {
                self.selectedModule = first
            }
        } catch {
            self.statusError = "解析拓扑 JSON 失败: \(error.localizedDescription)"
        }
    }

    // MARK: - Status Polling

    func refreshStatus(moduleFilter: String? = nil) async {
        guard let cli = cliPath, let env = selectedEnvironment else {
            statusError = "未找到 jenkins-build 或环境配置文件"
            return
        }
        isLoadingStatus = true
        statusError = nil
        defer { isLoadingStatus = false }

        var args = ["status", "-d", env.filePath, "-json"]
        if let mod = moduleFilter, !mod.isEmpty {
            args += ["-svc", mod]
        }
        if !selectedCluster.isEmpty {
            args += ["-cluster", selectedCluster]
        }

        let result = await runCapture(cli: cli, args: args, workDir: workspaceDir)
        guard result.exitCode == 0, let data = result.stdout.data(using: .utf8) else {
            statusError = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if statusError?.isEmpty ?? true {
                statusError = "查询状态失败 (exit \(result.exitCode))"
            }
            return
        }

        do {
            let decoded = try JSONDecoder().decode([ServiceStatusItem].self, from: data)
            if let mod = moduleFilter, !mod.isEmpty, !statusItems.isEmpty {
                // Merge partial refresh into existing dashboard rows
                var map = Dictionary(uniqueKeysWithValues: statusItems.map { ($0.id, $0) })
                for item in decoded {
                    map[item.id] = item
                }
                let orderedKeys = statusItems.map(\.id)
                var merged: [ServiceStatusItem] = orderedKeys.compactMap { map.removeValue(forKey: $0) }
                merged.append(contentsOf: decoded.filter { map[$0.id] != nil })
                self.statusItems = merged
            } else {
                self.statusItems = decoded
            }
            self.lastStatusUpdate = Date()
        } catch {
            self.statusError = "解析状态 JSON 失败: \(error.localizedDescription)"
        }
    }

    // MARK: - Visual Plan Orchestration (replaces hand-writing projects.yaml)

    var dependencyItems: [ReleasePlanItem] {
        planItems.filter { $0.type == .dependency }
    }

    var serviceItems: [ReleasePlanItem] {
        planItems.filter { $0.type == .service }
    }

    var enabledDependencyCount: Int {
        planItems.filter { $0.type == .dependency && $0.enabled }.count
    }

    var enabledServiceCount: Int {
        planItems.filter { $0.type == .service && $0.enabled }.count
    }

    var globalDerivedDependencies: [String] {
        planItems
            .filter { $0.type == .dependency && $0.enabled }
            .compactMap { item in
                let m = item.module.trimmingCharacters(in: .whitespacesAndNewlines)
                let v = item.version.trimmingCharacters(in: .whitespacesAndNewlines)
                return (!m.isEmpty && !v.isEmpty) ? "\(m)@\(v)" : nil
            }
    }

    func effectiveDependencies(for item: ReleasePlanItem) -> [String] {
        var merged: [String: String] = [:]
        var order: [String] = []
        for dep in globalDerivedDependencies + item.dependencies {
            let parts = dep.split(separator: "@", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            if merged[parts[0]] == nil {
                order.append(parts[0])
            }
            merged[parts[0]] = parts[1]
        }
        return order.compactMap { mod in merged[mod].map { "\(mod)@\($0)" } }
    }

    func addDependency(module: String) {
        let trimmed = module.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        rememberDependency(trimmed)
        if let idx = planItems.firstIndex(where: { $0.type == .dependency && $0.module == trimmed }) {
            planItems[idx].enabled = true
            return
        }
        planItems.append(ReleasePlanItem(
            type: .dependency,
            module: trimmed,
            version: versionText,
            sourceBranch: branchText,
            targetBranch: targetBranchText
        ))
        Task { await fetchGitRefs(module: trimmed, type: .dependency) }
    }

    func addService(module: String) {
        let trimmed = module.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let idx = planItems.firstIndex(where: { $0.type == .service && $0.module == trimmed }) {
            planItems[idx].enabled = true
            return
        }
        planItems.append(ReleasePlanItem(
            type: .service,
            module: trimmed,
            version: versionText,
            sourceBranch: branchText,
            targetBranch: targetBranchText
        ))
        Task { await fetchGitRefs(module: trimmed, type: .service) }
    }

    func addAllTopologyServices() {
        for mod in availableModules {
            addService(module: mod)
        }
    }

    func removePlanItem(id: UUID) {
        planItems.removeAll(where: { $0.id == id })
    }

    func clearPlanItems(type: ReleasePlanItemType? = nil) {
        if let type {
            planItems.removeAll(where: { $0.type == type })
        } else {
            planItems.removeAll()
        }
    }

    func applyDefaultsToPlan(onlyType: ReleasePlanItemType? = nil) {
        let ver = versionText.trimmingCharacters(in: .whitespacesAndNewlines)
        let src = branchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let dst = targetBranchText.trimmingCharacters(in: .whitespacesAndNewlines)
        for idx in planItems.indices {
            if let onlyType, planItems[idx].type != onlyType { continue }
            if !ver.isEmpty { planItems[idx].version = ver }
            if !src.isEmpty { planItems[idx].sourceBranch = src }
            if !dst.isEmpty { planItems[idx].targetBranch = dst }
        }
    }

    func addOverrideDependency(to itemID: UUID, depSpec: String) {
        let trimmed = depSpec.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("@"), let idx = planItems.firstIndex(where: { $0.id == itemID }) else { return }
        let modPrefix = String(trimmed.split(separator: "@", maxSplits: 1).first ?? "")
        planItems[idx].dependencies.removeAll { $0.hasPrefix(modPrefix + "@") }
        planItems[idx].dependencies.append(trimmed)
    }

    func removeOverrideDependency(from itemID: UUID, depSpec: String) {
        guard let idx = planItems.firstIndex(where: { $0.id == itemID }) else { return }
        planItems[idx].dependencies.removeAll { $0 == depSpec }
    }

    func renderProjectsYAML() -> String {
        let ordered = planItems.filter { $0.enabled && $0.type == .dependency }
            + planItems.filter { $0.enabled && $0.type == .service }
        guard !ordered.isEmpty else { return "projects: []\n" }

        var lines: [String] = ["projects:"]
        for item in ordered {
            lines.append("  - module: \(yamlScalar(item.module))")
            lines.append("    type: \(item.type.rawValue)")
            let mr = item.mrNumber.trimmingCharacters(in: .whitespacesAndNewlines)
            if !mr.isEmpty {
                lines.append("    mr-number: \(yamlScalar(mr))")
            }
            lines.append("    version: \(yamlScalar(item.version))")
            let src = item.sourceBranch.trimmingCharacters(in: .whitespacesAndNewlines)
            if !src.isEmpty {
                lines.append("    source-branch: \(yamlScalar(src))")
            }
            let dst = item.targetBranch.trimmingCharacters(in: .whitespacesAndNewlines)
            if !dst.isEmpty {
                lines.append("    target-branch: \(yamlScalar(dst))")
            }
            if item.type == .service && !item.dependencies.isEmpty {
                lines.append("    dependencies:")
                for dep in item.dependencies {
                    lines.append("      - \(yamlScalar(dep))")
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private func yamlScalar(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "\"\"" }
        let needsQuote = trimmed.contains(":") || trimmed.contains("#") || trimmed.contains("\"")
            || trimmed.contains(" ") || trimmed.allSatisfy(\.isNumber)
        if needsQuote {
            let escaped = trimmed.replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }
        return trimmed
    }

    private func writeTempProjectsYAML() throws -> String {
        let enabled = planItems.filter { $0.enabled }
        guard !enabled.isEmpty else {
            throw NSError(domain: "WorkDeck", code: 1, userInfo: [NSLocalizedDescriptionKey: "编排列表为空，请先添加至少一个依赖或服务"])
        }
        for item in enabled {
            if item.module.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw NSError(domain: "WorkDeck", code: 2, userInfo: [NSLocalizedDescriptionKey: "存在模块名为空的条目"])
            }
            if item.version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw NSError(domain: "WorkDeck", code: 3, userInfo: [NSLocalizedDescriptionKey: "模块 \(item.module) 未填写版本号"])
            }
        }
        let yaml = renderProjectsYAML()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("workdeck-projects-\(UUID().uuidString.prefix(8)).yaml")
        try yaml.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    func importProjectsYAML() {
        let panel = NSOpenPanel()
        panel.title = "导入 projects.yaml 到可视编排"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: workspaceDir)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        Task {
            await loadProjectsYAMLIntoPlan(path: url.path)
        }
    }

    func loadProjectsYAMLIntoPlan(path: String) async {
        guard let cli = cliPath else {
            statusError = "未找到 jenkins-build 可执行文件"
            return
        }
        let res = await runCapture(cli: cli, args: ["projects-json", "-p", path], workDir: workspaceDir)
        guard res.exitCode == 0, let data = res.stdout.data(using: .utf8) else {
            statusError = res.stderr.isEmpty ? "解析 projects.yaml 失败" : res.stderr
            return
        }
        do {
            let decoded = try JSONDecoder().decode([CLIProjectJSON].self, from: data)
            self.planItems = decoded.map { p in
                ReleasePlanItem(
                    enabled: true,
                    type: p.type == "dependency" ? .dependency : .service,
                    module: p.module,
                    version: p.version ?? versionText,
                    sourceBranch: p.source_branch ?? branchText,
                    targetBranch: p.target_branch ?? targetBranchText,
                    mrNumber: p.mr_number ?? "",
                    dependencies: p.dependencies ?? []
                )
            }
            self.mode = .orchestrator
            self.statusError = nil
            appendLog("✅ 已从 \(URL(fileURLWithPath: path).lastPathComponent) 导入 \(self.planItems.count) 个编排条目")
        } catch {
            statusError = "解析项目 JSON 失败: \(error.localizedDescription)"
        }
    }

    func importFromGitLabExcel(fileName: String) async -> Bool {
        let trimmed = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let cli = cliPath else { return false }
        isImportingExcel = true
        defer { isImportingExcel = false }

        let tmpOut = FileManager.default.temporaryDirectory
            .appendingPathComponent("workdeck-excel-\(UUID().uuidString.prefix(8)).yaml").path
        let res = await runCapture(
            cli: cli,
            args: ["excel", "-c", configYamlPath, "-f", trimmed, "-o", tmpOut],
            workDir: workspaceDir
        )
        guard res.exitCode == 0 else {
            let msg = res.stderr.isEmpty ? res.stdout : res.stderr
            statusError = "拉取 Excel 失败: \(msg.trimmingCharacters(in: .whitespacesAndNewlines))"
            return false
        }
        await loadProjectsYAMLIntoPlan(path: tmpOut)
        try? FileManager.default.removeItem(atPath: tmpOut)
        return statusError == nil
    }

    func exportProjectsYAML() {
        let panel = NSSavePanel()
        panel.title = "导出为 projects.yaml"
        panel.nameFieldStringValue = "projects.yaml"
        panel.directoryURL = URL(fileURLWithPath: workspaceDir)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try renderProjectsYAML().write(to: url, atomically: true, encoding: .utf8)
            appendLog("✅ 已导出编排文件: \(url.path)")
        } catch {
            statusError = "导出失败: \(error.localizedDescription)"
        }
    }

    private func savePlanItems() {
        if let data = try? JSONEncoder().encode(planItems) {
            UserDefaults.standard.set(data, forKey: Self.planKey)
        }
    }

    private static func loadSavedPlanItems() -> [ReleasePlanItem] {
        guard let data = UserDefaults.standard.data(forKey: Self.planKey),
              let items = try? JSONDecoder().decode([ReleasePlanItem].self, from: data) else {
            return []
        }
        return items
    }

    // MARK: - Release / Run / Build Stage / Fetch / Deploy / Restart Actions

    func runRelease() {
        guard let env = selectedEnvironment else { return }
        var args = ["release", "-c", configYamlPath, "-d", env.filePath]
        let title: String

        switch mode {
        case .single:
            let svc = selectedModule.trimmingCharacters(in: .whitespacesAndNewlines)
            let ver = versionText.trimmingCharacters(in: .whitespacesAndNewlines)
            let br = branchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let mr = mrNumberText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !svc.isEmpty, !ver.isEmpty else {
                appendLog("❌ 请先填写服务模块名和版本号")
                taskState = .failed("参数不完整")
                return
            }
            args += ["-svc", svc, "-ver", ver]
            if !br.isEmpty { args += ["-branch", br] }
            if !mr.isEmpty { args += ["-mr", mr] }
            title = "\(dryRun ? "[预演] " : "")发布 \(svc)@\(ver) (\(env.label))"
        case .orchestrator:
            do {
                let tmpPath = try writeTempProjectsYAML()
                args += ["-p", tmpPath]
                title = "\(dryRun ? "[预演] " : "")编排发布 (\(enabledDependencyCount)依赖/\(enabledServiceCount)服务 · \(env.label))"
            } catch {
                appendLog("❌ \(error.localizedDescription)")
                taskState = .failed("编排校验失败")
                return
            }
        }

        if !selectedCluster.isEmpty { args += ["-cluster", selectedCluster] }
        if dryRun { args.append("-dry-run") }
        if skipBuild { args.append("-skip-build") }
        if skipFetch { args.append("-skip-fetch") }

        let refreshMod = (mode == .single) ? selectedModule : ""
        runStreaming(title: title, args: args, refreshModuleAfter: dryRun ? nil : refreshMod)
    }

    /// Runs `jenkins-build <subcmd>` (`run`, `tag`, `deps`, `build`, `check`) without SSH fetch/deploy.
    func runBuildSubcommand(_ subcmd: String, label: String) {
        var args = [subcmd, "-c", configYamlPath]
        let title: String

        switch mode {
        case .single:
            let svc = selectedModule.trimmingCharacters(in: .whitespacesAndNewlines)
            let ver = versionText.trimmingCharacters(in: .whitespacesAndNewlines)
            let br = branchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let mr = mrNumberText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !svc.isEmpty, !ver.isEmpty else {
                appendLog("❌ 请先填写服务模块名和版本号")
                taskState = .failed("参数不完整")
                return
            }
            if subcmd == "run" || subcmd == "tag" || subcmd == "deps" {
                args += ["-svc", svc, "-ver", ver]
                if !br.isEmpty { args += ["-branch", br] }
                if !mr.isEmpty { args += ["-mr", mr] }
            } else {
                // build/check require a projects file
                let item = ReleasePlanItem(type: .service, module: svc, version: ver, sourceBranch: br, targetBranch: br, mrNumber: mr)
                let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("workdeck-single-\(UUID().uuidString.prefix(8)).yaml")
                let yaml = "projects:\n  - module: \(yamlScalar(item.module))\n    type: service\n    version: \(yamlScalar(item.version))\n"
                try? yaml.write(to: tmpURL, atomically: true, encoding: .utf8)
                args += ["-p", tmpURL.path]
            }
            title = "\(label) \(svc)@\(ver)"
        case .orchestrator:
            do {
                let tmpPath = try writeTempProjectsYAML()
                args += ["-p", tmpPath]
                title = "\(label) (\(enabledDependencyCount)依赖/\(enabledServiceCount)服务)"
            } catch {
                appendLog("❌ \(error.localizedDescription)")
                taskState = .failed("编排校验失败")
                return
            }
        }

        runStreaming(title: title, args: args, refreshModuleAfter: nil)
    }

    func runFetch() {
        guard let env = selectedEnvironment else { return }
        var args = ["fetch", "-c", configYamlPath, "-d", env.filePath]
        let title: String
        switch mode {
        case .single:
            let svc = selectedModule.trimmingCharacters(in: .whitespacesAndNewlines)
            let ver = versionText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !svc.isEmpty, !ver.isEmpty else {
                appendLog("❌ 请填写服务名和版本号")
                taskState = .failed("参数不完整")
                return
            }
            args += ["-svc", svc, "-ver", ver]
            title = "\(dryRun ? "[预演] " : "")拉包 \(svc)@\(ver)"
        case .orchestrator:
            do {
                let tmpPath = try writeTempProjectsYAML()
                args += ["-p", tmpPath]
                title = "\(dryRun ? "[预演] " : "")批量拉包 (\(enabledServiceCount)服务)"
            } catch {
                appendLog("❌ \(error.localizedDescription)")
                taskState = .failed("编排校验失败")
                return
            }
        }
        if dryRun { args.append("-dry-run") }
        runStreaming(title: title, args: args, refreshModuleAfter: nil)
    }

    func runDeploy(moduleOverride: String? = nil, versionOverride: String? = nil, clusterOverride: String? = nil) {
        guard let env = selectedEnvironment else { return }
        var args = ["deploy", "-c", configYamlPath, "-d", env.filePath]
        let title: String
        let cluster = clusterOverride ?? selectedCluster

        if let mod = moduleOverride, let ver = versionOverride {
            args += ["-svc", mod, "-ver", ver]
            title = "\(dryRun ? "[预演] " : "")部署 \(mod)@\(ver) (\(env.label))"
        } else if mode == .single {
            let svc = selectedModule.trimmingCharacters(in: .whitespacesAndNewlines)
            let ver = versionText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !svc.isEmpty, !ver.isEmpty else {
                appendLog("❌ 请填写服务名和版本号")
                taskState = .failed("参数不完整")
                return
            }
            args += ["-svc", svc, "-ver", ver]
            title = "\(dryRun ? "[预演] " : "")部署 \(svc)@\(ver) (\(env.label))"
        } else {
            do {
                let tmpPath = try writeTempProjectsYAML()
                args += ["-p", tmpPath]
                title = "\(dryRun ? "[预演] " : "")批量部署 (\(enabledServiceCount)服务 · \(env.label))"
            } catch {
                appendLog("❌ \(error.localizedDescription)")
                taskState = .failed("编排校验失败")
                return
            }
        }

        if !cluster.isEmpty { args += ["-cluster", cluster] }
        if dryRun { args.append("-dry-run") }
        let refreshMod = moduleOverride ?? (mode == .single ? selectedModule : "")
        runStreaming(title: title, args: args, refreshModuleAfter: dryRun ? nil : refreshMod)
    }

    func runRestart(
        moduleOverride: String? = nil,
        clusterOverride: String? = nil,
        hostOverride: String? = nil,
        mkServiceOverride: String? = nil,
        versionOverride: String? = nil,
        fetchFirst: Bool = false
    ) {
        guard let env = selectedEnvironment else { return }
        var args = ["restart", "-c", configYamlPath, "-d", env.filePath]
        let cluster = clusterOverride ?? selectedCluster
        let cleanVer = versionOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanHost = hostOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanMk = mkServiceOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title: String

        if let mod = moduleOverride {
            args += ["-svc", mod]
            let targetLabel = !cleanMk.isEmpty ? cleanMk : mod
            let scopeLabel = !cleanHost.isEmpty ? cleanHost : (cluster.isEmpty ? env.label : "\(env.label)/\(cluster)")
            let verSuffix = !cleanVer.isEmpty ? "@\(cleanVer)" : ""
            let actionLabel = !cleanVer.isEmpty ? "切版本并重启" : "重启"
            title = "\(dryRun ? "[预演] " : "")\(actionLabel) \(targetLabel)\(verSuffix) (\(scopeLabel))"
        } else if mode == .single {
            let svc = selectedModule.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !svc.isEmpty else {
                appendLog("❌ 请先选择服务")
                taskState = .failed("未选择服务")
                return
            }
            args += ["-svc", svc]
            let cLabel = cluster.isEmpty ? env.label : "\(env.label)/\(cluster)"
            title = "\(dryRun ? "[预演] " : "")重启 \(svc) (\(cLabel))"
        } else {
            do {
                let tmpPath = try writeTempProjectsYAML()
                args += ["-p", tmpPath]
                title = "\(dryRun ? "[预演] " : "")批量重启 (\(enabledServiceCount)服务 · \(env.label))"
            } catch {
                appendLog("❌ \(error.localizedDescription)")
                taskState = .failed("编排校验失败")
                return
            }
        }

        if !cleanVer.isEmpty {
            args += ["-ver", cleanVer]
            if fetchFirst {
                args.append("-fetch")
            }
        }
        if !cleanHost.isEmpty {
            args += ["-host", cleanHost]
        } else if !cluster.isEmpty {
            args += ["-cluster", cluster]
        }
        if !cleanMk.isEmpty {
            args += ["-mk", cleanMk]
        }
        if dryRun { args.append("-dry-run") }
        runStreaming(title: title, args: args, refreshModuleAfter: dryRun ? nil : "")
    }

    func cancelCurrentTask() {
        guard let proc = activeProcess, proc.isRunning else { return }
        proc.terminate()
        appendLog("⚠️ 用户手动中止任务")
        taskState = .failed("已中止")
        activeProcess = nil
    }

    func clearLogs() {
        logLines.removeAll()
        currentCommandPreview = ""
        if !taskState.isRunning {
            taskState = .idle
        }
    }

    func copyLogs() {
        let text = logLines.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func pickWorkspaceDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择 jenkins-build 工作目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: workspaceDir)
        if panel.runModal() == .OK, let url = panel.url {
            updateWorkspaceDir(url.path)
            settingsFeedback = "已切换工作目录: \(url.path)"
            settingsError = nil
        }
    }

    func switchToManagedWorkspace() {
        do {
            try FileManager.default.createDirectory(atPath: Self.managedWorkspaceDir, withIntermediateDirectories: true)
            updateWorkspaceDir(Self.managedWorkspaceDir)
            settingsFeedback = "已切换到应用托管目录"
            settingsError = nil
        } catch {
            settingsError = "创建托管目录失败: \(error.localizedDescription)"
        }
    }

    func openWorkspaceInFinder() {
        try? FileManager.default.createDirectory(atPath: workspaceDir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: workspaceDir))
    }

    func openFileInEditor(_ path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    private func ensureWorkspaceDirExists() throws {
        try FileManager.default.createDirectory(atPath: workspaceDir, withIntermediateDirectories: true)
    }

    func uploadCLIBinary() {
        let panel = NSOpenPanel()
        panel.title = "上传 jenkins-build 可执行文件"
        panel.message = "选择编译好的 jenkins-build 二进制文件（将拷贝至当前工作目录并自动授予可执行权限）"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let srcURL = panel.url else { return }

        do {
            try ensureWorkspaceDirExists()
            let dstURL = URL(fileURLWithPath: uploadedCLIPath)
            if srcURL.standardizedFileURL != dstURL.standardizedFileURL {
                if FileManager.default.fileExists(atPath: dstURL.path) {
                    try FileManager.default.removeItem(at: dstURL)
                }
                try FileManager.default.copyItem(at: srcURL, to: dstURL)
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dstURL.path)
            settingsFeedback = "✅ 已上传 CLI: \(srcURL.lastPathComponent) → \(dstURL.path)"
            settingsError = nil
            objectWillChange.send()
            Task {
                await loadTopology()
            }
        } catch {
            settingsError = "上传 CLI 失败: \(error.localizedDescription)"
            settingsFeedback = nil
        }
    }

    func removeUploadedCLI() {
        let dstURL = URL(fileURLWithPath: uploadedCLIPath)
        guard FileManager.default.fileExists(atPath: dstURL.path) else { return }
        do {
            try FileManager.default.removeItem(at: dstURL)
            settingsFeedback = "已移除自定义 CLI，当前回退为: \(cliSourceLabel)"
            settingsError = nil
            objectWillChange.send()
            Task {
                await loadTopology()
            }
        } catch {
            settingsError = "移除 CLI 失败: \(error.localizedDescription)"
        }
    }

    func uploadConfigYAML() {
        let panel = NSOpenPanel()
        panel.title = "上传 config.yaml（GitLab / Jenkins 凭据配置）"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let srcURL = panel.url else { return }

        do {
            try ensureWorkspaceDirExists()
            let dstURL = URL(fileURLWithPath: configYamlPath)
            if srcURL.standardizedFileURL != dstURL.standardizedFileURL {
                if FileManager.default.fileExists(atPath: dstURL.path) {
                    try FileManager.default.removeItem(at: dstURL)
                }
                try FileManager.default.copyItem(at: srcURL, to: dstURL)
            }
            settingsFeedback = "✅ 已上传基础配置: \(srcURL.lastPathComponent) → config.yaml"
            settingsError = nil
            objectWillChange.send()
        } catch {
            settingsError = "上传 config.yaml 失败: \(error.localizedDescription)"
            settingsFeedback = nil
        }
    }

    func uploadDeployYAMLs(envNameOverride: String = "") {
        let panel = NSOpenPanel()
        panel.title = "上传环境部署配置 (deploy-*.yaml)"
        panel.message = "支持多选（如 deploy-sit.yaml、deploy-rc.yaml）；非 deploy- 开头的文件将自动命名为 deploy-<名称>.yaml"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }

        do {
            try ensureWorkspaceDirExists()
            var importedNames: [String] = []
            let cleanOverride = envNameOverride
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .replacingOccurrences(of: "[^a-z0-9_-]", with: "", options: .regularExpression)

            for srcURL in panel.urls {
                let targetName = normalizedDeployFilename(for: srcURL, envOverride: panel.urls.count == 1 ? cleanOverride : "")
                let dstURL = URL(fileURLWithPath: workspaceDir).appendingPathComponent(targetName)
                if srcURL.standardizedFileURL != dstURL.standardizedFileURL {
                    if FileManager.default.fileExists(atPath: dstURL.path) {
                        try FileManager.default.removeItem(at: dstURL)
                    }
                    try FileManager.default.copyItem(at: srcURL, to: dstURL)
                }
                importedNames.append(targetName)
            }
            discoverEnvironments()
            settingsFeedback = "✅ 已导入环境配置: \(importedNames.joined(separator: ", "))"
            settingsError = nil
            Task {
                await loadTopology()
                await refreshStatus()
            }
        } catch {
            settingsError = "上传环境配置失败: \(error.localizedDescription)"
            settingsFeedback = nil
        }
    }

    func deleteEnvironmentConfig(_ env: ReleaseEnvironment) {
        do {
            try FileManager.default.removeItem(atPath: env.filePath)
            discoverEnvironments()
            settingsFeedback = "已删除环境配置: \((env.filePath as NSString).lastPathComponent)"
            settingsError = nil
            Task {
                await loadTopology()
                await refreshStatus()
            }
        } catch {
            settingsError = "删除环境配置失败: \(error.localizedDescription)"
        }
    }

    private func normalizedDeployFilename(for url: URL, envOverride: String) -> String {
        if !envOverride.isEmpty {
            return "deploy-\(envOverride).yaml"
        }
        let stem = url.deletingPathExtension().lastPathComponent
        if stem.hasPrefix("deploy-") && stem.count > "deploy-".count {
            return "\(stem).yaml"
        }
        let sanitized = stem.lowercased().replacingOccurrences(of: "[^a-z0-9_-]", with: "", options: .regularExpression)
        let finalID = sanitized.isEmpty ? "custom" : sanitized
        return "deploy-\(finalID).yaml"
    }

    // MARK: - Live Deployed Versions & GitLab Refs (Branches / Tags / MRs)

    func deployedVersionsKey(for item: ServiceStatusItem) -> String {
        "\(item.host):\(item.service)"
    }

    func fetchDeployedVersions(for item: ServiceStatusItem) async {
        guard let cli = cliPath, let env = selectedEnvironment else {
            deployedVersionsError = "未找到 jenkins-build 或环境配置"
            return
        }
        isLoadingDeployedVersions = true
        deployedVersionsError = nil
        defer { isLoadingDeployedVersions = false }

        let args = [
            "versions",
            "-d", env.filePath,
            "-host", item.host,
            "-svc", item.module,
            "-mk", item.service,
            "-json"
        ]
        let result = await runCapture(cli: cli, args: args, workDir: workspaceDir)
        guard result.exitCode == 0, let data = result.stdout.data(using: .utf8) else {
            deployedVersionsError = result.stderr.isEmpty ? "拉取节点已有版本失败" : result.stderr
            return
        }
        do {
            let decoded = try JSONDecoder().decode(DeployedVersionsReport.self, from: data)
            deployedVersionsCache[deployedVersionsKey(for: item)] = decoded
        } catch {
            deployedVersionsError = "解析版本列表失败: \(error.localizedDescription)"
        }
    }

    func fetchGitRefs(module: String, type: ReleasePlanItemType = .service, force: Bool = false) async {
        let trimmed = module.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !force, gitRefsCache[trimmed] != nil { return }
        if loadingGitRefsModules.contains(trimmed) { return }
        guard let cli = cliPath, hasConfigYaml else { return }

        loadingGitRefsModules.insert(trimmed)
        gitRefsError = nil
        defer { loadingGitRefsModules.remove(trimmed) }

        let args = [
            "git-refs",
            "-c", configYamlPath,
            "-svc", trimmed,
            "-type", type.rawValue,
            "-json"
        ]
        let result = await runCapture(cli: cli, args: args, workDir: workspaceDir)
        guard result.exitCode == 0, let data = result.stdout.data(using: .utf8) else {
            gitRefsError = result.stderr.isEmpty ? "拉取 \(trimmed) 分支/Tag 失败" : result.stderr
            return
        }
        do {
            let decoded = try JSONDecoder().decode(GitRefsReport.self, from: data)
            gitRefsCache[trimmed] = decoded
        } catch {
            gitRefsError = "解析 \(trimmed) Git 信息失败: \(error.localizedDescription)"
        }
    }

    func refsForDefaults() -> GitRefsReport? {
        if !selectedModule.isEmpty, let r = gitRefsCache[selectedModule] {
            return r
        }
        if let firstSvc = planItems.first(where: { $0.type == .service }), let r = gitRefsCache[firstSvc.module] {
            return r
        }
        if let first = planItems.first, let r = gitRefsCache[first.module] {
            return r
        }
        return gitRefsCache.values.first
    }

    // MARK: - SSH Passwordless Setup

    func pickSSHKeyFile() {
        let panel = NSOpenPanel()
        panel.title = "选择本地 SSH 私钥或公钥文件"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        let sshDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".ssh", isDirectory: true)
        if FileManager.default.fileExists(atPath: sshDir.path) {
            panel.directoryURL = sshDir
        }
        if panel.runModal() == .OK, let url = panel.url {
            var path = url.path
            if path.hasSuffix(".pub") {
                path = String(path.dropLast(4))
            }
            sshKeyOverride = path
            Task {
                await checkSSHNodes()
            }
        }
    }

    func checkSSHNodes(env: ReleaseEnvironment? = nil) async {
        guard let cli = cliPath, let targetEnv = env ?? selectedEnvironment else {
            sshSetupError = cliPath == nil
                ? "未找到 jenkins-build 可执行文件，请先在配置中上传 CLI"
                : "未找到环境配置文件 (deploy-*.yaml)"
            return
        }
        isCheckingSSH = true
        sshSetupError = nil
        sshSetupFeedback = nil
        defer { isCheckingSSH = false }

        var args = ["ssh-check", "-d", targetEnv.filePath, "-json"]
        let customKey = sshKeyOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        if !customKey.isEmpty {
            args += ["-key", customKey]
        }

        let result = await runCapture(cli: cli, args: args, workDir: workspaceDir)
        guard result.exitCode == 0, let data = result.stdout.data(using: .utf8) else {
            sshSetupError = result.stderr.isEmpty
                ? "检测节点免密状态失败（请确认 CLI 已升级支持 ssh-check）"
                : result.stderr
            return
        }
        do {
            let decoded = try JSONDecoder().decode(SSHCheckReport.self, from: data)
            self.sshReport = decoded
            self.sshSetupError = nil
        } catch {
            sshSetupError = "解析免密检测结果失败: \(error.localizedDescription)"
        }
    }

    func runSSHSetup(hosts: [String], password: String, env: ReleaseEnvironment? = nil) async -> Bool {
        guard let cli = cliPath, let targetEnv = env ?? selectedEnvironment else {
            sshSetupError = "未找到 jenkins-build 或环境配置"
            return false
        }
        let uniqueHosts = Array(Set(hosts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        guard !uniqueHosts.isEmpty else {
            sshSetupError = "请先勾选至少一个需要写入公钥的节点"
            return false
        }
        guard !password.isEmpty else {
            sshSetupError = "请输入目标节点的一次性 SSH 密码"
            return false
        }

        isRunningSSHSetup = true
        sshSetupError = nil
        sshSetupFeedback = nil
        defer { isRunningSSHSetup = false }

        var args = [
            "ssh-setup",
            "-d", targetEnv.filePath,
            "-hosts", uniqueHosts.joined(separator: ","),
            "-password-stdin",
            "-json"
        ]
        let customKey = sshKeyOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        if !customKey.isEmpty {
            args += ["-key", customKey]
        }

        let stdinPayload = (password + "\n").data(using: .utf8)
        let result = await runCapture(cli: cli, args: args, workDir: workspaceDir, stdinData: stdinPayload)
        guard result.exitCode == 0, let data = result.stdout.data(using: .utf8) else {
            sshSetupError = result.stderr.isEmpty
                ? "批量写入公钥失败 (exit \(result.exitCode))"
                : result.stderr
            return false
        }

        do {
            let batchReport = try JSONDecoder().decode(SSHCheckReport.self, from: data)
            // Merge updated results into existing report so unselected nodes keep their status.
            if let existing = self.sshReport {
                let updatedByID = Dictionary(uniqueKeysWithValues: batchReport.nodes.map { ($0.id, $0) })
                let mergedNodes = existing.nodes.map { updatedByID[$0.id] ?? $0 }
                let existingIDs = Set(existing.nodes.map(\.id))
                let extraNodes = batchReport.nodes.filter { !existingIDs.contains($0.id) }
                self.sshReport = SSHCheckReport(key: batchReport.key, nodes: mergedNodes + extraNodes)
            } else {
                self.sshReport = batchReport
            }

            let installed = batchReport.nodes.filter { $0.status == "INSTALLED" }.count
            let alreadyOK = batchReport.nodes.filter { $0.status == "ALREADY_OK" }.count
            let failed = batchReport.nodes.filter { $0.status == "FAILED" }.count

            if failed == 0 {
                let keyNote = batchReport.key.generated == true ? "（已自动生成本地 ed25519 密钥）" : ""
                if installed > 0 && alreadyOK > 0 {
                    sshSetupFeedback = "✅ 成功写入并验证 \(installed) 台节点，\(alreadyOK) 台原本已免密\(keyNote)"
                } else if installed > 0 {
                    sshSetupFeedback = "✅ 成功写入并验证 \(installed) 台节点免密通过\(keyNote)"
                } else {
                    sshSetupFeedback = "✅ 所选 \(alreadyOK) 台节点均已免密"
                }
                sshSetupError = nil
            } else {
                sshSetupError = "完成：成功 \(installed + alreadyOK) 台，失败 \(failed) 台（请核对失败节点的密码或跳板机配置）"
            }

            if installed > 0 {
                Task {
                    await self.refreshStatus()
                }
            }
            return failed == 0
        } catch {
            sshSetupError = "解析写入结果失败: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Service Runtime Log Viewer

    func openServiceLogs(for item: ServiceStatusItem) {
        let target = ServiceLogTarget(
            host: item.host,
            cluster: item.cluster,
            module: item.module,
            service: item.service
        )
        activeLogTarget = target
        startServiceLogStream()
    }

    func startServiceLogStream() {
        stopServiceLogStream()
        guard let target = activeLogTarget,
              let cli = cliPath,
              let env = selectedEnvironment else {
            serviceLogError = "未找到 jenkins-build 或环境配置"
            return
        }

        let sessionID = UUID()
        currentLogSessionID = sessionID
        serviceLogLines = []
        serviceLogFileName = ""
        serviceLogError = nil
        isStreamingServiceLog = true

        var args = [
            "logs",
            "-d", env.filePath,
            "-host", target.host,
            "-mk", target.service,
            "-lines", "\(serviceLogTailLines)",
        ]
        if serviceLogFollow {
            args.append("-follow")
        }
        if serviceLogKind == .stdoutLog {
            args.append("-out")
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: cli)
        proc.arguments = args
        proc.currentDirectoryURL = URL(fileURLWithPath: workspaceDir)
        proc.environment = baseEnvironment()

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        logProcess = proc

        let lineBuffer = LockedLineBuffer()

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            guard let chunk = String(data: data, encoding: .utf8) else { return }
            let completed = lineBuffer.append(chunk)
            if !completed.isEmpty {
                Task { @MainActor [weak self] in
                    guard let self, self.currentLogSessionID == sessionID else { return }
                    for raw in completed {
                        self.ingestServiceLogLine(raw)
                    }
                }
            }
        }

        proc.terminationHandler = { [weak self] p in
            pipe.fileHandleForReading.readabilityHandler = nil
            let tail = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let leftover = lineBuffer.drain(withTail: tail)
            let code = p.terminationStatus

            Task { @MainActor [weak self] in
                guard let self, self.currentLogSessionID == sessionID else { return }
                if !leftover.isEmpty {
                    for line in leftover.components(separatedBy: "\n") where !line.isEmpty {
                        self.ingestServiceLogLine(line.trimmingCharacters(in: CharacterSet(charactersIn: "\r")))
                    }
                }
                self.isStreamingServiceLog = false
                self.logProcess = nil
                if code != 0 && self.serviceLogLines.isEmpty {
                    self.serviceLogError = "读取日志失败 (exit \(code))"
                }
            }
        }

        do {
            try proc.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            isStreamingServiceLog = false
            logProcess = nil
            serviceLogError = "启动日志流失败: \(error.localizedDescription)"
        }
    }

    private func ingestServiceLogLine(_ raw: String) {
        let cleaned = Self.stripANSI(raw)
        if cleaned.hasPrefix("LOG_FILE:") {
            serviceLogFileName = String(cleaned.dropFirst("LOG_FILE:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return
        }
        serviceLogLines.append(cleaned)
        if serviceLogLines.count > 5000 {
            serviceLogLines.removeFirst(serviceLogLines.count - 5000)
        }
    }

    func stopServiceLogStream() {
        currentLogSessionID = UUID()
        if let proc = logProcess, proc.isRunning {
            proc.terminate()
        }
        logProcess = nil
        isStreamingServiceLog = false
    }

    func closeServiceLogs() {
        stopServiceLogStream()
        activeLogTarget = nil
    }

    func copyServiceLogs(_ lines: [String]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    // MARK: - Process Execution Helpers

    private func baseEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extra = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if let existing = env["PATH"], !existing.isEmpty {
            env["PATH"] = "\(existing):\(extra)"
        } else {
            env["PATH"] = extra
        }
        return env
    }

    private func appendLog(_ line: String) {
        let cleaned = Self.stripANSI(line)
        logLines.append(cleaned)
        if logLines.count > 2000 {
            logLines.removeFirst(logLines.count - 2000)
        }
    }

    private static func stripANSI(_ s: String) -> String {
        guard s.contains("\u{001B}") else { return s }
        return s.replacingOccurrences(of: #"\x1B\[[0-9;?]*[A-Za-z]"#, with: "", options: .regularExpression)
    }

    private func runStreaming(title: String, args: [String], refreshModuleAfter: String?) {
        guard !taskState.isRunning else { return }
        guard let cli = cliPath else {
            appendLog("❌ 未找到 jenkins-build 二进制文件")
            taskState = .failed("缺少 CLI")
            return
        }

        let runID = UUID()
        currentRunID = runID
        taskState = .running(title)
        currentCommandPreview = "jenkins-build " + args.joined(separator: " ")
        logLines = ["$ \(currentCommandPreview)", ""]

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: cli)
        proc.arguments = args
        proc.currentDirectoryURL = URL(fileURLWithPath: workspaceDir)
        proc.environment = baseEnvironment()

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        activeProcess = proc

        let lineBuffer = LockedLineBuffer()

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            guard let chunk = String(data: data, encoding: .utf8) else { return }
            let completed = lineBuffer.append(chunk)

            if !completed.isEmpty {
                Task { @MainActor [weak self] in
                    guard let self, self.currentRunID == runID else { return }
                    for line in completed {
                        self.appendLog(line)
                    }
                }
            }
        }

        proc.terminationHandler = { [weak self] p in
            pipe.fileHandleForReading.readabilityHandler = nil
            let remainingData = pipe.fileHandleForReading.readDataToEndOfFile()
            let tail = String(data: remainingData, encoding: .utf8) ?? ""
            let leftover = lineBuffer.drain(withTail: tail)

            let exitCode = p.terminationStatus
            Task { @MainActor [weak self] in
                guard let self, self.currentRunID == runID else { return }
                if !leftover.isEmpty {
                    for line in leftover.components(separatedBy: "\n") where !line.isEmpty {
                        self.appendLog(line.trimmingCharacters(in: CharacterSet(charactersIn: "\r")))
                    }
                }
                self.activeProcess = nil
                if exitCode == 0 {
                    self.taskState = .succeeded(title)
                    if let mod = refreshModuleAfter {
                        await self.refreshStatus(moduleFilter: mod)
                    }
                } else {
                    if self.taskState != .failed("已中止") {
                        self.taskState = .failed("\(title) (exit \(exitCode))")
                    }
                }
            }
        }

        do {
            try proc.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            activeProcess = nil
            appendLog("❌ 启动失败: \(error.localizedDescription)")
            taskState = .failed("启动失败")
        }
    }

    private func runCapture(
        cli: String,
        args: [String],
        workDir: String,
        stdinData: Data? = nil
    ) async -> (exitCode: Int32, stdout: String, stderr: String) {
        let env = baseEnvironment()
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: cli)
                proc.arguments = args
                proc.currentDirectoryURL = URL(fileURLWithPath: workDir)
                proc.environment = env

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                var inPipe: Pipe?
                if stdinData != nil {
                    let p = Pipe()
                    proc.standardInput = p
                    inPipe = p
                }

                do {
                    try proc.run()
                    if let payload = stdinData, let p = inPipe {
                        p.fileHandleForWriting.write(payload)
                        try? p.fileHandleForWriting.close()
                    }
                    var outData = Data()
                    var errData = Data()
                    let group = DispatchGroup()
                    group.enter()
                    DispatchQueue.global(qos: .userInitiated).async {
                        outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                        group.leave()
                    }
                    group.enter()
                    DispatchQueue.global(qos: .userInitiated).async {
                        errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                        group.leave()
                    }
                    proc.waitUntilExit()
                    group.wait()
                    let stdout = String(data: outData, encoding: .utf8) ?? ""
                    let stderr = String(data: errData, encoding: .utf8) ?? ""
                    continuation.resume(returning: (proc.terminationStatus, stdout, stderr))
                } catch {
                    continuation.resume(returning: (-1, "", error.localizedDescription))
                }
            }
        }
    }
}
