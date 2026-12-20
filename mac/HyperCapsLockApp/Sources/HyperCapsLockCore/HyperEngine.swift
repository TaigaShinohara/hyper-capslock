import Foundation

/// HyperEngine が処理するキーイベント種別。
public enum KeyEventKind: Sendable, Equatable {
    case keyDown
    case keyUp
}

/// HyperEngine への入力イベント。
public struct HyperKeyInput: Sendable, Equatable {
    public let keyCode: Int
    public let kind: KeyEventKind
    public let isAutorepeat: Bool
    public let timestampMs: Int64
    public let frontmostBundleIdentifier: String?
    /// ユーザーがトリガー以外に物理的に押している修飾キーのビットマスク（Command/Shift/Control/Option）。
    public let modifierBits: UInt64

    public init(
        keyCode: Int,
        kind: KeyEventKind,
        isAutorepeat: Bool = false,
        timestampMs: Int64,
        frontmostBundleIdentifier: String? = nil,
        modifierBits: UInt64 = 0
    ) {
        self.keyCode = keyCode
        self.kind = kind
        self.isAutorepeat = isAutorepeat
        self.timestampMs = timestampMs
        self.frontmostBundleIdentifier = frontmostBundleIdentifier
        self.modifierBits = modifierBits
    }
}

/// 合成キーイベントに付ける修飾フラグ。
public struct HyperModifierFlags: OptionSet, Sendable, Equatable, Hashable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public static let command = HyperModifierFlags(rawValue: 1 << 0)
    public static let control = HyperModifierFlags(rawValue: 1 << 1)
    public static let option = HyperModifierFlags(rawValue: 1 << 2)
    public static let shift = HyperModifierFlags(rawValue: 1 << 3)

    public static let hyperFour: HyperModifierFlags = [.command, .control, .option, .shift]

    // CGEventFlags と同じビット位置。CapsLockロック・Fn・テンキー等は取り込まない。
    private static let cgMaskShift: UInt64 = 0x0002_0000
    private static let cgMaskControl: UInt64 = 0x0004_0000
    private static let cgMaskAlternate: UInt64 = 0x0008_0000
    private static let cgMaskCommand: UInt64 = 0x0010_0000

    /// CGEventFlags の生ビットから、物理的に押されている Command/Shift/Control/Option だけを取り出す。
    public init(physicalCGEventFlagBits bits: UInt64) {
        var flags: HyperModifierFlags = []
        if bits & Self.cgMaskCommand != 0 { flags.insert(.command) }
        if bits & Self.cgMaskControl != 0 { flags.insert(.control) }
        if bits & Self.cgMaskAlternate != 0 { flags.insert(.option) }
        if bits & Self.cgMaskShift != 0 { flags.insert(.shift) }
        self = flags
    }
}

/// ウィンドウ配置方向。
public enum WindowSnapSide: String, Sendable, Equatable {
    case leftHalf
    case rightHalf
    case maximize
    case restore
}

/// HyperEngine が生成する出力アクション。
public enum HyperAction: Sendable, Equatable {
    case sendKey(keyCode: Int, kind: KeyEventKind, modifiers: HyperModifierFlags)
    case activateApp(AppTarget)
    case snapWindow(WindowSnapSide)
    case toggleCapsLock
    case blocked(reason: String, inputKeyCode: Int)
}

/// UI のライブ動作モニター向けログイベント。
public struct HyperFeedbackEvent: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let summary: String
    public let detail: String
    public let isSuccess: Bool
    public let isEscTap: Bool
    public let heldTooLongMs: Int64?

    public init(
        id: UUID = UUID(),
        summary: String,
        detail: String,
        isSuccess: Bool = true,
        isEscTap: Bool = false,
        heldTooLongMs: Int64? = nil
    ) {
        self.id = id
        self.summary = summary
        self.detail = detail
        self.isSuccess = isSuccess
        self.isEscTap = isEscTap
        self.heldTooLongMs = heldTooLongMs
    }
}

