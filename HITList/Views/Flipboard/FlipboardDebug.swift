#if DEBUG
import Foundation
import SwiftData
import HITListCore

/// Developer aid for screenshots and checks of the board's lights (2026-11-08): `-seedFlipboardStates` puts a switch of
/// every look on a side store's board the first time it opens: overdue (the breathing light), a charger counting, a
/// charger charged, a green switch, a long title and an overdue charger. Debug builds only, side stores only, once.
@MainActor
enum FlipboardDebug {
    /// `-flipboardNow 2026-11-11T03:30` (local time): the board's clock reads that moment, for screenshots either
    /// side of a Switchboard's reset (brief 72). Debug builds only; it changes what the board shows, not the store.
    nonisolated static let nowArgument = "-flipboardNow"

    nonisolated static var now: Date? { now(arguments: CommandLine.arguments) }

    nonisolated static func now(arguments: [String], timeZone: TimeZone = .current) -> Date? {
        guard let index = arguments.firstIndex(of: nowArgument), arguments.indices.contains(index + 1) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return formatter.date(from: arguments[index + 1])
    }

    static let argument = "-seedFlipboardStates"
    /// The first switch it makes; its presence means the board was seeded already.
    static let marker = "Clean the litter box"

    static func seedStatesIfRequested(in context: ModelContext, arguments: [String] = CommandLine.arguments,
                                      now: Date = Date()) {
        guard arguments.contains(argument), ModelContainerFactory.storeName != ModelContainerFactory.mainStoreName else { return }
        let existing = (try? context.fetch(FetchDescriptor<TaskItem>())) ?? []
        guard !existing.contains(where: { $0.title == marker }) else { return }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }
        let states: [(title: String, rule: RecurrenceRule, target: Int, due: Date, count: Int, periodStart: Date?)] = [
            (marker, RecurrenceRule(frequency: .daily, interval: 2), 1, day(-2), 0, nil),
            ("Go to the gym", .weekly, 3, today, 1, today),
            ("Practice guitar", .weekly, 4, day(4), 4, day(-3)),
            ("Change the bed sheets", RecurrenceRule(frequency: .weekly, interval: 2), 1, day(10), 0, day(-4)),
            ("Descale the coffee machine and wash the filter basket", .monthly, 1, today, 0, nil),
            ("Run", .weekly, 2, day(-3), 0, nil),
        ]
        for state in states {
            guard let task = try? Flipboard.createSwitch(title: state.title, rule: state.rule, flipTarget: state.target,
                                                         in: context, now: now) else { continue }
            task.dueDate = state.due
            task.flipCount = state.count
            task.flipPeriodStart = state.periodStart
        }
        try? context.save()
    }

    /// `-seedBoardReset 60` (round 45): on a side store, once, a Switchboard that resets at the first minute at least that many seconds
    /// from now, with one switch, flipped, that becomes a task again then: midnight's kind of change, in a minute (`BadgeUITests`).
    static let resetArgument = "-seedBoardReset"

    static func seedBoardResetIfRequested(in context: ModelContext, arguments: [String] = CommandLine.arguments, now: Date = Date()) {
        guard let index = arguments.firstIndex(of: resetArgument), arguments.indices.contains(index + 1),
              let seconds = TimeInterval(arguments[index + 1]), ModelContainerFactory.storeName != ModelContainerFactory.mainStoreName,
              let boards = try? context.fetch(FetchDescriptor<Switchboard>()), !boards.contains(where: { $0.name == "Soon" }) else { return }
        let reset = Calendar.current.dateComponents([.hour, .minute], from: now.addingTimeInterval(seconds + 59))
        guard let board = try? Flipboard.createSwitchboard(name: "Soon", resetMinutes: (reset.hour ?? 0) * 60 + (reset.minute ?? 0),
                                                           overdueBecomesTask: true, in: context),
              let task = try? Flipboard.createSwitch(title: "Floss", rule: .daily, board: board, in: context, now: now) else { return }
        Flipboard.flip(task, in: context, now: now)
    }

    /// `-seedSwitchesLeft` (round 45): on a side store, once, switches that become tasks, due three days ago and left: two loose ones, and
    /// one each on a daily and a weekly Switchboard (`SwitchTodayUITests`).
    static let leftArgument = "-seedSwitchesLeft"

    static func seedSwitchesLeftIfRequested(in context: ModelContext, arguments: [String] = CommandLine.arguments, now: Date = Date()) {
        guard arguments.contains(leftArgument), ModelContainerFactory.storeName != ModelContainerFactory.mainStoreName,
              ((try? context.fetchCount(FetchDescriptor<TaskItem>())) ?? 1) == 0 else { return }
        let calendar = Calendar.current, before = calendar.date(byAdding: .day, value: -10, to: now)!
        let day = calendar.date(byAdding: .day, value: -3, to: calendar.startOfDay(for: now))!, nine = PickerTime(hour: 21, minute: 0)
        let daily = try? Flipboard.createSwitchboard(name: "Before Bed", overdueBecomesTask: true, in: context)
        let weekly = try? Flipboard.createSwitchboard(name: "Deep Clean", cadence: .weekly, overdueBecomesTask: true, in: context)
        for (title, rule, time, board) in [("Water the ferns", RecurrenceRule(frequency: .daily, interval: 2), nil, nil),
                                           ("Shave", .daily, nil, nil), ("Take meds", .daily, nine, daily),
                                           ("Vacuum", .weekly, nil, weekly)] as [(String, RecurrenceRule, PickerTime?, Switchboard?)] {
            let task = try? Flipboard.createSwitch(title: title, rule: rule, time: time, board: board, overdueBecomesTask: board == nil,
                                                   in: context, now: before)
            task?.dueDate = time.map { $0.on(day, calendar: calendar) } ?? day
        }
        try? context.save()
    }

    /// `-seedFlipboardRows N` (brief 126): two more Switchboards on a side store, once: "Kitchen", N switches (12, 20, 40)
    /// with about two in three flipped, for the lights' backups; "Morning", three switches all on, for a board that is
    /// wholly green. Debug builds only, side stores only.
    static let rowsArgument = "-seedFlipboardRows"

    static func seedRowsIfRequested(in context: ModelContext, arguments: [String] = CommandLine.arguments) {
        guard let index = arguments.firstIndex(of: rowsArgument),
              ModelContainerFactory.storeName != ModelContainerFactory.mainStoreName else { return }
        let count = arguments.indices.contains(index + 1) ? Int(arguments[index + 1]) ?? 20 : 20
        let boards = (try? context.fetch(FetchDescriptor<Switchboard>())) ?? []
        guard !boards.contains(where: { $0.name == "Kitchen" }) else { return }
        let chores = ["Wipe the counters", "Empty the dishwasher", "Take out the trash", "Clean the stove", "Descale the kettle",
                      "Water the herbs", "Sweep the floor", "Wipe the fridge door", "Restock the soap", "Clean the sink",
                      "Change the dish towel", "Check the pantry", "Wipe the microwave", "Mop", "Polish the faucets",
                      "Clear the table", "Run the disposal", "Sort the recycling", "Clean the toaster", "Dust the shelves"]
        guard let kitchen = try? Flipboard.createSwitchboard(name: "Kitchen", cadence: .weekly, in: context),
              let morning = try? Flipboard.createSwitchboard(name: "Morning", cadence: .daily, in: context) else { return }
        for i in 0..<count {
            let title = i < chores.count ? chores[i] : "\(chores[i % chores.count]) \(i / chores.count + 1)"
            guard let task = try? Flipboard.createSwitch(title: title, rule: .weekly, board: kitchen, in: context) else { continue }
            if i % 3 != 1 { _ = Flipboard.flip(task, in: context) }
        }
        for title in ["Make the bed", "Open the blinds", "Vitamins"] {
            guard let task = try? Flipboard.createSwitch(title: title, rule: .daily, board: morning, in: context) else { continue }
            _ = Flipboard.flip(task, in: context)
        }
        try? context.save()
    }
}
#endif
