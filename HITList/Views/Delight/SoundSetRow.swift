import SwiftUI

/// Extras → Sound set (brief 245), above the sounds it chooses: HITList's own or the ones of 1.0.3 (`SoundSet`), in the
/// design system's segmented picker. Picking one plays its two sounds, a task added and then completed, and so does its ▶.
/// Neither is lit while the two sounds are from different sets: the rows below say which they are.
struct SoundSetRow: View {
    @Binding var completing: CompletionSound
    @Binding var adding: AddSound
    let preview: SoundPreview
    /// HITList · Classic: 156 pt at the default size, wider with the text, as `BoltStyleRow`'s.
    @ScaledMetric(relativeTo: .body) private var controlWidth: CGFloat = 156

    static let title = "Sound set"

    var body: some View {
        HStack(spacing: HITSpacing.m) {
            Button { play(completing, adding) } label: {
                Image(systemName: "play.circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: HITRowMetrics.iconColumn, height: HITRowMetrics.iconHeight)
                    .hitOutset(horizontal: 11, vertical: 8)
            }
            .buttonStyle(.plain)
            .hitOutsetLayout(horizontal: 11, vertical: 8)
            .accessibilityLabel("Play the sound set")
            HITMenuRowLabel(Self.title)
                .foregroundStyle(HITColor.text)
            Spacer(minLength: HITSpacing.s)
            HITSegmented(selection: Binding(get: { SoundSet.of(completing: completing, adding: adding) }, set: { pick($0) }),
                         segments: SoundSet.allCases.map { HITSegment(Optional($0), $0.displayName) })
                .frame(width: controlWidth)
                .accessibilityIdentifier("settings-soundSet")
        }
        .hitRowPadding()
    }

    private func pick(_ set: SoundSet?) {
        guard let set else { return }
        completing = set.completing
        adding = set.adding
        play(set.completing, set.adding)
    }

    private func play(_ completing: CompletionSound, _ adding: AddSound) {
        let completed = completing == .custom ? CustomSoundStore().fileURL : completing.bundleURL
        preview.play(oneAfterAnother: [adding.bundleURL, completed].compactMap { $0 })
    }
}