/// 1 回のキー入力に対するエンジン判定結果。
public struct HyperDecision: Sendable, Equatable {
    public let shouldConsume: Bool
    public let actions: [HyperAction]
    public let isHoldingHyper: Bool
    public let feedback: HyperFeedbackEvent?

    public init(
        shouldConsume: Bool,
        actions: [HyperAction] = [],
        isHoldingHyper: Bool,
        feedback: HyperFeedbackEvent? = nil
    ) {
        self.shouldConsume = shouldConsume
        self.actions = actions
        self.isHoldingHyper = isHoldingHyper
        self.feedback = feedback
    }
}

/// CapsLock 単押し Esc / 長押し Hyper を判定する純粋ステートマシン。
public final class HyperEngine: @unchecked Sendable {
    private enum InterceptedKeyMode: Equatable {
        case mappedKey(outputKeyCode: Int, modifiers: HyperModifierFlags, repeats: Bool = true)
        case consumedOnly
    }

    private var activeTriggerKeyCode: Int?
    private var shiftBypassTriggerKeyCode: Int?
    private var triggerDownTimestampMs: Int64 = 0
    private var hasPressedOtherKey: Bool = false
    private var activeInterceptedKeys: [Int: InterceptedKeyMode] = [:]

    private var passedDownKeys: Set<Int> = []

    public var isHolding: Bool {
        activeTriggerKeyCode != nil
    }

    public init() {
        activeInterceptedKeys.reserveCapacity(8)
        passedDownKeys.reserveCapacity(8)
    }

    public func reset() -> [HyperAction] {
        let releaseActions = flushPressedMappedKeys()
        activeInterceptedKeys.removeAll(keepingCapacity: true)
        passedDownKeys.removeAll(keepingCapacity: true)
        activeTriggerKeyCode = nil
        shiftBypassTriggerKeyCode = nil
        triggerDownTimestampMs = 0
        hasPressedOtherKey = false
        return releaseActions
    }

    public func handle(_ input: HyperKeyInput, config: HyperConfig) -> HyperDecision {
        guard config.isEnabled else {
            return HyperDecision(shouldConsume: false, actions: [], isHoldingHyper: false)
        }

        if isTriggerKey(input.keyCode, config: config) {
            return handleTriggerEvent(input, config: config)
        }

        if input.kind == .keyUp {
            let wasPassedBeforeTrigger = passedDownKeys.remove(input.keyCode) != nil
            guard let mode = activeInterceptedKeys.removeValue(forKey: input.keyCode) else {
                // 早打ちロールオーバーで、トリガー前から押されていたキーが離されただけでは Esc を潰さない。
                if isHolding && !wasPassedBeforeTrigger { hasPressedOtherKey = true }
                return HyperDecision(shouldConsume: false, isHoldingHyper: isHolding)
            }
            if case let .mappedKey(code, modifiers, _) = mode {
                return HyperDecision(shouldConsume: true, actions: [.sendKey(keyCode: code, kind: .keyUp, modifiers: modifiers)], isHoldingHyper: isHolding)
            }
            return HyperDecision(shouldConsume: true, isHoldingHyper: isHolding)
        }

        if input.isAutorepeat, let mode = activeInterceptedKeys[input.keyCode] {
            if case let .mappedKey(code, modifiers, true) = mode {
                return HyperDecision(shouldConsume: true, actions: [.sendKey(keyCode: code, kind: .keyDown, modifiers: modifiers)], isHoldingHyper: isHolding)
            }
            return HyperDecision(shouldConsume: true, isHoldingHyper: isHolding)
        }

        // A fresh down starts a new physical press even if its previous up was missed.
        if !activeInterceptedKeys.isEmpty {
            activeInterceptedKeys.removeValue(forKey: input.keyCode)
        }
        let isFunctionKey = input.keyCode == KeyCodeCatalog.f18
            || input.keyCode == KeyCodeCatalog.f19
            || input.keyCode == KeyCodeCatalog.f20
        if !isHolding || input.isAutorepeat || isFunctionKey {
            if isHolding { hasPressedOtherKey = true }
            passedDownKeys.insert(input.keyCode)
            return HyperDecision(shouldConsume: false, isHoldingHyper: isHolding)
        }

        return handleKeyWhileHolding(input, config: config)
    }

