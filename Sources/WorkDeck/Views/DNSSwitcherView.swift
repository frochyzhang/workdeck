import SwiftUI

struct DNSSwitcherView: View {
    @ObservedObject var dnsManager: DNSSwitcherManager

    @State private var editProxyIP: String = ""
    @State private var editDomainIP: String = ""
    @State private var newManagedDomain: String = ""
    @State private var newEntryIP: String = ""
    @State private var newEntryHost: String = ""
    @State private var searchHostText: String = ""
    @State private var localError: String?

    private var filteredEntries: [HostRecord] {
        let q = searchHostText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return dnsManager.entries }
        return dnsManager.entries.filter {
            $0.host.lowercased().contains(q) || $0.ip.lowercased().contains(q)
        }
    }

    private var ipsDirty: Bool {
        editProxyIP.trimmingCharacters(in: .whitespacesAndNewlines) != dnsManager.config.proxyIP
            || editDomainIP.trimmingCharacters(in: .whitespacesAndNewlines) != dnsManager.config.domainIP
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroStatusCard
                bannerArea
                quickSwitchCards
                ipAndDomainsConfigCard
                hostsEntriesCard
            }
            .padding(20)
        }
        .background(AppTheme.canvasBackground)
        .onAppear {
            syncFieldsFromConfig()
            dnsManager.refresh()
        }
        .onChange(of: dnsManager.config) { _, _ in
            syncFieldsFromConfig()
        }
    }

    private func syncFieldsFromConfig() {
        editProxyIP = dnsManager.config.proxyIP
        editDomainIP = dnsManager.config.domainIP
    }

    // MARK: - Hero Status

    private var heroStatusCard: some View {
        CardContainer(padding: 18) {
            HStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(dnsManager.state.badgeColor.gradient)
                        .frame(width: 50, height: 50)
                        .shadow(color: dnsManager.state.badgeColor.opacity(0.28), radius: 8, y: 3)
                    Image(systemName: dnsManager.state.iconSymbol)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Text("DNS 解析切换")
                            .font(.system(size: 19, weight: .bold))

                        Text("当前：\(dnsManager.state.shortLabel)")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(dnsManager.state.badgeColor.opacity(0.15)))
                            .foregroundStyle(dnsManager.state.badgeColor)
                    }
                    Text(dnsManager.state.detail(proxyIP: dnsManager.config.proxyIP, domainIP: dnsManager.config.domainIP))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        if dnsManager.passwordlessDNSConfigured {
                            dnsManager.statusBanner = (false, "免密 DNS 切换已就绪（/etc/sudoers.d/shuttledeck_dns），切换时无需输入密码")
                        } else {
                            dnsManager.installPasswordlessDNS()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: dnsManager.passwordlessDNSConfigured ? "checkmark.shield.fill" : "lock.shield")
                                .font(.system(size: 11.5))
                            Text(dnsManager.passwordlessDNSConfigured ? "免密切换已就绪" : "配置免密切换")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(dnsManager.passwordlessDNSConfigured ? AppTheme.connectedGreen.opacity(0.14) : Color.orange.opacity(0.15))
                        )
                        .foregroundStyle(dnsManager.passwordlessDNSConfigured ? AppTheme.connectedGreen : .orange)
                    }
                    .buttonStyle(.plain)
                    .disabled(dnsManager.isBusy)
                    .help("只需授权一次：安装受限 root 辅助脚本并写入 /etc/sudoers.d/shuttledeck_dns，之后切换 DNS 秒生效免输密码")

                    Button {
                        dnsManager.flushDNSCache()
                    } label: {
                        Label("刷新 DNS 缓存", systemImage: "sparkles")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .disabled(dnsManager.isBusy)

                    Button {
                        dnsManager.refresh()
                    } label: {
                        if dnsManager.isBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("重新读取", systemImage: "arrow.clockwise")
                                .font(.system(size: 12, weight: .medium))
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(dnsManager.isBusy)
                }
            }
        }
    }

    // MARK: - Feedback Banner

    @ViewBuilder
    private var bannerArea: some View {
        if let err = localError {
            feedbackBanner(isError: true, message: err) { localError = nil }
        } else if let banner = dnsManager.statusBanner {
            feedbackBanner(isError: banner.isError, message: banner.message) {
                dnsManager.statusBanner = nil
            }
        }
    }

    private func feedbackBanner(isError: Bool, message: String, onDismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? AppTheme.errorRed : AppTheme.connectedGreen)
            Text(message)
                .font(.system(size: 12.5))
            Spacer()
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill((isError ? AppTheme.errorRed : AppTheme.connectedGreen).opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke((isError ? AppTheme.errorRed : AppTheme.connectedGreen).opacity(0.28), lineWidth: 1)
        )
    }

    // MARK: - 3 Mode Switch Buttons

    private var quickSwitchCards: some View {
        HStack(spacing: 12) {
            modeActionCard(
                title: "切换到代理 IP",
                ipText: dnsManager.config.proxyIP,
                icon: "arrow.left.arrow.right.circle.fill",
                tint: Color(red: 0.14, green: 0.52, blue: 0.96),
                isSelected: dnsManager.state == .proxy
            ) {
                dnsManager.switchToProxy()
            }

            modeActionCard(
                title: "切换到域名 IP",
                ipText: dnsManager.config.domainIP,
                icon: "globe",
                tint: AppTheme.connectedGreen,
                isSelected: dnsManager.state == .domain
            ) {
                dnsManager.switchToDomain()
            }

            modeActionCard(
                title: "移除切换域名",
                ipText: "还原系统默认解析",
                icon: "minus.circle",
                tint: .orange,
                isSelected: dnsManager.state == .unset
            ) {
                dnsManager.removeManagedOverrides()
            }
        }
    }

    private func modeActionCard(
        title: String,
        ipText: String,
        icon: String,
        tint: Color,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(tint.opacity(isSelected ? 0.22 : 0.12))
                        .frame(width: 38, height: 38)
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(tint)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(tint)
                        }
                    }
                    Text(ipText)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.cardCornerRadius, style: .continuous)
                    .fill(isSelected ? tint.opacity(0.08) : AppTheme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.cardCornerRadius, style: .continuous)
                    .stroke(isSelected ? tint.opacity(0.55) : AppTheme.subtleBorder, lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(dnsManager.isBusy)
    }

    // MARK: - IP & Managed Domains Config

    private var ipAndDomainsConfigCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("切换 IP 与目标域名配置", systemImage: "slider.horizontal.3")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    if ipsDirty {
                        Button("保存 IP 配置") {
                            let res = dnsManager.updateIPs(proxyIP: editProxyIP, domainIP: editDomainIP)
                            localError = res.0 ? nil : res.1
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(dnsManager.isBusy)
                    }
                }

                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("代理 IP")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        TextField("例如 192.168.1.10", text: $editProxyIP)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                            .disabled(dnsManager.isBusy)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("域名 IP")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        TextField("例如 10.0.0.10", text: $editDomainIP)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                            .disabled(dnsManager.isBusy)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("一键切换控制的域名列表（\(dnsManager.config.managedDomains.count) 个）")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        HStack(spacing: 6) {
                            TextField("新增切换域名...", text: $newManagedDomain)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                                .frame(width: 210)
                                .onSubmit(addManagedDomain)
                            Button("添加", action: addManagedDomain)
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(newManagedDomain.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(dnsManager.config.managedDomains, id: \.self) { domain in
                                HStack(spacing: 6) {
                                    Text(domain)
                                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                    Button {
                                        dnsManager.removeManagedDomain(domain)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("从切换列表移除（不修改 /etc/hosts）")
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.05)))
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - /etc/hosts Entries Manager

    private var hostsEntriesCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("/etc/hosts 自定义解析记录", systemImage: "doc.plaintext")
                        .font(.system(size: 14, weight: .semibold))
                    Text("\(filteredEntries.count) 条")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.14)))
                        .foregroundStyle(.secondary)

                    Spacer()

                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextField("搜索域名或 IP...", text: $searchHostText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(width: 195)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.05)))
                }

                // Quick add single entry
                HStack(spacing: 8) {
                    TextField("IP 地址（如 10.0.0.20）", text: $newEntryIP)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                        .frame(width: 185)
                        .disabled(dnsManager.isBusy)
                        .onSubmit(addSingleEntry)

                    TextField("域名（如 service.example.com，已存在则替换）", text: $newEntryHost)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                        .disabled(dnsManager.isBusy)
                        .onSubmit(addSingleEntry)

                    Button {
                        addSingleEntry()
                    } label: {
                        Label("添加 / 替换", systemImage: "plus")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(dnsManager.isBusy || newEntryIP.trimmingCharacters(in: .whitespaces).isEmpty || newEntryHost.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if filteredEntries.isEmpty {
                    Text("当前 /etc/hosts 中没有目标域名列表里的解析记录")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                } else {
                    VStack(spacing: 5) {
                        ForEach(filteredEntries) { entry in
                            HStack(spacing: 10) {
                                Text(entry.ip)
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(dnsManager.state.badgeColor.opacity(0.12)))
                                    .foregroundStyle(dnsManager.state.badgeColor)
                                    .frame(width: 140, alignment: .leading)

                                Image(systemName: "arrow.right")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.tertiary)

                                Text(entry.host)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .textSelection(.enabled)

                                Spacer()

                                Button {
                                    dnsManager.deleteHostEntry(entry)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(AppTheme.errorRed.opacity(0.85))
                                }
                                .buttonStyle(.plain)
                                .disabled(dnsManager.isBusy)
                                .help("删除该条解析（保留同一行其他域名）")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.025)))
                        }
                    }
                }
            }
        }
    }

    private func addManagedDomain() {
        let res = dnsManager.addManagedDomain(newManagedDomain)
        if res.0 {
            newManagedDomain = ""
            localError = nil
        } else {
            localError = res.1
        }
    }

    private func addSingleEntry() {
        dnsManager.addOrReplaceHostEntry(ip: newEntryIP, host: newEntryHost)
        newEntryIP = ""
        newEntryHost = ""
    }
}
