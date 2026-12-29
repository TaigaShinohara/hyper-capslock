import Darwin
import Foundation

public struct HidKeyMappingEntry: Codable, Equatable, Sendable {
    public let src: UInt64
    public let dst: UInt64

    enum CodingKeys: String, CodingKey {
        case src = "HIDKeyboardModifierMappingSrc"
        case dst = "HIDKeyboardModifierMappingDst"
    }

    public init(src: UInt64, dst: UInt64) {
        self.src = src
        self.dst = dst
    }

    public func uses(_ usage: UInt64) -> Bool {
        src == usage || dst == usage
    }
}

public struct HidKeyboardSnapshot {
    public let id: UInt64
    public let mappings: [HidKeyMappingEntry]

    public init(id: UInt64, mappings: [HidKeyMappingEntry]) throws {
        guard Set(mappings.map(\.src)).count == mappings.count else {
            throw HidMappingError.unreadableMappings
        }
        self.id = id
        self.mappings = mappings.sorted { $0.src < $1.src }
    }
}

public protocol HidMappingStore {
    func snapshots() throws -> [HidKeyboardSnapshot]
    /// A nil result means the service is no longer listed. An unreadable mapping throws.
    func snapshot(for id: UInt64) throws -> HidKeyboardSnapshot?
    func setMappings(_ entries: [HidKeyMappingEntry], for id: UInt64) throws
}

public struct HidDeviceMappingRecord: Codable, Equatable, Sendable {
    public let serviceID: UInt64
    public let ownedEntry: HidKeyMappingEntry
    public let before: [HidKeyMappingEntry]
}

public struct HidMappingJournal: Codable {
    public fileprivate(set) var writeConfirmed = false
    fileprivate let bootSession: UUID
    fileprivate let serviceID: UInt64
    fileprivate let ownedEntry: HidKeyMappingEntry
    fileprivate let before: [HidKeyMappingEntry]
    fileprivate let additionalRecords: [HidDeviceMappingRecord]?

    fileprivate var allRecords: [HidDeviceMappingRecord] {
        [HidDeviceMappingRecord(serviceID: serviceID, ownedEntry: ownedEntry, before: before)]
            + (additionalRecords ?? [])
    }
}

public protocol HidMappingJournalStore {
    /// The returned descriptor holds the exclusive lock until its last reference is released.
    func acquireOwnership() throws -> FileHandle?
    func load() throws -> HidMappingJournal?
    func save(_ journal: HidMappingJournal) throws
    func clear() throws
}

public enum HidMappingOwnership {
    public static func acquire(at url: URL) throws -> FileHandle? {
        let fd = open(url.path, O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_RDWR, 0o600)
        guard fd >= 0 else { throw HidMappingError.journalUnavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            if errno == EWOULDBLOCK { return nil }
            throw HidMappingError.journalUnavailable
        }
        return handle
    }
}

public enum HidRecoveryOutcome: Equatable, Sendable {
    case nothingPending
    case restored
    case ownedByAnotherProcess
}

public enum HidMappingError: Error, LocalizedError, Equatable {
    case keyboardUnavailable
    case unreadableMappings
    case capsLockAssigned
    case reservedKeyAssigned
    case unsupportedReservedKey
    case bootSessionUnavailable
    case journalUnavailable
    case mappingInUse
    case restorationPending
    case mappingChanged
    case writeUnverified

