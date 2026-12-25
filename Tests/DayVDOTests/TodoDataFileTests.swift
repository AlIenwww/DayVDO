import XCTest
@testable import DayVDO

@MainActor
final class TodoDataFileTests: XCTestCase {
    private let manager = FileManager.default
    private let support = FileManager.default.temporaryDirectory.appendingPathComponent("DayVDO-upgrade-\(UUID())")
    private var location: AppDataLocation { AppDataLocation(applicationSupport: support) }
    private var current: URL { location.fileURL }
    private var old: URL { support.appendingPathComponent("DayVDO/todos.json") }

    override func tearDown() async throws {
        if manager.fileExists(atPath: support.path) { try manager.removeItem(at: support) }
    }

    @discardableResult
    private func write(_ title: String, to url: URL) throws -> TodoSnapshot {
        let day = LocalDay(year: 2026, month: 12, day: 24)
        let item = TodoItem(title: title, startDate: day.date(), dueDate: day.adding(days: 4).date())
        let schedule = DaySchedule(startDay: day, startMinute: 1430, durationMinutes: 30, content: .todo(item.id))
        let snapshot = TodoSnapshot(items: [item], projects: [], tags: [], settings: .init(), schedules: [schedule])
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
        return snapshot
    }

    func testFirstLaunchWaitsForLegacyWriterAndCopiesOnlyOnce() async throws {
        try write("Old", to: old)
        let oldBackup = old.deletingLastPathComponent().appendingPathComponent("Backups/Automatic/todos-1-\(UUID()).json")
        let backup = try write("Previous", to: oldBackup)
        let progress = old.deletingLastPathComponent().appendingPathComponent("Onboarding/courses-v2.json")
        try manager.createDirectory(at: progress.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"version":2,"lessons":{}}"#.utf8).write(to: progress)
        let blocked = TodoStore(location: location, legacyAppRunning: { true })
        XCTAssertFalse(blocked.canModify)
        XCTAssertFalse(blocked.canUseManualBackup)
        XCTAssertFalse(manager.fileExists(atPath: current.path))
        let saved = try write("Final old edit", to: old)
        let original = try Data(contentsOf: old)
        let expected: TodoSnapshot
        do {
            let store = TodoStore(location: location)
            XCTAssertTrue(store.canModify)
            XCTAssertFalse(store.isNewInstallation)
            XCTAssertEqual(store.currentSnapshot(), saved)
            XCTAssertEqual(try Data(contentsOf: current), original)
            XCTAssertEqual(try Data(contentsOf: OnboardingSession(formal: store).stateURL), try Data(contentsOf: progress))
            let item = try XCTUnwrap(store.items.first)
            XCTAssertTrue(store.toggle(item, on: try XCTUnwrap(item.startDay)))
            for edit in 0..<8 {
                store.settings.defaultScheduleMinutes = 30 + edit
                let ok = await store.flushPersistence()
                XCTAssertTrue(ok)
            }
            expected = store.currentSnapshot()
            XCTAssertEqual(expected.version, 5)
            XCTAssertEqual(try Data(contentsOf: old), original)
            XCTAssertEqual(try TodoPersistence.readManualBackup(from: oldBackup), backup)
            let automatic = store.dataDirectoryURL.appendingPathComponent("Backups/Automatic")
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: automatic.path).count, 5)
            try write("Edited with 1.0.1", to: old)
        }
        let reopened = TodoStore(location: location, legacyAppRunning: { true })
        XCTAssertTrue(reopened.canModify)
        XCTAssertEqual(reopened.currentSnapshot(), expected)
        XCTAssertEqual(try TodoPersistence.readManualBackup(from: old).items.first?.title, "Edited with 1.0.1")
    }

    func testPriorXcodeProgressIsPreservedAndDaymarkCannotSupersedeDayVDO() throws {
        try write("Earlier", to: support.appendingPathComponent("Daymark/todos.json"))
        var snapshot = try write("Current", to: old)
        let day = try XCTUnwrap(snapshot.items[0].startDay)
        let last = day.adding(days: 4)
        snapshot.items[0].replaceDates(TodoDates([day...day, last...last]))
        snapshot.items[0].toggleWork(on: day)
        XCTAssertEqual(snapshot.version, 5)
        try JSONEncoder().encode(snapshot).write(to: old)
        let store = TodoStore(location: location)
        XCTAssertEqual(store.currentSnapshot(), snapshot)
        XCTAssertEqual(try Data(contentsOf: current), try Data(contentsOf: old))
    }

    func testInterruptedMigrationCanRetryWithLatestData() throws {
        try write("Before", to: old)
        var checks = 0
        let interrupted = TodoStore(location: location) {
            checks += 1
            if checks == 2 {
                do { try self.write("Last edit", to: self.old) }
                catch { XCTFail("Could not simulate the last 1.0.1 save: \(error)") }
            }
            return false
        }
        XCTAssertFalse(interrupted.canModify)
        XCTAssertFalse(manager.fileExists(atPath: current.path))
        let retried = TodoStore(location: location)
        XCTAssertTrue(retried.canModify)
        XCTAssertEqual(retried.items.first?.title, "Last edit")
        XCTAssertEqual(try Data(contentsOf: current), try Data(contentsOf: old))
    }

    func testFreshInstallWaitsForPendingOldSaveAndCreatesOnlyNewFiles() async throws {
        let waiting = TodoStore(location: location, legacyAppRunning: { true })
        XCTAssertFalse(waiting.canModify)
        XCTAssertFalse(waiting.isNewInstallation)
        let store = TodoStore(location: location)
        XCTAssertTrue(store.isNewInstallation)
        XCTAssertTrue(store.upsert(TodoItem(title: "First task")))
        let ok = await store.prepareForTermination()
        XCTAssertTrue(ok)
        XCTAssertEqual(try TodoPersistence.readManualBackup(from: current), store.currentSnapshot())
        XCTAssertFalse(manager.fileExists(atPath: old.path))
    }

    func testDaymarkImportStillWorksAndMissingNewDataNeverReimportsIt() throws {
        let original = try write("Daymark", to: support.appendingPathComponent("Daymark/todos.json"))
        do {
            let store = TodoStore(location: location)
            XCTAssertEqual(store.currentSnapshot(), original)
            XCTAssertFalse(store.isNewInstallation)
        }
        try manager.removeItem(at: current.deletingLastPathComponent())
        try write("Stale", to: old)
        let reopened = TodoStore(location: location)
        XCTAssertEqual(reopened.persistenceIssue, .recoveryRequired(hasBackup: false, backupDate: nil))
        XCTAssertFalse(reopened.isNewInstallation)
        XCTAssertFalse(manager.fileExists(atPath: current.path))
    }

    func testDamagedLegacyFileUsesLegacyRecoveryOnlyUntilConfirmed() async throws {
        let backup = old.deletingLastPathComponent().appendingPathComponent("Backups/Automatic/todos-1-\(UUID()).json")
        let valid = try write("Backup", to: backup)
        let broken = Data("broken".utf8)
        try broken.write(to: old)
        do {
            let store = TodoStore(location: location)
            XCTAssertTrue(store.isReadOnly)
            XCTAssertEqual(store.currentSnapshot(), valid)
            XCTAssertFalse(manager.fileExists(atPath: current.path))
            await store.restoreLatestBackupNow()
            XCTAssertTrue(store.canModify)
            XCTAssertEqual(try TodoPersistence.readManualBackup(from: current), valid)
            XCTAssertEqual(try Data(contentsOf: old), broken)
        }
        try broken.write(to: current)
        let reopened = TodoStore(location: location)
        XCTAssertEqual(reopened.persistenceIssue, .recoveryRequired(hasBackup: false, backupDate: nil))
    }

    func testNewerFormatNeverOffersDestructiveRecoveryOrChangesTheFile() async throws {
        let backup = current.deletingLastPathComponent().appendingPathComponent("Backups/Automatic/todos-1-\(UUID()).json")
        let valid = try write("Older", to: backup)
        let bytes = Data(#"{"version":999,"items":[]}"#.utf8)
        try bytes.write(to: current)
        let store = TodoStore(location: location)
        guard case .blocked = store.persistenceIssue else { return XCTFail("Must request a newer app") }
        XCTAssertFalse(store.canUseManualBackup)
        XCTAssertFalse(store.upsert(TodoItem(title: "Blocked")))
        await store.continueWithEmptyDataNow()
        await store.restoreLatestBackupNow()
        do {
            try await store.restoreBackup(valid)
            XCTFail("Manual restore bypassed the format check")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: current), bytes)
    }

    func testSecondWindowRemainsReadOnlyEvenAcrossAtomicSavesAndRecovery() async throws {
        let snapshot = try write("Existing", to: current)
        do {
            let first = TodoStore(location: location)
            let reader = TodoStore(location: location)
            XCTAssertTrue(first.canModify)
            XCTAssertEqual(reader.currentSnapshot(), snapshot)
            XCTAssertFalse(reader.canModify)
            XCTAssertFalse(reader.canUseManualBackup)
            XCTAssertFalse(reader.upsert(TodoItem(title: "Stale edit")))
            XCTAssertTrue(first.upsert(TodoItem(title: "Last edit")))
            let saved = await first.prepareForTermination()
            XCTAssertTrue(saved)
            XCTAssertFalse(TodoStore(location: location).canModify)
            await reader.continueWithEmptyDataNow()
            await reader.restoreLatestBackupNow()
            XCTAssertEqual(try TodoPersistence.readManualBackup(from: current), first.currentSnapshot())
        }
        let next = TodoStore(location: location)
        XCTAssertTrue(next.canModify)
        XCTAssertEqual(next.items.count, 2)
    }

    func testExternalReplacementKeepsBothVersionsAndDisablesFurtherSaving() async throws {
        try write("Start", to: current)
        let store = TodoStore(location: location)
        XCTAssertTrue(store.upsert(TodoItem(title: "Local edit")))
        let local = store.currentSnapshot()
        let external = try write("External", to: current)
        let saved = await store.flushPersistence()
        XCTAssertFalse(saved)
        XCTAssertTrue(store.isReadOnly)
        XCTAssertFalse(store.hasPendingPersistence)
        let conflicts = store.dataDirectoryURL.appendingPathComponent("Conflicts")
        let copies = try manager.contentsOfDirectory(at: conflicts, includingPropertiesForKeys: nil)
        XCTAssertEqual(try copies.map(TodoPersistence.readManualBackup(from:)), [local])
        XCTAssertFalse(store.upsert(TodoItem(title: "Blocked")))
        _ = await store.prepareForTermination()
        XCTAssertEqual(try TodoPersistence.readManualBackup(from: current), external)
    }

    func testRestoreAndExportCannotBypassProtection() async throws {
        let oldSnapshot = try write("Source", to: old)
        let store = TodoStore(location: location)
        let alias = support.appendingPathComponent("alias.json")
        try manager.createSymbolicLink(at: alias, withDestinationURL: old)
        for url in [old, current, alias, store.dataDirectoryURL.appendingPathComponent("TODOS.JSON")] {
            do {
                try await store.exportBackup(to: url)
                XCTFail("Export must not replace a primary")
            } catch {}
        }
        let external = try write("Updated", to: current)
        do {
            try await store.restoreBackup(oldSnapshot)
            XCTFail("Restore must check for external changes")
        } catch {}
        XCTAssertFalse(store.canModify)
        XCTAssertFalse(store.canUseManualBackup)
        XCTAssertEqual(try TodoPersistence.readManualBackup(from: current), external)
        XCTAssertEqual(try TodoPersistence.readManualBackup(from: old), oldSnapshot)
    }

    func testRecoveryCannotOverwriteANewerFileEvenAfterConfirmation() async throws {
        let backup = current.deletingLastPathComponent().appendingPathComponent("Backups/Automatic/todos-1-\(UUID()).json")
        try write("Previous", to: backup)
        let store = TodoStore(location: location)
        XCTAssertTrue(store.isReadOnly)
        XCTAssertTrue(store.canUseManualBackup)
        let external = try write("Newer", to: current)
        await store.restoreLatestBackupNow()
        await store.continueWithEmptyDataNow()
        XCTAssertFalse(store.canUseManualBackup)
        XCTAssertEqual(try TodoPersistence.readManualBackup(from: current), external)
    }

    func testRedirectedDataDirectoryCannotWriteToLegacyPrimary() throws {
        let original = try write("Keep", to: old)
        try manager.createSymbolicLink(at: current.deletingLastPathComponent(),
                                       withDestinationURL: old.deletingLastPathComponent())
        let store = TodoStore(location: location)
        XCTAssertFalse(store.canModify)
        XCTAssertFalse(store.canUseManualBackup)
        XCTAssertEqual(try TodoPersistence.readManualBackup(from: old), original)
    }

    func testUnavailableDataDirectoryIsNotTreatedAsANewInstallation() throws {
        try write("Keep", to: old)
        try Data().write(to: current.deletingLastPathComponent())
        let store = TodoStore(location: location)
        XCTAssertFalse(store.isNewInstallation)
        XCTAssertFalse(store.canModify)
        XCTAssertFalse(store.canUseManualBackup)
        XCTAssertEqual(try TodoPersistence.readManualBackup(from: old).items.first?.title, "Keep")
    }
}
