import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import HITListCore
#if os(iOS)
import UIKit
#endif

/// Settings → Extras (George, 2026-11-05: "Delight" is called "Extras"), in three small groups (brief 86): sounds and
/// haptics (the sound set, then completing a task, adding one, flipping a switch, your own sound, haptics), companions
/// (Companions, then Weather with Apple's attribution) and effects (the sync bolt, holiday touches, rare surprises, the
/// creaky hinge on a Duo). The iPhone's Extras page and the Mac page's Extras section. A sound's row opens a compact list
/// of sounds, each with a ▶ that plays it without choosing it.
struct DelightSettingsSection: View {
    @AppStorage(CompletionFeedback.hapticsKey, store: AppGroup.defaults) private var haptics = true
    @AppStorage(Preferences.holidayTouches, store: AppGroup.defaults) private var holidayTouches = true
    @AppStorage(Preferences.rareSurprises, store: AppGroup.defaults) private var rareSurprises = true
    @AppStorage(Preferences.companions, store: AppGroup.defaults) private var companions = true
    @AppStorage(AddSound.key, store: AppGroup.defaults) private var addSound = AddSound.fallback
    @AppStorage(FlipSound.key, store: AppGroup.defaults) private var flipSoundOn = true
    @AppStorage(FlipSound.Choice.key, store: AppGroup.defaults) private var flipSound = FlipSound.Choice.fallback
    @State private var sound: CompletionSound
    @State private var customName: String?
    @State private var isImporting = false
    @State private var importError: String?
    /// Each list opens by itself: one closing as the other opened would move the row just tapped.
    @State private var showingSounds = false
    @State private var showingAddSounds = false
    @State private var showingFlipSounds = false
    @State private var preview = SoundPreview()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let audioTypes: [UTType] =
        [UTType("com.apple.coreaudio-format"), .wav, .aiff, .mpeg4Audio, .mp3].compactMap { $0 }

    init() {
        let selected = CompletionSound.selected(in: AppGroup.defaults)
        let name = CustomSoundStore().displayName
        // A custom file deleted behind the app's back plays the default, so show that (without saving it).
        _sound = State(initialValue: selected == .custom && name == nil ? CompletionSound.fallback : selected)
        _customName = State(initialValue: name)
    }

    private var choices: [CompletionSound] {
        CompletionSound.builtIns + (customName == nil ? [] : [.custom]) + [.none]
    }

    var body: some View {
        HITGroup(Self.soundsTitle, footer: Self.soundsFooter) {
            SoundSetRow(completing: $sound, adding: $addSound, preview: preview)
            HITMenuRow(Self.completingTitle, systemImage: "checkmark.circle", value: sound.displayName,
                       accessory: .expand(isExpanded: showingSounds)) {
                withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { showingSounds.toggle() }
            }
            .accessibilityIdentifier("settings-completionSound")
            if showingSounds {
                ForEach(choices) { choice in
                    soundRow(choice == .custom ? (customName ?? choice.displayName) : choice.displayName,
                             isSelected: choice == sound, plays: choice != .none ? { fileURL(choice) } : nil) { sound = choice }
                }
            }
            HITMenuRow(Self.addingTitle, systemImage: "plus.circle", value: addSound.displayName,
                       accessory: .expand(isExpanded: showingAddSounds)) {
                withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { showingAddSounds.toggle() }
            }
            .accessibilityIdentifier("settings-addSound")
            if showingAddSounds {
                ForEach(AddSound.allCases) { choice in
                    soundRow(choice.displayName, isSelected: choice == addSound,
                             plays: choice != .none ? { choice.bundleURL } : nil) { addSound = choice }
                }
            }
            HITMenuRow(Self.flippingTitle, systemImage: "switch.2", value: flipSoundOn ? flipSound.displayName : Self.noSound,
                       accessory: .expand(isExpanded: showingFlipSounds)) {
                withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { showingFlipSounds.toggle() }
            }
            .accessibilityIdentifier("settings-flipSound")
            if showingFlipSounds {
                ForEach(FlipSound.Choice.allCases) { choice in
                    soundRow(choice.displayName, isSelected: flipSoundOn && choice == flipSound, plays: { choice.bundleURL }) {
                        flipSound = choice
                        flipSoundOn = true
                    }
                }
                // The same switch as the board's own "Flip sound off", which leaves the choice as it is.
                soundRow(Self.noSound, isSelected: !flipSoundOn, plays: nil) { flipSoundOn = false }
            }
            if let customName {
                // `trailing:` by name: without it the button was taken for what the row does, and never shown.
                HITMenuRow(customName, systemImage: "waveform", trailing: {
                    Button("Remove", role: .destructive, action: removeCustom)
                        .buttonStyle(HITButtonStyle(.destructive, size: .small))
                })
            }
            HITMenuRow("Choose your own sound…", subtitle: "For completing a task", systemImage: "folder",
                       accessory: .none) { isImporting = true }
            Toggle(isOn: $haptics) { HITMenuRowLabel("Haptics", systemImage: "hand.tap") }
                .toggleStyle(.hit)
                .hitRowPadding()
        }
        .onChange(of: sound) { _, new in CompletionSound.select(new, in: AppGroup.defaults) }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: Self.audioTypes) { result in
            switch result {
            case .success(let url): importCustom(from: url)
            case .failure(let error): importError = error.localizedDescription
            }
        }
        .alert("Couldn't Use That Sound", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }

