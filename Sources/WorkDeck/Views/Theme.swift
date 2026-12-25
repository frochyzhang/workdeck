import SwiftUI
import Combine

enum AppTheme {
    static let cardCornerRadius: CGFloat = 14
    static let smallCornerRadius: CGFloat = 9

    static var cardBackground: Color {
        Color(nsColor: .controlBackgroundColor)
    }

    static var canvasBackground: Color {
        Color(nsColor: .windowBackgroundColor)
    }

    static var subtleBorder: Color {
        Color.primary.opacity(0.08)
    }

    static var elevatedBorder: Color {
        Color.primary.opacity(0.12)
    }

    static let connectedGreen = Color(red: 0.12, green: 0.76, blue: 0.44)
    static let connectingAmber = Color(red: 0.95, green: 0.60, blue: 0.14)
    static let errorRed = Color(red: 0.92, green: 0.28, blue: 0.34)
}

struct CardContainer<Content: View>: View {
    let padding: CGFloat
    @ViewBuilder let content: () -> Content

    init(padding: CGFloat = 16, @ViewBuilder content: @escaping () -> Content) {
        self.padding = padding
        self.content = content
    }

    var body: some View {
        content()
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.cardCornerRadius, style: .continuous)
                    .fill(AppTheme.cardBackground)
                    .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.cardCornerRadius, style: .continuous)
                    .stroke(AppTheme.subtleBorder, lineWidth: 1)
            )
    }
}

struct PulsingStatusDot: View {
    let state: ConnectionState
    var size: CGFloat = 9
    @State private var pulse = false

    var body: some View {
        ZStack {
            if state.isConnected || state == .connecting {
                Circle()
                    .fill(state.dotColor.opacity(0.35))
                    .frame(width: size * 2.1, height: size * 2.1)
                    .scaleEffect(pulse ? 1.15 : 0.7)
                    .opacity(pulse ? 0.15 : 0.65)
                    .animation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true), value: pulse)
            }
            Circle()
                .fill(state.dotColor)
                .frame(width: size, height: size)
        }
        .frame(width: size * 2.1, height: size * 2.1)
        .onAppear { pulse = true }
    }
}

struct StatusPill: View {
    let state: ConnectionState
    @State private var now = Date()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 6) {
            PulsingStatusDot(state: state, size: 7)
            Text(displayText)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(state.dotColor.opacity(0.14))
        )
        .overlay(
            Capsule()
                .stroke(state.dotColor.opacity(0.28), lineWidth: 1)
        )
        .foregroundStyle(state == .disconnected ? .secondary : state.dotColor)
        .onReceive(timer) { date in
            if state.isConnected {
                now = date
            }
        }
    }

    private var displayText: String {
        switch state {
        case .connected(let since):
            let elapsed = max(0, Int(now.timeIntervalSince(since)))
            let h = elapsed / 3600
            let m = (elapsed % 3600) / 60
            let s = elapsed % 60
            if h > 0 {
                return String(format: "已连接 · %02d:%02d:%02d", h, m, s)
            } else {
                return String(format: "已连接 · %02d:%02d", m, s)
            }
        default:
            return state.label
        }
    }
}
