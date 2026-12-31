import SwiftUI
import SwiftData
import HITListCore

/// One switch on the wall: title in small caps, the LED (or a charger's row of lamps), the rocker, and
/// the light bar.
///
/// Tapping a red switch flips it: the rocker springs over (with a little overshoot), the LED settles to
/// faint green, the bar resets, a click plays (`FlipSound`), and only then does the task roll on, so the
/// board re-sorts after the flip has landed. A green switch asks before it is flipped early.
///
/// A charger (`flipTarget` > 1) takes several flips: each one presses the rocker toward green and lets
/// it spring back while the next lamp pops on; the last one lights the row, snaps the rocker to green and
/// runs a bloom along the lamps, with its completion's sound after the click. Tapping a charged switch only bounces.
///
/// Long press anywhere on the tile, the rocker included (iPhone: the system's context menu, with its own
/// haptic and a lifted preview of the tile), or right-click (Mac) opens the switch's menu; on the Mac a
/// long press opens the same actions in a popover. The rocker is not a `Button`, so the long press reaches
/// the menu instead of being swallowed by the button. On iPhone nothing else may listen for the long
/// press: a `LongPressGesture` on the tile (the Mac's popover trigger) won over the context menu's own,
/// so the menu never opened there (brief 59).
///
/// Press, hold and move (iPhone and iPad; the lifted tile is the menu's preview until the finger moves), or a plain
/// drag on the Mac, carries the switch to a Switchboard or off one (brief 96, `SwitchDrag`); VoiceOver has the same
/// moves as actions ("Move to Before Bed").
struct FlipSwitchTile: View {
    let task: TaskItem
    let now: Date
    /// "Edit switch…": the switch card on this tile, filled in (brief 69).
    var onEdit: () -> Void
    var onOpen: () -> Void
    /// Deletes the switch; the board asks first (every Delete asks, brief 213) and offers Undo.
    var onDelete: () -> Void = {}
    /// "Duplicate" (brief 96): the Add a Switch card with this switch's settings and an empty name.
    var onDuplicate: () -> Void = {}
    /// VoiceOver's "Move to…" actions (brief 96): to each other Switchboard, and off its own.
    var moves: [SwitchDrop.Move] = []
    var onMove: (SwitchDrop.Target) -> Void = { _ in }
    /// A drag of this switch is beginning (the board lights only the places that would take it).
    var onDragStart: () -> Void = {}
    /// The drag has ended, dropped or not (iOS 27 and macOS 26, `SwitchDragEndWatch`): nothing stays lit.
    var onDragEnd: () -> Void = {}

    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where a flip in progress will land: the tile shows it while the rocker moves, before the task
    /// itself changes.
    @State private var landing: Flipboard.Charge?
    /// Overrides the rocker's tilt while it dips and springs back.
    @State private var dip: Double?
    @State private var confirmEarly = false
    /// The rocker sinks a touch under the finger.
    @State private var pressed = false
    /// When the last long press fired: the tap that ends it must not also flip the switch.
    @State private var longPressedAt: Date?
    @State private var showMenuPanel = false
    /// The lamps a charger shows instead of its count, while a drain is about to play.
    @State private var lampsOverride: Int?

    private static let flipDuration: Duration = .milliseconds(380)
    private static let countDuration: Duration = .milliseconds(240)

    private var flipping: Bool { landing != nil }
    /// The switch's clock (brief 72): its interval, or its Switchboard's day; and whether it has a time.
    private var clock: Flipboard.Clock { Flipboard.Clock(task) }
    private var target: Int { Flipboard.clampedTarget(task.flipTarget) }
    private var charge: Flipboard.Charge { landing ?? Flipboard.Charge(task) }

    /// What the tile shows and offers, worked out once a drawing (round 43). Each of these was asked of the task again wherever
    /// it was read, its repeat decoded and its board's day counted some thirty times a tile: half of the time the Flipboard took to open.
    private struct Reading {
        let clock: Flipboard.Clock
        let target: Int
        let side: Flipboard.Side
        let isOverdue: Bool
        let count: Int
        let fraction: Double
        let caption: String
        /// A green switch that a tap can't flip again: a charged charger, or a switch done for its board day.
        let isDoneForNow: Bool
        let canFlipBack: Bool

