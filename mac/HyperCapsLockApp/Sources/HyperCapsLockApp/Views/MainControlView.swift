import HyperCapsLockCore
import SwiftUI

struct MainControlView: View {
    @Bindable var appState: AppState
    @State private var showOptionalFeatures = true
    @State private var showExtraSlots = false
    @State private var showAdvanced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                header
                if case .stopped = appState.runtimeStatus, let obstacle = appState.startObstacle {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(AppTheme.orange)
                            .padding(.top, 2)
                            .accessibilityHidden(true)
                        Text(obstacle)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 8))
                }
                LiveTestBannerView(appState: appState)
            }
            .padding(18)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if showsRuntimeIssues {
                        RuntimeIssueActionsView(appState: appState)
                    }

                    triggerSection
                    starterSection
                    optionalFeaturesSection
                    advancedSection

                    Label("ウィンドウを閉じても、メニューバーのアイコンから稼働・一時停止できます。", systemImage: "menubar.rectangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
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
        HStack {
            KeyMarkView()
            Text("Hyper CapsLock")
                .font(.title2.bold())

            Spacer()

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

    private var triggerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("トリガーキー")
                .font(.headline)
            TriggerSetupView(appState: appState)
            Text("スリープやユーザー切り替え時は安全に一時停止し、復帰後にキーボード再接続を待って自動再開します。キー設定を変えたときは手動で有効にしてください。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .cockpitCardSurface()
    }

    private var starterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("数字キーでアプリを切り替える", isOn: $appState.config.starterEnabled)
                .font(.headline)
                .toggleStyle(.switch)

            if appState.config.starterEnabled {
                Text("すでに開いているアプリのスロットをもう一度押すと、直前のアプリへ戻れます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ShortcutAppPicker(appState: appState, slot: 1, target: $appState.config.slot1App)
                ShortcutAppPicker(appState: appState, slot: 2, target: $appState.config.slot2App)
                ShortcutAppPicker(appState: appState, slot: 3, target: $appState.config.slot3App)

                DisclosureGroup("追加スロット（4・5）", isExpanded: $showExtraSlots) {
                    VStack(alignment: .leading, spacing: 8) {
                        ShortcutAppPicker(appState: appState, slot: 4, target: $appState.config.slot4App)
                        ShortcutAppPicker(appState: appState, slot: 5, target: $appState.config.slot5App)
                    }
                    .padding(.top, 6)
                }
                .font(.subheadline)

                Button("アプリ一覧を再読み込み", action: appState.refreshInstalledApps)
                    .controlSize(.small)
            }
        }
        .padding(14)
        .cockpitCardSurface()
    }

    private var editorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("エディタのショートカット")
                .font(.headline)

            Toggle(isOn: $appState.config.chatShortcutEnabled) {
                shortcutDescription(
                    "エディタの AI チャット",
                    keys: "C",
                    detail: "Cursor（Command + L）または VS Code（Command + Control + I）のチャットを開きます。別アプリから押しても1回で切り替えてチャットを開きます。"
                )
            }
            .toggleStyle(.switch)
            .accessibilityLabel("エディタの AI チャット（C）")
            .accessibilityHint("Cursor または VS Code のチャットを1回で開きます。")

            if appState.config.chatShortcutEnabled {
                Picker("チャットで開くエディタ", selection: $appState.config.chatApp) {
                    Text("Cursor").tag(AppTarget.cursor)
                    Text("Visual Studio Code").tag(AppTarget.vsCode)
                }
                .pickerStyle(.segmented)
                .font(.subheadline)
            }

            Toggle(isOn: $appState.config.panelShortcutEnabled) {
                shortcutDescription(
                    "エディタのパネル",
                    keys: "T",
                    detail: "Cursor または VS Code が前面のときだけ Command + J を送ります。"
                )
            }
            .toggleStyle(.switch)
            .accessibilityLabel("エディタのパネル（T）")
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
                        detail: "Q で左半分、W で右半分、M で最大化、Z で配置前のサイズと位置に戻します。"
                    )
                }
                .toggleStyle(.switch)

                Toggle(isOn: $appState.config.navigationEnabled) {
                    shortcutDescription(
                        "カーソルの移動",
                        keys: "H / J / K / L / A / E / B / F",
                        detail: "H・J・K・L で左・下・上・右。A・E で行頭と行末、B・F で前後の単語に移動します。"
                    )
                }
                .toggleStyle(.switch)
            }
            .padding(.top, 10)
        } label: {
            HStack(spacing: 8) {
                Text("追加ショートカット")
                    .font(.headline)
                Spacer()
                Text(activeOptionalFeatureCount > 0 ? "\(activeOptionalFeatureCount) / 4 有効" : "すべてオフ")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(activeOptionalFeatureCount > 0 ? AppTheme.tealText : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(
                        (activeOptionalFeatureCount > 0 ? AppTheme.teal : Color.secondary).opacity(0.12),
                        in: Capsule()
                    )
            }
        }
        .padding(14)
        .cockpitCardSurface()
    }

    private var advancedSection: some View {
        DisclosureGroup("詳細設定", isExpanded: $showAdvanced) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("単押しと長押しの境目")
                    Spacer()
                    Stepper(
                        "\(appState.config.tapThresholdMs) ミリ秒",
                        value: $appState.config.tapThresholdMs,
                        in: HyperConfig.tapThresholdRange,
                        step: 20
                    )
                }
                .font(.subheadline)

                Toggle("起動時に自動で稼働を再開する", isOn: $appState.config.autoResumeOnLaunch)
                    .font(.subheadline)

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
                        Text("キー変換中にトリガーを押すと鳴ります。")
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
                        Text("オンでは未割り当てキーに Command・Control・Option・Shift を付けて送ります。オフでは押したキーの出力を止めます。割り当て済みのショートカットが優先され、ピリオドは設定にかかわらず出力を止めます。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)

                Divider()

                Button("初回ガイドを開く", action: appState.reopenOnboarding)
                    .controlSize(.small)
            }
            .padding(.top, 10)
        }
        .padding(14)
        .cockpitCardSurface()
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