        HITGroup(Self.companionsTitle, footer: Self.companionsFooter) {
            Toggle(isOn: $companions) {
                // "Show companions": the group's header already says Companions.
                HITMenuRowLabel("Show companions", subtitle: Self.companionsSubtitle, systemImage: "pawprint")
            }
            .toggleStyle(.hit)
            .hitRowPadding()
            .accessibilityIdentifier("companionsToggle")
            WeatherSettingsRows(companionsOn: companions)
        }

        HITGroup(Self.effectsTitle, footer: Self.effectsFooter) {
            BoltStyleRow()
            holidayTouchesRow
            Toggle(isOn: $rareSurprises) {
                HITMenuRowLabel("Rare surprises", subtitle: Self.rareSurprisesSubtitle, systemImage: "moon.stars")
            }
            .toggleStyle(.hit)
            .hitRowPadding()
            HingeCreakSettingsRow()
        }
    }

    static let soundsTitle = "Sounds and haptics"
    static let completingTitle = "Completing a task"
    static let addingTitle = "Adding a task"
    static let flippingTitle = "Flipping a switch"
    static let noSound = AddSound.none.displayName
    static let companionsTitle = "Companions"
    static let effectsTitle = "Effects"

    #if os(iOS)
    static let soundsFooter = "Your own sound can be up to 2 seconds long. Sounds follow the silent switch and never pause your music."
    static let companionsSubtitle = "One for each theme, by the +"
    #else
    static let soundsFooter = "Your own sound can be up to 2 seconds long. Haptics play on a Force Touch trackpad."
    static let companionsSubtitle = "One for each theme, on the search field"
    #endif
    static let companionsFooter = "Mostly it sits still, and it sleeps at night. Reduce Motion keeps it still."
    static let holidaySubtitle = "Snow, fireworks, hearts and more"
    static let rareSurprisesSubtitle = "Once in a long while, someone drops by"
    static let effectsFooter = "Reduce Motion turns off holiday touches and rare surprises."

    /// Holiday touches, with today's holiday (if any) as its icon and subtitle, so the row shows what it does.
    private var holidayTouchesRow: some View {
        let today = HolidayDelight.holiday(at: .now)
        return Toggle(isOn: $holidayTouches) {
            HITMenuRowLabel("Holiday touches",
                            subtitle: today.map { "On now: \($0.displayName)" } ?? Self.holidaySubtitle,
                            systemImage: today.map(HolidayAccent.symbol(for:)) ?? "sparkles",
                            iconTint: today.map(HolidayAccent.tint(for:)) ?? Theme.secondaryText)
        }
        .toggleStyle(.hit)
        .hitRowPadding()
    }

    private func fileURL(_ sound: CompletionSound) -> URL? {
        sound == .custom ? CustomSoundStore().fileURL : sound.bundleURL
    }

    /// One sound in an open list: tap to choose it (checkmark), ▶ to hear it (`plays`; nil: nothing to hear).
    private func soundRow(_ name: String, isSelected: Bool, plays file: (() -> URL?)?,
                          choose: @escaping () -> Void) -> some View {
        HStack(spacing: HITSpacing.m) {
            Button(action: choose) {
                HStack(spacing: HITSpacing.m) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 22)
                        .opacity(isSelected ? 1 : 0)
                    Text(name)
                        .font(HITType.body)
                        .foregroundStyle(isSelected ? HITColor.text : Theme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            if let file {
                Button { preview.play(file()) } label: { Image(systemName: "play.fill") }
                    .buttonStyle(HITIconButtonStyle(font: .system(size: 12)))
                    .accessibilityLabel("Play \(name)")
            }
        }
        .padding(.leading, HITSpacing.l)
        .padding(.trailing, HITSpacing.m)
        .frame(minHeight: HITRowMetrics.minHeight - 4)
        .background(Theme.background.opacity(0.35))
    }

    private func importCustom(from url: URL) {
        // The picked file is outside the sandbox (security-scoped on macOS, a Files provider on iOS).
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let store = CustomSoundStore()
        do {
            try store.importSound(from: url)
            customName = store.displayName
            sound = .custom
            // Same selection as before when replacing one custom file with another: save it anyway.
            CompletionSound.select(.custom, in: AppGroup.defaults)
            CompletionFeedback.shared.previewSound()
        } catch {
            importError = error.localizedDescription
        }
    }

    private func removeCustom() {
        CustomSoundStore().remove()
        customName = nil
        if sound == .custom { sound = CompletionSound.fallback }
    }
}

