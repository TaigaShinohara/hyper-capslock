import AppKit
import Accessibility
import Carbon.HIToolbox
import Foundation
import HyperCapsLockCore
import Observation
import ServiceManagement
import UniformTypeIdentifiers

struct RuntimeIssue: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
}

/// A trial starts in the guide, visits the selected app, and ends back in the guide.
struct StarterTrialJourney {
    enum Phase { case ready, openingTarget, awaitingReturn, completed }
    private(set) var phase: Phase = .ready
    private var targetID = ""

    mutating func begin(from frontmostID: String?, to targetID: String, guideID: String) -> Bool {
        guard !targetID.isEmpty, targetID != guideID, frontmostID == guideID else { return false }
        self.targetID = targetID
        phase = .openingTarget
        return true
    }

    mutating func observe(_ frontmostID: String?, guideID: String) {
        if phase == .openingTarget && frontmostID == targetID {
            phase = .awaitingReturn
        } else if phase == .awaitingReturn && frontmostID == guideID {
            phase = .completed
        }
    }
}

enum SystemPauseReason: String {
    case sleep = "スリープのため一時停止"
    case sessionInactive = "セッションが非アクティブになったため一時停止"
}

enum HyperRuntimeStatus: Equatable {
    case stopped
    case waitingForPermission
    case waitingForInput
    case running
    case blocked(String)
    case restorationFailed(String)

    var title: String {
        switch self {
        case .stopped: "停止中"
        case .waitingForPermission: "アクセシビリティの許可が必要"
        case .waitingForInput: "変換有効・Esc 確認待ち"
        case .running: "稼働中"
        case .blocked: "キー変換を停止しました"
        case .restorationFailed: "キー割り当てを復元できませんでした"
        }
    }

    var detail: String? {
        switch self {
        case .stopped: nil
        case .waitingForPermission: "許可したあと、アプリに戻って試用または有効化を選んでください。"
        case .waitingForInput: "この画面を前面にして、選んだキーを短く押すと確認できます。"
        case .running: nil
        case let .blocked(message), let .restorationFailed(message): message
        }
    }

    var isOperational: Bool { self == .waitingForInput || self == .running }
}

/// アプリ設定と、実際のキー変換・復元の状態を管理する。
@MainActor
@Observable
final class AppState {
    private static let configStorageKey = "HyperCapsLock.Config.v1"

    var config: HyperConfig {
        didSet {
            guard config != oldValue else { return }
            saveConfig()
            syncEventTapConfig()
            if config.companionSoundEnabled != oldValue.companionSoundEnabled {
                companionSoundService.setEnabled(config.companionSoundEnabled)
                if config.companionSoundEnabled { previewCompanionSound() }
            }
            if config.slot1App != oldValue.slot1App || config.starterEnabled != oldValue.starterEnabled {
                clearStarterTrial()
            }
        }
    }

    private(set) var loginItemStatus = SMAppService.Status.notRegistered
    private(set) var isAccessibilityTrusted = false
    private(set) var isSecureInputActive = false
    private(set) var voiceOverEnabled = false
    var voiceOverUsesOtherModifier = false
    static let voiceOverWarning = "Caps Lock を変換すると、VoiceOver の修飾キーとして使えなくなります。Caps Lock を読み上げ操作に使う方は JIS 英数を選ぶか、変換を停止したままにしてください。"
    private(set) var runtimeStatus: HyperRuntimeStatus = .stopped {
        didSet {
            if runtimeStatus != oldValue, started {
                reschedulePermissionTimerIfNeeded()
            }
        }
    }
    private(set) var systemPauseReason: SystemPauseReason?
    var runtimeTitle: String {
        if runtimeStatus == .stopped, let systemPauseReason { return systemPauseReason.rawValue }
        return runtimeStatus.title
    }
    private(set) var isHoldingHyper = false
    private(set) var isTriggerVerified = false
    private(set) var isAppActive = NSApp?.isActive ?? true
    private(set) var starterJourney = StarterTrialJourney()
    var isStarterTestVerified: Bool { starterJourney.phase == .completed }
    private(set) var isStarterTrialEnabled = false
    var starterTrialTarget: AppTarget = .unassigned
    private var verifiedSelectionThisSession = false
    private var shouldAutoResumeAfterSystemPause = false
    private var wakeResumeInProgress = false
    var canResumeFromMenu: Bool { config.onboardingStep == .completed }
    var shouldShowWindowOnLaunch: Bool {
        config.onboardingStep != .completed || !runtimeStatus.isOperational
    }
    private(set) var activeKeyboardIDs: [UInt64] = []
    private(set) var capsLockKeyboards: [CapsLockKeyboard] = []
    private(set) var capsLockConflicts: [CapsLockSystemConflict] = []
    private(set) var capsLockSetupIssue: String?
    private(set) var setupRecheckMessage: String?
    private(set) var installedApps: [AppTarget] = []
    private(set) var recentFeedbacks: [HyperFeedbackEvent] = []
    private(set) var runtimeIssues: [RuntimeIssue] = []
    private(set) var configLoadFailed = false
    var showHelp = false
    private(set) var eisuuKeyboardUnconfirmed = false

