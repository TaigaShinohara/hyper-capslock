import Testing
@testable import HyperCapsLockCore

@Suite("HyperEngine Tests")
struct HyperEngineTests {
    private func makeDefaultConfig(
        starter: Bool = true,
        windowSplit: Bool = false,
        navigation: Bool = false,
        jisEisuu: Bool = false,
        passthrough: Bool = false
    ) -> HyperConfig {
        HyperConfig(
            isEnabled: true,
            onboardingStep: .completed,
            starterEnabled: starter,
            windowSplitEnabled: windowSplit,
            navigationEnabled: navigation,
            triggerMode: jisEisuu ? .capsLockAndEisuu : .capsLock,
            chatShortcutEnabled: starter,
            panelShortcutEnabled: starter,
            passthroughUnassignedAsFourModifiers: passthrough,
            tapThresholdMs: 200
        )
    }

    @Test("A normal press that overlaps Hyper keeps its repeats and release without generating Escape")
    func ordinaryKeyOverlapsHyper() {
        let engine = HyperEngine()
        let config = makeDefaultConfig(navigation: true)
        func input(_ key: Int, _ kind: KeyEventKind, repeating: Bool = false) -> HyperDecision {
            engine.handle(HyperKeyInput(keyCode: key, kind: kind, isAutorepeat: repeating, timestampMs: 100), config: config)
        }
        #expect(!input(KeyCodeCatalog.a, .keyDown).shouldConsume)
        _ = input(KeyCodeCatalog.f20, .keyDown)
        #expect(!input(KeyCodeCatalog.a, .keyDown, repeating: true).shouldConsume)
        #expect(!input(KeyCodeCatalog.a, .keyUp).shouldConsume)
        #expect(input(KeyCodeCatalog.f20, .keyUp).actions.isEmpty)
    }

    @Test("Navigation repeats stop at Hyper release and the original H stays consumed until release")
    func releaseHyperBeforeH() {
        let engine = HyperEngine()
        let config = makeDefaultConfig(navigation: true)
        func input(_ key: Int, _ kind: KeyEventKind, repeating: Bool = false) -> HyperDecision {
            engine.handle(HyperKeyInput(keyCode: key, kind: kind, isAutorepeat: repeating, timestampMs: 100), config: config)
        }
        _ = input(KeyCodeCatalog.f20, .keyDown)
        let left = HyperAction.sendKey(keyCode: KeyCodeCatalog.leftArrow, kind: .keyDown, modifiers: [])
        #expect(input(KeyCodeCatalog.h, .keyDown).actions == [left])
        #expect(input(KeyCodeCatalog.h, .keyDown, repeating: true).actions == [left])
        #expect(input(KeyCodeCatalog.f20, .keyUp).actions == [.sendKey(keyCode: KeyCodeCatalog.leftArrow, kind: .keyUp, modifiers: [])])
        let repeated = input(KeyCodeCatalog.h, .keyDown, repeating: true)
        #expect(repeated.shouldConsume && repeated.actions.isEmpty)
        #expect(input(KeyCodeCatalog.h, .keyUp).shouldConsume)
        #expect(!input(KeyCodeCatalog.h, .keyDown).shouldConsume)
    }

