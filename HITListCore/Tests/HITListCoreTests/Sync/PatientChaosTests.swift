import XCTest
@testable import HITListCore

#if DEBUG
/// The review of brief 240: three devices with the road the app has (`PatientTransport`), everything at once. Syncs asked for by
/// several at a time, signs in the middle of a try, answers that are lost, requests that hang and arrive late, the app quit while
/// one is under way and started again, the phone away for hours. Each item belongs to one device, which alone makes, changes and
/// deletes it: at the end every device and iCloud hold exactly what its owner did last.
final class PatientChaosTests: XCTestCase {
    final class Count: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        private var lines: [Int: Int] = [:]
        func up(_ line: Int = 0) { lock.withLock { n += 1; lines[line, default: 0] += 1 } }
        func down(_ line: Int = 0) { lock.withLock { n -= 1; lines[line, default: 0] -= 1 } }
        var value: Int { lock.withLock { n } }
        /// The lines of this file that began what still runs.
        var open: [Int] { lock.withLock { lines.filter { $0.value > 0 }.keys.sorted() } }
    }

    final class Device: @unchecked Sendable {
        let name: String
        let cloud: FakeCloud
        let store = MemoryLocalStore()
        let ledger = MemoryLedger()
        let clock = ManualSyncClock()
        let time: SimClock
        let skew: Int64
        let around = PatientTransportTests.Around()
        let log = TestLog()
        var road: FakeTransport!
        var patient: PatientTransport!
        var core: SyncCore!
        let host = TestHost()
        let running = Count()
        var launches: UInt64 = 0
        let step: Count

        init(_ name: String, cloud: FakeCloud, time: SimClock, skew: Int64, step: Count) {
            self.name = name
            self.step = step
            self.cloud = cloud
            self.time = time
            self.skew = skew
        }

        var now: Date { Date(timeIntervalSince1970: Double(time.millis + skew) / 1000) }

        func launch(seed: UInt64) {
            launches += 1
            var options = FakeTransport.Options(batchSize: 3, fetchPageSize: 3, shuffleFetches: true, seed: seed &+ launches)
            options.tellsEmptySends = launches % 2 == 0
            options.tellsWhenDown = launches % 3 != 0
            road = FakeTransport(cloud: cloud, device: name, state: ledger, options: options)
            let around = self.around, time = self.time, skew = self.skew, log = self.log, name = self.name, clock = self.clock, step = self.step
            patient = PatientTransport(road: road, clock: clock, surroundings: { around.now }, report: { around.heard($0) })
            core = SyncCore(store: store, ledger: ledger, transport: patient, host: host,
                            clock: { Date(timeIntervalSince1970: Double(time.millis + skew) / 1000) },
                            log: { log.write("\(step.value) \(name) \($0)") })
        }

        func inBackground(line: Int = #line, _ work: @escaping @Sendable () async -> Void) {
            running.up(line)
            let running = self.running
            Task {
                await work()
                running.down(line)
            }
        }

        /// Everything asked for has ended: time goes by for whoever waits, and what hangs is given up by its patience.
        func calm(_ what: String) async -> Bool {
            for round in 0..<20_000 {
                if running.value == 0 { return true }
                for _ in 0..<20 { await Task.yield() }
                if round % 5 == 4, let next = clock.untilNext { clock.advance(by: next) }
            }
            return false
        }
    }

    private struct Owned {
        var title: String?
        var parent: String?
    }

    private let trees = ProcessInfo.processInfo.environment["HITLIST_CHAOS_TREES"].flatMap(Int.init) ?? 0

    private func pause(_ random: inout SimRandom) async { for _ in 0..<random.below(40) { await Task.yield() } }

    @discardableResult
    private func run(_ seed: UInt64, steps: Int, skews: [Int64] = [0, 0, 0]) async -> [String] {
        var random = SimRandom(seed: seed)
        let cloud = FakeCloud(), time = SimClock()
        let step = Count()
        let devices = ["A", "B", "C"].enumerated().map { Device($1, cloud: cloud, time: time, skew: skews[$0], step: step) }
        var owned: [String: [String: Owned]] = [:]
        // Tasks everybody changes at once, each a field of its own: what each device last gave it.
        let field = ["A": "title", "B": "notes", "C": "locationName"]
        var shared: [String: [String: String]] = [:]
        // Trees that everybody makes, changes, moves and deletes: when each task was last touched by a person, and last deleted,
        // itself or a task it was ever put under.
        var touched: [String: Int64] = [:], deleted: [String: Int64] = [:], parents: [String: Set<String>] = [:]
        for device in devices {
            device.launch(seed: seed)
            await device.core.start()
            owned[device.name] = [:]
        }
        // Groups, each deleted and put back by the device that made it; and which one a task's owner last chose for it.
        var groups: [String: Bool] = [:], chosen: [String: String] = [:]
        var counter = 0
        var script: [String] = []
        func say(_ words: String) { script.append("\(step.value) \(words)") }

        for _ in 0..<steps {
            step.up()
            time.advance(milliseconds: Int64(1 + random.below(1500)))
            guard let device = random.pick(devices) else { continue }
            let name = device.name, core = device.core!, patient = device.patient!, road = device.road!
            var mine = owned[name]!
            let stamp = SyncValue.date(device.now)
            // `HITLIST_CHAOS_TREES`: so many steps in a hundred are in the trees, which else get three.
            let isInTrees = trees > 0 && random.chance(trees)
            switch isInTrees ? 48 : random.below(100) {
            case 0..<16: // makes one, now and then under another
                counter += 1
                let key = "\(name)\(counter)"
                let parents = mine.filter { $0.value.title != nil && $0.value.parent == nil }.map(\.key).sorted()
                let parent = random.chance(35) ? random.pick(parents) : nil
                var fields: [String: SyncValue] = ["title": .string("t\(counter)"), "createdAt": stamp, "updatedAt": stamp]
                if let parent { fields["parent"] = .reference(parent) }
                await device.store.put(SyncRecord(type: "TaskItem", name: key, fields: fields))
                mine[key] = Owned(title: "t\(counter)", parent: parent)
                say("\(name) makes \(key) under \(parent ?? "-")")
                device.inBackground { await core.localChanged([taskKey(key)]) }
            case 16..<30: // changes one
                guard let key = random.pick(mine.filter { $0.value.title != nil }.map(\.key).sorted()) else { continue }
                // Only what is on the device can be changed there (a task under one that was deleted is not).
                guard await device.store.record(taskKey(key)) != nil else { continue }
                counter += 1
                await device.store.edit(taskKey(key), ["title": .string("t\(counter)"), "updatedAt": stamp])
                mine[key]?.title = "t\(counter)"
                say("\(name) changes \(key) to t\(counter)")
                device.inBackground { await core.localChanged([taskKey(key)]) }
            case 30..<37: // deletes one, and what is under it goes too
                guard let key = random.pick(mine.filter { $0.value.title != nil }.map(\.key).sorted()) else { continue }
                await device.store.delete(taskKey(key))
                var gone: Set<SyncKey> = [taskKey(key)]
                mine[key]?.title = nil
                for (child, one) in mine where one.parent == key { mine[child]?.title = nil; gone.insert(taskKey(child)) }
                let keys = gone
                say("\(name) deletes \(key) (\(gone.count))")
                device.inBackground { await core.localChanged(keys) }
            case 37..<41: // one for everybody
                counter += 1
                let key = "S\(counter)"
                var fields: [String: SyncValue] = ["title": .string(""), "createdAt": stamp, "updatedAt": stamp]
                fields[field[name]!] = .string("v\(counter)")
                await device.store.put(SyncRecord(type: "TaskItem", name: key, fields: fields))
                shared[key] = [name: "v\(counter)"]
                say("\(name) makes \(key) v\(counter)")
                device.inBackground { await core.localChanged([taskKey(key)]) }
            case 41..<48: // changes its own field of one of those
                guard let key = random.pick(shared.keys.sorted()), await device.store.record(taskKey(key)) != nil else { continue }
                counter += 1
                await device.store.edit(taskKey(key), [field[name]!: .string("v\(counter)"), "updatedAt": stamp])
                shared[key]?[name] = "v\(counter)"
                say("\(name) changes \(key) to v\(counter)")
                device.inBackground { await core.localChanged([taskKey(key)]) }
            case 48..<51: // in the trees
                let here = ((try? await device.store.records()) ?? []).filter { $0.key.type == "TaskItem" && $0.key.name.hasPrefix("T") }
                let tops = here.filter { $0.fields["parent"] == nil }
                let withLines = Set(here.compactMap { record -> String? in if case .reference(let name)? = record.fields["parent"] { name } else { nil } })
                counter += 1
                var keys: Set<SyncKey> = []
                switch random.below(10) {
                case 0..<4:
                    let key = "T\(counter)", parent = random.chance(70) ? random.pick(tops)?.key.name : nil
                    var fields: [String: SyncValue] = ["title": .string("t\(counter)"), "createdAt": stamp, "updatedAt": stamp]
                    if let parent { fields["parent"] = .reference(parent); parents[key, default: []].insert(parent) }
                    await device.store.put(SyncRecord(type: "TaskItem", name: key, fields: fields))
                    keys = [taskKey(key)]
                    say("\(name) makes \(key) under \(parent ?? "-")")
                case 4..<6:
                    guard let one = random.pick(here) else { continue }
                    await device.store.edit(one.key, ["title": .string("t\(counter)"), "updatedAt": stamp])
                    guard await device.store.record(one.key) != nil else { continue } // gone since `here` was read
                    keys = [one.key]
                    say("\(name) changes \(one.key.name)")
                case 6..<8: // moves a task of its own, with nothing under it, under another
                    guard let one = random.pick(tops.filter { !withLines.contains($0.key.name) }),
                          let to = random.pick(tops.filter { $0.key != one.key }) else { continue }
                    guard await device.store.record(to.key) != nil else { continue }
                    await device.store.edit(one.key, ["parent": .reference(to.key.name), "updatedAt": stamp])
                    guard await device.store.record(one.key) != nil else { continue }
                    parents[one.key.name, default: []].insert(to.key.name)
                    keys = [one.key]
                    say("\(name) moves \(one.key.name) under \(to.key.name)")
                default:
                    guard let one = random.pick(here) else { continue }
                    // By the store's own word: since `here` was read the engine may have moved a task out from under this one.
                    keys = await device.store.delete(one.key)
                    for key in keys { deleted[key.name] = time.millis }
                    say("\(name) deletes \(one.key.name) (\(keys.count))")
                }
                for key in keys where deleted[key.name] != time.millis { touched[key.name] = time.millis }
                let changed = keys
                device.inBackground { await core.localChanged(changed) }
            case 51..<55:
                say("\(name) syncs")
                device.inBackground { try? await core.syncNow() }
            case 55..<56:
                counter += 1
                let own = groups.keys.filter { $0.hasPrefix("G\(name)") }.sorted()
                var key = "G\(name)\(counter)"
                if let one = random.pick(own), random.chance(70) { key = one }
                let groupKey = projectKey(key)
                if groups[key] == true {
                    guard await device.store.record(groupKey) != nil else { continue }
                    let pointing = ((try? await device.store.records()) ?? []).filter { $0.fields["project"] == .reference(key) }.map(\.key)
                    await device.store.delete(groupKey)
                    groups[key] = false
                    say("\(name) deletes \(key)")
                    device.inBackground { await core.localChanged(Set(pointing + [groupKey])) }
                } else {
                    await device.store.put(SyncRecord(type: "Project", name: key, fields: ["name": .string(key), "createdAt": stamp, "updatedAt": stamp]))
                    groups[key] = true
                    say("\(name) makes \(key), or puts it back")
                    device.inBackground { await core.localChanged([groupKey]) }
                }
            case 56..<57: // a Group for one of its own tasks
                let here = ((try? await device.store.records()) ?? []).filter { $0.key.type == "Project" }.map(\.key.name)
                guard let key = random.pick(mine.filter { $0.value.title != nil }.map(\.key).sorted()), let group = random.pick(here),
                      await device.store.record(taskKey(key)) != nil, await device.store.record(projectKey(group)) != nil else { continue }
                await device.store.edit(taskKey(key), ["project": .reference(group), "updatedAt": stamp])
                chosen[key] = group
                say("\(name) puts \(key) in \(group)")
                device.inBackground { await core.localChanged([taskKey(key)]) }
            case 57..<58:
                say("\(name) comes forward")
                device.inBackground {
                    await patient.sign(.front)
                    await core.localChanged(nil)
                    try? await core.syncNow()
                }
            case 58..<60:
                say("\(name) only fetches")
                device.inBackground { _ = try? await core.fetchNow() }
            case 60..<67:
                let sign = random.pick(SyncSign.allCases)!
                say("\(name) hears \(sign)")
                device.inBackground { await patient.sign(sign) }
            case 67..<75:
                let count = random.below(3), taken = random.chance(50)
                say("\(name) will hang after \(count) \(taken)")
                await road.hang(after: count, onceTaken: taken)
            case 75..<78:
                let fails = random.chance(50)
                say("\(name) what hangs goes on, failing \(fails)")
                await road.letGo(failing: fails)
            case 78..<82:
                let kind = random.pick(SyncTrouble.Kind.allCases)!
                let after: TimeInterval? = random.chance(50) ? Double(1 + random.below(60)) : nil
                say("\(name) trouble \(kind) \(after ?? -1)")
                await road.trouble(SyncTrouble(kind, "x", retryAfter: after), times: 1 + random.below(4))
            case 82..<84:
                say("\(name) loses the next answer")
                await road.loseNextResponse()
            case 84..<86:
                let up = random.chance(60)
                say("\(name) network \(up)")
                await road.setNetwork(up: up)
                device.around.now.isReachable = up || random.chance(50)
            case 86..<87:
                // (A road that has not read its state yet would lose all of it, and with it the brain's memory: T12.)
                guard await core.transportStarted, await core.phase == .running else { continue }
                say("\(name) loses its bookmark")
                await road.loseBookmark()
            case 87..<95:
                let seconds = random.pick([0.5, 1, 3, 15, 75, 400])!
                say("\(name) +\(seconds) s")
                if random.chance(30) { device.clock.standStill(for: seconds) } else { device.clock.advance(by: seconds) }
            case 95..<96:
                device.around.now.isInFront.toggle()
            case 96..<97: // out of iCloud, or in again to the same account
                guard await core.phase == .running else { continue }
                let isIn = await cloud.account(of: name) != nil
                say("\(name) signs \(isIn ? "out" : "in again")")
                await cloud.setAccount(isIn ? nil : FakeCloud.defaultAccount, for: name)
                device.inBackground { await road.noticeChanges() }
            default: // quit, whatever is under way, and started again
                // (Not in the middle of its start: a process that ends there ends, and nothing here could end it so.)
                guard await core.phase == .running else { continue }
                say("\(name) quits and starts again")
                let old = device.core!
                await old.stop()
                await road.hangNoMore() // nobody holds on to a road that was stopped
                await road.letGo(failing: true)
                // The process has ended: nothing of it goes on beside the next.
                if await !device.calm("a quit") { return report(seed, ["\(name) went on after it was stopped: \(device.running.open), \(await road.isHanging) \(device.clock.asleep)"], script, devices) }
                device.launch(seed: seed)
                let fresh = device.core!
                device.inBackground { await fresh.start() }
                if random.chance(60) { device.inBackground { try? await fresh.syncNow() } }
            }
            owned[name] = mine
            await pause(&random)
        }

        // Everything is well again.
        var found: [String] = []
        for device in devices {
            await cloud.setAccount(FakeCloud.defaultAccount, for: device.name)
            await device.road.setNetwork(up: true)
            await device.road.hangNoMore()
            await device.road.loseNextResponse(false)
            device.around.now = SyncSurroundings(isReachable: true, path: "wifi", isInFront: true)
            // As Apple's engine says by itself that somebody is signed in again.
            let road = device.road!, core = device.core!
            device.inBackground {
                await core.untilStarted()
                await road.noticeChanges()
            }
            let isCalm = await device.calm("the end")
            if !isCalm { found.append("\(device.name) never came to rest: \(await device.core.status), syncing \(await device.core.isSyncing)") }
        }
        guard found.isEmpty else { return report(seed, found, script, devices) }
        var quiet = 0
        for round in 0..<80 {
            step.up()
            if round >= 14 {
                // Until what a road still had to say (trouble a history had left on it) is said, and everyone is at rest.
                var isDone = true
                for device in devices {
                    let status = await device.core.status
                    if status.state != .idle || status.waiting > 0 || status.lastError != nil { isDone = false }
                }
                quiet = isDone ? quiet + 1 : 0
                if quiet > 2 { break }
            }
            for device in devices {
                let core = device.core!
                device.inBackground {
                    await core.localChanged(nil)
                    try? await core.syncNow()
                }
                if await !device.calm("a sync") { found.append("\(device.name) never came to rest in the end") }
                // What was left of iCloud's limits.
                device.clock.advance(by: 100)
            }
        }
        let there = await cloud.records().filter { $0.key.type == "TaskItem" && !$0.record.isDeleted }
        for device in devices {
            let status = await device.core.status
            if status.state != .idle || status.waiting > 0 || status.lastError != nil { found.append("\(device.name) is not at rest: \(status)") }
            let here = ((try? await device.store.records()) ?? []).filter { $0.key.type == "TaskItem" }
            for (owner, items) in owned.sorted(by: { $0.key < $1.key }) {
                for (key, one) in items.sorted(by: { $0.key < $1.key }) {
                    let title = here.first { $0.key.name == key }?.fields["title"]
                    if title != one.title.map({ .string($0) }) {
                        found.append("\(key) of \(owner) on \(device.name): \(String(describing: title)), its owner left it at \(one.title ?? "deleted")")
                    }
                }
            }
            // (A device signed out of iCloud and in again before it heard of either has no memory to merge with: there the record
            // changed last wins whole, M5, and a change to another field of it may go. So the contract, section 7.)
            let hasForgotten = devices.contains { $0.log.lines.contains { $0.contains("merged afresh") } }
            for (key, values) in shared.sorted(by: { $0.key < $1.key }) where !hasForgotten {
                let record = here.first { $0.key.name == key }
                for (owner, value) in values.sorted(by: { $0.key < $1.key }) where record?.fields[field[owner]!] != .string(value) {
                    found.append("\(key) on \(device.name): \(owner) left it at \(value), it is \(String(describing: record?.fields[field[owner]!]))")
                }
            }
            for (key, group) in chosen.sorted(by: { $0.key < $1.key }) {
                // (One chosen and deleted on the same device, before the choice had gone, is the app's own Undo's to put back.)
                guard let record = here.first(where: { $0.key.name == key }), !group.hasPrefix("G\(key.prefix(1))") else { continue }
                let expected: SyncValue? = groups[group] == true ? .reference(group) : nil
                if record.fields["project"] != expected {
                    found.append("\(key) on \(device.name) is in \(String(describing: record.fields["project"])), its owner put it in \(group), there: \(groups[group] == true)")
                }
            }
            // A deletion is dated when the engine takes note of it, a while after it here: nothing is said of what was so close.
            let close: Int64 = 60_000
            for (key, last) in touched.sorted(by: { $0.key < $1.key }) {
                // Everything it was ever put under, and what that was put under: two devices make a tree of three stories between them.
                var above = Set<String>(), next = [key]
                while let one = next.popLast() { for parent in parents[one] ?? [] where above.insert(parent).inserted { next.append(parent) } }
                var ends: [Int64] = above.compactMap { deleted[$0] }
                if let own = deleted[key] { ends.append(own) }
                let isHere = here.contains { $0.key.name == key }
                if !isHere, !ends.contains(where: { $0 > last - close }) { found.append("\(key) is not on \(device.name), touched after every deletion") }
                if isHere, let own = deleted[key], own > last + close { found.append("\(key) is on \(device.name), deleted long after it was last touched") }
            }
            for record in here {
                guard let same = there.first(where: { $0.key == record.key })?.record else { continue }
                for name in ["title", "notes", "locationName"] where record.fields[name] != same.fields[name] {
                    found.append("\(record.key.name) on \(device.name): \(name) is not as iCloud has it")
                }
                if case .reference(let parent)? = record.fields["parent"], !here.contains(where: { $0.key.name == parent }) {
                    found.append("\(record.key.name) on \(device.name) is under a task that is not there")
                }
            }
            if Set(here.map(\.key)) != Set(there.map(\.key)) { found.append("\(device.name) and iCloud hold different items") }
        }
        guard found.isEmpty else { return report(seed, found, script, devices) }
        return []
    }

    private func report(_ seed: UInt64, _ found: [String], _ script: [String], _ devices: [Device]) -> [String] {
        print("CHAOS seed \(seed): \(found.prefix(12).joined(separator: "\n  "))")
        if ProcessInfo.processInfo.environment["HITLIST_CHAOS_SCRIPT"] != nil {
            for device in devices {
                // What was done to it and what it said, in the order of the steps.
                var lines = device.log.lines[...]
                for line in script where line.contains(" \(device.name) ") {
                    let at = Int(line.prefix { $0.isNumber }) ?? 0
                    while let next = lines.first, (Int(next.prefix { $0.isNumber }) ?? 0) < at { print("      \(next)"); lines = lines.dropFirst() }
                    print("  STEP \(line)")
                }
                for line in lines { print("      \(line)") }
            }
        }
        return found
    }

    func testEverythingAtOnce() async {
        let environment = ProcessInfo.processInfo.environment
        let first = environment["HITLIST_CHAOS_FIRST"].flatMap(UInt64.init) ?? 1
        let count = environment["HITLIST_CHAOS_SEEDS"].flatMap(UInt64.init) ?? 12
        let steps = environment["HITLIST_CHAOS_STEPS"].flatMap(Int.init) ?? 200
        var failing: [UInt64] = []
        // One and the same seed goes another way each time, by who has a turn first: `HITLIST_CHAOS_REPEATS` for the rare ones.
        let repeats = environment["HITLIST_CHAOS_REPEATS"].flatMap(Int.init) ?? 1
        for seed in (first..<(first + count)).flatMap({ Array(repeating: $0, count: repeats) }) {
            // Every third with clocks that disagree by seconds.
            if await !run(seed, steps: steps, skews: seed % 3 == 0 ? [0, 4000, -7000] : [0, 0, 0]).isEmpty { failing.append(seed) }
        }
        print("CHAOS seeds \(first) to \(first + count - 1), \(steps) steps each: failing \(failing)")
        XCTAssertEqual(failing, [])
    }
}
#endif
