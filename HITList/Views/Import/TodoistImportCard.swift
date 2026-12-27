import SwiftUI
import SwiftData
import HITListCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Brief 137: Settings → iCloud & data → "Import from Todoist…". The files picked are read and planned, and nothing is
/// written until the person has seen the plan here and pressed its one button. Then a backup, the import in batches,
/// a line saying what came in, and "Undo last import" on the rows above until the next import replaces the receipt.
///
/// Brief 187: a second way in, first: the person's Todoist API token. The account is read once (`TodoistAPIClient`),
/// planned (`TodoistAccountMapping`) and shown in the same preview, then written by the same path. The token lives in
/// `token` while the card is open and goes the moment the read is done or the card closes: it is written nowhere.
@MainActor @Observable
final class TodoistImportModel {
    enum Phase: Equatable {
        case idle
        /// Reading the account from Todoist.
        case connecting
        case preview
        case importing(done: Int, of: Int)
    }

    var phase: Phase = .idle
    var projects: [TodoistProject] = []
    /// The account read with the token (brief 187); nil for the files.
    var account: TodoistAccount?
    var plan: TodoistPlan?
    var sectionsAsLabels = true
    var message: String?
    /// The token's card is open.
    var showToken = false
    /// The token as typed or pasted, in memory only, while the card is open.
    var token = ""
    /// The read's one plain sentence when it fails.
    var tokenError: String?
    /// "Copied" under the preview's copy button.
    var copied = false
    /// What the preview itself must say at its top: shown again because the store changed (round 2, B1).
    var previewNote: String?
    /// Brief 218: what earlier imports leave as it is, for the preview's orange line. Counted with the plan (`replan`) and
    /// kept apart from it: a task ticked on the phone while the preview is open changes this line and never makes Import
    /// show the preview again.
    var earlierImport: TodoistEarlierImport?

    // Brief 188: completed tasks, only when asked. The preview's switch reads Todoist's completed listing with the token
    // the card holds (`heldToken`, in memory only) from a read that worked until that listing is read, the preview
    // closes, or an import ends; whichever comes first forgets it.
    /// The preview's switch, **Bring completed tasks**: off by default.
    var bringCompleted = false
    /// What the completed listing held, once read (kept while the preview is open, the switch off or on).
    var completedRead: TodoistCompletedListing?
    /// Completed tasks read so far, while the listing is being read; nil when no read runs.
    var completedReading: Int?
    /// Cancel was pressed on the read: it is stopping.
    var completedStopping = false
    /// Todoist asked the read to wait this many seconds; it is waiting now (API review 2, E).
    var completedWaiting: Int?

    /// The reading row's words: how far, or that Todoist asked it to wait, or that it is stopping.
    var completedReadingText: String {
        if completedStopping { return "Stopping…" }
        if let seconds = completedWaiting { return "Todoist asked HITList to wait \(seconds) s" }
        return "Reading completed tasks… \(TodoistCompleted.number(completedReading ?? 0)) read so far"
    }
    /// The token of the read that made this preview, for the completed listing only. Never written anywhere.
    private var heldToken: String?
    /// The read running; a page that goes away (and its model with it) stops it, so no read outlives its card.
    private let completedTaskBox = TaskBox()
    private var completedTask: Task<Void, Never>? {
        get { completedTaskBox.task }
        set { completedTaskBox.task = newValue }
    }
    final class TaskBox: @unchecked Sendable {
        var task: Task<Void, Never>?
    }

    deinit {
        completedTaskBox.task?.cancel()
    }
    /// A read's answer is taken only by the read that is current (a preview closed meanwhile takes none).
    private var completedGeneration = 0
    let receiptURL: URL
    let ledgerURL: URL
    let reader: TodoistAccountReading
    /// Round 2 (data review B3): the backup before an import, the reminders' planning after one, and whether the store
    /// is the in-memory fallback are the caller's to give. The app's are `app()`'s; a test passes harmless ones, so no
    /// test reaches the real app's backups, Application Support or notification centre.
    let backup: (ModelContext) throws -> Void
    let reschedule: (ModelContext) async -> Void
    let isInMemory: () -> Bool
    /// Brief 218: fetches what his other devices have sent, before Undo removes anything, so a line he added to one of these
    /// tasks on the phone keeps it; true once it is here. Nil on SwiftData's mirror, which has no such call: Undo's question
    /// says to wait for the bolt instead.
    let hearFirst: (() async -> Bool)?
    /// That fetch runs: the row says so.
    var isHearing = false
    /// It did not end in time: Undo asks once more before going on.
    var askUnheard = false
    /// The clock (tests move it). Round 3 (ruling 9): the plan is read as of `previewMoment`, the moment the preview was
    /// first made, also at the press of Import, so the two differ only when the store did.
    let clock: () -> Date
    var previewMoment: Date?
    /// Every run's receipt, oldest first: Undo takes back the last, then the one before (round 2, A1).
    var receipts: [TodoistImporter.Receipt]
    var receipt: TodoistImporter.Receipt? { receipts.last }
    /// The fixture opens once per launch (`-todoistImportFixture`, `-todoistAPIFixture`).
    static var fixtureShown = false

