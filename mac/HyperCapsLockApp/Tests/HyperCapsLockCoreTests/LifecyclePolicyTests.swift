import Testing
@testable import HyperCapsLockCore

@Suite("起動と復帰の判断")
struct LifecyclePolicyTests {
    @Test("自分以外の起動があれば譲る")
    func yieldsWhenAnotherInstanceExists() {
        #expect(SingleInstancePolicy.shouldYield(otherProcessIDs: [10, 20], currentProcessID: 20))
        #expect(SingleInstancePolicy.existingProcessID(otherProcessIDs: [10, 20], currentProcessID: 20) == 10)
    }

    @Test("自分だけなら起動を続ける")
    func continuesWhenAlone() {
        #expect(!SingleInstancePolicy.shouldYield(otherProcessIDs: [20], currentProcessID: 20))
        #expect(!SingleInstancePolicy.shouldYield(otherProcessIDs: [], currentProcessID: 20))
    }

    @Test("許可があり障害がなければ復帰を試す")
    func resumesOnlyWhenReady() {
        #expect(WakeResumePolicy.canAttemptResume(accessibilityTrusted: true, startObstacle: nil))
        #expect(!WakeResumePolicy.canAttemptResume(accessibilityTrusted: false, startObstacle: nil))
        #expect(!WakeResumePolicy.canAttemptResume(accessibilityTrusted: true, startObstacle: "キーボードが見つかりません。"))
        #expect(WakeResumePolicy.retryDelaysMs == [400, 1000, 1500, 2500, 3000])
    }
}
