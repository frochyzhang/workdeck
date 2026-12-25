import SwiftUI

struct HopTopologyView: View {
    @Binding var profile: TunnelProfile
    let state: ConnectionState
    let onAddHop: () -> Void
    let onEditHop: (Int) -> Void
    let onDeleteHop: (Int) -> Void
    let onMoveHop: (Int, Int) -> Void

    var body: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("多跳链路拓扑", systemImage: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 14, weight: .semibold))
                    Text("\(profile.hops.count) 跳")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(profile.accent.color.opacity(0.14)))
                        .foregroundStyle(profile.accent.color)

                    Spacer()

                    Button {
                        onAddHop()
                    } label: {
                        Label("添加跳板机", systemImage: "plus")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(state.isActive)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        // Local Mac Node
                        endpointNode(
                            icon: "laptopcomputer",
                            badge: "起点",
                            title: "本机 Mac",
                            subtitle: "pf 流量入口",
                            tint: .secondary
                        )

                        ForEach(Array(profile.hops.enumerated()), id: \.element.id) { index, hop in
                            flowConnector(isActive: state.isConnected, tint: profile.accent.color)

                            HopNodeCard(
                                hop: hop,
                                index: index,
                                totalCount: profile.hops.count,
                                accent: profile.accent.color,
                                isConnected: state.isConnected,
                                isLocked: state.isActive,
                                onEdit: { onEditHop(index) },
                                onDelete: { onDeleteHop(index) },
                                onMoveLeft: index > 0 ? { onMoveHop(index, index - 1) } : nil,
                                onMoveRight: index < profile.hops.count - 1 ? { onMoveHop(index, index + 1) } : nil
                            )
                        }

                        if !state.isActive {
                            flowConnector(isActive: false, tint: .secondary.opacity(0.4))

                            Button {
                                onAddHop()
                            } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: "plus.circle.dashed")
                                        .font(.system(size: 20))
                                    Text("插入跳板")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundStyle(.secondary)
                                .frame(width: 82, height: 102)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                                        .foregroundStyle(Color.secondary.opacity(0.35))
                                )
                            }
                            .buttonStyle(.plain)
                            .help("添加一个中转或终点跳板机")
                        }

                        flowConnector(isActive: state.isConnected, tint: AppTheme.connectedGreen)

                        // Target Summary Node
                        let targetCount = profile.enabledTargets.count
                        endpointNode(
                            icon: "target",
                            badge: "目标",
                            title: targetCount > 0 ? "\(targetCount) 个网段" : (profile.autoNets ? "自动路由" : "未配置"),
                            subtitle: profile.enabledTargets.first?.normalizedCIDR ?? "请在下方添加",
                            tint: targetCount > 0 || profile.autoNets ? AppTheme.connectedGreen : .orange
                        )
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 2)
                }
            }
        }
    }

    private func endpointNode(icon: String, badge: String, title: String, subtitle: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                Text(badge)
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(tint.opacity(0.14)))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(12)
        .frame(width: 140, height: 102, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(tint.opacity(0.25), lineWidth: 1)
        )
    }

    private func flowConnector(isActive: Bool, tint: Color) -> some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(isActive ? tint.opacity(0.75) : Color.secondary.opacity(0.28))
                .frame(width: 18, height: 2)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(isActive ? tint : Color.secondary.opacity(0.45))
        }
        .padding(.horizontal, 4)
    }
}

private struct HopNodeCard: View {
    let hop: JumpHop
    let index: Int
    let totalCount: Int
    let accent: Color
    let isConnected: Bool
    let isLocked: Bool
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onMoveLeft: (() -> Void)?
    let onMoveRight: (() -> Void)?

    @State private var isHovered = false

    private var isFinal: Bool { index == totalCount - 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(isFinal ? "终点 · 第 \(index + 1) 跳" : "跳板 \(index + 1)")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill((isFinal ? accent : Color.blue).opacity(0.15)))
                    .foregroundStyle(isFinal ? accent : .blue)

                if !hop.identityFile.isEmpty {
                    Image(systemName: "key.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .help("已配置私钥: \(hop.identityFile)")
                }

                Spacer()

                if !isLocked && isHovered {
                    HStack(spacing: 3) {
                        if let moveLeft = onMoveLeft {
                            Button(action: moveLeft) {
                                Image(systemName: "arrow.left")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                            .help("前移一跳")
                        }
                        if let moveRight = onMoveRight {
                            Button(action: moveRight) {
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                            .help("后移一跳")
                        }
                        Button(action: onDelete) {
                            Image(systemName: "trash")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .help("删除该跳板")
                    }
                }
            }

            Text(hop.effectiveName.isEmpty ? "未命名节点" : hop.effectiveName)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)

            Text(hop.host.isEmpty ? "点击配置地址..." : hop.displayAddress)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(hop.host.isEmpty ? .orange : .secondary)
                .lineLimit(1)
        }
        .padding(12)
        .frame(width: 196, height: 102, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isHovered ? accent.opacity(0.07) : Color(nsColor: .textBackgroundColor).opacity(0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    isConnected ? accent.opacity(0.6) : (isHovered ? accent.opacity(0.45) : AppTheme.elevatedBorder),
                    lineWidth: isConnected ? 1.5 : 1
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture {
            if !isLocked { onEdit() }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
        .help(isLocked ? "断开连接后可编辑节点" : "点击编辑跳板机配置")
    }
}