        @MainActor
        init(_ task: TaskItem, landing: Flipboard.Charge?, now: Date) {
            let clock = Flipboard.Clock(task), target = Flipboard.clampedTarget(task.flipTarget)
            let stored = Flipboard.Charge(task), charge = landing ?? stored
            let side = clock.side(charge.due, now: now)
            let count = Flipboard.effectiveCount(charge, target: target, clock: clock, now: now)
            let started = clock.board != nil || Flipboard.hasStarted(due: charge.due, createdAt: task.createdAt) || count > 0
            (self.clock, self.target, self.side, self.count) = (clock, target, side, count)
            isOverdue = clock.isLate(charge.due, now: now)
            fraction = started ? Flipboard.elapsedFraction(clock: clock, due: charge.due, now: now) : 0
            caption = Flipboard.caption(clock: clock, due: charge.due, started: started, count: count, target: target, now: now)
            isDoneForNow = side == .green && (target > 1 || clock.board != nil)
            canFlipBack = Flipboard.canFlipBack(stored, target: target, clock: clock, now: now)
        }
    }

    /// As it is now, for a tap or a menu's choice.
    private var reading: Reading { Reading(task, landing: landing, now: now) }

    var body: some View {
        let shown = reading, items = menuItems(shown)
        FlipSwitchFace(title: task.title, ruleText: Self.detailLine(rule: shown.clock.rule, onBoard: shown.clock.board != nil,
                                                                     time: Flipboard.time(of: task)), target: shown.target,
                       lamps: lampsOverride ?? shown.count, side: shown.side, isOverdue: shown.isOverdue, fraction: shown.fraction,
                       caption: shown.caption, reduceMotion: reduceMotion) {
            rocker(shown, items)
        }
        // One element per tile for tests and VoiceOver's rotor; the rocker inside stays the button.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("flipSwitchTile")
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        #if os(iOS)
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(.dragPreview, RoundedRectangle(cornerRadius: 18, style: .continuous))
        #else
        // Mac: a haptic as the hold registers, then the popover. Simultaneous, so the rocker's click and
        // the scroll view keep working.
        .simultaneousGesture(
            LongPressGesture(minimumDuration: Self.longPressDuration).onEnded { _ in longPressed() }
        )
        #endif
        // Brief 96: the switch travels as its id, to this app only.
        .onDrag {
            onDragStart()
            return SwitchDrag.provider(for: task)
        }
        .modifier(SwitchDragEndWatch(onEnd: onDragEnd))
        .contextMenu { menuButtons(items) }
        #if os(macOS)
        .popover(isPresented: $showMenuPanel, arrowEdge: .trailing) {
            FlipSwitchMenuPanel(items: items) { showMenuPanel = false }
        }
        #endif
        .confirmationDialog("Mark “\(task.title)” done early?", isPresented: $confirmEarly, titleVisibility: .visible) {
            Button("Mark Done") { flip() }
        } message: {
            if let due = task.dueDate {
                Text("It isn’t due until \(DueFormatter.text(for: due, hasTime: task.hasDueTime, now: now)).")
            }
        }
        .onAppear {
            FlipHaptic.prepare()
            noteLamps(firstAppearance: true)
        }
        .onChange(of: shown.side) { noteLamps(firstAppearance: false) }
        .onChange(of: charge) { noteLamps(firstAppearance: false) }
    }

    /// "Take meds, off, Due 9:00" (brief 94): a switch is off until it is flipped.
    private func accessibilityValue(_ shown: Reading) -> String { shown.side == .red ? "off, \(shown.caption)" : "on, \(shown.caption)" }
    private func accessibilityHint(_ shown: Reading) -> String {
        if shown.side == .red { return shown.target > 1 ? "Counts one flip" : "Flips the switch back to green" }
        if shown.clock.board != nil { return "Done for now" }
        return shown.target > 1 ? "Already charged" : "Marks it done early"
    }

    /// The line under the title (brief 72): the interval ("every 3 days"), with the switch's time after it ("every 3
    /// days · 21:00"). `onBoard`, a switch that resets with its Switchboard, whose header names the cadence: its time
    /// alone, or the cadence if it has none. A switch on its own days on a board reads as a loose one.
    static func detailLine(rule: RecurrenceRule, onBoard: Bool, time: PickerTime?, calendar: Calendar = .current,
                           locale: Locale = .current) -> String {
        let interval = rule.displayText.lowercased()
        guard let time else { return interval }
        let text = Flipboard.timeText(time.on(Date(), calendar: calendar), calendar: calendar, locale: locale)
        return onBoard ? text : "\(interval) · \(text)"
    }

