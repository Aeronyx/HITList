#if os(iOS)
import SwiftUI

/// A picker card as a sheet from the bottom of an iPhone, under the thumb (brief 242; George: "simply changing the task to 'Tomorrow'
/// requires the user to reach up and press a tiny button"). It is as tall as the card says it is (`PickerCardHeightKey`), so it grows as
/// the date menu goes from its choices to the calendar; a card taller than the screen scrolls inside.
struct PickerSheet<Card: View>: View {
    /// Quick add: the sheet comes as the keyboard goes, and the card above stands on whichever is there (`KeyboardObserver.top`).
    let takesTheKeyboardsPlace: Bool
    let card: () -> Card

    @State private var height = PickerSheetMetrics.usual

    var body: some View {
        ScrollView(.vertical) {
            card()
                .environment(\.pickerIsSheet, true)
                .frame(maxWidth: .infinity)
        }
        .contentMargins(.top, PickerSheetMetrics.grabber, for: .scrollContent)
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .onPreferenceChange(PickerCardHeightKey.self) { card in
            if let card { height = (card + PickerSheetMetrics.grabber).rounded(.up) }
        }
        .onGeometryChange(for: CGFloat.self) { UIScreen.main.bounds.height - $0.frame(in: .global).minY } action: { reach in
            if takesTheKeyboardsPlace { KeyboardObserver.shared.sheetReaches(reach) }
        }
        .onAppear {
            // Now, as the sheet starts up, and not when it was asked for: let go then, the keyboard was down before anything came after it.
            UIApplication.letKeyboardGo()
            PickerSheetMetrics.open += 1
        }
        .onDisappear { PickerSheetMetrics.open -= 1 }
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.surface)
        .presentationCompactAdaptation(.sheet)
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        .font(HITType.body)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pickerCard")
    }
}

enum PickerSheetMetrics {
    /// The system's grabber and the air under it.
    static let grabber: CGFloat = 16
    /// The menu of a task with no date, until it has said how tall it is.
    static let usual: CGFloat = 434

    /// How many are up. A time typed in one brings the keyboard for it, not for the editor under it (`PopoutHost.EditorSheet`).
    @MainActor static var open = 0
}
#endif
