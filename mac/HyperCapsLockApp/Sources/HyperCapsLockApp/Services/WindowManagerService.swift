import AppKit
import ApplicationServices
import Foundation
import HyperCapsLockCore

/// Accessibility API を用いて最前面ウィンドウを左半分・右半分へ配置するサービス。
@MainActor
final class WindowManagerService {
    func snapFrontmostWindow(to side: WindowSnapSide) -> HyperFeedbackEvent {
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return failure("対象ウィンドウを取得できませんでした。") }
        let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)

        guard let windowElement = focusedWindow(of: appElement) else { return failure("対象ウィンドウを取得できませんでした。") }

        return snapWindow(windowElement, to: side)
    }

    func snapWindow(_ windowElement: AXUIElement, to side: WindowSnapSide) -> HyperFeedbackEvent {
        let screens = NSScreen.screens
        guard let primaryScreen = screens.first else { return failure("画面を取得できませんでした。") }
        let primaryHeight = primaryScreen.frame.height

        guard let original = readAXFrame(of: windowElement) else {
            return failure("元の位置とサイズを確認できないため、配置を開始できません。")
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
        let label = side == .leftHalf ? "左半分" : "右半分"
        return HyperFeedbackEvent(summary: "ウィンドウを" + label + "に配置しました", detail: "位置・サイズを確認済み")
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

    /// Some applications accept an AX write but clamp the resulting frame to their minimum size.
    static func placeWindow(
        original: CGRect, target: CGRect, read: () -> CGRect?,
        setPosition: (CGPoint) -> Bool, setSize: (CGSize) -> Bool
    ) -> String? {
        func matches(_ frame: CGRect?, _ expected: CGRect) -> Bool {
            guard let frame else { return false }
            return abs(frame.minX - expected.minX) <= 1 && abs(frame.minY - expected.minY) <= 1
                && abs(frame.width - expected.width) <= 1 && abs(frame.height - expected.height) <= 1
        }

        if matches(original, target) { return nil }
        // Set the size on the target display. Resizing can move the origin.
        let positioned = target.origin == original.origin || setPosition(target.origin)
        let resized = positioned && (target.size == original.size || setSize(target.size))
        if resized {
            if !matches(read(), target) { _ = setPosition(target.origin) }
            if matches(read(), target) { return nil }
        }

        if !matches(read(), original) {
            // Try both dimensions even when the app rejects one of the restore writes.
            _ = setPosition(original.origin)
            _ = setSize(original.size)
            _ = setPosition(original.origin)
        }
        let actual = read()
        if matches(actual, original) {
            return "このウィンドウは分割できません。元の位置とサイズを確認しました。"
        }
        if let actual {
            return String(format: "元の配置に戻せませんでした。現在の位置 (%.0f, %.0f)、サイズ %.0f × %.0f。",
                          actual.minX, actual.minY, actual.width, actual.height)
        }
        return "元の配置への復元を確認できませんでした。対象ウィンドウの位置とサイズを確認してください。"
    }
}
