#if os(macOS)
import AppKit
import XCTest

/// Two fingers on a trackpad, made up, a report for every frame of a 120 Hz screen (round 45, brief 241).
///
/// On a Mac the fingers' reports go to a thread of AppKit's own (`NSScrollingBehaviorConcurrentVBL`), which moves the list at every
/// refresh of the screen and asks the main thread to follow; reports that a test sends through the app's queue never get there. So a
/// frame here is what the main thread is asked for: the clip view is put where that thread would have it, everything is laid out, drawn
/// and committed, and then the main thread has the rest of the frame for what it still finds to do.
///
/// The next frame begins when the app has nothing more to do, and not before 1/120 s has gone by. So a busy Mac makes a run longer and
/// changes no number: the time that counts is what the processor worked for the main thread (`CLOCK_THREAD_CPUTIME_ID`), never the
/// clock. What this does not show is the screen itself; `LiveScroll` runs AppKit's own machinery at its own pace.
@MainActor
final class ScrollPlayer {
    struct Report {
        /// How far the content is asked to go, in points: down the list is more than 0.
        var way: CGFloat = 0
        var isGlide = false
        /// The fingers come down with this one, or the scroll is over with it.
        var begins = false
        var ends = false
    }

    /// What one report cost.
    struct Frame {
        let asked: CGFloat
        let isGlide: Bool
        /// Milliseconds of the main thread until everything was laid out and committed.
        var frame = 0.0
        /// All that it worked until the next report.
        var work = 0.0
        /// The longest stretch without looking for the next event.
        var longest = 0.0
    }

    // MARK: Gestures

    /// Fingers that pull the list `peak` points a frame at the fastest and let go: `held` frames, then the glide, which loses `loss` of its
    /// speed each frame until it is over or `glides` frames are.
    static func flick(_ peak: Double, held: Int = 8, glides: Int = 400, loss: Double = 0.025) -> [Report] {
        var reports: [Report] = []
        for step in 0..<held { reports.append(Report(way: (peak * min(1, Double(step + 1) / Double(max(1, held - 2)))).rounded(), begins: step == 0)) }
        var speed = peak, rest = 0.0
        for _ in 0..<glides {
            speed *= 1 - loss
            guard abs(speed) >= 0.5 else { break }
            let way = (speed + rest).rounded()
            rest = speed + rest - way
            reports.append(Report(way: way, isGlide: true))
        }
        reports[reports.count - 1].ends = true
        return reports
    }

    /// Fingers that go with the list at an even pace.
    static func pull(_ way: CGFloat, frames: Int) -> [Report] {
        (0..<frames).map { Report(way: way, begins: $0 == 0, ends: $0 == frames - 1) }
    }

    // MARK: Playing

