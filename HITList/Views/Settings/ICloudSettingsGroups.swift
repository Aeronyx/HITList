import SwiftUI
import SwiftData

/// Settings → iCloud & data → Sync: the status line, a warning while sync is stuck, what a move the app made by itself
/// says (`AutoMoveRows`), and on the new sync Sync now, what waits and what iCloud refused. Shared by the iPhone's
/// iCloud & data page and the Mac page's iCloud section. Round 35: the Sync log and the times of the last fetch and
/// send are for troubleshooting (`TroubleshootingGroup`); what only matters when something doesn't sync is in
/// `ICloudCheckGroup`, further down.
struct ICloudSyncGroup: View {
    static let title = "Sync"
    static let footer = "Your tasks sync through your own iCloud to every device signed in to it. "
        + boltSentence
    /// What the bolt at the top of every list means, in one sentence (round 32: nothing said it anywhere).
    static let boltSentence = "The bolt at the top of each list is filled when everything on this device is in iCloud."

    var body: some View {
        HITGroup(Self.title, footer: Self.footer) {
            SyncStatusLine()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .hitRowPadding()
            AutoMoveRows()
            if CloudSyncMonitor.shared.isOnEngine {
                // HITList's own engine (round 28): Sync now, what is waiting, refusals. The record-check note and the
                // stuck row are the mirror's and do not show.
                SyncEngineStatusRows()
            } else {
                // Records that differ (0.9.11): the status line says what; this says where it is settled.
                if CloudSyncMonitor.shared.recordDifference != nil {
                    SettingsNote(text: CloudSyncMonitor.shared.recordDifferenceIsStuck ? SyncWords.differenceNote
                                                                                       : SyncWords.differenceWaitingNote)
                        .accessibilityIdentifier("settings-sync-difference-note")
                }
                if let stall = CloudSyncMonitor.shared.stall {
                    SyncStuckRow(stall: stall)
                }
            }
        }
    }
}

/// Settings → iCloud & data → "If something doesn't sync": Check iCloud… and Send sync log…, near the page's foot
/// because they matter only when something is wrong. (The environment row and Details are for troubleshooting from
/// round 35, `TroubleshootingGroup`.)
struct ICloudCheckGroup: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var audit = SyncAuditModel()

    static let title = "If something doesn't sync"

    var body: some View {
        HITGroup(Self.title) {
            // Check iCloud… compares the mirror's records with iCloud's: the mirror's own audit. On HITList's own
            // engine it is the engine's (`SyncEngineAudit`): its records are not the mirror's, and it repairs nothing.
            if CloudSyncMonitor.shared.isOnEngine {
                SyncEngineCheckRows()
            } else {
                HITMenuRow("Check iCloud…", subtitle: ICloudAuditRows.subtitle, systemImage: "checkmark.icloud",
                           accessory: .none) { audit.run(container: context.container, reduceMotion: reduceMotion) }
                    .disabled(audit.isBusy)
                    .overlay(alignment: .trailing) {
                        if audit.isBusy { ProgressView().controlSize(.small).padding(.trailing, HITSpacing.l) }
                    }
                    .accessibilityIdentifier("settings-check-icloud")
                ICloudAuditRows(audit: audit)
            }
            // What George asks a friend for: the log's file, straight to the share sheet or a save panel.
            SendSyncLogRow()
        }
    }
}

/// Shown while sync is stuck (`CloudSyncMonitor.stall`): an import, export or setup has run for two minutes with
/// nothing in its way, or local changes have waited two minutes for an export with nothing running (CloudKit's
/// mirroring stopped, as on George's Mac after a badContainer on 2026-11-10). Either way only a fresh process gets it
/// going again. The Mac relaunches in one click; the iPhone says how to reopen the app.
struct SyncStuckRow: View {
    let stall: SyncWatchdog.Stall
    @State private var relaunchFailed = false

    var body: some View {
        #if os(macOS)
        HITMenuRow("Sync is stuck", subtitle: Self.detail(for: stall), systemImage: "exclamationmark.arrow.circlepath",
                   iconTint: HITColor.danger, trailing: {
            Button("Relaunch") { SyncRecovery.relaunch { relaunchFailed = true } }
                .buttonStyle(HITButtonStyle(.primary, size: .small))
                .fixedSize()
                .accessibilityIdentifier("settings-sync-relaunch")
        })
        .accessibilityIdentifier("settings-sync-stuck")
        .alert("Quit and reopen HITList", isPresented: $relaunchFailed) {
            Button("OK") {}
        } message: {
            Text("HITList couldn't relaunch itself. Quit it and open it again; your changes are kept and upload when it starts.")
        }
        #else
        HITMenuRow("Sync is stuck", subtitle: Self.detail(for: stall) + " " + Self.reopen,
                   systemImage: "exclamationmark.arrow.circlepath", iconTint: HITColor.danger)
            .accessibilityIdentifier("settings-sync-stuck")
        #endif
    }

