#if os(macOS)
import Foundation

/// Watches the bundle this process was started from (brief 186, item 2): the bundle's folder, its Contents, its
/// Info.plist and its executable's folder, through the kernel's file events (`DispatchSource`), so a newer build put on
/// disk is seen when it lands, with no polling and nothing armed in between. The sandbox lets an app open its own
/// bundle for events (`AppUpdateTests.testTheWatchSeesTheBundleChange`).
///
/// An installer swaps the whole bundle and an Xcode build renames new files over the old: either way the files watched
/// may be gone after an event, so every event re-arms on whatever is at the paths now (on the next turn of the main
/// queue, once for a burst of events) before it tells.
@MainActor
final class BundleWatch {
    private let paths: [URL]
    private let changed: @MainActor () -> Void
    private var sources: [DispatchSourceFileSystemObject] = []
    private var pending = false

    /// How many paths are being watched now (tests).
    var armedCount: Int { sources.count }

    init(bundleURL: URL, changed: @escaping @MainActor () -> Void) {
        let contents = bundleURL.appending(path: "Contents")
        paths = [bundleURL, contents, contents.appending(path: "Info.plist"), contents.appending(path: "MacOS")]
        self.changed = changed
    }

    deinit {
        sources.forEach { $0.cancel() }
    }

    func arm() {
        cancel()
        for url in paths {
            let descriptor = open(url.path, O_EVTONLY)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: [.write, .delete, .rename, .extend, .attrib, .link, .revoke], queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.fired() }
            }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            sources.append(source)
        }
    }

    func cancel() {
        sources.forEach { $0.cancel() }
        sources.removeAll()
    }

    private func fired() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pending = false
                self.arm()
                self.changed()
            }
        }
    }
}
#endif
