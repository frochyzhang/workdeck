import SwiftUI

struct TargetsSectionView: View {
    @Binding var profile: TunnelProfile
    let isLocked: Bool

    @State private var newTargetAddr: String = ""
    @State private var newTargetLabel: String = ""
    @State private var showExcludes: Bool = false
    @State private var newExcludeAddr: String = ""
    @State private var newExcludeLabel: String = ""

    var body: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("目标机器 / 网段", systemImage: "target")
                        .font(.system(size: 14, weight: .semibold))
                    Text("自动补全 /32")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(profile.enabledTargets.count) / \(profile.targets.count) 已启用")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                // Quick-add bar
                HStack(spacing: 8) {
                    TextField("输入目标 IP 或 CIDR（如 10.0.2.100 或 10.0.0.0/16）", text: $newTargetAddr)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                        .disabled(isLocked)
                        .onSubmit(addTarget)

                    TextField("备注（如 SIT Redis）", text: $newTargetLabel)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)
                        .font(.system(size: 12.5))
                        .disabled(isLocked)
                        .onSubmit(addTarget)

                    Button {
                        addTarget()
                    } label: {
                        Label("添加", systemImage: "plus")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .disabled(isLocked || newTargetAddr.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if profile.targets.isEmpty {
                    HStack {
                        Spacer()
                        VStack(spacing: 6) {
                            Image(systemName: "network.slash")
                                .font(.system(size: 20))
                                .foregroundStyle(.tertiary)
                            Text("暂未添加目标机器，请在上方输入 IP 或网段")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 16)
                        Spacer()
                    }
                } else {
                    VStack(spacing: 6) {
                        ForEach($profile.targets) { $target in
                            HStack(spacing: 10) {
                                Toggle("", isOn: $target.isEnabled)
                                    .toggleStyle(.switch)
                                    .controlSize(.mini)
                                    .labelsHidden()
                                    .disabled(isLocked)

                                Text(target.normalizedCIDR)
                                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(target.isEnabled ? profile.accent.color.opacity(0.12) : Color.secondary.opacity(0.08))
                                    )
                                    .foregroundStyle(target.isEnabled ? profile.accent.color : .secondary)

                                TextField("添加备注...", text: $target.label)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(target.isEnabled ? .primary : .secondary)
                                    .disabled(isLocked)

                                Spacer()

                                if !isLocked {
                                    Button {
                                        profile.targets.removeAll { $0.id == target.id }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(.secondary.opacity(0.65))
                                    }
                                    .buttonStyle(.plain)
                                    .help("删除目标")
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color.primary.opacity(0.025))
                            )
                        }
                    }
                }

                Divider()
                    .padding(.top, 2)

                // Collapsible Excludes (-x)
                DisclosureGroup(isExpanded: $showExcludes) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("排除 IP/网段（-x，例如跳板机自身 IP）", text: $newExcludeAddr)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                                .disabled(isLocked)
                                .onSubmit(addExclude)
                            TextField("备注", text: $newExcludeLabel)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 140)
                                .font(.system(size: 12))
                                .disabled(isLocked)
                                .onSubmit(addExclude)
                            Button("添加排除", action: addExclude)
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(isLocked || newExcludeAddr.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        .padding(.top, 6)

                        ForEach($profile.excludes) { $ex in
                            HStack(spacing: 10) {
                                Toggle("", isOn: $ex.isEnabled)
                                    .toggleStyle(.switch)
                                    .controlSize(.mini)
                                    .labelsHidden()
                                    .disabled(isLocked)

                                Text("-x \(ex.normalizedCIDR)")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(ex.isEnabled ? .orange : .secondary)

                                Text(ex.label)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)

                                Spacer()

                                if !isLocked {
                                    Button {
                                        profile.excludes.removeAll { $0.id == ex.id }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(.secondary.opacity(0.65))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.06)))
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("排除网段 (-x)")
                            .font(.system(size: 12.5, weight: .medium))
                        if !profile.excludes.isEmpty {
                            Text("\(profile.enabledExcludes.count)")
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.orange.opacity(0.16)))
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
        }
        .onAppear {
            if !profile.excludes.isEmpty { showExcludes = true }
        }
    }

    private func addTarget() {
        let normalized = TargetRule.normalizeAddress(newTargetAddr)
        guard !normalized.isEmpty else { return }
        profile.targets.append(TargetRule(
            label: newTargetLabel.trimmingCharacters(in: .whitespaces),
            address: normalized,
            isEnabled: true
        ))
        newTargetAddr = ""
        newTargetLabel = ""
    }

    private func addExclude() {
        let normalized = TargetRule.normalizeAddress(newExcludeAddr)
        guard !normalized.isEmpty else { return }
        profile.excludes.append(ExcludeRule(
            label: newExcludeLabel.trimmingCharacters(in: .whitespaces),
            address: normalized,
            isEnabled: true
        ))
        newExcludeAddr = ""
        newExcludeLabel = ""
    }
}