    static let reopen = "Swipe HITList away in the app switcher and open it again."

    /// "iCloud sync has been busy with one request since 6:51 PM. Relaunching starts it afresh; your changes are kept
    /// and upload right after." or "iCloud sync stopped answering: 6 changes made since 6:13 PM haven't been sent.
    /// Relaunching …".
    static func detail(for stall: SyncWatchdog.Stall) -> String {
        let time = stall.since.formatted(date: .omitted, time: .shortened)
        #if os(macOS)
        let verb = "Relaunching"
        #else
        let verb = "Reopening"
        #endif
        let fix = "\(verb) starts it afresh; your changes are kept and upload right after."
        switch stall {
        case .busy:
            return "iCloud sync has been busy with one request since \(time). \(fix)"
        case .quiet(_, let saves):
            let changes = saves == 1 ? "1 change" : "\(saves) changes"
            return "iCloud sync stopped answering: \(changes) made since \(time) haven't been sent. \(fix)"
        }
    }

    /// The busy wording, as before (tests and the iPhone's row).
    static func detail(since: Date) -> String { detail(for: .busy(since: since)) }
}

/// Which CloudKit environment and build this is ("Production · TestFlight build 11") and which account state
/// it is in, in the Account screen's words ("iCloud: Signed in"), with the line that explains why two devices
/// on different environments never see each other's tasks.
struct SyncEnvironmentRow: View {
    var environment: SyncEnvironment = .current
    /// Nil: the live state (`AccountState.current`).
    var account: AccountState?

    /// The account's state, and for a build run from Xcode the line that says why it sees none of a TestFlight
    /// build's tasks. A friend's build says only the account's state (round 32: developer words on every device).
    static func subtitle(account: AccountState, environment: SyncEnvironment = .current) -> String {
        environment.channel.isDistribution ? "\(account.title)." : "\(account.title). \(SyncEnvironment.explanation)"
    }

    var body: some View {
        let account = account ?? .current
        HITMenuRowLabel(environment.summary, subtitle: Self.subtitle(account: account, environment: environment), systemImage: "server.rack",
                        iconTint: environment.cloudKit == .production ? Theme.secondaryText : HITColor.dueTomorrow)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hitRowPadding()
            .accessibilityElement(children: .combine)
            .accessibilityLabel("CloudKit environment: \(environment.summary). \(Self.subtitle(account: account, environment: environment))")
            .accessibilityIdentifier("settings-sync-environment")
    }
}

/// Settings → iCloud & data on iPhone and iPad: sync, backups, export and import, what to look at when something
/// doesn't sync, then, last and apart, the two that throw something away; and where the troubleshooting rows were
/// revealed (Settings → About), their group at the foot. (The Mac splits it into its iCloud and Data sections.)
struct ICloudDataPage: View {
    @AppStorage(SyncEngineSwitch.revealedKey, store: AppGroup.defaults) private var revealed = false

    var body: some View {
        ICloudSyncGroup()
        // HITList's own engine holding for the person: its own group, high on the page (nothing on the mirror).
        if CloudSyncMonitor.shared.isOnEngine { SyncEngineHoldGroup() }
        BackupsGroup()
        ExportImportGroup()
        ICloudCheckGroup()
        ResetLocalCacheGroup(includesDeleteAll: true)
        if Troubleshooting.isShown(revealed: revealed) { TroubleshootingGroup() }
    }
}

/// The end of the iCloud block, set apart so it isn't tapped on the way to anything else: Reset local cache and
/// re-download, with its confirmation and the "reopen" alert; on iPhone and iPad also Delete all data from iCloud
/// (`includesDeleteAll`), whose words say how (the Mac keeps that one at the foot of its Data section).
struct ResetLocalCacheGroup: View {
    var includesDeleteAll = false
    @Environment(\.modelContext) private var context
    @State private var confirmReset = false
    @State private var showReopenAlert = false
    /// Why a reset answered in the question did not happen (the rule asked again then).
    @State private var notReset: String?

