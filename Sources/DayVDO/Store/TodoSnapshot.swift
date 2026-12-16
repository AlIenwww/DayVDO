import Foundation

struct TodoSnapshot: Codable, Sendable, Equatable {
    static let currentVersion = 5
    static let continuousDateVersion = 4

    // Debug builds and 1.0.1 share a directory. Do not upgrade a file
    // merely because the app supports a newer format.
    static func storageVersion(for items: [TodoItem]) -> Int {
        items.contains(where: \.requiresMultiDateFormat) ? currentVersion : continuousDateVersion
    }

    var version: Int
    var items: [TodoItem] {
        didSet { version = Self.storageVersion(for: items) }
    }
    var projects: [TodoProject]
    var tags: [TaskTag]
    var settings: AppSettings
    var schedules: [DaySchedule]

    private enum CodingKeys: String, CodingKey {
        case version
        case items
        case projects
        case tags
        case settings
        case schedules
    }

    init(
        items: [TodoItem],
        projects: [TodoProject],
        tags: [TaskTag],
        settings: AppSettings,
        schedules: [DaySchedule] = []
    ) {
        version = Self.storageVersion(for: items)
        self.items = items
        self.projects = projects
        self.tags = tags
        self.settings = settings
        self.schedules = schedules
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = container.contains(.version) ? try container.decode(Int.self, forKey: .version) : 1
        guard (1...Self.currentVersion).contains(version) else {
            throw DecodingError.dataCorruptedError(
                forKey: .version,
                in: container,
                debugDescription: "Unsupported DayVDO data version \(version)"
            )
        }
        // Every format stores items. Older formats can omit fields added in later versions.
        items = try container.decode([TodoItem].self, forKey: .items)
        if version == 1 {
            projects = try container.decodeIfPresent([TodoProject].self, forKey: .projects) ?? []
            tags = try container.decodeIfPresent([TaskTag].self, forKey: .tags) ?? []
            settings = try container.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
        } else {
            projects = try container.decode([TodoProject].self, forKey: .projects)
            tags = try container.decode([TaskTag].self, forKey: .tags)
            settings = try container.decode(AppSettings.self, forKey: .settings)
        }
        if version < 3 {
            schedules = try container.decodeIfPresent([DaySchedule].self, forKey: .schedules) ?? []
        } else {
            schedules = try container.decode([DaySchedule].self, forKey: .schedules)
        }
        guard schedules.allSatisfy(\.isValid),
              items.allSatisfy(\.hasValidDateRange),
              Set(schedules.map(\.id)).count == schedules.count,
              Set(items.map(\.id)).count == items.count,
              Set(projects.map(\.id)).count == projects.count,
              Set(tags.map(\.id)).count == tags.count else {
            throw DecodingError.dataCorruptedError(forKey: .schedules, in: container, debugDescription: "Invalid schedule or duplicate identifier")
        }
    }
}

/// Resolve links once so the restore preview, the file and the store agree.
struct ResolvedTodoSnapshot: Sendable {
    let snapshot: TodoSnapshot
    let skippedSchedules: Int
    let clearedLinks: Int

    init(_ source: TodoSnapshot) {
        var result = source
        result.version = TodoSnapshot.storageVersion(for: source.items)
        let tagIDs = Set(source.tags.map(\.id))
        let projectIDs = Set(source.projects.map(\.id))
        let itemIDs = Set(source.items.map(\.id))
        var links = 0
        for (index, project) in source.projects.enumerated() {
            if let id = project.tagID, !tagIDs.contains(id) {
                result.projects[index].tagID = nil
                links += 1
            }
        }
        for (index, item) in source.items.enumerated() {
            if let id = item.projectID, !projectIDs.contains(id) {
                result.items[index].projectID = nil
                result.items[index].projectSortOrder = nil
                links += 1
            }
            if let id = item.tagID, !tagIDs.contains(id) {
                result.items[index].tagID = nil
                links += 1
            }
        }
        result.schedules.removeAll { schedule in
            guard let id = schedule.todoID else { return false }
            return !itemIDs.contains(id)
        }
        snapshot = result
        skippedSchedules = source.schedules.count - result.schedules.count
        clearedLinks = links
    }
}

struct TodoLoadResult: Sendable {
    var snapshot: TodoSnapshot?
    var recoverySnapshot: TodoSnapshot?
    var recoveryDate: Date?
    var failedPrimary = false
}

