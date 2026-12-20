import HyperCapsLockCore
import SwiftUI

struct MenuBarView: View {
    var appState: AppState
    let openMainWindow: () -> Void

    private var openWindowLabel: String {
        let completed = appState.config.onboardingStep == .completed
        if appState.systemPauseReason != nil && (!appState.canResumeFromMenu || appState.startObstacle != nil || !appState.isAccessibilityTrusted) {
            return completed ? "設定を開いて再開" : "セットアップを開いて再開"
        }
        return completed ? "設定を開く" : "セットアップを開く"
    }

    var body: some View {
        Text("\(appState.runtimeTitle) · \(appState.config.triggerMode.title)")
        if appState.runtimeStatus.isOperational && appState.isSecureInputActive {
            Text("パスワード欄等のセキュア入力中は変換が待機します")
        }
        if let issue = appState.runtimeIssues.first(where: { $0.id == "window-placement" }) {
            Text(issue.title + "：" + issue.detail)
        }
        Divider()

        switch appState.runtimeStatus {
        case .running, .waitingForInput:
            Button("一時停止", action: appState.stop)
        case .restorationFailed:
            Button("復元を再試行", action: appState.stop)
        case .stopped, .blocked:
            if appState.canResumeFromMenu {
                Button("再開", action: appState.resumeFromMenu)
                    .disabled(appState.startObstacle != nil || !appState.isAccessibilityTrusted)
            }
        case .waitingForPermission:
            EmptyView()
        }

        Button(openWindowLabel, action: openMainWindow)

        if !appState.isAccessibilityTrusted {
            Button("アクセシビリティを許可…", action: appState.requestAccessibilityPermission)
        }

        Divider()

        Button("停止して終了", action: appState.quitAndRestore)
    }
}