    /// Under the reset row: what it does and what it costs, promising nothing a person cannot count on (brief 201's
    /// second review: the backup before a reset is best effort, and on a store that would not open it holds nothing).
    static let subtitle = "Downloads it all again; changes that haven't synced yet won't come back"
    /// Under the row while it is off because sync is paused (round 39, brief 201). Only that is known: a pause may have
    /// nothing waiting (offline with everything sent) or be a build that needs an update.
    static let pausedSubtitle = "Not while sync is paused."
    /// The reset's question: true of a reset offered on either sync, and of a backup that could not be written.
    static let question = "Your tasks stay in iCloud and are downloaded again into a fresh copy on this device. Changes "
        + "made here that haven't synced yet won't be in it: HITList tries to save a backup of them first."

    /// The question as this launch asks it. On a store that could not be opened (the in-memory fallback) the backup
    /// before the reset is of an empty store, so it promises none there (brief 201, round 2b) and says what is so: the
    /// copy that would not open is set aside and kept (`ModelContainerFactory.trashKeepsFor`), and what iCloud holds
    /// comes down into a fresh one.
    static func question(inMemory: Bool) -> String {
        guard inMemory else { return question }
        let days = Int(ModelContainerFactory.trashKeepsFor / 86_400)
        return "This device's copy of your tasks can't be opened. HITList sets it aside, keeps it for at least \(days) "
            + "days, and downloads what iCloud holds into a fresh copy. Changes made here that hadn't synced won't be in it."
    }
    static let notYetSubtitle = "Not until your changes here are in iCloud."
    /// The in-memory fallback of a store on the new sync that iCloud is not known to have held whole (brief 201's
    /// reviews: the row is off there, and says what is known and what to do instead).
    static let notKnownSubtitle = "Not while this device's tasks can't be opened: quit HITList and open it again. "
        + "If this keeps happening, send the sync log."

    /// The words under the row for why it is off; its usual words when it is offered, or off for a reason of before
    /// (signed out, sync off, a move waiting).
    static func subtitle(for blocker: LocalCacheReset.Blocker?) -> String {
        switch blocker {
        case .paused?: return pausedSubtitle
        case .notYetInICloud?: return notYetSubtitle
        case .notKnownInICloud?: return notKnownSubtitle
        case .nothingInICloud?, .moveWaiting?, nil: return subtitle
        }
    }

    var body: some View {
        let blocker = LocalCacheReset.blocker
        HITGroup {
            HITMenuRow("Reset local cache…", subtitle: Self.subtitle(for: blocker), systemImage: "arrow.counterclockwise",
                       role: .destructive, accessory: .none) { confirmReset = true }
                .disabled(blocker != nil)
                .accessibilityIdentifier("settings-reset-cache")
            if includesDeleteAll {
                DeleteAllFromICloudRows()
            }
        }
        .confirmationDialog("Reset local cache?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button(resetActionTitle, role: .destructive) { resetLocalCache() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(Self.question(inMemory: ModelContainerFactory.isRunningInMemory))
        }
        .alert("Quit and reopen HITList to finish", isPresented: $showReopenAlert) {
            Button("OK") {}
        } message: {
            Text(reopenMessage)
        }
        .alert("Nothing was reset", isPresented: Binding(get: { notReset != nil }, set: { if !$0 { notReset = nil } })) {
            Button("OK") {}
        } message: {
            Text(notReset ?? "")
        }
    }

    /// What "Nothing was reset" says when the rule turned the reset off between the row and the answer.
    static func notResetWords(_ blocker: LocalCacheReset.Blocker) -> String {
        switch blocker {
        case .paused, .notYetInICloud, .notKnownInICloud: return subtitle(for: blocker)
        case .nothingInICloud: return "Not while this device isn't syncing with iCloud: nothing could be downloaded into a fresh copy."
        case .moveWaiting: return "Not while a move to the other sync waits to finish."
        }
    }

    #if os(macOS)
    private let resetActionTitle = "Reset and Relaunch"
    private let reopenMessage = "HITList couldn't relaunch itself. Quit it and open it again to download a fresh copy."
    #else
    private let resetActionTitle = "Reset"
    private let reopenMessage = "Swipe HITList away in the app switcher, then open it again. It downloads a fresh copy from iCloud when it starts."
    #endif

