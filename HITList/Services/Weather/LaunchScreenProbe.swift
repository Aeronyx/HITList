import Foundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// What is on screen, for the location question at the first launch (brief 83): whether the app is in front and
/// whether anything covers its first screen. Reads UIKit and AppKit only; changes nothing.
@MainActor
enum LaunchScreenProbe {
    /// The app is the active one, with a window showing.
    static func isInFront() -> Bool {
        #if os(iOS)
        guard UIApplication.shared.applicationState == .active else { return false }
        return activeScene() != nil
        #else
        return NSApp.isActive && (NSApp.keyWindow ?? NSApp.mainWindow)?.isVisible == true
        #endif
    }

    /// Nothing over the screen: no sheet, popover (a tip's included), alert, What's New card, keyboard (the iPhone's
    /// quick-add card rides it), or Mac sheet, modal, child window, inline card that holds typing (`OpenInlineCards`)
    /// or field being typed in (the Mac's quick-add card and add rows: brief 209).
    static func isScreenClear() -> Bool {
        clear(surface: isSurfaceClear(), askingForNotifications: NotificationScheduler.isAskingForPermission,
              cardOpen: PopoutController.isAnyCardOpen || NoticeDesk.shared.card != nil)
    }

    /// Brief 209, review 4 and 8: the screen is clear only when nothing covers it, the system's notification question
    /// is not on its way (on the Mac the app stays in front under it), and no quick-add or task card is open in any
    /// window (on the Mac one can stay open with the focus elsewhere).
    nonisolated static func clear(surface: Bool, askingForNotifications: Bool, cardOpen: Bool) -> Bool {
        surface && !askingForNotifications && !cardOpen
    }

    private static func isSurfaceClear() -> Bool {
        #if os(iOS)
        guard let scene = activeScene() else { return false }
        for window in scene.windows where !window.isHidden {
            if window.rootViewController?.presentedViewController != nil { return false }
        }
        if KeyboardObserver.shared.height > 0 { return false }
        return true
        #else
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return false }
        if OpenInlineCards.isAnyOpen { return false }
        if NSApp.modalWindow != nil || window.attachedSheet != nil { return false }
        if let children = window.childWindows, children.contains(where: \.isVisible) { return false }
        if window.firstResponder is NSText { return false }
        return true
        #endif
    }

    /// `-askLocationAtLaunch dryrun` (Debug): an alert of the app's own, titled `dryRunTitle`, where the system's
    /// location question would have shown. Never a system dialog, so a UI test or the supervisor on the Mac can see
    /// the moment.
    static func showDryRunAlert() {
        #if DEBUG
        #if os(iOS)
        guard let scene = activeScene(),
              var top = (scene.windows.first { $0.isKeyWindow } ?? scene.windows.first)?.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        let alert = UIAlertController(title: dryRunTitle, message: dryRunMessage, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        top.present(alert, animated: true)
        #else
        let alert = NSAlert()
        alert.messageText = dryRunTitle
        alert.informativeText = dryRunMessage
        alert.addButton(withTitle: "OK")
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
        #endif
        #endif
    }

    static let dryRunTitle = "Location question (dry run)"
    static let dryRunMessage = "HITList would ask for your approximate location now. Nothing was asked."

    #if os(iOS)
    private static func activeScene() -> UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
    }
    #endif
}
