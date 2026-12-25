import SwiftUI

struct InteractivePromptSheet: View {
    let prompt: InteractivePrompt
    let onSubmit: (String) -> Void
    let onCancel: () -> Void

    @State private var secretInput: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(iconColor.opacity(0.16))
                        .frame(width: 44, height: 44)
                    Image(systemName: iconName)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(iconColor)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(prompt.title)
                        .font(.system(size: 16, weight: .semibold))
                    Text(prompt.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Raw prompt excerpt
            Text(prompt.rawPrompt)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.primary.opacity(0.04))
                )

            switch prompt.kind {
            case .password:
                SecureField("请输入密码...", text: $secretInput)
                    .textFieldStyle(.roundedBorder)
                    .focused($isFocused)
                    .onSubmit {
                        submitPassword()
                    }

                HStack {
                    Spacer()
                    Button("取消连接") {
                        onCancel()
                    }
                    .keyboardShortcut(.cancelAction)

                    Button("确认提交") {
                        submitPassword()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(secretInput.isEmpty)
                    .keyboardShortcut(.defaultAction)
                }

            case .hostKeyConfirm:
                HStack {
                    Spacer()
                    Button("拒绝 (no)") {
                        onSubmit("no")
                    }
                    .keyboardShortcut(.cancelAction)

                    Button("信任并连接 (yes)") {
                        onSubmit("yes")
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 460)
        .onAppear {
            isFocused = true
        }
    }

    private var iconName: String {
        switch prompt.kind {
        case .password(let isSudo):
            return isSudo ? "lock.shield.fill" : "key.fill"
        case .hostKeyConfirm:
            return "checkmark.shield.fill"
        }
    }

    private var iconColor: Color {
        switch prompt.kind {
        case .password(let isSudo):
            return isSudo ? .orange : .blue
        case .hostKeyConfirm:
            return .teal
        }
    }

    private func submitPassword() {
        guard !secretInput.isEmpty else { return }
        let value = secretInput
        secretInput = ""
        onSubmit(value)
    }
}
