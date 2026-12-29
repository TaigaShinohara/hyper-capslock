import Foundation

/// オンボーディングの進行段階。
public enum OnboardingStep: String, Codable, Sendable, CaseIterable {
    case permissions
    case testEsc
    case starter
    case completed
}

/// アプリ切り替えスロット（Hyper+1/2/3）の対象アプリ情報。
public struct AppTarget: Codable, Equatable, Hashable, Sendable {
    public static let unassigned = AppTarget(name: "アプリを選択", bundleIdentifier: "", path: "")
    public static let cursor = AppTarget(
        name: "Cursor", bundleIdentifier: KeyCodeCatalog.cursorBundleID, path: "/Applications/Cursor.app"
    )
    public static let vsCode = AppTarget(
        name: "Visual Studio Code",
        bundleIdentifier: KeyCodeCatalog.vsCodeBundleID,
        path: "/Applications/Visual Studio Code.app"
    )

    public var name: String
    public var bundleIdentifier: String
    public var path: String

    public init(name: String, bundleIdentifier: String, path: String) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.path = path
    }
}

/// 使い始めに利用者が選ぶキー。両方を使う設定は旧版の選択を引き継ぐ。
public enum HyperTriggerMode: String, Codable, CaseIterable, Sendable {
    case capsLock
    case eisuu
    case capsLockAndEisuu

    public var title: String {
        switch self {
        case .capsLock: "CapsLock"
        case .eisuu: "英数"
        case .capsLockAndEisuu: "CapsLock と英数"
        }
    }

    public var usesCapsLock: Bool { self != .eisuu }
    public var usesEisuu: Bool { self != .capsLock }
}

/// CapsLock の変換に使うキー。F18 は他の用途にそのまま使える。
public enum CapsLockReservedKey: String, Codable, CaseIterable, Sendable {
    case f19
    case f20

    public var title: String { rawValue.uppercased() }
    public var keyCode: Int { self == .f19 ? KeyCodeCatalog.f19 : KeyCodeCatalog.f20 }
    public var hidUsage: UInt64 { self == .f19 ? KeyCodeCatalog.hidF19 : KeyCodeCatalog.hidF20 }
}

/// Hyper CapsLock の設定モデル。
public struct HyperConfig: Codable, Equatable, Sendable {
    public static let tapThresholdRange = 120...1_000

    public static func clampedTapThreshold(_ value: Int) -> Int {
        min(max(value, tapThresholdRange.lowerBound), tapThresholdRange.upperBound)
    }

    public var hasHoldShortcuts: Bool {
        starterEnabled || chatShortcutEnabled || panelShortcutEnabled || windowSplitEnabled
            || navigationEnabled || passthroughUnassignedAsFourModifiers
    }
    public var isEnabled: Bool
    public var onboardingStep: OnboardingStep
    public var starterEnabled: Bool
    public var windowSplitEnabled: Bool
    public var navigationEnabled: Bool
    public var triggerMode: HyperTriggerMode
    public var capsLockReservedKey: CapsLockReservedKey
    public var chatShortcutEnabled: Bool
    public var panelShortcutEnabled: Bool
    public var passthroughUnassignedAsFourModifiers: Bool
    public var tapThresholdMs: Int
    public var launchAtLogin: Bool
    public var autoResumeOnLaunch: Bool
    public var companionSoundEnabled: Bool
    /// `nil` のときは接続中の対象キーボードすべてに自動適用する。
    public var preferredKeyboardName: String?

    public var chatApp: AppTarget
    public var slot1App: AppTarget
    public var slot2App: AppTarget
    public var slot3App: AppTarget
    public var slot4App: AppTarget
    public var slot5App: AppTarget

