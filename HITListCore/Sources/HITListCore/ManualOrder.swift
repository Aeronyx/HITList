import Foundation

/// A list sorted by hand (round 44): the order its rows come in, and what moving one writes.
///
/// A task's place is one number, `filterManualOrder` (`TaskItem.sortOrder`, which every device has always synced). 0 is a task that was
/// never given a place. Those that were come first, by their numbers; the others follow in the order the list had before it was sorted
/// by hand. So choosing By hand moves nothing, a new task joins the ones below that are still in the list's own order, and only what is
/// dragged is written.
public enum ManualOrder {
    /// `rows` as the list had them, those with a place before the others.
    public static func ordered<T: FilterableTask>(_ rows: [T]) -> [T] {
        let placed = rows.enumerated().filter { $0.element.filterManualOrder > 0 }
            .sorted { ($0.element.filterManualOrder, $0.offset) < ($1.element.filterManualOrder, $1.offset) }
        return placed.map(\.element) + rows.filter { $0.filterManualOrder <= 0 }
    }

    /// A row as a move sees it. `number`: 0 for a task with no place yet, nil for a row that can't be given one (a shared task, a
    /// completed one that has none), which stays where the list's own order has it.
    public struct Row<ID: Hashable> {
        public let id: ID
        public let number: Int?

        public init(id: ID, number: Int?) {
            self.id = id
            self.number = number
        }
    }

    /// Between two neighbours, so that fifteen moves in a row fit in one gap; and where the first number is, so that as many as anybody
    /// will ever drag to the top still fit above 0.
    static let step = 1 << 16
    static let first = 1 << 40
    /// No task is ever given a number below this one. One that has such a number was a line of a checklist, numbered 0, 1, 2, and has
    /// outlived the task it was under.
    public static let least = 1 << 20

    /// The numbers to write so that `id` comes to stand at `offset` of `rows` (which are in the list's order; the offset counts them as
    /// they are before the move, as a list's `onInsert` and `onMove` do). As few as can be: one between two rows that have places; with
    /// rows above it that have none, theirs too; and where two neighbours have no number left between them, the shortest run beside
    /// them is spread out. Empty when the row is where it was, or can't have a place.
    public static func changes<ID: Hashable>(moving id: ID, to offset: Int, in rows: [Row<ID>]) -> [ID: Int] {
        guard let from = rows.firstIndex(where: { $0.id == id }), rows[from].number != nil else { return [:] }
        var moved = rows
        let row = moved.remove(at: from)
        let to = min(max(offset > from ? offset - 1 : offset, 0), moved.count)
        guard to != from else { return [:] }
        moved.insert(row, at: to)

        let order = moved.compactMap { row in row.number.map { (id: row.id, number: max($0, 0)) } }
        guard let place = order.firstIndex(where: { $0.id == id }) else { return [:] }
        // The rows above it that have no place yet get theirs with it: they are the last ones before it.
        let begin = order[..<place].firstIndex { $0.number == 0 } ?? place
        var numbers: [Int: Int] = [:]
        if place + 1 < order.count, order[place + 1].number > 0 {
            numbers = spread(order.map(\.number), over: begin...place)
        } else {
            // Nothing below it has a place. Each row above gets the whole step where it stood before the move, and the moved one goes half
            // way to the next. So two devices that each move a row before they hear of each other give the rows between the same numbers,
            // and neither gives one to the row that the other moved: both rows stay where they were put.
            let last: Int = begin > 0 ? order[begin - 1].number : first - step
            let whole: Int = last - last % step
            // The moved row's own step is left out, where it had none of these places either.
            let stood: Int = (row.number ?? 0) > 0 ? order.count : rows[..<from].count { ($0.number ?? 1) <= 0 }
            for index in begin..<place {
                let nth: Int = index - begin
                numbers[index] = whole + step * (nth < stood ? nth + 1 : nth + 2)
            }
            let above: Int = numbers[place - 1] ?? last, room: Int = step - above % step
            numbers[place] = above + (room > 1 ? room : step) / 2
        }
        var changes: [ID: Int] = [:]
        for (index, number) in numbers where order[index].number != number { changes[order[index].id] = number }
        return changes
    }

    /// Numbers for the rows of `run`, in between those before and after it; for more rows than those where there is no room.
    private static func spread(_ numbers: [Int], over run: ClosedRange<Int>) -> [Int: Int] {
        /// The numbers that fit in `range`, nil where they do not. Below everything there is always room.
        func fit(_ range: ClosedRange<Int>) -> [Int: Int]? {
            let before = range.lowerBound > 0 ? numbers[range.lowerBound - 1] : 0
            let after = range.upperBound + 1 < numbers.count ? numbers[range.upperBound + 1] : 0
            let start: Int, gap: Int
            if after == 0 {
                (start, gap) = (before == 0 ? first - step : before, step)
            } else if before == 0, after > step * range.count {
                (start, gap) = (after - step * (range.count + 1), step)
            } else {
                gap = (after - before) / (range.count + 1)
                start = before
                guard gap > 0 else { return nil }
            }
            return Dictionary(uniqueKeysWithValues: range.enumerated().map { ($0.element, start + gap * ($0.offset + 1)) })
        }
        for more in 0...numbers.count {
            let down = min(run.upperBound + more, numbers.count - 1), up = max(run.lowerBound - more, 0)
            if let fits = fit(run.lowerBound...down) ?? fit(up...run.upperBound) { return fits }
        }
        return [:]
    }
}