    public var errorDescription: String? {
        switch self {
        case .keyboardUnavailable:
            "選択したキーボードを確認できません。接続を確認してください。"
        case .unreadableMappings:
            "キーボードの割り当てを読み取れませんでした。"
        case .capsLockAssigned:
            "選択したキーボードで CapsLock に関わる割り当てがすでに使われています。"
        case .reservedKeyAssigned:
            "予約するファンクションキーは、接続中のキーボードですでに割り当てに使われています。"
        case .unsupportedReservedKey:
            "予約キーには F19 または F20 を選択してください。"
        case .bootSessionUnavailable:
            "現在の起動セッションを確認できませんでした。"
        case .journalUnavailable:
            "割り当ての復元記録を確認できませんでした。"
        case .mappingInUse:
            "別の Hyper CapsLock がキー変換中です。そちらを一時停止してから再試行してください。"
        case .restorationPending:
            "前回の割り当ての状態を確認できません。復元を再試行するか、Mac を再起動してください。"
        case .mappingChanged:
            "キーボードの割り当てが変更されたため停止しました。"
        case .writeUnverified:
            "キーボードの割り当てへの変更を確認できませんでした。"
        }
    }
}

/// Per-service read/modify/write with a journal saved before requesting a change.
///
/// `ownership` is guarded by `ownershipLock` so `validateActiveMapping()` may run off the main
/// thread while apply/restore run elsewhere. Journal writes are atomic, so a concurrent read sees
/// either the old or the new journal; callers discard results that raced with a state change.
public final class HidutilPlan: @unchecked Sendable {
    public static let capsLockToF18Entry = HidKeyMappingEntry(
        src: KeyCodeCatalog.hidCapsLock,
        dst: KeyCodeCatalog.hidF18
    )

    private let store: any HidMappingStore
    private let journalStore: any HidMappingJournalStore
    private let ownershipLock = NSLock()
    private var ownershipStorage: FileHandle?
    private var ownership: FileHandle? {
        get {
            ownershipLock.lock()
            defer { ownershipLock.unlock() }
            return ownershipStorage
        }
        set {
            ownershipLock.lock()
            ownershipStorage = newValue
            ownershipLock.unlock()
        }
    }
    private let bootSession: () throws -> UUID

    public init(
        store: any HidMappingStore,
        journalStore: any HidMappingJournalStore,
        bootSession: @escaping () throws -> UUID
    ) {
        self.store = store
        self.journalStore = journalStore
        self.bootSession = bootSession
    }

    public var hasPendingRestoration: Bool {
        do {
            return try loadJournal() != nil
        } catch {
            return true
        }
    }

    public func preflight(deviceID: UInt64, reservedUsage: UInt64) throws {
        try preflight(deviceIDs: [deviceID], reservedUsage: reservedUsage)
    }

    /// 既存の CapsLock 割り当てを、変更先の名前付きで返す。書き込みはしない。
    public func existingCapsLockConflicts(deviceIDs: [UInt64], deviceNames: [UInt64: String]) throws -> [CapsLockSystemConflict] {
        let snapshots = try readSnapshots()
        var conflicts: [CapsLockSystemConflict] = []
        for id in Self.deduplicated(deviceIDs) {
            guard let snapshot = snapshots.first(where: { $0.id == id }) else { continue }
            for entry in snapshot.mappings where entry.src == KeyCodeCatalog.hidCapsLock && entry.dst != KeyCodeCatalog.hidCapsLock {
                conflicts.append(
                    CapsLockSystemConflict(
                        deviceName: deviceNames[id] ?? "キーボード",
                        destinationUsageID: entry.dst,
                        mappedDestinationName: ModifierConflictDetector.destinationDisplayName(for: entry.dst)
                    )
                )
            }
        }
        return conflicts
    }

    public func preflight(deviceIDs: [UInt64], reservedUsage: UInt64) throws {
        let uniqueIDs = Self.deduplicated(deviceIDs)
        guard !uniqueIDs.isEmpty else { throw HidMappingError.keyboardUnavailable }
        guard let lease = try journalStore.acquireOwnership() else { throw HidMappingError.mappingInUse }
        defer { withExtendedLifetime(lease) {} }
        try ensureJournalIsClear()
        _ = try bootSession()
        for id in uniqueIDs {
            _ = try baseline(for: id, reservedUsage: reservedUsage)
        }
    }