    var startObstacle: String? {
        if case let .restorationFailed(message) = runtimeStatus { return message }
        guard config.triggerMode.usesCapsLock else { return nil }
        if voiceOverEnabled && !voiceOverUsesOtherModifier { return Self.voiceOverWarning }
        if let conflict = capsLockConflicts.first {
            return "\(conflict.deviceName) の既存の \(conflict.mappedDestinationName) を維持中です。別のキーボードか JIS 英数を選ぶか、停止したまま使えます。"
        }
        if let capsLockSetupIssue { return capsLockSetupIssue }
        if activeKeyboardIDs.isEmpty {
            return capsLockKeyboards.isEmpty
                ? "キーボードが見つかりません。"
                : "選んだキーボードが見つかりません。一覧から使うキーボードを選び直してください。"
        }
        return nil
    }

    var starterTargetAvailable: Bool {
        installedApps.contains { $0.bundleIdentifier == starterTrialTarget.bundleIdentifier }
    }

    private let hidutilService = HidutilService()
    private let eventTapService = EventTapService()
    private let windowManager = WindowManagerService()
    private let appDiscovery = AppDiscoveryService()
    private let companionSoundService = CompanionSoundService()
    private var permissionTimer: Timer?
    private var permissionTimerInterval: TimeInterval = 0
    private var operationalCheckTicks = 0
    private var workspaceObservers: [NSObjectProtocol] = []
    private var appObservers: [NSObjectProtocol] = []
    private var localKeyMonitor: Any?
    private var escapeTestTag: Int64?
    private var started = false
    private var starterActivation: (target: AppTarget, attempt: UUID)?
    private var starterTimeout: Task<Void, Never>?
    private var wakeResumeTask: Task<Void, Never>?
    private var currentFrontmostBundleID: String?
    private var previousFrontmostBundleID: String?
    /// 重い確認をメインスレッド外で行う。結果の反映だけ MainActor で行う。
    private let mappingProbe = BackgroundWorker<MappingProbeOutcome>()
    private let appScanner = BackgroundWorker<[AppTarget]>()
    /// stop()/start() のたびに進める。古い確認結果が停止後の状態を上書きしないための世代番号。
    private var runtimeEpoch = 0

    private enum MappingProbeOutcome: Sendable {
        case healthy
        case conflicts([CapsLockSystemConflict])
        case failed(String)
    }

    private let readVoiceOverStatus: () -> Bool

    init(readVoiceOverStatus: @escaping () -> Bool = { NSWorkspace.shared.isVoiceOverEnabled }) {
        self.readVoiceOverStatus = readVoiceOverStatus
        var shouldRewriteClampedThreshold = false
        switch Self.loadStoredConfig() {
        case .missing:
            config = HyperConfig()
        case let .loaded(saved):
            config = saved
            shouldRewriteClampedThreshold = Self.storedTapThreshold() != saved.tapThresholdMs
        case .unreadable:
            config = HyperConfig()
            configLoadFailed = true
        }
        if shouldRewriteClampedThreshold {
            saveConfig()
        }
    }

