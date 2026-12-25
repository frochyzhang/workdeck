import Foundation
import AppKit

@MainActor
final class ProfileStore: ObservableObject {
    @Published var profiles: [TunnelProfile] = []
    @Published var selectedProfileId: UUID?

    private let fileURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("WorkDeck", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("profiles.json")

        // Seamless migration from legacy ShuttleDeck folder
        let legacyFile = appSupport.appendingPathComponent("ShuttleDeck/profiles.json")
        if !FileManager.default.fileExists(atPath: fileURL.path),
           FileManager.default.fileExists(atPath: legacyFile.path) {
            try? FileManager.default.copyItem(at: legacyFile, to: fileURL)
        }

        load()
    }

    var selectedProfile: TunnelProfile? {
        guard let id = selectedProfileId else { return profiles.first }
        return profiles.first(where: { $0.id == id })
    }

    func binding(for id: UUID) -> TunnelProfile? {
        profiles.first(where: { $0.id == id })
    }

    func load() {
        if FileManager.default.fileExists(atPath: fileURL.path),
           let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([TunnelProfile].self, from: data),
           !decoded.isEmpty {
            self.profiles = decoded
            self.selectedProfileId = decoded.first?.id
        } else {
            let sample = TunnelProfile.sampleDefault()
            self.profiles = [sample]
            self.selectedProfileId = sample.id
            save()
        }
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(profiles) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func update(_ profile: TunnelProfile) {
        var updated = profile
        updated.updatedAt = Date()
        if let idx = profiles.firstIndex(where: { $0.id == updated.id }) {
            profiles[idx] = updated
            save()
        }
    }

    @discardableResult
    func addProfile() -> TunnelProfile {
        let newProfile = TunnelProfile(
            name: "新建通道 \(profiles.count + 1)",
            subtitle: "自定义 sshuttle 隧道配置",
            icon: "network",
            accent: ProfileAccent.allCases[profiles.count % ProfileAccent.allCases.count],
            hops: [
                JumpHop(name: "跳板机 1", host: "", port: 22, username: NSUserName())
            ],
            targets: [],
            remotePython: "python3"
        )
        profiles.append(newProfile)
        selectedProfileId = newProfile.id
        save()
        return newProfile
    }

    func duplicate(_ profile: TunnelProfile) {
        var copy = profile
        copy.id = UUID()
        copy.name = "\(profile.name) 副本"
        copy.hops = profile.hops.map { hop in
            var h = hop
            h.id = UUID()
            return h
        }
        copy.targets = profile.targets.map { t in
            var item = t
            item.id = UUID()
            return item
        }
        copy.excludes = profile.excludes.map { e in
            var item = e
            item.id = UUID()
            return item
        }
        copy.updatedAt = Date()
        profiles.append(copy)
        selectedProfileId = copy.id
        save()
    }

    func delete(_ id: UUID) {
        profiles.removeAll { $0.id == id }
        if selectedProfileId == id {
            selectedProfileId = profiles.first?.id
        }
        save()
    }

    func exportProfiles() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "workdeck-profiles.json"
        panel.title = "导出 WorkDeck 隧道配置"
        if panel.runModal() == .OK, let url = panel.url {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(profiles) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func importProfiles() -> Int {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.title = "导入 WorkDeck 隧道配置"
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url),
              let imported = try? JSONDecoder().decode([TunnelProfile].self, from: data) else {
            return 0
        }
        var added = 0
        for var p in imported {
            if profiles.contains(where: { $0.id == p.id }) {
                p.id = UUID()
                p.name = "\(p.name) (导入)"
            }
            profiles.append(p)
            added += 1
        }
        if let last = profiles.last, added > 0 {
            selectedProfileId = last.id
            save()
        }
        return added
    }

    /// Parses ~/.ssh/config into selectable jump hosts
    static func loadLocalSSHConfigHosts() -> [SSHConfigHost] {
        let path = (NSHomeDirectory() as NSString).appendingPathComponent(".ssh/config")
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }

        var results: [SSHConfigHost] = []
        var currentAlias: String?
        var hostName = ""
        var user = ""
        var port = 22
        var identityFile = ""

        func flush() {
            guard let alias = currentAlias, !alias.contains("*"), !alias.contains("?") else { return }
            let resolvedHost = hostName.isEmpty ? alias : hostName
            results.append(SSHConfigHost(
                alias: alias,
                hostName: resolvedHost,
                user: user,
                port: port,
                identityFile: identityFile
            ))
        }

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" })
            guard parts.count == 2 else { continue }
            let key = parts[0].lowercased()
            let val = parts[1].trimmingCharacters(in: .whitespaces)

            switch key {
            case "host":
                flush()
                currentAlias = val.split(separator: " ").first.map(String.init)
                hostName = ""
                user = ""
                port = 22
                identityFile = ""
            case "hostname":
                hostName = val
            case "user":
                user = val
            case "port":
                port = Int(val) ?? 22
            case "identityfile":
                identityFile = (val as NSString).expandingTildeInPath
            default:
                break
            }
        }
        flush()
        return results
    }
}
