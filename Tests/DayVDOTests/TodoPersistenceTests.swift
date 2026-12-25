import XCTest
@testable import DayVDO

final class TodoPersistenceTests: XCTestCase {
    private func file() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DayVDO-Persistence-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("todos.json")
    }

    @MainActor
    func testManualBackupRoundTripPreservesLinkedDataAndMakesPreRestoreBackup() async throws {
        let file = try file()
        let directory = file.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        let tag = TaskTag(name: "Focus")
        let project = TodoProject(title: "Release", tagID: tag.id)
        let item = TodoItem(title: "Write notes", projectID: project.id, tagID: tag.id)
        let block = DaySchedule(startDay: LocalDay(year: 2026, month: 12, day: 1), startMinute: 540,
                                durationMinutes: 60, content: .todo(item.id))
        var settings = AppSettings()
        settings.defaultScheduleMinutes = 45
        let saved = TodoSnapshot(items: [item], projects: [project], tags: [tag], settings: settings, schedules: [block])
        // 0.9.3's on-disk format can be imported directly.
        try JSONEncoder().encode(saved).write(to: file)
        let store = TodoStore(fileURL: file)
        let exported = directory.appendingPathComponent("exported.json")
        try await store.exportBackup(to: exported)
        let imported = try TodoPersistence.readManualBackup(from: exported)
        XCTAssertEqual(imported, saved)

        let undo = UndoManager()
        store.undoManager = undo
        let another = TodoItem(title: "Unsaved edit")
        XCTAssertTrue(store.upsert(another))
        let beforeRestore = store.currentSnapshot()
        try await store.restoreBackup(imported)
        let backups = directory.appendingPathComponent("Backups")
        let previousFile = try XCTUnwrap(FileManager.default.contentsOfDirectory(
            at: backups, includingPropertiesForKeys: nil
        ).first(where: { $0.pathExtension == "json" }))
        XCTAssertEqual(try TodoPersistence.readManualBackup(from: previousFile), beforeRestore)
        XCTAssertEqual(store.currentSnapshot(), saved)
        XCTAssertEqual(TodoStore(fileURL: file).currentSnapshot(), saved)
        XCTAssertFalse(undo.canUndo)
    }

    @MainActor
    func testManualRestoreFromReadOnlyKeepsUnreadableOriginal() async throws {
        let file = try file()
        let directory = file.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        let unreadable = Data("Corrupt data".utf8)
        try unreadable.write(to: file)
        let store = TodoStore(fileURL: file)
        XCTAssertTrue(store.isReadOnly)
        XCTAssertFalse(store.canExportBackup)
        let imported = TodoSnapshot(items: [TodoItem(title: "Recovered")], projects: [], tags: [], settings: AppSettings())
        try await store.restoreBackup(imported)
        XCTAssertFalse(store.isReadOnly)
        XCTAssertNil(store.persistenceIssue)
        XCTAssertEqual(TodoPersistence.load(from: file).snapshot, imported)
        let archived = try XCTUnwrap(FileManager.default.contentsOfDirectory(
            at: directory.appendingPathComponent("Corrupt"), includingPropertiesForKeys: nil
        ).first)
        XCTAssertEqual(try Data(contentsOf: archived), unreadable)
    }

    @MainActor
    func testManualRestoreAbortsWhenPreRestoreBackupCannotBeWritten() async throws {
        let file = try file()
        let directory = file.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = TodoSnapshot(items: [TodoItem(title: "Keep")], projects: [], tags: [], settings: AppSettings())
        let bytes = try JSONEncoder().encode(original)
        try bytes.write(to: file)
        try Data().write(to: directory.appendingPathComponent("Backups"))
        let store = TodoStore(fileURL: file)
        do {
            try await store.restoreBackup(TodoSnapshot(items: [], projects: [], tags: [], settings: AppSettings()))
            XCTFail("Restore succeeded without creating the pre-restore backup")
        } catch {
            XCTAssertFalse(store.isRestoringBackup)
            XCTAssertEqual(store.currentSnapshot(), original)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }

    func testManualBackupRejectsCorruptIncompleteAndFutureFiles() throws {
        let file = try file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        for invalid in ["not JSON", "{}", #"{"version":4,"items":[]}"#, #"{"version":5,"items":[]}"#, #"{"version":6,"items":[]}"#] {
            try Data(invalid.utf8).write(to: file)
            XCTAssertThrowsError(try TodoPersistence.readManualBackup(from: file), invalid)
        }
        try Data(#"{"items":[]}"#.utf8).write(to: file)
        XCTAssertEqual(try TodoPersistence.readManualBackup(from: file).version, 1)
    }

    func testRequiredFieldsFollowTheSavedFormat() throws {
        let file = try file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let complete = TodoSnapshot(items: [], projects: [], tags: [], settings: AppSettings())
        let data = try JSONEncoder().encode(complete)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for version in 1...TodoSnapshot.currentVersion {
            object["version"] = version
            var required = ["items"]
            if version >= 2 { required += ["projects", "tags", "settings"] }
            if version >= 3 { required.append("schedules") }
            for key in required {
                var invalid = object
                invalid.removeValue(forKey: key)
                try JSONSerialization.data(withJSONObject: invalid).write(to: file)
                XCTAssertThrowsError(try TodoPersistence.readManualBackup(from: file), "v\(version) missing \(key)")
                XCTAssertTrue(TodoPersistence.load(from: file).failedPrimary)
            }
        }
        for invalid in [#"{"version":0,"items":[]}"#, #"{"version":null,"items":[]}"#, #"{"items":null}"#] {
            try Data(invalid.utf8).write(to: file)
            XCTAssertTrue(TodoPersistence.load(from: file).failedPrimary, invalid)
        }
    }

    @MainActor
    func testMissingItemsKeepsLastGoodBackupReadOnlyUntilExplicitRecovery() async throws {
        let file = try file()
        let directory = file.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        let automatic = directory.appendingPathComponent("Backups/Automatic")
        try FileManager.default.createDirectory(at: automatic, withIntermediateDirectories: true)
        let good = automatic.appendingPathComponent("todos-100-\(UUID()).json")
        let broken = automatic.appendingPathComponent("todos-200-\(UUID()).json")
        let original = TodoSnapshot(items: [TodoItem(title: "Keep")], projects: [], tags: [], settings: AppSettings())
        let saved = try JSONEncoder().encode(original)
        try saved.write(to: good)
        try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: good.path)
        let incomplete = Data(#"{"version":4,"projects":[],"tags":[],"schedules":[],"settings":{}}"#.utf8)
        try incomplete.write(to: broken)
        try incomplete.write(to: file)

        let store = TodoStore(fileURL: file)
        XCTAssertTrue(store.isReadOnly)
        XCTAssertEqual(store.currentSnapshot(), original)
        for _ in 0..<6 {
            XCTAssertFalse(store.upsert(TodoItem(title: "Blocked")))
            _ = await store.flushPersistence()
        }
        XCTAssertEqual(try Data(contentsOf: good), saved)
        XCTAssertEqual(try Data(contentsOf: file), incomplete)
        await store.restoreLatestBackupNow()
        XCTAssertTrue(store.canModify)
        XCTAssertEqual(TodoPersistence.load(from: file).snapshot, original)
    }

    @MainActor
    func testRestorePreviewMatchesDiskAndReloadWithMissingLinks() async throws {
        let file = try file()
        let directory = file.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TodoStore(fileURL: file)
        defer { L10n.configure(language: .system) }
        L10n.configure(language: .simplifiedChinese)
        let item = TodoItem(title: "Keep", projectID: UUID(), projectSortOrder: 2, tagID: UUID())
        let project = TodoProject(title: "Project", tagID: UUID())
        let linked = DaySchedule(startDay: LocalDay(.now), startMinute: 540, durationMinutes: 60, content: .todo(item.id))
        let independent = DaySchedule(startDay: LocalDay(.now), startMinute: 655, durationMinutes: 20,
                                      content: .independent(title: "Break", notes: ""))
        let orphan = DaySchedule(startDay: LocalDay(.now), startMinute: 900, durationMinutes: 15, content: .todo(UUID()))
        let source = TodoSnapshot(items: [item], projects: [project], tags: [], settings: AppSettings(),
                                  schedules: [linked, orphan, independent])
        let manual = directory.appendingPathComponent("manual.json")
        let data = try JSONEncoder().encode(source)
        try data.write(to: manual)
        let preview = try ResolvedTodoSnapshot(TodoPersistence.readManualBackup(from: manual))
        XCTAssertEqual(preview.skippedSchedules, 1)
        XCTAssertEqual(preview.clearedLinks, 3)
        XCTAssertEqual(preview.snapshot.schedules, [linked, independent])
        XCTAssertNil(preview.snapshot.items.first?.projectSortOrder)
        let message = SettingsDataView.restoreMessage(for: preview)
        XCTAssertTrue(message.contains("2 个时间块"))
        XCTAssertTrue(message.contains("跳过 1 个"))
        XCTAssertTrue(message.contains("移除 3 处"))

        try await store.restoreBackup(preview)
        XCTAssertEqual(store.currentSnapshot(), preview.snapshot)
        XCTAssertEqual(TodoPersistence.load(from: file).snapshot, preview.snapshot)
        XCTAssertEqual(TodoStore(fileURL: file).currentSnapshot(), preview.snapshot)
        XCTAssertEqual(try Data(contentsOf: manual), data)
    }

    func testUnchangedSaveDoesNotRewriteFileOrCreateBackup() async throws {
        let file = try file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let writer = try TodoPersistence(fileURL: file)
        let snapshot = TodoSnapshot(items: [TodoItem(title: "Keep")], projects: [], tags: [], settings: AppSettings())
        try await writer.save(snapshot)
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: file.path)
        try await writer.save(snapshot)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(attributes[.modificationDate] as? Date, timestamp)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.deletingLastPathComponent().appendingPathComponent("Backups").path))
        XCTAssertEqual(TodoPersistence.load(from: file).snapshot, snapshot)
    }

    func testDelayedOlderSaveCannotOverwriteNewerGeneration() async throws {
        let file = try file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let writer = try TodoPersistence(fileURL: file)
        let older = TodoSnapshot(items: [TodoItem(title: "Older")], projects: [], tags: [], settings: AppSettings())
        let newer = TodoSnapshot(items: [TodoItem(title: "Newer")], projects: [], tags: [], settings: AppSettings())
        try await writer.save(newer, generation: 2)
        try await writer.save(older, generation: 1)
        XCTAssertEqual(TodoPersistence.load(from: file).snapshot, newer)
    }

    @MainActor
    func testOverlappingFlushesAndEditsPersistLatestSnapshot() async throws {
        let file = try file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = TodoStore(fileURL: file)
        var item = TodoItem(title: "Initial")
        store.upsert(item)
        var flushes: [Task<Bool, Never>] = []
        for index in 0..<16 {
            flushes.append(Task { await store.flushPersistence() })
            await Task.yield()
            item.title = "Edit \(index)"
            store.upsert(item)
        }
        for task in flushes {
            let saved = await task.value
            XCTAssertTrue(saved)
        }
        let saved = await store.flushPersistence()
        XCTAssertTrue(saved)
        XCTAssertNil(store.persistenceIssue)
        XCTAssertEqual(TodoStore(fileURL: file).item(withID: item.id), item)
    }

    @MainActor
    func testStoreOnlyUpgradesWhenRequiredAndKeepsFiveLatestBackups() async throws {
        let file = try file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let day = LocalDay(year: 2026, month: 12, day: 12)
        var item = TodoItem(title: "Compatible", startDate: day.date(), dueDate: day.adding(days: 2).date())
        let initial = TodoSnapshot(items: [item], projects: [], tags: [], settings: .init())
        try JSONEncoder().encode(initial).write(to: file)
        XCTAssertEqual(TodoPersistence.load(from: file).snapshot?.version, 4)
        do {
            let store = TodoStore(fileURL: file)
            XCTAssertTrue(store.canModify)
            XCTAssertFalse(store.hasPendingPersistence, "Opening a v4 file must not migrate it")
        }
        let writer = try TodoPersistence(fileURL: file)
        item.toggleWork(on: day)
        for edit in 0..<9 {
            item.title = "Daily \(edit)"
            try await writer.save(.init(items: [item], projects: [], tags: [], settings: .init()))
        }
        let directory = file.deletingLastPathComponent().appendingPathComponent("Backups/Automatic")
        let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .map(TodoPersistence.readManualBackup(from:))
        XCTAssertEqual(backups.count, 5)
        XCTAssertTrue(backups.allSatisfy { $0.version == 5 })
        XCTAssertTrue(backups.contains { $0.items.first?.title == "Daily 7" })
        XCTAssertEqual(TodoPersistence.load(from: file).snapshot?.version, 5)
        item.toggleWork(on: day)
        item.replaceDates(TodoDates([day...day, day.adding(days: 2)...day.adding(days: 2)]))
        try await writer.save(.init(items: [item], projects: [], tags: [], settings: .init()))
        XCTAssertEqual(TodoPersistence.load(from: file).snapshot?.version, 5)
        XCTAssertEqual(TodoPersistence.load(from: file).snapshot?.items.first?.dates, item.dates)
        item.replaceDates(TodoDates([day...day.adding(days: 2)]))
        try await writer.save(.init(items: [item], projects: [], tags: [], settings: .init()))
        XCTAssertEqual(TodoPersistence.load(from: file).snapshot?.version, 4)
        XCTAssertEqual(TodoPersistence.load(from: file).snapshot?.items.first, item)
    }

    func testBackupRetentionAndRecoverySkipDamagedNewestBackup() async throws {
        let file = try file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let writer = try TodoPersistence(fileURL: file)
        var snapshot = TodoSnapshot(items: [], projects: [], tags: [], settings: AppSettings())
        for index in 0..<8 {
            snapshot.items = [TodoItem(title: "Revision \(index)")]
            try await writer.save(snapshot)
        }
        let directory = file.deletingLastPathComponent().appendingPathComponent("Backups/Automatic")
        let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        XCTAssertEqual(backups.count, 5)
        let expected = try XCTUnwrap(backups.compactMap { url -> TodoSnapshot? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(TodoSnapshot.self, from: data)
        }.max { $0.items[0].title < $1.items[0].title })
        // Give the newest valid backup a distinct timestamp, independent of filesystem granularity.
        for url in backups {
            let data = try Data(contentsOf: url)
            let value = try JSONDecoder().decode(TodoSnapshot.self, from: data)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: value == expected ? 2_000_000_000 : 1_700_000_000)], ofItemAtPath: url.path)
        }
        let broken = directory.appendingPathComponent("todos-9999999999999-\(UUID()).json")
        try Data("invalid".utf8).write(to: broken)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2_100_000_000)], ofItemAtPath: broken.path)
        try Data("invalid primary".utf8).write(to: file)
        let loaded = TodoPersistence.load(from: file)
        XCTAssertTrue(loaded.failedPrimary)
        XCTAssertNil(loaded.snapshot)
        XCTAssertEqual(loaded.recoverySnapshot, expected)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "invalid primary")
    }

    @MainActor
    func testMissingPrimaryRecoversAutomaticAndLegacyBackupsWithoutWritingUntilConfirmed() async throws {
        let file = try file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let manager = FileManager.default
        let root = file.deletingLastPathComponent().appendingPathComponent("Backups")
        let automatic = root.appendingPathComponent("Automatic")
        try manager.createDirectory(at: automatic, withIntermediateDirectories: true)
        for directory in [root, automatic] {
            let snapshot = TodoSnapshot(items: [TodoItem(title: directory.lastPathComponent)], projects: [], tags: [], settings: AppSettings())
            let backup = directory.appendingPathComponent("todos-1234567890000-\(UUID()).json")
            try JSONEncoder().encode(snapshot).write(to: backup)
            let store = TodoStore(fileURL: file)
            XCTAssertFalse(store.isNewInstallation)
            XCTAssertTrue(store.isReadOnly)
            XCTAssertEqual(store.items, snapshot.items)
            XCTAssertFalse(store.upsert(TodoItem(title: "Blocked")))
            XCTAssertFalse(manager.fileExists(atPath: file.path))
            await store.restoreLatestBackupNow()
            XCTAssertFalse(store.isReadOnly)
            XCTAssertEqual(TodoPersistence.load(from: file).snapshot, snapshot)
            try manager.removeItem(at: file)
            try manager.removeItem(at: backup)
        }
    }

    func testRotationKeepsManualFilesDirectoriesAndSymbolicLinks() async throws {
        let file = try file()
        let manager = FileManager.default
        defer { try? manager.removeItem(at: file.deletingLastPathComponent()) }
        let root = file.deletingLastPathComponent().appendingPathComponent("Backups")
        let automatic = root.appendingPathComponent("Automatic")
        let manualFolder = automatic.appendingPathComponent("todos-100-\(UUID()).json")
        try manager.createDirectory(at: manualFolder, withIntermediateDirectories: true)
        let manual = root.appendingPathComponent("todos-100-\(UUID()).json")
        let note = automatic.appendingPathComponent("note.txt")
        let link = automatic.appendingPathComponent("todos-100-\(UUID()).json")
        let data = Data("user-owned".utf8)
        for url in [manual, note] { try data.write(to: url) }
        try manager.createSymbolicLink(at: link, withDestinationURL: manual)
        let writer = try TodoPersistence(fileURL: file)
        for revision in 0..<9 {
            try await writer.save(TodoSnapshot(items: [TodoItem(title: "Revision \(revision)")], projects: [], tags: [], settings: AppSettings()))
        }
        XCTAssertEqual(try Data(contentsOf: manual), data)
        XCTAssertEqual(try Data(contentsOf: note), data)
        XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: link.path), manual.path)
        XCTAssertTrue(manager.fileExists(atPath: manualFolder.path))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: automatic.path).count, 8)
    }

    func testDuplicateProjectAndTagIDsAreRejectedBeforeBuildingIndexes() throws {
        let project = TodoProject(title: "Project")
        let tag = TaskTag(name: "Tag", color: TagColor(red: 1, green: 0, blue: 0))
        for snapshot in [
            TodoSnapshot(items: [], projects: [project, project], tags: [], settings: AppSettings()),
            TodoSnapshot(items: [], projects: [], tags: [tag, tag], settings: AppSettings())
        ] {
            let data = try JSONEncoder().encode(snapshot)
            XCTAssertThrowsError(try JSONDecoder().decode(TodoSnapshot.self, from: data))
        }
    }
}
