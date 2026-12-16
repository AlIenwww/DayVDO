import AppKit
import AVKit
import SwiftUI
import XCTest
@testable import DayVDO

@MainActor
final class Settings090WindowTests: XCTestCase {
    func testRestoreWhileInSettingsCleansOnlyMissingProjectAndTagFilters() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DayVDO-Restore-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TodoStore(fileURL: directory.appendingPathComponent("todos.json"))
        let navigation = AppNavigation(store: store)
        navigation.settingsCategory = .data
        let retained = TodoProject(title: "Retained")
        let removed = TodoProject(title: "Removed")
        let tag = TaskTag(name: "Removed")
        store.upsertProject(retained)
        store.upsertProject(removed)
        store.upsertTag(tag)
        let browsing = WorkspaceBrowsingState()
        browsing.allTodosFilter.projectIDs = [retained.id, removed.id]
        browsing.allTodosFilter.tagIDs = [tag.id]
        browsing.allTodosFilter.statuses = [.inProgress]
        browsing.calendarFilter.tagIDs = [tag.id]
        browsing.calendarFilter.date = .today
        let host = NSHostingView(rootView: ContentView(initialDestination: .settings, browsingState: browsing)
            .environmentObject(store).environmentObject(navigation))
        let window = makeWindow(host)
        defer { window.contentView = nil; window.close() }
        try await settle(host)
        XCTAssertEqual(browsing.allTodosFilter.tagIDs, [tag.id])
        let item = TodoItem(title: "Visible", status: .inProgress, projectID: retained.id)
        try await store.restoreBackup(TodoSnapshot(items: [item], projects: [retained], tags: [], settings: AppSettings()))
        try await settle(host)
        XCTAssertEqual(browsing.allTodosFilter.projectIDs, [retained.id])
        XCTAssertTrue(browsing.allTodosFilter.tagIDs.isEmpty)
        XCTAssertEqual(browsing.allTodosFilter.statuses, [.inProgress])
        XCTAssertTrue(browsing.allTodosFilter.includes(item, showCompletedPreference: true))
        XCTAssertTrue(browsing.calendarFilter.tagIDs.isEmpty)
        XCTAssertEqual(browsing.calendarFilter.date, .today)
    }

    func testSettingsResizeAndLocalizeWithoutHorizontalScrolling() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DayVDO-Settings-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory); L10n.configure(language: .system) }
        let store = TodoStore(fileURL: directory.appendingPathComponent("todos.json"))
        let navigation = AppNavigation(store: store)
        let host = NSHostingView(rootView: SettingsView().environmentObject(store).environmentObject(navigation)
            .background(Color(nsColor: .windowBackgroundColor)))
        host.sizingOptions = []
        let window = makeWindow(host)
        defer { window.contentView = nil; window.close() }
        for language in [AppLanguage.simplifiedChinese, .english, .german] {
            store.settings.language = language
            for size in [NSSize(width: 820, height: 650), NSSize(width: 540, height: 468)] {
                window.setContentSize(size)
                for category in SettingsCategory.allCases {
                    navigation.settingsCategory = category
                    try await settle(host)
                    XCTAssertEqual(host.frame.width, size.width, accuracy: 1)
                    XCTAssertEqual(host.frame.height, size.height, accuracy: 1)
                    for scroll in descendants(host).compactMap({ $0 as? NSScrollView }) {
                        if let document = scroll.documentView {
                            XCTAssertLessThanOrEqual(document.frame.width, scroll.contentView.bounds.width + 2,
                                "Horizontal overflow: \(language) \(category) \(size)")
                        }
                    }
                    if [.general, .animation, .planning, .help, .about].contains(category) {
                        try capture(host, name: "settings-\(language.rawValue)-\(category.rawValue)-\(Int(size.width))")
                    }
                }
            }
        }
        let saved = await store.flushPersistence()
        XCTAssertTrue(saved)
    }

    func testGuideFitsMinimumWindowAndRestoresPracticeState() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DayVDO-GuideWindow-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory); L10n.configure(language: .system) }
        let store = TodoStore(fileURL: directory.appendingPathComponent("todos.json"))
        store.settings.language = .simplifiedChinese
        let navigation = AppNavigation(store: store)
        let guide = navigation.guide
        let host = NSHostingView(rootView: AppRootView(store: store, navigation: navigation, guide: guide))
        host.sizingOptions = []
        let window = makeWindow(host)
        defer { window.contentView = nil; window.close() }
        // The split view can impose a larger native minimum than requested.
        window.setContentSize(NSSize(width: 760, height: 468))
        try await settle(host)
        let mainWindowSize = host.bounds.size
        XCTAssertEqual(mainWindowSize.width, 760, accuracy: 1)
        guide.open()
        try await settle(host)
        if let sheet = window.attachedSheet?.contentView {
            try capture(sheet, name: "guide-welcome")
        }
        try capture(host, name: "guide-welcome-minimum")
        guide.startTour()
        try await settle(host)
        try capture(host, name: "guide-create-minimum")
        let practice = try XCTUnwrap(guide.practice)
        var item = practice.newItem(dueDate: guide.progress.day.date())
        item.title = "阅读 20 分钟"; item.estimatedMinutes = 20
        guide.bindDraft(item.id)
        practice.upsert(item)
        try await settle(host)
        window.setContentSize(mainWindowSize)
        try await settle(host)
        try capture(host, name: "guide-timeline-intro-minimum")
        XCTAssertNotNil(guide.locations.rect(.timeline, in: host))
        guide.acknowledgeTimeline()
        try await settle(host)
        try capture(host, name: "guide-schedule-minimum")
        XCTAssertEqual(host.bounds.width, mainWindowSize.width, accuracy: 1)
        XCTAssertEqual(host.bounds.height, mainWindowSize.height, accuracy: 1)
        XCTAssertGreaterThanOrEqual(descendants(host).compactMap { $0 as? NSScrollView }.count, 2,
                                    "Practice keeps the task list visible alongside the timeline")
        window.setContentSize(NSSize(width: 1080, height: 720))
        try await settle(host)
        try capture(host, name: "guide-schedule-default")
        XCTAssertNotNil(guide.locations.rect(.row(item.id), in: host), "The visible planning row must expose its window position")
        let block = DaySchedule(startDay: guide.progress.day, startMinute: 620, durationMinutes: 20, content: .todo(item.id))
        XCTAssertTrue(practice.upsertSchedule(block))
        guide.revealRequest += 1
        for _ in 0..<8 where guide.page != .calendar {
            window.update()
            try await settle(host)
        }
        try capture(host, name: "guide-calendar")
        XCTAssertEqual(guide.page, .calendar)
        XCTAssertFalse(guide.week)
        XCTAssertEqual(guide.progress.step, .calendarIntro)
        XCTAssertTrue(guide.close())
        XCTAssertEqual(navigation.currentDestination, .today)
        let saved = await store.flushPersistence()
        XCTAssertTrue(saved)
    }

    func testTutorialSheetAllowsNormalAppTermination() async throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("Requires the SwiftUI termination policy") }
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DayVDO-SettingsQuit-\(UUID())")
        let store = TodoStore(fileURL: folder.appendingPathComponent("todos.json"))
        let probe = SheetTerminationProbe()
        let host = NSHostingView(rootView: SheetTerminationHarness(probe: probe, guide: OnboardingSession(formal: store)))
        host.sizingOptions = []
        let window = makeWindow(host)
        defer { window.contentView = nil; window.close() }
        try await settle(host)
        probe.isPresented = true
        try await settle(host)
        let sheet = try XCTUnwrap(window.attachedSheet)
        XCTAssertFalse(sheet.preventsApplicationTerminationWhenModal)
        probe.isPresented = false
        try await settle(host)
    }

    func testTutorialWindowFitsVideoWithoutPlayerControls() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DayVDO-Tutorial-\(UUID())")
        let store = TodoStore(fileURL: folder.appendingPathComponent("todos.json"))
        let guide = OnboardingSession(formal: store)
        let host = NSHostingView(rootView: TutorialSheet(guide: guide) { _ in })
        host.sizingOptions = []
        let window = makeWindow(host)
        defer { window.contentView = nil; window.close() }
        try await settle(host)
        let views = descendants(host)
        XCTAssertFalse(views.contains { $0 is AVPlayerView })
        let video = try XCTUnwrap(views.flatMap { $0.layer?.sublayers ?? [] }
            .compactMap { $0 as? AVPlayerLayer }.first)
        let clip = try XCTUnwrap(video.superlayer)
        XCTAssertNotNil(video.player?.currentItem)
        XCTAssertFalse(try XCTUnwrap(video.player).allowsExternalPlayback)
        XCTAssertEqual(video.videoGravity, .resizeAspectFill)
        XCTAssertTrue(clip.masksToBounds)
        XCTAssertGreaterThan(clip.bounds.height, 1)
        XCTAssertEqual(clip.bounds.width / clip.bounds.height, 1.5, accuracy: 0.01)
        XCTAssertEqual(video.frame, clip.bounds)
        XCTAssertEqual(video.opacity, video.isReadyForDisplay ? 1 : 0)
    }

    private func makeWindow(_ host: NSView) -> NSWindow {
        let window = SettingsTestWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 650),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setContentSize(NSSize(width: 820, height: 650))
        window.presentForTesting()
        return window
    }
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func settle(_ host: NSView) async throws {
        for _ in 0..<5 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
        }
    }
    private func capture(_ host: NSView, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["DAYVDO_CAPTURE_DIR"] else { return }
        let url = URL(fileURLWithPath: folder)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url.appendingPathComponent(name + ".png"))
    }
}

@MainActor
private final class SheetTerminationProbe: ObservableObject {
    @Published var isPresented = false
}

private struct SheetTerminationHarness: View {
    @ObservedObject var probe: SheetTerminationProbe
    let guide: OnboardingSession

    var body: some View {
        Color.clear.sheetAllowingAppTermination(isPresented: $probe.isPresented) {
            TutorialSheet(guide: guide) { _ in }
        }
    }
}

// A locked/offscreen desktop can report a zero-height visible screen. Keep the
// requested content size so these tests actually exercise the intended viewport.
@MainActor
private final class SettingsTestWindow: DayVDOTestWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
