import SwiftUI
#if os(macOS)
import AppKit
#endif

// What is covered is not hovered (round 44, brief 229).
//
// The Mac's window is many views to AppKit: the sidebar, the list, each of its rows and each button of the toolbar have a hosting view
// of their own, and each follows the mouse by itself, whatever is drawn over it. SwiftUI ends a hover only under what lies in the same
// hosting view, so a sidebar row stayed lit under quick add's card (George's picture).
//
// So a layer says that it is up, and a control under the mouse asks. What a layer covers stands on a `HoverGround`; the environment
// hands down the grounds a control stands on, the window's first (`HoverCovers`). A layer raises the ground of what lies under it:
//
//     content.hoverCovered(by: isPanelUp).overlay { … }   over one part of the window: quick add, the editor
//     toast.hoverCoversWhileHovered()                     something small that floats: only while the mouse is on it
//     sheet.hoverWindow()                                 a window's or a sheet's root: grounds of its own (`slateSheet` has it)

/// What the layers over some part of a window have to say about it: whether one of them is up. (Not final: a test counts who asks.)
@MainActor @Observable
class HoverGround {
    /// The layers that are up over it now, each under a name of its own.
    private(set) var covers: Set<AnyHashable> = []

    /// `id` covers this ground, or no longer does. What has not changed is not written, so nothing is drawn for it.
    func set(_ isUp: Bool, by id: AnyHashable) {
        guard covers.contains(id) != isUp else { return }
        if isUp { covers.insert(id) } else { covers.remove(id) }
        Self.changed()
    }

    /// Something else may be under the mouse now: the Mac app's pointer looks again (`PointerKeeper`). The extensions have none.
    static var changed: @MainActor () -> Void = {}

    /// Whether something else than `id` covers it.
    func isCovered(except id: AnyHashable? = nil) -> Bool { covers.contains { $0 != id } }
}

/// Where a control stands: the toolbar is not under the panels, which leave it undimmed and working (`PanelBackdrop.dimOverscan`), only
/// under what covers the whole window.
enum HoverPlace { case content, toolbar }

/// The grounds a control stands on, from its window's inward. Equal by which they are, so handing them down draws nothing; none (a
/// widget, a preview, the picker layer, which lies over everything) is never covered.
struct HoverCovers: Equatable {
    var grounds: [HoverGround] = []

    @MainActor func isCovered(in place: HoverPlace, except id: AnyHashable? = nil) -> Bool {
        let asked = place == .toolbar ? grounds.prefix(1) : grounds[...]
        return asked.contains { $0.isCovered(except: id) }
    }

    static func == (a: Self, b: Self) -> Bool { a.grounds.elementsEqual(b.grounds, by: ===) }
}

extension EnvironmentValues {
    @Entry var hoverCovers = HoverCovers()
}

extension View {
    /// Whether the mouse is on this view and nothing lies over it. Every hover in HITList goes through here and none through `onHover`
    /// (`HoverSourcesTests`). It ends as something covers the view, also under a mouse at rest, and comes back when that goes.
    func hitHover(in place: HoverPlace = .content, perform: @escaping (Bool) -> Void) -> some View {
        modifier(HitHover(place: place, perform: perform))
    }

    /// This is what lies under a layer: nothing in it is hovered while the layer `isUp`. Applied before the layer's own `overlay`, which
    /// goes on hovering.
    func hoverCovered(by isUp: Bool) -> some View {
        modifier(HoverCoveredBy(isUp: isUp))
    }

    /// The root of a window or a sheet: what covers the window it came from does not cover it, and a sheet, a question or an alert over
    /// it does. A sheet without it would never hover: its own window is covered by it.
    func hoverWindow() -> some View {
        modifier(HoverWindow())
    }

    /// Something small that floats over the window (a toast, a tip): while the mouse is on it, nothing under it is hovered. Never on what
    /// a popover shows: that is a window of its own, covers nothing, and closes under the mouse without a word (no `onHover(false)`, no
    /// `onDisappear`), so its cover would stay for good.
    func hoverCoversWhileHovered() -> some View {
        modifier(HoverCoversWhileHovered())
    }
}