    private func resetLocalCache() {
        // The question can be answered long after the row was drawn (brief 201's first review): the rule is asked again.
        if let blocker = LocalCacheReset.blocker {
            notReset = Self.notResetWords(blocker)
            return
        }
        // A backup first (round 32, review 151): the copy set aside is out of a person's reach, a backup is not.
        // Best effort: a reset is the way out of a store that can't be read, so a failed backup doesn't stop it.
        _ = try? SyncRepair.backUp(context: context)
        LocalCacheReset.request()
        #if os(macOS)
        LocalCacheReset.relaunch { showReopenAlert = true }
        #else
        showReopenAlert = true
        #endif
    }
}

/// "Delete all data from iCloud": HITList never deletes in bulk itself, so the row opens the words that say where the
/// system does it (`AccountCopy.deleteAll`). Rows for a `HITGroup`.
struct DeleteAllFromICloudRows: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOpen = false

    var body: some View {
        HITMenuRow("Delete all data from iCloud", systemImage: "trash.slash", accessory: .expand(isExpanded: isOpen)) {
            withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { isOpen.toggle() }
        }
        .accessibilityIdentifier("settings-account-delete-all")
        if isOpen {
            SettingsNote(text: AccountCopy.deleteAll)
        }
    }
}

// MARK: - Check iCloud… as an audit (brief 95)

/// What "Check iCloud…" is doing and found: the round trip (`ICloudCheck`), then the audit (`SyncAudit`), and the
/// repairs the person asks for (`SyncRepair`). Words only on the device; the sync log gets counts and short hashes.
@MainActor
@Observable
final class SyncAuditModel {
    enum Phase: Equatable {
        case idle
        /// Reading: how many of iCloud's records so far (nil before the first).
        case checking(read: Int?)
        case done
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var roundTrip: ICloudCheck?
    private(set) var report: SyncAudit.Report?
    private(set) var repairMessage: String?
    private(set) var isRepairing = false

    var isBusy: Bool {
        if case .checking = phase { return true }
        return isRepairing
    }

    private var monitor: CloudSyncMonitor { .shared }

    /// The round trip, then the audit when the round trip reached iCloud.
    func run(container: ModelContainer, reduceMotion: Bool) {
        guard !isBusy else { return }
        repairMessage = nil
        phase = .checking(read: nil)
        Task { await check(container: container) }
    }

    private func check(container: ModelContainer) async {
        let result = await ICloudCheck.run()
        monitor.write(.note, "Check iCloud: \(result.summary)", level: result.isHealthy ? .info : .notice,
                      fields: ["environment": SyncEnvironment.current.summary])
        roundTrip = result
        guard result.account == .available, result.reachable == true else {
            phase = .failed(result.summary)
            return
        }
        await audit(container: container)
    }

    private func audit(container: ModelContainer) async {
        phase = .checking(read: report == nil ? nil : 0)
        let outcome = await SyncAudit.run(container: container, reader: monitor.recordReader, progress: { [weak self] count in
            self?.phase = .checking(read: count)
        })
        switch outcome {
        case .report(let found):
            report = found
            let line = SyncAuditWords.logLine(found)
            monitor.write(.note, line.message, level: found.agree ? .info : .notice, fields: line.fields)
            phase = .done
            // The bolt's own comparison follows what was just found or mended (`SyncRecordCheck`).
            monitor.recordCheckAsked()
        case .failed(let words):
            monitor.write(.note, "Check iCloud couldn't compare: \(words)", level: .notice)
            phase = .failed(words)
        }
    }

    /// "Send to iCloud": a backup, an ordinary save of each, the export it starts, then the audit again, which says
    /// whether each arrived.
    func send(_ items: [SyncComparison.Difference], container: ModelContainer) {
        guard !isBusy, !items.isEmpty else { return }
        isRepairing = true
        repairMessage = "Saving a backup, then sending \(SyncAuditWords.counted(items))…"
        Task {
            defer { isRepairing = false }
            let context = container.mainContext
            let savedAt = Date()
            do {
                let backup = try SyncRepair.backUp(context: context)
                var sent = 0
                for (entity, group) in Dictionary(grouping: items, by: \.entity) {
                    sent += try SyncRepair.sendToICloud(Set(group.map(\.id)), entity: entity, in: context, now: savedAt)
                }
                monitor.write(.note, "Check iCloud: sending \(sent) on request", level: .notice,
                              fields: ["records": Self.hashes(items), "backup": backup?.lastPathComponent ?? "none (store empty)"])
                monitor.recordsSentAgain()
            } catch {
                repairMessage = "Nothing was sent: \(SyncState.shortReason(for: error))"
                monitor.write(.note, "Check iCloud: sending failed", level: .error, fields: SyncLogFormat.errorFields(error))
                return
            }
            repairMessage = "Waiting for iCloud to receive \(SyncAuditWords.counted(items))…"
            let exported = await monitor.waitForExport(startedAfter: savedAt, within: 60)
            await audit(container: container)
            let missing = items.filter { item in
                report?.comparison.differences.contains { $0.id == item.id && ($0.kind == .onlyHere || $0.kind == .newerHere) } ?? true
            }
            repairMessage = Self.sendResult(sent: items, missing: missing, exported: exported)
            monitor.write(.note, "Check iCloud: after sending, \(items.count - missing.count) of \(items.count) in iCloud",
                          level: missing.isEmpty ? .info : .notice,
                          fields: ["stillMissing": Self.hashes(missing), "exportFinished": exported ? "yes" : "no"])
        }
    }

