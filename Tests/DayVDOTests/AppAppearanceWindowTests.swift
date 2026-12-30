import AppKit
import SwiftUI
import XCTest
@testable import DayVDO

@MainActor
final class AppAppearanceWindowTests: XCTestCase {
    func testSavedAppearanceIsAppliedBeforeFirstWindowWhileTasksLoadAsynchronously() async throws {
        let app = NSApplication.shared
        let previous = app.appearance
        defer { app.appearance = previous }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DayVDO-Startup-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("todos.json")
        for mode in AppearanceMode.allCases {
            var settings = AppSettings()
            settings.appearance = mode
            let data: [String: Any] = [
                "items": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(TodoItem(title: "Saved task")))],
                "settings": try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings))
            ]
            try JSONSerialization.data(withJSONObject: data).write(to: file)
            let store = TodoStore(fileURL: file, loadsAsynchronously: true)
            XCTAssertTrue(store.isInitialLoading)
            XCTAssertTrue(store.items.isEmpty)
            XCTAssertFalse(store.hasPendingPersistence, "Reading startup preferences must never save an empty task graph")
            let delegate = AppDelegate()
            delegate.store = store
            let expected = mode == .dark ? NSAppearance.Name.darkAqua : (mode == .light ? .aqua : nil)
            XCTAssertEqual(app.appearance?.name, expected)
            let window = makeWindow(Text("First frame"), probe: AppearanceProbe())
            XCTAssertEqual(window.effectiveAppearance.name, app.effectiveAppearance.name)
            for _ in 0..<100 where store.isInitialLoading { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertFalse(store.isInitialLoading)
            XCTAssertEqual(store.items.map(\.title), ["Saved task"])
            XCTAssertEqual(store.settings.appearance, mode)
            // This legacy fixture schedules a migration. Finish it before reusing the file for the next mode.
            let saved = await store.flushPersistence()
            XCTAssertTrue(saved)
            XCTAssertEqual(TodoPersistence.load(from: file).snapshot?.settings.appearance, mode)
            window.contentView = nil; window.close()
            delegate.store = nil
        }
    }

    func testDarkAndLightReturnToSystemAcrossExistingAndNewWindows() async throws {
        let app = NSApplication.shared
        let previous = app.appearance
        defer { app.appearance = previous }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DayVDO-Appearance-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TodoStore(fileURL: directory.appendingPathComponent("todos.json"))
        let delegate = AppDelegate()
        store.settings.appearance = .dark
        delegate.store = store
        XCTAssertEqual(app.appearance?.name, .darkAqua,
                       "Binding must apply the already loaded appearance immediately")

        let mainProbe = AppearanceProbe()
        let settingsProbe = AppearanceProbe()
        let navigation = AppNavigation(store: store)
        let main = makeWindow(ContentView().environmentObject(store).environmentObject(navigation), probe: mainProbe)
        let settings = makeWindow(SettingsView().environmentObject(store).environmentObject(navigation), probe: settingsProbe)
        defer {
            for window in [main, settings] { window.contentView = nil; window.close() }
            delegate.store = nil
        }
        for mode in [AppearanceMode.dark, .automatic, .light, .automatic, .dark, .light, .dark, .automatic] {
            store.settings.appearance = mode
            try await settle([main, settings])
            let expected: NSAppearance.Name
            switch mode {
            case .dark: expected = .darkAqua
            case .light: expected = .aqua
            case .automatic:
                XCTAssertNil(app.appearance, "Automatic must release the application override")
                expected = try XCTUnwrap(app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]))
            }
            for (window, probe) in [(main, mainProbe), (settings, settingsProbe)] {
                XCTAssertNil(window.appearance, "Windows must inherit the application appearance")
                XCTAssertEqual(window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), expected)
                XCTAssertEqual(window.contentView?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), expected)
                XCTAssertEqual(probe.scheme, expected == .darkAqua ? .dark : .light,
                               "SwiftUI content must agree with the native window after \(mode)")
            }
        }
        let newProbe = AppearanceProbe()
        let newWindow = makeWindow(Text("New window"), probe: newProbe)
        defer { newWindow.contentView = nil; newWindow.close() }
        try await settle([newWindow])
        XCTAssertEqual(newProbe.scheme, mainProbe.scheme,
                       "Windows opened after returning to automatic must inherit the same scheme")
        let saved = await store.flushPersistence()
        XCTAssertTrue(saved)
    }

    func testWorkspaceSnapshotHasABackgroundWithoutTheWindowFrame() async throws {
        _ = NSApplication.shared
        let store = TodoStore(practiceSnapshot: .init(items: [], projects: [], tags: [], settings: .init()))
        let content = ContentView(initialDestination: .all, browsingState: WorkspaceBrowsingState(isPractice: true))
            .environmentObject(store).environmentObject(AppNavigation(store: store))
        let window = makeWindow(content, probe: AppearanceProbe())
        defer { window.contentView = nil; window.close() }
        let view = try XCTUnwrap(window.contentView)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            try await settle([window])
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            for x in [image.pixelsWide / 3, image.pixelsWide / 2, image.pixelsWide * 3 / 4] {
                let pixel = try XCTUnwrap(image.colorAt(x: x, y: image.pixelsHigh / 2))
                XCTAssertEqual(pixel.alphaComponent, 1, accuracy: 0.01)
            }
        }
    }

    func testSidebarRestoresNativeHighlightAfterThemeReset() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DayVDO-Sidebar-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TodoStore(fileURL: directory.appendingPathComponent("todos.json"))
        let navigation = AppNavigation(store: store)
        let window = makeWindow(ContentView().environmentObject(store).environmentObject(navigation),
                                probe: AppearanceProbe())
        defer { window.contentView = nil; window.close() }
        try await settle([window])

        let table = try XCTUnwrap(sidebarTable(in: try XCTUnwrap(window.contentView)))
        let systemHighlight = table.selectionHighlightStyle
        XCTAssertNotEqual(systemHighlight, .none)

        store.settings.themeColor = TagColor(red: 0.45, green: 0.78, blue: 0.15)
        try await settle([window])
        XCTAssertEqual(table.selectionHighlightStyle, .none)
        XCTAssertEqual(table.selectedRow, 0)

        navigation.navigate(to: .settings)
        try await settle([window])
        XCTAssertEqual(table.selectedRow, 3)

        store.settings.themeColor = nil
        try await settle([window])
        XCTAssertEqual(table.selectionHighlightStyle, systemHighlight)
        XCTAssertEqual(table.selectedRow, 3)
        let saved = await store.flushPersistence()
        XCTAssertTrue(saved)
    }

    private func sidebarTable(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView, table.effectiveStyle == .sourceList { return table }
        return view.subviews.lazy.compactMap { self.sidebarTable(in: $0) }.first
    }

    private func makeWindow<Content: View>(_ content: Content, probe: AppearanceProbe) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content.overlay { SchemeObserver(probe: probe) })
        return window
    }

    private func settle(_ windows: [NSWindow]) async throws {
        for _ in 0..<12 {
            for window in windows { window.contentView?.layoutSubtreeIfNeeded(); window.displayIfNeeded() }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

@MainActor
private final class AppearanceProbe {
    var scheme: ColorScheme?
}

private struct SchemeObserver: View {
    @Environment(\.colorScheme) private var scheme
    let probe: AppearanceProbe

    var body: some View {
        Color.clear.allowsHitTesting(false)
            .onChange(of: scheme, initial: true) { _, value in probe.scheme = value }
    }
}
