#if os(macOS)
import Darwin
import Foundation

/// Where the main thread is, noted by itself a thousand times a second (round 45, brief 241): what Instruments' Time Profiler tells, for a
/// Mac on which nobody can let a profiler in. No other process looks into this one: a thread of its own sends the main thread a signal,
/// and the main thread writes down its own call stack.
///
/// For measurements only: the notes are taken in a signal's handler, into memory that is there before.
enum MainThreadNotes {
    private static let depth = 96, most = 60_000
    nonisolated(unsafe) private static var stacks = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 0)
    nonisolated(unsafe) private static var lengths = UnsafeMutablePointer<Int32>.allocate(capacity: 0)
    /// How many there are. Put back to what it was, the ones since then are forgotten.
    nonisolated(unsafe) static var taken = 0
    nonisolated(unsafe) private static var isTaking = false

    /// The call tree of what `work` had the main thread do: a line for each place that `least` of the time was spent in, chains of single
    /// callers folded into one. `below`: begin at the uppermost place whose name holds this.
    @MainActor static func take(least: Double = 0.03, below: String? = nil, _ work: () -> Void) -> [String] {
        stacks = .allocate(capacity: depth * most)
        lengths = .allocate(capacity: most)
        taken = 0
        isTaking = true
        signal(SIGPROF) { _ in
            guard MainThreadNotes.isTaking, MainThreadNotes.taken < MainThreadNotes.most else { return }
            let at = MainThreadNotes.taken
            MainThreadNotes.lengths[at] = backtrace(MainThreadNotes.stacks + at * MainThreadNotes.depth, Int32(MainThreadNotes.depth))
            MainThreadNotes.taken = at + 1
        }
        let main = pthread_self()
        nonisolated(unsafe) let thread = main
        let ticker = Thread {
            var last = 0.0
            while isTaking {
                usleep(1000)
                // Only while it works: a thread that waits for the next event is no news.
                let now = busy(thread)
                if now != last { pthread_kill(thread, SIGPROF) }
                last = now
            }
        }
        ticker.qualityOfService = .userInteractive
        ticker.start()
        work()
        isTaking = false
        usleep(5000)
        signal(SIGPROF, SIG_IGN)
        defer { stacks.deallocate(); lengths.deallocate() }
        return tree(least: least, below: below)
    }

    private static func busy(_ thread: pthread_t) -> Double {
        var info = thread_basic_info(), count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(pthread_mach_thread_np(thread), thread_flavor_t(THREAD_BASIC_INFO), $0, &count) } }
        return Double(info.user_time.seconds + info.system_time.seconds) + Double(info.user_time.microseconds + info.system_time.microseconds) / 1e6
    }

    private final class Place {
        var count = 0
        var next: [String: Place] = [:]
    }

    private static func tree(least: Double, below: String?) -> [String] {
        var names: [UnsafeMutableRawPointer: String] = [:]
        func name(_ address: UnsafeMutableRawPointer) -> String {
            if let known = names[address] { return known }
            var info = Dl_info()
            var text = "?"
            if dladdr(address, &info) != 0 {
                let image = info.dli_fname.map { URL(fileURLWithPath: String(cString: $0)).lastPathComponent } ?? "?"
                text = image + " " + (info.dli_sname.map { demangled(String(cString: $0)) } ?? "?")
            }
            names[address] = text
            return text
        }
        let root = Place()
        for note in 0..<taken {
            let count = Int(lengths[note])
            guard count > 3 else { continue }
            // The first ones are the handler's own.
            var path = (3..<count).reversed().compactMap { stacks[note * depth + $0].map(name) }
            if let below, let from = path.firstIndex(where: { $0.contains(below) }) { path.removeFirst(from) } else if below != nil { continue }
            var place = root
            place.count += 1
            for step in path {
                let next = place.next[step] ?? Place()
                place.next[step] = next
                next.count += 1
                place = next
            }
        }
        var lines = ["\(root.count) notes"]
        let floor = Double(root.count) * least
        func say(_ place: Place, _ depth: Int) {
            for (name, next) in place.next.sorted(by: { $0.value.count > $1.value.count }) where Double(next.count) >= floor {
                var chain = [name], end = next
                while let (only, deeper) = end.next.max(by: { $0.value.count < $1.value.count }), Double(deeper.count) >= 0.93 * Double(end.count) { chain.append(only); end = deeper }
                let kept = chain.count > 4 ? [chain[0], chain[chain.count / 3], chain[2 * chain.count / 3], chain[chain.count - 1]] : chain
                lines.append(String(repeating: "  ", count: depth) + String(format: "%.1f%% ", 100 * Double(next.count) / Double(root.count)) + kept.map { String($0.prefix(110)) }.joined(separator: " … "))
                say(end, depth + 1)
            }
        }
        say(root, 0)
        return lines
    }

    private static func demangled(_ name: String) -> String {
        typealias Demangle = @convention(c) (UnsafePointer<CChar>?, Int, UnsafeMutablePointer<CChar>?, UnsafeMutablePointer<Int>?, UInt32) -> UnsafeMutablePointer<CChar>?
        guard name.hasPrefix("$s"), let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_demangle"),
              let text = unsafeBitCast(symbol, to: Demangle.self)(name, name.utf8.count, nil, nil, 0) else { return name }
        defer { free(text) }
        return String(cString: text)
    }
}
#endif