    public init(
        isEnabled: Bool = false,
        onboardingStep: OnboardingStep = .permissions,
        starterEnabled: Bool = false,
        windowSplitEnabled: Bool = false,
        navigationEnabled: Bool = false,
        triggerMode: HyperTriggerMode = .capsLock,
        capsLockReservedKey: CapsLockReservedKey = .f20,
        chatShortcutEnabled: Bool = false,
        panelShortcutEnabled: Bool = false,
        passthroughUnassignedAsFourModifiers: Bool = false,
        tapThresholdMs: Int = 250,
        launchAtLogin: Bool = false,
        autoResumeOnLaunch: Bool = true,
        companionSoundEnabled: Bool = false,
        preferredKeyboardName: String? = nil,
        chatApp: AppTarget = .cursor,
        slot1App: AppTarget = .cursor,
        slot2App: AppTarget = AppTarget(
            name: "Google Chrome",
            bundleIdentifier: "com.google.Chrome",
            path: "/Applications/Google Chrome.app"
        ),
        slot3App: AppTarget = AppTarget(
            name: "Terminal",
            bundleIdentifier: "com.apple.Terminal",
            path: "/System/Applications/Utilities/Terminal.app"
        ),
        slot4App: AppTarget = .unassigned,
        slot5App: AppTarget = .unassigned
    ) {
        self.isEnabled = isEnabled
        self.onboardingStep = onboardingStep
        self.starterEnabled = starterEnabled
        self.windowSplitEnabled = windowSplitEnabled
        self.navigationEnabled = navigationEnabled
        self.triggerMode = triggerMode
        self.capsLockReservedKey = capsLockReservedKey
        self.chatShortcutEnabled = chatShortcutEnabled
        self.panelShortcutEnabled = panelShortcutEnabled
        self.passthroughUnassignedAsFourModifiers = passthroughUnassignedAsFourModifiers
        self.tapThresholdMs = Self.clampedTapThreshold(tapThresholdMs)
        self.launchAtLogin = launchAtLogin
        self.autoResumeOnLaunch = autoResumeOnLaunch
        self.companionSoundEnabled = companionSoundEnabled
        self.preferredKeyboardName = preferredKeyboardName
        self.chatApp = chatApp
        self.slot1App = slot1App
        self.slot2App = slot2App
        self.slot3App = slot3App
        self.slot4App = slot4App
        self.slot5App = slot5App
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case jisEisuuEnabled
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let savedTrigger = try values.decodeIfPresent(HyperTriggerMode.self, forKey: .triggerMode)
        let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
        let legacyUsesEisuu = try legacy.decodeIfPresent(Bool.self, forKey: .jisEisuuEnabled) ?? false
        let savedStep = try values.decodeIfPresent(OnboardingStep.self, forKey: .onboardingStep)
        let defaults = HyperConfig()
        let starterPreference = try values.decodeIfPresent(Bool.self, forKey: .starterEnabled) ?? defaults.starterEnabled
        // 旧版では試用画面に入るだけで保存されていたため、未完了の試用は引き継がない。
        // 現行形式（triggerMode あり）では、途中で終了しても同じ段階から再開する。
        let savedStarter = savedTrigger == nil && savedStep != .completed ? false : starterPreference
        let restoredStep: OnboardingStep
        if savedStep == .completed {
            restoredStep = .completed
        } else if savedTrigger != nil, let savedStep {
            restoredStep = savedStep
        } else {
            restoredStep = .permissions
        }
        self.init(
            isEnabled: false,
            onboardingStep: restoredStep,
            starterEnabled: savedStarter,
            windowSplitEnabled: try values.decodeIfPresent(Bool.self, forKey: .windowSplitEnabled) ?? defaults.windowSplitEnabled,
            navigationEnabled: try values.decodeIfPresent(Bool.self, forKey: .navigationEnabled) ?? defaults.navigationEnabled,
            triggerMode: savedTrigger ?? (legacyUsesEisuu ? .capsLockAndEisuu : .capsLock),
            capsLockReservedKey: try values.decodeIfPresent(CapsLockReservedKey.self, forKey: .capsLockReservedKey) ?? defaults.capsLockReservedKey,
            chatShortcutEnabled: try values.decodeIfPresent(Bool.self, forKey: .chatShortcutEnabled) ?? savedStarter,
            panelShortcutEnabled: try values.decodeIfPresent(Bool.self, forKey: .panelShortcutEnabled) ?? savedStarter,
            passthroughUnassignedAsFourModifiers: try values.decodeIfPresent(
                Bool.self, forKey: .passthroughUnassignedAsFourModifiers
            ) ?? defaults.passthroughUnassignedAsFourModifiers,
            tapThresholdMs: Self.clampedTapThreshold(
                try values.decodeIfPresent(Int.self, forKey: .tapThresholdMs) ?? defaults.tapThresholdMs
            ),
            launchAtLogin: try values.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? defaults.launchAtLogin,
            autoResumeOnLaunch: try values.decodeIfPresent(Bool.self, forKey: .autoResumeOnLaunch) ?? defaults.autoResumeOnLaunch,
            companionSoundEnabled: try values.decodeIfPresent(
                Bool.self, forKey: .companionSoundEnabled
            ) ?? defaults.companionSoundEnabled,
            preferredKeyboardName: try values.decodeIfPresent(String.self, forKey: .preferredKeyboardName),
            chatApp: try values.decodeIfPresent(AppTarget.self, forKey: .chatApp) ?? defaults.chatApp,
            slot1App: try values.decodeIfPresent(AppTarget.self, forKey: .slot1App) ?? defaults.slot1App,
            slot2App: try values.decodeIfPresent(AppTarget.self, forKey: .slot2App) ?? defaults.slot2App,
            slot3App: try values.decodeIfPresent(AppTarget.self, forKey: .slot3App) ?? defaults.slot3App,
            slot4App: try values.decodeIfPresent(AppTarget.self, forKey: .slot4App) ?? defaults.slot4App,
            slot5App: try values.decodeIfPresent(AppTarget.self, forKey: .slot5App) ?? defaults.slot5App
        )
    }

    public func appTarget(forSlot slot: Int) -> AppTarget {
        switch slot {
        case 1: return slot1App
        case 2: return slot2App
        case 3: return slot3App
        case 4: return slot4App
        case 5: return slot5App
        default: return slot1App
        }
    }
}