    // MARK: - Private

    private func isTriggerKey(_ keyCode: Int, config: HyperConfig) -> Bool {
        (config.triggerMode.usesCapsLock && keyCode == config.capsLockReservedKey.keyCode)
            || (config.triggerMode.usesEisuu && keyCode == KeyCodeCatalog.jisEisuu)
    }

    private func handleTriggerEvent(_ input: HyperKeyInput, config: HyperConfig) -> HyperDecision {
        let physical = HyperModifierFlags(physicalCGEventFlagBits: input.modifierBits)
        switch input.kind {
        case .keyDown:
            if input.isAutorepeat {
                return HyperDecision(shouldConsume: true, actions: [], isHoldingHyper: isHolding)
            }
            // Shift + トリガーで本来の機能（JIS 英数切り替え / CapsLock トグル）へ逃がす。
            if activeTriggerKeyCode == nil, shiftBypassTriggerKeyCode == nil, physical == .shift {
                shiftBypassTriggerKeyCode = input.keyCode
                if input.keyCode == KeyCodeCatalog.jisEisuu {
                    return HyperDecision(
                        shouldConsume: true,
                        actions: [.sendKey(keyCode: KeyCodeCatalog.jisEisuu, kind: .keyDown, modifiers: [])],
                        isHoldingHyper: false,
                        feedback: HyperFeedbackEvent(
                            summary: "Shift+英数 → 英数入力",
                            detail: "入力ソースを英数に切り替え"
                        )
                    )
                } else {
                    return HyperDecision(
                        shouldConsume: true,
                        actions: [.toggleCapsLock],
                        isHoldingHyper: false,
                        feedback: HyperFeedbackEvent(
                            summary: "Shift+CapsLock → 大文字ロック切替",
                            detail: "本来の CapsLock をトグル"
                        )
                    )
                }
            }
            if activeTriggerKeyCode == nil {
                passedDownKeys.remove(input.keyCode)
                activeTriggerKeyCode = input.keyCode
                triggerDownTimestampMs = input.timestampMs
                hasPressedOtherKey = false
            }
            return HyperDecision(shouldConsume: true, actions: [], isHoldingHyper: true)

        case .keyUp:
            if shiftBypassTriggerKeyCode == input.keyCode {
                shiftBypassTriggerKeyCode = nil
                if input.keyCode == KeyCodeCatalog.jisEisuu {
                    return HyperDecision(
                        shouldConsume: true,
                        actions: [.sendKey(keyCode: KeyCodeCatalog.jisEisuu, kind: .keyUp, modifiers: [])],
                        isHoldingHyper: false
                    )
                }
                return HyperDecision(shouldConsume: true, actions: [], isHoldingHyper: false)
            }
            guard activeTriggerKeyCode == input.keyCode else {
                // 別のトリガーキーがアクティブ、または非アクティブ状態での keyUp
                return HyperDecision(shouldConsume: isHolding, actions: [], isHoldingHyper: isHolding)
            }

            let elapsed = input.timestampMs - triggerDownTimestampMs
            let wasSoloPress = !hasPressedOtherKey
            let shouldSendEsc = wasSoloPress && elapsed <= Int64(config.tapThresholdMs)

            var actions = flushPressedMappedKeys()
            activeTriggerKeyCode = nil
            triggerDownTimestampMs = 0
            hasPressedOtherKey = false

            var feedback: HyperFeedbackEvent?
            if shouldSendEsc {
                actions.append(.sendKey(keyCode: KeyCodeCatalog.escape, kind: .keyDown, modifiers: []))
                actions.append(.sendKey(keyCode: KeyCodeCatalog.escape, kind: .keyUp, modifiers: []))
                feedback = HyperFeedbackEvent(
                    summary: "単押し → Esc",
                    detail: "Esc を送信（\(max(0, elapsed))ms）",
                    isSuccess: true,
                    isEscTap: true
                )
            } else if wasSoloPress && config.onboardingStep == .testEsc {
                feedback = HyperFeedbackEvent(
                    summary: "キーを受信しました（長押し）",
                    detail: "押した時間は \(elapsed) ミリ秒です。短めに離すか、下の時間を長くしてください。",
                    isSuccess: false,
                    heldTooLongMs: elapsed
                )
            }

            return HyperDecision(
                shouldConsume: true,
                actions: actions,
                isHoldingHyper: false,
                feedback: feedback
            )
        }
    }

