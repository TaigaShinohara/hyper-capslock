import Foundation
import HyperCapsLockCore
import IOKit

/// IOKit Registry から現在接続されているキーボードの修飾キー変更設定を読み取るサービス（入力監視権限不要）。
enum SystemModifierInspector {
    static func detectCapsLockConflicts(keyboardID: UInt64) throws -> [CapsLockSystemConflict] {
        let snapshots = try readActiveKeyboardModifierSnapshots(keyboardID: keyboardID)
        return ModifierConflictDetector.detectConflicts(in: snapshots)
    }

    private struct InspectionUnavailable: LocalizedError {
        var errorDescription: String? { "選んだキーボードの macOS 修飾キー設定を確認できませんでした。再接続して再確認してください。" }
    }

    private static func readActiveKeyboardModifierSnapshots(keyboardID: UInt64) throws -> [KeyboardModifierDeviceSnapshot] {
        guard let matching = IORegistryEntryIDMatching(keyboardID) else {
            throw InspectionUnavailable()
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { throw InspectionUnavailable() }
        defer { IOObjectRelease(service) }
        guard IOObjectConformsTo(service, "IOHIDEventService") != 0 else {
            throw InspectionUnavailable()
        }

        guard let rawProperties = IORegistryEntryCreateCFProperty(
            service,
            "HIDEventServiceProperties" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else { return [] }
        guard let properties = rawProperties as? [String: Any] else { throw InspectionUnavailable() }
        guard let rawMapping = properties["HIDKeyboardModifierMappingPairs"] else { return [] }
        guard let rawPairs = rawMapping as? [[String: Any]] else { throw InspectionUnavailable() }

        var entries: [HidKeyMappingEntry] = []
        entries.reserveCapacity(rawPairs.count)
        for pair in rawPairs {
            guard
                let srcNum = pair["HIDKeyboardModifierMappingSrc"] as? NSNumber,
                let dstNum = pair["HIDKeyboardModifierMappingDst"] as? NSNumber
            else {
                throw InspectionUnavailable()
            }
            entries.append(HidKeyMappingEntry(src: srcNum.uint64Value, dst: dstNum.uint64Value))
        }

        guard !entries.isEmpty else { return [] }

        let productName = IORegistryEntrySearchCFProperty(
            service,
            kIOServicePlane,
            "Product" as CFString,
            kCFAllocatorDefault,
            IOOptionBits(kIORegistryIterateParents | kIORegistryIterateRecursively)
        ) as? String ?? "キーボード"

        return [KeyboardModifierDeviceSnapshot(deviceName: productName, mappings: entries)]
    }
}
