import HyperCapsLockCore
import SwiftUI
import Accessibility

struct TriggerSetupView: View {
    var appState: AppState
    @State private var showsCapsLockDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("使うキー", selection: Binding(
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
            .font(.headline)

            HStack(spacing: 8) {
                KeyCapView(label: appState.config.triggerMode.keyInstructionName)
                Text("短押しで Esc")
                if appState.config.hasHoldShortcuts {
                    Divider().frame(height: 14)
                    Text("長押しでショートカット")
                } else {
                    Text("（長押しは未設定）")
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)

            if appState.runtimeStatus.isOperational {
                Text("キーを変更すると一時停止します。変更後は「有効にする」で再開できます。")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if appState.config.triggerMode.usesEisuu {
                Text("Shift + 英数 で英数入力に切り替えます。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if appState.eisuuKeyboardUnconfirmed {
                    Label("このキーボードに英数キーがあるか確認してください。英数キーがない場合は CapsLock を選んでください。", systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
            Text("Shift + CapsLock で大文字ロックを切り替えます。")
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

            DisclosureGroup(isExpanded: $showsCapsLockDetails) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("CapsLock の予約キー", selection: Binding(
                        get: { appState.config.capsLockReservedKey },
                        set: { appState.setReservedKey($0) }
                    )) {
                        Text(CapsLockReservedKey.f19.title).tag(CapsLockReservedKey.f19)
                        Text(CapsLockReservedKey.f20.title).tag(CapsLockReservedKey.f20)
                    }
                    .pickerStyle(.segmented)

                    Text("すべてのキーボードで、選んだキーも CapsLock と同じ動作になります。検出できない割り当てもあるため、使っていないキーを選んでください。F18 はそのまま使えます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Button("キーボードを再読み込み", action: appState.recheckSetup)
                }
                .padding(.top, 8)
            } label: {
                Text("予約キーと競合の確認")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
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
            if appState.runtimeStatus == .stopped || appState.runtimeStatus == .waitingForPermission,
               appState.capsLockSetupIssue == nil, appState.capsLockConflicts.isEmpty,
               !appState.voiceOverEnabled || appState.voiceOverUsesOtherModifier,
               let obstacle = appState.startObstacle {
                Label(obstacle, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message = appState.setupRecheckMessage {
                Text(message).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
