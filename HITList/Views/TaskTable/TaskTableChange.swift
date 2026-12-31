#if os(macOS)
import Foundation

/// How a table gets from the rows it has to other ones, in AppKit's own steps, each counted after the ones before it (round 45).
struct TaskTableChange<ID: Hashable>: Equatable {
    enum Step: Equatable {
        /// All that have gone, at once.
        case remove(IndexSet)
        case insert(Int)
        case move(from: Int, to: Int)
    }

    let steps: [Step]

    /// Nil: so much is new that the rows are better drawn afresh than sent on their way one by one.
    init?(from old: [ID], to new: [ID], atMost limit: Int = 150) {
        let stays = Set(new), was = Set(old)
        var steps: [Step] = []
        let gone = IndexSet(old.indices.filter { !stays.contains(old[$0]) })
        if !gone.isEmpty { steps.append(.remove(gone)) }
        var now = old.filter(stays.contains)
        let arrivals = new.count - now.count
        guard gone.count <= limit, arrivals <= limit else { return nil }
        let movers = Self.movers(from: now, to: new.filter(was.contains))
        guard movers.count <= limit else { return nil }
        // Down the new rows: each stands right after the one before it. What still has to go elsewhere is passed over.
        var place = 0
        for id in new {
            while place < now.count, now[place] != id, movers.contains(now[place]) { place += 1 }
            if place < now.count, now[place] == id {
                place += 1
            } else if !was.contains(id) {
                steps.append(.insert(place))
                now.insert(id, at: place)
                place += 1
            } else if let from = now.firstIndex(of: id) {
                now.remove(at: from)
                let to = from < place ? place - 1 : place
                now.insert(id, at: to)
                steps.append(.move(from: from, to: to))
                place = to + 1
            }
        }
        self.steps = steps
    }

    /// The fewest rows to be moved: all but the longest run of them that is in the right order already.
    private static func movers(from old: [ID], to new: [ID]) -> Set<ID> {
        guard old != new else { return [] }
        let place = Dictionary(uniqueKeysWithValues: new.enumerated().map { ($1, $0) })
        let order = old.map { place[$0] ?? 0 }
        var ends: [Int] = [], before = [Int](repeating: -1, count: order.count)
        for index in order.indices {
            var low = 0, high = ends.count
            while low < high {
                let middle = (low + high) / 2
                if order[ends[middle]] < order[index] { low = middle + 1 } else { high = middle }
            }
            if low > 0 { before[index] = ends[low - 1] }
            if low == ends.count { ends.append(index) } else { ends[low] = index }
        }
        var stays: Set<ID> = [], at = ends.last ?? -1
        while at >= 0 { stays.insert(old[at]); at = before[at] }
        return Set(old).subtracting(stays)
    }
}
#endif
