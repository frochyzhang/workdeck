import Foundation
import SwiftUI

enum ProfileAccent: String, Codable, CaseIterable, Identifiable {
    case indigo
    case teal
    case blue
    case emerald
    case orange
    case rose

    var id: String { rawValue }

    var label: String {
        switch self {
        case .indigo: return "靛蓝"
        case .teal: return "青绿"
        case .blue: return "海蓝"
        case .emerald: return "翠绿"
        case .orange: return "琥珀"
        case .rose: return "玫红"
        }
    }

    var color: Color {
        switch self {
        case .indigo: return Color(red: 0.35, green: 0.39, blue: 0.96)
        case .teal: return Color(red: 0.08, green: 0.68, blue: 0.68)
        case .blue: return Color(red: 0.14, green: 0.52, blue: 0.96)
        case .emerald: return Color(red: 0.13, green: 0.72, blue: 0.45)
        case .orange: return Color(red: 0.95, green: 0.56, blue: 0.18)
        case .rose: return Color(red: 0.90, green: 0.30, blue: 0.46)
        }
    }
}

struct JumpHop: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var host: String
    var port: Int = 22
    var username: String
    var identityFile: String = ""
    var extraOptions: String = ""

    var displayAddress: String {
        let userPrefix = username.trimmingCharacters(in: .whitespaces).isEmpty ? "" : "\(username.trimmingCharacters(in: .whitespaces))@"
        let cleanHost = host.trimmingCharacters(in: .whitespaces)
        let portSuffix = port == 22 ? "" : ":\(port)"
        return "\(userPrefix)\(cleanHost)\(portSuffix)"
    }

    var effectiveName: String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? host : trimmed
    }

    var isValid: Bool {
        !host.trimmingCharacters(in: .whitespaces).isEmpty && port > 0 && port <= 65535
    }
}

struct TargetRule: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var label: String
    var address: String
    var isEnabled: Bool = true

    var normalizedCIDR: String {
        Self.normalizeAddress(address)
    }

    static func normalizeAddress(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.contains("/") {
            return trimmed
        }
        // Check IPv4 bare address -> append /32
        let parts = trimmed.split(separator: ".")
        if parts.count == 4, parts.allSatisfy({ Int($0).map { $0 >= 0 && $0 <= 255 } ?? false }) {
            return "\(trimmed)/32"
        }
        return trimmed
    }
}

struct ExcludeRule: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var label: String
    var address: String
    var isEnabled: Bool = true

    var normalizedCIDR: String {
        TargetRule.normalizeAddress(address)
    }
}

struct TunnelProfile: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var subtitle: String = ""
    var icon: String = "point.3.connected.trianglepath.dotted"
    var accent: ProfileAccent = .indigo
    var hops: [JumpHop] = []
    var targets: [TargetRule] = []
    var excludes: [ExcludeRule] = []
    var remotePython: String = ""
    var forwardDNS: Bool = false
    var autoNets: Bool = false
    var extraArgs: String = ""
    var updatedAt: Date = Date()

    var enabledTargets: [TargetRule] {
        targets.filter { $0.isEnabled && !$0.normalizedCIDR.isEmpty }
    }

    var enabledExcludes: [ExcludeRule] {
        excludes.filter { $0.isEnabled && !$0.normalizedCIDR.isEmpty }
    }

    var validationErrors: [String] {
        var errors: [String] = []
        if hops.isEmpty {
            errors.append("请至少添加 1 个跳板机节点")
        } else if hops.contains(where: { !$0.isValid }) {
            errors.append("存在未填写主机地址或端口无效的跳板机")
        }
        if enabledTargets.isEmpty && !autoNets {
            errors.append("请至少启用 1 个目标机器/网段（或开启自动路由 -N）")
        }
        return errors
    }

    static let availableIcons: [String] = [
        "point.3.connected.trianglepath.dotted",
        "server.rack",
        "network",
        "externaldrive.connected.to.line.below",
        "bolt.horizontal.circle",
        "lock.shield",
        "cpu",
        "globe.asia.australia"
    ]

    static func sampleDefault() -> TunnelProfile {
        TunnelProfile(
            name: "示例多跳通道",
            subtitle: "通过跳板机访问内网目标机器",
            icon: "point.3.connected.trianglepath.dotted",
            accent: .indigo,
            hops: [
                JumpHop(
                    name: "一级跳板",
                    host: "bastion.example.com",
                    port: 22,
                    username: "root"
                ),
                JumpHop(
                    name: "二级跳板",
                    host: "10.0.1.10",
                    port: 22,
                    username: "dev"
                )
            ],
            targets: [
                TargetRule(label: "内网服务示例", address: "10.0.2.100/32", isEnabled: true)
            ],
            excludes: [],
            remotePython: "python3",
            forwardDNS: false,
            autoNets: false,
            extraArgs: ""
        )
    }
}

enum ConnectionState: Equatable {
    case disconnected
    case connecting
    case connected(Date)
    case disconnecting
    case failed(String)

    var isActive: Bool {
        switch self {
        case .connecting, .connected, .disconnecting:
            return true
        case .disconnected, .failed:
            return false
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var label: String {
        switch self {
        case .disconnected: return "未连接"
        case .connecting: return "连接中..."
        case .connected: return "已连接"
        case .disconnecting: return "断开中..."
        case .failed: return "连接失败"
        }
    }

    var dotColor: Color {
        switch self {
        case .disconnected: return Color.secondary.opacity(0.45)
        case .connecting, .disconnecting: return .orange
        case .connected: return Color(red: 0.13, green: 0.78, blue: 0.45)
        case .failed: return Color(red: 0.92, green: 0.28, blue: 0.34)
        }
    }
}

struct LogEntry: Identifiable, Hashable {
    enum Level: String {
        case info
        case success
        case warning
        case error
        case output
    }

    let id: UUID = UUID()
    let timestamp: Date = Date()
    let level: Level
    let message: String
}

struct InteractivePrompt: Identifiable, Equatable {
    enum Kind: Equatable {
        case password(isSudo: Bool)
        case hostKeyConfirm
    }

    let id: UUID = UUID()
    let profileId: UUID
    let title: String
    let subtitle: String
    let rawPrompt: String
    let kind: Kind
}

struct SSHConfigHost: Identifiable, Hashable {
    let id: UUID = UUID()
    let alias: String
    let hostName: String
    let user: String
    let port: Int
    let identityFile: String
}