/// Extras → Weather (brief 80), under Companions: the companion dresses for the weather where the person is. Rows
/// for the Extras `HITGroup` (direct children, so the group draws its hairlines between them).
///
/// - Off: the toggle alone. Switching it on asks for location while in use, approximate (the system's prompt, once).
/// - Refused or restricted: the toggle stays off, its subtitle says so, and a row opens the system's settings, as
///   Calendar events does.
/// - On, but the device holds no answer about the location (round 44): the subtitle says so and "Allow location…"
///   asks. If the system's question does not come, the way to its settings shows as well.
/// - On: Apple's attribution under it (the Apple Weather mark and the link to its data sources), small and quiet.
/// - Companions off: the toggle is disabled (and the service makes no call).
private struct WeatherSettingsRows: View {
    let companionsOn: Bool
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var weather: CompanionWeather { CompanionWeather.shared }
    /// The switch as drawn: flips at once, then back if location is refused.
    @State private var isOn = CompanionWeather.shared.isOn
    /// Where the weather stands, as drawn: it changes when an answer comes, and the rows it brings or takes away move.
    @State private var standing = CompanionWeather.shared.standing
    /// "Allow location…" was pressed and `patience` later there is still no answer.
    @State private var isKeptWaiting = false

    /// Longer than the system takes to bring its question up.
    private static let patience: Duration = .seconds(4)

    var body: some View {
        // One child of the group with its attribution, so no hairline cuts the credit from the switch.
        VStack(spacing: 0) {
            Toggle(isOn: Binding(get: { isOn }, set: { switchTo($0) })) {
                HITMenuRowLabel("Weather", subtitle: WeatherSettingsText.subtitle(for: standing), systemImage: "cloud.sun.rain")
            }
            .toggleStyle(.hit)
            .hitRowPadding()
            .disabled(!companionsOn)
            .opacity(companionsOn ? 1 : HITButtonStyle.Appearance.disabledOpacity)
            .accessibilityIdentifier("settings-weather")
            if standing.isAllowed {
                WeatherAttributionRow(credit: weather.credit ?? .fallback)
                    .padding(.top, -HITSpacing.s)
                    .task { await weather.loadCredit() }
            }
        }
        .onAppear {
            weather.refreshAccess()
            isOn = weather.isOn
            standing = weather.standing
        }
        .onChange(of: weather.standing) { _, new in
            withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { standing = new }
        }
        .onChange(of: scenePhase) { _, phase in
            // Back from the system's settings: the permission may have changed.
            if phase == .active {
                weather.refreshAccess()
                isOn = weather.isOn
            }
        }
        .onChange(of: companionsOn) { _, _ in
            Task { await weather.companionsChanged() }
        }
        if standing == .noAnswer {
            HITMenuRow(WeatherSettingsText.allow, systemImage: "location", accessory: .none, action: allow)
                .accessibilityIdentifier("settings-weather-allow")
        }
        if standing == .refused || standing == .restricted || (standing == .noAnswer && isKeptWaiting) {
            HITMenuRow("Open system settings", subtitle: WeatherSettingsText.settingsPath, systemImage: "gearshape",
                       accessory: .chevron) {
                openSystemSettings()
            }
            .accessibilityIdentifier("settings-weather-open-settings")
        }
    }

    private func switchTo(_ on: Bool) {
        isOn = on
        Task {
            let result = await weather.setOn(on)
            withAnimation(HITMotion.emphasis(reduceMotion: reduceMotion)) { isOn = result }
        }
    }

    private func allow() {
        Task {
            await weather.allowLocation()
            withAnimation(HITMotion.emphasis(reduceMotion: reduceMotion)) { isOn = weather.isOn }
        }
        Task {
            try? await Task.sleep(for: Self.patience)
            withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { isKeptWaiting = true }
        }
    }

    private func openSystemSettings() {
        #if os(iOS)
        // The app's own page in Settings, where its Location permission is.
        let url = URL(string: UIApplication.openSettingsURLString)
        #else
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")
        #endif
        if let url { openURL(url) }
    }
}

