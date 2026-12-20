import HyperCapsLockCore
import SwiftUI

struct OnboardingView: View {
    @Bindable var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    KeyMarkView()
                    Text("Hyper CapsLock")
                        .font(.title2.bold())
                }
                stepIndicator
            }
            .padding(20)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch appState.config.onboardingStep {
                    case .permissions:
                        selectionStep
                    case .testEsc:
                        testStep
                    case .starter, .completed:
                        starterStep
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }

            Divider()

            footer
                .padding(20)
        }
        .frame(width: 540, height: 600)
        .tint(AppTheme.teal)
    }

    private var stepIndicator: some View {
        let label: String
        switch appState.config.onboardingStep {
        case .permissions: label = "1 / 2　キーの選択"
        case .testEsc: label = "2 / 2　Esc の確認"
        case .starter, .completed: label = "任意　数字キーの試用"
        }
        return Text(label)
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }

    private var selectionStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("どのキーを使いますか？")
                .font(.headline)
            TriggerSetupView(appState: appState)

            VStack(alignment: .leading, spacing: 6) {
                if appState.isAccessibilityTrusted {
                    Label("アクセシビリティは許可済み", systemImage: "checkmark.circle")
                    Text("「有効にして試す」を選ぶとキー変換が始まります。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text("アクセシビリティを許可")
                        .font(.headline)
                    Text("キー変換に必要です。システム設定で「Hyper CapsLock」を許可してから、有効にして試せます。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            switch appState.runtimeStatus {
            case .blocked, .restorationFailed:
                RuntimeIssueActionsView(appState: appState)
            default:
                if !appState.runtimeIssues.isEmpty {
                    RuntimeIssueActionsView(appState: appState)
                }
            }
        }
    }

    private var testStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("選んだキーを短く押して Esc を確認")
                .font(.headline)

            switch appState.runtimeStatus {
            case .running where appState.isTriggerVerified:
                VStack(alignment: .leading, spacing: 8) {
                    Label("Esc の反応を確認しました", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.tealText)
                        .font(.subheadline.weight(.semibold))
                    Text("続けて Hyper+1 でのアプリ往復を試すか、Esc のみで使い始められます。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Label("ウィンドウを閉じても、メニューバーから稼働・一時停止できます。", systemImage: "menubar.rectangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            case .stopped:
                if !appState.isAccessibilityTrusted {
                    Text("アクセシビリティの許可が必要です。「キー選択に戻る」から許可を確認してください。")
                } else if let obstacle = appState.startObstacle {
                    Text(obstacle + "「キー選択に戻る」から確認できます。")
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .waitingForInput, .running:
                VStack(alignment: .leading, spacing: 8) {
                    KeyCapView(label: appState.config.triggerMode.keyInstructionName, highlighted: true)
                    if !appState.isAppActive {
                        Label("このウィンドウをクリックして前面にしてから、キーを短く押してください。", systemImage: "cursorarrow.click")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppTheme.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("この画面を前面にしたまま、選んだキーを 1 回、短く押して離してください。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let duration = appState.recentFeedbacks.first?.heldTooLongMs {
                        Text("キーを受信しました。\(duration) ミリ秒の長押しです。短めに離すか、下の時間を長くして、もう一度試してください。")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Stepper("単押しと判定する時間：\(appState.config.tapThresholdMs) ミリ秒まで",
                            value: $appState.config.tapThresholdMs, in: HyperConfig.tapThresholdRange, step: 20)
                    DisclosureGroup("キーを受信しないとき") {
                        Text("Karabiner、Raycast、キーボード本体の設定で、そのキーが別の動作に割り当てられていないか確認してください。別のキーを試すには「キー選択に戻る」を選びます。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 4)
                    }
                }
            default:
                EmptyView()
            }

            if showsRuntimeIssues {
                RuntimeIssueActionsView(appState: appState)
            }
        }
    }

    private var starterStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("数字キーの試用")
                .font(.headline)
            Text("アプリを選び、Hyper+1 で往復を試します。必要な場合だけ続けてください。")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            ShortcutAppPicker(appState: appState, slot: 1, target: $appState.starterTrialTarget)
                .disabled(appState.isStarterTrialEnabled)

            if appState.isStarterTrialEnabled, trialIsReady {
                if appState.isStarterTestVerified {
                    Label("往復を確認：\(appState.starterTrialTarget.name)", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.tealText)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("\(appState.config.triggerMode.keyInstructionName) を押したまま 1 を押します。\(appState.starterTrialTarget.name) が開いたら一度キーを離し、同じ操作で戻ってください。Command＋Tab でも戻れます。")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)

                    Button("試すアプリを選び直す") {
                        appState.resetStarterTrial()
                        appState.refreshInstalledApps()
                    }
                }
            }

            if showsRuntimeIssues {
                RuntimeIssueActionsView(appState: appState)
            }
        }
    }

    /// TriggerSetupView 内で既に表示されている障害はフッターで二重表示しない。
    private var footerObstacleHint: String? {
        guard let obstacle = appState.startObstacle else { return nil }
        if appState.capsLockSetupIssue != nil || !appState.capsLockConflicts.isEmpty {
            return nil
        }
        if appState.voiceOverEnabled && appState.config.triggerMode.usesCapsLock && !appState.voiceOverUsesOtherModifier {
            return nil
        }
        return obstacle
    }

    private var footer: some View {
        VStack(alignment: .trailing, spacing: 10) {
            switch appState.config.onboardingStep {
            case .permissions:
                if let hint = footerObstacleHint {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("有効にせず設定を開く", action: openInactiveSettings)
                    Spacer()
                    if appState.isAccessibilityTrusted {
                        Button("有効にして試す", action: appState.startTrial)
                            .buttonStyle(.borderedProminent)
                            .disabled(appState.startObstacle != nil)
                    } else {
                        Button("アクセシビリティを許可", action: appState.requestAccessibilityPermission)
                            .buttonStyle(.borderedProminent)
                    }
                }
            case .testEsc:
                HStack {
                    Button("キー選択に戻る", action: appState.restartTrialSetup)
                    Spacer()
                    if trialIsReady {
                        Menu("その他") {
                            Button("停止して設定を開く", action: openInactiveSettings)
                        }
                        Button("Esc のみで完了", action: finishWithoutStarter)
                        Button("数字キーを試す") {
                            appState.advanceOnboarding(to: .starter)
                        }
                        .buttonStyle(.borderedProminent)
                    } else if case .stopped = appState.runtimeStatus {
                        Button("停止して設定を開く", action: openInactiveSettings)
                        Button("有効にして試す", action: appState.startTrial)
                            .buttonStyle(.borderedProminent)
                            .disabled(appState.startObstacle != nil || !appState.isAccessibilityTrusted)
                    }
                }
            case .starter, .completed:
                HStack {
                    Button("キー選択に戻る", action: appState.restartTrialSetup)
                    Spacer()
                    if trialIsReady {
                        if appState.isStarterTestVerified && appState.isStarterTrialEnabled {
                            Menu("その他") {
                                Button("Esc のみで完了", action: finishWithoutStarter)
                            }
                            Button("数字キーを有効にして完了") {
                                appState.finishOnboarding(keepEnabled: true)
                            }
                            .buttonStyle(.borderedProminent)
                        } else if !appState.isStarterTrialEnabled {
                            Menu("その他") {
                                Button("停止して設定を開く", action: openInactiveSettings)
                            }
                            Button("Esc のみで完了", action: finishWithoutStarter)
                            Button("往復を試す", action: appState.enableStarterTrial)
                                .buttonStyle(.borderedProminent)
                                .disabled(!appState.starterTargetAvailable)
                        } else {
                            Button("Esc のみで完了", action: finishWithoutStarter)
                                .buttonStyle(.borderedProminent)
                        }
                    } else {
                        Button("停止して設定を開く", action: openInactiveSettings)
                    }
                }
            }
        }
    }

    private var trialIsReady: Bool {
        appState.isTriggerVerified && appState.runtimeStatus.isOperational
    }

    private var showsRuntimeIssues: Bool {
        switch appState.runtimeStatus {
        case .waitingForPermission, .restorationFailed, .blocked: true
        default: !appState.runtimeIssues.isEmpty
        }
    }

    private func openInactiveSettings() {
        appState.finishOnboarding(keepEnabled: false)
    }

    private func finishWithoutStarter() {
        appState.finishOnboarding(keepEnabled: true, keepStarter: false)
    }
}
