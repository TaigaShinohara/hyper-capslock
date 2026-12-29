import AppKit
import HyperCapsLockCore
import SwiftUI

/// メニューバー常駐と専用ウィンドウ表示切り替え（表示時のみ Dock アイコン出現）を管理する AppDelegate。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var appState: AppState?
    var openWindowAction: (() -> Void)?
    private var closeObserver: NSObjectProtocol?
    private var signalMonitor: TerminationSignalMonitor?
    private var isTerminatingBySignal = false

    static let showMainWindowNotification = Notification.Name("com.taigashinohara.hyper-capslock.show-main")

    func applicationDidFinishLaunching(_ notification: Notification) {
        if activateExistingInstanceIfNeeded() {
            return
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Self.showMainWindowNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.showMainWindow()
            }
        }
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let closingWindow = notification.object as? NSWindow else { return }
            Task { @MainActor [weak self] in
                self?.handleWindowClosing(closingWindow)
            }
        }
        installTerminationSignalHandling()
        appState?.bootstrap()
        if appState?.shouldShowWindowOnLaunch ?? true {
            showMainWindow()
        } else {
            NSApp.setActivationPolicy(.accessory)
            DispatchQueue.main.async {
                for window in NSApp.windows where window.identifier?.rawValue == "main" || window.title == "Hyper CapsLock" {
                    window.close()
                }
            }
        }
    }

    /// SIGTERM / SIGINT / SIGHUP を、通常の終了経路（割り当ての復元 → 終了）に流す。
    private func installTerminationSignalHandling() {
        guard signalMonitor == nil else { return }
        signalMonitor = TerminationSignalMonitor { [weak self] number, isRepeat in
            guard let self else { return }
            if isRepeat {
                // 復元の確認などで終了が進まないときの 2 回目のシグナルは、復元記録を残したまま即座に終える。
                // 次回起動時に復元される（SIGKILL と同じ扱い）。
                FileHandle.standardError.write(Data("Hyper CapsLock: 終了を強制しました。次回起動時に割り当てを復元します。\n".utf8))
                exit(128 + number)
            }
            self.isTerminatingBySignal = true
            NSApp.terminate(nil)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let appState, !appState.prepareToQuit() else { return .terminateNow }
        if isTerminatingBySignal {
            // 応答できる人がいないため、ダイアログで止めない。復元記録は保持され、次回起動時に再確認する。
            FileHandle.standardError.write(Data("Hyper CapsLock: 割り当てを復元できませんでした。復元記録を保持して終了します。\n".utf8))
            return .terminateNow
        }

        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "キー割り当てを復元できませんでした"
        let detail = appState.runtimeStatus.detail ?? ""
        alert.informativeText = "\(detail)\n終了する場合も復元記録は保持します。次に起動したときに再確認します。"
        alert.addButton(withTitle: "終了せず確認")
        alert.addButton(withTitle: "復元を保留して終了")
        if alert.runModal() == .alertSecondButtonReturn {
            return .terminateNow
        }
        showMainWindow()
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
        }
        signalMonitor?.cancel()
        signalMonitor = nil
        appState?.finishTermination()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    /// すでに起動している Hyper CapsLock があれば、そちらを前面にしてこの起動を終える。
    private func activateExistingInstanceIfNeeded() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { !$0.isTerminated && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        guard let existing = others.first else { return false }
        DistributedNotificationCenter.default().post(name: Self.showMainWindowNotification, object: bundleID)
        existing.activate(options: [.activateAllWindows])
        exit(0)
    }

    func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        openWindowAction?()
        DispatchQueue.main.async {
            for window in NSApp.windows where window.identifier?.rawValue == "main" || window.title == "Hyper CapsLock" {
                window.makeKeyAndOrderFront(nil)
            }
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func handleWindowClosing(_ closingWindow: NSWindow) {
        DispatchQueue.main.async {
            let hasVisibleMain = NSApp.windows.contains { window in
                window !== closingWindow
                    && window.isVisible
                    && (window.identifier?.rawValue == "main" || window.title == "Hyper CapsLock")
            }
            let closingIsMain = closingWindow.identifier?.rawValue == "main" || closingWindow.title == "Hyper CapsLock"
            if closingIsMain && !hasVisibleMain {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}

@main
enum HyperCapsLockLauncher {
    static func main() {
        if CommandLine.arguments.dropFirst().contains(RestoreOnlyCommand.argument) {
            exit(MainActor.assumeIsolated { HidutilService.runRestoreOnly() })
        }
        HyperCapsLockApp.main()
    }
}

struct HyperCapsLockApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @State private var appState = AppState()

    var body: some Scene {
        Window("Hyper CapsLock", id: "main") {
            Group {
                if appState.configLoadFailed {
                    ConfigRecoveryView(appState: appState)
                } else if appState.config.onboardingStep == .completed {
                    MainControlView(appState: appState)
                } else {
                    OnboardingView(appState: appState)
                }
            }
            .sheet(isPresented: $appState.showHelp) {
                HelpView()
            }
            .onAppear {
                appDelegate.appState = appState
                appDelegate.openWindowAction = { openWindow(id: "main") }
                appState.bootstrap()
            }
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("Hyper CapsLock について") {
                    NSApp.orderFrontStandardAboutPanel(options: [
                        .applicationName: "Hyper CapsLock",
                        .credits: NSAttributedString(
                            string: "CapsLock または英数の短押しで Esc。長押しでチャットとエディタを切り替えます。",
                            attributes: [.font: NSFont.systemFont(ofSize: 11)]
                        ),
                    ])
                }
            }
            CommandGroup(replacing: .appTermination) {
                Button("停止して終了") {
                    appState.quitAndRestore()
                }
                .keyboardShortcut("q")
            }
            CommandGroup(replacing: .help) {
                Button("Hyper CapsLock の使い方") {
                    appState.showHelp = true
                    appDelegate.showMainWindow()
                }
            }
        }

        MenuBarExtra {
            MenuBarView(appState: appState) {
                appDelegate.appState = appState
                appDelegate.openWindowAction = { openWindow(id: "main") }
                appDelegate.showMainWindow()
            }
        } label: {
            Image(systemName: menuBarSymbolName)
                .accessibilityLabel("Hyper CapsLock、\(appState.runtimeTitle)")
        }
    }

    private var menuBarSymbolName: String {
        switch appState.runtimeStatus {
        case .stopped: "capslock"
        case .waitingForPermission, .blocked, .restorationFailed: "exclamationmark.triangle"
        case .waitingForInput: "keyboard.badge.ellipsis"
        case .running: appState.isHoldingHyper ? "command.square.fill" : "capslock.fill"
        }
    }
}