    private func handleKeyWhileHolding(_ input: HyperKeyInput, config: HyperConfig) -> HyperDecision {
        hasPressedOtherKey = true

        // 1. 安全ルール: Hyper + ピリオドは常時ブロック（sysdiagnose 誤爆防止）
        if input.keyCode == KeyCodeCatalog.period {
            activeInterceptedKeys[input.keyCode] = .consumedOnly
            return HyperDecision(
                shouldConsume: true,
                actions: [.blocked(reason: "診断ショートカット誤爆を防止", inputKeyCode: input.keyCode)],
                isHoldingHyper: true,
                feedback: HyperFeedbackEvent(
                    summary: "安全ブロック: Hyper + .",
                    detail: "macOS 診断収集の誤発動を防止しました",
                    isSuccess: true
                )
            )
        }

        // 2. 往復スターター
        if let decision = handleStarterKey(input, config: config) {
            return decision
        }

        // 3. ウィンドウ配置（左右分割・最大化・復元）
        if config.windowSplitEnabled {
            let snapSide: WindowSnapSide?
            switch input.keyCode {
            case KeyCodeCatalog.q: snapSide = .leftHalf
            case KeyCodeCatalog.w: snapSide = .rightHalf
            case KeyCodeCatalog.m: snapSide = .maximize
            case KeyCodeCatalog.z: snapSide = .restore
            default: snapSide = nil
            }
            if let snapSide {
                activeInterceptedKeys[input.keyCode] = .consumedOnly
                return HyperDecision(shouldConsume: true, actions: [.snapWindow(snapSide)], isHoldingHyper: true)
            }
        }

        // 4. 第2弾（カーソル・単語移動）
        if config.navigationEnabled {
            if let decision = handleNavigationKey(input) {
                return decision
            }
        }

        // 5. 未割り当てキー
        if config.passthroughUnassignedAsFourModifiers {
            let mode = InterceptedKeyMode.mappedKey(outputKeyCode: input.keyCode, modifiers: .hyperFour)
            activeInterceptedKeys[input.keyCode] = mode
            return HyperDecision(
                shouldConsume: true,
                actions: [.sendKey(keyCode: input.keyCode, kind: .keyDown, modifiers: .hyperFour)],
                isHoldingHyper: true,
                feedback: HyperFeedbackEvent(
                    summary: "Hyper+\(KeyCodeCatalog.displayName(for: input.keyCode))（4修飾パススルー）",
                    detail: "Cmd+Ctrl+Opt+Shift と一緒に送信",
                    isSuccess: true
                )
            )
        }

        // 既定: 安全のため未割り当てキーは無効化（誤爆防止）
        activeInterceptedKeys[input.keyCode] = .consumedOnly
        return HyperDecision(
            shouldConsume: true,
            actions: [.blocked(reason: "未割り当てキーを安全ガード", inputKeyCode: input.keyCode)],
            isHoldingHyper: true,
            feedback: HyperFeedbackEvent(
                summary: "Hyper+\(KeyCodeCatalog.displayName(for: input.keyCode))（無効化）",
                detail: "未割り当てのため誤爆防止でブロック",
                isSuccess: true
            )
        )
    }

