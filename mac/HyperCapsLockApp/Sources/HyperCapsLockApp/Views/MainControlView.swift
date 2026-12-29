import HyperCapsLockCore
import SwiftUI

struct MainControlView: View {
    @Bindable var appState: AppState
    @State private var showOptionalFeatures = false
    @State private var showExtraSlots = false
    @State private var showAdvanced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(AppTheme.inset)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: AppTheme.sectionSpacing) {
                    if showsRuntimeIssues {
                        RuntimeIssueActionsView(appState: appState)
                    }

                    TriggerSetupView(appState: appState)
                    Divider()
                    starterSection
                    Divider()
                    optionalFeaturesSection
                    Divider()
                    advancedSection

                    Label("閉じたあともメニューバーから再開・一時停止できます。", systemImage: "menubar.rectangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(AppTheme.inset)
            }
        }
        .frame(width: 540, height: 600)
        .onAppear { appState.refreshLoginItemStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            appState.refreshLoginItemStatus()
            if !appState.runtimeStatus.isOperational { appState.refreshSetup() }
        }
        .tint(AppTheme.teal)
    }

    private var header: some View {
        HStack(spacing: 12) {
            KeyMarkView()
            LiveTestBannerView(appState: appState)

            switch appState.runtimeStatus {
            case .restorationFailed:
                EmptyView()
            case .running, .waitingForInput:
                Button("一時停止", action: appState.stop)
            case .waitingForPermission:
                Button("アクセシビリティを許可", action: appState.requestAccessibilityPermission)
                    .buttonStyle(.borderedProminent)
            case .blocked, .stopped:
                if !appState.isAccessibilityTrusted {
                    Button("アクセシビリティを許可", action: appState.requestAccessibilityPermission)
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("有効にする", action: appState.resumeFromMenu)
                        .buttonStyle(.borderedProminent)
                        .disabled(appState.startObstacle != nil)
                }
            }
        }
    }

    private var showsRuntimeIssues: Bool {
        switch appState.runtimeStatus {
        case .restorationFailed, .blocked: true
        default: !appState.runtimeIssues.isEmpty
        }
    }

    private var starterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $appState.config.starterEnabled) {
                Text("数字キーでアプリを切り替える")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .accessibilityLabel("数字キーでアプリを切り替える")

            if appState.config.starterEnabled {
                Text("同じ組み合わせでもう一度押すと、直前のアプリに戻ります。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ShortcutAppPicker(appState: appState, slot: 1, target: $appState.config.slot1App)
                ShortcutAppPicker(appState: appState, slot: 2, target: $appState.config.slot2App)
                ShortcutAppPicker(appState: appState, slot: 3, target: $appState.config.slot3App)

                DisclosureGroup(isExpanded: $showExtraSlots) {
                    VStack(alignment: .leading, spacing: 8) {
                        ShortcutAppPicker(appState: appState, slot: 4, target: $appState.config.slot4App)
                        ShortcutAppPicker(appState: appState, slot: 5, target: $appState.config.slot5App)
                    }
                    .padding(.top, 6)
                } label: {
                    Text("数字キー 4・5")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .font(.subheadline)

                Button("アプリ一覧を再読み込み", action: appState.refreshInstalledApps)
                    .controlSize(.small)
            }
        }
    }

    private var editorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("エディタのショートカット")
                .font(.headline)

            Toggle(isOn: $appState.config.chatShortcutEnabled) {
                shortcutDescription(
                    "AI チャット",
                    keys: "C",
                    detail: "別のアプリからも開けます。Cursor は ⌘L、VS Code は ⌃⌘I。"
                )
            }
            .toggleStyle(.switch)
            .accessibilityLabel("AI チャット（C）")
            .accessibilityHint("Cursor または VS Code のチャットを1回で開きます。")

            if appState.config.chatShortcutEnabled {
                Picker("チャットで開くエディタ", selection: $appState.config.chatApp) {
                    Text("Cursor").tag(AppTarget.cursor)
                    Text("Visual Studio Code").tag(AppTarget.vsCode)
                    if appState.config.chatApp.bundleIdentifier.isEmpty {
                        Text("アプリを選択").tag(AppTarget.unassigned)
                    }
                }
                .pickerStyle(.segmented)
                .font(.subheadline)

                if appState.chatAppUnavailable {
                    Label("チャットで開くエディタが見つかりません。Cursor か Visual Studio Code を入れるか、入っている方を選んでください。", systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Toggle(isOn: $appState.config.panelShortcutEnabled) {
                shortcutDescription(
                    "パネル",
                    keys: "T",
                    detail: "Cursor・VS Code が前面のときのみ（⌘J）。"
                )
            }
            .toggleStyle(.switch)
            .accessibilityLabel("パネル（T）")
            .accessibilityHint("Cursor または VS Code に Command + J を送ります。")
        }
    }

    private var activeOptionalFeatureCount: Int {
        [appState.config.chatShortcutEnabled,
         appState.config.panelShortcutEnabled,
         appState.config.windowSplitEnabled,
         appState.config.navigationEnabled].filter { $0 }.count
    }

    private var optionalFeaturesSection: some View {
        DisclosureGroup(isExpanded: $showOptionalFeatures) {
            VStack(alignment: .leading, spacing: 12) {
                editorSection

                Toggle(isOn: $appState.config.windowSplitEnabled) {
                    shortcutDescription(
                        "ウィンドウの配置",
                        keys: "Q / W / M / Z",
                        detail: "Q 左半分　W 右半分　M 最大化　Z 元の位置とサイズ"
                    )
                }
                .toggleStyle(.switch)
                .accessibilityLabel("ウィンドウの配置")

                Toggle(isOn: $appState.config.navigationEnabled) {
                    shortcutDescription(
                        "カーソルの移動",
                        keys: "H / J / K / L / A / E / B / F",
                        detail: "H 左　J 下　K 上　L 右　A 行頭　E 行末　B 前の単語　F 次の単語"
                    )
                }
                .toggleStyle(.switch)
                .accessibilityLabel("カーソルの移動")
            }
            .padding(.top, 10)
        } label: {
            HStack(spacing: 8) {
                Text("チャット・パネル・配置・移動")
                    .font(.headline)
                Spacer()
                if !showOptionalFeatures {
                    Text(activeOptionalFeatureCount > 0 ? "\(activeOptionalFeatureCount) 件オン" : "すべてオフ")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
    }

    private var advancedSection: some View {
        DisclosureGroup(isExpanded: $showAdvanced) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("短押しの上限")
                    Spacer()
                    Stepper(
                        "\(appState.config.tapThresholdMs) ミリ秒",
                        value: $appState.config.tapThresholdMs,
                        in: HyperConfig.tapThresholdRange,
                        step: 20
                    )
                    .accessibilityLabel("短押しの上限")
                    .accessibilityValue("\(appState.config.tapThresholdMs) ミリ秒")
                }
                .font(.subheadline)

                Toggle("起動時にキー変換を再開する", isOn: $appState.config.autoResumeOnLaunch)
                    .font(.subheadline)

                Text("スリープやユーザー切り替えで一時停止し、キーボードの再接続後に自動で再開します。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Toggle("ログイン時にアプリを開く", isOn: Binding(
                    get: { appState.loginItemStatus == .enabled || appState.loginItemStatus == .requiresApproval },
                    set: { appState.applyLaunchAtLogin($0) }
                ))
                    .font(.subheadline)

                if appState.loginItemStatus == .requiresApproval {
                    Button("承認待ち：ログイン項目の設定を開く", action: appState.openLoginItemSettings)
                }

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("相棒の声")
                            .font(.subheadline.weight(.semibold))
                        Text("変換中に選んだキーを押すと鳴ります。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button {
                        appState.previewCompanionSound()
                    } label: {
                        Image(systemName: "speaker.wave.2")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("相棒の声を試聴する")
                    .accessibilityLabel("相棒の声を試聴する")

                    Toggle("相棒の声を有効にする", isOn: $appState.config.companionSoundEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }

                Toggle(isOn: $appState.config.passthroughUnassignedAsFourModifiers) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("未割り当てキーを他アプリへ渡す")
                            .font(.subheadline)
                        Text("オンにすると Command・Control・Option・Shift を付けて送ります。オフでは送りません。割り当て済みの操作が優先されます。ピリオドは常に送りません。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .accessibilityLabel("未割り当てキーを他アプリへ渡す")

                Divider()

                Button("初回ガイドを開く", action: appState.reopenOnboarding)
                    .controlSize(.small)
            }
            .padding(.top, 10)
        } label: {
            Text("詳細設定")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
    }

    private func shortcutDescription(_ title: String, keys: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            KeyComboView(trigger: appState.config.triggerMode, key: keys)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