private struct HitHover: ViewModifier {
    let place: HoverPlace
    /// What this very view covers its window with: it doesn't lie under itself.
    var ownID: AnyHashable? = nil
    let perform: (Bool) -> Void
    @Environment(\.hoverCovers) private var covers
    /// Whether the mouse is here, covered or not: so a mouse at rest is on it again when the cover goes.
    @State private var isInside = false
    /// How often the mouse has come: when the app was busy it may go and come back within one turn, and that is a change too.
    @State private var visits = 0

    private struct Now: Equatable { let visits: Int, isHovered: Bool }

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                isInside = inside
                if inside { visits += 1 }
                // The mouse leaving is told here and not below: a view that goes from under the mouse hears it, but is never drawn again.
                if !inside { perform(false) }
            }
            // Only a view with the mouse on it gets to ask (`&&`): a card that opens draws that one again and not every control
            // of the window.
            .onChange(of: Now(visits: visits, isHovered: isInside && !covers.isCovered(in: place, except: ownID))) { _, now in
                if isInside { perform(now.isHovered) }
            }
    }
}

private struct HoverCoveredBy: ViewModifier {
    let isUp: Bool
    @Environment(\.hoverCovers) private var covers
    @State private var ground = HoverGround()

    func body(content: Content) -> some View {
        content
            .environment(\.hoverCovers, HoverCovers(grounds: covers.grounds + [ground]))
            .onChange(of: isUp, initial: true) { _, isUp in ground.set(isUp, by: "layer") }
    }
}

private struct HoverCoversWhileHovered: ViewModifier {
    @Environment(\.hoverCovers) private var covers
    @State private var id = UUID()

    func body(content: Content) -> some View {
        let window = covers.grounds.first
        // The stack stays where what is in it goes without a word, as a tip does that was clicked away: it is only empty from then on.
        VStack(spacing: 0) { content }
            .modifier(HitHover(place: .content, ownID: id) { window?.set($0, by: id) })
            .onGeometryChange(for: Bool.self) { $0.size.height < 1 } action: { isEmpty in
                if isEmpty { window?.set(false, by: id) }
            }
            // It may go while the mouse is on it.
            .onDisappear { window?.set(false, by: id) }
    }
}

private struct HoverWindow: ViewModifier {
    @State private var ground = HoverGround()

    func body(content: Content) -> some View {
        content
            .environment(\.hoverCovers, HoverCovers(grounds: [ground]))
            #if os(macOS)
            .background(SheetWatch(ground: ground).frame(width: 0, height: 0).accessibilityHidden(true))
            #endif
    }
}

#if os(macOS)
/// Covers `ground` while a sheet stands on its window. AppKit shows SwiftUI's sheets, questions and alerts and the system's own panels
/// all the same way and says so, so this one place knows of all of them.
private struct SheetWatch: NSViewRepresentable {
    let ground: HoverGround

    func makeNSView(context: Context) -> WatchView { WatchView(ground: ground) }
    func updateNSView(_ view: WatchView, context: Context) {}
    static func dismantleNSView(_ view: WatchView, coordinator: ()) { view.stop() }

    final class WatchView: NSView {
        private let ground: HoverGround
        private var observers: [NSObjectProtocol] = []

        init(ground: HoverGround) {
            self.ground = ground
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            ground.set(!window.sheets.isEmpty, by: Self.name)
            watch(NSWindow.willBeginSheetNotification, of: window) { _ in true }
            // Another may have waited behind the one that ends.
            watch(NSWindow.didEndSheetNotification, of: window) { !$0.sheets.isEmpty }
        }

        func stop() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            ground.set(false, by: Self.name)
        }

        private static let name = "sheet"

        private func watch(_ name: Notification.Name, of window: NSWindow, isUp: @escaping @MainActor (NSWindow) -> Bool) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    guard let self, let window else { return }
                    self.ground.set(isUp(window), by: Self.name)
                }
            })
        }
    }
}
#endif
