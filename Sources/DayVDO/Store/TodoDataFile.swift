import Darwin
import Foundation

enum TodoFileError: Error {
    case inUse, quitLegacyApp, newerVersion, changed, conflictSaved
}

/// A single writer owns the lock from before the initial read through its last save.
/// Keep the lock on a stable sibling, since each atomic save replaces the JSON inode.
struct TodoDataFile: Sendable {
    let location: AppDataLocation
    private let lock: FileHandle
    private let lockURL: URL
    private(set) var contents: Data?

    init(_ location: AppDataLocation) throws {
        self.location = location
        let url = location.fileURL
        let directory = url.deletingLastPathComponent()
        // Explicit paths can live under aliases such as /tmp. The managed Data
        // directory must never redirect the new writer into the old store.
        try Self.prepareDirectory(directory, allowAlias: location.migrationMarker == nil)
        lockURL = directory.appendingPathComponent(".\(url.lastPathComponent).lock")
        let fd = open(lockURL.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        lock = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            if errno == EWOULDBLOCK { throw TodoFileError.inUse }
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            throw CocoaError(.fileReadInvalidFileName)
        }
        contents = try Self.read(url)
        try Self.requireSupportedVersion(contents)
    }

    /// Only the initial import consults a legacy path. Even deletion of Data/
    /// must not silently roll the user back to their last 1.0.x snapshot.
    mutating func prepareForLaunch(legacyAppRunning: () -> Bool) throws -> TodoLoadResult? {
        guard let marker = location.migrationMarker else { return nil }
        if contents != nil || Self.hasRecoveryFiles(at: location.fileURL) {
            try markInitialized()
            return nil
        }
        if FileManager.default.fileExists(atPath: marker.path) {
            return TodoLoadResult(failedPrimary: true)
        }

        // The legacy process may still have its very first save pending.
        guard !legacyAppRunning() else { throw TodoFileError.quitLegacyApp }
        for source in location.legacyFiles {
            let data = try Self.read(source)
            try Self.requireSupportedVersion(data)
            try copyPracticeProgress(from: source.deletingLastPathComponent())
            guard data != nil || Self.hasRecoveryFiles(at: source) else { continue }
            let result = TodoPersistence.load(from: source, data: data)
            guard let data, result.snapshot != nil else { return result }
            guard !legacyAppRunning(), try Self.read(source) == data else { throw TodoFileError.changed }
            try replace(with: data)
            guard try Self.read(location.fileURL) == data else { throw TodoFileError.changed }
            return result
        }
        return nil
    }

    private func copyPracticeProgress(from directory: URL) throws {
        let destination = location.fileURL.deletingLastPathComponent().appendingPathComponent("Onboarding")
        for name in ["courses-v2.json", "session-v1.json"] {
            let source = directory.appendingPathComponent("Onboarding/\(name)")
            let target = destination.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: source.path),
                  !FileManager.default.fileExists(atPath: target.path) else { continue }
            try Self.prepareDirectory(destination)
            try Data(contentsOf: source).write(to: target, options: .atomic)
        }
    }

    private static func read(_ url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    private static func requireSupportedVersion(_ bytes: Data?) throws {
        guard let data = bytes else { return }
        struct Header: Decodable { var version: Int? }
        if let header = try? JSONDecoder().decode(Header.self, from: data),
           let version = header.version, version > TodoSnapshot.currentVersion {
            throw TodoFileError.newerVersion
        }
    }

    static func hasRecoveryFiles(at url: URL) -> Bool {
        let directory = url.deletingLastPathComponent()
        return ["Backups", "Corrupt", "Conflicts"].contains {
            FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
        }
    }

    private func markInitialized() throws {
        if let marker = location.migrationMarker, !FileManager.default.fileExists(atPath: marker.path) {
            try Data().write(to: marker, options: .atomic)
        }
    }

    func validateExport(to destination: URL) throws {
        // A save panel can return an alias or a case variant of an existing file.
        let target = destination.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()
        let primaries = [location.fileURL] + location.legacyFiles
        let reserved = primaries + [lockURL, location.migrationMarker].compactMap { $0 }
        if reserved.contains(where: { $0.resolvingSymlinksInPath().path.lowercased() == target }) {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        for primary in primaries {
            let root = primary.deletingLastPathComponent().resolvingSymlinksInPath().path.lowercased()
            if ["backups", "corrupt", "conflicts", "onboarding"].contains(where: { target.hasPrefix(root + "/" + $0 + "/") }) {
                throw CocoaError(.fileWriteInvalidFileName)
            }
        }
    }

    /// Check the exact bytes we loaded, including absence, for non-cooperating writers.
    func checkUnchanged() throws {
        var held = stat(), current = stat()
        guard fstat(lock.fileDescriptor, &held) == 0, lstat(lockURL.path, &current) == 0,
              held.st_dev == current.st_dev, held.st_ino == current.st_ino else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard try Self.read(location.fileURL) == contents else { throw TodoFileError.changed }
    }

    mutating func replace(with data: Data) throws {
        try checkUnchanged()
        try data.write(to: location.fileURL, options: .atomic)
        let firstWrite = contents == nil
        contents = data
        if firstWrite { try markInitialized() }
    }

    static func prepareDirectory(_ directory: URL, allowAlias: Bool = false) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard !allowAlias else { return }
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
    }
}
