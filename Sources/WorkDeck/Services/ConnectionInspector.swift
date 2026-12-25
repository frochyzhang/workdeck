import Foundation

struct TrackedTunnelConnection: Identifiable, Hashable {
    let id: UUID = UUID()
    let profileId: UUID
    let protocolName: String
    let sourceEndpoint: String
    let remoteIP: String
    let remotePort: String
    let openedAt: Date
    var closedAt: Date?
    let targetLabel: String

    var isActive: Bool { closedAt == nil }
    var destinationEndpoint: String { "\(remoteIP):\(remotePort)" }
}

struct ExternalSshuttleProcess: Identifiable, Hashable {
    var id: Int32 { pid }
    let pid: Int32
    let elapsed: String
    let command: String
}

struct IPv4CIDR {
    let network: UInt32
    let mask: UInt32
    let prefixLength: Int

    init?(_ cidr: String) {
        let trimmed = cidr.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "/")
        guard let ipPart = parts.first, let ipVal = Self.parseIPv4(String(ipPart)) else { return nil }
        let prefix: Int
        if parts.count == 2, let p = Int(parts[1]), p >= 0, p <= 32 {
            prefix = p
        } else if parts.count == 1 {
            prefix = 32
        } else {
            return nil
        }
        let m: UInt32 = prefix == 0 ? 0 : (~UInt32(0) << UInt32(32 - prefix))
        self.mask = m
        self.network = ipVal & m
        self.prefixLength = prefix
    }

    func contains(ip: String) -> Bool {
        guard let val = Self.parseIPv4(ip) else { return false }
        return (val & mask) == network
    }

    static func parseIPv4(_ str: String) -> UInt32? {
        let octets = str.split(separator: ".")
        guard octets.count == 4 else { return nil }
        var result: UInt32 = 0
        for part in octets {
            guard let byte = UInt32(part), byte <= 255 else { return nil }
            result = (result << 8) | byte
        }
        return result
    }

    /// Returns the most specific (longest prefix) target label matching `ip` in `profile`.
    static func bestLabel(for ip: String, in profile: TunnelProfile) -> String {
        let matches: [(prefix: Int, label: String)] = profile.targets.compactMap { rule in
            guard !rule.label.trimmingCharacters(in: .whitespaces).isEmpty,
                  let cidr = IPv4CIDR(rule.normalizedCIDR),
                  cidr.contains(ip: ip) else { return nil }
            return (cidr.prefixLength, rule.label)
        }
        return matches.max(by: { $0.prefix < $1.prefix })?.label ?? ""
    }
}

enum ConnectionInspector {
    /// Detects any external sshuttle processes started outside ShuttleDeck (e.g. from Terminal).
    static func fetchExternalSshuttleProcesses(ownedPIDs: Set<Int32>) async -> [ExternalSshuttleProcess] {
        let output = await runShell(executable: "/bin/ps", arguments: ["-axo", "pid=,ppid=,etime=,command="])
        guard !output.isEmpty else { return [] }

        struct ProcRow {
            let pid: Int32
            let ppid: Int32
            let elapsed: String
            let command: String
        }

        var rows: [ProcRow] = []
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let parts = line.split(maxSplits: 3, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 4,
                  let pid = Int32(parts[0]),
                  let ppid = Int32(parts[1]) else { continue }
            rows.append(ProcRow(pid: pid, ppid: ppid, elapsed: String(parts[2]), command: String(parts[3])))
        }

        var managedTree = ownedPIDs
        managedTree.insert(ProcessInfo.processInfo.processIdentifier)
        var changed = true
        while changed {
            changed = false
            for row in rows where managedTree.contains(row.ppid) && !managedTree.contains(row.pid) {
                managedTree.insert(row.pid)
                changed = true
            }
        }

        var externals: [ExternalSshuttleProcess] = []
        for row in rows {
            if managedTree.contains(row.pid) { continue }
            let cmd = row.command
            guard cmd.contains("sshuttle") else { continue }
            if cmd.contains("--firewall") || cmd.contains("sudo ") || cmd.contains("/usr/bin/script") || cmd.contains("ShuttleDeck") || cmd.contains("WorkDeck") {
                continue
            }
            externals.append(ExternalSshuttleProcess(pid: row.pid, elapsed: row.elapsed, command: cmd))
        }
        return externals
    }

    private static func runShell(executable: String, arguments: [String]) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments
                let outPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = Pipe()
                do {
                    try proc.run()
                    let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    let text = String(decoding: data, as: UTF8.self)
                    continuation.resume(returning: text)
                } catch {
                    continuation.resume(returning: "")
                }
            }
        }
    }
}
