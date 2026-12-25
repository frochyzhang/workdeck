import SwiftUI
import AppKit

struct HopEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let isFinalHop: Bool
    @State private var hop: JumpHop
    let onSave: (JumpHop) -> Void

    @State private var sshConfigHosts: [SSHConfigHost] = []

    init(title: String, isFinalHop: Bool, hop: JumpHop, onSave: @escaping (JumpHop) -> Void) {
        self.title = title
        self.isFinalHop = isFinalHop
        self._hop = State(initialValue: hop)
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 16, weight: .semibold))
                    Text(isFinalHop ? "终点跳板机将运行 sshuttle 远端 Python 3 服务" : "中间跳板机通过 OpenSSH ProxyJump (-J) 转发")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !sshConfigHosts.isEmpty {
                    Menu {
                        ForEach(sshConfigHosts) { item in
                            Button("\(item.alias)  (\(item.user.isEmpty ? "" : "\(item.user)@")\(item.hostName):\(item.port))") {
                                hop.name = item.alias
                                hop.host = item.hostName
                                if !item.user.isEmpty { hop.username = item.user }
                                hop.port = item.port
                                if !item.identityFile.isEmpty { hop.identityFile = item.identityFile }
                            }
                        }
                    } label: {
                        Label("从 ~/.ssh/config 导入", systemImage: "doc.text.magnifyingglass")
                            .font(.system(size: 12))
                    }
                    .menuStyle(.borderedButton)
                }
            }
            .padding(20)

            Divider()

            Form {
                Section("基本连接信息") {
                    TextField("节点备注名", text: $hop.name, prompt: Text("例如：一级跳板"))
                    HStack(spacing: 12) {
                        TextField("主机地址 / IP", text: $hop.host, prompt: Text("例如：bastion.example.com 或 10.0.1.10"))
                        TextField("端口", value: $hop.port, format: .number.grouping(.never))
                            .frame(width: 72)
                    }
                    TextField("SSH 用户名", text: $hop.username, prompt: Text("例如：root 或 dev"))
                }

                Section("认证与高级选项（可选）") {
                    HStack {
                        TextField("私钥路径 (IdentityFile)", text: $hop.identityFile, prompt: Text("留空则使用默认 ssh-agent / ~/.ssh/id_*"))
                        Button("选择...") {
                            pickIdentityFile()
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("额外 SSH Config 行（每行一条，如 StrictHostKeyChecking no）")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextEditor(text: $hop.extraOptions)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(height: 54)
                            .padding(4)
                            .background(Color(nsColor: .textBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(AppTheme.subtleBorder))
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)

            Divider()

            HStack {
                if !hop.isValid {
                    Label("请填写有效的主机地址与端口 (1-65535)", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                }
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存节点") {
                    onSave(hop)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!hop.isValid)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 520, height: 420)
        .onAppear {
            sshConfigHosts = ProfileStore.loadLocalSSHConfigHosts()
        }
    }

    private func pickIdentityFile() {
        let panel = NSOpenPanel()
        panel.title = "选择 SSH 私钥文件"
        panel.directoryURL = URL(fileURLWithPath: (NSHomeDirectory() as NSString).appendingPathComponent(".ssh"))
        panel.showsHiddenFiles = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            hop.identityFile = url.path
        }
    }
}