    /// 同じアプリがすでに動いているときは、キー割り当ての復元も開始もしない。
    static func anotherInstanceIsRunning() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let processIDs = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { !$0.isTerminated }
            .map(\.processIdentifier)
        return SingleInstancePolicy.shouldYield(
            otherProcessIDs: processIDs,
            currentProcessID: ProcessInfo.processInfo.processIdentifier
        )
    }

    func bootstrap() {
        guard !started else { return }
        // 画面表示が先に走っても、先に動いている側の割り当てを戻さない。
        guard !Self.anotherInstanceIsRunning() else { return }
        started = true
        let isFirstLaunch = Self.loadStoredConfig() == .missing
        let initialSlots = (config.slot1App, config.slot2App, config.slot3App)
        Task { @MainActor [weak self] in
            guard let self else { return }
            await reloadInstalledApps()
            // 初回起動時は、読み込み中に手動変更されていなければ環境に合ったおすすめアプリを自動選定する。
            guard isFirstLaunch,
                  config.slot1App == initialSlots.0,
                  config.slot2App == initialSlots.1,
                  config.slot3App == initialSlots.2
            else { return }
            let defaults = appDiscovery.recommendedDefaults(from: installedApps)
            config.slot1App = defaults.slot1
            config.slot2App = defaults.slot2
            config.slot3App = defaults.slot3
            config.chatApp = Self.preferredChatApp(from: installedApps)
        }

        refreshLoginItemStatus()
        wireCallbacks()
        observeSystemLifecycle()
        observeEscapeTest()
        // 起動時点で復元記録が残っていれば、前回は正常に終了できていない（SIGKILL・クラッシュ・電源断など）。
        let hadPendingRestoration = hidutilService.hasPendingRestoration
        stop()
        refreshSetup()
        if hadPendingRestoration, !hidutilService.hasPendingRestoration {
            setIssue(
                id: "recovered-restore",
                title: "前回の終了で戻せなかった CapsLock の割り当てを復元しました",
                detail: "前回は正常に終了できなかったようです。キー割り当ては元に戻っています。"
            )
        } else if !configLoadFailed,
                  config.onboardingStep == .completed,
                  (config.autoResumeOnLaunch || config.launchAtLogin),
                  isAccessibilityTrusted, startObstacle == nil {
            // セットアップ完了済みで自動再開が有効、かつ障害がなければそのまま稼働を再開する。
            start(reuseVerifiedSelection: true)
        }

        reschedulePermissionTimerIfNeeded()
    }

    func requestAccessibilityPermission() {
        _ = EventTapService.isAccessibilityTrusted(prompt: true)
        openAccessibilitySettings()
        checkRuntime()
    }

    func openAccessibilitySettings() {
        openSettingsURL("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    func openKeyboardModifierSettings() {
        openSettingsURL("x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
    }

    private func openSettingsURL(_ value: String) {
        if let url = URL(string: value) {
            NSWorkspace.shared.open(url)
        }
    }

    func refreshSetup() {
        setupRecheckMessage = nil
        checkRuntime()
        refreshLegacyWarning()
        let wasBlockedOnSetup = startObstacle != nil && !runtimeStatus.isOperational
        defer {
            if wasBlockedOnSetup, case .blocked = runtimeStatus {
                runtimeStatus = startObstacle.map(HyperRuntimeStatus.blocked) ?? .stopped
            }
        }
        refreshEisuuKeyboardHint()
        guard config.triggerMode.usesCapsLock else {
            capsLockConflicts = []
            capsLockSetupIssue = nil
            activeKeyboardIDs = []
            return
        }
        capsLockConflicts = []
        capsLockSetupIssue = nil
        do {
            capsLockKeyboards = try hidutilService.keyboards()
            guard !runtimeStatus.isOperational else { return }
            activeKeyboardIDs = resolveTargetKeyboardIDs(
                from: capsLockKeyboards,
                preferredName: config.preferredKeyboardName
            )
            guard !activeKeyboardIDs.isEmpty else {
                capsLockSetupIssue = capsLockKeyboards.isEmpty
                    ? "キーボードが見つかりません。"
                    : "選んだキーボードが見つかりません。一覧から使うキーボードを選び直してください。"
                return
            }
            var conflicts: [CapsLockSystemConflict] = []
            for deviceID in activeKeyboardIDs {
                conflicts.append(contentsOf: try SystemModifierInspector.detectCapsLockConflicts(keyboardID: deviceID))
            }
            let names = Dictionary(uniqueKeysWithValues: capsLockKeyboards.map { ($0.id, $0.name) })
            let hidConflicts = try hidutilService.existingCapsLockConflicts(deviceIDs: activeKeyboardIDs, deviceNames: names)
            for conflict in hidConflicts where !conflicts.contains(where: { $0.id == conflict.id }) {
                conflicts.append(conflict)
            }
            capsLockConflicts = conflicts
            if capsLockConflicts.isEmpty {
                try hidutilService.preflight(deviceIDs: activeKeyboardIDs, reservedUsage: config.capsLockReservedKey.hidUsage)
            }
        } catch {
            capsLockSetupIssue = error.localizedDescription
        }
    }

    private func refreshEisuuKeyboardHint() {
        guard config.triggerMode.usesEisuu else {
            eisuuKeyboardUnconfirmed = false
            return
        }
        let ids = (try? hidutilService.keyboards().map(\.id)) ?? []
        eisuuKeyboardUnconfirmed = !hidutilService.keyboardLooksLikeJIS(deviceIDs: ids)
    }

    private func resolveTargetKeyboardIDs(from keyboards: [CapsLockKeyboard], preferredName: String?) -> [UInt64] {
        guard let preferredName, !preferredName.isEmpty else {
            return keyboards.map(\.id)
        }
        let exact = keyboards.filter { $0.name == preferredName }
        if !exact.isEmpty { return exact.map(\.id) }
        // 再接続で末尾の ID 表記（例: " (0x...)"）が変わった場合はベース名で照合する。
        let basePreferred = Self.baseKeyboardName(preferredName)
        return keyboards.filter { Self.baseKeyboardName($0.name) == basePreferred }.map(\.id)
    }

    private static func baseKeyboardName(_ name: String) -> String {
        if let range = name.range(of: " (0x", options: .backwards) {
            return String(name[..<range.lowerBound])
        }
        return name
    }

    func recheckSetup() {
        refreshSetup()
        let message: String
        if let obstacle = startObstacle {
            message = "再確認しました。\(obstacle)"
        } else {
            message = runtimeStatus.isOperational ? "キーボードの一覧を更新しました。" : "再確認しました。選んだキーに割り当ての競合は見つかりませんでした。"
        }
        setupRecheckMessage = message
        if voiceOverEnabled { AccessibilityNotification.Announcement(message).post() }
    }

    func setTriggerMode(_ mode: HyperTriggerMode) {
        guard config.triggerMode != mode, prepareForTriggerChange() else { return }
        config.triggerMode = mode
        refreshSetup()
    }

    func selectKeyboardName(_ name: String?) {
        guard config.preferredKeyboardName != name, prepareForTriggerChange() else { return }
        config.preferredKeyboardName = name
        refreshSetup()
    }

    func setReservedKey(_ key: CapsLockReservedKey) {
        guard config.capsLockReservedKey != key, prepareForTriggerChange() else { return }
        config.capsLockReservedKey = key
        refreshSetup()
    }

    private func prepareForTriggerChange() -> Bool {
        stop()
        if case .restorationFailed = runtimeStatus { return false }
        verifiedSelectionThisSession = false
        voiceOverUsesOtherModifier = false
        return true
    }

    func start() {
        start(reuseVerifiedSelection: false)
    }

    func resumeFromMenu() {
        guard canResumeFromMenu else { return }
        start(reuseVerifiedSelection: true)
    }

    private func start(reuseVerifiedSelection: Bool) {
        guard !runtimeStatus.isOperational else { return }
        if Self.anotherInstanceIsRunning() {
            runtimeStatus = .blocked("別の Hyper CapsLock がキー変換中です。そちらを一時停止してから再試行してください。")
            return
        }
        if !wakeResumeInProgress {
            wakeResumeTask?.cancel()
            wakeResumeTask = nil
        }
        clearIssue("recovered-restore")
        clearIssue(WakeResumePolicy.failureIssueID)
        stop()
        if case .restorationFailed = runtimeStatus { return }
        refreshSetup()
        guard isAccessibilityTrusted else {
            runtimeStatus = .waitingForPermission
            return
        }
        if let obstacle = startObstacle {
            runtimeStatus = .blocked(obstacle)
            return
        }
        guard eventTapService.start() else {
            runtimeStatus = .blocked("キー監視を開始できませんでした。システム設定のアクセシビリティで「Hyper CapsLock」をオンにしてから、もう一度有効にしてください。")
            return
        }

        do {
            if config.triggerMode.usesCapsLock, !activeKeyboardIDs.isEmpty {
                try hidutilService.apply(deviceIDs: activeKeyboardIDs, reservedUsage: config.capsLockReservedKey.hidUsage)
            }
        } catch {
            blockRuntime(error.localizedDescription)
            return
        }

        escapeTestTag = eventTapService.beginEscapeTest()
        config.isEnabled = true
        let skipTest = reuseVerifiedSelection && (verifiedSelectionThisSession || config.onboardingStep == .completed)
        if skipTest { verifiedSelectionThisSession = true }
        isTriggerVerified = skipTest
        runtimeStatus = isTriggerVerified ? .running : .waitingForInput
    }

    func stop() {
        runtimeEpoch &+= 1
        if !wakeResumeInProgress {
            wakeResumeTask?.cancel()
            wakeResumeTask = nil
            shouldAutoResumeAfterSystemPause = false
        }
        systemPauseReason = nil
        if config.isEnabled { config.isEnabled = false }
        eventTapService.stop()
        companionSoundService.stopPlayback()
        isHoldingHyper = false
        isTriggerVerified = false
        escapeTestTag = nil
        recentFeedbacks = []
        resetStarterTrial()
        do {
            try hidutilService.restore()
            runtimeStatus = .stopped
        } catch {
            runtimeStatus = .restorationFailed(error.localizedDescription)
        }
    }

    func startTrial() {
        start()
        if runtimeStatus.isOperational { config.onboardingStep = .testEsc }
    }

    func restartTrialSetup() {
        stop()
        verifiedSelectionThisSession = false
        config.onboardingStep = .permissions
        refreshSetup()
    }

    func advanceOnboarding(to step: OnboardingStep) {
        if step == .starter && !isTriggerVerified { return }
        if step == .starter {
            // 読み込み済みの一覧で即座に進み、最新の一覧は裏で読み直して反映する。
            resolveStarterTrialTarget()
            Task { @MainActor [weak self] in
                guard let self else { return }
                await reloadInstalledApps()
                if config.onboardingStep == .starter, !isStarterTrialEnabled { resolveStarterTrialTarget() }
            }
        }
        config.onboardingStep = step
    }

    private func resolveStarterTrialTarget() {
        starterTrialTarget = installedApps.first { $0.bundleIdentifier == config.slot1App.bundleIdentifier }
            ?? appDiscovery.recommendedDefaults(from: installedApps).slot1
    }

    /// 最新のアプリ一覧を裏で読み直してから、試用を有効にする（直後の可否判定は読み直した一覧で行う）。
    func enableStarterTrial() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await reloadInstalledApps()
            guard runtimeStatus.isOperational, isTriggerVerified, starterTargetAvailable else { return }
            isStarterTrialEnabled = true
            syncEventTapConfig()
        }
    }

    func resetStarterTrial() {
        isStarterTrialEnabled = false
        clearStarterTrial()
        syncEventTapConfig()
    }

    func finishOnboarding(keepEnabled: Bool, keepStarter: Bool = true) {
        if keepEnabled && keepStarter && isStarterTrialEnabled && isStarterTestVerified {
            config.slot1App = starterTrialTarget
            config.starterEnabled = true
            let hasCursor = installedApps.contains { $0.bundleIdentifier == AppTarget.cursor.bundleIdentifier }
            let hasVSCode = installedApps.contains { $0.bundleIdentifier == AppTarget.vsCode.bundleIdentifier }
            if hasCursor || hasVSCode {
                config.chatApp = hasCursor ? .cursor : .vsCode
                config.chatShortcutEnabled = true
                config.panelShortcutEnabled = true
            }
        }
        resetStarterTrial()
        if !keepEnabled { stop() }
        config.onboardingStep = .completed
    }

    func reopenOnboarding() {
        restartTrialSetup()
    }

    func retryRuntime() {
        if case .restorationFailed = runtimeStatus {
            stop()
        }
        recheckSetup()
        refreshInstalledApps()
        if case .blocked = runtimeStatus {
            if let startObstacle {
                runtimeStatus = .blocked(startObstacle)
            } else {
                runtimeStatus = isAccessibilityTrusted ? .stopped : .waitingForPermission
            }
        }
    }

    func refreshInstalledApps() {
        Task { @MainActor [weak self] in await self?.reloadInstalledApps() }
    }

    /// /Applications などの走査をメインスレッド外で行い、一覧の反映だけ MainActor で行う。
    func reloadInstalledApps() async {
        let saved = [
            config.slot1App, config.slot2App, config.slot3App,
            config.slot4App, config.slot5App, config.chatApp,
            starterTrialTarget,
        ]
        let discovery = appDiscovery
        let apps = await appScanner.run { discovery.discoverInstalledApps(including: saved) }
        appDiscovery.clearIconCache()
        // 走査中に手動で追加されたアプリ（chooseApplication）は残す。
        let manual = installedApps.filter { current in
            !apps.contains { $0.bundleIdentifier == current.bundleIdentifier }
                && FileManager.default.fileExists(atPath: current.path)
        }
        installedApps = (apps + manual).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func chooseApplication() -> AppTarget? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "このアプリを選ぶ"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard let app = appDiscovery.target(at: url, allowUIElement: true) else {
            setIssue(id: "app-picker", title: "このアプリには切り替えられません", detail: "Hyper CapsLock 以外で、前面に開けるアプリを選んでください。")
            return nil
        }
        clearIssue("app-picker")
        installedApps.removeAll { $0.bundleIdentifier == app.bundleIdentifier }
        installedApps.append(app)
        installedApps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return app
    }

    func appIcon(for target: AppTarget) -> NSImage {
        appDiscovery.icon(for: target)
    }

    func openSetupGuide() {
        if let url = URL(string: "https://github.com/TaigaShinohara/hyper-capslock/blob/main/mac/README.md") {
            NSWorkspace.shared.open(url)
        }
    }

    func previewCompanionSound() {
        companionSoundService.playTriggerVoice(ignoringEnabledFlag: true)
    }

    func quitAndRestore() {
        NSApp.terminate(nil)
    }

    func prepareToQuit() -> Bool {
        stop()
        if case .restorationFailed = runtimeStatus { return false }
        return true
    }

    func finishTermination() {
        wakeResumeTask?.cancel()
        wakeResumeTask = nil
        permissionTimer?.invalidate()
        permissionTimer = nil
        permissionTimerInterval = 0
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        for observer in appObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Runtime checks

    nonisolated static func runtimeCheckInterval(for status: HyperRuntimeStatus, voiceOverEnabled: Bool = false) -> TimeInterval {
        // VoiceOver のオンオフは、警告をすぐ出し入れできるよう短く見る。
        if voiceOverEnabled { return 1.0 }
        switch status {
        case .waitingForPermission:
            return 1.0
        case .waitingForInput, .running:
            return 2.0
        case .stopped, .blocked, .restorationFailed:
            return 5.0
        }
    }

    private func reschedulePermissionTimerIfNeeded() {
        let desired = Self.runtimeCheckInterval(for: runtimeStatus, voiceOverEnabled: voiceOverEnabled)
        guard permissionTimer == nil || permissionTimerInterval != desired else { return }
        permissionTimer?.invalidate()
        permissionTimerInterval = desired
        operationalCheckTicks = 0
        let timer = Timer.scheduledTimer(withTimeInterval: desired, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkRuntime(fromTimer: true) }
        }
        timer.tolerance = desired * 0.2
        permissionTimer = timer
    }

    private func checkRuntime(fromTimer: Bool = false) {
        voiceOverEnabled = readVoiceOverStatus()
        if !voiceOverEnabled { voiceOverUsesOtherModifier = false }
        reschedulePermissionTimerIfNeeded()
        isAccessibilityTrusted = EventTapService.isAccessibilityTrusted()
        isSecureInputActive = IsSecureEventInputEnabled()
        if case .waitingForPermission = runtimeStatus, isAccessibilityTrusted {
            runtimeStatus = .stopped
        }
        guard runtimeStatus.isOperational else { return }
        if voiceOverEnabled && config.triggerMode.usesCapsLock && !voiceOverUsesOtherModifier {
            blockRuntime(Self.voiceOverWarning)
            AccessibilityNotification.Announcement(Self.voiceOverWarning).post()
            return
        }
        guard isAccessibilityTrusted, eventTapService.isListening else {
            blockRuntime("キー監視が終了しました。権限を確認してから、有効にし直してください。")
            return
        }
        if config.triggerMode.usesCapsLock, !activeKeyboardIDs.isEmpty {
            if fromTimer {
                operationalCheckTicks += 1
                guard operationalCheckTicks % 3 == 0 else { return }
            }
            probeCapsLockMapping(keyboardIDs: activeKeyboardIDs)
        }
    }

    /// 復元記録の読み込み・IOHID 列挙・IORegistry 走査はメインスレッド外で行う。
    /// 前回の確認が終わるまで次は始めない。結果は、その間に停止や再開がなければ反映する。
    private func probeCapsLockMapping(keyboardIDs: [UInt64]) {
        guard !mappingProbe.isRunning else { return }
        let epoch = runtimeEpoch
        let validator = hidutilService.makeMappingValidator()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await mappingProbe.run {
                do {
                    try validator.validate()
                    var conflicts: [CapsLockSystemConflict] = []
                    for keyboardID in keyboardIDs {
                        conflicts.append(contentsOf: try SystemModifierInspector.detectCapsLockConflicts(keyboardID: keyboardID))
                    }
                    return conflicts.isEmpty ? .healthy : .conflicts(conflicts)
                } catch {
                    return .failed(error.localizedDescription)
                }
            }
            guard epoch == runtimeEpoch, runtimeStatus.isOperational else { return }
            switch outcome {
            case .healthy:
                break
            case let .conflicts(conflicts):
                capsLockConflicts = conflicts
                blockRuntime("macOS の CapsLock 割り当てが変わったため、キー変換を停止しました。")
            case let .failed(message):
                blockRuntime(message)
            }
        }
    }

    private func blockRuntime(_ detail: String) {
        stop()
        verifiedSelectionThisSession = false
        if case .restorationFailed = runtimeStatus { return }
        runtimeStatus = .blocked(detail)
    }

    private func refreshLegacyWarning() {
        do {
            if try hidutilService.legacyMappingNeedsAttention() {
                setIssue(
                    id: "legacy-mapping",
                    title: "旧版の CapsLock → F18 が残っています",
                    detail: "元の割り当てを安全に特定できないため、その設定は変更していません。以前の設定ツールを確認してください。一時的な変換を解除するには、Mac を再起動してから再確認できます。"
                )
            } else {
                clearIssue("legacy-mapping")
            }
        } catch {
            setIssue(id: "legacy-mapping", title: "旧版の割り当てを確認できませんでした", detail: error.localizedDescription)
        }
    }

    private func wireCallbacks() {
        let initialFrontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        currentFrontmostBundleID = initialFrontmost
        eventTapService.updateFrontmostBundleIdentifier(initialFrontmost)
        syncEventTapConfig()
        companionSoundService.setEnabled(config.companionSoundEnabled)

        let soundService = companionSoundService
        eventTapService.onTriggerPressStarted = {
            soundService.playTriggerVoice()
        }

        eventTapService.onDecisionFeedback = { [weak self] holding, feedback in
            Task { @MainActor [weak self] in
                guard let self, self.runtimeStatus.isOperational else { return }
                self.isHoldingHyper = holding
                if let feedback {
                    self.recordFeedback(feedback)
                }
            }
        }

        eventTapService.onActivateApp = { [weak self] target, fromSlotOne, fromChatShortcut in
            Task { @MainActor [weak self] in
                await self?.activateApp(target, fromSlotOne: fromSlotOne, fromChatShortcut: fromChatShortcut)
            }
        }

        eventTapService.onSnapWindow = { [weak self] side in
            Task { @MainActor [weak self] in
                guard let self, self.runtimeStatus.isOperational else { return }
                let feedback = self.windowManager.snapFrontmostWindow(to: side)
                self.recordFeedback(feedback)
                if feedback.isSuccess {
                    self.clearIssue("window-placement")
                } else {
                    self.setIssue(id: "window-placement", title: feedback.summary, detail: feedback.detail)
                }
            }
        }
    }

    private func recordFeedback(_ feedback: HyperFeedbackEvent) {
        recentFeedbacks = Array(([feedback] + recentFeedbacks).prefix(6))
        if feedback.isEscTap, runtimeStatus == .waitingForInput, config.onboardingStep == .completed {
            isTriggerVerified = true
            verifiedSelectionThisSession = true
            runtimeStatus = .running
        }
        if voiceOverEnabled, feedback.heldTooLongMs != nil {
            AccessibilityNotification.Announcement("\(feedback.summary)。\(feedback.detail)").post()
        }
    }

    private func syncEventTapConfig() {
        var effectiveConfig = config
        if config.onboardingStep != .completed {
            effectiveConfig.starterEnabled = config.onboardingStep == .starter && isStarterTrialEnabled
            effectiveConfig.slot1App = starterTrialTarget
            effectiveConfig.chatShortcutEnabled = false
            effectiveConfig.panelShortcutEnabled = false
            effectiveConfig.windowSplitEnabled = false
            effectiveConfig.navigationEnabled = false
            effectiveConfig.passthroughUnassignedAsFourModifiers = false
        }
        eventTapService.updateConfig(effectiveConfig)
    }

    private func observeEscapeTest() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == KeyCodeCatalog.escape,
                  let receivedTag = event.cgEvent?.getIntegerValueField(.eventSourceUserData) else {
                return event
            }
            let verified = MainActor.assumeIsolated {
                guard let self, self.runtimeStatus == .waitingForInput, self.escapeTestTag == receivedTag else {
                    return false
                }
                self.isTriggerVerified = true
                self.verifiedSelectionThisSession = true
                self.runtimeStatus = .running
                if self.voiceOverEnabled { AccessibilityNotification.Announcement("Esc の反応を確認しました").post() }
                return true
            }
            return verified ? nil : event
        }
    }

    private func activateApp(_ target: AppTarget, fromSlotOne: Bool, fromChatShortcut: Bool = false) async {
        guard runtimeStatus.isOperational else { return }
        let isTest = fromSlotOne && config.onboardingStep == .starter && target == starterTrialTarget
        let attempt = UUID()

        if fromChatShortcut {
            var effectiveTarget = target
            if effectiveTarget == .cursor,
               !installedApps.contains(where: { $0.bundleIdentifier == AppTarget.cursor.bundleIdentifier }),
               installedApps.contains(where: { $0.bundleIdentifier == AppTarget.vsCode.bundleIdentifier }) {
                effectiveTarget = .vsCode
            }
            if await appDiscovery.activate(effectiveTarget) {
                clearIssue("app-activation")
                try? await Task.sleep(for: .milliseconds(160))
                guard runtimeStatus.isOperational else { return }
                if effectiveTarget.bundleIdentifier == AppTarget.vsCode.bundleIdentifier {
                    eventTapService.postShortcut(keyCode: KeyCodeCatalog.i, modifiers: [.command, .control])
                } else {
                    eventTapService.postShortcut(keyCode: KeyCodeCatalog.l, modifiers: .command)
                }
            } else if runtimeStatus.isOperational {
                setIssue(id: "app-activation", title: "アプリを開けませんでした", detail: "「\(effectiveTarget.name)」のインストール先を確認してください。チャット対象は設定で選び直せます。")
            }
            return
        }

        if isTest {
            guard isStarterTrialEnabled else { return }
            let frontmostID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            if starterJourney.phase == .awaitingReturn && frontmostID == target.bundleIdentifier {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                do {
                    _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
                    observeFrontmostApp(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
                } catch {
                    setIssue(id: "app-activation", title: "ガイドを前面にできませんでした", detail: "Command＋Tab で Hyper CapsLock に戻ってください。")
                }
                return
            }
            guard frontmostID == AppDiscoveryService.guideBundleID else { return }
            clearStarterTrial()
            guard starterJourney.begin(from: frontmostID, to: target.bundleIdentifier, guideID: AppDiscoveryService.guideBundleID) else { return }
            starterActivation = (target, attempt)
            starterTimeout = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self, self.starterActivation?.attempt == attempt else { return }
                self.clearStarterTrial()
                self.setIssue(id: "app-activation", title: "切り替えを確認できませんでした", detail: "「\(target.name)」が前面に来るか確認するか、別のアプリを選んでください。")
            }
        } else if !target.bundleIdentifier.isEmpty,
                  currentFrontmostBundleID == target.bundleIdentifier,
                  let prevID = previousFrontmostBundleID,
                  prevID != target.bundleIdentifier {
            // すでに前面にあるスロットをもう一度押したときは、直前に使っていたアプリへ往復トグルする。
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: prevID).first {
                if running.activate(options: []) {
                    clearIssue("app-activation")
                    return
                }
            } else if let prevURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: prevID) {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                if (try? await NSWorkspace.shared.openApplication(at: prevURL, configuration: configuration)) != nil {
                    clearIssue("app-activation")
                    return
                }
            }
        }

        if await appDiscovery.activate(target) {
            if isTest, starterActivation?.attempt == attempt {
                observeFrontmostApp(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
            } else if !isTest {
                clearIssue("app-activation")
            }
        } else if runtimeStatus.isOperational && (!isTest || starterActivation?.attempt == attempt) {
            if isTest { clearStarterTrial() }
            setIssue(id: "app-activation", title: "アプリを開けませんでした", detail: "「\(target.name)」のインストール先を確認してください。数字キーの対象は設定で選び直せます。")
        }
    }

    private func clearStarterTrial() {
        starterTimeout?.cancel()
        starterTimeout = nil
        starterActivation = nil
        starterJourney = StarterTrialJourney()
        clearIssue("app-activation")
    }

    private func observeFrontmostApp(_ bundleID: String?) {
        if let bundleID, !bundleID.isEmpty, bundleID != currentFrontmostBundleID {
            previousFrontmostBundleID = currentFrontmostBundleID
            currentFrontmostBundleID = bundleID
        }
        eventTapService.updateFrontmostBundleIdentifier(bundleID)
        guard starterActivation != nil else { return }
        starterJourney.observe(bundleID, guideID: AppDiscoveryService.guideBundleID)
        if starterJourney.phase == .awaitingReturn {
            starterTimeout?.cancel()
            starterTimeout = nil
        } else if starterJourney.phase == .completed {
            starterActivation = nil
            clearIssue("app-activation")
            if voiceOverEnabled { AccessibilityNotification.Announcement("アプリとの往復を確認しました").post() }
        }
    }

    private func scheduleWakeAutoResume() {
        guard shouldAutoResumeAfterSystemPause, runtimeStatus == .stopped else { return }
        wakeResumeTask?.cancel()
        wakeResumeTask = Task { @MainActor [weak self] in
            // Bluetooth / USB キーボードの再接続を待ちながら段階的に再試行する。
            for delayMs in WakeResumePolicy.retryDelaysMs {
                try? await Task.sleep(for: .milliseconds(delayMs))
                guard !Task.isCancelled, let self else { return }
                guard self.shouldAutoResumeAfterSystemPause else { return }
                self.refreshSetup()
                if WakeResumePolicy.canAttemptResume(
                    accessibilityTrusted: self.isAccessibilityTrusted,
                    startObstacle: self.startObstacle
                ) {
                    self.wakeResumeInProgress = true
                    self.start(reuseVerifiedSelection: true)
                    self.wakeResumeInProgress = false
                    if self.runtimeStatus.isOperational {
                        self.shouldAutoResumeAfterSystemPause = false
                        self.clearIssue(WakeResumePolicy.failureIssueID)
                        return
                    }
                }
            }
            guard !Task.isCancelled, let self else { return }
            self.shouldAutoResumeAfterSystemPause = false
            if !self.runtimeStatus.isOperational {
                self.setIssue(
                    id: WakeResumePolicy.failureIssueID,
                    title: WakeResumePolicy.failureTitle,
                    detail: WakeResumePolicy.failureDetail
                )
            }
        }
    }

    private func observeSystemLifecycle() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let bundleID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { self?.observeFrontmostApp(bundleID) }
        })

        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willSleepNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let reason: SystemPauseReason = name == NSWorkspace.willSleepNotification ? .sleep : .sessionInactive
                    if self.runtimeStatus.isOperational {
                        self.stop()
                        if self.runtimeStatus == .stopped {
                            self.systemPauseReason = reason
                            self.shouldAutoResumeAfterSystemPause = true
                        }
                    } else if self.systemPauseReason == .sessionInactive && reason == .sleep {
                        self.systemPauseReason = .sleep
                    }
                }
            })
        }

        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scheduleWakeAutoResume()
                }
            })
        }

        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            appObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isAppActive = (name == NSApplication.didBecomeActiveNotification)
                    if name == NSApplication.didBecomeActiveNotification {
                        self?.checkRuntime()
                    }
                }
            })
        }
    }

    private func setIssue(id: String, title: String, detail: String) {
        clearIssue(id)
        runtimeIssues.append(RuntimeIssue(id: id, title: title, detail: detail))
    }

    private func clearIssue(_ id: String) {
        runtimeIssues.removeAll { $0.id == id }
    }

    func refreshLoginItemStatus() {
        loginItemStatus = SMAppService.mainApp.status
        let enabled = loginItemStatus == .enabled
        if config.launchAtLogin != enabled { config.launchAtLogin = enabled }
    }

    func openLoginItemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func applyLaunchAtLogin(_ enabled: Bool) {
        defer { refreshLoginItemStatus() }
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            setIssue(id: "launch-at-login", title: "ログイン時の起動を変更できませんでした", detail: "ビルドした .app を開いてください。")
            return
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            clearIssue("launch-at-login")
        } catch {
            setIssue(id: "launch-at-login", title: "ログイン時の起動を変更できませんでした", detail: error.localizedDescription)
        }
    }

    func resetUnreadableConfig() {
        configLoadFailed = false
        var fresh = HyperConfig()
        if !installedApps.isEmpty {
            let defaults = appDiscovery.recommendedDefaults(from: installedApps)
            fresh.slot1App = defaults.slot1
            fresh.slot2App = defaults.slot2
            fresh.slot3App = defaults.slot3
            fresh.chatApp = Self.preferredChatApp(from: installedApps)
        }
        config = fresh
        saveConfig()
        refreshSetup()
    }

    private static func preferredChatApp(from installedApps: [AppTarget]) -> AppTarget {
        if installedApps.contains(where: { $0.bundleIdentifier == AppTarget.cursor.bundleIdentifier }) {
            return .cursor
        }
        if installedApps.contains(where: { $0.bundleIdentifier == AppTarget.vsCode.bundleIdentifier }) {
            return .vsCode
        }
        return .unassigned
    }

    var chatAppUnavailable: Bool {
        let id = config.chatApp.bundleIdentifier
        guard !id.isEmpty else { return true }
        if installedApps.contains(where: { $0.bundleIdentifier == id }) { return false }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) == nil
    }

    private func saveConfig() {
        guard !configLoadFailed else { return }
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: Self.configStorageKey)
        }
    }

    private enum StoredConfigLoad: Equatable {
        case missing
        case loaded(HyperConfig)
        case unreadable
    }

    private static func loadStoredConfig() -> StoredConfigLoad {
        guard let data = UserDefaults.standard.data(forKey: configStorageKey) else { return .missing }
        guard let decoded = try? JSONDecoder().decode(HyperConfig.self, from: data) else { return .unreadable }
        return .loaded(decoded)
    }

    private static func storedTapThreshold() -> Int? {
        guard let data = UserDefaults.standard.data(forKey: configStorageKey),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = object["tapThresholdMs"] as? NSNumber
        else { return nil }
        return value.intValue
    }
}
