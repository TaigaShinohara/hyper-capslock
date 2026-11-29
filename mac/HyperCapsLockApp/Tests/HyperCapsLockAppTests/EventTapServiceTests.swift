import CoreGraphics
import HyperCapsLockCore
import Testing
@testable import HyperCapsLockApp

@Test(arguments: [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput])
func interruptionReleasesHyperWithoutAKeyUp(_ reason: CGEventType) throws {
    let service = EventTapService()
    service.updateConfig(HyperConfig(isEnabled: true))
    let trigger = try #require(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(KeyCodeCatalog.f20), keyDown: true))
    let letter = try #require(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(KeyCodeCatalog.a), keyDown: true))
    #expect(service.handleCGEvent(type: .keyDown, event: trigger) == nil)
    _ = service.handleCGEvent(type: reason, event: trigger)
    #expect(service.handleCGEvent(type: .keyDown, event: letter) != nil)
}
