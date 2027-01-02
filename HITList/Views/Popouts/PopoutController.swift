import SwiftUI
import SwiftData
import HITListCore

/// What is popped out over the lists, as plain values so tests can drive it: at most one quick-add card
/// (floating, or expanded in place inside a list) and at most one task. Opening one closes the other.
struct PopoutState: Equatable {
    /// Where the quick-add card shows.
    enum Placement: Hashable {
        /// iPhone: docked above the keyboard. Mac and iPad: the panel near the top of the window.
        case floating
        /// Expanded in place of the "Add task" row whose key this is (the Mac's inline add).
        case inline(String)
    }

    /// One open quick-add card. `savedCount` counts the tasks added without closing it.
    struct QuickAdd: Equatable {
        /// Which card this is: its stored draft (`QuickAddDraftStore`) belongs to it and to no other.
        var id = UUID()
        var context: QuickAddContext
        var placement: Placement
        var savedCount = 0
        /// iPhone: the card is being put away (fading while it rides the keyboard down); the host removes
        /// it when the keyboard has gone.
        var isClosing = false
    }

    private(set) var quickAdd: QuickAdd?
    private(set) var taskID: UUID?
    /// A shared task open in its editor (brief 62): one task at a time, a shared one or one of yours.
    private(set) var sharedTask: SharedTaskRef?

    var isQuickAddOpen: Bool { quickAdd != nil }
    var isFloatingQuickAddOpen: Bool { quickAdd?.placement == .floating }
    var isQuickAddClosing: Bool { quickAdd?.isClosing == true }
    var isTaskOpen: Bool { taskID != nil }
    var isSharedTaskOpen: Bool { sharedTask != nil }
    /// The floating "+" hides while anything is popped out.
    var showsAddButton: Bool { quickAdd == nil && taskID == nil && sharedTask == nil }

    func isInlineOpen(_ key: String) -> Bool { quickAdd?.placement == .inline(key) }

    /// A new card, unless `id` names one being put back after a relaunch.
    mutating func openQuickAdd(_ context: QuickAddContext, placement: Placement = .floating, id: UUID = UUID()) {
        taskID = nil
        sharedTask = nil
        quickAdd = QuickAdd(id: id, context: context, placement: placement)
    }

    /// A task was added: the card stays open (empty) for the next one.
    mutating func didSave() {
        quickAdd?.savedCount += 1
    }

    mutating func closeQuickAdd() {
        quickAdd = nil
    }

    /// Starts putting the card away; `closeQuickAdd` finishes it.
    mutating func beginClosingQuickAdd() {
        quickAdd?.isClosing = true
    }

    /// Closes the inline card only if it is the one at `key` (another row may have opened since).
    mutating func closeInline(_ key: String) {
        if isInlineOpen(key) { quickAdd = nil }
    }

    mutating func openTask(_ id: UUID) {
        quickAdd = nil
        sharedTask = nil
        taskID = id
    }

    mutating func closeTask() {
        taskID = nil
    }

    mutating func openSharedTask(_ ref: SharedTaskRef) {
        quickAdd = nil
        taskID = nil
        sharedTask = ref
    }

    mutating func closeSharedTask() {
        sharedTask = nil
    }

    mutating func closeAll() {
        quickAdd = nil
        taskID = nil
        sharedTask = nil
    }
}

/// A task of a shared list, by its id and its list's (brief 62).
struct SharedTaskRef: Hashable, Identifiable {
    let taskID: UUID
    let listID: UUID
    var id: UUID { taskID }

    init(taskID: UUID, listID: UUID) {
        self.taskID = taskID
        self.listID = listID
    }

    init(_ row: SharedRow) {
        self.init(taskID: row.id, listID: row.listID)
    }
}

/// What a list's selection holds (briefs 62, 64): a task of yours or a shared task; the popout host draws the editor
/// of either.
enum ListSelection: Hashable {
    case task(TaskItem)
    case shared(SharedTaskRef)
}

/// The one presenter for HITList's popouts, shared through the environment by every list (Today,
/// projects, labels, filters, Inbox, Upcoming, Flipboard). `ContentView` owns it and draws the popouts.
@MainActor
@Observable
final class PopoutController {
    /// Changed only through `update`, which keeps the stored quick-add draft in step with the card.
    private(set) var state = PopoutState()
    /// Where the open card's draft is kept (`QuickAddDraftStore`); tests pass their own.
    @ObservationIgnored let draftDefaults: UserDefaults
    /// The quick-add cards open in this process, in any window, so a second Mac window does not open
    /// the same stored card again.
    private static var liveCards: Set<UUID> = []
    /// Every controller alive in this process (one per window), held weakly: `isAnyCardOpen`.
    private static let controllers = NSHashTable<PopoutController>.weakObjects()

    #if DEBUG || RESPONSE_PROBE
    /// The controllers of the windows open now, for tests that drive the whole app's view.
    static var live: [PopoutController] { controllers.allObjects }
    #endif

    /// The "Add task" row whose card is open, by its key. What the lists read: `state` is told of with every task that is added and every
    /// editor that opens, and a list that reads it brings all its rows up to date each time (round 46).
    private(set) var inlineKey: String?

