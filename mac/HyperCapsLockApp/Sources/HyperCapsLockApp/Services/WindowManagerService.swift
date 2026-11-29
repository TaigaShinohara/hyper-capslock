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

        let screens = NSScreen.screens
        guard let primaryScreen = screens.first else { return failure("画面を取得できませんでした。") }
        let primaryHeight = primaryScreen.frame.height

        let currentFrame = readAXFrame(of: windowElement)
        let targetScreen: NSScreen
        if let currentFrame,
           let index = WindowFrameCalculator.bestMatchingScreenIndex(
               forAXWindowFrame: currentFrame,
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
        guard applyAXFrame(targetAXFrame, to: windowElement) else {
            return failure("ウィンドウの位置またはサイズを変更できませんでした。")
        }
        guard let frame = readAXFrame(of: windowElement),
              abs(frame.minX - targetAXFrame.minX) <= 1, abs(frame.minY - targetAXFrame.minY) <= 1,
              abs(frame.width - targetAXFrame.width) <= 1, abs(frame.height - targetAXFrame.height) <= 1 else {
            return failure("指定した位置とサイズを確認できませんでした。")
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

    private func applyAXFrame(_ rect: CGRect, to windowElement: AXUIElement) -> Bool {
        var origin = rect.origin
        var size = rect.size
        guard let position = AXValueCreate(.cgPoint, &origin),
              let dimensions = AXValueCreate(.cgSize, &size) else { return false }
        let positionKey = kAXPositionAttribute as CFString
        guard AXUIElementSetAttributeValue(windowElement, positionKey, position) == .success,
              AXUIElementSetAttributeValue(windowElement, kAXSizeAttribute as CFString, dimensions) == .success else {
            return false
        }
        return AXUIElementSetAttributeValue(windowElement, positionKey, position) == .success
    }
}