    public func apply(deviceID: UInt64, reservedUsage: UInt64) throws {
        try apply(deviceIDs: [deviceID], reservedUsage: reservedUsage)
    }

    public func apply(deviceIDs: [UInt64], reservedUsage: UInt64) throws {
        let uniqueIDs = Self.deduplicated(deviceIDs)
        guard !uniqueIDs.isEmpty else { throw HidMappingError.keyboardUnavailable }
        guard ownership == nil, let lease = try journalStore.acquireOwnership() else {
            throw HidMappingError.mappingInUse
        }
        try ensureJournalIsClear()
        let session = try bootSession()
        let entry = HidKeyMappingEntry(src: KeyCodeCatalog.hidCapsLock, dst: reservedUsage)

        var records: [HidDeviceMappingRecord] = []
        var expectedByID: [UInt64: [HidKeyMappingEntry]] = [:]
        for id in uniqueIDs {
            let before = try baseline(for: id, reservedUsage: reservedUsage)
            records.append(HidDeviceMappingRecord(serviceID: id, ownedEntry: entry, before: before))
            expectedByID[id] = try HidKeyboardSnapshot(id: id, mappings: before + [entry]).mappings
        }

        let primary = records[0]
        let extras = records.count > 1 ? Array(records.dropFirst()) : nil
        var journal = HidMappingJournal(
            bootSession: session,
            serviceID: primary.serviceID,
            ownedEntry: primary.ownedEntry,
            before: primary.before,
            additionalRecords: extras
        )
        try journalStore.save(journal)
        ownership = lease

        // Check again after journaling, before replacing any service's mapping array.
        do {
            for record in records {
                guard try baseline(for: record.serviceID, reservedUsage: reservedUsage) == record.before else {
                    throw HidMappingError.mappingChanged
                }
            }
        } catch {
            try journalStore.clear()
            ownership = nil
            throw error
        }

        for record in records {
            guard let expected = expectedByID[record.serviceID] else { continue }
            try store.setMappings(expected, for: record.serviceID)
            guard try store.snapshot(for: record.serviceID)?.mappings == expected else {
                throw HidMappingError.writeUnverified
            }
        }
        journal.writeConfirmed = true
        try journalStore.save(journal)
    }

    public func validateActiveMapping() throws {
        guard ownership != nil, let journal = try loadJournal(),
              journal.writeConfirmed,
              try bootSession() == journal.bootSession else {
            throw HidMappingError.mappingChanged
        }

        let snapshots = try readSnapshots()
        let recordsByID = Dictionary(uniqueKeysWithValues: journal.allRecords.map { ($0.serviceID, $0) })
        for record in journal.allRecords {
            guard let current = snapshots.first(where: { $0.id == record.serviceID }),
                  current.mappings.contains(record.ownedEntry) else {
                throw HidMappingError.mappingChanged
            }
        }

        for snapshot in snapshots {
            let owned = recordsByID[snapshot.id]?.ownedEntry
            for entry in snapshot.mappings {
                if let owned {
                    if entry == owned { continue }
                    if entry.uses(KeyCodeCatalog.hidCapsLock) { throw HidMappingError.capsLockAssigned }
                }
                if entry.uses(journal.ownedEntry.dst) { throw HidMappingError.reservedKeyAssigned }
            }
        }
    }

    public func restore() throws {
        guard ownership != nil || hasPendingRestoration else { return }
        if ownership == nil {
            guard let lease = try journalStore.acquireOwnership() else { return }
            ownership = lease
        }
        try restoreLocked()
        ownership = nil
    }

    /// 前回の異常終了（SIGKILL・クラッシュなど）で残った復元記録だけを戻す。
    /// 別プロセスが所有権を持つ間は何も書き込まない。
    public func recoverAbandoned() throws -> HidRecoveryOutcome {
        guard ownership == nil else { throw HidMappingError.mappingInUse }
        guard hasPendingRestoration else { return .nothingPending }
        guard let lease = try journalStore.acquireOwnership() else { return .ownedByAnotherProcess }
        ownership = lease
        do {
            try restoreLocked()
        } catch {
            ownership = nil
            throw error
        }
        ownership = nil
        return .restored
    }