    /// The rocker takes taps only; the long press goes to the tile's menu.
    private func rocker(_ shown: Reading, _ items: [FlipMenuItem]) -> some View {
        RockerSwitch(tilt: dip ?? (shown.side == .green ? 1 : -1))
            .scaleEffect(pressed && !reduceMotion ? 0.96 : 1)
            .brightness(pressed ? -0.04 : 0)
            .contentShape(Rectangle())
            .onTapGesture(perform: tapped)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(task.title)
            .accessibilityValue(accessibilityValue(shown))
            .accessibilityHint(accessibilityHint(shown))
            .accessibilityAction { tapped() }
            .accessibilityActions { menuButtons(items) }
            .accessibilityActions {
                ForEach(moves) { move in
                    Button(move.title) { onMove(move.target) }
                }
            }
    }

    private static let longPressDuration = 0.35

    private func tapped() {
        if let longPressedAt, Date().timeIntervalSince(longPressedAt) < 1.5 {
            self.longPressedAt = nil
            return
        }
        guard !flipping else { return }
        press()
        let shown = reading
        if shown.side == .red {
            flip()
        } else if shown.isDoneForNow {
            bounce()
        } else {
            confirmEarly = true
        }
    }

    /// The rocker sinks and comes back up, like pushing real plastic.
    private func press() {
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: 0.07)) { pressed = true }
        Task {
            try? await Task.sleep(for: .milliseconds(90))
            withAnimation(.easeOut(duration: 0.12)) { pressed = false }
        }
    }

    private func longPressed() {
        longPressedAt = Date()
        FlipHaptic.menu()
        #if os(macOS)
        showMenuPanel = true
        #endif
    }

    // MARK: Flipping

    private func flip() {
        guard !flipping else { return }
        let (next, outcome) = Flipboard.afterFlip(Flipboard.Charge(task), target: target, clock: clock, now: now)
        switch outcome {
        case .ignored: bounce()
        case .counted: countFlip(to: next)
        case .charged: chargeUp(to: next, markDone: false)
        }
    }

    private func markDone() {
        guard !flipping else { return }
        let (next, outcome) = Flipboard.afterMarkDone(Flipboard.Charge(task), target: target, clock: clock, now: now)
        switch outcome {
        case .ignored: bounce()
        case .counted: countFlip(to: next)
        case .charged: chargeUp(to: next, markDone: true)
        }
    }

    /// One flip toward a charger's target: the rocker presses toward green and springs back, a lamp
    /// pops on.
    private func countFlip(to next: Flipboard.Charge) {
        FlipHaptic.play()
        FlipSound.play()
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.2)) { landing = next }
        } else {
            withAnimation(.easeIn(duration: 0.09)) { dip = -0.2 }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { landing = next }
            Task {
                try? await Task.sleep(for: .milliseconds(90))
                withAnimation(.spring(response: 0.32, dampingFraction: 0.5)) { dip = nil }
            }
        }
        commit(after: Self.countDuration) { Flipboard.flip(task, in: context) }
    }

    /// The flip that turns the switch green. A charger snaps harder and blooms, with its completion's sound.
    private func chargeUp(to next: Flipboard.Charge, markDone: Bool) {
        let wasGreen = reading.side == .green
        let isCharger = target > 1
        let spring: Animation = reduceMotion ? .easeInOut(duration: 0.2)
            : isCharger ? .spring(response: 0.3, dampingFraction: 0.42) : .spring(response: 0.35, dampingFraction: 0.52)
        FlipHaptic.play()
        FlipSound.play()
        if isCharger {
            Task {
                try? await Task.sleep(for: .milliseconds(170))
                FlipHaptic.charged()
                FlipSound.playCharged()
            }
        }
        if wasGreen && !reduceMotion {
            // Already green: press it through toward red, then let it spring home.
            withAnimation(.easeIn(duration: 0.11)) { dip = -0.35; landing = next }
            Task {
                try? await Task.sleep(for: .milliseconds(110))
                withAnimation(spring) { dip = nil }
            }
        } else {
            withAnimation(spring) { landing = next }
        }
        commit(after: Self.flipDuration) {
            if markDone { Flipboard.markDone(task, in: context) } else { Flipboard.flip(task, in: context) }
        }
    }

    /// A charged switch tapped again: a small bounce and a soft bump, nothing else.
    private func bounce() {
        FlipHaptic.menu()
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: 0.08)) { dip = 0.62 }
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            withAnimation(.spring(response: 0.3, dampingFraction: 0.4)) { dip = nil }
        }
    }

    /// Writes the flip once the animation has landed, then lets the tile follow the task again.
    private func commit(after delay: Duration, _ write: @escaping () -> Void) {
        Task {
            try? await Task.sleep(for: delay)
            withAnimation(.snappy(duration: 0.35)) {
                write()
                landing = nil
            }
            await NotificationScheduler.reschedule(context: context)
        }
    }

    /// "Flip back to red": the rocker springs back to red, a lamp goes out.
    private func flipBack() {
        guard !flipping, Flipboard.canFlipBack(Flipboard.Charge(task), target: target, clock: clock, now: now) else { return }
        FlipHaptic.play()
        FlipSound.play()
        let spring: Animation = reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.35, dampingFraction: 0.6)
        withAnimation(spring) {
            Flipboard.flipBack(task, in: context)
        }
        Task { await NotificationScheduler.reschedule(context: context) }
    }

    // MARK: Draining

    /// Remembers a charger shown full; the first time it shows the next interval (red, nothing counted)
    /// the lamps start full and drain right to left. While the board is open across the boundary the
    /// count falls on its own and the lamps drain the same way.
    private func noteLamps(firstAppearance: Bool) {
        guard target > 1, !flipping else { return }
        let shown = reading
        if shown.side == .green {
            FlipDrainMemory.recordFull(task.id, due: task.dueDate)
            return
        }
        let recorded = FlipDrainMemory.recordedDue(for: task.id)
        FlipDrainMemory.forget(task.id)
        guard firstAppearance, !reduceMotion,
              Flipboard.shouldDrain(recordedDue: recorded, due: task.dueDate, count: shown.count, now: now, clock: shown.clock) else { return }
        lampsOverride = target
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            lampsOverride = nil
        }
    }

    // MARK: The menu

    /// Brief 59's order: Flip (or Mark done), Flip back to red, Edit task…, Edit switch… (the interval, flips
    /// and name, brief 69), Duplicate (brief 96), then Remove from Flipboard and Delete.
    private func menuItems(_ shown: Reading) -> [FlipMenuItem] {
        var items: [FlipMenuItem] = []
        if shown.side == .red {
            // A charger's flip counts one; "Mark done" charges it at once.
            items.append(FlipMenuItem(id: "flip", title: "Flip", systemImage: "switch.2", isDisabled: flipping) { flip() })
            if shown.target > 1 {
                items.append(FlipMenuItem(id: "done", title: "Mark done", systemImage: "checkmark.circle",
                                          isDisabled: flipping) { markDone() })
            }
        } else {
            // Green: a plain switch can be done early (chosen from a menu, so no question first).
            items.append(FlipMenuItem(id: "done", title: "Mark done", systemImage: "checkmark.circle",
                                      isDisabled: flipping || shown.isDoneForNow) { markDone() })
        }
        items += [
            FlipMenuItem(id: "back", title: "Flip back to red", systemImage: "arrow.uturn.backward",
                         isDisabled: !shown.canFlipBack || flipping) { flipBack() },
            FlipMenuItem(id: "open", title: "Edit task…", systemImage: "square.and.pencil") { onOpen() },
            // Name, interval and flips in the switch card (brief 69; it replaced "Edit interval…" and "Flips per
            // interval…", which opened a sheet).
            FlipMenuItem(id: "edit", title: "Edit switch…", systemImage: "slider.horizontal.3") { onEdit() },
            FlipMenuItem(id: "duplicate", title: "Duplicate", systemImage: "plus.square.on.square") { onDuplicate() },
            FlipMenuItem(id: "remove", title: "Remove from Flipboard", systemImage: "minus.circle", role: .destructive) {
                withAnimation(.snappy) { Flipboard.remove(task, in: context) }
            },
            FlipMenuItem(id: "delete", title: "Delete", systemImage: "trash", role: .destructive) { onDelete() },
        ]
        return items
    }

    @ViewBuilder private func menuButtons(_ items: [FlipMenuItem]) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            // One divider before the destructive group.
            if item.role == .destructive, index > 0, items[index - 1].role != .destructive { Divider() }
            Button(role: item.role, action: item.action) { Label(item.title, systemImage: item.systemImage) }
                .disabled(item.isDisabled)
        }
    }
}