    init(receiptURL: URL, ledgerURL: URL, reader: TodoistAccountReading,
         backup: @escaping (ModelContext) throws -> Void,
         reschedule: @escaping (ModelContext) async -> Void,
         isInMemory: @escaping () -> Bool, hearFirst: (() async -> Bool)? = nil, clock: @escaping () -> Date = { Date() }) {
        self.receiptURL = receiptURL
        self.ledgerURL = ledgerURL
        self.reader = reader
        self.backup = backup
        self.reschedule = reschedule
        self.isInMemory = isInMemory
        self.hearFirst = hearFirst
        self.clock = clock
        self.receipts = TodoistImporter.loadReceipts(at: receiptURL)
    }

    /// Round 3 (data review N1): the receipts as they are on disk, read when the page appears and after an import ends,
    /// so a page opened again during an import never offers a part-way copy.
    func reloadReceipts() {
        guard !isBusy else { return }
        receipts = TodoistImporter.loadReceipts(at: receiptURL)
    }

    /// The app's: the store's own receipt and record of ids, Todoist's API (or the fixture's stand-in), the backup kept
    /// under its own name, the reminders planned again, and the in-memory fallback refused.
    static func app() -> TodoistImportModel {
        // The fixture's other device never imported: it has neither file.
        let other = TodoistAccountFixture.isOtherDevice ? FileManager.default.temporaryDirectory.appending(path: "Todoist, another device \(UUID().uuidString)") : nil
        return TodoistImportModel(receiptURL: other?.appendingPathExtension("receipts") ?? TodoistImporter.receiptURL,
                           ledgerURL: other?.appendingPathExtension("ids") ?? TodoistImportLedger.url,
                           reader: TodoistAccountFixture.isRequested ? FixtureURLProtocol.client : TodoistAPIClient(),
                           backup: { try TodoistImportBackup.take(context: $0, directory: LocalBackup.directory,
                                                                  owns: ModelContainerFactory.ownsDeviceState) },
                           reschedule: { await NotificationScheduler.reschedule(context: $0) },
                           isInMemory: { ModelContainerFactory.isRunningInMemory }, hearFirst: hearing(on: .shared))
    }

    /// What `hearFirst` is on this launch: the engine's own bounded fetch, at most 15 s, false where it cannot run
    /// (signed out, offline, held). SwiftData's mirror has no such call.
    static func hearing(on board: SyncEngineBoard) -> (() async -> Bool)? {
        if TodoistAccountFixture.unheard { return { try? await Task.sleep(for: .seconds(4)); return false } }
        guard board.engine == .own else { return nil }
        return { await SyncEngine.shared?.hearsWithin(.seconds(15), reason: "Undo last import") ?? false }
    }

    /// Reading, or importing: the ways in and Undo take no press (round 2, C4). Reading the completed listing too
    /// (brief 188).
    var isBusy: Bool {
        if completedReading != nil || undoing != nil || isHearing { return true }
        switch phase {
        case .connecting, .importing: return true
        case .idle, .preview: return false
        }
    }

    /// Round 2 (data review C1): on the empty store in memory nothing is read, imported or undone.
    static let inMemorySentence = "HITList could not open your tasks and is running on an empty store that is not kept, so nothing is read from Todoist, imported or undone until it opens them again."

    /// Refuses on the in-memory fallback, saying why.
    private func refusedInMemory() -> Bool {
        guard isInMemory() else { return false }
        message = Self.inMemorySentence
        return true
    }

