import Foundation

actor TodoPersistence {
    private var file: TodoDataFile
    private var fileURL: URL { file.location.fileURL }
    private let fileManager = FileManager.default
    private var latestGeneration: UInt64 = 0
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    init(file: TodoDataFile) {
        self.file = file
    }

    init(fileURL: URL) throws {
        file = try TodoDataFile(AppDataLocation(fileURL: fileURL))
    }

    static func load(from fileURL: URL) -> TodoLoadResult {
        load(from: fileURL, data: try? Data(contentsOf: fileURL))
    }

    static func load(from fileURL: URL, data: Data?) -> TodoLoadResult {
        if let data, let snapshot = try? JSONDecoder().decode(TodoSnapshot.self, from: data) {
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
        return TodoLoadResult(failedPrimary: data != nil || TodoDataFile.hasRecoveryFiles(at: fileURL))
    }

    func save(_ snapshot: TodoSnapshot, generation: UInt64 = 0) throws {
        // Actor jobs may be prioritized out of enqueue order. A delayed older
        // save must never overwrite a newer snapshot that reached the writer.
        guard generation >= latestGeneration else { return }
        latestGeneration = generation
        let newData = try encoder.encode(snapshot)
        do {
            try file.checkUnchanged()
            if let oldData = file.contents {
                guard oldData != newData else { return }
                guard (try? JSONDecoder().decode(TodoSnapshot.self, from: oldData)) != nil else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                try createBackup(from: oldData)
            }
            try file.replace(with: newData)
        } catch TodoFileError.changed {
            // A conflict copy must survive automatic backup rotation.
            try archive(newData, in: "Conflicts")
            throw TodoFileError.conflictSaved
        }
    }

    func replaceCorruptPrimary(with snapshot: TodoSnapshot) throws {
        try file.checkUnchanged()
        if let original = file.contents { try archive(original, in: "Corrupt") }
        try file.replace(with: encoder.encode(snapshot))
    }

    nonisolated static func readManualBackup(from url: URL) throws -> TodoSnapshot {
        try JSONDecoder().decode(TodoSnapshot.self, from: Data(contentsOf: url))
    }

    func exportBackup(_ snapshot: TodoSnapshot, to destination: URL) throws {
        try file.validateExport(to: destination)
        try encoder.encode(snapshot).write(to: destination, options: .atomic)
    }

    func restoreManualBackup(
        _ snapshot: TodoSnapshot, preserving previous: TodoSnapshot?,
        preserveOriginalFile: Bool, generation: UInt64
    ) throws {
        guard generation >= latestGeneration else { throw CocoaError(.fileWriteUnknown) }
        latestGeneration = generation
        let replacement = try encoder.encode(snapshot)
        try file.checkUnchanged()
        if let previous { try archive(encoder.encode(previous), in: "Backups") }
        if preserveOriginalFile, let original = file.contents {
            try archive(original, in: "Corrupt")
        }
        try file.replace(with: replacement)
    }

    private func archive(_ data: Data, in folder: String) throws {
        let directory = fileURL.deletingLastPathComponent().appendingPathComponent(folder)
        try TodoDataFile.prepareDirectory(directory)
        let name = folder == "Corrupt" ? "todos-corrupt" : "todos"
        try data.write(to: directory.appendingPathComponent("\(name)-\(Self.timestamp()).json"), options: .atomic)
    }

    private func createBackup(from data: Data) throws {
        let root = fileURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
        try TodoDataFile.prepareDirectory(root)
        try archive(data, in: "Backups/Automatic")
        let directory = root.appendingPathComponent("Automatic", isDirectory: true)
        let snapshots = Self.backupFiles(in: directory).sorted { $0.modified > $1.modified }
        for backup in snapshots.dropFirst(5) {
            try? fileManager.removeItem(at: backup.url)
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