    /// The iPhone's screen is dark behind the card that is up, or on its way (`QuickAddShade`).
    private(set) var shadesTheScreen = false

    /// Whether any window has a quick-add card or a task's card open: the app does not end or relaunch itself under
    /// something a person is typing in (`SyncEngineMoveFinish`).
    static var isAnyCardOpen: Bool {
        controllers.allObjects.contains { !$0.state.showsAddButton }
    }

    /// The shared tasks (brief 64): completing and undoing one from its editor; tests pass their own.
    @ObservationIgnored let sharedRows: SharedRows

    init(draftDefaults: UserDefaults = AppGroup.notes, center: NotificationCenter = .default, sharedRows: SharedRows = .shared) {
        self.draftDefaults = draftDefaults
        self.sharedRows = sharedRows
        Self.controllers.add(self)
        // Another Apple account took over this device (`AccountSwitch`): nothing the previous person typed
        // or completed stays on screen for the next one.
        accountObserver = center.addObserver(forName: .accountDidSwitch, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.accountDidSwitch() }
        }
        // Claude completed a task through the connector (brief 43): the same Undo toast a completion in the
        // app shows, so it is one click from undone (brief 49).
        claudeObserver = center.addObserver(forName: .claudeDidCompleteTask, object: nil, queue: .main) { [weak self] note in
            guard let record = note.userInfo?[ClaudeConnector.completedTaskKey] as? CompletedTask else { return }
            MainActor.assumeIsolated { self?.showToast(record) }
        }
    }

    /// Live as long as the controller (one per window); the blocks hold it weakly.
    @ObservationIgnored private var accountObserver: NSObjectProtocol?
    @ObservationIgnored private var claudeObserver: NSObjectProtocol?

    /// Closes every popout (the card's stored draft goes with it) and drops the undo toasts (a move's too) without undoing.
    func accountDidSwitch() {
        closeAll()
        _ = toast.takeAll()
        listToast = nil
        moveToast = nil
        awaitedToast = nil
        addedToast = nil
    }
    /// The task the task popout shows; kept in step with `state.taskID`. Written only when it changes (`setTask`).
    private(set) var task: TaskItem?
    /// The list on screen, so ⌘N and the toolbar "+" add into it. Every list's appearance sets it; the same value
    /// again is not a change (brief 164: an Observable property tells its readers of every write).
    var listContext: QuickAddContext = .today

    /// Sets the list on screen when it differs: the same list again tells nobody.
    func setListContext(_ context: QuickAddContext) {
        if listContext != context { listContext = context }
    }

    /// How many times `state` or `task` was written, for tests: a call that changes nothing writes nothing.
    @ObservationIgnored private(set) var writes = 0

    private func setTask(_ new: TaskItem?) {
        guard task !== new else { return }
        task = new
        writes += 1
    }
    /// "Completed ‘Title’ · Undo" after completing a task from its popout (the lists keep their own).
    var toast = CompletionToastState()
    /// iPhone: the undo toast the list on screen is showing, which `PopoutHost` draws (`completionToast`).
    private(set) var listToast: ListToast?

    /// A list's toast as `PopoutHost` draws it. `owner` is the list that showed it, so a list leaving
    /// the screen only takes down its own.
    struct ListToast {
        let owner: UUID
        let message: String
        let undo: () -> Void
        /// The list's side margin (`listMargin`), for the toast to start on its rows' left edge (brief 114: on the
        /// Duo's outer display it sat 15.5 pt in, the rows 20); nil keeps the island's side inset.
        var margin: CGFloat? = nil
    }
    /// A deletion waiting for the user's yes; `PopoutHost` shows the dialog. Nil when nothing is pending. Every Delete of a
    /// task asks, once (brief 213; George, 2026-12-03: "always ask/confirm before outright deleting a task"): a row's
    /// swipe and its menu, a shared task's, a Flipboard switch's. The two cards ask with a dialog of their own and then
    /// delete without coming here (`TaskPopout.deleteAnswered`, `SharedTaskPopout.deleteAnswered`).
    private(set) var pendingDelete: PendingDelete?

    struct PendingDelete {
        let title: String
        /// Under the question: what else goes with the task (its sub-tasks), and whether it can be undone.
        var message = PendingDelete.message(subtasks: 0)
        /// The task's id, read while it certainly existed; nil for a shared task (known by its title).
        var taskID: UUID? = nil
        /// Whether the task is still there when Delete is tapped: the question may wait while an import, another
        /// window or another device deletes it, and `perform` then holds a model that is gone (round 32, brief 157).
        var isStillThere: () -> Bool = { true }
        let perform: () -> Void

        /// What is true of the delete: a task's can't be undone; a Flipboard switch's (`undoable`) shows a toast with
        /// Undo for its lifetime (`CompletionToastState.lifetime`, five seconds).
        static func message(subtasks: Int, undoable: Bool = false) -> String {
            let after = undoable ? "You can undo this for a few seconds after." : "This can’t be undone."
            switch subtasks {
            case 0: return after
            case 1: return "Its sub-task goes with it. " + after
            default: return "Its \(subtasks) sub-tasks go with it. " + after
            }
        }
    }

    // MARK: Delete

    /// Every Delete of a task outside its card comes through here with what deleting means for it (`perform`), which
    /// runs only on the dialog's Delete. `undoable`: the caller offers Undo afterwards (the Flipboard's toast), and the
    /// dialog says so.
    func requestDelete(_ task: TaskItem, undoable: Bool = false, perform: @escaping () -> Void) {
        let id = task.id
        let context = task.modelContext
        pendingDelete = PendingDelete(title: task.title,
                                      message: PendingDelete.message(subtasks: task.subtasks?.count ?? 0, undoable: undoable),
                                      taskID: id, isStillThere: { context.map { Self.taskExists(id, in: $0) } ?? false },
                                      perform: perform)
    }

    /// A task row's swipe to Delete, however the swipe was made (a tap on the button, carried through from the row or the
    /// button, a trackpad): the same question as every Delete. A list has no undo for a delete (brief 183, round 38's
    /// ruling).
    func requestSwipeDelete(_ task: TaskItem, perform: @escaping () -> Void) {
        requestDelete(task, perform: perform)
    }

    /// The same for a task known by its title alone (a shared task, brief 62).
    func requestDelete(title: String, perform: @escaping () -> Void) {
        pendingDelete = PendingDelete(title: title, perform: perform)
    }

    /// A shared task's swipe to Delete: the same question.
    func requestSwipeDelete(title: String, perform: @escaping () -> Void) {
        requestDelete(title: title, perform: perform)
    }

    /// Delete in the question: runs the delete, unless its task has gone meanwhile (then nothing is left to do).
    func confirmPendingDelete() {
        let pending = pendingDelete
        pendingDelete = nil
        guard let pending, pending.isStillThere() else { return }
        pending.perform()
    }

    func cancelPendingDelete() { pendingDelete = nil }

    // MARK: Quick add

    /// A fresh card: it starts empty, whatever is stored (only the card that was open gets that back). Asked for over a card with a task
    /// begun in it (⌘N once more), that one stays: until 1.0.3 it was emptied without a word (review 247).
    func openQuickAdd(_ context: QuickAddContext? = nil, placement: PopoutState.Placement = .floating) {
        guard !nextTaskIsBegun || state.quickAdd?.isClosing != false else { return }
        #if os(iOS)
        // The "+" is answered in the next frame (round 46): the screen grows dark for the card, which is seen once it is built and the keyboard
        // is up. That takes a sixth of a second, and half of one the first time in a launch.
        if placement == .floating, !shadesTheScreen {
            shadesTheScreen = true
            CATransaction.flush()
        }
        #endif
        setTask(nil)
        dismissAddedToast()
        update { $0.openQuickAdd(context ?? listContext, placement: placement) }
        shadeTheScreen(for: state) // no card, no dark
    }

    func closeQuickAdd() { update { $0.closeQuickAdd() } }
    func beginClosingQuickAdd() { update { $0.beginClosingQuickAdd() } }
    func closeInline(_ key: String) { update { $0.closeInline(key) } }
    func didSave() { update { $0.didSave() } }

    /// iPhone's Discard: the draft goes at once, before the card has finished fading.
    func discardQuickAddDraft() {
        if let id = state.quickAdd?.id { QuickAddDraftStore.clear(card: id, from: draftDefaults) }
    }

    /// Launch, and each new Mac window: if the app was killed (or quit) with a quick-add card open and
    /// something in it, that card opens again, floating, in the list it belonged to, with everything it
    /// held (the card reads it back by its id). Nothing happens if a card is already up here, or the
    /// stored card is open in another window.
    @discardableResult
    func reopenStoredQuickAdd() -> Bool {
        hasLookedForACard = true
        for key in Preferences.legacyQuickAddDraftKeys { draftDefaults.removeObject(forKey: key) }
        #if DEBUG
        if openDebugInlineCard() { return true }
        #endif
        guard state.quickAdd == nil, let stored = storedCard else { return false }
        setTask(nil)
        update { $0.openQuickAdd(stored.draft.context, placement: .floating, id: stored.cardID) }
        return true
    }

    /// The card that was open when the app was ended, unless another window has it.
    private var storedCard: QuickAddDraftStore.Stored? {
        QuickAddDraftStore.load(from: draftDefaults).flatMap { Self.liveCards.contains($0.cardID) ? nil : $0 }
    }
    /// `reopenStoredQuickAdd` has run: with the window's popouts, a moment after the lists in it come up.
    @ObservationIgnored private var hasLookedForACard = false

    #if DEBUG
    /// Developer aid for window captures without clicks (brief 49), Debug builds only: launched with
    /// `-debugInlineCard "Call Sam"`, the list's inline "Add task" card (key "list") opens with that typed in;
    /// `-debugAskDiscard YES` has it ask "Discard this task?" at once (`InlineAddRow`).
    static var debugInlineCardText: String? { UserDefaults.standard.string(forKey: "debugInlineCard") }
    static var debugAsksDiscard: Bool { UserDefaults.standard.bool(forKey: "debugAskDiscard") }
    /// `-debugCardError "words"`: quick add's card says that they went wrong.
    static var debugCardError: String? { UserDefaults.standard.string(forKey: "debugCardError") }

    private func openDebugInlineCard() -> Bool {
        guard state.quickAdd == nil, let text = Self.debugInlineCardText else { return false }
        let id = UUID()
        update { $0.openQuickAdd(listContext, placement: .inline("list"), id: id) }
        QuickAddDraftStore.save(QuickAddDraft(context: listContext, text: text), card: id, to: draftDefaults)
        return true
    }
    #endif

    /// The window is going away (Mac): its card is no longer live here, but its draft stays stored, so
    /// the next window, or the next launch, opens it again.
    func windowClosed() {
        if let id = state.quickAdd?.id { Self.liveCards.remove(id) }
    }

    /// Dark as long as a card floats that is not on its way out, whatever `openQuickAdd` has said before there was one. Told twice, as `state` is.
    private func shadeTheScreen(for state: PopoutState) {
        let shades = state.isFloatingQuickAddOpen && !state.isQuickAddClosing
        guard shadesTheScreen != shades else { return }
        shadesTheScreen = shades
        withMutation(keyPath: \.shadesTheScreen) {}
    }

    /// Every change to what is popped out goes through here: when a quick-add card goes (closed, replaced
    /// by another card or by a task), its stored draft goes with it. A change that leaves the state as it was
    /// (closing everything on a tab switch with nothing open) writes nothing, so nothing that reads it is
    /// drawn again (brief 164: every iPhone tab switch redrew the popout host and the "+" for nothing).
    private func update(_ change: (inout PopoutState) -> Void) {
        let before = state.quickAdd?.id
        var next = state
        change(&next)
        guard next != state else { return }
        state = next
        // An observable tells of a change ahead of it, and a view that still has something else to draw draws itself there and then:
        // with the old state, and it is not told of the new one. "Add task" at the foot of a list, clicked again after a task was
        // added there, opened a card in one of ten that nobody saw (round 44). Told once more, now that the change stands, that view
        // draws again; whoever has not drawn since is told nothing twice.
        withMutation(keyPath: \.state) {}
        let inline: String? = if case .inline(let key)? = next.quickAdd?.placement { key } else { nil }
        if inlineKey != inline {
            inlineKey = inline
            withMutation(keyPath: \.inlineKey) {}
        }
        shadeTheScreen(for: next)
        writes += 1
        let after = state.quickAdd?.id
        guard before != after else { return }
        nextTaskIsBegun = false
        if inlineCard != nil { inlineCard = nil }
        if let before {
            Self.liveCards.remove(before)
            QuickAddDraftStore.clear(card: before, from: draftDefaults)
        }
        if let after { Self.liveCards.insert(after) }
    }

    // MARK: Task

    func open(_ task: TaskItem) {
        dismissAddedToast()
        setTask(task)
        update { $0.openTask(task.id) }
    }

    func closeTask() {
        setTask(nil)
        update { $0.closeTask() }
    }

    func closeAll() {
        setTask(nil)
        update { $0.closeAll() }
    }

    // MARK: Shared task (briefs 62, 64)

    /// Opens a shared task's editor (`SharedTaskPopout`), which `PopoutHost` draws as it draws yours: the panel on the
    /// Mac and iPad, the sheet on the iPhone.
    func openShared(_ ref: SharedTaskRef) {
        dismissAddedToast()
        setTask(nil)
        update { $0.openSharedTask(ref) }
    }

    func closeSharedTask() {
        update { $0.closeSharedTask() }
    }

    /// Completes a shared task from its editor (who: me, when: now), closes it and shows the toast, whose Undo reopens
    /// it for everyone (`undoCompletions`). `close`: as in `complete`.
    func completeShared(_ row: SharedRow, close: (@escaping () -> Void) -> Void = { $0() }) throws {
        try sharedRows.setCompleted(true, row)
        let record = CompletedTask(id: row.id, title: row.filterTitle, revert: .uncomplete)
        close { [self] in
            if state.sharedTask?.taskID == record.id { closeSharedTask() }
            showToast(record)
        }
    }

    /// Closes the popout if its task no longer exists: deleted on another device (arriving with a sync
    /// import), in another window, or by a script (George, 2026-11-02). True if it closed. `PopoutHost`
    /// calls it when its query for the task comes back empty and after every import.
    ///
    /// The model the popout holds can't be asked: after another context's deletion is merged it still
    /// says `isDeleted == false` and keeps its context (`PopoutTests`), so this asks the store, by the
    /// id kept in `state` (never reading the possibly gone model's attributes).
    @discardableResult
    func closeTaskIfDeleted(in context: ModelContext) -> Bool {
        // A delete question about a task that is gone goes too (brief 157).
        if let asked = pendingDelete?.taskID, !Self.taskExists(asked, in: context) { pendingDelete = nil }
        guard let id = state.taskID else { return false }
        let deletedHere = task?.isDeleted == true
        guard deletedHere || !Self.taskExists(id, in: context) else { return false }
        // At once, without the panel's fade: nothing should draw a task that is gone.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { closeTask() }
        return true
    }

    /// Whether a task with this id is in the store or pending insertion (and not pending deletion). A
    /// failed fetch counts as present, so a hiccup never closes a popout.
    static func taskExists(_ id: UUID, in context: ModelContext) -> Bool {
        let descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })
        return ((try? context.fetchCount(descriptor)) ?? 1) > 0
    }

    /// Completes a task from its popout: saves, closes the popout, and shows the undo toast. (The
    /// popout has already played the check and the completion feedback.)
    ///
    /// `close` is given the closing and the toast, for when the check has been seen; it does them at once unless told otherwise. The task is
    /// completed and saved before (round 46; until 1.0.4 that came with the closing, 0.4 s after the press).
    func complete(_ task: TaskItem, in context: ModelContext, close: (@escaping () -> Void) -> Void = { $0() }) {
        let id = task.id, record = Flipboard.completion(for: task)
        Flipboard.completeRow(task, in: context) // a switch flips, as on the lists (round 45)
        Task { await NotificationScheduler.reschedule(context: context) }
        close { [self] in
            // By id: the task may have gone while the check was seen (round 32, brief 157).
            if state.taskID == id { closeTask() }
            showToast(record)
        }
    }

    /// The popout's completion. The task is fetched by id: one that is gone (round 32, brief 157) is left alone; the popout closes either way.
    func complete(taskWithID id: UUID, in context: ModelContext, close: (@escaping () -> Void) -> Void = { $0() }) {
        guard let task = TaskActions.task(withID: id, in: context) else {
            if state.taskID == id { closeTask() }
            return
        }
        complete(task, in: context, close: close)
    }

    /// "Completed ‘Title’ · Undo" for a completion that has already been saved (from a popout, or by Claude),
    /// gone after `CompletionToastState.lifetime` unless another completion joins it.
    func showToast(_ record: CompletedTask) {
        dismissSoloToast() // one toast at a time (brief 213)
        let generation = withAnimation(HITMotion.enter) { toast.add(record) }
        AccessibilityNotification.Announcement(toast.message).post()
        Task {
            try? await Task.sleep(for: CompletionToastState.lifetime)
            withAnimation(HITMotion.exit) { _ = toast.expire(generation: generation) }
        }
    }

    /// ⌘← / ⌘→ and the popout's "A day earlier / later": the task's due day moves by `offset` days,
    /// keeping its time of day. An undated task counts from today. Completed tasks stay put, and so does a Flipboard
    /// switch, which moves only when it is flipped (brief 196, its review's finding 5): nothing happens, as on a
    /// completed task. Its editor's own date chip still sets its date, by choice. No toast (brief 213): the card shows the
    /// date it moved to.
    func shiftDay(_ task: TaskItem, by offset: Int, in context: ModelContext, now: Date = Date()) {
        guard !task.isCompleted, TaskRescheduling.movesDate(of: task) else { return }
        let day = TaskRescheduling.day(offset, from: task.dueDate, now: now)
        TaskActions.reschedule(task, to: day, in: context)
        Task { await NotificationScheduler.reschedule(context: context) }
    }

    // MARK: Moves (brief 213)

    /// "Moved to Tomorrow · Undo": a move of a task's date made outside its card (a row's swipe, its menu's Reschedule and
    /// Pick Date…, the row's calendar, a drop on a day in Upcoming, Upcoming's Reschedule all), for the completion toast's
    /// lifetime. One toast at a time: a move's replaces whatever toast shows (the popout's, a list's, an earlier move's),
    /// and a completion's replaces a move's; the action it replaced can no longer be undone from a toast. `PopoutHost`
    /// draws it where the completion toasts are.
    struct MoveToast {
        let message: String
        /// Your tasks' moves, in the order they were made.
        let moves: [TaskActions.Move]
        /// Shared tasks' moves (brief 62's rows), put back through the shared store.
        var shared: [SharedMove] = []
        /// A move to another Group (a drop in the Mac's sidebar, round 44).
        var group: TaskActions.GroupMove?
        /// The list would not have the move: there is nothing to undo, and the toast says why.
        var isRefusal = false
        /// And what it offers instead: to sort the list by hand.
        var sortByHand: (() -> Void)?
        let generation: Int

        var symbol: String { isRefusal ? "arrow.up.arrow.down" : group == nil ? "calendar" : group?.after == nil ? "tray" : "folder" }
        var action: String { !isRefusal ? "Undo" : sortByHand == nil ? "OK" : "Sort by hand" }
        var hint: String { !isRefusal ? "Undoes the move" : sortByHand == nil ? "Closes this" : "Lets you drag its tasks into any order" }
    }

    /// A shared task's move: its due as the move found it and left it, and whether it was completed.
    struct SharedMove: Equatable {
        let id: UUID
        let wasCompleted: Bool
        let before: SharedDue?
        let after: SharedDue?
    }

    private(set) var moveToast: MoveToast?
    /// Counts the toasts shown alone, a move's and a new task's: a list's own toast goes when it changes
    /// (`ListCompletionToast`), so one shows.
    private(set) var soloGeneration = 0
    /// How long a move's toast stays, and a new task's: the completion toast's five seconds; tests pass their own.
    @ObservationIgnored var soloLifetime: Duration = CompletionToastState.lifetime

    /// Moves a task's date from outside its card and shows the toast. A Flipboard switch has no move from a row (brief
    /// 196): nothing moves. A move that changes nothing shows no toast. The save plans the reminders again
    /// (`NotificationScheduler.triggers`), as every move's did.
    @discardableResult
    func move(_ task: TaskItem, to day: Date?, in context: ModelContext, calendar: Calendar = .current,
              now: Date = Date()) -> TaskActions.Move? {
        guard TaskRescheduling.movesDate(of: task) else { return nil }
        let move = TaskActions.move(task, to: day, calendar: calendar, in: context)
        if let move { showMoves([move], now: now) }
        return move
    }

    /// A shared task's move (`SharedRows.reschedule`) with the same toast. Throws the shared store's refusal (a list you
    /// can only look at), which shows no toast.
    @discardableResult
    func moveShared(_ row: SharedRow, to day: Date?, calendar: Calendar = .current, now: Date = Date()) throws -> SharedMove? {
        let moves = try sharedMoves(of: [row.id]) { try sharedRows.reschedule(row, to: day, calendar: calendar) }
        showMoves([], shared: moves, now: now)
        return moves.first
    }

    /// The shared tasks named by `ids`, read before and after `change` (a drop, a Reschedule all): those whose due changed.
    func sharedMoves(of ids: [UUID], _ change: () throws -> Void) rethrows -> [SharedMove] {
        let before = ids.compactMap { id in sharedRows.row(id).map { (id, $0.task.isCompleted, $0.task.due.value) } }
        try change()
        return before.compactMap { id, wasCompleted, due in
            guard let after = sharedRows.row(id), after.task.due.value != due else { return nil }
            return SharedMove(id: id, wasCompleted: wasCompleted, before: due, after: after.task.due.value)
        }
    }

    /// Shows the toast for moves already made (nothing when none moved), in place of any toast that shows.
    func showMoves(_ moves: [TaskActions.Move], shared: [SharedMove] = [], now: Date = Date(), calendar: Calendar = .current) {
        let count = moves.count + shared.count
        guard count > 0 else { return }
        let day: Date? = if let first = moves.first { first.after.dueDate } else { shared.first?.after?.date }
        let message = Self.moveMessage(to: day, count: count, now: now, calendar: calendar)
        show(MoveToast(message: message, moves: moves, shared: shared, generation: clearForSoloToast()))
    }

    /// A task to another Group (nil: out of its Group), with the same toast (round 44); false when it is there already.
    @discardableResult
    func move(_ task: TaskItem, toGroup group: Project?, in context: ModelContext) -> Bool {
        guard let move = TaskActions.move(task, toGroup: group, in: context) else { return false }
        show(MoveToast(message: "Moved to \(group?.name ?? InboxGroup.name)", moves: [], group: move, generation: clearForSoloToast()))
        return true
    }

    /// A row dragged to another place in a list that is sorted: it flew back, and this says why (George: "a toast should pop up
    /// saying so").
    func showSortRefusal(_ sort: ListSort, sortByHand: (() -> Void)? = nil) {
        show(MoveToast(message: "Can’t move: this list is sorted by \(sort.inWords)", moves: [], isRefusal: true, sortByHand: sortByHand,
                       generation: clearForSoloToast()))
    }

    /// A shared task dragged in a list sorted by hand: the others' lists have no such order.
    func showSharedRefusal() {
        show(MoveToast(message: "Can’t move: shared tasks have no order by hand", moves: [], isRefusal: true, generation: clearForSoloToast()))
    }

    private func show(_ toast: MoveToast) {
        let generation = toast.generation
        withAnimation(HITMotion.enter) { moveToast = toast }
        var words = AttributedString(toast.message)
        words.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(words).post()
        let lifetime = soloLifetime
        Task { [weak self] in
            try? await Task.sleep(for: lifetime)
            guard let self, self.moveToast?.generation == generation else { return }
            withAnimation(HITMotion.exit) { self.moveToast = nil }
        }
    }

    /// One toast at a time: the popout's completions go without undoing; the lists put theirs away (`soloGeneration`);
    /// Add to Calendar's notice, drawn where this one sits, goes too (the review's B3); so does the other solo toast. The
    /// generation the new one shows under.
    private func clearForSoloToast() -> Int {
        soloGeneration += 1
        withAnimation(HITMotion.exit) {
            _ = toast.takeAll()
            if moveToast != nil { moveToast = nil }
            if addedToast != nil { addedToast = nil }
        }
        CalendarAdds.shared.dismiss()
        #if os(iOS)
        LiveTaskNotices.shared.dismiss()
        #endif
        return soloGeneration
    }

    /// The toast's Undo (a tap, ⌘Z on the Mac): each move put back while it still applies (`TaskActions.undo`); one that
    /// no longer does stays as it is, and nothing is said.
    func undoMove(in context: ModelContext) {
        guard let shown = moveToast else { return }
        withAnimation(HITMotion.exit) { moveToast = nil }
        withAnimation(HITMotion.standard) {
            for move in shown.moves.reversed() { TaskActions.undo(move, in: context) }
            for move in shown.shared.reversed() { undoShared(move) }
            if let move = shown.group { TaskActions.undo(move, in: context) }
            shown.sortByHand?()
        }
    }

    /// A shared task's due back exactly as the move found it, its time included (the review's A1: a time removed with the
    /// date came back without it), unless it is gone, its completion changed or its date changed since.
    private func undoShared(_ move: SharedMove) {
        guard let row = sharedRows.row(move.id), row.canWrite, row.task.isCompleted == move.wasCompleted,
              row.task.due.value == move.after else { return }
        try? sharedRows.setDue(move.before, row)
    }

    /// The move's toast, or the new task's, goes without doing anything: swiped away, or replaced by a completion's or by
    /// Add to Calendar's notice.
    func dismissSoloToast() {
        awaitedToast = nil
        #if os(iOS)
        LiveTaskNotices.shared.dismiss() // the Lock Screen's stands where they do (brief 236)
        #endif
        guard moveToast != nil || addedToast != nil else { return }
        withAnimation(HITMotion.exit) {
            moveToast = nil
            addedToast = nil
        }
    }

    /// Every window's goes (Add to Calendar's notice replaces it, drawn in the same place; the review's B3).
    static func dismissSoloToasts() {
        for controller in controllers.allObjects { controller.dismissSoloToast() }
    }

    // MARK: A new task (brief 219)

    /// "Added to Inbox · Open", after a task is added from a quick-add card (George, 2026-12-26: "adding a task should pop
    /// up a small toast … in case the user wants to edit it shortly after adding it"): a tap opens it in its editor. Not for
    /// what comes in some other way (Siri, a share, the ring, Claude, an import), which nobody is looking at here.
    struct AddedToast: Equatable {
        enum Added: Equatable {
            case task(UUID)
            case shared(SharedTaskRef)
            /// Pasted lines, a task each (brief 237).
            case several(SeveralTasks)
        }

        let message: String
        let added: Added
        let generation: Int

        /// "Added 7 tasks to Inbox · Undo": seven editors can't be opened, and seven tasks are a lot to delete.
        var undoes: Bool { if case .several = added { true } else { false } }
        /// Several say how many first, and where only if there is room.
        var shorter: String? { undoes ? PopoutController.addedMessage(added, to: nil) : nil }
    }

    private(set) var addedToast: AddedToast?
    /// The generation of a toast still waiting for the iPhone's card to go.
    @ObservationIgnored private var awaitedToast: Int?

    /// The open quick-add card has the next task begun in it: something typed or picked, or a chip's card open.
    @ObservationIgnored private(set) var nextTaskIsBegun = false

    /// Said by the card at every change. The toast is for "shortly after adding it": with the next task begun it goes, so it
    /// never lies over what is being typed, and its Open never has a card with typing in it to close (the second review of
    /// brief 219; until then Open asked that card "Discard?" first, which the card could not always show).
    func nextTask(isBegun: Bool) {
        nextTaskIsBegun = isBegun
        if isBegun { dismissAddedToast() }
    }

    /// Something is typed in the quick-add card that is up, or in the one that is about to come back at a launch: whatever is opened from
    /// outside, a reminder's task or a widget's page, would close the card over it, so it waits (`IntentRouting`).
    var holdsTyping: Bool {
        guard let card = state.quickAdd else { return !hasLookedForACard && storedCard != nil }
        return !card.isClosing && (nextTaskIsBegun || QuickAddDraftStore.draft(for: card.id, from: draftDefaults) != nil)
    }

    /// Where the open inline card stands in its window (a list's, a board day's), so the toast keeps clear of it.
    var inlineCard: CGRect?

    /// `group`: the Group it went to, by name; nil when several went to more than one. `delay`: the iPhone's card and keyboard go first.
    func showAdded(_ added: AddedToast.Added, to group: String?, after delay: Duration = .zero) {
        let generation = clearForSoloToast()
        awaitedToast = generation
        // What was in the card is this task now (the iPhone's keeps its words while it fades).
        nextTaskIsBegun = false
        let lifetime = soloLifetime
        // Weak while it sleeps: a window closed under its toast lets its controller go at once, and with it the card that
        // Update and Restart would wait for (`isAnyCardOpen`).
        Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            let message = Self.addedMessage(added, to: group)
            guard self?.putUp(AddedToast(message: message, added: added, generation: generation)) == true else { return }
            try? await Task.sleep(for: lifetime)
            guard let self, self.addedToast?.generation == generation else { return }
            withAnimation(HITMotion.exit) { self.addedToast = nil }
        }
    }

    nonisolated static func addedMessage(_ added: AddedToast.Added, to group: String?) -> String {
        var words = "Added"
        if case .several(let tasks) = added { words += tasks.count == 1 ? " 1 task" : " \(tasks.count) tasks" }
        return group.map { "\(words) to \($0)" } ?? words
    }

    /// Not if another toast came meanwhile, another card or an editor was opened, or the next task is begun.
    private func putUp(_ toast: AddedToast) -> Bool {
        guard soloGeneration == toast.generation, awaitedToast == toast.generation, !nextTaskIsBegun else { return false }
        withAnimation(HITMotion.enter) { addedToast = toast }
        // SwiftUI can hand the card's change over in the middle of that assignment: the next task was begun, and nothing was up
        // yet to take down.
        guard awaitedToast == toast.generation else {
            withAnimation(HITMotion.exit) { addedToast = nil }
            return false
        }
        return true
    }

    /// It goes as soon as something else is popped out: the next card, or an editor, its own task's or another's.
    private func dismissAddedToast() {
        awaitedToast = nil
        guard addedToast != nil else { return }
        withAnimation(HITMotion.exit) { addedToast = nil }
    }

    /// The toast's Open. A task that has gone meanwhile (deleted on another device) opens nothing, and a card with the next
    /// task begun in it is not closed for it (the toast has gone by then: a guard). Several are taken back instead.
    func open(_ added: AddedToast.Added, in context: ModelContext) {
        if addedToast?.added == added { dismissAddedToast() }
        guard !nextTaskIsBegun else { return }
        switch added {
        case .task(let id):
            if let task = TaskActions.task(withID: id, in: context) { open(task) }
        case .shared(let ref):
            if sharedRows.row(ref.taskID) != nil { openShared(ref) }
        case .several(let tasks):
            withAnimation(HITMotion.standard) { tasks.takeBack(in: context, shared: sharedRows) }
        }
    }

    /// "Moved to Tomorrow": the day as a row says it (`DueFormatter`: Today, Tomorrow, a weekday inside the coming week,
    /// otherwise the date), never its time. "Moved 3 tasks to Friday" for a drop of several; "Removed the date" for the
    /// calendar's No date.
    static func moveMessage(to day: Date?, count: Int, now: Date, calendar: Calendar = .current) -> String {
        guard let day else { return count == 1 ? "Removed the date" : "Removed \(count) dates" }
        let words = DueFormatter.text(for: day, hasTime: false, now: now, calendar: calendar)
        return count == 1 ? "Moved to \(words)" : "Moved \(count) tasks to \(words)"
    }

    // MARK: List toasts (iPhone)

    /// A list's toast appeared or changed ("2 completed"); it replaces any other list's.
    func showListToast(_ toast: ListToast) {
        listToast = toast
    }

    /// The list's toast went away (expired, undone, or the list left the screen).
    func hideListToast(owner: UUID) {
        if listToast?.owner == owner { listToast = nil }
    }

    /// The toast's Undo: puts every task it lists back as it was.
    func undoCompletions(in context: ModelContext) {
        let records = withAnimation(HITMotion.exit) { toast.takeAll() }
        for record in records {
            if let shared = sharedRows.row(record.id) {
                // A shared task completed from its editor: reopened in the shared store, so the others see it back.
                if shared.task.isCompleted { try? sharedRows.setCompleted(false, shared) }
                continue
            }
            let id = record.id
            guard let task = try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first else { continue }
            // A repeating task's roll-over (or a flipped switch) goes back as it was, reminder and ticks included.
            if Flipboard.undo(record, on: task, in: context) { continue }
            switch record.revert {
            case .uncomplete:
                if task.isCompleted { TaskActions.toggleCompletion(task, in: context) }
            case .restoreDueDate(let due):
                // Not toggleCompletion: on a recurring task that would advance the date again.
                TaskActions.reschedule(task, to: due, keepTime: false, in: context)
            }
        }
        Task { await NotificationScheduler.reschedule(context: context) }
    }

    /// The task on show, for a page that opens one or closes the one it deletes. A page asks here and is handed no `Binding` for
    /// it: SwiftUI can't tell that a binding to something outside the page has not changed, so it drew such a page again, rows and
    /// all, at every step of its coming up and once more as it was left (round 43: Upcoming's 25 rows 92 times and the
    /// Flipboard's 8 switches 40 times for one tap on the bottom bar).
    var selectedTask: TaskItem? {
        get { task }
        set { if let newValue { open(newValue) } else { closeTask() } }
    }

    /// For lists that select rows (`List(selection:)`): selecting a row presents its popout, and the
    /// selection reads back as the task on show, so the row stays highlighted while it is open.
    var selection: Binding<TaskItem?> {
        Binding(
            get: { self.task },
            set: { picked in
                if let picked { self.open(picked) } else { self.closeTask() }
            }
        )
    }

    /// The same for lists that show shared tasks among yours (briefs 62, 64): selecting a shared row opens its editor,
    /// and the row stays highlighted while it is open.
    var listSelection: Binding<ListSelection?> {
        Binding(
            get: {
                if let task = self.task { return .task(task) }
                return self.state.sharedTask.map(ListSelection.shared)
            },
            set: { picked in
                switch picked {
                case .task(let task)?: self.open(task)
                case .shared(let ref)?: self.openShared(ref)
                case nil:
                    self.closeTask()
                    self.closeSharedTask()
                }
            }
        )
    }
}

extension FocusedValues {
    /// The focused window's popouts, for the New Task command (⌘N).
    @Entry var popouts: PopoutController?
}