    @Test("Holding C through activation of Cursor only activates once")
    func editorChangeDuringRepeat() {
        let engine = HyperEngine()
        var config = makeDefaultConfig()
        config.slot1App = AppTarget(name: "Safari", bundleIdentifier: "com.apple.Safari", path: "/Applications/Safari.app")
        _ = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 0), config: config)
        let first = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.c, kind: .keyDown, timestampMs: 1,
                                               frontmostBundleIdentifier: config.slot1App.bundleIdentifier), config: config)
        #expect(first.actions == [.activateApp(.cursor)])
        let repeated = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.c, kind: .keyDown, isAutorepeat: true,
                                                  timestampMs: 500, frontmostBundleIdentifier: KeyCodeCatalog.cursorBundleID), config: config)
        #expect(repeated.shouldConsume && repeated.actions.isEmpty)
    }

    @Test("Reset releases each synthesized key once and clears intercepted input")
    func resetMidChord() {
        let engine = HyperEngine()
        let config = makeDefaultConfig(navigation: true)
        for key in [KeyCodeCatalog.f20, KeyCodeCatalog.h] {
            _ = engine.handle(HyperKeyInput(keyCode: key, kind: .keyDown, timestampMs: 0), config: config)
        }
        #expect(engine.reset() == [.sendKey(keyCode: KeyCodeCatalog.leftArrow, kind: .keyUp, modifiers: [])])
        #expect(!engine.isHolding && engine.reset().isEmpty)
    }

    @Test("CapsLock単押し（200ms以下）でEscが出る")
    func tapWithinThresholdProducesEscape() {
        let engine = HyperEngine()
        let config = makeDefaultConfig()

        let down = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 1000),
            config: config
        )
        #expect(down.shouldConsume == true)
        #expect(down.isHoldingHyper == true)
        #expect(down.actions.isEmpty)

        let up = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyUp, timestampMs: 1200),
            config: config
        )
        #expect(up.shouldConsume == true)
        #expect(up.isHoldingHyper == false)
        #expect(up.actions == [
            .sendKey(keyCode: KeyCodeCatalog.escape, kind: .keyDown, modifiers: []),
            .sendKey(keyCode: KeyCodeCatalog.escape, kind: .keyUp, modifiers: []),
        ])
        #expect(up.feedback?.isEscTap == true)
    }

    @Test("200ms超の長押し後に何も押さず離してもEscは出ない")
    func longHoldWithoutOtherKeyProducesNothing() {
        let engine = HyperEngine()
        let config = makeDefaultConfig()

        _ = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 1000),
            config: config
        )
        let up = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyUp, timestampMs: 1201),
            config: config
        )

        #expect(up.shouldConsume == true)
        #expect(up.isHoldingHyper == false)
        #expect(up.actions.isEmpty)
        #expect(up.feedback == nil)
    }

    @Test("試用中は長押しを区別し、時間を延ばすと同じ長さでEscを確認できる")
    func guideReportsSlowPressAndAcceptsAdjustedThreshold() {
        let engine = HyperEngine()
        var config = HyperConfig(isEnabled: true, onboardingStep: .testEsc)
        let down = HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 1000)
        let up = HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyUp, timestampMs: 1500)
        _ = engine.handle(down, config: config)
        let slow = engine.handle(up, config: config)
        #expect(slow.actions.isEmpty && slow.feedback?.heldTooLongMs == 500)
        config.tapThresholdMs = 500
        _ = engine.handle(down, config: config)
        #expect(engine.handle(up, config: config).feedback?.isEscTap == true)
    }

    @Test("Escの閾値ちょうど200msでは単押しを認識する")
    func exactTapThresholdProducesEscape() {
        let engine = HyperEngine()
        let config = makeDefaultConfig()

        _ = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 1000),
            config: config
        )
        let up = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyUp, timestampMs: 1200),
            config: config
        )

        #expect(up.actions == [
            .sendKey(keyCode: KeyCodeCatalog.escape, kind: .keyDown, modifiers: []),
            .sendKey(keyCode: KeyCodeCatalog.escape, kind: .keyUp, modifiers: []),
        ])
    }

    @Test("200ms以内に別キーを同時押しした場合、離してもEscは出ない")
    func rolloverWithin200MsSuppressesEscape() {
        let engine = HyperEngine()
        let config = makeDefaultConfig()

        _ = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 1000),
            config: config
        )
        let spaceDown = engine.handle(
            HyperKeyInput(keyCode: 49, kind: .keyDown, timestampMs: 1050),
            config: config
        )
        #expect(spaceDown.shouldConsume == true)

        _ = engine.handle(
            HyperKeyInput(keyCode: 49, kind: .keyUp, timestampMs: 1080),
            config: config
        )

        let up = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyUp, timestampMs: 1120),
            config: config
        )
        #expect(up.actions.isEmpty)
    }

    @Test("安全モード：未割り当てキー（Q/Wオフ時やピリオド）は4修飾を送らず破棄される")
    func unassignedAndPeriodAreSafelyBlocked() {
        let engine = HyperEngine()
        let config = makeDefaultConfig(windowSplit: false, passthrough: false)

        _ = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 1000),
            config: config
        )

        let qDown = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.q, kind: .keyDown, timestampMs: 1050),
            config: config
        )
        #expect(qDown.shouldConsume == true)
        #expect(qDown.actions == [.blocked(reason: "未割り当てキーを安全ガード", inputKeyCode: KeyCodeCatalog.q)])

        let dotDown = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.period, kind: .keyDown, timestampMs: 1100),
            config: config
        )
        #expect(dotDown.shouldConsume == true)
        #expect(dotDown.actions == [.blocked(reason: "診断ショートカット誤爆を防止", inputKeyCode: KeyCodeCatalog.period)])
    }

    @Test("パススルーON時：未割り当てキーは4修飾が付くがピリオドは引き続きブロック")
    func passthroughForwardsFourModifiersExceptPeriod() {
        let engine = HyperEngine()
        let config = makeDefaultConfig(windowSplit: false, passthrough: true)

        _ = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 1000),
            config: config
        )

        let qDown = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.q, kind: .keyDown, timestampMs: 1050),
            config: config
        )
        #expect(qDown.actions == [.sendKey(keyCode: KeyCodeCatalog.q, kind: .keyDown, modifiers: .hyperFour)])

        let qUp = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.q, kind: .keyUp, timestampMs: 1100),
            config: config
        )
        #expect(qUp.actions == [.sendKey(keyCode: KeyCodeCatalog.q, kind: .keyUp, modifiers: .hyperFour)])

        let dotDown = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.period, kind: .keyDown, timestampMs: 1150),
            config: config
        )
        #expect(dotDown.actions == [.blocked(reason: "診断ショートカット誤爆を防止", inputKeyCode: KeyCodeCatalog.period)])
    }

    @Test("Hyper+CとHyper+Tは前面アプリに応じて分岐する")
    func starterChatAndPanelRespectFrontmostApp() {
        let engine = HyperEngine()
        let config = makeDefaultConfig(starter: true)

        _ = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 1000),
            config: config
        )

        // Cursor前面でのHyper+C -> Command+L
        let cInCursor = engine.handle(
            HyperKeyInput(
                keyCode: KeyCodeCatalog.c,
                kind: .keyDown,
                timestampMs: 1050,
                frontmostBundleIdentifier: KeyCodeCatalog.cursorBundleID
            ),
            config: config
        )
        #expect(cInCursor.actions == [.sendKey(keyCode: KeyCodeCatalog.l, kind: .keyDown, modifiers: .command)])

        // Chrome前面でのHyper+C -> Cursor前面化のみ
        let cInChrome = engine.handle(
            HyperKeyInput(
                keyCode: KeyCodeCatalog.c,
                kind: .keyDown,
                timestampMs: 1100,
                frontmostBundleIdentifier: "com.google.Chrome"
            ),
            config: config
        )
        #expect(cInChrome.actions == [.activateApp(.cursor)])

        // VS Code前面でのHyper+T -> Command+J
        let tInVSCode = engine.handle(
            HyperKeyInput(
                keyCode: KeyCodeCatalog.t,
                kind: .keyDown,
                timestampMs: 1150,
                frontmostBundleIdentifier: KeyCodeCatalog.vsCodeBundleID
            ),
            config: config
        )
        #expect(tInVSCode.actions == [.sendKey(keyCode: KeyCodeCatalog.j, kind: .keyDown, modifiers: .command)])

        // Chrome前面でのHyper+T -> ブロック
        let tInChrome = engine.handle(
            HyperKeyInput(
                keyCode: KeyCodeCatalog.t,
                kind: .keyDown,
                timestampMs: 1200,
                frontmostBundleIdentifier: "com.google.Chrome"
            ),
            config: config
        )
        #expect(tInChrome.actions == [.blocked(reason: "エディタ以外のため Hyper+T を無視", inputKeyCode: KeyCodeCatalog.t)])
    }

    @Test("ウィンドウ左右分割と第2弾移動キー（先にCapsLockを離してもkeyUpが解放される）")
    func windowSplitAndNavigationFlush() {
        let engine = HyperEngine()
        let config = makeDefaultConfig(starter: true, windowSplit: true, navigation: true)

        _ = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 1000),
            config: config
        )

        let qDown = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.q, kind: .keyDown, timestampMs: 1050),
            config: config
        )
        #expect(qDown.actions == [.snapWindow(.leftHalf)])
        #expect(qDown.feedback == nil)

        let aDown = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.a, kind: .keyDown, timestampMs: 1100),
            config: config
        )
        #expect(aDown.actions == [.sendKey(keyCode: KeyCodeCatalog.leftArrow, kind: .keyDown, modifiers: .command)])

        // Aを離す前にCapsLockを離しても、Command+LeftArrowのkeyUpが安全に送られる
        let capsUp = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyUp, timestampMs: 1300),
            config: config
        )
        #expect(capsUp.actions == [.sendKey(keyCode: KeyCodeCatalog.leftArrow, kind: .keyUp, modifiers: .command)])
    }

    @Test("JIS英数キーはオプションONのときだけHyperになる")
    func jisEisuuFollowsConfigFlag() {
        let engine = HyperEngine()

        let offConfig = makeDefaultConfig(jisEisuu: false)
        let ignored = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.jisEisuu, kind: .keyDown, timestampMs: 1000),
            config: offConfig
        )
        #expect(ignored.shouldConsume == false)

        let onConfig = makeDefaultConfig(jisEisuu: true)
        _ = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.jisEisuu, kind: .keyDown, timestampMs: 2000),
            config: onConfig
        )
        let up = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.jisEisuu, kind: .keyUp, timestampMs: 2080),
            config: onConfig
        )
        #expect(up.actions == [
            .sendKey(keyCode: KeyCodeCatalog.escape, kind: .keyDown, modifiers: []),
            .sendKey(keyCode: KeyCodeCatalog.escape, kind: .keyUp, modifiers: []),
        ])
    }

    @Test("F18 と選択していない予約キーは通過し、英数専用モードは F19 / F20 に触れない")
    func onlySelectedTriggersAreConsumed() {
        let engine = HyperEngine()
        var config = makeDefaultConfig()
        config.capsLockReservedKey = .f19

        func down(_ keyCode: Int) -> HyperDecision {
            engine.handle(HyperKeyInput(keyCode: keyCode, kind: .keyDown, timestampMs: 1000), config: config)
        }

        #expect(!down(KeyCodeCatalog.f18).shouldConsume)
        #expect(!down(KeyCodeCatalog.f20).shouldConsume)
        #expect(down(KeyCodeCatalog.f19).shouldConsume)
        _ = engine.reset()

        config.triggerMode = .eisuu
        #expect(!down(KeyCodeCatalog.f18).shouldConsume)
        #expect(!down(KeyCodeCatalog.f19).shouldConsume)
        #expect(!down(KeyCodeCatalog.f20).shouldConsume)
        #expect(down(KeyCodeCatalog.jisEisuu).shouldConsume)
    }

    @Test("C / T を個別にオフにすると未割り当てとして外部に転送できる")
    func disabledEditorShortcutsUseUnassignedPolicy() {
        let engine = HyperEngine()
        var config = makeDefaultConfig(passthrough: true)
        config.chatShortcutEnabled = false
        config.panelShortcutEnabled = false
        _ = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 1000), config: config)
        for keyCode in [KeyCodeCatalog.c, KeyCodeCatalog.t] {
            let decision = engine.handle(
                HyperKeyInput(keyCode: keyCode, kind: .keyDown, timestampMs: 1010, frontmostBundleIdentifier: KeyCodeCatalog.cursorBundleID),
                config: config
            )
            #expect(decision.actions == [.sendKey(keyCode: keyCode, kind: .keyDown, modifiers: .hyperFour)])
        }
    }

    @Test("Hyper を保持していても F18 と使っていない予約キーを変換しない")
    func otherFunctionKeysKeepTheirAssignmentsDuringHyper() {
        let engine = HyperEngine()
        var config = makeDefaultConfig(passthrough: true)
        config.capsLockReservedKey = .f19
        _ = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.f19, kind: .keyDown, timestampMs: 1000), config: config)

        for keyCode in [KeyCodeCatalog.f18, KeyCodeCatalog.f20] {
            let decision = engine.handle(
                HyperKeyInput(keyCode: keyCode, kind: .keyDown, timestampMs: 1010), config: config
            )
            #expect(!decision.shouldConsume && decision.actions.isEmpty)
        }

        let release = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.f19, kind: .keyUp, timestampMs: 1040), config: config)
        #expect(release.actions.isEmpty)
    }

    @Test("数字ショートカットを使わなくてもエディタ操作を個別に有効にできる")
    func editorShortcutsDoNotDependOnNumericShortcuts() {
        let engine = HyperEngine()
        var config = makeDefaultConfig(starter: false)
        config.chatShortcutEnabled = true
        _ = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 1000), config: config)
        let chat = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.c, kind: .keyDown, timestampMs: 1010, frontmostBundleIdentifier: KeyCodeCatalog.cursorBundleID),
            config: config
        )
        #expect(chat.actions == [.sendKey(keyCode: KeyCodeCatalog.l, kind: .keyDown, modifiers: .command)])
        let number = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.num1, kind: .keyDown, timestampMs: 1020), config: config)
        #expect(number.actions == [.blocked(reason: "未割り当てキーを安全ガード", inputKeyCode: KeyCodeCatalog.num1)])
    }

    @Test("初回の数字キー試用は 1 だけを有効にする")
    func onlySlotOneActivatesDuringTrial() {
        let engine = HyperEngine()
        var config = makeDefaultConfig()
        config.onboardingStep = .starter
        _ = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 1000), config: config)

        let first = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.num1, kind: .keyDown, timestampMs: 1010), config: config)
        let second = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.num2, kind: .keyDown, timestampMs: 1020), config: config)
        #expect(first.actions == [.activateApp(config.slot1App)])
        #expect(second.actions == [.blocked(reason: "未割り当てキーを安全ガード", inputKeyCode: KeyCodeCatalog.num2)])
    }

    // MARK: - 物理修飾の引き継ぎ

    private static let cgShift: UInt64 = 0x0002_0000
    private static let cgControl: UInt64 = 0x0004_0000
    private static let cgOption: UInt64 = 0x0008_0000
    private static let cgCommand: UInt64 = 0x0010_0000
    private static let cgCapsLockLock: UInt64 = 0x0001_0000
    private static let cgFn: UInt64 = 0x0080_0000

    private func pressHyperKey(
        _ engine: HyperEngine,
        _ key: Int,
        _ kind: KeyEventKind = .keyDown,
        bits: UInt64 = 0,
        bundle: String? = nil,
        repeating: Bool = false
    ) -> HyperDecision {
        engine.handle(
            HyperKeyInput(
                keyCode: key,
                kind: kind,
                isAutorepeat: repeating,
                timestampMs: 100,
                frontmostBundleIdentifier: bundle,
                modifierBits: bits
            ),
            config: makeDefaultConfig(navigation: true)
        )
    }

    @Test("Hyper+Shift+L は Shift 付き → を出し、離すときも同じ修飾")
    func shiftArrowSelection() {
        let engine = HyperEngine()
        _ = pressHyperKey(engine, KeyCodeCatalog.f20)
        let down = pressHyperKey(engine, KeyCodeCatalog.l, bits: Self.cgShift)
        #expect(down.actions == [.sendKey(keyCode: KeyCodeCatalog.rightArrow, kind: .keyDown, modifiers: .shift)])
        let up = pressHyperKey(engine, KeyCodeCatalog.l, .keyUp)
        #expect(up.actions == [.sendKey(keyCode: KeyCodeCatalog.rightArrow, kind: .keyUp, modifiers: .shift)])
    }

    @Test("Option 併用と、割り当て済み修飾との和集合")
    func optionAndUnion() {
        let engine = HyperEngine()
        _ = pressHyperKey(engine, KeyCodeCatalog.f20)
        let h = pressHyperKey(engine, KeyCodeCatalog.h, bits: Self.cgOption)
        #expect(h.actions == [.sendKey(keyCode: KeyCodeCatalog.leftArrow, kind: .keyDown, modifiers: .option)])
        // A = ⌘← に Shift → ⌘⇧←（行頭まで選択）
        let a = pressHyperKey(engine, KeyCodeCatalog.a, bits: Self.cgShift)
        #expect(a.actions == [.sendKey(keyCode: KeyCodeCatalog.leftArrow, kind: .keyDown, modifiers: [.command, .shift])])
        // B = ⌥← に Option（重複）と Shift → ⌥⇧←
        let b = pressHyperKey(engine, KeyCodeCatalog.b, bits: Self.cgOption | Self.cgShift)
        #expect(b.actions == [.sendKey(keyCode: KeyCodeCatalog.leftArrow, kind: .keyDown, modifiers: [.option, .shift])])
    }

    @Test("複数の物理修飾を併用できる")
    func multipleModifiers() {
        let engine = HyperEngine()
        _ = pressHyperKey(engine, KeyCodeCatalog.f20)
        let k = pressHyperKey(engine, KeyCodeCatalog.k, bits: Self.cgShift | Self.cgControl | Self.cgOption | Self.cgCommand)
        #expect(k.actions == [.sendKey(keyCode: KeyCodeCatalog.upArrow, kind: .keyDown, modifiers: .hyperFour)])
    }

    @Test("押下中に Shift を離しても keyUp とリピートは押下時の修飾を保つ")
    func releaseShiftWhileHeld() {
        let engine = HyperEngine()
        _ = pressHyperKey(engine, KeyCodeCatalog.f20)
        _ = pressHyperKey(engine, KeyCodeCatalog.l, bits: Self.cgShift)
        let repeatDown = pressHyperKey(engine, KeyCodeCatalog.l, bits: 0, repeating: true)
        #expect(repeatDown.actions == [.sendKey(keyCode: KeyCodeCatalog.rightArrow, kind: .keyDown, modifiers: .shift)])
        let up = pressHyperKey(engine, KeyCodeCatalog.l, .keyUp, bits: 0)
        #expect(up.actions == [.sendKey(keyCode: KeyCodeCatalog.rightArrow, kind: .keyUp, modifiers: .shift)])
    }

    @Test("CapsLock ロック・Fn などの関係ないフラグは取り込まない")
    func ignoresUnrelatedFlags() {
        let engine = HyperEngine()
        _ = pressHyperKey(engine, KeyCodeCatalog.f20)
        let d = pressHyperKey(engine, KeyCodeCatalog.j, bits: Self.cgCapsLockLock | Self.cgFn | 0x20)
        #expect(d.actions == [.sendKey(keyCode: KeyCodeCatalog.downArrow, kind: .keyDown, modifiers: [])])
    }

    @Test("修飾なしは従来どおり、4修飾パススルーは物理修飾に影響されない")
    func regressionWithoutModifiers() {
        let engine = HyperEngine()
        _ = pressHyperKey(engine, KeyCodeCatalog.f20)
        let e = pressHyperKey(engine, KeyCodeCatalog.e)
        #expect(e.actions == [.sendKey(keyCode: KeyCodeCatalog.rightArrow, kind: .keyDown, modifiers: .command)])
        let passEngine = HyperEngine()
        let config = makeDefaultConfig(navigation: false, passthrough: true)
        _ = passEngine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 1), config: config)
        let z = passEngine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.f, kind: .keyDown, timestampMs: 2, modifierBits: Self.cgShift), config: config)
        #expect(z.actions == [.sendKey(keyCode: KeyCodeCatalog.f, kind: .keyDown, modifiers: .hyperFour)])
    }

    @Test("Cursor の Hyper+Shift+C は ⌘⇧L")
    func cursorChatWithShift() {
        let engine = HyperEngine()
        _ = pressHyperKey(engine, KeyCodeCatalog.f20)
        let d = pressHyperKey(engine, KeyCodeCatalog.c, bits: Self.cgShift, bundle: KeyCodeCatalog.cursorBundleID)
        #expect(d.actions == [.sendKey(keyCode: KeyCodeCatalog.l, kind: .keyDown, modifiers: [.command, .shift])])
    }

    @Test("高速タイピングのロールオーバー（直前キーを離す前にトリガーを押下）でも単押しEscが発火する")
    func rolloverKeyReleaseBeforeTriggerUpStillProducesEscape() {
        let engine = HyperEngine()
        let config = makeDefaultConfig()
        #expect(!engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.a, kind: .keyDown, timestampMs: 1000), config: config).shouldConsume)
        _ = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 1020), config: config)
        #expect(!engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.a, kind: .keyUp, timestampMs: 1040), config: config).shouldConsume)
        let up = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyUp, timestampMs: 1120), config: config)
        #expect(up.actions == [
            .sendKey(keyCode: KeyCodeCatalog.escape, kind: .keyDown, modifiers: []),
            .sendKey(keyCode: KeyCodeCatalog.escape, kind: .keyUp, modifiers: []),
        ])
    }

    @Test("Shift + 英数で本来の英数キー、Shift + CapsLockで本来のCapsLockトグルが動作する")
    func shiftTriggerEscapeHatches() {
        let engine = HyperEngine()
        var config = makeDefaultConfig(jisEisuu: true)

        let shiftEisuu = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.jisEisuu, kind: .keyDown, timestampMs: 100, modifierBits: Self.cgShift),
            config: config
        )
        #expect(shiftEisuu.shouldConsume)
        #expect(shiftEisuu.actions == [
            .sendKey(keyCode: KeyCodeCatalog.jisEisuu, kind: .keyDown, modifiers: []),
        ])
        let shiftEisuuUp = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.jisEisuu, kind: .keyUp, timestampMs: 140, modifierBits: Self.cgShift),
            config: config
        )
        #expect(shiftEisuuUp.shouldConsume)
        #expect(shiftEisuuUp.actions == [
            .sendKey(keyCode: KeyCodeCatalog.jisEisuu, kind: .keyUp, modifiers: []),
        ])

        config.triggerMode = .capsLock
        let shiftCaps = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 200, modifierBits: Self.cgShift),
            config: config
        )
        #expect(shiftCaps.shouldConsume)
        #expect(shiftCaps.actions == [.toggleCapsLock])
    }

    @Test("VS Code 前面の Hyper+C は Cmd+Ctrl+I、別アプリからは chatApp を開く")
    func vsCodeChatShortcut() {
        let engine = HyperEngine()
        var config = makeDefaultConfig(starter: true)
        config.chatApp = .vsCode

        _ = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 100), config: config)
        let inVSCode = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.c, kind: .keyDown, timestampMs: 120, frontmostBundleIdentifier: KeyCodeCatalog.vsCodeBundleID),
            config: config
        )
        #expect(inVSCode.actions == [.sendKey(keyCode: KeyCodeCatalog.i, kind: .keyDown, modifiers: [.command, .control])])

        let inSafari = engine.handle(
            HyperKeyInput(keyCode: KeyCodeCatalog.c, kind: .keyDown, timestampMs: 160, frontmostBundleIdentifier: "com.apple.Safari"),
            config: config
        )
        #expect(inSafari.actions == [.activateApp(.vsCode)])
    }

    @Test("スロット 4・5 は割り当て済みのときだけ起動し、未割り当ては通常ガードにフォールバックする")
    func extraSlotsFourAndFive() {
        let engine = HyperEngine()
        var config = makeDefaultConfig(starter: true)
        config.slot4App = .vsCode
        config.slot5App = .unassigned

        _ = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 100), config: config)
        let four = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.num4, kind: .keyDown, timestampMs: 120), config: config)
        #expect(four.actions == [.activateApp(.vsCode)])

        let five = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.num5, kind: .keyDown, timestampMs: 150), config: config)
        #expect(five.actions == [.blocked(reason: "未割り当てキーを安全ガード", inputKeyCode: KeyCodeCatalog.num5)])
    }

    @Test("Hyper+M で最大化、Hyper+Z で元に戻すアクションを送る")
    func windowMaximizeAndRestore() {
        let engine = HyperEngine()
        let config = makeDefaultConfig(windowSplit: true)
        _ = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.f20, kind: .keyDown, timestampMs: 100), config: config)
        let m = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.m, kind: .keyDown, timestampMs: 120), config: config)
        let z = engine.handle(HyperKeyInput(keyCode: KeyCodeCatalog.z, kind: .keyDown, timestampMs: 150), config: config)
        #expect(m.actions == [.snapWindow(.maximize)])
        #expect(z.actions == [.snapWindow(.restore)])
    }
}
