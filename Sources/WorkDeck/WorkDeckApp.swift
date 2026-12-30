import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var tunnelManager: TunnelManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            tunnelManager?.disconnectAllAndWait()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in menu bar when window is closed so tunnels & quick actions stay alive
        return false
    }
}

@main
struct WorkDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = ProfileStore()
    @StateObject private var tunnelManager = TunnelManager()
    @StateObject private var dnsManager = DNSSwitcherManager()
    @StateObject private var printManager = CloudPrintManager()
    @StateObject private var releaseManager = ReleaseManager()
    @StateObject private var updateManager = UpdateManager()
    @StateObject private var router = NavigationRouter()

    var body: some Scene {
        WindowGroup("WorkDeck", id: "main") {
            ContentView(
                store: store,
                tunnelManager: tunnelManager,
                dnsManager: dnsManager,
                printManager: printManager,
                releaseManager: releaseManager,
                updateManager: updateManager,
                router: router
            )
            .frame(minWidth: 960, minHeight: 640)
            .onAppear {
                appDelegate.tunnelManager = tunnelManager
            }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1120, height: 740)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("检查更新...") {
                    Task { await updateManager.checkForUpdates(userInitiated: true) }
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("新建隧道配置") {
                    _ = store.addProfile()
                }
                .keyboardShortcut("n", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarView(
                store: store,
                tunnelManager: tunnelManager,
                dnsManager: dnsManager,
                printManager: printManager,
                releaseManager: releaseManager,
                updateManager: updateManager,
                router: router
            )
        } label: {
            HStack(spacing: 3) {
                Image(systemName: tunnelManager.activeCount > 0
                      ? "network.badge.shield.half.filled"
                      : "square.grid.2x2.fill")
                if tunnelManager.activeCount > 0 {
                    Text("\(tunnelManager.activeCount)")
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}
