import SwiftUI

/// Quick add's one button (round 44, brief 237). The arrow that adds from the title's first letter on; with nothing to add, where it used
/// to be a faded arrow, the microphone; while it listens, stop, beside the voice it hears. One button whatever it does, so nothing
/// moves and a finger or a mouse on it stays on it.
struct QuickAddPill: View {
    /// The text makes a title.
    let canAdd: Bool
    /// The iPhone's card has taken the task and is about to go: the press is answered with a check, in the next frame (round 46).
    var hasAdded = false
    let speech: SpeechListener
    var add: () -> Void
    var speak: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// When the arrow last gave way to the microphone: a task was added.
    @State private var emptiedAt: ContinuousClock.Instant?

    /// When the microphone last went off, by a press or by itself.
    @State private var stoppedAt: ContinuousClock.Instant?

    /// A second click on "Add", a double click's, must not begin to listen, and one meant for "stop" must not add.
    static let rest = Duration.seconds(0.7)

    enum Role: Equatable { case add, speak, stop, wait }

    static func role(canAdd: Bool, state: SpeechListener.State) -> Role {
        switch state {
        case .opening, .preparing, .listening: .stop
        // The words that came can be added while the last of them are still being settled.
        case .finishing: canAdd ? .add : .wait
        case .off: canAdd ? .add : .speak
        }
    }

    var body: some View {
        let role = Self.role(canAdd: canAdd, state: speech.state)
        Button { press(role) } label: { glyph(role) }
            // Hollow while there is nothing to add, as it was, but not faded: it does something now.
            .buttonStyle(ConfirmPillStyle(kind: role == .add || role == .stop ? .primary : .secondary,
                                          tint: role == .speak ? Theme.accent : nil))
            .animation(HITMotion.quick(reduceMotion: reduceMotion), value: role)
            .disabled(role == .wait)
            .onChange(of: canAdd) { _, can in emptiedAt = can ? nil : .now }
            .onChange(of: speech.state) { was, _ in if was == .listening { stoppedAt = .now } }
            .accessibilityLabel(Self.label(role))
            .accessibilityIdentifier(role == .add ? "quickAddSave" : "quickAddSpeak")
            .help(role == .add ? "Add task (Return)" : Self.label(role))
            #if DEBUG || RESPONSE_PROBE
            .probePress("add") { press(role) }
            #endif
    }

    static func label(_ role: Role) -> String {
        switch role {
        case .add: "Add task"
        case .speak, .wait: "Speak a task"
        case .stop: "Stop listening"
        }
    }

    private func press(_ role: Role) {
        if role == .speak, let emptiedAt, .now - emptiedAt < Self.rest { return }
        if role == .add, let stoppedAt, .now - stoppedAt < Self.rest { return }
        TapHaptic.play()
        switch role {
        case .add: add()
        case .speak: speak()
        case .stop: speech.stop()
        case .wait: break
        }
    }

    @ViewBuilder
    private func glyph(_ role: Role) -> some View {
        switch role {
        case .add: symbol(hasAdded ? "checkmark" : "arrow.up")
        case .speak, .wait: symbol("waveform")
        case .stop:
            HStack(spacing: 6) {
                Image(systemName: "stop.fill").font(.system(size: ConfirmPill.glyphSize - 4, weight: ConfirmPill.glyphWeight))
                VoiceBars(speech: speech)
            }
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: ConfirmPill.glyphSize, weight: ConfirmPill.glyphWeight))
    }
}

/// Four bars as tall as the voice is loud. They move only as sound comes in, and stand still with Reduce Motion.
private struct VoiceBars: View {
    let speech: SpeechListener
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How much of the voice each shows: the middle ones most.
    private static let shares: [Double] = [0.55, 1, 0.8, 0.45]
    private static let height = ConfirmPill.glyphSize

    var body: some View {
        let level = reduceMotion ? 0.5 : speech.level
        HStack(spacing: 2.5) {
            ForEach(Self.shares.indices, id: \.self) { index in
                Capsule().frame(width: 2.5, height: Self.height * (0.22 + 0.78 * level * Self.shares[index]))
            }
        }
        .frame(height: Self.height)
        .animation(reduceMotion ? nil : .linear(duration: 0.1), value: level)
        .accessibilityHidden(true)
    }
}

extension View {
    /// The microphone goes off with anything that takes the person or the card elsewhere: typing, a chip's card, another field, the
    /// card's end, the app leaving the front.
    func stopsListening(_ speech: SpeechListener, title: String, hasTitleFocus: Bool, isElsewhere: Bool, isGoing: Bool) -> some View {
        modifier(StopsListening(speech: speech, title: title, hasTitleFocus: hasTitleFocus, isElsewhere: isElsewhere, isGoing: isGoing))
    }
}

private struct StopsListening: ViewModifier {
    let speech: SpeechListener
    let title: String
    let hasTitleFocus: Bool
    let isElsewhere: Bool
    let isGoing: Bool
    #if os(iOS)
    @Environment(\.scenePhase) private var scenePhase
    #endif

    func body(content: Content) -> some View {
        content
            .onChange(of: title) { _, title in speech.titleChanged(to: title) }
            .onChange(of: isElsewhere) { _, elsewhere in if elsewhere { speech.stop() } }
            // Only while it listens: the system's question about the microphone may take the keyboard for as long as it stands.
            .onChange(of: hasTitleFocus) { _, has in if !has, speech.state == .listening { speech.stop() } }
            .onChange(of: isGoing) { _, going in if going { speech.cancel() } }
            // Under the question whether to discard it, it goes as it is.
            .onDisappear { if isElsewhere { speech.cancel() } else { speech.settle() } }
            // Not while the system asks whether the microphone may be used: its question takes the app from the front too.
            #if os(iOS)
            .onChange(of: scenePhase) { _, phase in
                if phase == .background || (phase != .active && speech.state != .opening) { speech.stop() }
            }
            #else
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                if speech.state != .opening { speech.stop() }
            }
            #endif
    }
}
