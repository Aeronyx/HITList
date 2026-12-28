import SwiftUI

extension View {
    /// Whether the mouse is on this view. Every hover in HITList goes through here and none through `onHover` (`HoverCoverTests`): what
    /// lies under an open card, a picker or a sheet is not hovered, though the mouse is over it (round 44; George's picture of a sidebar
    /// row lit under quick add).
    func hitHover(perform: @escaping (Bool) -> Void) -> some View {
        // The contract alone: brief 229 writes it.
        onHover(perform: perform)
    }
}