/// Apple's attribution for the weather (WeatherKit requires it wherever its data is used): the Apple Weather mark
/// and a link to the data sources, in the footer's small secondary type. The mark is Apple's own image for a dark
/// background, loaded from Apple while Weather is on; until it arrives (or if it never does) the service's name.
private struct WeatherAttributionRow: View {
    let credit: WeatherCredit
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: HITSpacing.s) {
            mark
            Text("·")
                .font(HITType.caption)
                .foregroundStyle(Theme.secondaryText)
            Button("Data sources") { openURL(credit.legalURL) }
                .buttonStyle(.plain)
                .font(HITType.caption)
                .foregroundStyle(Theme.secondaryText)
                .underline()
                .accessibilityIdentifier("settings-weather-sources")
            Spacer(minLength: 0)
        }
        // Lined up with the row titles above it.
        .padding(.leading, HITSpacing.l + HITRowMetrics.titleInset)
        .padding(.trailing, HITSpacing.l)
        .padding(.vertical, HITSpacing.s)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings-weather-attribution")
    }

    @ViewBuilder private var mark: some View {
        if let url = credit.markURL {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                } else {
                    name
                }
            }
            .frame(height: 12)
            .accessibilityLabel(credit.serviceName)
        } else {
            name
        }
    }

    /// " Weather" in the system font, the only one that draws Apple's logo.
    private var name: some View {
        Text(credit.serviceName)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.secondaryText)
            .fixedSize()
    }
}

/// Extras → Sync bolt (brief 68): what the toolbar's bolt plays when you're good to go, Strike or Slam
/// (`BoltStyle`), in the design system's segmented picker. Its icon is the bolt itself and plays the style you pick
/// (and again when tapped), so the choice can be seen without waiting for a sync; the toolbar's bolt still plays only
/// when `BoltStrikeGate` says. Under Reduce Motion both are the blink.
private struct BoltStyleRow: View {
    @AppStorage(BoltStyle.key, store: AppGroup.defaults) private var style: BoltStyle = .fallback
    @State private var player = BoltPlayer()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Strike · Slam: 136 pt at the default size, wider with the text (brief 107: at XL on a phone "Strike" read
    /// "Stri…"; the segments share the width equally); the words beside it wrap instead.
    @ScaledMetric(relativeTo: .body) private var controlWidth: CGFloat = 136

    var body: some View {
        HStack(spacing: HITSpacing.m) {
            Button(action: play) {
                BoltPreviewGlyph(player: player)
                    .frame(width: 22)
                    // 44 pt square inside its own row, the glyph where it was (brief 94: a 22 x 17 pt target).
                    .hitOutset(horizontal: 11, vertical: 13)
            }
            .buttonStyle(.plain)
            .hitOutsetLayout(horizontal: 11, vertical: 13)
            .accessibilityLabel("Play the sync bolt")
            HITMenuRowLabel("Sync bolt", subtitle: "Plays when everything is in iCloud")
                .foregroundStyle(HITColor.text)
            Spacer(minLength: HITSpacing.s)
            HITSegmented(selection: $style, segments: BoltStyle.allCases.map { HITSegment($0, $0.title) })
                .frame(width: controlWidth)
                .accessibilityIdentifier("boltStyle")
        }
        .hitRowPadding()
        .onChange(of: style) { _, _ in play() }
    }

    private func play() {
        guard let motion = style.motion(for: reduceMotion ? .blink : .strike) else { return }
        player.play(motion)
    }
}

/// Plays any sound once for the ▶ buttons, whichever is chosen, or several one after another. Uses the same ambient audio
/// category as `CompletionSoundPlayer`, so it follows the silent switch and mixes with music, and as there on a queue of its own: no button
/// waits for headphones to wake (round 46).
@MainActor
final class SoundPreview {
    private final class Voice: @unchecked Sendable {
        private let queue = DispatchQueue(label: "com.trammells.hitlist.sound-preview", qos: .userInitiated)
        private var player: AVAudioPlayer?

        /// Back once it has begun, with how long it lasts.
        func play(_ url: URL) async -> TimeInterval {
            await withCheckedContinuation { done in
                queue.async { [self] in
                    #if os(iOS)
                    try? AVAudioSession.sharedInstance().setCategory(.ambient)
                    #endif
                    player?.stop()
                    player = try? AVAudioPlayer(contentsOf: url)
                    player?.volume = CompletionSoundPlayer.volume
                    player?.play()
                    done.resume(returning: player?.duration ?? 0)
                }
            }
        }
    }

    private let voice = Voice()
    private var playing: Task<Void, Never>?

    func play(_ url: URL?) { play(oneAfterAnother: [url].compactMap { $0 }) }

    /// Each once the one before it is over and a breath has passed.
    func play(oneAfterAnother urls: [URL]) {
        playing?.cancel()
        playing = Task { [voice] in
            for (index, url) in urls.enumerated() where !Task.isCancelled {
                let lasts = await voice.play(url)
                if index < urls.count - 1 { try? await Task.sleep(for: .seconds(lasts + 0.25)) }
            }
        }
    }
}
