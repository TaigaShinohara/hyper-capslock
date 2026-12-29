import Foundation
import Testing
@testable import HyperCapsLockCore

@Suite("Per-keyboard CapsLock mapping")
struct HidutilPlanTests {
    private let selected: UInt64 = 10
    private let other: UInt64 = 11
    private let f19: UInt64 = KeyCodeCatalog.hidF19
    private let f20: UInt64 = KeyCodeCatalog.hidF20
    private let original = HidKeyMappingEntry(src: 0x7000000E0, dst: 0x7000000E3)
    private let unrelated = HidKeyMappingEntry(src: 0x7000000E2, dst: 0x7000000E6)

    @Test("Same-model keyboard services and independent changes keep their own mappings")
    func preservesIndependentMappings() throws {
        let fixture = Fixture([selected: [original], other: [unrelated]])
        try fixture.plan.apply(deviceID: selected, reservedUsage: f19)
        let owned = HidKeyMappingEntry(src: KeyCodeCatalog.hidCapsLock, dst: f19)
        #expect(fixture.store.entries[selected] == [owned, original])
        #expect(fixture.store.entries[other] == [unrelated])
        fixture.store.entries[selected]?.append(unrelated)
        try fixture.plan.validateActiveMapping()
        try fixture.plan.restore()
        #expect(fixture.store.entries[selected] == [original, unrelated])
        #expect(fixture.store.entries[other] == [unrelated])
        #expect(fixture.store.writes == [selected, selected])
        #expect(!fixture.plan.hasPendingRestoration)
    }

    @Test("Existing CapsLock HID mapping is reported with the destination name")
    func reportsExistingCapsLockDestination() throws {
        let assigned = HidKeyMappingEntry(src: KeyCodeCatalog.hidCapsLock, dst: original.dst)
        let fixture = Fixture([selected: [assigned], other: []])
        let conflicts = try fixture.plan.existingCapsLockConflicts(
            deviceIDs: [selected],
            deviceNames: [selected: "Virtual USB Keyboard"]
        )
        #expect(conflicts.count == 1)
        #expect(conflicts[0].deviceName == "Virtual USB Keyboard")
        #expect(conflicts[0].mappedDestinationName == "⌘ Command")
        #expect(fixture.store.writes.isEmpty)
    }