    private func handleStarterKey(_ input: HyperKeyInput, config: HyperConfig) -> HyperDecision? {
        let physical = HyperModifierFlags(physicalCGEventFlagBits: input.modifierBits)
        switch input.keyCode {
        case KeyCodeCatalog.c where config.chatShortcutEnabled:
            let frontID = input.frontmostBundleIdentifier
            if frontID == KeyCodeCatalog.cursorBundleID {
                let outModifiers = HyperModifierFlags.command.union(physical)
                let mode = InterceptedKeyMode.mappedKey(outputKeyCode: KeyCodeCatalog.l, modifiers: outModifiers, repeats: false)
                activeInterceptedKeys[input.keyCode] = mode
                return HyperDecision(
                    shouldConsume: true,
                    actions: [.sendKey(keyCode: KeyCodeCatalog.l, kind: .keyDown, modifiers: outModifiers)],
                    isHoldingHyper: true,
                    feedback: HyperFeedbackEvent(
                        summary: "Hyper+C → Cursor に ⌘L を送信",
                        detail: "Command+L を送信",
                        isSuccess: true
                    )
                )
            } else if frontID == KeyCodeCatalog.vsCodeBundleID {
                let outModifiers = HyperModifierFlags([.command, .control]).union(physical)
                let mode = InterceptedKeyMode.mappedKey(outputKeyCode: KeyCodeCatalog.i, modifiers: outModifiers, repeats: false)
                activeInterceptedKeys[input.keyCode] = mode
                return HyperDecision(
                    shouldConsume: true,
                    actions: [.sendKey(keyCode: KeyCodeCatalog.i, kind: .keyDown, modifiers: outModifiers)],
                    isHoldingHyper: true,
                    feedback: HyperFeedbackEvent(
                        summary: "Hyper+C → VS Code に ⌘⌃I を送信",
                        detail: "Command+Control+I を送信",
                        isSuccess: true
                    )
                )
            } else {
                let target = config.chatApp.bundleIdentifier.isEmpty ? AppTarget.cursor : config.chatApp
                activeInterceptedKeys[input.keyCode] = .consumedOnly
                return HyperDecision(
                    shouldConsume: true,
                    actions: [.activateApp(target)],
                    isHoldingHyper: true,
                    feedback: HyperFeedbackEvent(
                        summary: "Hyper+C → \(target.name) でチャットを開く",
                        detail: "\(target.name) に切り替えてチャットを呼び出し",
                        isSuccess: true
                    )
                )
            }

        case KeyCodeCatalog.t where config.panelShortcutEnabled:
            let frontID = input.frontmostBundleIdentifier
            if frontID == KeyCodeCatalog.cursorBundleID || frontID == KeyCodeCatalog.vsCodeBundleID {
                let outModifiers = HyperModifierFlags.command.union(physical)
                let mode = InterceptedKeyMode.mappedKey(outputKeyCode: KeyCodeCatalog.j, modifiers: outModifiers, repeats: false)
                activeInterceptedKeys[input.keyCode] = mode
                return HyperDecision(
                    shouldConsume: true,
                    actions: [.sendKey(keyCode: KeyCodeCatalog.j, kind: .keyDown, modifiers: outModifiers)],
                    isHoldingHyper: true,
                    feedback: HyperFeedbackEvent(
                        summary: "Hyper+T → ⌘J を送信",
                        detail: "Command+J を送信",
                        isSuccess: true
                    )
                )
            } else {
                activeInterceptedKeys[input.keyCode] = .consumedOnly
                return HyperDecision(
                    shouldConsume: true,
                    actions: [.blocked(reason: "エディタ以外のため Hyper+T を無視", inputKeyCode: input.keyCode)],
                    isHoldingHyper: true,
                    feedback: HyperFeedbackEvent(
                        summary: "Hyper+T（Cursor / VS Code 以外では無効）",
                        detail: "他アプリへの誤送信を防止",
                        isSuccess: true
                    )
                )
            }

        case KeyCodeCatalog.num1, KeyCodeCatalog.num2, KeyCodeCatalog.num3, KeyCodeCatalog.num4, KeyCodeCatalog.num5:
            guard config.starterEnabled else { return nil }
            if config.onboardingStep == .starter && input.keyCode != KeyCodeCatalog.num1 { return nil }
            let slot: Int
            switch input.keyCode {
            case KeyCodeCatalog.num1: slot = 1
            case KeyCodeCatalog.num2: slot = 2
            case KeyCodeCatalog.num3: slot = 3
            case KeyCodeCatalog.num4: slot = 4
            default: slot = 5
            }
            let target = config.appTarget(forSlot: slot)
            // 追加スロット（4・5）が未割り当てなら安全ガード/パススルーへフォールバック
            if slot >= 4 && target.bundleIdentifier.isEmpty { return nil }
            activeInterceptedKeys[input.keyCode] = .consumedOnly
            return HyperDecision(
                shouldConsume: true,
                actions: [.activateApp(target)],
                isHoldingHyper: true,
                feedback: HyperFeedbackEvent(
                    summary: "Hyper+\(slot) → \(target.name) に切り替えを要求",
                    detail: "アプリを前面へ切り替え",
                    isSuccess: true
                )
            )

        default:
            return nil
        }
    }