    private func restoreLocked() throws {
        guard let journal = try loadJournal() else { return }
        guard try bootSession() == journal.bootSession else {
            try journalStore.clear()
            return
        }

        for record in journal.allRecords {
            guard let current = try store.snapshot(for: record.serviceID),
                  current.mappings.contains(record.ownedEntry) else {
                continue
            }
            let remaining = current.mappings.filter { $0 != record.ownedEntry }
            guard journal.writeConfirmed || remaining == record.before else {
                // A crash before readback leaves attribution uncertain when other rows also changed.
                throw HidMappingError.restorationPending
            }
            guard try store.snapshot(for: record.serviceID)?.mappings == current.mappings else {
                throw HidMappingError.mappingChanged
            }
            try store.setMappings(remaining, for: record.serviceID)
            guard try store.snapshot(for: record.serviceID)?.mappings == remaining else {
                throw HidMappingError.writeUnverified
            }
        }
        try journalStore.clear()
    }

    public func legacyMappingNeedsAttention(wasActive: Bool) throws -> Bool {
        guard wasActive else { return false }
        return try readSnapshots().contains { $0.mappings.contains(Self.capsLockToF18Entry) }
    }

    private func ensureJournalIsClear() throws {
        guard try loadJournal() == nil else { throw HidMappingError.restorationPending }
    }

    private func loadJournal() throws -> HidMappingJournal? {
        guard let journal = try journalStore.load() else { return nil }
        var seenIDs = Set<UInt64>()
        for record in journal.allRecords {
            guard record.serviceID != 0,
                  seenIDs.insert(record.serviceID).inserted,
                  record.ownedEntry.src == KeyCodeCatalog.hidCapsLock,
                  Self.isSupportedReservedKey(record.ownedEntry.dst),
                  record.ownedEntry.dst == journal.ownedEntry.dst,
                  !record.before.contains(where: {
                      $0.uses(record.ownedEntry.src) || $0.uses(record.ownedEntry.dst)
                  }),
                  let snapshot = try? HidKeyboardSnapshot(id: record.serviceID, mappings: record.before),
                  snapshot.mappings == record.before else {
                throw HidMappingError.journalUnavailable
            }
        }
        return journal
    }

    private static func deduplicated(_ ids: [UInt64]) -> [UInt64] {
        var seen = Set<UInt64>()
        return ids.filter { seen.insert($0).inserted }
    }

    private func readSnapshots() throws -> [HidKeyboardSnapshot] {
        let snapshots = try store.snapshots()
        guard Set(snapshots.map(\.id)).count == snapshots.count else {
            throw HidMappingError.unreadableMappings
        }
        return snapshots
    }

    private func baseline(for deviceID: UInt64, reservedUsage: UInt64) throws -> [HidKeyMappingEntry] {
        guard Self.isSupportedReservedKey(reservedUsage) else {
            throw HidMappingError.unsupportedReservedKey
        }
        let snapshots = try readSnapshots()
        guard let target = snapshots.first(where: { $0.id == deviceID }) else {
            throw HidMappingError.keyboardUnavailable
        }
        guard !target.mappings.contains(where: { $0.uses(KeyCodeCatalog.hidCapsLock) }) else {
            throw HidMappingError.capsLockAssigned
        }
        guard !snapshots.contains(where: { $0.mappings.contains(where: { $0.uses(reservedUsage) }) }) else {
            throw HidMappingError.reservedKeyAssigned
        }
        return target.mappings
    }

    private static func isSupportedReservedKey(_ usage: UInt64) -> Bool {
        usage == KeyCodeCatalog.hidF19 || usage == KeyCodeCatalog.hidF20
    }
}