    /// "Remove from this device": a backup, then each deleted here; iCloud never had them, so nothing changes there.
    func remove(_ items: [SyncComparison.Difference], container: ModelContainer) {
        guard !isBusy, !items.isEmpty else { return }
        isRepairing = true
        Task {
            defer { isRepairing = false }
            let context = container.mainContext
            do {
                let backup = try SyncRepair.backUp(context: context)
                var removed = 0
                for (entity, group) in Dictionary(grouping: items, by: \.entity) {
                    removed += try SyncRepair.removeFromDevice(Set(group.map(\.id)), entity: entity, in: context)
                }
                monitor.write(.note, "Check iCloud: removed \(removed) from this device on request", level: .notice,
                              fields: ["records": Self.hashes(items), "backup": backup?.lastPathComponent ?? "none (store empty)"])
                repairMessage = "Removed \(SyncAuditWords.counted(items)) from this device. "
                    + "A backup was saved first (Settings → iCloud & data → Backups)."
            } catch {
                repairMessage = "Nothing was removed: \(SyncState.shortReason(for: error))"
                monitor.write(.note, "Check iCloud: removing failed", level: .error, fields: SyncLogFormat.errorFields(error))
                return
            }
            await audit(container: container)
        }
    }

    /// "Sent: Shave is in iCloud now." / "1 of 2 still isn't in iCloud: …".
    static func sendResult(sent: [SyncComparison.Difference], missing: [SyncComparison.Difference], exported: Bool) -> String {
        if missing.isEmpty {
            return sent.count == 1 ? "Sent: it is in iCloud now." : "Sent: all \(sent.count) are in iCloud now."
        }
        let still = missing.count == 1 ? "1 still isn't" : "\(missing.count) still aren't"
        let why = exported ? "iCloud didn't take it; Send sync log… sends its answer." : "iCloud didn't answer within a minute; try again in a moment."
        return "\(still) in iCloud. \(why)"
    }

    private static func hashes(_ items: [SyncComparison.Difference]) -> String {
        items.prefix(20).map { "\(SyncComparison.name(of: $0.entity).one) \(SyncComparison.shortHash($0.id))" }.joined(separator: ", ")
    }
}

/// The audit's rows under "Check iCloud…": its progress, the round trip's line, the answer in words, one row per kind
/// of difference that opens its list, and the two repairs, each behind a confirmation.
struct ICloudAuditRows: View {
    let audit: SyncAuditModel
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded: Set<SyncComparison.Difference.Kind> = []
    @State private var confirmSend: [SyncComparison.Difference] = []
    @State private var confirmRemove: [SyncComparison.Difference] = []

    static let subtitle = "Compares this device with iCloud, task by task"