/// The look of a switch, from plain values. Every switch is laid out the same way, so every tile on a board is the
/// same size (George, 2026-11-08: "all switches should be the same width and height"): the lights' row at the top (one
/// pill for a plain switch, one per flip for a charger), the title in room for two lines whether it needs one or two,
/// the interval, the rocker, the interval's line and its caption. The plate fills the height the grid gives it.
struct FlipSwitchFace<Rocker: View>: View {
    let title: String
    let ruleText: String
    let target: Int
    /// Lamps lit (chargers only).
    let lamps: Int
    let side: Flipboard.Side
    let isOverdue: Bool
    let fraction: Double
    let caption: String
    let reduceMotion: Bool
    @ViewBuilder var rocker: Rocker

    /// From the tile's border to its words and lights (brief 115: 16 where there is room; on iPhone a tile is never
    /// narrower than 150 pt). The Mac keeps its 14.
    static var padding: CGFloat {
        #if os(iOS)
        16
        #else
        14
        #endif
    }
    /// Between the name's last line and the interval under it: 2 pt put "every week" against a two-line name.
    static var ruleGap: CGFloat {
        #if os(iOS)
        5
        #else
        2
        #endif
    }
    static var titleFont: Font { HITType.subheadlineSemibold.smallCaps() }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FlipLights(target: target, count: lamps, side: side, isOverdue: isOverdue, reduceMotion: reduceMotion)