    private func handleNavigationKey(_ input: HyperKeyInput) -> HyperDecision? {
        let mapping: (outputCode: Int, modifiers: HyperModifierFlags, label: String)?
        switch input.keyCode {
        case KeyCodeCatalog.h:
            mapping = (KeyCodeCatalog.leftArrow, [], "←")
        case KeyCodeCatalog.j:
            mapping = (KeyCodeCatalog.downArrow, [], "↓")
        case KeyCodeCatalog.k:
            mapping = (KeyCodeCatalog.upArrow, [], "↑")
        case KeyCodeCatalog.l:
            mapping = (KeyCodeCatalog.rightArrow, [], "→")
        case KeyCodeCatalog.a:
            mapping = (KeyCodeCatalog.leftArrow, .command, "行頭")
        case KeyCodeCatalog.e:
            mapping = (KeyCodeCatalog.rightArrow, .command, "行末")
        case KeyCodeCatalog.b:
            mapping = (KeyCodeCatalog.leftArrow, .option, "前の単語")
        case KeyCodeCatalog.f:
            mapping = (KeyCodeCatalog.rightArrow, .option, "次の単語")
        default:
            mapping = nil
        }

        guard let mapped = mapping else {
            return nil
        }

        // 割り当て済みの修飾と物理修飾は和集合で合成する（Hyper+Shift+→ で選択など）。
        let outModifiers = mapped.modifiers.union(HyperModifierFlags(physicalCGEventFlagBits: input.modifierBits))
        activeInterceptedKeys[input.keyCode] = .mappedKey(
            outputKeyCode: mapped.outputCode,
            modifiers: outModifiers
        )
        return HyperDecision(
            shouldConsume: true,
            actions: [.sendKey(keyCode: mapped.outputCode, kind: .keyDown, modifiers: outModifiers)],
            isHoldingHyper: true,
            feedback: HyperFeedbackEvent(
                summary: "Hyper+\(KeyCodeCatalog.displayName(for: input.keyCode)) → \(mapped.label)",
                detail: "移動キー",
                isSuccess: true
            )
        )
    }

    private func flushPressedMappedKeys() -> [HyperAction] {
        var actions: [HyperAction] = []
        for (keyCode, mode) in activeInterceptedKeys {
            if case let .mappedKey(outputKeyCode, modifiers, _) = mode {
                actions.append(.sendKey(keyCode: outputKeyCode, kind: .keyUp, modifiers: modifiers))
                activeInterceptedKeys[keyCode] = .consumedOnly
            }
        }
        return actions
    }
}
