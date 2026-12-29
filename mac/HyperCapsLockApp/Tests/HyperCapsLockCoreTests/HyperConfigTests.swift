import Foundation
import Testing
@testable import HyperCapsLockCore

@Suite("HyperConfig Tests")
struct HyperConfigTests {
    @Test("初回は音を選択するまで無音")
    func defaultCompanionSoundIsOff() {
        let config = HyperConfig()
        #expect(!config.companionSoundEnabled)
        #expect(config.tapThresholdMs == 250)
        #expect(config.autoResumeOnLaunch == true)
        #expect(config.preferredKeyboardName == nil)
        #expect(config.chatApp == .cursor)
        #expect(config.slot4App == .unassigned)
        #expect(config.slot5App == .unassigned)
    }

    @Test("companionSoundEnabledを含まない旧JSONをデコードしてもデフォルトOFFで復元される")
    func decodesLegacyJsonWithoutCompanionSoundKey() throws {
        let legacyJSON = """
        {
          "isEnabled": true,
          "onboardingStep": "completed",
          "starterEnabled": true,
          "windowSplitEnabled": false,
          "navigationEnabled": false,
          "jisEisuuEnabled": false,
          "passthroughUnassignedAsFourModifiers": false,
          "tapThresholdMs": 200,
          "launchAtLogin": false
        }
        """

        let decoded = try JSONDecoder().decode(HyperConfig.self, from: Data(legacyJSON.utf8))
        #expect(!decoded.isEnabled)
        #expect(decoded.onboardingStep == .completed)
        #expect(decoded.starterEnabled)
        #expect(!decoded.companionSoundEnabled)
        #expect(decoded.autoResumeOnLaunch == true)
        #expect(decoded.preferredKeyboardName == nil)
        #expect(decoded.chatApp == .cursor)
    }

    @Test("相棒ボイスや新設定項目を保存・復元できる")
    func roundTripsExtendedConfig() throws {
        var config = HyperConfig()
        config.companionSoundEnabled = false
        config.triggerMode = .eisuu
        config.autoResumeOnLaunch = false
        config.preferredKeyboardName = "Apple Internal Keyboard"
        config.chatApp = .vsCode
        config.slot4App = .vsCode

        let encoded = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(HyperConfig.self, from: encoded)
        #expect(!decoded.companionSoundEnabled)
        #expect(decoded.triggerMode == .eisuu)
        #expect(!decoded.autoResumeOnLaunch)
        #expect(decoded.preferredKeyboardName == "Apple Internal Keyboard")
        #expect(decoded.chatApp == .vsCode)
        #expect(decoded.slot4App == .vsCode)
    }

    @Test("範囲外の短押し上限は読み込み時に 120〜1000 ミリ秒へ収める")
    func clampsOutOfRangeTapThreshold() throws {
        let tooSmall = try JSONDecoder().decode(
            HyperConfig.self,
            from: Data(#"{"tapThresholdMs":5,"onboardingStep":"completed","triggerMode":"capsLock"}"#.utf8)
        )
        let tooLarge = try JSONDecoder().decode(
            HyperConfig.self,
            from: Data(#"{"tapThresholdMs":5000,"onboardingStep":"completed","triggerMode":"capsLock"}"#.utf8)
        )
        #expect(tooSmall.tapThresholdMs == 120)
        #expect(tooLarge.tapThresholdMs == 1000)
        #expect(HyperConfig(tapThresholdMs: 250).tapThresholdMs == 250)
    }

    @Test("現行形式なら途中の案内段階を再開し、旧形式の未完了は最初に戻す")
    func restoresInProgressOnboardingOnlyForCurrentSchema() throws {
        let current = try JSONDecoder().decode(
            HyperConfig.self,
            from: Data(#"{"onboardingStep":"testEsc","triggerMode":"eisuu"}"#.utf8)
        )
        let legacy = try JSONDecoder().decode(
            HyperConfig.self,
            from: Data(#"{"onboardingStep":"testEsc"}"#.utf8)
        )
        #expect(current.onboardingStep == .testEsc)
        #expect(current.triggerMode == .eisuu)
        #expect(legacy.onboardingStep == .permissions)
    }
}
