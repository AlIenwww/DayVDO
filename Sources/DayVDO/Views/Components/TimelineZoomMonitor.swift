import AppKit
import QuartzCore
import SwiftUI

/// Collect incremental trackpad events between display frames. The same frame
/// sets both the document scale and the offset for its original center minute.
struct TimelineZoomMonitor: NSViewRepresentable {
    let day: LocalDay
    let enabled: Bool
    let animated: Bool
    @Binding var zooming: Bool
    @Binding var hourHeight: CGFloat
    let viewportHeight: CGFloat
    let offset: () -> CGFloat
    let scroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> ZoomInputView { ZoomInputView() }

    func updateNSView(_ view: ZoomInputView, context: Context) {
        view.configure(self)
    }

    static func dismantleNSView(_ view: ZoomInputView, coordinator: ()) {
        view.stopMonitoring()
    }

    final class ZoomInputView: NSView {
        private var config: TimelineZoomMonitor?
        private var monitor: Any?
        private var link: CADisplayLink?
        private var timer: Timer?
        private var anchor: TimelineZoomAnchor?
        private var recentPinch: (anchor: TimelineZoomAnchor, time: CFTimeInterval)?
        private var lastFrameTime: CFTimeInterval?
        private var target: CGFloat = 0
        private var pinching = false

        func configure(_ config: TimelineZoomMonitor) {
            if self.config?.day != config.day || !config.enabled {
                reset()
            }
            self.config = config
        }

        override func viewDidHide() {
            super.viewDidHide()
            // A cached week stays attached and never receives the pinch end.
            reset()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .scrollWheel]) { [weak self] event in
                self?.route(event) == true ? nil : event
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func route(_ event: NSEvent) -> Bool {
            guard let config, config.enabled, let window, window === event.window,
                  !isHiddenOrHasHiddenAncestor, config.viewportHeight > 0 else { return false }
            let inside = visibleRect.contains(convert(event.locationInWindow, from: nil))
            if event.type == .scrollWheel {
                guard inside else { return false }
                // Consume competing inertia only while zoom owns the offset.
                // Toggling scrollDisabled can leave a hosted week locked.
                guard event.modifierFlags.contains(.control) else {
                    recentPinch = nil
                    return anchor != nil
                }
                guard abs(event.scrollingDeltaY) > 0.01 else { return false }
                zoom(event.scrollingDeltaY, event.hasPreciseScrollingDeltas)
                return true
            }
            guard event.type == .magnify else { return false }
            let ended = !event.phase.isDisjoint(with: [.ended, .cancelled])
            guard pinching || (inside && !ended) else { return false }
            pinching = !ended && !event.phase.isEmpty
            let delta = event.magnification
            if delta.isFinite, delta != 0, !event.phase.contains(.cancelled) {
                begin(config, pinch: true)
                // Reverse from the rendered scale, never from an outstanding
                // target on the other side of the user's fingers.
                let current = config.hourHeight
                let base = (target - current) * delta < 0 ? current : target
                target = TimelineZoomPolicy.clampedHourHeight(base * (1 + delta))
            }
            if anchor != nil { scheduleFrame() }
            return true
        }

        func zoom(_ delta: CGFloat, _ precise: Bool) {
            guard let config, config.enabled, delta.isFinite else { return }
            begin(config)
            target = TimelineZoomPolicy.clampedHourHeight(target + delta * (precise ? 0.8 : 8))
            scheduleFrame()
        }

        private func begin(_ config: TimelineZoomMonitor, pinch: Bool = false) {
            guard anchor == nil else { return }
            target = config.hourHeight
            let offset = config.offset()
            // At the top or bottom, the requested center may lie outside the
            // clip. A quick regrip must keep that minute, even if the previous
            // pinch has already finished. Scrolling always starts a new anchor.
            if pinch, let previous = recentPinch, CACurrentMediaTime() - previous.time < 0.2,
               abs(previous.anchor.viewportY - config.viewportHeight / 2) < 1,
               abs(TimelineZoomPolicy.scrollOffset(keeping: previous.anchor, hourHeight: target,
                                                    viewportHeight: config.viewportHeight) - offset) < 1 {
                anchor = previous.anchor
            } else {
                anchor = TimelineZoomPolicy.anchor(scrollOffset: offset, viewportHeight: config.viewportHeight,
                                                   hourHeight: target)
            }
            recentPinch = nil
            config.zooming = true
        }

        private func scheduleFrame() {
            if let link {
                if link.isPaused { link.isPaused = false }
                return
            }
            guard timer == nil else { return }
            // Complete a burst even when the window loses focus mid-gesture.
            if let screen = window?.screen {
                let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
                self.link = link
                link.add(to: .main, forMode: .common)
            } else {
                let timer = Timer(timeInterval: 1.0 / 60, target: self, selector: #selector(tick(_:)),
                                  userInfo: nil, repeats: true)
                self.timer = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        }

        @objc private func tick(_ sender: AnyObject) {
            guard let config, let anchor else { reset(); return }
            let now = CACurrentMediaTime()
            let nominal = (sender as? CADisplayLink).map { $0.targetTimestamp - $0.timestamp } ?? 1.0 / 60
            let interval = lastFrameTime.map { now - $0 } ?? nominal
            lastFrameTime = now
            let fps = Int((1 / max(1.0 / 120, interval)).rounded())
            let current = config.hourHeight
            let next = config.animated
                ? TimelineZoomPolicy.nextFrame(current: current, target: target, framesPerSecond: fps)
                : target
            if next != current {
                let y = TimelineZoomPolicy.scrollOffset(keeping: anchor, hourHeight: next,
                                                        viewportHeight: config.viewportHeight)
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    config.hourHeight = next
                    config.scroll(y)
                }
            }
            guard next == target else { return }
            if pinching, let link {
                // Reuse the same display link, without polling stationary fingers.
                link.isPaused = true
                lastFrameTime = nil
                return
            }
            stopFrames()
            if !pinching {
                recentPinch = (anchor, now)
                self.anchor = nil
                config.zooming = false
            }
        }

        private func stopFrames() {
            lastFrameTime = nil
            link?.invalidate()
            link = nil
            timer?.invalidate()
            timer = nil
        }

        private func reset() {
            stopFrames()
            // SwiftUI can detach the view during a gesture (for example when
            // changing weeks). Release its scroll lock outside the view update.
            if anchor != nil, let config {
                Task { @MainActor [weak self] in
                    if self?.anchor == nil { config.zooming = false }
                }
            }
            anchor = nil
            recentPinch = nil
            pinching = false
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            reset()
        }
    }
}

/// When the document shrinks past the old clip origin, AppKit can pin the
/// viewport to the new bottom before SwiftUI applies its scroll command.
/// Put the clip inside the new bounds before that layout pass.
struct TimelineZoomClip: NSViewRepresentable {
    let view: Anchor
    func makeNSView(context: Context) -> Anchor { view }
    func updateNSView(_ view: Anchor, context: Context) {}

    final class Anchor: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func prepareForZoom(to offset: CGFloat) {
            guard let scroll = enclosingScrollView else { return }
            let clip = scroll.contentView
            let y = offset - scroll.contentInsets.top
            // When enlarging, SwiftUI may not have installed the taller document yet.
            guard abs(y - clip.bounds.minY) > 0.25,
                  y + clip.bounds.height <= (scroll.documentView?.bounds.height ?? 0) + scroll.contentInsets.bottom + 0.5
            else { return }
            clip.scroll(to: CGPoint(x: clip.bounds.minX, y: y))
            scroll.reflectScrolledClipView(clip)
        }
    }
}
