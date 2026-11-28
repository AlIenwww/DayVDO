import AVFoundation
import SwiftUI

struct TutorialSheet: View {
    @ObservedObject var guide: OnboardingSession
    @State private var selection: GuideCourse? = .tour
    @State private var choosingCourse = false
    var enterDayVDO: (() -> Void)? = nil
    let openPractice: (GuideCourse) -> Void

    var body: some View {
        let course = selection ?? .tour
        let offersChoice = enterDayVDO != nil && !choosingCourse
        HelpReferenceSheet(title: L10n.string("使用教程"), width: 720, height: 340, sidebarWidth: 194,
                           doneLabel: offersChoice ? "进入 DayVDO" : "完成",
                           beforeDismiss: offersChoice ? enterDayVDO : nil) {
            List(selection: $selection) {
                ForEach(GuideCourse.allCases, id: \.self) { lesson in
                    Text(L10n.string(lesson.title))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 3)
                        .tag(lesson)
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 6)
            .padding(.top, 8)
        } detail: {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.string(course.title))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                TutorialRecording(course: course)
            }
            .padding(16)
        } actions: {
            if offersChoice {
                Text(L10n.string("练习完成")).foregroundStyle(.secondary)
                Button(L10n.string("自己选择教程")) { choosingCourse = true }
            } else {
                Button(L10n.string(practiceAction(course))) { openPractice(course) }
            }
        }
    }

    private func practiceAction(_ course: GuideCourse) -> String {
        switch guide.status(course) {
        case .paused: "继续练习"
        case .completed: "再练一次"
        default: "开始练习"
        }
    }
}

private struct TutorialRecording: View {
    @Environment(\.colorScheme) private var colorScheme
    // The bundled recordings capture a 1080 × 720 DayVDO window.
    private static let recordingAspectRatio: CGFloat = 3.0 / 2.0
    let course: GuideCourse

    var body: some View {
        Group {
            if let url = course.recordingURL(dark: colorScheme == .dark) {
                TutorialPlayerView(url: url)
                    .id(url)
                    .aspectRatio(Self.recordingAspectRatio, contentMode: .fit)
                    .accessibilityHidden(true)
            } else {
                ContentUnavailableView(L10n.string("无法播放教程影片"), systemImage: "play.rectangle")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct TutorialPlayerView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> TutorialVideoSurface {
        let view = TutorialVideoSurface()
        view.play(url)
        return view
    }

    // The recording URL identifies the clip and its appearance.
    func updateNSView(_ view: TutorialVideoSurface, context: Context) {}

    static func dismantleNSView(_ view: TutorialVideoSurface, coordinator: ()) {
        view.stop()
    }
}

extension GuideCourse {
    @MainActor
    func recordingURL(dark: Bool) -> URL? {
        let baseName = "tutorial-\(rawValue)"
        if dark, let url = L10n.resources.url(forResource: baseName + "-dark", withExtension: "mp4") {
            return url
        }
        return L10n.resources.url(forResource: baseName, withExtension: "mp4")
    }
}

final class TutorialVideoSurface: NSView {
    private let video = AVPlayerLayer()
    private var readiness: NSKeyValueObservation?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        video.videoGravity = .resizeAspectFill
        video.actions = ["opacity": NSNull(), "bounds": NSNull(), "position": NSNull()]
        video.opacity = 0
        layer?.addSublayer(video)
    }

    required init?(coder: NSCoder) { nil }

    private(set) var looper: AVPlayerLooper?

    func stop() {
        video.player?.pause()
        looper?.disableLooping()
        looper = nil
        readiness?.invalidate()
        video.player = nil
    }

    func play(_ url: URL) {
        let player = AVQueuePlayer()
        player.allowsExternalPlayback = false
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        readiness?.invalidate()
        video.opacity = 0
        video.player = player
        player.play()
        readiness = video.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.video.opacity = self.video.isReadyForDisplay ? 1 : 0
            }
        }
    }

    override func layout() {
        super.layout()
        video.frame = bounds
    }
}
