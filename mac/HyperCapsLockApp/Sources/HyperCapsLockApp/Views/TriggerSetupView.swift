import HyperCapsLockCore
import SwiftUI
import Accessibility

struct TriggerSetupView: View {
    var appState: AppState
    @State private var showsCapsLockDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("トリガーキー", selection: Binding(
                get: { appState.config.triggerMode },
                set: { appState.setTriggerMode($0) }
            )) {
                Text(HyperTriggerMode.capsLock.title).tag(HyperTriggerMode.capsLock)
                Text("JIS 英数").tag(HyperTriggerMode.eisuu)
                if appState.config.triggerMode == .capsLockAndEisuu {
                    Text(HyperTriggerMode.capsLockAndEisuu.title).tag(HyperTriggerMode.capsLockAndEisuu)
                }
            }
            .pickerStyle(.segmented)

            if appState.config.triggerMode.usesEisuu {
                Text("JIS の英数キーは短押しで Esc になります。英数入力へ切り替えたいときは Shift + 英数 を押してください。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if appState.config.triggerMode.usesCapsLock {
                if appState.voiceOverEnabled && !appState.runtimeStatus.isOperational {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(AppState.voiceOverWarning)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("JIS 英数を選んで Caps Lock を残す") { appState.setTriggerMode(.eisuu) }
                        Toggle("VoiceOver を Control＋Option で操作できることを確認しました", isOn: Binding(
                            get: { appState.voiceOverUsesOtherModifier },
                            set: { appState.voiceOverUsesOtherModifier = $0 }
                        ))
                    }
                    .onAppear { AccessibilityNotification.Announcement(AppState.voiceOverWarning).post() }
                }
                capsLockSetup
            }
        }
    }

    private var capsLockSetup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("対象キーボードの CapsLock は短押しで Esc、長押しでショートカットになります。本来の大文字ロックは Shift + CapsLock で切り替えられます。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if appState.capsLockKeyboards.count > 1 || appState.config.preferredKeyboardName != nil {
                Picker("対象キーボード", selection: Binding(
                    get: { appState.config.preferredKeyboardName },
                    set: { appState.selectKeyboardName($0) }
                )) {
                    Text("すべてのキーボード（自動追従・\(appState.capsLockKeyboards.count) 台）")
                        .tag(nil as String?)
                    if let saved = appState.config.preferredKeyboardName,
                       !appState.capsLockKeyboards.contains(where: { $0.name == saved }) {
                        Text("\(saved)（未接続）").tag(Optional(saved))
                    }
                    ForEach(appState.capsLockKeyboards, id: \.id) { keyboard in
                        Text(keyboard.name).tag(Optional(keyboard.name))
                    }
                }
            } else if let keyboard = appState.capsLockKeyboards.first {
                LabeledContent("対象キーボード", value: keyboard.name)
                    .font(.subheadline)
            }

            DisclosureGroup("予約キーと競合の確認（詳細）", isExpanded: $showsCapsLockDetails) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("CapsLock の予約キー", selection: Binding(
                        get: { appState.config.capsLockReservedKey },
                        set: { appState.setReservedKey($0) }
                    )) {
                        Text(CapsLockReservedKey.f19.title).tag(CapsLockReservedKey.f19)
                        Text(CapsLockReservedKey.f20.title).tag(CapsLockReservedKey.f20)
                    }
                    .pickerStyle(.segmented)

                    Text("内部で \(appState.config.capsLockReservedKey.title) を予約します。有効中は、どのキーボードでもこのファンクションキーがトリガーになります。F18 は引き続き使えます。キーボード本体や他のアプリの割り当ては検出できない場合があるため、使っていない方を選んでください。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Button("キーボードを再読み込み", action: appState.recheckSetup)
                }
                .padding(.top, 8)
            }

            if let issue = appState.capsLockSetupIssue {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Button("接続と設定を再確認", action: appState.recheckSetup)
            }

            if !appState.capsLockConflicts.isEmpty {
                ModifierConflictWarningCard(
                    conflicts: appState.capsLockConflicts,
                    onOpenKeyboardSettings: appState.openKeyboardModifierSettings,
                    onRecheck: appState.recheckSetup
                )
            }
            if let message = appState.setupRecheckMessage {
                Text(message).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
