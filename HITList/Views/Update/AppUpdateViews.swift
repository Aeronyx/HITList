#if os(macOS)
import SwiftUI

/// Brief 186's dot: small, orange, at the trailing end of the sidebar's Settings row while an update is ready or out.
/// A control of its own: its click opens a small card anchored to it, never Settings. Still at rest: no pulse, no glow.
struct AppUpdateDot: View {
    let state: AppUpdateState
    let running: AppBuild
    var problem: AppUpdateProblem?
    var act: () -> Void = {}
    /// The card opened: the last click's problem is not said again (`AppUpdate.cardOpened`).
    var opened: () -> Void = {}
    @State private var showsCard = false

    static let diameter: CGFloat = 8
    /// The hit area around the dot: a 20 pt square, as the sidebar's other small controls.
    static let target: CGFloat = 20
    static let color = HITColor.dueTomorrow

    var body: some View {
        Button {
            opened()
            showsCard = true
        } label: {
            Circle()
                .fill(Self.color)
                .frame(width: Self.diameter, height: Self.diameter)
                .frame(width: Self.target, height: Self.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(AppUpdateWords.dotLabel(state, running: running))
        .accessibilityLabel(AppUpdateWords.dotLabel(state, running: running))
        .accessibilityHint("Opens a card about the update")
        .accessibilityIdentifier("sidebar-update-dot")
        .popover(isPresented: $showsCard, arrowEdge: .trailing) {
            AppUpdateCard(state: state, running: running, problem: problem, act: act)
                .frame(width: AppUpdateCard.width)
                .presentationBackground(Theme.elevated)
                .preferredColorScheme(.dark)
        }
    }
}

/// The dot's card: the sentence, what it means, and the one button (Update and Restart, Open TestFlight or Open App
/// Store). When the button could not do its work, the reason is the card's last line.
struct AppUpdateCard: View {
    let state: AppUpdateState
    let running: AppBuild
    var problem: AppUpdateProblem?
    var act: () -> Void

    static let width: CGFloat = 300

    var body: some View {
        VStack(alignment: .leading, spacing: HITSpacing.m) {
            VStack(alignment: .leading, spacing: HITSpacing.xs) {
                Text(AppUpdateWords.title(state, running: running))
                    .font(HITType.headline)
                    .foregroundStyle(HITColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("update-card-title")
                Text(AppUpdateWords.detail(state))
                    .font(HITType.callout)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let button = AppUpdateWords.button(state) {
                Button(button, action: act)
                    .buttonStyle(.hitPrimary)
                    .accessibilityIdentifier("update-card-button")
            }
            if let problem, let version = AppUpdateWords.versionText(state, running: running) {
                Text(problem.sentence(version: version))
                    .font(HITType.caption)
                    .foregroundStyle(problem == .typing ? Theme.secondaryText : HITColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("update-card-problem")
            }
        }
        .padding(HITSpacing.l)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Theme.elevated)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("update-card")
    }
}

/// Settings → About's row above the version: nothing when there is nothing; otherwise the card's sentence and its
/// button. No switch, no "Check now": nothing here is a setting.
struct AppUpdateRow: View {
    let state: AppUpdateState
    let running: AppBuild
    var problem: AppUpdateProblem?
    var act: () -> Void

    var body: some View {
        if let button = AppUpdateWords.button(state) {
            VStack(alignment: .leading, spacing: HITSpacing.xs) {
                HITMenuRow(AppUpdateWords.title(state, running: running), subtitle: AppUpdateWords.detail(state),
                           systemImage: "circle.fill", iconTint: AppUpdateDot.color) {
                    Button(button, action: act)
                        .buttonStyle(HITButtonStyle(.primary, size: .small))
                        .fixedSize()
                        .accessibilityIdentifier("settings-update-button")
                }
                if let problem, let version = AppUpdateWords.versionText(state, running: running) {
                    Text(problem.sentence(version: version))
                        .font(HITType.caption)
                        .foregroundStyle(problem == .typing ? Theme.secondaryText : HITColor.danger)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, HITRowMetrics.iconColumn + HITSpacing.m)
                        .hitRowPadding()
                        .accessibilityIdentifier("settings-update-problem")
                }
            }
            .accessibilityIdentifier("settings-update")
        }
    }
}

/// The live dot and row: what `AppUpdate.shared` says, and its actions.
struct AppUpdateLiveDot: View {
    var body: some View {
        if let update = AppUpdate.shared, !update.state.isNone {
            AppUpdateDot(state: update.state, running: AppUpdate.runningBuild, problem: update.shownProblem, act: { Self.act(update) },
                         opened: { update.cardOpened() })
        }
    }

    static func act(_ update: AppUpdate) {
        if case .ready = update.state { update.restart() } else { update.openStore() }
    }
}

struct AppUpdateLiveRow: View {
    /// What it shows; the app's own unless a test gives one.
    var update: AppUpdate? = AppUpdate.shared

    var body: some View {
        if let update, !update.state.isNone {
            AppUpdateRow(state: update.state, running: AppUpdate.runningBuild, problem: update.shownProblem,
                         act: { AppUpdateLiveDot.act(update) })
                // As the dot's card does when it opens (round 3): About shows the row afresh.
                .onAppear { update.cardOpened() }
        }
    }
}

extension AppUpdate {
    /// This process's own build.
    static var runningBuild: AppBuild { AppBuild(version: AppInfo.version, build: Int(AppInfo.build) ?? 0) }
}
#endif
