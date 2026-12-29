import HyperCapsLockCore
import SwiftUI

struct OnboardingView: View {
    @Bindable var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                KeyMarkView()
                VStack(alignment: .leading, spacing: 2) {
                    Text(stepTitle)
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    if appState.config.onboardingStep == .permissions {
                        Text("短く押すと Esc。押し続けているあいだはショートカットです。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                Text(stepProgress)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(AppTheme.inset)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: AppTheme.sectionSpacing) {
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
                .padding(AppTheme.inset)
            }

            Divider()

            footer
                .padding(AppTheme.inset)
        }
        .frame(width: 540, height: 600)
        .tint(AppTheme.teal)
    }

    private var stepTitle: String {
        switch appState.config.onboardingStep {
        case .permissions: "キーを選ぶ"
        case .testEsc: "Esc の確認"
        case .starter, .completed: "数字キーでアプリを切り替える"
        }
    }

    private var stepProgress: String {
        switch appState.config.onboardingStep {
        case .permissions: "1 / 2"
        case .testEsc: "2 / 2"
        case .starter, .completed: "任意"
        }
    }

    private var selectionStep: some View {
        VStack(alignment: .leading, spacing: AppTheme.sectionSpacing) {
            TriggerSetupView(appState: appState)
            Divider()
            if appState.isAccessibilityTrusted {
                Label("アクセシビリティは許可済み", systemImage: "checkmark.circle")
            } else {
                Text("キー変換にはアクセシビリティの許可が必要です。システム設定で「Hyper CapsLock」をオンにしてください。パスワードを求められたら、この Mac のログインパスワードを入れます。")
                    .fixedSize(horizontal: false, vertical: true)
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
        VStack(alignment: .leading, spacing: AppTheme.sectionSpacing) {
            switch appState.runtimeStatus {
            case .running where appState.isTriggerVerified:
                VStack(alignment: .leading, spacing: 8) {
                    Label("Esc が届きました", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.tealText)
                        .font(.subheadline.weight(.semibold))
                    Label("閉じたあともメニューバーから再開・一時停止できます。", systemImage: "menubar.rectangle")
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
                    HStack(spacing: 12) {
                        KeyCapView(label: appState.config.triggerMode.keyInstructionName, highlighted: true)
                        Image(systemName: "arrow.right")
                            .accessibilityHidden(true)
                        KeyCapView(label: "Esc")
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(appState.config.triggerMode.keyInstructionName) の短押しで Esc")
                    .padding(.bottom, 8)
                    if !appState.isAppActive {
                        Label("このウィンドウをクリックしてから、キーを短く押してください。", systemImage: "cursorarrow.click")
                            .font(.subheadline.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("選んだキーを短く押して離してください。")
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let duration = appState.recentFeedbacks.first?.heldTooLongMs {
                        Text("\(duration) ミリ秒の長押しでした。早めに離すか、短押しの上限を延ばしてください。")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Divider().padding(.vertical, 8)
                    Stepper("短押しの上限　\(appState.config.tapThresholdMs) ミリ秒",
                            value: $appState.config.tapThresholdMs, in: HyperConfig.tapThresholdRange, step: 20)
                    DisclosureGroup {
                        Text("Karabiner、Raycast、キーボード本体で、同じキーに別の操作を割り当てていないか確認してください。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 4)
                    } label: {
                        Text("反応しないとき")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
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
        VStack(alignment: .leading, spacing: AppTheme.sectionSpacing) {
            if !appState.isStarterTrialEnabled {
                Text("往復を試すアプリを選んでください。")
            }
            ShortcutAppPicker(appState: appState, slot: 1, target: $appState.starterTrialTarget)
                .disabled(appState.isStarterTrialEnabled)

            if appState.isStarterTrialEnabled, trialIsReady {
                if appState.isStarterTestVerified {
                    Label("\(appState.starterTrialTarget.name) から戻れました", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.tealText)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("\(appState.config.triggerMode.keyInstructionName) を押したまま 1 を押します。\(appState.starterTrialTarget.name) が開いたらキーを離します。同じ操作で戻ってください。Command＋Tab でも戻れます。")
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

    private var footer: some View {
        VStack(alignment: .trailing, spacing: 10) {
            switch appState.config.onboardingStep {
            case .permissions:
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
