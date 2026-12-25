import Foundation
import AppKit
import Darwin
import SwiftUI

struct HostRecord: Identifiable, Hashable {
    var id: String { "\(host)|\(ip)" }
    let ip: String
    let host: String
}

enum DNSModeState: Equatable {
    case proxy
    case domain
    case unset
    case inconsistent

    var shortLabel: String {
        switch self {
        case .proxy: return "代理"
        case .domain: return "域名"
        case .unset: return "未设置"
        case .inconsistent: return "异常"
        }
    }

    var badgeColor: Color {
        switch self {
        case .proxy: return Color(red: 0.14, green: 0.52, blue: 0.96)
        case .domain: return AppTheme.connectedGreen
        case .unset: return .secondary
        case .inconsistent: return AppTheme.connectingAmber
        }
    }

    var iconSymbol: String {
        switch self {
        case .proxy: return "arrow.left.arrow.right.circle.fill"
        case .domain: return "globe"
        case .unset: return "minus.circle"
        case .inconsistent: return "exclamationmark.triangle.fill"
        }
    }

    func detail(proxyIP: String, domainIP: String) -> String {
        switch self {
        case .proxy: return "当前解析到代理 IP：\(proxyIP)"
        case .domain: return "当前解析到域名 IP：\(domainIP)"
        case .unset: return "当前没有为切换域名设置 hosts 解析"
        case .inconsistent: return "切换域名的 /etc/hosts 配置不一致"
        }
    }
}

struct DNSConfig: Codable, Equatable {
    var proxyIP: String
    var domainIP: String
    var managedDomains: [String]

    static let defaultDomains: [String] = [
        "git.example.com",
        "devops.example.com"
    ]
}

@MainActor
final class DNSSwitcherManager: ObservableObject {
    @Published var config: DNSConfig
    @Published var state: DNSModeState = .unset
    @Published var entries: [HostRecord] = []
    @Published var isBusy: Bool = false
    @Published var passwordlessDNSConfigured: Bool = false
    @Published var statusBanner: (isError: Bool, message: String)?

    private let configFileURL: URL
    nonisolated private static let helperPath = "/usr/local/libexec/shuttledeck-dns-helper"
    nonisolated private static let sudoersPath = "/etc/sudoers.d/shuttledeck_dns"

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("WorkDeck", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.configFileURL = dir.appendingPathComponent("dns_config.json")

        let legacyFile = appSupport.appendingPathComponent("ShuttleDeck/dns_config.json")
        if !FileManager.default.fileExists(atPath: configFileURL.path),
           FileManager.default.fileExists(atPath: legacyFile.path) {
            try? FileManager.default.copyItem(at: legacyFile, to: configFileURL)
        }

        if FileManager.default.fileExists(atPath: configFileURL.path),
           let data = try? Data(contentsOf: configFileURL),
           let decoded = try? JSONDecoder().decode(DNSConfig.self, from: data) {
            self.config = decoded
        } else {
            // Migrate saved proxyIP / domainIP from legacy `local.frochy.dns-switcher` preferences if present
            let legacy = UserDefaults(suiteName: "local.frochy.dns-switcher")
            let initialProxy = legacy?.string(forKey: "proxyIP") ?? "192.168.1.10"
            let initialDomain = legacy?.string(forKey: "domainIP") ?? "10.0.0.10"
            self.config = DNSConfig(
                proxyIP: initialProxy,
                domainIP: initialDomain,
                managedDomains: DNSConfig.defaultDomains
            )
            saveConfig()
        }

        refresh()
    }

