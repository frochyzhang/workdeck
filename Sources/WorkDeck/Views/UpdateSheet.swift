import SwiftUI
import AppKit

struct UpdateSheet: View {
    @ObservedObject var updateManager: UpdateManager
    @ObservedObject var tunnelManager: TunnelManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            // Header
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Color(red: 0.22, green: 0.36, blue: 0.94), Color(red: 0.08, green: 0.68, blue: 0.72)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .frame(width: 50, height: 50)
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("软件更新 · WorkDeck")
                        .font(.system(size: 16, weight: .bold))
                    Text("当前版本 v\(updateManager.currentVersion) (build \(updateManager.currentBuild)) · GitHub Releases")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Divider()

            // Main Phase Body
            switch updateManager.phase {
            case .idle, .checking:
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("正在从 GitHub 检查最新版本...")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)

            case .upToDate(let date):
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(AppTheme.connectedGreen)
                    Text("当前已是最新版本 (v\(updateManager.currentVersion))")
                        .font(.system(size: 14.5, weight: .semibold))
                    Text("检查时间：\(Self.timeFormatter.string(from: date))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)

            case .available(let release):
                releaseDetailBlock(release)

            case .downloading(let release, let progress, let received, let total):
                VStack(alignment: .leading, spacing: 12) {
                    releaseHeaderRow(release)
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                        HStack {
                            Text("正在下载 \(release.assetName)...")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(formatBytes(received)) / \(formatBytes(total)) (\(Int(progress * 100))%)")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.035)))
                }

            case .verifying(let release):
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在校验 \(release.assetName) 的 SHA-256 完整性...")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)

            case .installing(let release):
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在解压并替换 v\(release.version)，即将自动重启...")
                        .font(.system(size: 13, weight: .medium))
                    Text("重启前会自动断开 sshuttle 隧道并清理 pf 防火墙规则")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)

            case .failed(let message):
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(AppTheme.errorRed)
                    Text("更新未能完成")
                        .font(.system(size: 14, weight: .semibold))
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            }

            Divider()

            // Footer Actions
            HStack {
                Link(destination: updateManager.phase.availableRelease?.htmlURL ?? UpdateManager.releasesPageURL) {
                    Label("在 GitHub 查看", systemImage: "arrow.up.right.square")
                        .font(.system(size: 12))
                }

                Spacer()

                switch updateManager.phase {
                case .available(let release):
                    Button("稍后提醒") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("立即下载并更新") {
                        updateManager.downloadAndInstall(release: release, tunnelManager: tunnelManager)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)

                case .downloading:
                    Button("取消下载") {
                        updateManager.cancelDownload()
                    }
                    .keyboardShortcut(.cancelAction)

                case .verifying, .installing:
                    EmptyView()

                default:
                    Button("重新检查") {
                        Task { await updateManager.checkForUpdates(userInitiated: true) }
                    }
                    .disabled(updateManager.phase.isBusy)

                    Button("关闭") { dismiss() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func releaseHeaderRow(_ release: GitHubReleaseInfo) -> some View {
        HStack(spacing: 8) {
            Text("v\(updateManager.currentVersion)")
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.14)))
                .foregroundStyle(.secondary)
            Image(systemName: "arrow.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
            Text("v\(release.version)")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6).fill(AppTheme.connectedGreen.opacity(0.16)))
                .foregroundStyle(AppTheme.connectedGreen)

            Spacer()

            if !release.publishedAt.isEmpty {
                Text(release.publishedAt)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Text(formatBytes(release.assetSize))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    private func releaseDetailBlock(_ release: GitHubReleaseInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            releaseHeaderRow(release)

            Text(release.title)
                .font(.system(size: 13.5, weight: .semibold))

            ScrollView {
                Text(release.body)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(height: 150)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(AppTheme.subtleBorder))

            HStack(spacing: 6) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.connectedGreen)
                Text(release.expectedSHA256 != nil || release.sha256AssetURL != nil
                     ? "支持 SHA-256 校验 · 更新重启前自动清理隧道规则"
                     : "更新重启前自动断开隧道并清理 pf 规则")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 B" }
        let mb = Double(bytes) / (1024.0 * 1024.0)
        if mb >= 1 {
            return String(format: "%.1f MB", mb)
        }
        return String(format: "%.0f KB", Double(bytes) / 1024.0)
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }()
}
