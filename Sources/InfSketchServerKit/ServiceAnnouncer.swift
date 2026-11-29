import Foundation
#if canImport(dnssd)
import dnssd
#endif

/// Announces this server on the local network as `_infsketch._tcp` with its server id in the TXT
/// record (`serverId=<id>`), so an app that cannot reach it at the address it knows — a new DHCP
/// lease after a standby, a laptop on another network — can find THE server it was talking to
/// and ask its user whether to connect there (the app's `ServerFinder`; it never switches by
/// itself, since any device could announce an id).
///
/// macOS only, through the system's own mDNSResponder (`DNSServiceRegister`). Linux would need
/// Avahi and Windows Apple's Bonjour service, neither of which a host has by default; there
/// nothing is announced and an address is typed or scanned as before. The registration lasts as
/// long as the process: the reference is kept, and the system withdraws it when the process ends.
public final class ServiceAnnouncer: @unchecked Sendable {
    public static let serviceType = "_infsketch._tcp"

    #if canImport(dnssd)
    private var ref: DNSServiceRef?
    #endif

    public init() {}

    public static var isSupported: Bool {
        #if canImport(dnssd)
        return true
        #else
        return false
        #endif
    }

    /// The TXT record: one length-prefixed `key=value` entry.
    static func txtRecord(serverId: String) -> Data {
        let entry = Data("serverId=\(serverId)".utf8.prefix(255))
        var out = Data([UInt8(entry.count)])
        out.append(entry)
        return out
    }

    /// Announces `port`; false when this platform cannot, or the system refused.
    @discardableResult
    public func announce(port: UInt16, serverId: String, name: String) -> Bool {
        #if canImport(dnssd)
        guard ref == nil else { return true }
        let txt = Self.txtRecord(serverId: serverId)
        // A callback is REQUIRED: without one the call answers kDNSServiceErr_Invalid (measured).
        let reply: DNSServiceRegisterReply = { _, _, error, _, _, _, _ in
            if error != 0 { ServerLog.verbose("[bonjour] the announcement was refused (\(error))") }
        }
        var newRef: DNSServiceRef?
        let error = txt.withUnsafeBytes { bytes in
            DNSServiceRegister(&newRef, 0, 0, name, Self.serviceType, nil, nil, port.bigEndian,
                               UInt16(txt.count), bytes.baseAddress, reply, nil)
        }
        guard error == 0, let newRef else {
            ServerLog.verbose("[bonjour] could not announce this server (\(error))")
            return false
        }
        ref = newRef
        // The one reply (registered, or a name conflict renamed): read off the socket on a thread
        // of its own so nothing here waits for it.
        Thread.detachNewThread { _ = DNSServiceProcessResult(newRef) }
        ServerLog.verbose("[bonjour] announced as \"\(name)\" (\(Self.serviceType), port \(port))")
        return true
        #else
        return false
        #endif
    }
}
