import HyperCapsLockCore
import SwiftUI

struct MainControlView: View {
    @Bindable var appState: AppState
    @State private var showOptionalFeatures = false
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
                    Button("有効にする", action: appState.start)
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
            Text("キー変更、スリープ、ユーザー切り替えのあとに停止します。再開前に状態を確認してください。")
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
                ShortcutAppPicker(appState: appState, slot: 1, target: $appState.config.slot1App)
                ShortcutAppPicker(appState: appState, slot: 2, target: $appState.config.slot2App)
                ShortcutAppPicker(appState: appState, slot: 3, target: $appState.config.slot3App)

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
                    "Cursor のチャット",
                    keys: "C",
                    detail: "Cursor が前面なら Command + L を送ります。それ以外では Cursor に切り替えます。"
                )
            }
            .toggleStyle(.switch)
            .accessibilityLabel("Cursor のチャット（C）")
            .accessibilityHint("Cursor に Command + L を送ります。それ以外のアプリでは、Cursor に切り替えます。")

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
                    shortcutDescription("ウィンドウの左右分割", keys: "Q / W", detail: "Q で左半分、W で右半分に配置します。")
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
