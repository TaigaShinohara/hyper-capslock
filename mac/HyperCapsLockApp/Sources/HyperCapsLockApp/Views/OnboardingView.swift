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
        case .permissions: label = "1 / 3　キーの選択"
        case .testEsc: label = "2 / 3　Esc の確認"
        case .starter, .completed: label = "3 / 3　アプリの往復（任意）"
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

            Divider()

            Toggle("トリガーを押すたびに「相棒の声」を鳴らす", isOn: $appState.config.companionSoundEnabled)
            Button("相棒の声を試聴", action: appState.previewCompanionSound)

            VStack(alignment: .leading, spacing: 6) {
                if appState.isAccessibilityTrusted {
                    Label("アクセシビリティは許可済みです", systemImage: "checkmark.circle")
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
                LiveTestBannerView(appState: appState)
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
            Text("単押しで Esc になるか確認")
                .font(.headline)

            switch appState.runtimeStatus {
            case .running where appState.isTriggerVerified:
                Label("Esc の反応を確認しました", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.teal)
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
                    Text("選んだキーを 1 回、短く押して離してください。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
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

            LiveTestBannerView(appState: appState)
            RuntimeIssueActionsView(appState: appState)
        }
    }

    private var starterStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            if appState.isStarterTrialEnabled {
                Text("数字キー1の試用")
                    .font(.headline)
            } else {
                Text(appState.config.hasHoldShortcuts ? "数字キーでアプリの往復を試す" : "現在は単押し Esc のみ")
                    .font(.headline)
                Text("アプリを選んで「往復を試す」を押すと、トリガーキー＋1 でそのアプリへ移動し、もう一度同じキーでガイドに戻れます。完了後の数字キーは、各番号のアプリに切り替えます。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ShortcutAppPicker(appState: appState, slot: 1, target: $appState.starterTrialTarget)
                .disabled(appState.isStarterTrialEnabled)

            if appState.isStarterTrialEnabled, trialIsReady {
                if appState.isStarterTestVerified {
                    Label("\(appState.starterTrialTarget.name) に切り替わり、ガイドに戻ったことを確認しました", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.teal)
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

            LiveTestBannerView(appState: appState)
            RuntimeIssueActionsView(appState: appState)
        }
    }

    private var footer: some View {
        VStack(alignment: .trailing, spacing: 10) {
            switch appState.config.onboardingStep {
            case .permissions:
                if let obstacle = appState.startObstacle {
                    Text(obstacle).font(.caption).fixedSize(horizontal: false, vertical: true)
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
                    Button("停止して設定を開く", action: openInactiveSettings)
                    if trialIsReady {
                        Button("次へ") {
                            appState.advanceOnboarding(to: .starter)
                        }
                        .buttonStyle(.borderedProminent)
                    } else if case .stopped = appState.runtimeStatus {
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
                        Button(appState.config.hasHoldShortcuts ? "今の割り当てで完了" : "Esc のみで使う", action: finishWithoutStarter)
                        if appState.isStarterTestVerified && appState.isStarterTrialEnabled {
                            Button("数字キーを有効にする") {
                                appState.finishOnboarding(keepEnabled: true)
                            }
                            .buttonStyle(.borderedProminent)
                        } else if !appState.isStarterTrialEnabled {
                            Button("往復を試す", action: appState.enableStarterTrial)
                                .buttonStyle(.borderedProminent)
                                .disabled(!appState.starterTargetAvailable)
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

    private func openInactiveSettings() {
        appState.finishOnboarding(keepEnabled: false)
    }

    private func finishWithoutStarter() {
        appState.finishOnboarding(keepEnabled: true, keepStarter: false)
    }
}
