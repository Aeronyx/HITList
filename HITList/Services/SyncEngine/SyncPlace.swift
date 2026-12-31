import Foundation
import Network
import HITListCore
#if os(macOS)
import AppKit
#endif

/// What stands round the engine's syncs as the app last saw it (round 45, brief 240): whether the system has a path and
/// over what, and whether anybody can see the app. Written on the main actor (`CloudSyncMonitor`), read by the road to
/// iCloud on its own (`PatientTransport`) and by the pump.
final class SyncPlace: @unchecked Sendable {
    static let shared = SyncPlace()

    private let lock = NSLock()
    private var value: SyncSurroundings
    private var tunnel = false

    init(_ value: SyncSurroundings = SyncSurroundings(isReachable: true, path: "not known yet", isInFront: false)) { self.value = value }

    var now: SyncSurroundings { lock.withLock { value } }
    /// The path runs through a VPN's interface, or another tunnel's.
    var hasTunnel: Bool { lock.withLock { tunnel } }

    func path(isReachable: Bool, _ path: String, hasTunnel: Bool) {
        lock.withLock {
            value.isReachable = isReachable
            value.path = path
            tunnel = hasTunnel
        }
    }

    func inFront(_ isInFront: Bool) { lock.withLock { value.isInFront = isInFront } }

    #if os(macOS)
    /// A Mac's window beside the one being worked in is in plain sight: its words are read, so its waits are the short ones.
    @MainActor static var isSeen: Bool {
        NSApplication.shared.isActive || NSApplication.shared.occlusionState.contains(.visible)
    }
    #endif

    /// "wifi+other", "cellular", "none": what a path runs over, for the log.
    static func kind(of path: NWPath) -> String {
        guard path.status == .satisfied else { return "none" }
        let types: [(NWInterface.InterfaceType, String)] = [(.wifi, "wifi"), (.wiredEthernet, "wired"), (.cellular, "cellular"),
                                                            (.loopback, "loopback"), (.other, "other")]
        let via = types.filter { path.usesInterfaceType($0.0) }.map(\.1)
        return via.isEmpty ? "unknown" : via.joined(separator: "+")
    }

    /// Whether a path runs through a tunnel. The system's own word for a VPN's interface is "other", and the interface's name
    /// says that it is one (`utun`, `ipsec`, `ppp`): both, or nothing is claimed.
    static func isTunnel(usesOther: Bool, interfaces: [(name: String, isOther: Bool)]) -> Bool {
        usesOther && interfaces.contains { one in one.isOther && ["utun", "ipsec", "ppp", "tun", "tap"].contains { one.name.hasPrefix($0) } }
    }

    static func isTunnel(_ path: NWPath) -> Bool {
        path.status == .satisfied
            && isTunnel(usesOther: path.usesInterfaceType(.other), interfaces: path.availableInterfaces.map { ($0.name, $0.type == .other) })
    }
}
