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
    let receiptURL: URL
    let ledgerURL: URL
    let reader: TodoistAccountReading
    var receipt: TodoistImporter.Receipt?
    /// The fixture opens once per launch (`-todoistImportFixture`, `-todoistAPIFixture`).
    static var fixtureShown = false

    init(receiptURL: URL = TodoistImporter.receiptURL, ledgerURL: URL = TodoistImportLedger.url,
         reader: TodoistAccountReading = TodoistAccountFixture.isRequested ? FixtureURLProtocol.client : TodoistAPIClient()) {
        self.receiptURL = receiptURL
        self.ledgerURL = ledgerURL
        self.reader = reader
        self.receipt = TodoistImporter.loadReceipt(at: receiptURL)
    }

    /// The person's files: read, planned against the store, shown. Errors in plain words.
    func load(_ files: [TodoistFiles.File], context: ModelContext) {
        message = nil
        account = nil
        closeToken()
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
        cancel()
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
        guard phase != .connecting else { return }
        message = nil
        tokenError = nil
        phase = .connecting
        do {
            let read = try await reader.readAccount(token: token)
            token = ""
            account = read
            projects = []
            try replan(context: context)
            showToken = false
            guard let plan, !plan.isEmpty else {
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
            tokenError = Self.readError(error)
        }
    }

    /// The read's failure in one plain sentence, never the system's words (which could carry an address).
    static func readError(_ error: Error) -> String {
        if let api = error as? TodoistAPIError { return api.errorDescription ?? "" }
        if error is CancellationError { return "The read stopped before Todoist answered." }
        return "HITList could not plan what Todoist sent. Nothing was written."
    }

    func replan(context: ModelContext) throws {
        let existing = try TodoistImporter.existing(in: context, ledgerURL: ledgerURL)
        let options = TodoistImportOptions(sectionsAsLabels: sectionsAsLabels)
        if let account {
            plan = TodoistAccountMapping.plan(account, existing: existing, options: options)
        } else {
            plan = TodoistMapping.plan(projects, existing: existing, options: options)
        }
    }

    func cancel() {
        plan = nil
        projects = []
        account = nil
        copied = false
        phase = .idle
        closeToken()
    }

    func run(context: ModelContext) async {
        guard let plan, plan.hasWork else { return }
        phase = .importing(done: 0, of: plan.taskCount)
        do {
            let receipt = try await TodoistImporter.run(plan, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL) { [weak self] done in
                self?.phase = .importing(done: done, of: plan.taskCount)
            }
            self.receipt = receipt
            // As quick add does after it makes a task: reminders (and the badge) follow the store, once, at the end.
            Task { await NotificationScheduler.reschedule(context: context) }
            message = "Imported \(receipt.summary) from Todoist."
                + (plan.alreadyHereCount == 0 ? "" : " \(TodoistMapping.count(plan.alreadyHereCount, "task")) already here \(plan.alreadyHereCount == 1 ? "was" : "were") skipped.")
        } catch let stopped as TodoistImporter.Stopped {
            // The receipt names what was saved before the stop: Undo last import is offered for it.
            if stopped.written > 0 { receipt = TodoistImporter.loadReceipt(at: receiptURL) }
            message = Self.stoppedMessage(stopped)
            Task { await NotificationScheduler.reschedule(context: context) }
        } catch {
            message = "Import stopped before anything was written: \(error.localizedDescription)"
        }
        self.plan = nil
        projects = []
        account = nil
        copied = false
        phase = .idle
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

    func undo(context: ModelContext) {
        guard let receipt else { return }
        do {
            let undone = try TodoistImporter.undo(receipt, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
            self.receipt = nil
            Task { await NotificationScheduler.reschedule(context: context) }
            message = Self.undoneMessage(undone)
            // A preview still open was planned against the tasks just removed.
            if plan != nil { try? replan(context: context) }
        } catch {
            message = "Undo failed: \(error.localizedDescription)"
        }
    }

    static func undoneMessage(_ undone: TodoistImporter.Undone) -> String {
        var parts = [TodoistMapping.count(undone.tasks, "task")]
        if undone.groups > 0 { parts.append(TodoistMapping.count(undone.groups, "Group")) }
        if undone.labels > 0 { parts.append(TodoistMapping.count(undone.labels, "label")) }
        if undone.filters > 0 { parts.append(TodoistMapping.count(undone.filters, "filter")) }
        var text = "Removed \(parts.joined(separator: ", ")) from the last import."
        if undone.kept > 0 { text += " \(undone.kept) that now hold something of yours stayed." }
        if undone.filtersKept > 0 {
            text += undone.filtersKept == 1 ? " 1 filter you edited since stayed." : " \(undone.filtersKept) filters you edited since stayed."
        }
        return text
    }

    /// The question before undo, naming the counts.
    var undoQuestion: String {
        guard let receipt else { return "" }
        var text = "The import of \(receipt.date.formatted(date: .abbreviated, time: .shortened)) made \(receipt.summary). "
            + "They are removed, even ones changed since. A Group or label that now holds something of yours stays."
        if !receipt.madeFilterIDs.isEmpty { text += " A filter you edited since stays." }
        return text
    }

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

    var body: some View {
        HITGroup("Import from Todoist", footer: plan.choices.joined(separator: " ")) {
            ForEach(plan.projects) { project in
                HITMenuRow(project.name, subtitle: Self.destination(project.destination), systemImage: project.depth > 0 ? "folder.badge.plus" : "folder",
                           value: TodoistMapping.count(project.taskCount, "task"))
            }
            HITMenuRow("Tasks", systemImage: "checkmark.circle", value: "\(plan.taskCount)")
                .accessibilityIdentifier("todoist-preview-tasks")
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
            if plan.filtersAlreadyHere > 0 {
                HITMenuRow("Filters already here", systemImage: "equal.circle", value: "\(plan.filtersAlreadyHere)")
            }
            if !plan.accountNotes.isEmpty {
                TodoistNoteLines(lines: plan.accountNotes)
                    .accessibilityIdentifier("todoist-preview-notes")
            }
            if plan.account != nil {
                HITMenuRow(model.copied ? "Copied" : "Copy what can’t come across", subtitle: "To paste in a message: words, filters and counts",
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
                .disabled(!plan.hasWork)
                .accessibilityIdentifier("todoist-import-confirm")
            }
        }
        .hitRowPadding()
    }

    /// "Import 7 tasks"; from an account with nothing else new, "Import 3 filters"; "Nothing new to import".
    static func confirmTitle(_ plan: TodoistPlan) -> String {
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
        }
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
