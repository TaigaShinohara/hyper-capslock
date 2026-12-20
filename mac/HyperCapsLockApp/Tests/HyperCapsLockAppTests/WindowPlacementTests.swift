import CoreGraphics
import Testing
@testable import HyperCapsLockApp

@Suite @MainActor
struct WindowPlacementTests {
    let original = CGRect(x: 170, y: 40, width: 800, height: 520)
    let target = CGRect(x: 0, y: 24, width: 600, height: 760)

    @Test(arguments: [false, true])
    func rejectedOrClampedSizeRestoresOriginal(_ clamp: Bool) {
        var frame = original
        let failure = WindowManagerService.placeWindow(
            original: original, target: target, read: { frame },
            setPosition: { frame.origin = $0; return true },
            setSize: { proposed in
                guard clamp else { return false }
                frame.size = CGSize(width: max(proposed.width, 700), height: proposed.height)
                return true
            }
        )
        #expect(failure?.contains("元の位置とサイズを確認") == true)
        #expect(frame == original)
    }

    @Test func reportsActualFrameWhenRestoreFails() {
        var frame = original
        let failure = WindowManagerService.placeWindow(
            original: original, target: target, read: { frame },
            setPosition: { point in
                guard point != original.origin else { return false }
                frame.origin = point
                return true
            },
            setSize: { _ in false }
        )
        #expect(failure?.contains("現在の位置 (0, 24)、サイズ 800 × 520") == true)
    }

    @Test func verifiesSuccessfulPlacement() {
        var frame = original
        let failure = WindowManagerService.placeWindow(
            original: original, target: target, read: { frame },
            setPosition: { frame.origin = $0; return true },
            setSize: { frame.size = $0; return true }
        )
        #expect(failure == nil)
        #expect(frame == target)
    }

    @Test func acceptsCharacterGridTerminalRounding() {
        var frame = original
        let failure = WindowManagerService.placeWindow(
            original: original, target: target, read: { frame },
            setPosition: { frame.origin = $0; return true },
            setSize: { proposed in
                // Terminal.app / iTerm2 / Ghostty のように文字セル単位で数px小さく丸められる挙動を模倣
                frame.size = CGSize(width: proposed.width - 8, height: proposed.height - 14)
                return true
            }
        )
        #expect(failure == nil)
        #expect(frame.origin == target.origin)
        #expect(frame.size == CGSize(width: target.width - 8, height: target.height - 14))
    }
}
