import SwiftUI

/// The date menu's time step: a time typed ("9:30", "5pm"), or one of the four the Reminder card offers, a press each; then No time,
/// where there is one to take away. On the Mac the field has the keyboard at once; on an iPhone it waits for a tap, since the four are
/// under the thumb where the keyboard would be.
struct DateMenuTimeStep: View {
    let time: PickerTime?
    var spoken: AccessibilityFocusState<DateMenuRow.ID?>.Binding
    /// Nil: No time.
    let onTime: (PickerTime?) -> Void
    let back: () -> Void

    @Environment(\.pickerKeys) private var keys
    @Environment(\.pickerFocusRequest) private var focusRequest

    var body: some View {
        VStack(spacing: 0) {
            DateMenuHeader(title: "Time", spoken: spoken, back: back)
            PickerTimeField(time: time, placeholder: "Type a time", focusTrigger: focusRequest, removes: false,
                            wordsInset: EditorMetrics.iconColumn + EditorMetrics.gap, lineHeight: DateMenuMetrics.fieldLine, onCommit: onTime)
                .submitLabel(.done)
                .padding(.horizontal, DateMenuMetrics.side)
                .padding(.bottom, HITSpacing.s)
            DateMenuList(rows: DateMenuRow.times(time), spoken: spoken) { row in
                if case .clock(let at) = row.id { onTime(at) } else { onTime(nil) }
            }
        }
        .padding(.bottom, DateMenuMetrics.ends)
        // Once the field is there to take it.
        .onAppear { DispatchQueue.main.async { keys?.takeKeyboard() } }
    }
}
