import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import HITListCore
#if os(macOS)
import AppKit
#endif

/// Settings → Export & Import: a JSON snapshot out, or one back in (merged by `SnapshotBuilder.restore`).
/// Shared by the iPhone sheet and the Mac page's Data section.
struct ExportImportGroup: View {
    @Environment(\.modelContext) private var context
    @State private var exportDocument: SnapshotDocument?
    @State private var showImporter = false
    @State private var importMessage: String?
    /// A backup read and waiting on the question about what it holds that is not on this device.
    @State private var pendingImport: (snapshot: Snapshot, missing: SnapshotBuilder.Missing)?
    // Brief 137: Import from Todoist, its preview and Undo last import. Brief 187: its two ways in, the token first.
    @State private var todoist = TodoistImportModel.app()
    @State private var showTodoistPicker = false
    @State private var showTodoistWays = false
    @State private var confirmTodoistUndo = false
    /// Undo's button, counted when its row is pressed (round 3, ruling 10).
    @State private var todoistUndoButton = "Undo this import"
    /// Brief 188: Undo's question, with what of the run has been completed or changed since, counted at the press.
    @State private var todoistUndoQuestion = ""

    static let todoistFooter = "From Todoist: your API token reads the whole account; a backup is Settings → Backups → Download (a .zip), or a project's ⋯ → Import & export → Export to CSV."