    var body: some View {
        if case .checking(let read) = audit.phase {
            caption(read.map { "Reading iCloud… \($0) records" } ?? "Asking iCloud…", systemImage: "icloud.and.arrow.down")
                .accessibilityIdentifier("settings-check-icloud-progress")
        }
        if let check = audit.roundTrip {
            Label(check.summary, systemImage: check.isHealthy ? "checkmark.circle" : "exclamationmark.circle")
                .font(HITType.caption)
                .foregroundStyle(check.isHealthy ? Theme.secondaryText : HITColor.dueTomorrow)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .hitRowPadding()
                .textSelection(.enabled)
                .accessibilityIdentifier("settings-check-icloud-result")
        }
        if case .failed(let words) = audit.phase, audit.roundTrip?.isHealthy == true {
            caption("Couldn't compare with iCloud: \(words)", systemImage: "exclamationmark.circle", warning: true)
        }
        if let report = audit.report {
            caption(SyncAuditWords.headline(report), systemImage: report.agree ? "checkmark.circle" : "exclamationmark.circle",
                    warning: !report.agree)
                .accessibilityIdentifier("settings-check-icloud-audit")
            ForEach(SyncAuditWords.sections(report)) { section in
                HITMenuRow(section.title, systemImage: Self.symbol(section.kind), iconTint: HITColor.dueTomorrow,
                           accessory: .expand(isExpanded: expanded.contains(section.kind))) {
                    withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { toggle(section.kind) }
                }
                .accessibilityIdentifier("settings-check-icloud-\(section.kind.rawValue)")
                if expanded.contains(section.kind) {
                    SettingsNote(text: section.names.joined(separator: "\n"))
                    SettingsNote(text: note(for: section.kind, report: report))
                    if section.kind == .onlyHere { repairButtons(report.items(.onlyHere)) }
                }
            }
        }
        if let message = audit.repairMessage {
            SettingsMessage(text: message)
                .padding(.leading, HITRowMetrics.titleInset)
                .accessibilityIdentifier("settings-check-icloud-repair")
        }
    }

    private func repairButtons(_ items: [SyncComparison.Difference]) -> some View {
        HStack(spacing: HITSpacing.s) {
            Button("Send to iCloud") { confirmSend = items }
                .buttonStyle(HITButtonStyle(.secondary, size: .small))
                .accessibilityIdentifier("settings-check-icloud-send")
            Button("Remove from this device", role: .destructive) { confirmRemove = items }
                .buttonStyle(HITButtonStyle(.destructive, size: .small))
                .accessibilityIdentifier("settings-check-icloud-remove")
            Spacer(minLength: 0)
        }
        .disabled(audit.isBusy)
        .padding(.leading, HITRowMetrics.titleInset)
        .hitRowPadding()
        .confirmationDialog(Self.sendQuestion(confirmSend), isPresented: presenting($confirmSend), titleVisibility: .visible) {
            Button("Send to iCloud") { audit.send(confirmSend, container: context.container); confirmSend = [] }
            Button("Cancel", role: .cancel) { confirmSend = [] }
        } message: {
            Text("HITList saves a backup first, then saves each one again so that iCloud receives it, and checks that it arrived.")
        }
        .confirmationDialog(Self.removeQuestion(confirmRemove), isPresented: presenting($confirmRemove), titleVisibility: .visible) {
            Button("Remove from this device", role: .destructive) { audit.remove(confirmRemove, container: context.container); confirmRemove = [] }
            Button("Cancel", role: .cancel) { confirmRemove = [] }
        } message: {
            Text("HITList saves a backup first. Nothing changes in iCloud, which never had them.")
        }
    }

    private func presenting(_ items: Binding<[SyncComparison.Difference]>) -> Binding<Bool> {
        Binding(get: { !items.wrappedValue.isEmpty }, set: { if !$0 { items.wrappedValue = [] } })
    }

    static func sendQuestion(_ items: [SyncComparison.Difference]) -> String {
        "Send \(SyncAuditWords.counted(items)) to iCloud?"
    }

    static func removeQuestion(_ items: [SyncComparison.Difference]) -> String {
        "Remove \(SyncAuditWords.counted(items)) from this device?"
    }

    private func note(for kind: SyncComparison.Difference.Kind, report: SyncAudit.Report) -> String {
        switch kind {
        case .onlyHere: SyncAuditWords.onlyHereNote
        case .onlyThere: report.resetIsSafe ? SyncAuditWords.onlyThereNote : SyncAuditWords.onlyThereWaitNote
        case .newerHere, .newerThere: "Changes usually cross within seconds; check again in a minute."
        }
    }

    private static func symbol(_ kind: SyncComparison.Difference.Kind) -> String {
        switch kind {
        case .onlyHere, .newerHere: "icloud.and.arrow.up"
        case .onlyThere, .newerThere: "icloud.and.arrow.down"
        }
    }

    private func toggle(_ kind: SyncComparison.Difference.Kind) {
        if expanded.contains(kind) { expanded.remove(kind) } else { expanded.insert(kind) }
    }

    private func caption(_ text: String, systemImage: String, warning: Bool = false) -> some View {
        Label(text, systemImage: systemImage)
            .font(HITType.caption)
            .foregroundStyle(warning ? HITColor.dueTomorrow : Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hitRowPadding()
            .textSelection(.enabled)
    }
}
