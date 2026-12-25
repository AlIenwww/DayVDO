import Foundation

struct AppDataLocation: Sendable {
    let fileURL: URL
    let legacyFiles: [URL]
    let migrationMarker: URL?

    static var standard: AppDataLocation {
        AppDataLocation(applicationSupport: FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        )[0])
    }

    // The directory identifies the protected store, independent of the JSON format.
    init(applicationSupport: URL) {
        let root = applicationSupport.appendingPathComponent("DayVDO", isDirectory: true)
        fileURL = root.appendingPathComponent("Data/todos.json")
        legacyFiles = [
            root.appendingPathComponent("todos.json"),
            applicationSupport.appendingPathComponent("Daymark/todos.json")
        ]
        migrationMarker = root.appendingPathComponent(".data-initialized")
    }

    // Explicit test and compatibility paths must never discover real user data.
    init(fileURL: URL) {
        self.fileURL = fileURL
        legacyFiles = []
        migrationMarker = nil
    }

    /// Compatibility builds must also be isolated in Release and on another Mac.
    static func isolatedTestingURL(bundleIdentifier: String?, enabled: Bool, applicationSupport: URL) -> URL? {
        guard enabled, let bundleIdentifier,
              bundleIdentifier.hasPrefix("com.wuyuchen.DayVDO.CompatibilityTest."),
              !bundleIdentifier.contains("/"), !bundleIdentifier.contains("\\") else { return nil }
        return applicationSupport.appendingPathComponent(bundleIdentifier, isDirectory: true)
            .appendingPathComponent("todos.json")
    }
}