    @Test("Existing CapsLock source and destination each block a write")
    func rejectsCapsLockAssignments() {
        for entry in [
            HidKeyMappingEntry(src: KeyCodeCatalog.hidCapsLock, dst: original.dst),
            HidKeyMappingEntry(src: original.src, dst: KeyCodeCatalog.hidCapsLock),
        ] {
            let fixture = Fixture([selected: [entry], other: []])
            #expect(throws: HidMappingError.capsLockAssigned) {
                try fixture.plan.apply(deviceID: selected, reservedUsage: f19)
            }
            #expect(fixture.store.writes.isEmpty)
            #expect(!fixture.plan.hasPendingRestoration)
        }
    }

    @Test("A reserved key collision on another service can be resolved by changing the reservation")
    func rejectsDestinationConflictOnOtherKeyboard() throws {
        let assigned = HidKeyMappingEntry(src: original.src, dst: f19)
        let fixture = Fixture([selected: [], other: [assigned]])
        #expect(throws: HidMappingError.reservedKeyAssigned) {
            try fixture.plan.preflight(deviceID: selected, reservedUsage: f19)
        }
        try fixture.plan.apply(deviceID: selected, reservedUsage: f20)
        #expect(fixture.store.entries[other] == [assigned])
        #expect(fixture.store.writes == [selected])
    }

    @Test("A missing keyboard, unreadable mapping, or unsupported F18 reservation causes no write")
    func failsClosed() {
        let fixture = Fixture([selected: []])
        #expect(throws: HidMappingError.unsupportedReservedKey) {
            try fixture.plan.apply(deviceID: selected, reservedUsage: KeyCodeCatalog.hidF18)
        }
        #expect(throws: HidMappingError.keyboardUnavailable) {
            try fixture.plan.apply(deviceID: other, reservedUsage: f19)
        }
        fixture.store.unreadable = true
        #expect(throws: HidMappingError.unreadableMappings) {
            try fixture.plan.apply(deviceID: selected, reservedUsage: f19)
        }
        #expect(fixture.store.writes.isEmpty)
        #expect(!fixture.plan.hasPendingRestoration)
    }

    @Test("A change after the initial snapshot blocks even a compatible newer mapping")
    func recheckAbortsOnDrift() {
        let fixture = Fixture([selected: [original]])
        fixture.journal.onSave = { [store = fixture.store, selected, unrelated] in
            store.entries[selected] = [unrelated]
        }
        #expect(throws: HidMappingError.mappingChanged) {
            try fixture.plan.apply(deviceID: selected, reservedUsage: f19)
        }
        #expect(fixture.store.entries[selected] == [unrelated])
        #expect(fixture.store.writes.isEmpty)
        #expect(!fixture.plan.hasPendingRestoration)
    }

    @Test("A replaced CapsLock mapping is never re-applied or removed")
    func respectsExternalReplacement() throws {
        let fixture = Fixture([selected: []])
        try fixture.plan.apply(deviceID: selected, reservedUsage: f19)
        let replacement = HidKeyMappingEntry(src: KeyCodeCatalog.hidCapsLock, dst: unrelated.dst)
        fixture.store.entries[selected] = [replacement]
        #expect(throws: HidMappingError.mappingChanged) {
            try fixture.plan.validateActiveMapping()
        }
        try fixture.plan.restore()
        #expect(fixture.store.entries[selected] == [replacement])
        #expect(fixture.store.writes == [selected])
        #expect(!fixture.plan.hasPendingRestoration)
    }

    @Test("A new collision blocks active use, then restoring keeps the other service's change")
    func detectsNewCollision() throws {
        let fixture = Fixture([selected: [], other: []])
        try fixture.plan.apply(deviceID: selected, reservedUsage: f19)
        let collision = HidKeyMappingEntry(src: f19, dst: original.dst)
        fixture.store.entries[other] = [collision]
        #expect(throws: HidMappingError.reservedKeyAssigned) {
            try fixture.plan.validateActiveMapping()
        }
        try fixture.plan.restore()
        #expect(fixture.store.entries[other] == [collision])
    }

    @Test("Failed restore retains the pending journal and succeeds once writable")
    func retriesFailedRestore() throws {
        let fixture = Fixture([selected: [original]])
        try fixture.plan.apply(deviceID: selected, reservedUsage: f19)
        fixture.store.ignoreWrites = true
        #expect(throws: HidMappingError.writeUnverified) { try fixture.plan.restore() }
        #expect(fixture.plan.hasPendingRestoration)
        fixture.store.ignoreWrites = false
        try fixture.plan.restore()
        #expect(fixture.store.entries[selected] == [original])
        #expect(!fixture.plan.hasPendingRestoration)
    }

    @Test("An unconfirmed write recovers only when the entire expected mapping still matches")
    func restoresUnconfirmedWriteOnlyWhenUnambiguous() throws {
        let fixture = Fixture([selected: [original]])
        fixture.journal.rejectConfirmation = true
        #expect(throws: HidMappingError.journalUnavailable) {
            try fixture.plan.apply(deviceID: selected, reservedUsage: f20)
        }
        #expect(fixture.plan.hasPendingRestoration)
        fixture.store.entries[selected]?.append(unrelated)
        #expect(throws: HidMappingError.restorationPending) { try fixture.plan.restore() }
        #expect(fixture.plan.hasPendingRestoration)
        #expect(fixture.store.writes == [selected])
        fixture.store.entries[selected]?.removeLast()
        try fixture.plan.restore()
        #expect(fixture.store.entries[selected] == [original])
        #expect(!fixture.plan.hasPendingRestoration)
    }

    @Test("Reused service IDs after a reboot never receive writes from the previous journal")
    func neverWritesAcrossBootSessions() throws {
        let fixture = Fixture([selected: []])
        try fixture.plan.apply(deviceID: selected, reservedUsage: f20)
        fixture.boot.id = UUID()
        try fixture.plan.restore()
        #expect(fixture.store.writes == [selected])
        #expect(!fixture.plan.hasPendingRestoration)
    }

    @Test("Legacy F18 detection never writes an old or external assignment")
    func treatsLegacyRowsAsReadOnly() throws {
        let legacy = HidutilPlan.capsLockToF18Entry
        let fixture = Fixture([selected: [legacy], other: [original]])
        #expect(try fixture.plan.legacyMappingNeedsAttention(wasActive: true))
        #expect(try !fixture.plan.legacyMappingNeedsAttention(wasActive: false))
        try fixture.plan.restore()
        #expect(fixture.store.entries[selected] == [legacy])
        #expect(fixture.store.writes.isEmpty)
    }

    @Test("Duplicate mapping sources are rejected before changes")
    func rejectsAmbiguousMappingRows() {
        let fixture = Fixture([selected: [original, original]])
        #expect(throws: HidMappingError.unreadableMappings) {
            try fixture.plan.apply(deviceID: selected, reservedUsage: f19)
        }
        #expect(fixture.store.writes.isEmpty)
    }

    @Test("A second instance cannot restore a live owner, but can recover an abandoned journal")
    func respectsLiveOwnerAndRecoversAfterExit() throws {
        let store = FakeMappingStore([selected: [original]])
        let journal = FakeJournalStore()
        let boot = UUID()
        func instance() -> HidutilPlan {
            HidutilPlan(store: store, journalStore: journal, bootSession: { boot })
        }
        var first: HidutilPlan? = instance()
        try first?.apply(deviceID: selected, reservedUsage: f19)
        let second = instance()
        try second.restore()
        #expect(throws: HidMappingError.mappingInUse) {
            try second.apply(deviceID: selected, reservedUsage: f19)
        }
        try first?.validateActiveMapping()
        #expect(store.writes == [selected])
        first = nil
        try second.restore()
        #expect(store.entries[selected] == [original])
        #expect(!second.hasPendingRestoration)
    }

    @Test("Abandoned journal after SIGKILL is recovered by a fresh process, once")
    func recoversAbandonedJournal() throws {
        let store = FakeMappingStore([selected: [original]])
        let journal = FakeJournalStore()
        let boot = UUID()
        func instance() -> HidutilPlan {
            HidutilPlan(store: store, journalStore: journal, bootSession: { boot })
        }
        #expect(try instance().recoverAbandoned() == .nothingPending)
        var crashed: HidutilPlan? = instance()
        try crashed?.apply(deviceID: selected, reservedUsage: f19)
        let relaunched = instance()
        #expect(try relaunched.recoverAbandoned() == .ownedByAnotherProcess)
        #expect(store.writes == [selected])
        crashed = nil // process died: the flock is released with the descriptor
        #expect(try relaunched.recoverAbandoned() == .restored)
        #expect(store.entries[selected] == [original])
        #expect(try relaunched.recoverAbandoned() == .nothingPending)
        #expect(store.writes == [selected, selected])
    }

    @Test("--restore-only reports each outcome with its exit code and keeps a journal it cannot clear")
    func restoreOnlyCommand() throws {
        let store = FakeMappingStore([selected: [original]])
        let journal = FakeJournalStore()
        let boot = UUID()
        func instance() -> HidutilPlan {
            HidutilPlan(store: store, journalStore: journal, bootSession: { boot })
        }
        var lines: [String] = []
        #expect(RestoreOnlyCommand.run(plan: instance()) { lines.append($0) } == 0)

        var running: HidutilPlan? = instance()
        try running?.apply(deviceID: selected, reservedUsage: f19)
        #expect(RestoreOnlyCommand.run(plan: instance()) { lines.append($0) } == 2)
        #expect(store.writes == [selected])

        store.ignoreWrites = true
        running = nil // the app died without restoring
        let failing = instance()
        #expect(RestoreOnlyCommand.run(plan: failing) { lines.append($0) } == 1)
        #expect(failing.hasPendingRestoration)

        store.ignoreWrites = false
        #expect(RestoreOnlyCommand.run(plan: instance()) { lines.append($0) } == 0)
        #expect(store.entries[selected] == [original])
        #expect(lines.count == 4)
    }

    @Test("A failed restore on termination keeps the journal so the next launch retries")
    func failedTerminationRestoreIsRetriedOnNextLaunch() throws {
        let store = FakeMappingStore([selected: [original]])
        let journal = FakeJournalStore()
        let boot = UUID()
        var first: HidutilPlan? = HidutilPlan(store: store, journalStore: journal, bootSession: { boot })
        try first?.apply(deviceID: selected, reservedUsage: f19)
        store.ignoreWrites = true
        #expect(throws: HidMappingError.writeUnverified) { try first?.restore() }
        first = nil // exit with the journal kept
        store.ignoreWrites = false
        let next = HidutilPlan(store: store, journalStore: journal, bootSession: { boot })
        #expect(next.hasPendingRestoration)
        try next.restore()
        #expect(store.entries[selected] == [original])
        #expect(!next.hasPendingRestoration)
    }

    @Test("Multi-keyboard apply maps all target keyboards and restores each independently")
    func multiKeyboardApplyValidateAndRestore() throws {
        let fixture = Fixture([selected: [original], other: [unrelated]])
        try fixture.plan.apply(deviceIDs: [selected, other], reservedUsage: f19)
        let owned = HidKeyMappingEntry(src: KeyCodeCatalog.hidCapsLock, dst: f19)
        #expect(fixture.store.entries[selected] == [owned, original])
        #expect(fixture.store.entries[other] == [owned, unrelated])
        try fixture.plan.validateActiveMapping()
        try fixture.plan.restore()
        #expect(fixture.store.entries[selected] == [original])
        #expect(fixture.store.entries[other] == [unrelated])
        #expect(!fixture.plan.hasPendingRestoration)
    }

    private struct Fixture {
        let store: FakeMappingStore
        let journal: FakeJournalStore
        let boot: BootSession
        let plan: HidutilPlan

        init(_ entries: [UInt64: [HidKeyMappingEntry]]) {
            let store = FakeMappingStore(entries)
            let journal = FakeJournalStore()
            let boot = BootSession()
            self.store = store
            self.journal = journal
            self.boot = boot
            self.plan = HidutilPlan(store: store, journalStore: journal, bootSession: { boot.id })
        }
    }

    private final class BootSession {
        var id = UUID()
    }

    private final class FakeMappingStore: HidMappingStore {
        var entries: [UInt64: [HidKeyMappingEntry]]
        var writes: [UInt64] = []
        var unreadable = false
        var ignoreWrites = false

        init(_ entries: [UInt64: [HidKeyMappingEntry]]) {
            self.entries = entries
        }

        func snapshots() throws -> [HidKeyboardSnapshot] {
            if unreadable { throw HidMappingError.unreadableMappings }
            return try entries.map { try HidKeyboardSnapshot(id: $0.key, mappings: $0.value) }
        }

        func snapshot(for id: UInt64) throws -> HidKeyboardSnapshot? {
            if unreadable { throw HidMappingError.unreadableMappings }
            return try entries[id].map { try HidKeyboardSnapshot(id: id, mappings: $0) }
        }

        func setMappings(_ entries: [HidKeyMappingEntry], for id: UInt64) throws {
            writes.append(id)
            if !ignoreWrites { self.entries[id] = entries }
        }
    }

    private final class FakeJournalStore: HidMappingJournalStore {
        private let lockURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        deinit { try? FileManager.default.removeItem(at: lockURL) }
        func acquireOwnership() throws -> FileHandle? {
            try HidMappingOwnership.acquire(at: lockURL)
        }

        var record: HidMappingJournal?
        var rejectConfirmation = false
        var onSave: (() -> Void)?

        func load() throws -> HidMappingJournal? { record }

        func save(_ journal: HidMappingJournal) throws {
            if rejectConfirmation && journal.writeConfirmed { throw HidMappingError.journalUnavailable }
            record = journal
            onSave?()
        }

        func clear() throws { record = nil }
    }
}
