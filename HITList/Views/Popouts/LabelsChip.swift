import SwiftUI
import HITListCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// A task's labels as quick add and the editor show them: one chip for all of them, and one of its own for the label that hides the task
/// from Claude (`HiddenFromClaude`).
///
/// The first chip is always the same one, whichever labels it shows: the labels card hangs from it, and stays open while they change.
@MainActor
struct LabelChips: Equatable {
    /// What the first chip shows; empty: "Labels".
    var first: [String]
    var firstHides: Bool
    /// The hiding ones, where the first chip has others to show.
    var second: [String]

    init(_ names: [String]) {
        let hiding = names.filter(HiddenFromClaude.shared.hides), others = names.filter { !hiding.contains($0) }
        firstHides = others.isEmpty && !hiding.isEmpty
        first = firstHides ? hiding : others
        second = firstHides ? [] : hiding
    }
}

struct LabelsChip: View {
    let names: [String]
    let hides: Bool
    let action: () -> Void

    var body: some View {
        let words = names.map { "@" + $0 }.joined(separator: " ")
        let chip = HITChip(names.isEmpty ? "Labels" : hides ? "\(words) · \(HiddenFromClaude.words)" : words, systemImage: hides ? HiddenFromClaude.symbol : "tag",
                           tint: names.isEmpty ? Theme.secondaryText : hides ? HiddenFromClaude.tint : PopoutTint.label,
                           isSelected: !names.isEmpty, size: .compact, speech: ChipSpeech.labels(names, hides: hides), action: action)
        if hides { chip.help("Claude can’t see this task") } else { chip }
    }
}

/// The small lock beside something that has no room for a chip: a row of the labels card (`says`: with its words), a pasted task.
struct HiddenFromClaudeMark: View {
    var says = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: HiddenFromClaude.symbol).font(.system(size: 10, weight: .semibold))
            if says { Text(HiddenFromClaude.words).font(HITType.caption).lineLimit(1) }
        }
        .foregroundStyle(HiddenFromClaude.tint)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HiddenFromClaude.words)
        .help(HiddenFromClaude.words)
    }
}

extension HiddenFromClaude {
    #if os(iOS)
    typealias PlatformImage = UIImage
    #else
    typealias PlatformImage = NSImage
    #endif

    /// The lock a text view draws in the place of the label's "@" (`HighlightLayoutManager`), `size` points large, in its color.
    nonisolated static func lock(size: CGFloat) -> PlatformImage? {
        if let made = locks.object(forKey: size as NSNumber) { return made }
        #if os(iOS)
        let image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .bold))?
            .withTintColor(UIColor(tint), renderingMode: .alwaysOriginal)
        #else
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .bold).applying(.init(paletteColors: [NSColor(tint)])))
        #endif
        if let image { locks.setObject(image, forKey: size as NSNumber) }
        return image
    }

    private nonisolated(unsafe) static let locks = NSCache<NSNumber, PlatformImage>()
}