    var body: some View {
        Group {
            HITGroup("Export & Import", footer: Self.todoistFooter) {
                HITMenuRow("Export JSON…", systemImage: "square.and.arrow.up", accessory: .none) {
                    if let snap = try? SnapshotBuilder.build(from: context) { exportDocument = SnapshotDocument(snapshot: snap) }
                }
                HITMenuRow("Import JSON…", systemImage: "square.and.arrow.down", accessory: .none) { showImporter = true }
                if let importMessage { SettingsMessage(text: importMessage) }
                // While a read or an import runs, the ways in and Undo take no press (brief 187, round 2, C4).
                HITMenuRow("Import from Todoist…", systemImage: "tray.and.arrow.down",
                           accessory: .expand(isExpanded: showTodoistWays)) { showTodoistWays.toggle() }
                    .disabled(todoist.isBusy)
                    .accessibilityIdentifier("todoist-import-row")
                if showTodoistWays, !todoist.isBusy {
                    HITMenuRow("With your Todoist token", subtitle: "The whole account: repeats on their days, reminders, filters, colours",
                               systemImage: "key", accessory: .none) {
                        showTodoistWays = false
                        todoist.openToken()
                    }
                    .accessibilityIdentifier("todoist-way-token")
                    HITMenuRow("From a backup file…", subtitle: "A backup .zip, or a project's CSV", systemImage: "doc.zipper",
                               accessory: .none) {
                        showTodoistWays = false
                        showTodoistPicker = true
                    }
                    .accessibilityIdentifier("todoist-way-file")
                }
                if todoist.receipt != nil {
                    HITMenuRow("Undo last import", subtitle: todoist.undoSubtitle, systemImage: "arrow.uturn.backward",
                               role: .destructive, accessory: .none) {
                        todoistUndoButton = todoist.undoButtonTitle(context: context)
                        todoistUndoQuestion = todoist.undoQuestion(context: context)
                        confirmTodoistUndo = true
                    }
                        .disabled(todoist.isBusy)
                        .accessibilityIdentifier("todoist-undo-row")
                }
                if todoist.isHearing {
                    SettingsMessage(text: "Checking iCloud first…").accessibilityIdentifier("todoist-undo-hearing")
                } else if let going = todoist.undoing {
                    // Brief 188 (data review 4): Undo of thousands takes seconds; this is drawn before it begins.
                    SettingsMessage(text: going == 0 ? "Undoing the last import…"
                                    : "Removing \(TodoistCompleted.number(going)) \(going == 1 ? "task" : "tasks") from the last import…")
                        .accessibilityIdentifier("todoist-undoing")
                } else if let message = todoist.message {
                    SettingsMessage(text: message).accessibilityIdentifier("todoist-message")
                }
            }
            if todoist.showToken {
                TodoistTokenCard(model: todoist)
            }
            if let plan = todoist.plan {
                TodoistImportCard(model: todoist, plan: plan)
            }
        }
        #if os(macOS)
        // Briefs 188 and 197 (F3): a pasted token, a preview, a read or an import running is an open card, so Update and
        // Restart never relaunches over it. Held by the import's own model, not by this view's lifetime: an import goes
        // on after the page is left (`OpenInlineCards`, `wouldLoseOnRestart`).
        .countsAsOpenCard(while: todoist) { $0.wouldLoseOnRestart }
        #endif
        .fileExporter(isPresented: Binding(get: { exportDocument != nil }, set: { if !$0 { exportDocument = nil } }),
                      document: exportDocument, contentType: .json,
                      defaultFilename: "HITList-\(Date().formatted(.iso8601.year().month().day()))") { _ in }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let snapshot = try Snapshot.from(json: try Data(contentsOf: url))
                // What the file holds that is not here may be what was deleted since: ask first (round 32, review 151 B8).
                let missing = try SnapshotBuilder.missing(from: snapshot, in: context)
                if missing.total > 0 { pendingImport = (snapshot, missing) } else { restore(snapshot, addMissing: true) }
            } catch {
                importMessage = "Import failed: \(error.localizedDescription)"
            }
        }
        .confirmationDialog("Bring back what is not here?", isPresented: Binding(
            get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }
        ), titleVisibility: .visible, presenting: pendingImport) { pending in
            Button(pending.missing.total == 1 ? "Bring It Back" : "Bring Them Back") { restore(pending.snapshot, addMissing: true) }
            Button("Only Update What’s Here") { restore(pending.snapshot, addMissing: false) }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text(pending.missing.question(from: pending.snapshot.deviceName))
        }
        .fileImporter(isPresented: $showTodoistPicker, allowedContentTypes: [.zip, .commaSeparatedText, .plainText],
                      allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            let files = urls.compactMap { url -> TodoistFiles.File? in
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                return (try? Data(contentsOf: url)).map { TodoistFiles.File(name: url.lastPathComponent, data: $0) }
            }
            todoist.load(files, context: context)
        }
        .confirmationDialog("Undo the last Todoist import?", isPresented: $confirmTodoistUndo, titleVisibility: .visible) {
            Button(todoistUndoButton, role: .destructive) {
                Task { await todoist.undoShowingWork(context: context) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(todoistUndoQuestion.isEmpty ? todoist.undoQuestion : todoistUndoQuestion)
        }
        .confirmationDialog(TodoistImportModel.unheardTitle, isPresented: $todoist.askUnheard, titleVisibility: .visible) {
            Button("Undo Anyway", role: .destructive) {
                Task { await todoist.undoShowingWork(context: context, unheard: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(TodoistImportModel.unheardQuestion)
        }
        .onAppear {
            // The receipts as they are on disk now (round 3, data review N1).
            todoist.reloadReceipts()
            guard !TodoistImportModel.fixtureShown else { return }
            if TodoistFixture.isRequested {
                TodoistImportModel.fixtureShown = true
                todoist.load(TodoistFixture.files, context: context)
            } else if TodoistAccountFixture.isRequested {
                // Brief 187: the token's card, reading the bundled account through the real client and no network;
                // with -todoistAPIFixtureRead, read at once (a stand-in token), for a look with no typing.
                TodoistImportModel.fixtureShown = true
                todoist.openToken()
                if TodoistAccountFixture.readsAtOnce {
                    todoist.token = "fixture"
                    Task { await todoist.connect(context: context) }
                }
            }
        }
    }
}

extension ExportImportGroup {
    private func restore(_ snapshot: Snapshot, addMissing: Bool) {
        do {
            let summary = try SnapshotBuilder.restore(snapshot, into: context, addMissing: addMissing)
            importMessage = "Imported from \(snapshot.deviceName): \(summary.description)"
        } catch {
            importMessage = "Import failed: \(error.localizedDescription)"
        }
    }
}

/// Settings → Backups: the daily local copy, Back up now, and (Mac) Show backups in Finder.
struct BackupsGroup: View {
    @Environment(\.modelContext) private var context
    @State private var lastBackup = AppGroup.defaults.object(forKey: LocalBackup.lastBackupKey) as? Date
    @State private var backupMessage: String?

    /// Backups hold tasks, Groups, labels, filters and boards; the profile is not in them (round 32, review 151 C12).
    static let profileLine = "Your name and picture are not in backups."
    #if os(macOS)
    static let footer = "Saved once a day, the newest \(LocalBackup.keep) kept; Import JSON restores one. \(profileLine)"
    #else
    static let footer = "Saved once a day in Files → On My iPhone → HITList, the newest \(LocalBackup.keep) kept; Import JSON restores one. \(profileLine)"
    #endif
    /// The last daily backup's failure, until one succeeds (`LocalBackup.lastFailureKey`).
    @AppStorage(LocalBackup.lastFailureKey, store: AppGroup.defaults) private var lastFailure: String?

    var body: some View {
        HITGroup("Backups", footer: Self.footer) {
            TimelineView(.periodic(from: .now, by: 60)) { tick in
                HITMenuRow("Last backup", systemImage: "clock",
                           value: lastBackup.map { SyncState.relative($0, now: tick.date) } ?? "never")
            }
            if let lastFailure {
                SettingsMessage(text: "Last backup failed: \(lastFailure)").accessibilityIdentifier("backup-failure")
            }
            HITMenuRow("Back up now", systemImage: "externaldrive", accessory: .none) { backUpNow() }
            #if os(macOS)
            HITMenuRow("Show backups in Finder", systemImage: "folder", accessory: .none) {
                let newest = LocalBackup.backups(in: LocalBackup.directory).last
                NSWorkspace.shared.activateFileViewerSelecting([newest ?? LocalBackup.directory])
            }
            #endif
            if let backupMessage { SettingsMessage(text: backupMessage) }
        }
    }

    private func backUpNow() {
        do {
            if let url = try LocalBackup.run(context: context) {
                lastBackup = AppGroup.defaults.object(forKey: LocalBackup.lastBackupKey) as? Date
                backupMessage = "Saved \(url.lastPathComponent)"
            } else {
                backupMessage = "Nothing to back up yet."
            }
        } catch {
            backupMessage = "Backup failed: \(error.localizedDescription)"
        }
    }
}

/// Words a disclosure row opens (how to sign out, how to delete everything from iCloud): the caption type, selectable,
/// lined up with the row titles above it.
struct SettingsNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(HITType.caption)
            .foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, HITRowMetrics.titleInset)
            .hitRowPadding()
            .textSelection(.enabled)
    }
}

/// The result of the last export, import or backup, under its buttons.
struct SettingsMessage: View {
    let text: String

    var body: some View {
        Text(text)
            .font(HITType.caption)
            .foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hitRowPadding()
    }
}
