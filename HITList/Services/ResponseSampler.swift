#if DEBUG || RESPONSE_PROBE
import Foundation
import Darwin

/// Whose code the main thread is in, asked from inside the app (round 46, brief 248): a thread of its own stops the main one for some
/// twenty microseconds every half a millisecond, writes down where it stands and lets it go on. Nothing attaches to the process, so macOS asks
/// for no password, as it does for `sample`, `lldb` and Instruments since 27.3.1. For the probe's runs alone (`ResponseTaps`).
///
/// Between the stop and the go nothing is allocated and no lock is taken: the main thread may hold any of them.
final class ResponseSampler: @unchecked Sendable {
    private static let deepest = 220
    private let most: Int
    private let every: useconds_t
    private let frames: UnsafeMutablePointer<UInt>
    private let depths: UnsafeMutablePointer<Int32>
    private let times: UnsafeMutablePointer<Double>
    private var count = 0
    private var isOver = false
    private let lock = NSLock()
    private let main: thread_t
    private let stack: ClosedRange<UInt>
    private var thread: Thread?
    private let ended = DispatchSemaphore(value: 0)

    /// On the main thread. `seconds`: no longer than that.
    init(seconds: Double, every: useconds_t = 500) {
        self.every = every
        most = Int(seconds * 1_000_000 / Double(every)) + 1
        frames = .allocate(capacity: most * Self.deepest)
        depths = .allocate(capacity: most)
        times = .allocate(capacity: most)
        main = mach_thread_self()
        let top = UInt(bitPattern: pthread_get_stackaddr_np(pthread_self())), size = UInt(pthread_get_stacksize_np(pthread_self()))
        stack = (top - size)...top
    }

    deinit {
        frames.deallocate()
        depths.deallocate()
        times.deallocate()
        mach_port_deallocate(mach_task_self_, main)
    }

    func start() {
        let thread = Thread { [self] in
            while count < most, !lock.withLock({ isOver }) {
                take()
                usleep(every)
            }
            ended.signal()
        }
        thread.qualityOfService = .userInteractive
        thread.start()
        self.thread = thread
    }

    func stop() {
        lock.withLock { isOver = true }
        ended.wait()
    }

    private func take() {
        #if arch(arm64)
        let place = frames + count * Self.deepest
        var state = arm_thread_state64_t(), depth = 0
        var size = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let time = ProcessInfo.processInfo.systemUptime
        guard thread_suspend(main) == KERN_SUCCESS else { return }
        let read = withUnsafeMutablePointer(to: &state) {
            $0.withMemoryRebound(to: natural_t.self, capacity: Int(size)) { thread_get_state(main, ARM_THREAD_STATE64, $0, &size) }
        }
        if read == KERN_SUCCESS {
            place[0] = Self.plain(UInt(state.__pc))
            depth = 1
            var frame = UInt(state.__fp)
            while depth < Self.deepest, frame & 7 == 0, stack.contains(frame), stack.contains(frame + 16) {
                let words = UnsafePointer<UInt>(bitPattern: frame)!
                let back = Self.plain(words[1]), next = Self.plain(words[0])
                guard back > 4096 else { break }
                place[depth] = back
                depth += 1
                guard next > frame else { break }
                frame = next
            }
        }
        thread_resume(main)
        guard depth > 0 else { return }
        depths[count] = Int32(depth)
        times[count] = time
        count += 1
        #endif
    }

    /// Without the signature that the system's own code puts into an address.
    private static func plain(_ address: UInt) -> UInt { address & 0x0000_7FFF_FFFF_FFFF }

    // MARK: - What it says

    private struct Name {
        let text: String
        let isOurs: Bool
    }

    private static func name(_ address: UInt) -> Name {
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0 else { return Name(text: "?", isOurs: false) }
        let image = info.dli_fname.map { URL(filePath: String(cString: $0)).lastPathComponent } ?? "?"
        let isOurs = image.hasPrefix("HITList")
        guard let symbol = info.dli_sname else { return Name(text: "[\(image)]", isOurs: isOurs) }
        let text = Self.demangled(symbol)
        return Name(text: isOurs ? text : "\(text) [\(image)]", isOurs: isOurs)
    }

