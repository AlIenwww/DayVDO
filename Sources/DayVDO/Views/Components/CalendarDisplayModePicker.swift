import SwiftUI

struct CalendarDisplayModePicker: View {
    @Binding var selection: String
    let animates: Bool
    let prepare: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pending: String?

    private let modes: [CalendarDisplayMode] = [.week, .month]

    var body: some View {
        Group {
            if #available(macOS 26.0, *) {
                picker.buttonSizing(.flexible)
            } else {
                picker
            }
        }
        .frame(width: LocalizedControlSizing.segmentedWidth(
            for: modes.map { title(for: $0) },
            minimumSegmentWidth: 48
        ))
        .task(id: pending) {
            guard let mode = pending, !Task.isCancelled else { return }
            // The native slide advances on the main thread. Leave its fast
            // first half free of grid layout, then switch during deceleration.
            // A second press cancels this task and keeps the current grid.
            let deadline = ContinuousClock.now + .milliseconds(190)
            prepare(mode)
            if #available(macOS 26.0, *), animates, !reduceMotion {
                do { try await Task.sleep(until: deadline, clock: .continuous) }
                catch { return }
            } else {
                await Task.yield()
            }
            guard !Task.isCancelled, pending == mode else { return }
            selection = mode
            pending = nil
        }
        .onChange(of: selection) { _, _ in pending = nil }
        .onDisappear { pending = nil }
    }

    private var picker: some View {
        let choice = Binding(get: { pending ?? selection }, set: { value in
            pending = value == selection ? nil : value
        })
        return Picker(L10n.string("日历视图"), selection: choice) {
            ForEach(modes, id: \.rawValue) { mode in
                Text(title(for: mode)).tag(mode.rawValue)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.large)
    }

    private func title(for mode: CalendarDisplayMode) -> String {
        L10n.string(mode == .week ? "周" : "月")
    }
}
