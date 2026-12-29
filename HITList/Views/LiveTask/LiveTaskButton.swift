#if os(iOS)
import SwiftUI
import HITListCore

/// "Show on Lock Screen" (brief 236), or "Remove from Lock Screen" while it is there: one line of a row's menu and of the
/// editor's …, beside Add to Calendar. Not for a completed task, a sub-task or a Flipboard switch. It stands there while Live
/// Activities are switched off too: a tap then says so, with the way to iOS's switch.
struct LiveTaskButton: View {
    let task: TaskItem

    static let showTitle = "Show on Lock Screen"
    static let removeTitle = "Remove from Lock Screen"

    var body: some View {
        if let center = LiveTaskCenter.shared, LiveTaskRules.canShow(task) {
            if center.shown.contains(task.id) {
                Button(Self.removeTitle, systemImage: "lock.slash") { Self.remove(task.id) }
                    .accessibilityIdentifier("removeFromLockScreen")
            } else {
                Button(Self.showTitle, systemImage: Self.symbol) { Self.show(task.id) }
                    .accessibilityIdentifier("showOnLockScreen")
            }
        }
    }

    static var symbol: String { UIDevice.current.userInterfaceIdiom == .pad ? "lock.ipad" : "lock.iphone" }

    static func show(_ id: UUID) {
        guard let center = LiveTaskCenter.shared else { return }
        Task {
            do throws(LiveTaskRefusal) {
                try await center.show(id)
                LiveTaskNotices.shared.show(.shown(id))
            } catch {
                LiveTaskNotices.shared.show(.refused(error))
            }
        }
    }

    static func remove(_ id: UUID) {
        guard let center = LiveTaskCenter.shared else { return }
        Task {
            await center.remove(id)
            LiveTaskNotices.shared.show(.removed(id))
        }
    }
}

/// The toast after either, since nothing of it is seen while HITList is in front: iOS shows an app's own card only once the app
/// is left. It is drawn over the editor's sheet as well (`CalendarNoticeWindow`), where a toast of the shell's is hidden.
@MainActor
final class LiveTaskNotices {
    static let shared = LiveTaskNotices()

    enum Notice: Equatable {
        case shown(UUID), removed(UUID), refused(LiveTaskRefusal)

        /// Short enough for the place beside the iPhone's "+", as "Added to Inbox · Open" is.
        var message: String {
            switch self {
            case .shown: "On Lock Screen"
            case .removed: "Off Lock Screen"
            case .refused(let refusal): refusal.words
            }
        }

        var action: String {
            switch self {
            case .shown, .removed: "Undo"
            case .refused(.switchedOff): "Settings"
            case .refused: "OK"
            }
        }

        @MainActor var symbol: String {
            switch self {
            case .shown: LiveTaskButton.symbol
            case .removed: "lock.slash"
            case .refused: "exclamationmark.circle"
            }
        }
    }

    private(set) var notice: Notice?
    private var count = 0

    func show(_ notice: Notice) {
        PopoutController.dismissSoloToasts()
        CalendarAdds.shared.dismiss()
        count += 1
        self.notice = notice
        let mine = count
        CalendarNoticeWindow.shared.show(LiveTaskToast(notice: notice), saying: notice.message)
        Task {
            try? await Task.sleep(for: CompletionToastState.lifetime)
            if count == mine { dismiss() }
        }
    }

    /// Swiped away, its time is up, or another toast takes its place.
    func dismiss() {
        guard notice != nil else { return }
        notice = nil
        CalendarNoticeWindow.shared.hide()
    }

    func act(on notice: Notice) {
        dismiss()
        switch notice {
        case .shown(let id): Task { await LiveTaskCenter.shared?.remove(id) }
        case .removed(let id): Task { try? await LiveTaskCenter.shared?.show(id) }
        case .refused(.switchedOff): DevicePermissions.openSettings()
        case .refused: break
        }
    }
}

struct LiveTaskToast: View {
    let notice: LiveTaskNotices.Notice

    var body: some View {
        CompletionToast(message: notice.message, symbol: notice.symbol, symbolColor: isRefusal ? HITColor.danger : Theme.accent,
                        action: notice.action, hint: hint, answersCommandZ: false) {
            LiveTaskNotices.shared.act(on: notice)
        } onDismiss: {
            LiveTaskNotices.shared.dismiss()
        }
        .accessibilityIdentifier("liveTaskNotice")
    }

    private var isRefusal: Bool {
        if case .refused = notice { true } else { false }
    }

    private var hint: String {
        switch notice {
        case .shown: "Takes it off the Lock Screen again"
        case .removed: "Puts it back on the Lock Screen"
        case .refused(.switchedOff): "Opens HITList's page in Settings"
        case .refused: ""
        }
    }
}
#endif