    private static func demangled(_ symbol: UnsafePointer<CChar>) -> String {
        let raw = String(cString: symbol)
        guard let words = swiftDemangle(symbol, UInt(strlen(symbol)), nil, nil, 0) else { return raw }
        defer { free(words) }
        return String(cString: words).replacingOccurrences(of: "HITList.", with: "").replacingOccurrences(of: "SwiftUI.", with: "").replacingOccurrences(of: "Swift.", with: "")
    }

    private final class Node {
        var count = 0
        var below: [String: Node] = [:]
    }

    /// The main thread's work between two moments (`systemUptime`), as a tree: the share of each function with all that it called, those under
    /// `least` milliseconds left out. A sample that waits for the next event counts for nothing.
    func report(from: Double = 0, to: Double = .infinity, least: Double = 3, deepest: Int = 60) -> String {
        var names: [UInt: Name] = [:]
        func named(_ address: UInt) -> Name {
            if let known = names[address] { return known }
            let new = Self.name(address)
            names[address] = new
            return new
        }
        let each = Double(every) / 1000 * 1.15 // what a round really takes, its own work with it
        var busy = 0, ours: [String: Int] = [:], all: [String: Int] = [:]
        let root = Node()
        var spent = 0.0
        for sample in 0..<count where times[sample] >= from && times[sample] <= to {
            let depth = Int(depths[sample]), place = frames + sample * Self.deepest
            let top = named(place[0]).text
            if top.contains("mach_msg") || top.contains("__ulock_wait") && depth < 8 {
                // Asleep in the loop, not waiting for an answer inside of some work.
                let caller = depth > 4 ? (1...4).map { named(place[$0]).text }.joined() : ""
                if caller.contains("CFRunLoopServiceMachPort") { continue }
            }
            busy += 1
            spent += each
            var node = root, seen: Set<String> = []
            for index in stride(from: depth - 1, through: 0, by: -1) {
                // A return address is the one after the call.
                let what = named(index == 0 ? place[0] : place[index] - 4)
                if seen.insert(what.text).inserted {
                    all[what.text, default: 0] += 1
                    if what.isOurs { ours[what.text, default: 0] += 1 }
                }
                let next = node.below[what.text] ?? Node()
                next.count += 1
                node.below[what.text] = next
                node = next
            }
        }
        func ms(_ count: Int) -> Double { Double(count) * each }
        var lines = [String(format: "%d samples at work, about %.0f ms", busy, spent), "-- ours, with all they called:"]
        for (name, count) in ours.sorted(by: { $0.value > $1.value }).prefix(70) where ms(count) >= least { lines.append(String(format: "%7.1f  %@", ms(count), String(name.prefix(230)))) }
        lines.append("-- anybody's, with all they called:")
        for (name, count) in all.sorted(by: { $0.value > $1.value }).prefix(110) where ms(count) >= least { lines.append(String(format: "%7.1f  %@", ms(count), String(name.prefix(230)))) }
        lines.append("-- the tree:")
        func walk(_ node: Node, _ depth: Int) {
            for (name, next) in node.below.sorted(by: { $0.value.count > $1.value.count }) where ms(next.count) >= least {
                // A chain of one is told by its ends.
                var end = next, last = name, skipped = 0
                while end.below.count == 1, let only = end.below.first, only.value.count == end.count, !only.key.contains("HITList"), skipped < 400 {
                    end = only.value
                    last = only.key
                    skipped += 1
                }
                lines.append(String(format: "%7.1f %@%@", ms(next.count), String(repeating: " ", count: min(depth, 50)), String(name.prefix(190)) + (skipped > 0 ? "  … \(skipped) … \(last.prefix(150))" : "")))
                if depth < deepest { walk(end, depth + 1) }
            }
        }
        walk(root, 0)
        return lines.joined(separator: "\n")
    }
}

@_silgen_name("swift_demangle")
private func swiftDemangle(_ name: UnsafePointer<CChar>?, _ length: UInt, _ buffer: UnsafeMutablePointer<CChar>?, _ size: UnsafeMutablePointer<UInt>?, _ flags: UInt32) -> UnsafeMutablePointer<CChar>?
#endif