    /// The person's files: read, planned against the store, shown. Errors in plain words.
    func load(_ files: [TodoistFiles.File], context: ModelContext) {
        guard !isBusy else { return }
        message = nil
        account = nil
        forgetCompleted()
        closeToken()
        guard !refusedInMemory() else { return }
        previewNote = nil
        previewMoment = clock()
        do {
            projects = try TodoistFiles.projects(from: files)
            try replan(context: context)
            guard let plan, !plan.isEmpty else {
                self.plan = nil
                phase = .idle
                message = "Nothing to import: the file has no tasks."
                return
            }
            phase = .preview
        } catch {
            plan = nil
            phase = .idle
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Opens the token's card (and closes any preview).
    func openToken() {
        guard !isBusy else { return }
        cancel()
        guard !refusedInMemory() else { return }
        message = nil
        showToken = true
    }

    /// Closes the token's card and forgets the token.
    func closeToken() {
        showToken = false
        token = ""
        tokenError = nil
    }

    /// Reads the account with the token, once; the token is forgotten whatever the answer once the card closes, and at
    /// once after a read that worked.
    func connect(context: ModelContext) async {
        guard !isBusy else { return }
        message = nil
        tokenError = nil
        if isInMemory() {
            token = ""
            tokenError = Self.inMemorySentence
            return
        }
        phase = .connecting
        forgetCompleted()
        do {
            let read = try await reader.readAccount(token: token)
            // Brief 188: the field forgets it at once, as before; the card holds it for the completed listing only.
            heldToken = TodoistAPIClient.cleaned(token)
            token = ""
            previewNote = nil
            previewMoment = clock()
            account = read
            projects = []
            try replan(context: context)
            showToken = false
            // An account whose only news is its completed tasks still shows the preview, for its switch (brief 188); so
            // does one with open tasks that will not come, or some that could not be read (brief 218).
            guard plan != nil, !TodoistAccountMapping.holdsNothing(read) || (read.completedCount ?? 0) > 0 else {
                forgetCompleted()
                self.plan = nil
                account = nil
                phase = .idle
                message = "Nothing to import: the Todoist account has no open tasks, labels or filters."
                return
            }
            phase = .preview
        } catch {
            phase = .idle
            plan = nil
            account = nil
            forgetCompleted()
            tokenError = Self.readError(error)
        }
    }

    // MARK: Completed tasks (brief 188)

    /// The preview's switch. On: the completed listing is read (once, with the token the card holds) and planned; off:
    /// the plan is 0.9.21's again (a read already made is kept for the switch to come back to).
    func setBringCompleted(_ on: Bool, context: ModelContext) {
        guard phase == .preview, let account else { return }
        bringCompleted = on
        if !on {
            if completedReading != nil { stopCompletedRead() }
            try? replan(context: context)
            return
        }
        if completedRead != nil || completedReading != nil {
            try? replan(context: context)
            return
        }
        guard let token = heldToken else {
            bringCompleted = false
            previewNote = Self.connectAgainSentence
            return
        }
        previewNote = nil
        readCompleted(token: token, account: account, context: context)
    }

    static let connectAgainSentence = "To read your completed tasks, connect again with your token: HITList keeps it only until a read is done."

    private func readCompleted(token: String, account: TodoistAccount, context: ModelContext) {
        completedGeneration += 1
        let generation = completedGeneration
        completedReading = 0
        completedStopping = false
        let reader = self.reader
        let now = clock()
        completedTask = Task { [weak self] in
            let listing = await reader.readCompleted(token: token, account: account, now: now) { [weak self] progress in
                guard let self, self.completedGeneration == generation, self.completedReading != nil else { return }
                switch progress {
                case .read(let read):
                    self.completedReading = read
                    self.completedWaiting = nil
                case .waiting(let seconds, let read):
                    self.completedReading = read
                    self.completedWaiting = seconds
                }
            }
            guard let self, self.completedGeneration == generation else { return }
            // The listing is read (or stopped): the token is forgotten whatever it brought.
            self.heldToken = nil
            self.completedTask = nil
            self.completedReading = nil
            self.completedWaiting = nil
            self.completedStopping = false
            self.completedRead = listing
            if self.bringCompleted { try? self.replan(context: context) }
        }
    }

    /// Cancel on the read: it stops at once, and what it read stays, to be imported or not.
    func stopCompletedRead() {
        guard completedReading != nil else { return }
        completedStopping = true
        completedTask?.cancel()
    }

    /// Everything about completed tasks goes: a read running is stopped and its answer not taken, and the token too.
    func forgetCompleted() {
        completedGeneration += 1
        completedTask?.cancel()
        completedTask = nil
        completedReading = nil
        completedWaiting = nil
        completedStopping = false
        completedRead = nil
        bringCompleted = false
        heldToken = nil
    }

    /// Whether the card holds a token (for tests: never its value).
    var holdsToken: Bool { heldToken != nil }

    /// Under the switch: what it does, or how the read went.
    var completedSubtitle: String {
        if completedReading != nil { return completedStopping ? "Stopping…" : "Reading from Todoist…" }
        guard bringCompleted, let read = completedRead else { return "Off: they stay in Todoist" }
        return "\(TodoistCompleted.number(read.count)) read from Todoist" + (read.stop == nil ? "" : "; the read stopped part way")
    }

    /// The read's failure in one plain sentence, never the system's words (which could carry an address).
    static func readError(_ error: Error) -> String {
        if let api = error as? TodoistAPIError { return api.errorDescription ?? "" }
        if error is CancellationError { return "The read stopped before Todoist answered." }
        return "HITList could not plan what Todoist sent. Nothing was written."
    }

    /// The plan for what is read, against the store as it is now.
    func freshPlan(context: ModelContext) throws -> TodoistPlan {
        // Brief 188: completed tasks only while the switch is on and the listing is read.
        let completed = bringCompleted && account != nil ? completedRead : nil
        let existing = try TodoistImporter.existing(in: context, ledgerURL: ledgerURL, completed: completed != nil,
                                                    receiptURL: receiptURL)
        let options = TodoistImportOptions(sectionsAsLabels: sectionsAsLabels)
        let moment = previewMoment ?? clock()
        if let account {
            return TodoistAccountMapping.plan(account, existing: existing, options: options, now: moment, completed: completed)
        }
        return TodoistMapping.plan(projects, existing: existing, options: options, dates: TodoistDateReader(now: moment))
    }

    func replan(context: ModelContext) throws {
        plan = try freshPlan(context: context)
        countEarlierImport(context: context)
    }

    /// Brief 218: the orange line's count, for an account only (a file's preview matches by title and knows no import). A
    /// count that cannot be made says nothing. The plan knows the rest: whether completed tasks alone are to come, the open
    /// tasks 0.9.21 took for his, and, with no import left, how many tasks of one stayed.
    private func countEarlierImport(context: ModelContext) {
        earlierImport = account.flatMap { account in
            try? TodoistImporter.earlierImport(in: context, account: account, receiptURL: receiptURL, ledgerURL: ledgerURL, now: clock())
        }
        earlierImport?.completedOnly = plan?.completedReport?.completedOnly == true
        if let report = plan?.account { earlierImport?.heldBack += report.alreadyThereThen + report.alreadyThereThenLines }
        // With completed tasks alone to come, what is new there is not here either, and stays there.
        if let report = plan?.completedReport, report.completedOnly { earlierImport?.heldBack += report.openTasksNew + report.openLinesNew }
        if earlierImport == nil, let report = plan?.account, !report.keptTitles.isEmpty {
            earlierImport = TodoistEarlierImport(kept: report.keptTitles.count, own: report.keptOwn)
        }
    }

    func cancel() {
        // A read of the completed listing stops with the preview (brief 188).
        if phase != .connecting, !isImporting { forgetCompleted() }
        guard !isBusy else { return }
        previewNote = nil
        previewMoment = nil
        plan = nil
        earlierImport = nil
        projects = []
        account = nil
        copied = false
        phase = .idle
        closeToken()
    }

    /// Round 2 (data review B1), round 3 (ruling 9): what Import says when the store changed since the preview was made,
    /// with what changed when it is known (tasks to come appeared or went), never a guess at why.
    static func changedSentence(shown: TodoistPlan, now: TodoistPlan) -> String {
        var what: [String] = []
        let went = shown.taskCount - now.taskCount
        if went > 0 { what.append("\(TodoistMapping.count(went, "task")) it would have brought \(went == 1 ? "is" : "are") here now") }
        if went < 0 { what.append("\(TodoistMapping.count(-went, "task")) more would come now") }
        let head = what.isEmpty ? "Your tasks, Groups, labels or filters changed since this preview was made"
            : "Your tasks changed since this preview was made: " + what.joined(separator: "; ")
        return head + ". It is shown again as it is now, and nothing was written: look it over and press Import again."
    }

    private var isImporting: Bool {
        if case .importing = phase { return true }
        return false
    }

    func run(context: ModelContext) async {
        // One import at a time, and only from a preview (C4); not while the completed listing is read (brief 188).
        // Nor while Undo asks iCloud: the import would be the last one by the time Undo goes on (brief 218's second review).
        guard phase == .preview, completedReading == nil, !isHearing, undoing == nil, let shown = plan, shown.hasWork else { return }
        guard !refusedInMemory() else { return }
        // The plan is made again at the press (B1): a store that changed since the preview (another device's sync)
        // shows the preview again, and nothing is written.
        let plan: TodoistPlan
        do { plan = try freshPlan(context: context) } catch {
            previewNote = "Import stopped before anything was written: \(error.localizedDescription)"
            return
        }
        guard plan == shown else {
            self.plan = plan
            countEarlierImport(context: context)
            copied = false
            previewNote = Self.changedSentence(shown: shown, now: plan)
            return
        }
        previewNote = nil
        message = nil
        // Brief 188: completed tasks count in the progress too.
        let total = plan.taskCount + plan.completed.count
        phase = .importing(done: 0, of: total)
        do {
            let receipt = try await TodoistImporter.run(plan, in: context, backup: backup, receiptURL: receiptURL,
                                                        ledgerURL: ledgerURL) { [weak self] done in
                self?.phase = .importing(done: done, of: total)
            }
            receipts = TodoistImporter.loadReceipts(at: receiptURL)
            if receipts.last != receipt { receipts.append(receipt) }
            // As quick add does after it makes a task: reminders (and the badge) follow the store, once, at the end.
            let reschedule = self.reschedule
            Task { await reschedule(context) }
            let completedHere = plan.completedReport?.alreadyHere ?? 0
            message = "Imported \(receipt.summary) from Todoist."
                + (plan.alreadyHereCount == 0 ? "" : " \(TodoistMapping.count(plan.alreadyHereCount, "task")) already here \(plan.alreadyHereCount == 1 ? "was" : "were") skipped.")
                + (completedHere == 0 ? "" : " \(TodoistCompleted.number(completedHere)) completed \(completedHere == 1 ? "task" : "tasks") already here \(completedHere == 1 ? "was" : "were") skipped.")
        } catch let stopped as TodoistImporter.Stopped {
            // The receipt names what was saved before the stop: Undo last import is offered for it.
            receipts = TodoistImporter.loadReceipts(at: receiptURL)
            message = Self.stoppedMessage(stopped)
            let reschedule = self.reschedule
            Task { await reschedule(context) }
        } catch {
            message = "Import stopped before anything was written: \(error.localizedDescription)"
        }
        self.plan = nil
        earlierImport = nil
        projects = []
        account = nil
        copied = false
        phase = .idle
        forgetCompleted()
    }

    /// What a stopped import says: how many tasks were written, and that Undo last import removes them.
    static func stoppedMessage(_ stopped: TodoistImporter.Stopped) -> String {
        let why = stopped.underlying.localizedDescription
        switch stopped.written {
        case 0: return "Import stopped before anything was written: \(why)"
        case 1: return "Import stopped after 1 task was written: \(why) Undo last import removes it."
        default: return "Import stopped after \(stopped.written) tasks were written: \(why) Undo last import removes them."
        }
    }

    /// Round 3 (data review N1): Undo takes the last receipt from the file; a copy this page holds that differs (a page
    /// opened during an import) is refused, and the page reads the list again.
    static let changedReceiptSentence = "The last import changed since this page opened, so nothing was undone. Undo last import now shows it as it is; press it again if you mean to."

    /// Brief 188 (data review 4): Undo of thousands holds the main thread for seconds (its deletes are 0.9.21's, so the
    /// sync engine is told each key). The row says it is working first, drawn before the work begins.
    var undoing: Int?

    /// `unheard`: he was asked again, and goes on without what his other devices have sent (brief 218).
    func undoShowingWork(context: ModelContext, unheard: Bool = false) async {
        guard !isBusy, let asked = receipt, !refusedInMemory() else { return }
        if let hearFirst, !unheard {
            isHearing = true
            let heard = await hearFirst()
            isHearing = false
            // The one he was asked about, or none.
            guard TodoistImporter.loadReceipt(at: receiptURL) == asked else {
                receipts = TodoistImporter.loadReceipts(at: receiptURL)
                message = Self.changedReceiptSentence
                return
            }
            guard heard else {
                askUnheard = true
                return
            }
        }
        guard let receipt else { return }
        undoing = (try? TodoistImporter.tasksUndoWouldRemove(receipt, in: context)) ?? 0
        // A few frames, so the row is on screen before the main thread is held; no other press is taken meanwhile.
        try? await Task.sleep(for: .milliseconds(80))
        performUndo(context: context)
        undoing = nil
    }

    func undo(context: ModelContext) {
        guard !isBusy else { return }
        performUndo(context: context)
    }

    private func performUndo(context: ModelContext) {
        guard let held = receipt else { return }
        guard !refusedInMemory() else { return }
        guard let receipt = TodoistImporter.loadReceipt(at: receiptURL), receipt == held else {
            receipts = TodoistImporter.loadReceipts(at: receiptURL)
            message = Self.changedReceiptSentence
            return
        }
        // Brief 218: the same named backup Import takes, before anything is removed, and its rule: one that cannot be written
        // stops Undo with nothing touched and says why (the row stays, to press again once there is room).
        do { try backup(context) } catch {
            message = "Undo stopped before anything was removed: \(error.localizedDescription)"
            return
        }
        do {
            let undone = try TodoistImporter.undo(receipt, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
            receipts = TodoistImporter.loadReceipts(at: receiptURL)
            let reschedule = self.reschedule
            Task { await reschedule(context) }
            message = Self.undoneMessage(undone)
            // A preview still open was planned against the tasks just removed.
            if plan != nil { try? replan(context: context) }
        } catch let stopped as TodoistImporter.UndoStopped {
            message = Self.undoStoppedMessage(stopped)
            let reschedule = self.reschedule
            Task { await reschedule(context) }
            if plan != nil { try? replan(context: context) }
        } catch {
            message = "Undo stopped before anything was removed: \(error.localizedDescription)"
        }
    }

    /// Brief 218: what an Undo that could not write says: what became of the tasks, and what to press.
    static func undoStoppedMessage(_ stopped: TodoistImporter.UndoStopped) -> String {
        let why = stopped.underlying.localizedDescription
        return stopped.removed ? "The import’s tasks are gone, but HITList could not note it: \(why) Press Undo last import again."
            : "Undo could not save: \(why) The tasks go with the next change HITList saves. A backup was saved first."
    }

    /// Brief 218: asked once more when iCloud could not be checked in time.
    static let unheardTitle = "Undo without checking iCloud?"
    static let unheardQuestion = "HITList couldn’t check iCloud. What you added under these tasks on another device may go too."

    static func undoneMessage(_ undone: TodoistImporter.Undone) -> String {
        var parts: [String] = []
        if undone.tasks > 0 || undone.completed == 0 { parts.append(TodoistMapping.count(undone.tasks, "task")) }
        if undone.completed > 0 { parts.append("\(TodoistCompleted.number(undone.completed)) completed \(undone.completed == 1 ? "task" : "tasks")") }
        if undone.groups > 0 { parts.append(TodoistMapping.count(undone.groups, "Group")) }
        if undone.labels > 0 { parts.append(TodoistMapping.count(undone.labels, "label")) }
        if undone.filters > 0 { parts.append(TodoistMapping.count(undone.filters, "filter")) }
        var text = "Removed \(parts.joined(separator: ", ")) from the last import."
        if undone.tasksKept > 0 {
            text += undone.tasksKept == 1 ? " 1 task holding a checklist line you added stayed." : " \(undone.tasksKept) tasks holding checklist lines you added stayed."
        }
        if undone.kept > 0 {
            text += undone.kept == 1 ? " 1 Group or label that now holds something of yours stayed."
                : " \(undone.kept) Groups or labels that now hold something of yours stayed."
        }
        if undone.filtersKept > 0 {
            text += undone.filtersKept == 1 ? " 1 filter you edited since stayed." : " \(undone.filtersKept) filters you edited since stayed."
        }
        return text
    }

    /// The run Undo takes back: "2 Dec 2026 at 14:30: 51 tasks, 6 Groups"; with an earlier run, it says so.
    var undoSubtitle: String {
        guard let receipt else { return "" }
        var text = "\(receipt.date.formatted(date: .abbreviated, time: .shortened)): \(receipt.summary)"
        let earlier = receipts.count - 1
        if earlier > 0 { text += earlier == 1 ? ". Then the import before it" : ". Then the \(earlier) before it, one at a time" }
        return text
    }

    /// Brief 218: how to have the tasks again, which is another import, never the backup beside one: put back, its tasks are
    /// nobody's import any more, and the next one adds to them.
    static let undoAgainSentence = " Importing again brings them back as Todoist has them."
    /// On the mirror, which cannot be asked for what the other devices have sent.
    static let undoWaitSentence = " Wait for the filled bolt on your other devices first, or what you added there may go too."

    /// The question before undo (round 2, A2): what goes and what stays, in plain words, and few: an iPhone gives them a narrow
    /// column (1.0: they were twenty-two lines of it).
    var undoQuestion: String { undoQuestion(since: nil) }

    /// Brief 188: the question with what of the run he has lived in since, counted before he confirms, for a run of
    /// open tasks and a run of completed ones alike.
    func undoQuestion(context: ModelContext) -> String {
        undoQuestion(since: receipt.flatMap { try? TodoistImporter.changedSince($0, in: context) }.map { ($0.completed, $0.changed) })
    }

    private func undoQuestion(since: (completed: Int, changed: Int)?) -> String {
        guard let receipt else { return "" }
        var text = "The import of \(receipt.date.formatted(date: .abbreviated, time: .shortened)) made \(receipt.summary). Its tasks go"
        if let since {
            let parts = [(since.completed, "completed"), (since.changed, "changed")].filter { $0.0 > 0 }.map { "\(TodoistCompleted.number($0.0)) \($0.1)" }
            if !parts.isEmpty { text += ", also the " + parts.joined(separator: " and ") + " here since" }
        } else {
            text += ", even ones completed or changed since"
        }
        text += ". What you added to stays: a task with a checklist line of yours, a Group or label in use"
            + (receipt.madeFilterIDs.isEmpty ? "." : ", a filter you edited.")
        if receipts.count > 1 { text += " Earlier imports stay." }
        return text + (hearFirst == nil ? Self.undoWaitSentence : "") + Self.undoAgainSentence
    }

    /// Round 3 (ruling 10): what Undo's button says: the tasks that will go, or "Undo this import" when none will.
    func undoButtonTitle(context: ModelContext) -> String {
        guard let receipt else { return "Undo this import" }
        let going = (try? TodoistImporter.tasksUndoWouldRemove(receipt, in: context)) ?? 0
        // Digits grouped, as the question above it says them ("Remove 5,074 tasks").
        return going > 0 ? "Remove \(TodoistCompleted.number(going)) \(going == 1 ? "task" : "tasks")" : "Undo this import"
    }

    /// The copy button's caption (round 2, D): exactly what it copies.
    static let copyCaption = "Copies task titles, filter names and queries, project names and counts, as plain text. Never the token."

    /// The preview's list of what could not be carried, onto the pasteboard (no token is ever in it: the plan has none).
    func copyLeftBehind() {
        guard let plan else { return }
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(plan.leftBehindText, forType: .string)
        #else
        UIPasteboard.general.string = plan.leftBehindText
        #endif
        copied = true
    }
}

/// The preview: each project and where it goes, what will be made, what is skipped or not understood, the one switch,
/// and the one button. From an account it also says what of Todoist comes and what stays (brief 187).
struct TodoistImportCard: View {
    @Bindable var model: TodoistImportModel
    let plan: TodoistPlan
    @Environment(\.modelContext) private var context
    @State private var showUnread = false
    @State private var showRepeats = false
    @State private var showFilters = false
    @State private var showFiltersLeft = false
    @State private var showArchived = false
    @State private var showSameTitle = false

    var body: some View {
        HITGroup("Import from Todoist", footer: plan.choices.joined(separator: " ")) {
            if let warning = plan.secondDeviceWarning {
                TodoistWarningLine(text: warning)
                    .accessibilityIdentifier("todoist-preview-second-device")
            }
            if let note = model.previewNote {
                TodoistWarningLine(text: note)
                    .accessibilityIdentifier("todoist-preview-message")
            }
            // Brief 218: what came before stays as it is here; how to have it as Todoist has it now.
            if let line = model.earlierImport?.line {
                TodoistWarningLine(text: Self.endKeptWhole(line))
                    .accessibilityIdentifier("todoist-preview-earlier-import")
            }
            ForEach(plan.projects) { project in
                HITMenuRow(project.name, subtitle: Self.destination(project.destination), systemImage: project.depth > 0 ? "folder.badge.plus" : "folder",
                           value: TodoistMapping.count(project.taskCount, "task"))
            }
            // With completed tasks only (data review 1), the open part is a line of the completed notes instead.
            if plan.completedReport?.completedOnly != true {
                HITMenuRow("Tasks", systemImage: "checkmark.circle", value: "\(plan.taskCount)")
                    .accessibilityIdentifier("todoist-preview-tasks")
            }
            if plan.checklistLineCount > 0 {
                HITMenuRow("Checklist lines", systemImage: "checklist", value: "\(plan.checklistLineCount)")
            }
            if plan.subtasksAsTasks > 0 {
                HITMenuRow("Sub-tasks made tasks", systemImage: "arrow.turn.down.right", value: "\(plan.subtasksAsTasks)")
            }
            if !plan.labelsToMake.isEmpty {
                // The names wrap under the title; as the row's value they were cut on the iPhone ("phone, s..., Errands").
                HITMenuRow("Labels to make", subtitle: plan.labelsToMake.joined(separator: ", "), systemImage: "tag",
                           value: "\(plan.labelsToMake.count)")
            }
            if plan.repeatingCount > 0 {
                HITMenuRow("Repeating", systemImage: "repeat", value: "\(plan.repeatingCount)")
            }
            if !plan.unreadRepeats.isEmpty {
                HITMenuRow("Repeats not understood", systemImage: "repeat.circle", value: "\(plan.unreadRepeats.count)",
                           accessory: .expand(isExpanded: showRepeats)) { showRepeats.toggle() }
                    .accessibilityIdentifier("todoist-preview-repeats")
                if showRepeats {
                    SettingsNote(text: plan.unreadRepeats.map { "\($0.title): “\($0.unreadRepeat ?? "")”" }.joined(separator: "\n")
                                 + "\nThey come in on their dates, not repeating; the words are the first line of their notes.")
                }
            }
            if !plan.unreadDates.isEmpty {
                HITMenuRow("Dates not understood", systemImage: "calendar.badge.exclamationmark",
                           value: "\(plan.unreadDates.count)", accessory: .expand(isExpanded: showUnread)) { showUnread.toggle() }
                    .accessibilityIdentifier("todoist-preview-unread")
                if showUnread {
                    SettingsNote(text: plan.unreadDates.map { "\($0.title): “\($0.unreadDate ?? "")”" }.joined(separator: "\n")
                                 + "\nThey come in without a date; the words are the first line of their notes.")
                }
            }
            if !plan.filters.isEmpty {
                HITMenuRow("Filters", systemImage: "line.3.horizontal.decrease.circle", value: "\(plan.filters.count)",
                           accessory: .expand(isExpanded: showFilters)) { showFilters.toggle() }
                    .accessibilityIdentifier("todoist-preview-filters")
                if showFilters {
                    SettingsNote(text: plan.filters.map { "\($0.name): \($0.query)" }.joined(separator: "\n"))
                }
            }
            if !plan.filtersLeft.isEmpty {
                HITMenuRow("Filters not brought", systemImage: "line.3.horizontal.decrease.circle.fill", value: "\(plan.filtersLeft.count)",
                           accessory: .expand(isExpanded: showFiltersLeft)) { showFiltersLeft.toggle() }
                    .accessibilityIdentifier("todoist-preview-filters-left")
                if showFiltersLeft {
                    TodoistNoteLines(lines: plan.filtersLeft.map { "\($0.name): \($0.query)\nBecause \($0.reason)." }
                                     + ["Nothing is half-translated: make these again in HITList’s own words if you need them."])
                }
            }
            if let report = plan.account, !report.archivedProjects.isEmpty {
                HITMenuRow("Archived projects", subtitle: "They stay in Todoist", systemImage: "archivebox",
                           value: "\(report.archivedProjects.count)",
                           accessory: .expand(isExpanded: showArchived)) { showArchived.toggle() }
                    .accessibilityIdentifier("todoist-preview-archived")
                if showArchived { SettingsNote(text: report.archivedProjects.joined(separator: "\n")) }
            }
            if plan.alreadyHereCount > 0 {
                HITMenuRow("Already in HITList (skipped)", systemImage: "equal.circle", value: "\(plan.alreadyHereCount)")
                    .accessibilityIdentifier("todoist-preview-skipped")
            }
            if let line = plan.skippedByTitleLine {
                // Round 3 (data review N3): what is known, plainly, with the titles on a tap.
                HITMenuRow(line, systemImage: "text.badge.checkmark", accessory: .expand(isExpanded: showSameTitle)) { showSameTitle.toggle() }
                    .accessibilityIdentifier("todoist-preview-same-title")
                if showSameTitle {
                    SettingsNote(text: plan.skipped.map { task in task.groupName.map { "\(task.title) (\($0))" } ?? "\(task.title) (Inbox)" }
                        .joined(separator: "\n"))
                        .accessibilityIdentifier("todoist-preview-same-title-list")
                }
            }
            if plan.deletedHereCount > 0 {
                HITMenuRow("Deleted here since", subtitle: "Brought before: not brought again", systemImage: "trash.circle",
                           value: "\(plan.deletedHereCount)")
                    .accessibilityIdentifier("todoist-preview-deleted-here")
            }
            if plan.filtersAlreadyHere > 0 {
                HITMenuRow("Filters already here", systemImage: "equal.circle", value: "\(plan.filtersAlreadyHere)")
            }
            if !plan.accountNotes.isEmpty {
                TodoistNoteLines(lines: plan.accountNotes)
                    .accessibilityIdentifier("todoist-preview-notes")
            }
            if let report = plan.account {
                completedRows(report)
            }
            if plan.account != nil {
                HITMenuRow(model.copied ? "Copied" : "Copy what can’t come across", subtitle: TodoistImportModel.copyCaption,
                           systemImage: model.copied ? "checkmark" : "doc.on.doc", accessory: .none) { model.copyLeftBehind() }
                    .accessibilityIdentifier("todoist-preview-copy")
            }
            Toggle(isOn: Binding(get: { model.sectionsAsLabels }, set: { on in
                model.sectionsAsLabels = on
                try? model.replan(context: context)
            })) {
                HITMenuRowLabel("Keep sections as labels", subtitle: "Off: the section's name goes in each task's notes", systemImage: "square.stack")
            }
            .toggleStyle(.hit)
            .hitRowPadding()
            buttons
        }
        // No identifier on the card itself: SwiftUI hands it down to every row, over the rows' own.
    }

    /// Brief 188: the switch that brings completed tasks, Todoist's count beside it; while the listing is read, how far
    /// and a Cancel; then what came and what did not, one line each.
    @ViewBuilder private func completedRows(_ report: TodoistPlan.AccountReport) -> some View {
        Toggle(isOn: Binding(get: { model.bringCompleted }, set: { model.setBringCompleted($0, context: context) })) {
            HStack(alignment: .firstTextBaseline, spacing: HITSpacing.s) {
                HITMenuRowLabel("Bring completed tasks", subtitle: model.completedSubtitle, systemImage: "checkmark.circle")
                if let count = report.completedLeft {
                    Text(TodoistCompleted.number(count))
                        .font(HITType.callout)
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondaryText)
                        .accessibilityLabel("\(count) in Todoist")
                }
            }
        }
        .toggleStyle(.hit)
        .hitRowPadding()
        .disabled(model.phase != .preview)
        .accessibilityIdentifier("todoist-preview-completed-switch")
        if let read = model.completedReading {
            HStack(spacing: HITSpacing.s) {
                ProgressView().controlSize(.small)
                Text(model.completedReadingText)
                    .font(HITType.callout)
                    .foregroundStyle(Theme.secondaryText)
                    .contentTransition(.numericText(value: Double(read)))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("todoist-completed-reading")
                Spacer(minLength: 0)
                Button("Cancel") { model.stopCompletedRead() }
                    .buttonStyle(HITButtonStyle(.secondary))
                    .disabled(model.completedStopping)
                    .accessibilityIdentifier("todoist-completed-cancel")
            }
            .hitRowPadding()
        }
        if model.bringCompleted, model.completedReading == nil, plan.completedReport != nil {
            HITMenuRow("Completed tasks", systemImage: "checkmark.circle.fill", value: TodoistCompleted.number(plan.completed.count))
                .accessibilityIdentifier("todoist-preview-completed")
            TodoistNoteLines(lines: plan.completedNotes)
                .accessibilityIdentifier("todoist-preview-completed-notes")
        }
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: HITSpacing.s) {
            if case .importing(let done, let total) = model.phase {
                Text("Importing… \(done) of \(total)")
                    .font(HITType.callout)
                    .foregroundStyle(Theme.secondaryText)
                    .contentTransition(.numericText(value: Double(done)))
                    .accessibilityIdentifier("todoist-importing")
                Spacer(minLength: 0)
            } else {
                Button("Cancel") { model.cancel() }
                    .buttonStyle(HITButtonStyle(.secondary))
                Spacer(minLength: 0)
                Button(Self.confirmTitle(plan)) {
                    Task { await model.run(context: context) }
                }
                .buttonStyle(.hitPrimary)
                .disabled(!plan.hasWork || model.phase != .preview || model.completedReading != nil || model.isHearing || model.undoing != nil)
                .accessibilityIdentifier("todoist-import-confirm")
            }
        }
        .hitRowPadding()
    }

    /// "Import 7 tasks"; from an account with nothing else new, "Import 3 filters"; "Nothing new to import".
    static func confirmTitle(_ plan: TodoistPlan) -> String {
        // Brief 188: completed tasks, with the open ones (all of them counted: "Import 52 tasks and 5,009 completed" was
        // cut short on an iPhone 16; the rows above give each count) or alone.
        let completed = plan.completed.count
        if completed > 0 {
            if plan.taskCount > 0 { return "Import \(TodoistCompleted.number(plan.taskCount + completed)) tasks" }
            return "Import \(TodoistCompleted.number(completed)) completed"
        }
        if plan.taskCount > 0 { return "Import \(TodoistMapping.count(plan.taskCount, "task"))" }
        if !plan.filters.isEmpty { return "Import \(TodoistMapping.count(plan.filters.count, "filter"))" }
        if !plan.labelsToMake.isEmpty { return "Import \(TodoistMapping.count(plan.labelsToMake.count, "label"))" }
        if !plan.groupsToMake.isEmpty { return "Import \(TodoistMapping.count(plan.groupsToMake.count, "Group"))" }
        return "Nothing new to import"
    }

    static func destination(_ destination: TodoistPlan.Destination) -> String {
        switch destination {
        case .inbox: "Your Inbox"
        case .newGroup: "New Group"
        case .existingGroup(let name): "Your Group \(name)"
        case .joins(let name): "Joins the Group \(name) above"
        case .deletedHere: "Its Group was deleted here: your Inbox"
        }
    }

    /// Brief 218: the orange line as it wraps. An iPhone's text keeps a last word from a line of its own and the Mac's does
    /// not ("above." stood alone on the Data page), so there the row's name and what follows it stay on one line.
    static func endKeptWhole(_ line: String) -> String {
        #if os(macOS)
        guard let name = line.range(of: "“", options: .backwards) else { return line }
        return line[..<name.lowerBound] + line[name.lowerBound...].replacingOccurrences(of: " ", with: "\u{00A0}")
        #else
        return line
        #endif
    }
}

/// A line the preview cannot let be missed (round 2, B1): the second device's warning, a preview shown again, or what an
/// earlier import brought and stays as it is (brief 218). Its triangle sits in the rows' icon column, centred on the first
/// line's capitals, and its words start on the rows' titles; being sentences and often the card's first row, they keep
/// 12 pt from its border, above and below too.
struct TodoistWarningLine: View {
    let text: String
    /// `HITType.callout`'s size here, growing with the person's text size as it does.
    #if os(macOS)
    @ScaledMetric(relativeTo: .callout) private var wordSize: CGFloat = 12
    #else
    @ScaledMetric(relativeTo: .callout) private var wordSize: CGFloat = 16
    #endif
    /// Inter's capitals, of its size.
    private static let capitals: CGFloat = 0.727

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: HITSpacing.m) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.orange)
                .frame(width: HITRowMetrics.iconColumn)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + wordSize * Self.capitals / 2 }
                .accessibilityHidden(true)
            Text(text)
                .font(HITType.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // With a row's own 8 pt: 12.
        .padding(.vertical, HITSpacing.xs)
        .hitRowPadding()
        .accessibilityElement(children: .combine)
    }
}

/// The preview's notes, one thought a line with room between them, in `SettingsNote`'s type and place.
struct TodoistNoteLines: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: HITSpacing.s) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(HITType.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.leading, HITRowMetrics.titleInset)
        .hitRowPadding()
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
    }
}