    func saveConfig() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(config) {
            try? data.write(to: configFileURL, options: .atomic)
        }
    }

    func updateIPs(proxyIP: String, domainIP: String) -> (Bool, String) {
        let p = proxyIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let d = domainIP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidIPAddress(p), Self.isValidIPAddress(d) else {
            return (false, "代理 IP 和域名 IP 都必须是有效的 IPv4 或 IPv6 地址。")
        }
        config.proxyIP = p
        config.domainIP = d
        saveConfig()
        refresh()
        statusBanner = (false, "已保存切换 IP 配置（如需立即生效，请点击上方对应切换按钮）")
        return (true, "")
    }

    func addManagedDomain(_ raw: String) -> (Bool, String) {
        let host = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.isValidHostname(host) else {
            return (false, "域名格式无效，只能包含字母、数字、点、连字符或下划线。")
        }
        if config.managedDomains.contains(host) {
            return (false, "该域名已在切换列表中。")
        }
        config.managedDomains.append(host)
        saveConfig()
        refresh()
        return (true, "")
    }

    func removeManagedDomain(_ host: String) {
        config.managedDomains.removeAll { $0 == host }
        saveConfig()
        refresh()
    }

    func refresh() {
        let contents = (try? String(contentsOfFile: "/etc/hosts", encoding: .utf8)) ?? ""
        self.state = computeState(from: contents)
        self.entries = parseHostEntries(from: contents)
        self.passwordlessDNSConfigured = FileManager.default.isExecutableFile(atPath: Self.helperPath)
            && FileManager.default.fileExists(atPath: Self.sudoersPath)
    }

    /// One-click installs the root-owned helper + visudo-validated sudoers rule so all DNS switches run without password prompts.
    func installPasswordlessDNS() {
        guard !isBusy else { return }
        isBusy = true
        statusBanner = nil

        let currentUser = NSUserName()
        let helperScript = Self.helperScriptSource
        let sudoersContent = """
        # Installed by ShuttleDeck for passwordless /etc/hosts DNS switching
        \(currentUser) ALL=(root) NOPASSWD: \(Self.helperPath) *
        \(currentUser) ALL=(root) NOPASSWD: \(Self.helperPath)
        """

        let tmpHelper = FileManager.default.temporaryDirectory.appendingPathComponent("sd_dns_helper_\(UUID().uuidString)")
        let tmpSudoers = FileManager.default.temporaryDirectory.appendingPathComponent("sd_dns_sudoers_\(UUID().uuidString)")
        do {
            try helperScript.write(to: tmpHelper, atomically: true, encoding: .utf8)
            try sudoersContent.write(to: tmpSudoers, atomically: true, encoding: .utf8)
        } catch {
            isBusy = false
            statusBanner = (true, "生成临时配置文件失败：\(error.localizedDescription)")
            return
        }

        let installCmd = """
        set -e
        /usr/sbin/visudo -cf '\(tmpSudoers.path)'
        /bin/mkdir -p /usr/local/libexec
        /bin/cp '\(tmpHelper.path)' '\(Self.helperPath)'
        /usr/sbin/chown root:wheel '\(Self.helperPath)'
        /bin/chmod 755 '\(Self.helperPath)'
        /bin/cp '\(tmpSudoers.path)' '\(Self.sudoersPath)'
        /usr/sbin/chown root:wheel '\(Self.sudoersPath)'
        /bin/chmod 440 '\(Self.sudoersPath)'
        """

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let res = DNSSwitcherManager.runWithAdministratorPrivileges(installCmd)
            try? FileManager.default.removeItem(at: tmpHelper)
            try? FileManager.default.removeItem(at: tmpSudoers)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isBusy = false
                self.refresh()
                if res.0 {
                    self.statusBanner = (false, "已配置免密 DNS 切换（仅授权受限脚本 \(Self.helperPath)），后续切换秒生效免输密码")
                } else {
                    self.statusBanner = (true, "免密配置未完成：\(res.1)")
                }
            }
        }
    }

    // MARK: - Privileged Operations

    func switchToProxy() {
        applySwitch(ip: config.proxyIP, label: "代理 (\(config.proxyIP))")
    }

    func switchToDomain() {
        applySwitch(ip: config.domainIP, label: "域名 (\(config.domainIP))")
    }

    func removeManagedOverrides() {
        applySwitch(ip: nil, label: "已移除切换域名解析")
    }

    func addOrReplaceHostEntry(ip rawIP: String, host rawHost: String) {
        let ip = rawIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.isValidIPAddress(ip) else {
            statusBanner = (true, "IP 地址无效：请输入有效的 IPv4 或 IPv6 地址")
            return
        }
        guard Self.isValidHostname(host) else {
            statusBanner = (true, "域名无效：只能包含字母、数字、点、连字符或下划线")
            return
        }
        if !config.managedDomains.contains(where: { $0.lowercased() == host }) {
            config.managedDomains.append(host)
            saveConfig()
        }
        let fallbackCmd = rewriteSingleCommand(host: host, matchingIP: nil, appendIP: ip)
        performDNSOperation(
            helperArgs: ["set-entry", ip, host],
            fallbackShell: fallbackCmd,
            successMessage: "已设置 \(host) → \(ip)",
            failurePrefix: "添加解析失败"
        )
    }

    func deleteHostEntry(_ entry: HostRecord) {
        guard Self.isValidIPAddress(entry.ip), Self.isValidHostname(entry.host) else {
            statusBanner = (true, "该记录包含非法字符，无法自动删除")
            return
        }
        let fallbackCmd = rewriteSingleCommand(host: entry.host, matchingIP: entry.ip, appendIP: nil)
        performDNSOperation(
            helperArgs: ["del-entry", entry.ip, entry.host],
            fallbackShell: fallbackCmd,
            successMessage: "已删除 \(entry.host) → \(entry.ip)",
            failurePrefix: "删除解析失败"
        )
    }

    func flushDNSCache() {
        let fallbackCmd = """
        set -e
        /usr/bin/dscacheutil -flushcache
        /usr/bin/killall -HUP mDNSResponder >/dev/null 2>&1 || true
        """
        performDNSOperation(
            helperArgs: ["flush"],
            fallbackShell: fallbackCmd,
            successMessage: "已刷新 macOS DNS 缓存",
            failurePrefix: "刷新 DNS 缓存失败"
        )
    }

    private func applySwitch(ip: String?, label: String) {
        guard !config.managedDomains.isEmpty else {
            statusBanner = (true, "切换域名列表为空，请先添加至少一个域名")
            return
        }
        if let ip, !Self.isValidIPAddress(ip) {
            statusBanner = (true, "切换 IP 配置无效，请先检查代理 IP / 域名 IP")
            return
        }
        guard config.managedDomains.allSatisfy({ Self.isValidHostname($0) }) else {
            statusBanner = (true, "切换域名列表包含非法域名")
            return
        }
        let fallbackCmd = buildBatchSwitchCommand(ip: ip, domains: config.managedDomains)
        let helperArgs: [String] = ip != nil
            ? (["switch", ip!] + config.managedDomains)
            : (["remove"] + config.managedDomains)
        let msg = ip == nil ? label : "已切换到 \(label)"
        performDNSOperation(
            helperArgs: helperArgs,
            fallbackShell: fallbackCmd,
            successMessage: msg,
            failurePrefix: "DNS 切换失败"
        )
    }

    private func performDNSOperation(
        helperArgs: [String],
        fallbackShell: String,
        successMessage: String,
        failurePrefix: String
    ) {
        guard !isBusy else { return }
        isBusy = true
        statusBanner = nil
        let useHelper = passwordlessDNSConfigured

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result: (Bool, String)
            if useHelper {
                let helperRes = DNSSwitcherManager.runPasswordlessHelper(args: helperArgs)
                if helperRes.0 {
                    result = helperRes
                } else {
                    // Fallback to system auth prompt if sudoers rule is stale/missing
                    result = DNSSwitcherManager.runWithAdministratorPrivileges(fallbackShell)
                }
            } else {
                result = DNSSwitcherManager.runWithAdministratorPrivileges(fallbackShell)
            }

            DispatchQueue.main.async {
                guard let self else { return }
                self.isBusy = false
                self.refresh()
                if result.0 {
                    self.statusBanner = (false, successMessage)
                } else {
                    self.statusBanner = (true, "\(failurePrefix)：\(result.1)")
                }
            }
        }
    }

    // MARK: - /etc/hosts Parsing

    private func computeState(from contents: String) -> DNSModeState {
        let domains = config.managedDomains
        guard !domains.isEmpty else { return .unset }

        var addresses: [String: Set<String>] = [:]
        domains.forEach { addresses[$0.lowercased()] = [] }

        for rawLine in contents.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.split(separator: "#", maxSplits: 1).first.map(String.init) ?? ""
            let fields = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard fields.count >= 2 else { continue }
            for host in fields.dropFirst() {
                let lower = host.lowercased()
                if addresses[lower] != nil {
                    addresses[lower, default: []].insert(fields[0])
                }
            }
        }

        let sets = domains.compactMap { addresses[$0.lowercased()] }
        if sets.allSatisfy({ $0.isEmpty }) { return .unset }
        if sets.allSatisfy({ $0 == Set([config.proxyIP]) }) { return .proxy }
        if sets.allSatisfy({ $0 == Set([config.domainIP]) }) { return .domain }
        return .inconsistent
    }

    private func parseHostEntries(from contents: String) -> [HostRecord] {
        let managedSet = Set(config.managedDomains.map { $0.lowercased() })
        guard !managedSet.isEmpty else { return [] }

        var seen = Set<HostRecord>()
        for rawLine in contents.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.split(separator: "#", maxSplits: 1).first.map(String.init) ?? ""
            let fields = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard fields.count >= 2 else { continue }
            for host in fields.dropFirst() where managedSet.contains(host.lowercased()) {
                seen.insert(HostRecord(ip: fields[0], host: host))
            }
        }
        return seen.sorted { lhs, rhs in
            let cmp = lhs.host.localizedStandardCompare(rhs.host)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return lhs.ip < rhs.ip
        }
    }

    // MARK: - Shell Command Builders (matching legacy DNS解析切换 safety)

    private func buildBatchSwitchCommand(ip: String?, domains: [String]) -> String {
        let domainList = domains.joined(separator: " ")
        var command = """
        set -e
        tmp=$(/usr/bin/mktemp /tmp/dns-switcher.XXXXXX)
        trap '/bin/rm -f "$tmp"' EXIT
        /usr/bin/awk 'BEGIN { split("\(domainList)", d, " "); for (i in d) target[d[i]]=1 } { drop=0; for (i=2; i<=NF; i++) if ($i in target) drop=1; if (!drop) print }' /etc/hosts > "$tmp"
        if [ ! -f /etc/hosts.dns-switcher.bak ]; then /bin/cp /etc/hosts /etc/hosts.dns-switcher.bak; fi
        """
        if let ip {
            for domain in domains {
                command += "\n/usr/bin/printf '%s\\n' '\(ip) \(domain)' >> \"$tmp\""
            }
        }
        command += """

        /bin/cat "$tmp" > /etc/hosts
        /usr/bin/dscacheutil -flushcache
        /usr/bin/killall -HUP mDNSResponder >/dev/null 2>&1 || true
        """
        return command
    }

    private func rewriteSingleCommand(host: String, matchingIP: String?, appendIP: String?) -> String {
        let targetIP = matchingIP ?? ""
        let matchAllIPs = matchingIP == nil ? "1" : "0"
        var command = """
        set -e
        tmp=$(/usr/bin/mktemp /tmp/dns-switcher.XXXXXX)
        trap '/bin/rm -f "$tmp"' EXIT
        /usr/bin/awk -v targetHost='\(host)' -v targetIP='\(targetIP)' -v allIPs='\(matchAllIPs)' '
        {
            raw=$0
            data=$0
            comment=""
            pos=index(data, "#")
            if (pos > 0) { comment=substr(data, pos); data=substr(data, 1, pos-1) }
            gsub(/^[ \\t]+|[ \\t]+$/, "", data)
            n=split(data, field, /[ \\t]+/)
            if (n < 2 || (allIPs != "1" && field[1] != targetIP)) { print raw; next }
            output=field[1]
            kept=0
            removed=0
            for (i=2; i<=n; i++) {
                if (field[i] == targetHost) removed=1
                else if (length(field[i]) > 0) { output=output " " field[i]; kept++ }
            }
            if (!removed) print raw
            else if (kept > 0) {
                if (comment != "") print output " " comment
                else print output
            }
        }' /etc/hosts > "$tmp"
        if [ ! -f /etc/hosts.dns-switcher.bak ]; then /bin/cp /etc/hosts /etc/hosts.dns-switcher.bak; fi
        """
        if let appendIP {
            command += "\n/usr/bin/printf '%s\\n' '\(appendIP) \(host) # ShuttleDeck DNS' >> \"$tmp\""
        }
        command += """

        /bin/cat "$tmp" > /etc/hosts
        /usr/bin/dscacheutil -flushcache
        /usr/bin/killall -HUP mDNSResponder >/dev/null 2>&1 || true
        """
        return command
    }

    nonisolated private static func runPasswordlessHelper(args: [String]) -> (Bool, String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        proc.arguments = ["-n", helperPath] + args
        let errPipe = Pipe()
        proc.standardOutput = Pipe()
        proc.standardError = errPipe
        do {
            try proc.run()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            if proc.terminationStatus == 0 {
                return (true, "")
            }
            let errMsg = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return (false, errMsg)
        } catch {
            return (false, error.localizedDescription)
        }
    }

    private static let helperScriptSource = """
    #!/bin/sh
    set -e
    PATH=/usr/bin:/bin:/usr/sbin:/sbin

    validate_ip() {
        printf '%s' "$1" | /usr/bin/grep -Eq '^[0-9A-Fa-f.:]+$'
    }

    validate_host() {
        printf '%s' "$1" | /usr/bin/grep -Eq '^[A-Za-z0-9._-]+$'
    }

    flush_dns() {
        /usr/bin/dscacheutil -flushcache
        /usr/bin/killall -HUP mDNSResponder >/dev/null 2>&1 || true
    }

    backup_hosts() {
        if [ ! -f /etc/hosts.dns-switcher.bak ]; then
            /bin/cp /etc/hosts /etc/hosts.dns-switcher.bak
        fi
    }

    action="$1"
    shift || true

    case "$action" in
        flush)
            flush_dns
            ;;
        switch)
            ip="$1"
            shift || true
            validate_ip "$ip" || { echo "invalid ip" >&2; exit 1; }
            [ "$#" -gt 0 ] || { echo "no domains" >&2; exit 1; }
            for d in "$@"; do validate_host "$d" || { echo "invalid host: $d" >&2; exit 1; }; done
            tmp=$(/usr/bin/mktemp /tmp/dns-switcher.XXXXXX)
            trap '/bin/rm -f "$tmp"' EXIT
            dlist="$*"
            /usr/bin/awk -v dlist="$dlist" 'BEGIN { split(dlist, d, " "); for (i in d) target[d[i]]=1 } { drop=0; for (i=2; i<=NF; i++) if ($i in target) drop=1; if (!drop) print }' /etc/hosts > "$tmp"
            backup_hosts
            for d in "$@"; do
                /usr/bin/printf '%s %s\\n' "$ip" "$d" >> "$tmp"
            done
            /bin/cat "$tmp" > /etc/hosts
            flush_dns
            ;;
        remove)
            [ "$#" -gt 0 ] || { echo "no domains" >&2; exit 1; }
            for d in "$@"; do validate_host "$d" || { echo "invalid host: $d" >&2; exit 1; }; done
            tmp=$(/usr/bin/mktemp /tmp/dns-switcher.XXXXXX)
            trap '/bin/rm -f "$tmp"' EXIT
            dlist="$*"
            /usr/bin/awk -v dlist="$dlist" 'BEGIN { split(dlist, d, " "); for (i in d) target[d[i]]=1 } { drop=0; for (i=2; i<=NF; i++) if ($i in target) drop=1; if (!drop) print }' /etc/hosts > "$tmp"
            backup_hosts
            /bin/cat "$tmp" > /etc/hosts
            flush_dns
            ;;
        set-entry|del-entry)
            ip="$1"
            host="$2"
            validate_ip "$ip" || { echo "invalid ip" >&2; exit 1; }
            validate_host "$host" || { echo "invalid host" >&2; exit 1; }
            all_ips=1
            [ "$action" = "del-entry" ] && all_ips=0
            tmp=$(/usr/bin/mktemp /tmp/dns-switcher.XXXXXX)
            trap '/bin/rm -f "$tmp"' EXIT
            /usr/bin/awk -v targetHost="$host" -v targetIP="$ip" -v allIPs="$all_ips" '
            {
                raw=$0; data=$0; comment=""
                pos=index(data, "#")
                if (pos > 0) { comment=substr(data, pos); data=substr(data, 1, pos-1) }
                gsub(/^[ \\t]+|[ \\t]+$/, "", data)
                n=split(data, field, /[ \\t]+/)
                if (n < 2 || (allIPs != "1" && field[1] != targetIP)) { print raw; next }
                output=field[1]; kept=0; removed=0
                for (i=2; i<=n; i++) {
                    if (field[i] == targetHost) removed=1
                    else if (length(field[i]) > 0) { output=output " " field[i]; kept++ }
                }
                if (!removed) print raw
                else if (kept > 0) {
                    if (comment != "") print output " " comment
                    else print output
                }
            }' /etc/hosts > "$tmp"
            backup_hosts
            if [ "$action" = "set-entry" ]; then
                /usr/bin/printf '%s %s # ShuttleDeck DNS\\n' "$ip" "$host" >> "$tmp"
            fi
            /bin/cat "$tmp" > /etc/hosts
            flush_dns
            ;;
        *)
            echo "unknown action" >&2
            exit 1
            ;;
    esac
    """

    nonisolated private static func runWithAdministratorPrivileges(_ command: String) -> (Bool, String) {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges with prompt \"WorkDeck 请求修改 /etc/hosts 与刷新 DNS 缓存\""

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        let errPipe = Pipe()
        proc.standardOutput = Pipe()
        proc.standardError = errPipe
        do {
            try proc.run()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            if proc.terminationStatus == 0 {
                return (true, "")
            }
            let errMsg = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return (false, errMsg.isEmpty ? "用户取消了管理员授权" : errMsg)
        } catch {
            return (false, error.localizedDescription)
        }
    }

    // MARK: - Validation

    static func isValidIPAddress(_ value: String) -> Bool {
        var ipv4 = in_addr()
        var ipv6 = in6_addr()
        return value.withCString { inet_pton(AF_INET, $0, &ipv4) == 1 }
            || value.withCString { inet_pton(AF_INET6, $0, &ipv6) == 1 }
    }

    static func isValidHostname(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 253,
              !value.hasPrefix("."), !value.hasSuffix("."), !value.contains("..") else {
            return false
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._"))
        guard value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        return value.split(separator: ".").allSatisfy { !$0.isEmpty && $0.count <= 63 }
    }
}