            // Room for two lines of title and the interval whatever the title, so every tile is one height: a hidden
            // stand-in sets the height alone. The title is drawn over it from the top and the interval at its foot, so
            // across a row every name starts on one line and every interval sits on one line, whether a name takes one
            // line or two (brief 96, the sweep: a wrapped name had put its interval a line lower than its neighbours').
            VStack(alignment: .leading, spacing: Self.ruleGap) {
                Text(verbatim: "A").font(Self.titleFont).lineLimit(2, reservesSpace: true)
                Text(verbatim: "a").font(HITType.caption2)
            }
            .hidden()
            .accessibilityHidden(true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topLeading) {
                Text(title)
                    .font(Self.titleFont)
                    .tracking(0.6)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                    // Its own height, not the stand-in's: offered exactly that, a two-line title rounded down to one.
                    .fixedSize(horizontal: false, vertical: true)
            }
            .overlay(alignment: .bottomLeading) {
                Text(ruleText)
                    .font(HITType.caption2)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }

            rocker
                .frame(maxWidth: .infinity)

            VStack(spacing: 5) {
                FlipLightBar(fraction: fraction, side: side)
                Text(caption)
                    .font(HITType.caption2.monospacedDigit())
                    .foregroundStyle(side == .red ? FlipboardPalette.redTop : Theme.secondaryText)
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity)
        }
        .padding(Self.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.surface)
                .overlay { ScrewHeads().padding(6) }
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.07), .black.opacity(0.4)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
        }
        // Two lines of name, the interval and the caption in a tile half an iPhone wide: past the first accessibility
        // size they were cut to "every…" and "Flip t…" (round 34, brief 173). The stand-in measures by this too, so
        // the Add switch outline stays a switch's size.
        .dynamicTypeSize(...HITType.controlSizeCap)
    }
}

extension FlipSwitchFace where Rocker == RockerSwitch {
    /// A plain red switch with a one-line name: what the Add a Switch tile measures itself by (brief 96), so it is a
    /// switch's size wherever it stands. Every switch is laid out alike, so any name gives the same size.
    static var standIn: FlipSwitchFace<RockerSwitch> {
        FlipSwitchFace(title: "Switch", ruleText: "every week", target: 1, lamps: 0, side: .red, isOverdue: false,
                       fraction: 0, caption: "Flip to start", reduceMotion: true) { RockerSwitch(tilt: -1) }
    }
}

/// One action in a switch's menu, shown as a context-menu button and, on the Mac, as a row in the
/// long-press popover.
struct FlipMenuItem: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    var role: ButtonRole?
    var isDisabled = false
    let action: () -> Void
}

/// The switch menu as a popover of design-system rows (the Mac's long press; right-click gets the
/// system context menu with the same items).
struct FlipSwitchMenuPanel: View {
    let items: [FlipMenuItem]
    var dismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if item.role == .destructive, index > 0, items[index - 1].role != .destructive {
                    Rectangle().fill(Theme.separator).frame(height: 1)
                }
                HITMenuRow(item.title, systemImage: item.systemImage, role: item.role, accessory: .none) {
                    dismiss()
                    item.action()
                }
                .disabled(item.isDisabled)
            }
        }
        .padding(.vertical, HITSpacing.xs)
        .frame(width: 250)
        .background(Theme.elevated)
    }
}

/// Four slotted screw heads in the corners of a tile.
private struct ScrewHeads: View {
    var body: some View {
        VStack {
            HStack { screw(20); Spacer(); screw(-35) }
            Spacer()
            HStack { screw(70); Spacer(); screw(-10) }
        }
    }

    private func screw(_ angle: Double) -> some View {
        Circle()
            .fill(LinearGradient(colors: [Color(white: 0.30), Color(white: 0.13)], startPoint: .top, endPoint: .bottom))
            .overlay {
                Rectangle().fill(.black.opacity(0.55)).frame(width: 4, height: 0.9).rotationEffect(.degrees(angle))
            }
            .frame(width: 5, height: 5)
            .accessibilityHidden(true)
    }
}