    static let frame = 1.0 / 120
    private static var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }
    /// What the processor has worked for this thread so far, in milliseconds.
    static var worked: Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000 }

    private let scroll: NSScrollView
    private var reports: ArraySlice<Report> = []
    private(set) var frames: [Frame] = []
    private var current: Frame?
    private var mark = 0.0
    private var isDrawn = false
    private var due: TimeInterval = 0
    private var timer: CFRunLoopTimer?
    private var each: (Int) -> Void = { _ in }

    init(_ scroll: NSScrollView) { self.scroll = scroll }

    /// Plays `reports` and then `rest` seconds of nothing. `each` is told after every frame, once it is on its way to the screen, and its
    /// own time is not counted.
    func play(_ reports: [Report], rest: TimeInterval = 0, each: @escaping (Int) -> Void = { _ in }) -> [Frame] {
        self.reports = reports[...] + ArraySlice(Array(repeating: Report(), count: Int(rest / Self.frame)))
        self.each = each
        frames = []
        current = nil
        due = Self.clock
        // Core Animation commits in an observer of order 2,000,000.
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_000_001) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.hasNothingToDo() }
        }
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 1e6, 1e6, 0, 0) { _ in }
        self.timer = timer
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        CFRunLoopAddTimer(CFRunLoopGetMain(), timer, .commonModes)
        defer {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
            CFRunLoopTimerInvalidate(timer)
            self.timer = nil
        }
        let count = self.reports.count
        EventLoop.turn(0.02, once: { [self] in current == nil && frames.count == count })
        return frames
    }

    private func hasNothingToDo() {
        let now = Self.worked
        defer { mark = Self.worked }
        guard var frame = current else { return begin() }
        guard isDrawn else { return }
        let stretch = now - mark
        frame.work += stretch
        frame.longest = max(frame.longest, stretch)
        if frame.frame == 0 { frame.frame = frame.work }
        current = frame
        guard Self.clock >= due else { return }
        frames.append(frame)
        current = nil
        each(frames.count - 1)
        begin()
    }

    private func begin() {
        guard let report = reports.popFirst() else { return }
        current = Frame(asked: report.way, isGlide: report.isGlide)
        isDrawn = false
        due = max(due + Self.frame, Self.clock)
        if let timer { CFRunLoopTimerSetNextFireDate(timer, CFAbsoluteTimeGetCurrent() + max(0.0002, due - Self.clock)) }
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { [weak self] in
            MainActor.assumeIsolated { self?.show(report) }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    private func show(_ report: Report) {
        isDrawn = true
        let center = NotificationCenter.default, clip = scroll.contentView
        if report.begins { center.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll) }
        if report.way != 0 {
            var there = clip.bounds
            there.origin.y += report.way
            clip.scroll(to: clip.constrainBoundsRect(there).origin)
            scroll.reflectScrolledClipView(clip)
            center.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        }
        if report.ends { center.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll) }
        scroll.window?.contentView?.layoutSubtreeIfNeeded()
        scroll.window?.displayIfNeeded()
        CATransaction.flush()
    }
}

/// AppKit's own live scroll (`_automateLiveScroll`, what it tests itself with): the thread that follows the fingers moves the list `step`
/// points at every refresh, from one place to another and back, and the main thread follows as well as it can.
@MainActor
enum LiveScroll {
    struct Beat {
        let time: TimeInterval
        let offset: CGFloat
        /// Milliseconds of the main thread since the last one.
        let work: Double
    }

    /// The moments at which the main thread had caught up with the list, for as long as the scroll took.
    static func run(_ scroll: NSScrollView, from: CGFloat, to: CGFloat, step: CGFloat, laps: Int = 1, each: @escaping () -> Void = {}) -> [Beat] {
        let defaults = UserDefaults.standard
        let settings: [String: Any] = ["NSScrollViewLiveScrollMinValue": Double(from), "NSScrollViewLiveScrollMaxValue": Double(to),
                                       "NSScrollViewLiveScrollStepSize": Double(step), "NSScrollViewLiveScrollLaps": laps]
        for (name, value) in settings { defaults.set(value, forKey: name) }
        defer { for name in settings.keys { defaults.removeObject(forKey: name) } }
        var beats: [Beat] = [], hasEnded = false, last = ScrollPlayer.worked
        let clip = scroll.contentView
        clip.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        let tokens = [
            center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { _ in
                MainActor.assumeIsolated {
                    let now = ScrollPlayer.worked
                    beats.append(Beat(time: CACurrentMediaTime(), offset: clip.bounds.minY, work: now - last))
                    each()
                    last = ScrollPlayer.worked
                }
            },
            center.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: scroll, queue: nil) { _ in hasEnded = true },
        ]
        defer { tokens.forEach(center.removeObserver) }
        scroll.perform(NSSelectorFromString("_automateLiveScroll"))
        let limit = CACurrentMediaTime() + 120
        while !hasEnded, CACurrentMediaTime() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        return beats
    }
}

extension [Double] {
    /// The value that `part` of them do not go over (0.5: the median).
    func at(_ part: Double) -> Double {
        isEmpty ? 0 : sorted()[Swift.min(count - 1, Int((Double(count) * part).rounded(.down)))]
    }
}
#endif
