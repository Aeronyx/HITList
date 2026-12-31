#if os(macOS)
import AppKit
import SwiftUI
import HITListCore

/// What stands between a page and its table: which line is which row, how tall it is, what becomes of the rows when the page has changed.
@MainActor
final class TaskTableController<Content: View>: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private typealias Hosted = TaskTableHosted<Content>

    private var page: TaskTable<Content>
    private var environment = EnvironmentValues()
    private var transaction = Transaction()
    private var lines: [TaskTableLine] = []
    private let scroll = TaskTableScrollView()
    private let table = TaskTableView()

    init(_ page: TaskTable<Content>) {
        self.page = page
        super.init()
    }

    func makeView(_ environment: EnvironmentValues) -> TaskTableScrollView {
        self.environment = environment
        let column = NSTableColumn(identifier: .init("line"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 17, height: 0)
        table.floatsGroupRows = true
        table.allowsMultipleSelection = false
        table.allowsColumnSelection = false
        table.setDraggingSourceOperationMask(.every, forLocal: true)
        table.setDraggingSourceOperationMask([], forLocal: false)
        table.willTile = { [weak self] in
            self?.widthChanged()
            self?.remeasure()
        }
        table.hasNewPixels = { [weak self] in self?.scaleChanged() }
        table.mouseHasMoved = { [weak self] in self?.lookLater() }
        table.menuOfRow = { [weak self] in self?.menu($0, for: $1) }
        table.dataSource = self
        table.delegate = self
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        // As the system's list: also one that fits springs under the fingers.
        scroll.verticalScrollElasticity = .allowed
        let clip = scroll.contentView
        clip.postsBoundsChangedNotifications = true
        observers.list = [NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.hasMoved() }
        }]
        for (name, isUnderFingers) in [(NSScrollView.willStartLiveScrollNotification, true), (NSScrollView.didEndLiveScrollNotification, false)] {
            observers.list.append(NotificationCenter.default.addObserver(forName: name, object: scroll, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.isUnderFingers = isUnderFingers }
            })
        }
        observers.list.append(NotificationCenter.default.addObserver(forName: TaskDrag.isOverAList, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.page.rows.isByHand else { return }
                self.carriedUntil = max(self.carriedUntil, Self.clock + 1)
                self.lookLater()
            }
        })
        followTheSelection()
        followTheTheme()
        return scroll
    }

    private let observers = ListCacheTokens()

    /// The page is gone from the screen. Its rows stay as they are: its place is read from them yet (`ListPlaceView`).
    func leave() { hasLeft = true }

    private var hasLeft = false

    // MARK: - The page has changed

    func update(to page: TaskTable<Content>, _ environment: EnvironmentValues, _ transaction: Transaction) {
        let goesToTheTop = page.topOf != self.page.topOf
        self.page = page
        self.environment = environment
        self.transaction = transaction
        change(to: page.lines, animated: transaction.animation != nil && !transaction.disablesAnimations)
        table.enumerateAvailableRowViews { view, row in
            guard row < self.lines.count else { return }
            self.dress(view, row)
            if view.numberOfColumns > 0, let cell = view.view(atColumn: 0) as? TaskTableCell { self.fill(cell, with: self.lines[row]) }
        }
        self.transaction = Transaction()
        select()
        // Another row may be under the mouse now, though it has not moved.
        lookLater(rest)
        if goesToTheTop { scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top)) }
    }

    /// Puts the rows of `new` in the place of those that stand, each that stays keeping its view: as the system's list, AppKit's own way
    /// of closing a gap and opening one.
    private func change(to new: [TaskTableLine], animated: Bool) {
        let old = lines
        guard isReady else { return lines = new }
        guard !old.elementsEqual(new, by: { $0.id == $1.id }) else {
            lines = new
            return remeasureWhatIsOther()
        }
        let isOver = beginChange()
        defer { isOver() }
        let before = standing()
        isChanging = true
        defer { isChanging = false }
        for id in Set(old.map(\.id)).subtracting(new.map(\.id)) { (heights[id], measures[id], said[id], sharedWere[id]) = (nil, nil, nil, nil) }
        guard let steps = TaskTableChange(from: old.map(\.id), to: new.map(\.id))?.steps else {
            lines = new
            table.reloadData()
            table.learnItsLength()
            return stand(as: before, by: nil)
        }
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = animated ? Self.way : 0
        table.beginUpdates()
        lines = new
        for step in steps {
            switch step {
            case .remove(let rows): table.removeRows(at: rows, withAnimation: animated ? [.effectFade, .slideUp] : [])
            case .insert(let row): table.insertRows(at: [row], withAnimation: animated ? [.effectFade, .slideDown] : [])
            case .move(let from, let to): table.moveRow(at: from, to: to)
            }
        }
        table.endUpdates()
        table.learnItsLength()
        NSAnimationContext.endGrouping()
        stand(as: before, by: animated ? (Self.way, .default) : nil)
        remeasureWhatIsOther()
    }

    /// How long AppKit's rows are on their way to new places, on its own curve.
    private static var way: TimeInterval { 0.25 }

    // MARK: - Heights

    /// How wide a line is: the content between the table's own margins. Rows come once it is known.
    private var width: CGFloat = 0
    private var isReady = false
    private var heights: [TaskTableLine.ID: CGFloat] = [:]
    private var measures: [TaskTableLine.ID: (style: TaskRowStyle, height: TaskRowHeight)] = [:]
    /// Tasks that have changed since their rows were measured.
    private var stale: Set<TaskTableLine.ID> = []
    /// Shared tasks are values: as they were when their rows were measured.
    private var sharedWere: [TaskTableLine.ID: SharedRow] = [:]

    private func widthChanged() {
        let new = table.bounds.width - 2 * TaskTableRowView.margin
        // SwiftUI lays a page out once in no room at all: no row is made for that.
        guard new > 200, new != width, !hasLeft else { return }
        width = new
        guard isReady else {
            isReady = true
            readyAt = Self.clock
            isChanging = true
            table.reloadData()
            table.learnItsLength()
            isChanging = false
            lookLater(rest)
            return select()
        }
        // While somebody draws the window wider, or the sidebar goes, there is another width in every frame, and breaking all the titles of a
        // long list anew takes longer than that: the rows round the ones in sight are measured, the others once the width stands.
        guard lines.count > 200, Self.clock - readyAt > 1 else { return measureAgain(0..<lines.count) }
        resizedAt = Self.clock
        let clip = scroll.contentView.bounds, near = table.rows(in: clip.insetBy(dx: 0, dy: -clip.height / 2))
        measureAgain(near.lowerBound..<min(near.upperBound, lines.count))
        measureTheOthersLater()
    }

    private var readyAt: TimeInterval = 0
    private var resizedAt: TimeInterval = 0
    /// Rows out of sight are as tall yet as they were in another width.
    private var isBehind = false

    private func measureTheOthersLater() {
        guard !isBehind else { return }
        isBehind = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.hasLeft else { return }
                self.isBehind = false
                Self.clock - self.resizedAt < 0.14 ? self.measureTheOthersLater() : self.measureAgain(0..<self.lines.count)
            }
        }
    }

    private func measureAgain(_ rows: Range<Int>) {
        let isOver = beginChange()
        defer { isOver() }
        let before = standing()
        var changed = IndexSet()
        for row in rows where !isGone(lines[row]) {
            let id = lines[row].id, was = heights[id]
            // How tall "Add task" is, its card says.
            if id == .add { continue }
            heights[id] = nil
            if height(of: lines[row]) != was { changed.insert(row) }
        }
        guard !changed.isEmpty else { return }
        note(changed)
        stand(as: before, by: nil)
    }

    /// New heights, at once: what is in the rows grows to them by itself.
    private func note(_ rows: IndexSet) {
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        table.noteHeightOfRows(withIndexesChanged: rows)
        table.learnItsLength()
        NSAnimationContext.endGrouping()
    }

    private func height(of line: TaskTableLine) -> CGFloat {
        if let known = heights[line.id] { return known }
        let new = TaskRowHeight.onPixels(measure(line), scale: scale)
        heights[line.id] = new
        return new
    }

    /// How fine the screen is that the list is on.
    private var scale: CGFloat { table.window?.backingScaleFactor ?? 2 }

    /// The window is on another screen now.
    private func scaleChanged() {
        guard isReady, !hasLeft else { return }
        measureAgain(0..<lines.count)
        table.enumerateAvailableRowViews { view, row in
            if row < self.lines.count, view.numberOfColumns > 0, let cell = view.view(atColumn: 0) as? TaskTableCell, cell.isInk { self.fill(cell, with: self.lines[row]) }
        }
    }

    private func measure(_ line: TaskTableLine) -> CGFloat {
        switch line {
        case .row(let row, let section):
            let style = page.rows.style(section), id = line.id
            if let shared = row.sharedTask {
                sharedWere[id] = shared
                let measure = TaskRowHeight(shared, style)
                measures[id] = (style, measure)
                return measure.height(in: width, scale: scale) { TaskRowFacts(shared, style) }
            }
            guard let task = row.ownTask else { return ask(line) }
            if let known = measures[id], known.style.isAsTall(as: style) { return known.height.height(in: width, scale: scale) { TaskRowFacts(task, style) } }
            let measure = withObservationTracking { TaskRowHeight(task, style) } onChange: { [weak self] in self?.willChange(id) }
            measures[id] = (style, measure)
            return measure.height(in: width, scale: scale) { TaskRowFacts(task, style) }
        case .add(let closed):
            return closed
        case .gap:
            return TaskTableRowView.gap
        case .header, .event, .foot:
            return ask(line)
        }
    }

    /// The task of a row is about to change: its row is measured again, and drawn again where it is ink, once it has and before anything of
    /// it is seen.
    nonisolated private func willChange(_ id: TaskTableLine.ID) {
        guard Thread.isMainThread else { return Task { @MainActor in self.willChange(id) }.release() }
        MainActor.assumeIsolated {
            measures[id] = nil
            said[id] = nil
            stale.insert(id)
            table.needsLayout = true
        }
    }

    private func remeasure() {
        guard isReady, !stale.isEmpty else { return }
        let changed = stale
        stale = []
        remeasure { changed.contains($0.id) }
        table.enumerateAvailableRowViews { view, row in
            guard view.numberOfColumns > 0, let cell = view.view(atColumn: 0) as? TaskTableCell, cell.isInk, row < lines.count,
                  changed.contains(lines[row].id), !isGone(lines[row]) else { return }
            fill(cell, with: lines[row])
        }
    }

    /// A task that was deleted has nothing left to be read: its row stays as it was until the page takes it out.
    private func isGone(_ line: TaskTableLine) -> Bool { line.task.map { $0.isDeleted || $0.modelContext == nil } ?? false }

    /// A section's rows may have another style now (the compact ones of Settings, no Group under its own header), and a shared task other words.
    private func remeasureWhatIsOther() {
        remeasure { line in
            guard case .row(let row, let section) = line, let known = self.measures[line.id] else { return false }
            return !known.style.isAsTall(as: self.page.rows.style(section)) || row.sharedTask != self.sharedWere[line.id]
        }
    }

    private func remeasure(where isAsked: (TaskTableLine) -> Bool) {
        var rows = IndexSet()
        for (row, line) in lines.enumerated() where isAsked(line) && !isGone(line) {
            let before = heights[line.id]
            heights[line.id] = nil
            if before != height(of: line) { rows.insert(row) }
        }
        guard !rows.isEmpty else { return }
        let isOver = beginChange()
        defer { isOver() }
        let before = standing()
        note(rows)
        stand(as: before, by: nil)
    }

    /// The tallness of a line that is not a task's: SwiftUI lays it out, once for each kind.
    private func ask(_ line: TaskTableLine) -> CGFloat {
        if case .header(_, _, let kind) = line, let known = kinds[kind] { return known }
        let host = sizer ?? NSHostingView(rootView: AnyView(EmptyView()))
        if sizer == nil {
            // In the window, which says how fine its pixels are: outside of one half points are rounded away. Not below the toolbar, under which it
            // stands there.
            host.isHidden = true
            host.safeAreaRegions = []
            scroll.addSubview(host)
            sizer = host
        }
        host.rootView = AnyView(hosted(line, measured: { _ in }).frame(width: width))
        let height = (host.fittingSize.height * 2).rounded() / 2
        host.rootView = AnyView(EmptyView())
        if case .header(_, _, let kind) = line { kinds[kind] = height }
        return height
    }

    /// When "Add task" last had another height.
    private var steppedAt: TimeInterval = 0
    private var kinds: [String: CGFloat] = [:]
    private var sizer: NSHostingView<AnyView>?

    /// A live line says how tall it is by itself: "Add task" opens its card, and no reckoning is left alone with a mistake.
    ///
    /// It says so a moment after it was laid out, and the list may be of another width by then, which it was reckoned for: what is said of the width
    /// before is not heard. (Heard, a title had a line too many for a moment, or for good when it was out of sight by the time it could speak again.)
    private func hasMeasured(_ id: TaskTableLine.ID, _ size: CGSize) {
        let height = TaskRowHeight.onPixels(size.height, scale: scale), isWidthBefore = abs(size.width - width) > 0.5
        guard isReady, !hasLeft, !isWidthBefore, let known = heights[id], abs(known - height) > 0.25 else { return }
        #if DEBUG
        if id != .add { TaskTableRecord.corrections.append("\(known) was \(height): \(lines.first { $0.id == id }?.task?.title ?? "\(id)")") }
        #endif
        heights[id] = height
        guard let row = lines.firstIndex(where: { $0.id == id }) else { return }
        let isOver = beginChange()
        defer { isOver() }
        let before = standing()
        note([row])
        // A height that comes step by step, as the card's does for the description's buttons, is a motion already, and the list goes along at each
        // step: on a way of its own it came after, and the words went down and up again. What comes at once (a card that opens, a title's next
        // line) is given one.
        let isAStep = abs(known - height) < 12 || Self.clock - steppedAt < 0.05
        if id == .add { steppedAt = Self.clock }
        stand(as: before, by: id == .add && !isAStep && !environment.accessibilityReduceMotion ? (HITMotion.Role.enter.arrival, .easeOut) : nil)
    }

    // MARK: - What stands still

    /// Until what it gives back is called, whatever moves the list is this and nobody's scroll.
    private func beginChange() -> () -> Void {
        guard !scroll.isInChange else { return {} }
        scroll.isInChange = true
        return { [scroll] in
            scroll.isInChange = false
            NotificationCenter.default.post(name: TaskTableScrollView.hasChanged, object: scroll)
        }
    }

    /// Where the list and the lines that count stood before a change of its rows.
    private struct Standing {
        let offset: CGFloat
        /// The first line whose top is in sight and where it begins, then some of those above it and where they end, the nearest first: the
        /// list goes by the first of them that is still there. None at the very top, where what is new is to be seen.
        let marks: [(id: TaskTableLine.ID, y: CGFloat, isAbove: Bool)]
        /// "Add task", with its card and the room under it.
        let add: NSRect?
    }

    private func standing() -> Standing {
        let clip = scroll.contentView.bounds, top = clip.minY + scroll.contentInsets.top
        var marks: [(id: TaskTableLine.ID, y: CGFloat, isAbove: Bool)] = []
        if top > 0.5 {
            let rows = table.rows(in: clip)
            if let first = (rows.lowerBound..<min(rows.upperBound, lines.count)).first(where: { table.rect(ofRow: $0).minY >= top - 0.5 }) {
                marks = [(lines[first].id, table.rect(ofRow: first).minY, false)]
                    + (max(0, first - 40)..<first).reversed().map { (lines[$0].id, table.rect(ofRow: $0).maxY, true) }
            }
        }
        return Standing(offset: clip.minY, marks: marks, add: addRow.map { table.rect(ofRow: $0) })
    }

    private var addRow: Int? { lines.lastIndex { $0.id == .add } }
    /// Between the first and the last event of a scroll.
    private var isUnderFingers = false

    /// Puts the list where nothing has moved that nobody asked to: whatever came or went above, the first line in sight stands where it
    /// stood, and so does the open card at the window's foot, with the rows above it rising or coming down (round 44). The list ends
    /// where it can stay.
    ///
    /// AppKit puts the rows in their new places at once and has Core Animation draw their way there (`way`). The list is given its new
    /// place in the same moment and is drawn on its way with the same animation: the two cancel out for all that stands still, to the pixel,
    /// at any speed.
    private func stand(as before: Standing, by way: (duration: TimeInterval, curve: CAMediaTimingFunctionName)?) {
        guard table.numberOfRows > 0 else { return }
        let clip = scroll.contentView, height = clip.bounds.height, top = -scroll.contentInsets.top
        // The table has as much room under its last row as over its first.
        let end = max(top, table.rect(ofRow: table.numberOfRows - 1).maxY + table.rect(ofRow: 0).minY + scroll.contentInsets.bottom - height)
        var now = before.offset
        let rows = before.marks.isEmpty ? [:] : Dictionary(lines.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        if let mark = before.marks.first(where: { rows[$0.id] != nil }), let row = rows[mark.id] {
            now += (mark.isAbove ? table.rect(ofRow: row).maxY : table.rect(ofRow: row).minY) - mark.y
        }
        var next = min(max(now, top), end)
        if page.rows.cardIsOpen(), !isUnderFingers, let old = before.add, let row = addRow {
            let new = table.rect(ofRow: row), moved = new.minY - old.minY - (now - before.offset)
            // The room of the row that has to be in the window: `HITSpacing.l` under the card.
            let margin = HITSpacing.l - ListMetrics.rowBottomInset - HITSpacing.xs - closedAddHeight
            let had = before.offset + height - margin - old.maxY, left = now + height - margin - new.maxY
            if old.minY < before.offset + height {
                if left < 0, moved > 0 || new.height > old.height {
                    // Its title never goes over the top.
                    next = max(now, min(now + max(-left, moved), end, new.minY - scroll.contentInsets.top))
                } else if moved < 0, had < -moved {
                    next = max(top, min(next, now + moved))
                }
            }
        }
        let seen = clip.layer?.presentation()?.bounds.minY ?? before.offset
        if clip.bounds.minY != next {
            // Not inside the rows' own animation, which the list would take part in twice.
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0
            NSAnimationContext.current.allowsImplicitAnimation = false
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: next))
            scroll.reflectScrolledClipView(clip)
            NSAnimationContext.endGrouping()
        }
        guard let way, !isUnderFingers, abs(seen - next) > 0.5 else { return }
        let move = CABasicAnimation(keyPath: "bounds.origin.y")
        move.duration = way.duration
        move.timingFunction = CAMediaTimingFunction(name: way.curve)
        move.isAdditive = true
        move.fromValue = seen - next
        move.toValue = 0
        move.fillMode = .backwards
        clip.layer?.add(move, forKey: "taskTable")
    }

    /// The room that "Add task" has under it (`ListMetrics.addRowRoom`).
    private var closedAddHeight: CGFloat {
        guard let row = addRow, case .add(let closed) = lines[row] else { return 0 }
        return closed - InlineAddRow.closedHeight(room: 0)
    }

    // MARK: - Rows

    func numberOfRows(in tableView: NSTableView) -> Int { isReady ? lines.count : 0 }

    /// AppKit may ask for a row of the list as it was in the middle of a change.
    private func line(_ row: Int) -> TaskTableLine? { lines.indices.contains(row) ? lines[row] : nil }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { line(row).map(height) ?? tableView.rowHeight }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { line(row)?.isHeader ?? false }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        // A header's row view has a line of its own on top: it is never another row's.
        let kind: NSUserInterfaceItemIdentifier = line(row)?.isHeader == true ? .taskTableHeader : .taskTableRow
        let view = tableView.makeView(withIdentifier: kind, owner: nil) as? TaskTableRowView ?? TaskTableRowView()
        view.identifier = kind
        dress(view, row)
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let line = line(row) else { return nil }
        page.rows.comes(line)
        // One card, one view for as long as the page is on show: what is typed in it is in no other.
        if case .add = line, let addCell { return addCell }
        let cell = tableView.makeView(withIdentifier: .taskTableCell, owner: nil) as? TaskTableCell ?? TaskTableCell()
        cell.identifier = .taskTableCell
        if case .add = line {
            cell.identifier = nil
            addCell = cell
        }
        fill(cell, with: line)
        return cell
    }

    // MARK: - Ink and live rows

    /// A list that has not moved for so long rests.
    private let rest: TimeInterval = 0.1
    private var movedAt: TimeInterval = 0
    /// Fingers that hold the list still for a moment are about to go on.
    private var isMoving: Bool { Self.clock - movedAt < (isUnderFingers ? 1 : rest) }
    private static var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var isWaiting = false
    /// Until then a row is on its way over the lists, and may be let go between two others.
    private var carriedUntil: TimeInterval = 0

    /// Who has the pictures.
    private enum Ink {
        /// Everybody: a live row costs 8 ms to bring and half a one in every frame that it moves, and is worth it only where something is done
        /// with it. So a row is ink until the mouse is on it, it is chosen, it is on its way out or a row is carried over the list; then it is
        /// live, and stays so for as long as it is on the page.
        case atRest
        /// Who goes from control to control with the keyboard finds the ones in the rows: they are live once the list rests.
        case onTheWay
        /// Nobody: VoiceOver has live rows alone, and so has whoever sees colors or contrasts in a way that only SwiftUI answers.
        case never
    }

    private var isInkTheLiveRow: Bool {
        #if DEBUG
        // Their tests are about when a row is which, on any Mac.
        if TaskTableRecord.goesByKeyboard != nil { return true }
        #endif
        return TaskRowPicture.isTheLiveRow(scale: scale)
    }

    private var inkIs: Ink {
        #if DEBUG
        if TaskTableRecord.isAlwaysLive { return .never }
        #endif
        guard isInkTheLiveRow else { return .never }
        let looks = NSWorkspace.shared
        guard !looks.isVoiceOverEnabled, !TaskRowSpeech.forced, !looks.accessibilityDisplayShouldDifferentiateWithoutColor,
              !looks.accessibilityDisplayShouldIncreaseContrast else { return .never }
        #if DEBUG
        if let goesByKeyboard = TaskTableRecord.goesByKeyboard { return goesByKeyboard ? .onTheWay : .atRest }
        #endif
        return NSApp.isFullKeyboardAccessEnabled ? .onTheWay : .atRest
    }

    private func hasMoved() {
        movedAt = Self.clock
        lookLater(rest)
    }

    /// Somebody may need a live row now. While the list moves nobody does.
    private func lookLater(_ wait: TimeInterval = 0) {
        guard !isWaiting else { return }
        isWaiting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            MainActor.assumeIsolated {
                self?.isWaiting = false
                self?.look()
            }
        }
    }

    /// One row at a time, the one under the mouse first, built in one frame and shown in the next, so that a scroll which begins meanwhile waits
    /// for no more than that.
    private func look() {
        guard !hasLeft, isReady else { return }
        guard !isMoving || wantsAll else { return lookLater(rest) }
        let wanted = wantedCells()
        guard let first = wanted.first else { return }
        if first.isPrepared { comeAlive(first) } else { prepare(first) }
        if first.isInk || wanted.count > 1 { lookLater(1.0 / 120) }
    }

    /// In a list sorted by hand a row that is carried is let go between two others, which say where (`HandDropZone`).
    private var wantsAll: Bool { page.rows.isByHand && Self.clock < carriedUntil }

    /// The rows in ink that somebody needs.
    private func wantedCells() -> [TaskTableCell] {
        let mouse = rowUnderTheMouse, chosen = page.selection.wrappedValue, wantsAll = wantsAll || inkIs != .atRest
        var cells: [(cell: TaskTableCell, distance: Int)] = []
        table.enumerateAvailableRowViews { view, row in
            guard view.numberOfColumns > 0, let cell = view.view(atColumn: 0) as? TaskTableCell, cell.isInk, row < lines.count, !isGone(lines[row]) else { return }
            guard wantsAll || row == mouse || (chosen != nil && lines[row].selection == chosen) else { return }
            cells.append((cell, abs(row - (mouse ?? 0))))
        }
        return cells.sorted { $0.distance < $1.distance }.map(\.cell)
    }

    private var rowUnderTheMouse: Int? {
        guard let window = table.window else { return nil }
        let place = table.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard table.visibleRect.contains(place) else { return nil }
        let row = table.row(at: place)
        return row < 0 ? nil : row
    }

    private func comeAlive(_ cell: TaskTableCell) {
        if cell.isPrepared, let host = cell.host { return cell.show(host) }
        guard let line = lineInInk(cell) else { return }
        fill(cell, with: line, isNeeded: true)
    }

    private func prepare(_ cell: TaskTableCell) {
        guard let line = lineInInk(cell) else { return }
        cell.prepare(host(of: line, for: cell))
    }

    private func lineInInk(_ cell: TaskTableCell) -> TaskTableLine? {
        guard cell.isInk, let line = lines.first(where: { $0.id == cell.line }), !isGone(line) else { return nil }
        return line
    }

    private var addCell: TaskTableCell?

    /// `isNeeded`: somebody needs the live row. Else it is a picture where one is to be had, and a live row stays what it is.
    private func fill(_ cell: TaskTableCell, with line: TaskTableLine, isNeeded: Bool = false) {
        let isLive = cell.line == line.id && cell.superview != nil && !cell.isInk
        cell.line = line.id
        cell.comesAlive = { [weak self] in self?.comeAlive($0) }
        if case .gap = line { return cell.showNothing() }
        if !isNeeded, !isLive, let facts = ink(for: line) { return cell.show(facts, compact: page.rows.style(line.section).compact) }
        cell.show(host(of: line, for: cell))
    }

    /// The cell's own, with the line in it.
    private func host(of line: TaskTableLine, for cell: TaskTableCell) -> TaskTableHost<Hosted> {
        let hosted = hosted(line) { [weak self] in self?.hasMeasured(line.id, $0) }
        guard let host = cell.host as? TaskTableHost<Hosted> else { return TaskTableHost(rootView: hosted) }
        withTransaction(transaction) { host.rootView = hosted }
        return host
    }

    /// What a picture of the line says; nil: only the live row will do.
    private func ink(for line: TaskTableLine) -> TaskRowFacts? {
        guard let task = line.task, !page.rows.isBusy(task.id), !wantsAll else { return nil }
        switch inkIs {
        case .never: return nil
        case .onTheWay where !isMoving: return nil
        default: break
        }
        let facts = facts(of: task, line.id, page.rows.style(line.section))
        return TaskRowPicture.draws(facts, in: width) ? facts : nil
    }

    /// What the rows say that have been ink, until their tasks change. So each task is watched once, however often its row comes by: every
    /// watch lasts until the task changes, and all of them would tell of it.
    private var said: [TaskTableLine.ID: (style: TaskRowStyle, facts: TaskRowFacts)] = [:]

    private func facts(of task: TaskItem, _ id: TaskTableLine.ID, _ style: TaskRowStyle) -> TaskRowFacts {
        if let known = said[id], known.style.isAsTall(as: style) {
            guard known.style != style else { return known.facts }
            // Only the hour is another, and the same is read of the task.
            let facts = TaskRowFacts(task, style)
            said[id] = (style, facts)
            return facts
        }
        let facts = withObservationTracking { TaskRowFacts(task, style) } onChange: { [weak self] in self?.willChange(id) }
        said[id] = (style, facts)
        return facts
    }

    private func hosted(_ line: TaskTableLine, measured: @escaping (CGSize) -> Void) -> Hosted {
        let insets: EdgeInsets = switch line {
        case .header: EdgeInsets(top: TaskTableRowView.headerMargin, leading: 0, bottom: TaskTableRowView.headerMargin, trailing: 0)
        case .add: ListMetrics.rowInsets(compact: false)
        case .row(_, let section): ListMetrics.rowInsets(compact: page.rows.style(section).compact)
        case .foot: page.rows.footInsets ?? ListMetrics.rowInsets(compact: page.rows.style(0).compact)
        case .event, .gap: ListMetrics.rowInsets(compact: page.rows.style(0).compact)
        }
        return Hosted(id: line.id, insets: insets, environment: environment, measured: measured, content: page.content(line))
    }

    /// What of a row AppKit draws: the hairline under it, a completion's flash behind it.
    private func dress(_ view: NSTableRowView, _ row: Int) {
        guard let view = view as? TaskTableRowView, row < lines.count else { return }
        view.isHeader = lines[row].isHeader
        // Under the very last there is nothing to be told apart.
        switch lines[row] {
        case _ where row == lines.count - 1: view.line = nil
        case .header: view.line = TaskTableRowView.margin
        case .row, .event: view.line = TaskTableRowView.margin + ListMetrics.horizontalInset + TaskRowMetrics.checkSize + 2 + TaskRowMetrics.checkGap
        case .gap, .add, .foot: view.line = nil
        }
        if case .row(let task, _) = lines[row], page.rows.isFlashing(task.id) {
            view.flash = NSColor(Theme.accent.opacity(0.12))
        } else {
            view.flash = nil
        }
    }

    private func followTheTheme() {
        withObservationTracking { _ = ThemeStore.shared.palette } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, !self.hasLeft else { return }
                self.said = [:]
                self.table.enumerateAvailableRowViews { view, row in
                    view.needsLayout = true
                    guard view.numberOfColumns > 0, let cell = view.view(atColumn: 0) as? TaskTableCell, cell.isInk, row < self.lines.count else { return }
                    cell.drawAgain()
                    self.fill(cell, with: self.lines[row])
                }
                self.followTheTheme()
            }
        }
    }

    // MARK: - The chosen row

    /// The rows are being changed: what AppKit says of the selection meanwhile is nobody's choice.
    private var isChanging = false

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { line(row)?.selection != nil }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isChanging else { return }
        let row = table.selectedRow
        page.selection.wrappedValue = lines.indices.contains(row) ? lines[row].selection : nil
    }

    private func followTheSelection() {
        withObservationTracking { _ = page.selection.wrappedValue } onChange: { [weak self] in
            // Once it has changed.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, !self.hasLeft else { return }
                    self.select()
                    // A key may complete it next, and only a live row shows how.
                    self.lookLater()
                    self.followTheSelection()
                }
            }
        }
    }

    private func select() {
        guard isReady else { return }
        let chosen = page.selection.wrappedValue
        let row = chosen.flatMap { chosen in lines.firstIndex { $0.selection == chosen } } ?? -1
        guard row != table.selectedRow else { return }
        isChanging = true
        table.selectRowIndexes(row < 0 ? [] : [row], byExtendingSelection: false)
        isChanging = false
    }

    /// Letters typed go to the task whose title begins with them.
    func tableView(_ tableView: NSTableView, typeSelectStringFor column: NSTableColumn?, row: Int) -> String? {
        guard case .row(let task, _)? = line(row) else { return nil }
        return task.filterTitle
    }

    // MARK: - Menus, drags and swipes

    private func menu(_ row: Int, for event: NSEvent) -> NSMenu? {
        guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? TaskTableCell else { return nil }
        comeAlive(cell)
        guard let host = cell.host as? TaskTableHost<Hosted>, host.superview === cell else { return nil }
        if let menu = host.menuOfItsOwn(for: event) { return menu }
        // Beside the row it is the row's too.
        let middle = host.convert(NSPoint(x: host.bounds.midX, y: host.bounds.midY), to: nil)
        return NSEvent.mouseEvent(with: event.type, location: middle, modifierFlags: event.modifierFlags, timestamp: event.timestamp, windowNumber: event.windowNumber,
                                  context: nil, eventNumber: event.eventNumber, clickCount: 1, pressure: 1).flatMap(host.menuOfItsOwn)
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        guard case .row(let row, _)? = line(row) else { return nil }
        switch row.kind {
        case .own(let task): return TaskDrag.canDrag(task, byHand: page.rows.isByHand) ? TaskDrag.lift(.init(task)) : nil
        case .shared(let shared): return TaskDrag.canDrag(shared) ? TaskDrag.lift(.init(shared)) : nil
        }
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt point: NSPoint, forRowIndexes rows: IndexSet) {
        carriedUntil = .infinity
        lookLater()
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        carriedUntil = 0
        RowUnderTheMouse.clear()
    }

    func tableView(_ tableView: NSTableView, rowActionsForRow row: Int, edge: NSTableView.RowActionEdge) -> [NSTableViewRowAction] {
        guard let tomorrow = page.rows.tomorrow, let delete = page.rows.delete, case .row(let row, _)? = line(row) else { return [] }
        let canWrite = row.sharedTask?.canWrite ?? true, movesDate = row.ownTask.map(TaskRescheduling.movesDate(of:)) ?? true
        let buttons = edge == .leading ? TaskRowSwipeButton.leading(canWrite: canWrite, movesDate: movesDate, hasPickDate: false)
            : TaskRowSwipeButton.trailing(canWrite: canWrite)
        return buttons.map { button in
            let action = NSTableViewRowAction(style: .regular, title: button == .delete ? "Delete" : "Tomorrow") { [weak self] _, _ in
                self?.table.rowActionsVisible = false
                button == .delete ? delete(row) : tomorrow(row)
            }
            action.backgroundColor = NSColor(button == .delete ? Color.red : .orange)
            action.image = NSImage(systemSymbolName: button == .delete ? "trash" : "sunrise", accessibilityDescription: nil)
            return action
        }
    }
}

private extension NSUserInterfaceItemIdentifier {
    static let taskTableRow = NSUserInterfaceItemIdentifier("taskTableRow")
    static let taskTableHeader = NSUserInterfaceItemIdentifier("taskTableHeader")
    static let taskTableCell = NSUserInterfaceItemIdentifier("taskTableCell")
}

private extension Task where Success == Void, Failure == Never {
    /// Left to itself.
    func release() {}
}
#endif
