import AppKit
import ApplicationServices
import Foundation
import HyperCapsLockCore

/// Accessibility API を用いて最前面ウィンドウを左半分・右半分・最大化・復元へ配置するサービス。
@MainActor
final class WindowManagerService {
    /// アプリ単位で分割・最大化前のフレームを記憶し、Hyper+Z で元に戻せるようにする。
    private var preSnapFrames: [pid_t: CGRect] = [:]

    func snapFrontmostWindow(to side: WindowSnapSide) -> HyperFeedbackEvent {
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return failure("対象ウィンドウを取得できませんでした。") }
        let pid = frontApp.processIdentifier
        let appElement = AXUIElementCreateApplication(pid)

        guard let windowElement = focusedWindow(of: appElement) else { return failure("対象ウィンドウを取得できませんでした。") }

        return snapWindow(windowElement, pid: pid, to: side)
    }

    func snapWindow(_ windowElement: AXUIElement, pid: pid_t = 0, to side: WindowSnapSide) -> HyperFeedbackEvent {
        let screens = NSScreen.screens
        guard let primaryScreen = screens.first else { return failure("画面を取得できませんでした。") }
        let primaryHeight = primaryScreen.frame.height

        guard let original = readAXFrame(of: windowElement) else {
            return failure("元の位置とサイズを確認できないため、配置を開始できません。")
        }

        if side == .restore {
            guard let savedFrame = preSnapFrames[pid] else {
                return failure("このウィンドウの元の配置は記録されていません。")
            }
            if let issue = Self.placeWindow(
                original: original, target: savedFrame, read: { self.readAXFrame(of: windowElement) },
                setPosition: { point in
                    var value = point
                    return self.setAttribute(kAXPositionAttribute, of: windowElement, value: AXValueCreate(.cgPoint, &value))
                },
                setSize: { size in
                    var value = size
                    return self.setAttribute(kAXSizeAttribute, of: windowElement, value: AXValueCreate(.cgSize, &value))
                }
            ) {
                return failure(issue)
            }
            preSnapFrames.removeValue(forKey: pid)
            return HyperFeedbackEvent(summary: "ウィンドウを元の位置・サイズに戻しました", detail: "位置・サイズを確認済み")
        }

        let targetScreen: NSScreen
        if let index = WindowFrameCalculator.bestMatchingScreenIndex(
               forAXWindowFrame: original,
               screenFramesCocoa: screens.map(\.frame),
               primaryScreenHeight: primaryHeight
           )
        {
            targetScreen = screens[index]
        } else {
            targetScreen = NSScreen.main ?? primaryScreen
        }

        let targetAXFrame = WindowFrameCalculator.axFrame(
            for: targetScreen.visibleFrame,
            primaryScreenHeight: primaryHeight,
            side: side
        )
        if pid != 0 && preSnapFrames[pid] == nil {
            preSnapFrames[pid] = original
        }
        if let issue = Self.placeWindow(
            original: original, target: targetAXFrame, read: { self.readAXFrame(of: windowElement) },
            setPosition: { point in
                var value = point
                return self.setAttribute(kAXPositionAttribute, of: windowElement, value: AXValueCreate(.cgPoint, &value))
            },
            setSize: { size in
                var value = size
                return self.setAttribute(kAXSizeAttribute, of: windowElement, value: AXValueCreate(.cgSize, &value))
            }
        ) {
            return failure(issue)
        }
        let label: String
        switch side {
        case .leftHalf: label = "左半分に配置しました"
        case .rightHalf: label = "右半分に配置しました"
        case .maximize: label = "最大化しました"
        case .restore: label = "元に戻しました"
        }
        return HyperFeedbackEvent(summary: "ウィンドウを" + label, detail: "位置・サイズを確認済み")
    }

    private func focusedWindow(of appElement: AXUIElement) -> AXUIElement? {
        var focusedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedRef) == .success,
           let ref = focusedRef,
           CFGetTypeID(ref) == AXUIElementGetTypeID()
        {
            return (ref as! AXUIElement)
        }

        var mainRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXMainWindowAttribute as CFString, &mainRef) == .success,
           let ref = mainRef,
           CFGetTypeID(ref) == AXUIElementGetTypeID()
        {
            return (ref as! AXUIElement)
        }

        return nil
    }

    private func readAXFrame(of windowElement: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(windowElement, kAXPositionAttribute as CFString, &posRef) == .success,
            AXUIElementCopyAttributeValue(windowElement, kAXSizeAttribute as CFString, &sizeRef) == .success,
            let posValue = posRef,
            let sizeValue = sizeRef,
            CFGetTypeID(posValue) == AXValueGetTypeID(),
            CFGetTypeID(sizeValue) == AXValueGetTypeID()
        else {
            return nil
        }

        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posValue as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private func failure(_ detail: String) -> HyperFeedbackEvent {
        HyperFeedbackEvent(summary: "ウィンドウ配置を確認できません", detail: detail, isSuccess: false)
    }

    private func setAttribute(_ name: String, of window: AXUIElement, value: AXValue?) -> Bool {
        guard let value else { return false }
        return AXUIElementSetAttributeValue(window, name as CFString, value) == .success
    }

    /// Some applications accept an AX write but clamp the resulting frame to their minimum size
    /// or snap to character-cell increments (e.g. Terminal.app, iTerm2, Ghostty).
    static func placeWindow(
        original: CGRect, target: CGRect, read: () -> CGRect?,
        setPosition: (CGPoint) -> Bool, setSize: (CGSize) -> Bool
    ) -> String? {
        func matchesExact(_ frame: CGRect?, _ expected: CGRect) -> Bool {
            guard let frame else { return false }
            return abs(frame.minX - expected.minX) <= 1 && abs(frame.minY - expected.minY) <= 1
                && abs(frame.width - expected.width) <= 1 && abs(frame.height - expected.height) <= 1
        }

        /// ターミナル等の文字グリッド単位で少し小さく丸められるウィンドウ（最大32pt縮小まで）を許容し、
        /// 最小幅クランプ等によるはみ出し（+2pt超）は引き続き失敗としてロールバックする。
        func matchesTarget(_ frame: CGRect?, _ expected: CGRect) -> Bool {
            guard let frame else { return false }
            let gridSlack: CGFloat = 32
            let overflowTolerance: CGFloat = 2
            let originOK = abs(frame.minX - expected.minX) <= overflowTolerance
                && abs(frame.minY - expected.minY) <= overflowTolerance
            let widthDelta = frame.width - expected.width
            let heightDelta = frame.height - expected.height
            let sizeOK = widthDelta >= -gridSlack && widthDelta <= overflowTolerance
                && heightDelta >= -gridSlack && heightDelta <= overflowTolerance
            return originOK && sizeOK
        }

        if matchesTarget(original, target) { return nil }
        // Set the size on the target display. Resizing can move the origin.
        let positioned = target.origin == original.origin || setPosition(target.origin)
        let resized = positioned && (target.size == original.size || setSize(target.size))
        if resized {
            if !matchesTarget(read(), target) { _ = setPosition(target.origin) }
            if matchesTarget(read(), target) { return nil }
        }

        if !matchesExact(read(), original) {
            // Try both dimensions even when the app rejects one of the restore writes.
            _ = setPosition(original.origin)
            _ = setSize(original.size)
            _ = setPosition(original.origin)
        }
        let actual = read()
        if matchesExact(actual, original) {
            return "このウィンドウは分割できません。元の位置とサイズを確認しました。"
        }
        if let actual {
            return String(format: "元の配置に戻せませんでした。現在の位置 (%.0f, %.0f)、サイズ %.0f × %.0f。",
                          actual.minX, actual.minY, actual.width, actual.height)
        }
        return "元の配置への復元を確認できませんでした。対象ウィンドウの位置とサイズを確認してください。"
    }
}
