import Foundation

actor TodoPersistence {
    private let fileURL: URL
    private let fileManager = FileManager.default
    private var latestGeneration: UInt64 = 0
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    static func load(from fileURL: URL) -> TodoLoadResult {
        let manager = FileManager.default
        if let data = try? Data(contentsOf: fileURL),
           let snapshot = try? JSONDecoder().decode(TodoSnapshot.self, from: data) {
            return TodoLoadResult(snapshot: snapshot)
        }

        let backupDirectory = fileURL.deletingLastPathComponent()
            .appendingPathComponent("Backups", isDirectory: true)
        let automatic = backupDirectory.appendingPathComponent("Automatic", isDirectory: true)
        let backupRootIsLink = (try? backupDirectory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
        let candidates = (backupRootIsLink ? [] : backupFiles(in: automatic) + backupFiles(in: backupDirectory))
            .sorted { $0.modified > $1.modified }
        for candidate in candidates {
            guard let data = try? Data(contentsOf: candidate.url),
                  let recovery = try? JSONDecoder().decode(TodoSnapshot.self, from: data) else {
                continue
            }
            return TodoLoadResult(
                recoverySnapshot: recovery,
                recoveryDate: candidate.modified,
                failedPrimary: true
            )
        }
        let priorData = manager.fileExists(atPath: fileURL.path)
            || manager.fileExists(atPath: backupDirectory.path)
            || manager.fileExists(atPath: fileURL.deletingLastPathComponent().appendingPathComponent("Corrupt").path)
        return TodoLoadResult(failedPrimary: priorData)
    }

    func save(_ snapshot: TodoSnapshot, generation: UInt64 = 0) throws {
        // Actor jobs may be prioritized out of enqueue order. A delayed older
        // save must never overwrite a newer snapshot that reached the writer.
        guard generation >= latestGeneration else { return }
        latestGeneration = generation
        let directory = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let newData = try encoder.encode(snapshot)

        if let oldData = try? Data(contentsOf: fileURL) {
            guard oldData != newData else { return }
            if (try? JSONDecoder().decode(TodoSnapshot.self, from: oldData)) != nil {
                try createBackup(from: oldData, beforeSaving: snapshot.version)
            }
        }
        try newData.write(to: fileURL, options: .atomic)
    }

    func replaceCorruptPrimary(with snapshot: TodoSnapshot) throws {
        let directory = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: fileURL.path) {
            let corruptDirectory = directory.appendingPathComponent("Corrupt", isDirectory: true)
            try fileManager.createDirectory(at: corruptDirectory, withIntermediateDirectories: true)
            let destination = corruptDirectory.appendingPathComponent(
                "todos-corrupt-\(Self.timestamp()).json"
            )
            try fileManager.moveItem(at: fileURL, to: destination)
        }
        try encoder.encode(snapshot).write(to: fileURL, options: .atomic)
    }

    nonisolated static func readManualBackup(from url: URL) throws -> TodoSnapshot {
        try JSONDecoder().decode(TodoSnapshot.self, from: Data(contentsOf: url))
    }

    func exportBackup(_ snapshot: TodoSnapshot, to destination: URL) throws {
        let dataDirectory = fileURL.deletingLastPathComponent().resolvingSymlinksInPath()
        let parent = destination.deletingLastPathComponent().resolvingSymlinksInPath()
        let resolved = destination.resolvingSymlinksInPath()
        let protectedDirectories = ["Backups", "Corrupt", "Onboarding"].map {
            dataDirectory.appendingPathComponent($0, isDirectory: true)
        }
        guard resolved.path != fileURL.resolvingSymlinksInPath().path,
              !protectedDirectories.contains(where: { parent.path == $0.path || parent.path.hasPrefix($0.path + "/") }) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try encoder.encode(snapshot).write(to: destination, options: .atomic)
    }

    func restoreManualBackup(
        _ snapshot: TodoSnapshot, preserving previous: TodoSnapshot?,
        preserveOriginalFile: Bool, generation: UInt64
    ) throws {
        guard generation >= latestGeneration else { throw CocoaError(.fileWriteUnknown) }
        latestGeneration = generation
        let replacement = try encoder.encode(snapshot)
        let directory = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        if let previous {
            let backups = directory.appendingPathComponent("Backups", isDirectory: true)
            try prepareBackupDirectory(backups)
            let destination = backups.appendingPathComponent("todos-\(Self.timestamp()).json")
            try encoder.encode(previous).write(to: destination, options: .atomic)
        }
        if preserveOriginalFile, fileManager.fileExists(atPath: fileURL.path) {
            let corrupt = directory.appendingPathComponent("Corrupt", isDirectory: true)
            try prepareBackupDirectory(corrupt)
            let destination = corrupt.appendingPathComponent("todos-corrupt-\(Self.timestamp()).json")
            try fileManager.copyItem(at: fileURL, to: destination)
        }
        try replacement.write(to: fileURL, options: .atomic)
    }

    private func createBackup(from data: Data, beforeSaving version: Int) throws {
        let root = fileURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
        let directory = root.appendingPathComponent("Automatic", isDirectory: true)
        for folder in [root, directory] {
            try prepareBackupDirectory(folder)
        }
        let destination = directory.appendingPathComponent("todos-\(Self.timestamp()).json")
        try data.write(to: destination, options: .atomic)

        let snapshots = Self.backupFiles(in: directory).sorted { $0.modified > $1.modified }
        guard snapshots.count > 5 else { return }
        var keep = Set(snapshots.prefix(5).map(\.url))
        // 1.0.1 skips every v5 backup. Reserve one of the five slots for
        // the most recent readable pre-upgrade copy while v5 is required.
        if version > TodoSnapshot.continuousDateVersion,
           let compatible = snapshots.first(where: { Self.isCompatibleBackup($0.url) }),
           !keep.contains(compatible.url) {
            keep.remove(snapshots[4].url)
            keep.insert(compatible.url)
        }
        for backup in snapshots where !keep.contains(backup.url) {
            try? fileManager.removeItem(at: backup.url)
        }
    }

    private static func isCompatibleBackup(_ url: URL) -> Bool {
        struct Header: Decodable { let version: Int? }
        let decoder = JSONDecoder()
        guard let data = try? Data(contentsOf: url),
              let header = try? decoder.decode(Header.self, from: data),
              (header.version ?? 1) <= TodoSnapshot.continuousDateVersion,
              let snapshot = try? decoder.decode(TodoSnapshot.self, from: data) else { return false }
        return !snapshot.items.contains(where: \.requiresMultiDateFormat)
    }

    private func prepareBackupDirectory(_ directory: URL) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
    }

    private static func backupFiles(in directory: URL) -> [(url: URL, modified: Date)] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard (try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              let urls = try? FileManager.default.contentsOfDirectory(at: directory,
                  includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return [] }
        return urls.compactMap { url in
            let name = url.deletingPathExtension().lastPathComponent
            let parts = name.split(separator: "-", maxSplits: 2, omittingEmptySubsequences: false)
            guard url.pathExtension == "json", parts.count == 3, parts[0] == "todos",
                  !parts[1].isEmpty, parts[1].utf8.allSatisfy({ (48...57).contains($0) }),
                  UUID(uuidString: String(parts[2])) != nil,
                  let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return (url, values.contentModificationDate ?? .distantPast)
        }
    }

    nonisolated private static func timestamp() -> String {
        "\(Int(Date().timeIntervalSince1970 * 1_000))-\(UUID().uuidString)"
    }
}
