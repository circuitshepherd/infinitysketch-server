import Foundation
import InfSketchWire
import Crypto

/// Bridges MCP tools that `await` bytes solicited live from a connected
/// InfinitySketch device — `create_doc` (Task 3) and the agent
/// stroke-authoring tool (Task 4, `requestStrokeOp`) — to the WS layer
/// (which sends a `*Request` message down to a connected device and later
/// routes back its `*Reply`).
///
/// One broker per server process. `WSAdapter` registers/unregisters a
/// connection's send closure + capability set + `deviceId` at hello/close; MCP tool
/// handlers call `requestCreation` / `requestStrokeOp`; `WSAdapter` routes an
/// inbound `createDocReply` / `strokeOpReply` to `handleReply` (kind-agnostic
/// — it resolves purely by `requestId`).
///
/// M2c-1 adds a second addressing mode alongside "any device with capability X":
/// `requestProvideContent` targets ONE named `deviceId`, because only a device that
/// actually holds a document can hand over its content. All holders are equal — the
/// caller picks one and falls back to the next if it fails.
///
/// Every completion path — a reply, a timeout, or the owning connection
/// closing — removes the pending entry, releases the per-docId "request in
/// progress" guard (shared across both request kinds: a pending create for
/// docId "D" blocks a stroke op on "D" and vice versa), and cancels the
/// timeout `Task`. This is centralized in `completePending(_:)` on purpose:
/// the NotificationDebouncer review found this exact class of leak (an entry
/// *reset* instead of *deleted*), so every exit here goes through one
/// deletion path rather than duplicating cleanup at each call site.
public actor DeviceCommandBroker {
    public enum DeviceCommandError: Error, Equatable {
        case noDeviceAvailable
        case requestInFlight
        case deviceTimeout
        /// The device's connection closed while the request was outstanding. Distinct from
        /// `deviceTimeout` because the causes and the cures differ: a device that went away is
        /// not slow, and a socket the device dropped (an oversized frame, the app backgrounded)
        /// used to be reported as a timeout that nobody could explain.
        case deviceDisconnected
        /// A live-state op (the user's selection) and no capable connected device has the
        /// document open. Distinct from `noDeviceAvailable`: a device is there, the document is
        /// not open on it, and sending the op to it anyway could only answer "nothing selected".
        case documentNotOpen
        /// Devices ARE connected and none of them offers what the request needs — in practice an
        /// app older than this server (a capability is how a newer tool or argument reaches the
        /// surface with no wire-version bump). Distinct from `noDeviceAvailable` because the cure
        /// differs: connecting a device will not help, updating one will. `needs` is every part
        /// of the joined capability, `missing` the parts no connected device offers (empty when
        /// each part is offered somewhere but no single device offers them all).
        case capabilityMissing(needs: [String], missing: [String], devices: Int)
        case deviceFailed(String)
    }

    /// Which devices a request may go to, relative to the ones that have its document OPEN.
    ///
    /// The broker used to pick by capability alone — the device that most recently spoke — so
    /// with an iPad holding a selection and a Mac connected later, `transform_selection` went to
    /// the Mac and failed `noSelectionActive`, an omitted colour came from the Mac's pen and
    /// `render_sketch` lost the iPad's viewport (review finding 20).
    enum Routing: Equatable {
        /// Any capable device: the op names no open document (creating one, fetching from a
        /// named holder).
        case any
        /// A device with the document open when there is one, else any capable device. For ops
        /// on bytes whose answer is better from the device the user is looking at — the pen an
        /// omitted colour inherits, the viewport a render reports — but valid from any.
        case preferOpen
        /// Only a device with the document open: the op acts on LIVE state that exists only
        /// there.
        case requireOpen

        static func `for`(capability: String) -> Routing {
            // A joined capability (`controlSelection+arrows`) routes by its live-state part.
            if capability.contains("+") {
                return DeviceCommandBroker.parts(of: capability).contains("controlSelection") ? .requireOpen : .preferOpen
            }
            switch capability {
            case "controlSelection": return .requireOpen
            case "createDoc", "provideContent": return .any
            default: return .preferOpen
            }
        }
    }

    /// The connections subscribed to a document — `SessionManager.subscribedConnections`, set by
    /// `InfSketchServer`. Unset (a broker in a unit test), every request routes as `.any`.
    public typealias SubscriberLookup = @Sendable (String) async -> Set<UUID>
    private var subscriberLookup: SubscriberLookup?

    public func setSubscriberLookup(_ lookup: @escaping SubscriberLookup) {
        subscriberLookup = lookup
    }

    /// How long past its timeout a request stays valid on the device. The device judges the
    /// deadline in THIS machine's clock (`ServerClock`, sampled at hello and on every ping), so
    /// the allowance no longer has to cover clock skew — only the latency of those samples, which
    /// the device's estimate can overshoot by at most one one-way trip. The failure the deadline
    /// exists for is MINUTES late (a suspended iPad waking up); 2 s keeps an op the agent was
    /// told timed out from landing much after that answer.
    static let deadlineSkewAllowance: Duration = .seconds(2)

    /// `notAfter` for a request sent now with `timeout`: Unix milliseconds.
    static func deadline(after timeout: Duration, now: Date = Date()) -> Int {
        let seconds = Double((timeout + deadlineSkewAllowance).components.seconds)
            + Double((timeout + deadlineSkewAllowance).components.attoseconds) / 1e18
        return Int((now.timeIntervalSince1970 + seconds) * 1000)
    }

    /// `requestStrokeOp`'s result: the reply's bytes (doc bytes for
    /// draw/delete, listing JSON for list, a PNG for render) plus an optional
    /// metadata JSON. `meta` carries render metadata AND the selection ops'
    /// descriptor JSON (get_selection / transform_selection / select_*), which
    /// reply with `meta` and NO bytes — a success WSAdapter must not misread as
    /// a failure (see WSAdapterTests.strokeOpReplyWithMetaAndNoBytesIsSuccess).
    public struct StrokeOpReply: Equatable, Sendable {
        public let bytes: Data
        public let meta: Data?

        public init(bytes: Data, meta: Data?) {
            self.bytes = bytes
            self.meta = meta
        }
    }

    /// A connection registered by `WSAdapter` at hello, tagged with the
    /// capability set it advertised. A connection is only ever selected for
    /// a request kind whose required capability it advertised.
    private struct Connection {
        let id: UUID
        /// M2c-1: which device this connection belongs to (from `hello`). Used to address a
        /// SPECIFIC holder for a content fetch — every other request kind picks by capability.
        let deviceId: String?
        let capabilities: Set<String>
        let send: @Sendable (ServerMessage) -> Void
        /// Has this connection asked whether its peer is still there (a ping with the ordinary
        /// grace) — see `register`.
        let confirmAlive: @Sendable () -> Void
        /// When the peer last sent anything (fed by `noteActivity`); registration counts.
        var lastActivity: ContinuousClock.Instant
        /// When it said hello (`resubscribeWait`).
        let registeredAt: ContinuousClock.Instant
    }

    private struct PendingRequest {
        let docId: String
        let connectionId: UUID
        let continuation: CheckedContinuation<StrokeOpReply, Error>
        var timeoutTask: Task<Void, Never>?
        /// The document this request CARRIED. A device may answer with the blobs left out — it was
        /// just sent them, so it knows we have them — and this is what they are spliced back from.
        /// Empty bytes for requests that send no document.
        let sentDoc: SentDocument
        /// Whether this request took `docIdsInFlight` and must release it.
        let holdsDocumentLock: Bool
    }

    /// A document a connection was sent, beside the two derivations of it that BOTH directions of
    /// an agent op need — its digest, and its blob runs.
    ///
    /// A reference type on purpose, so one take is shared by everything that asks: the request that
    /// strips against these bytes, the reply that splices back into them, and the NEXT request,
    /// whose base is this same document (agent ops come in bursts against one document, which is
    /// the whole premise of the ledger). Taking the runs means a whole-document parse — ~62 ms on a
    /// 6.7 MB document, see `BlobRunIndex` — and it was being taken afresh at each of those points.
    ///
    /// Both are lazy: a device that never strips and a document with no images must not pay for
    /// derivations nothing reads.
    private final class SentDocument {
        let docId: String
        let bytes: Data
        private var takenHash: Data?
        private var takenRuns: BlobRunIndex?

        init(docId: String, bytes: Data) {
            self.docId = docId
            self.bytes = bytes
        }

        var hash: Data {
            if let takenHash { return takenHash }
            let value = Data(SHA256.hash(data: bytes))
            takenHash = value
            return value
        }

        var runs: BlobRunIndex {
            if let takenRuns { return takenRuns }
            let value = BlobRunIndex(of: bytes)
            takenRuns = value
            return value
        }
    }

    private let createTimeout: Duration
    private let strokeOpTimeout: Duration

    /// Ordered oldest → newest by registration. Requests go to the capable connection that most
    /// recently SPOKE, registration order breaking ties — see `pickConnection`.
    private var connections: [Connection] = []
    /// The document bytes most recently SENT to each connection, per docId — the base a
    /// stripped REQUEST is cut against (M4, spec 2026-08-03-request-blob-stripping-design.md).
    /// Agent ops come in bursts against one document, and each request is itself the shared
    /// document the next one needs; the first op pays full price, every later one ships the
    /// delta. Updated at SEND time, optimistically: drift from a failed round trip is caught by
    /// the digest checks and costs one whole resend (`cannotReconstructRequest` below). Ordered
    /// oldest → newest per connection for LRU eviction under `ledgerBudgetPerConnection`.
    private var lastSentDocs: [UUID: [SentDocument]] = [:]
    private let ledgerBudgetPerConnection = 32 * 1024 * 1024   // the retainedBases budget
    private var pending: [UInt32: PendingRequest] = [:]
    /// docIds with a request currently in flight — the "requestInFlight"
    /// guard. Shared across request kinds by construction (keyed only by
    /// docId, not kind).
    private var docIdsInFlight: Set<String> = []
    private var nextRequestId: UInt32 = 1

    /// How long a connection may be silent before it counts as possibly ASLEEP when choosing a
    /// device for an op that any device can serve. A live peer answers the keepalive at least this
    /// often (`SessionConfig.keepaliveIdleInterval`), so a quieter one is probably a suspended iPad.
    private let quietAfter: Duration

    public init(createTimeout: Duration = .seconds(10), strokeOpTimeout: Duration = .seconds(20),
                quietAfter: Duration = .seconds(30), deviceWait: Duration = .zero,
                resubscribeWait: Duration = .zero, preferredKind: String? = nil) {
        self.createTimeout = createTimeout
        self.strokeOpTimeout = strokeOpTimeout
        self.quietAfter = quietAfter
        self.deviceWait = deviceWait
        self.resubscribeWait = resubscribeWait
        self.preferredKind = preferredKind
    }

    /// The kind of device the WORK goes to while one of that kind is connected and able
    /// (`--prefer-device mac`; improvement note D2: "the Mac does the work, the iPad shows the
    /// result"). It decides among the devices that can do an op on a document's BYTES: one of
    /// this kind is asked first — one that has the document open before one that has not — and
    /// with none of this kind able, the ordinary choice is made. It does not touch an op on a
    /// device's live state (a selection is where the user made it), a request addressed to one
    /// device, or a request that names a kind itself (`render_sketch`'s `device`).
    public let preferredKind: String?

    /// Which KIND of device answered the last request made in the current task, for the tool
    /// call that task is serving (`MCPAdapter.handleCallTool` sets the box, reads it afterwards
    /// and names the kind in the reply's structured form). A device's text layout depends on its
    /// kind, so "which device did this" is part of a write's answer.
    public final class ServedBy: @unchecked Sendable {
        private let lock = NSLock()
        private var value: String?
        public init() {}
        public var kind: String? {
            lock.lock(); defer { lock.unlock() }
            return value
        }
        func note(_ kind: String?) {
            lock.lock(); defer { lock.unlock() }
            if let kind { value = kind }
        }
    }

    @TaskLocal public static var servedBy: ServedBy?

    /// A batch whose working document a device keeps decoded between its ops (the drawing agents'
    /// note S12; the app's `AgentBatchSession`). Set by `batch` around each op that can run in it:
    /// the request then names the session in its spec, goes only to a device that offers
    /// `batchSessions` — and, from the second op on, only to the device that holds the session,
    /// since the token that stands for the document means nothing anywhere else.
    public final class BatchSessionPin: @unchecked Sendable {
        public let id: String
        /// The device holding the session, from the first op it answered.
        public var deviceId: String?
        public init(id: String) { self.id = id }
    }
    @TaskLocal public static var batchSession: BatchSessionPin?

    /// The spec with `batchSession` added.
    static func specNamingSession(_ spec: Data, _ id: String) -> Data {
        guard var object = (try? JSONSerialization.jsonObject(with: spec)) as? [String: Any] else { return spec }
        object["batchSession"] = id
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? spec
    }

    /// Whether any connected device offers `capability` (`batch` asks for `batchSessions`).
    public func anyDeviceOffers(_ capability: String) -> Bool {
        connections.contains { $0.capabilities.contains(capability) }
    }

    /// The kind a connection said in its hello (`kind:mac`), nil for an app that does not say.
    private static func kind(of connection: Connection) -> String? {
        connection.capabilities.first { $0.hasPrefix(kindPrefix) }.map { String($0.dropFirst(kindPrefix.count)) }
    }

    // MARK: - waiting for a device

    /// How long a request that finds NO device connected waits for one before it is answered
    /// `noDeviceAvailable`. Zero (the library's default, and every test's) answers at once;
    /// `main.swift` sets it.
    ///
    /// **Why.** The devices are back within seconds of the host's standby ending, of the app
    /// returning to the front, of a server restart — and an agent's call that arrived in exactly
    /// those seconds was refused for a device that was already on its way. The app retries every
    /// 3 s with a 5 s attempt (`ReconnectSchedule`), so the wait has to cover 8 s and the hello.
    ///
    /// **What waits and what does not.** Only "no device is connected at all". A device that is
    /// connected and cannot do the job (`capabilityMissing`) is answered at once — the cure is an
    /// app update, not time — and one that connects during the wait ENDS it, whatever it can do.
    /// A request addressed to one named device (a content fetch) never waits: its caller tries
    /// the next holder on the refusal, and a wait would stall every subscribe behind a holder
    /// that is away. A live-selection op that finds a device but not the document open is
    /// answered `documentNotOpen` as before.
    ///
    /// The wait is taken BEFORE the per-document lock and before the device is picked, so a
    /// waiting request holds nothing. The bytes its caller read are older by the wait when the
    /// device answers; the write is compare-and-swap guarded, so a document that changed
    /// meanwhile refuses it (`docChangedDuringOp`) rather than being overwritten.
    private let deviceWait: Duration
    private var deviceWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    /// When the last connected device left; nil while one is connected, and before the first.
    private var lastDeviceLeftAt: ContinuousClock.Instant?
    /// The kind (`mac`, `ipad`, `iphone`) the last device to leave said in its hello; nil for an
    /// app that does not say. For the `noDeviceAvailable` text: a Mac does not lock its screen
    /// the way a tablet does, and the advice must not send the person to one (D7).
    public private(set) var lastDeviceLeftKind: String?

    /// Requests waiting for a device right now.
    public var requestsWaitingForADevice: Int { deviceWaiters.count }

    /// How long ago the last device left — for the `noDeviceAvailable` text. nil while a device
    /// is connected, and when none ever was.
    public var lastDeviceLeftAgo: Duration? {
        lastDeviceLeftAt.map { ContinuousClock.now - $0 }
    }

    /// The wait a request that found no device was given, for the error text.
    public var configuredDeviceWait: Duration { deviceWait }

    /// How long a request waits for a device that left only MOMENTS ago — four times `deviceWait`
    /// (a minute in the server binary, zero in every test). The drawing agents' note D7: the Mac
    /// app left in the middle of drawing runs and came back after 25 to 60 s (its reconnect
    /// backoff), so a 15 s wait failed calls that a little more patience would have served.
    /// Used (1) when a request finds no device and the last one left less than this long ago,
    /// and (2) when the device a request was sent to disconnects before answering and no other
    /// device can take the op: it is sent again, once, to the device that comes back — the
    /// reply already says that nothing was written, so sending it again cannot apply it twice.
    public var reconnectWait: Duration { deviceWait * 4 }

    /// The wait for a device that a request finding none gets now: `reconnectWait` while the last
    /// device left within it, else `deviceWait`.
    public var currentDeviceWait: Duration {
        guard let left = lastDeviceLeftAt, ContinuousClock.now - left < reconnectWait else { return deviceWait }
        return reconnectWait
    }

    /// A length of time as the error text says it: seconds while it is short, then minutes, hours.
    public nonisolated static func worded(_ duration: Duration) -> String {
        let seconds = duration.components.seconds
        switch seconds {
        case ..<1: return "under a second"
        case ..<90: return "\(seconds) s"
        case ..<5400: return "\(seconds / 60) min"
        default: return "\(seconds / 3600) h"
        }
    }

    /// Suspends until a device registers or `deadline` passes, whichever is first.
    private func waitForARegistration(until deadline: ContinuousClock.Instant) async {
        let id = UUID()
        let timeout = Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            await self?.endDeviceWait(id)
        }
        await withCheckedContinuation { continuation in
            deviceWaiters[id] = continuation
        }
        timeout.cancel()
    }

    private func endDeviceWait(_ id: UUID) {
        deviceWaiters.removeValue(forKey: id)?.resume()
    }

    private func wakeDeviceWaiters() {
        let waiters = deviceWaiters
        deviceWaiters.removeAll()
        for waiter in waiters.values { waiter.resume() }
    }

    // MARK: - A device that has just connected and not yet said what it has open

    /// How long after a device's hello a live-state op still waits for that device to subscribe
    /// to the op's document, when no capable device has it open (`SessionConfig.resubscribeWait`;
    /// zero — the default, and every test's — answers at once).
    ///
    /// After a reconnect a device says hello first and subscribes to its open documents a moment
    /// later (its connect prologue runs in between). A selection op arriving in that moment found
    /// a capable device and no subscriber, and was refused `documentNotOpen` for a document that
    /// had never left the user's screen (spec `2026-11-14-standby-reconnect…`, offered as (a)).
    /// The wait ends at the subscription, or `resubscribeWait` after the newest capable device's
    /// hello — so a device that has been connected longer than that is asked nothing new, and the
    /// answer for a document it does not have open comes at once, as before.
    private let resubscribeWait: Duration
    private var subscriptionWaiters: [UUID: (docId: String, continuation: CheckedContinuation<Void, Never>)] = [:]

    /// Requests waiting for a just-connected device to subscribe, right now.
    public var requestsWaitingForASubscription: Int { subscriptionWaiters.count }

    /// How many subscriptions each document has had reported — so a request can tell that one
    /// landed while it was asking who has the document open (`performRequest`).
    private var subscriptionsReported: [String: UInt64] = [:]

    /// `WSAdapter` reports every subscription that succeeded.
    public func noteSubscribed(docId: String) {
        subscriptionsReported[docId, default: 0] &+= 1
        for (id, waiter) in subscriptionWaiters where waiter.docId == docId {
            subscriptionWaiters.removeValue(forKey: id)
            waiter.continuation.resume()
        }
    }

    /// Until when a live-state op on a document nobody has open may still wait: `resubscribeWait`
    /// after the hello of the newest connection that could serve it — and never longer than
    /// `resubscribeWait` after the request itself began (`requestBegan`), so a device that keeps
    /// reconnecting cannot hold one request for ever. nil when that has passed.
    func resubscribeDeadline(capability: String, deviceId: String?,
                             requestBegan: ContinuousClock.Instant) -> ContinuousClock.Instant? {
        guard resubscribeWait > .zero else { return nil }
        let needs = Self.parts(of: capability)
        let newest = connections
            .filter { needs.isSubset(of: $0.capabilities) && (deviceId == nil || $0.deviceId == deviceId) }
            .map(\.registeredAt).max()
        guard let newest else { return nil }
        let deadline = min(newest.advanced(by: resubscribeWait), requestBegan.advanced(by: resubscribeWait))
        return ContinuousClock.now < deadline ? deadline : nil
    }

    /// Suspends until a subscription to `docId` is reported or `deadline` passes.
    private func waitForASubscription(to docId: String, until deadline: ContinuousClock.Instant) async {
        let id = UUID()
        let timeout = Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            await self?.endSubscriptionWait(id)
        }
        await withCheckedContinuation { continuation in
            subscriptionWaiters[id] = (docId, continuation)
        }
        timeout.cancel()
    }

    private func endSubscriptionWait(_ id: UUID) {
        subscriptionWaiters.removeValue(forKey: id)?.continuation.resume()
    }

    /// WSAdapter calls at hello with the connection's full hello capability
    /// set. Most-recently-registered, capability-matching connection is
    /// preferred for new requests of a given kind.
    ///
    /// **A device that says hello while an older connection of the SAME device is still
    /// registered has that older connection ASKED whether it is there** (`confirmAlive`). After
    /// a host standby the device reconnects, and the connection it had is dead with nothing to
    /// say so: the device gave up on its side and its FIN never arrived. Asked, never closed on
    /// sight — two installs restored from one backup share a device id, and closing would make
    /// them disconnect each other for ever. A dead one fails the ping within its grace.
    public func register(
        connectionId: UUID, deviceId: String? = nil, capabilities: Set<String>,
        send: @escaping @Sendable (ServerMessage) -> Void,
        confirmAlive: @escaping @Sendable () -> Void = {}
    ) {
        connections.removeAll { $0.id == connectionId }
        if let deviceId {
            for older in connections where older.deviceId == deviceId { older.confirmAlive() }
        }
        connections.append(Connection(id: connectionId, deviceId: deviceId,
                                      capabilities: capabilities, send: send,
                                      confirmAlive: confirmAlive,
                                      lastActivity: ContinuousClock.now,
                                      registeredAt: ContinuousClock.now))
        lastDeviceLeftAt = nil
        wakeDeviceWaiters()
    }

    /// The peer on this connection sent something. `WSAdapter` reports it (throttled), so a
    /// device that went to sleep stops looking like the best one to ask.
    public func noteActivity(connectionId: UUID) {
        guard let index = connections.firstIndex(where: { $0.id == connectionId }) else { return }
        connections[index].lastActivity = ContinuousClock.now
    }

    /// The capable connection that most recently SPOKE; among equals, the most recently
    /// registered.
    ///
    /// "Most recently connected" alone chose an iPad that connected after a Mac and then went to
    /// sleep: every agent call waited out the full timeout on the sleeping one while the Mac sat
    /// idle and able (measured: `render_sketch` failed `deviceTimeout` after 20.3 s; review
    /// finding 21). A live device answers the keepalive at least every ~30 s, so it stays ahead
    /// of one that has gone quiet.
    ///
    /// `within`, when given, narrows the candidates to those connections (the ones with the
    /// document open).
    private func pickConnection(capability: String, deviceId: String?,
                                excluding: Set<UUID> = [], within: Set<UUID>? = nil) -> Connection? {
        let required = Self.parts(of: capability)
        return connections.enumerated()
            .filter { required.isSubset(of: $0.element.capabilities)
                && (deviceId == nil || $0.element.deviceId == deviceId)
                && !excluding.contains($0.element.id)
                && (within == nil || within!.contains($0.element.id)) }
            .max { ($0.element.lastActivity, $0.offset) < ($1.element.lastActivity, $1.offset) }?
            .element
    }

    /// Ops that act on LIVE state on the device (a user's selection) and so must never be sent
    /// twice: a device that was merely slow may still apply the first.
    private static let neverRetriedCapabilities: Set<String> = ["controlSelection"]

    /// The reason an app gives for a document written by a newer app than itself
    /// (`documentFormatNewerThanApp: file N, app supports M`). The app decides it before running
    /// the op, so nothing was changed and another device may be asked.
    static let formatRefusalPrefix = "documentFormatNewerThanApp"

    private static func refusedTheFormat(_ error: DeviceCommandError) -> Bool {
        if case .deviceFailed(let why) = error { return why.hasPrefix(formatRefusalPrefix) }
        return false
    }

    /// A capability may JOIN several with `+` (`controlSelection+arrows`, 2026-10-14): the request
    /// goes only to a device that has every part — how an op naming a newer element kind avoids an
    /// older app that would ignore it and answer success, with no wire-version bump.
    nonisolated static func parts(of capability: String) -> Set<String> {
        Set(capability.split(separator: "+").map(String.init))
    }

    /// How many devices are connected, and the union of what they can do. Read only to make
    /// `noDeviceAvailable` say WHY (spec 2026-07-27-actionable-tool-errors-design.md): "no device
    /// is connected" and "a device is connected but none offers `controlSelection`" are different
    /// problems with different fixes, and the bare reason string tells them apart for nobody.
    public func connectionSummary() -> (count: Int, capabilities: Set<String>) {
        (connections.count, connections.reduce(into: Set<String>()) { $0.formUnion($1.capabilities) })
    }

    /// The hello word a device says its KIND with: `kind:mac`, `kind:ipad`, `kind:iphone` (app
    /// 2.6 and later). Among the capabilities so that a request can ask for a kind by joining it
    /// (`authorStrokes+kind:mac`), but it is not an ability and is listed apart from them.
    public static let kindPrefix = "kind:"

    /// The kind of each connected device, by connection — "unknown" for an app that does not say.
    public func deviceKinds() -> [UUID: String] {
        Dictionary(uniqueKeysWithValues: connections.map { connection in
            let kind = connection.capabilities.first { $0.hasPrefix(Self.kindPrefix) }
                .map { String($0.dropFirst(Self.kindPrefix.count)) }
            return (connection.id, kind ?? "unknown")
        })
    }

    /// WSAdapter calls on connection close. Fails that connection's pending
    /// requests immediately with .deviceDisconnected.
    public func unregister(connectionId: UUID) {
        let hadDevices = !connections.isEmpty
        let leaving = connections.first { $0.id == connectionId }
        connections.removeAll { $0.id == connectionId }
        if hadDevices, connections.isEmpty {
            lastDeviceLeftAt = .now
            lastDeviceLeftKind = leaving.flatMap(Self.kind(of:))
        }
        lastSentDocs[connectionId] = nil
        let affected = pending.filter { $0.value.connectionId == connectionId }.map(\.key)
        for requestId in affected {
            guard let entry = completePending(requestId) else { continue }
            entry.continuation.resume(throwing: DeviceCommandError.deviceDisconnected)
        }
    }

    /// MCP `create_doc` entry point. Throws DeviceCommandError.
    public func requestCreation(docId: String) async throws -> Data {
        try await performRequest(docId: docId, capability: "createDoc", timeout: createTimeout) {
            _, connection, requestId in
            connection.send(.createDocRequest(requestId: requestId, docId: docId))
        }.bytes
    }

    /// Agent stroke-authoring entry point (Task 4). Throws DeviceCommandError.
    /// The reply's `meta` (when present) carries metadata alongside or instead of
    /// bytes: render/preview metadata JSON, the selection ops' descriptor JSON
    /// (get_selection / transform_selection / select_*, which reply with `meta` and
    /// NO bytes), or the created-id lists some authoring ops report (draw_strokes'
    /// keys, copy_elements' created ids, add_text/add_image's id). Ops that only
    /// mutate the doc bytes (delete/reorder/set_*) resolve with `meta == nil`.
    ///
    /// `capability` defaults to "authorStrokes" (every stroke-op tool). The
    /// styled `add_text`/`edit_text`/`list_fonts` text-authoring tools (Task
    /// 4, styled_text branch) pass "authorText" instead — a device that only
    /// advertises stroke authoring must not be selected for a text-styling
    /// request, and vice versa. Both ride the same `strokeOpRequest`/
    /// `strokeOpReply` wire messages and the same per-docId in-flight guard;
    /// only the capability used to pick a connection differs.
    ///
    /// `takesDocumentLock: false` is the watcher-frame relay's: it renders, writes nothing, and
    /// fires after every accepted write to a watched closed document — holding the agents' lock
    /// there made the agent's NEXT call on that document fail `opInProgress`, and the other way
    /// round failed the relay (review finding 22). Every agent write is compare-and-swap guarded,
    /// so a render running beside one needs no lock.
    ///
    /// `specParts` are op-spec fields too big to sit IN the spec. The spec rides inline in the
    /// message's JSON text frame — `TransferSender` chunks only `bulkBytes`, which is `payload` —
    /// so a whole document base64'd into a spec produced a single frame of ~3.56x the document
    /// size, past the 1 MiB a `URLSessionWebSocketTask` will receive. Handing them here instead
    /// puts them in the payload, through the chunker, and the device splices them back into the
    /// spec before any op handler sees it (`OpSpecBundle`).
    public func requestStrokeOp(
        docId: String, docBytes: Data, spec: Data, capability: String = "authorStrokes",
        specParts: [OpSpecBundleWire.Field: Data] = [:], takesDocumentLock: Bool = true
    ) async throws -> StrokeOpReply {
        // Inside a batch session: name it, ask a device that keeps sessions, and once one holds
        // it, that device only (`BatchSessionPin`). No blob omission: the bytes may be a token.
        if let pin = Self.batchSession {
            return try await performRequest(
                docId: docId, capability: capability + "+batchSessions", timeout: strokeOpTimeout,
                deviceId: pin.deviceId, sentBytes: docBytes, takesDocumentLock: takesDocumentLock
            ) { broker, connection, requestId in
                pin.deviceId = connection.deviceId   // the device that holds the session from now on
                var payload: (bytes: Data, kind: String?) = (docBytes, nil)
                var parts = specParts
                var inlineSpec = Self.specNamingSession(spec, pin.id)
                if inlineSpec.count > OpSpecBundleWire.inlineSpecLimit {
                    parts[.spec] = inlineSpec
                    inlineSpec = Data("{}".utf8)
                }
                if !parts.isEmpty {
                    payload = (OpSpecBundle(primary: payload.bytes, primaryKind: nil, parts: parts).encoded(), OpSpecBundleWire.kind)
                }
                connection.send(.strokeOpRequest(requestId: requestId, docId: docId,
                                                 payload: .inline(payload.bytes), spec: inlineSpec,
                                                 payloadKind: payload.kind,
                                                 notAfter: Self.deadline(after: broker.strokeOpTimeout)))
            }
        }
        do {
            return try await sendStrokeOp(docId: docId, docBytes: docBytes, spec: spec,
                                          capability: capability, specParts: specParts,
                                          allowStripping: true, takesDocumentLock: takesDocumentLock)
        } catch DeviceCommandError.deviceFailed(let reason)
            where reason.hasPrefix(BlobOmissionWire.cannotReconstructRequestReason) {
            // The device lost its copy (relaunch, eviction) or the ledger drifted past it — a
            // CACHE problem, not an op problem, so it must not surface as a tool error. Forget
            // what we thought it held and retry the SAME op once, whole. A second failure is a
            // genuine device failure and surfaces normally.
            forgetSentDoc(docId: docId)
            return try await sendStrokeOp(docId: docId, docBytes: docBytes, spec: spec,
                                          capability: capability, specParts: specParts,
                                          allowStripping: false, takesDocumentLock: takesDocumentLock)
        }
    }

    private func sendStrokeOp(
        docId: String, docBytes: Data, spec: Data, capability: String,
        specParts: [OpSpecBundleWire.Field: Data], allowStripping: Bool, takesDocumentLock: Bool
    ) async throws -> StrokeOpReply {
        // A live-selection op acts on the device's OWN open document and never reads the request's
        // bytes (the app's bridge takes only the spec), so it carries none: uploading a large
        // document would only spend the op's deadline before the device could even look at it.
        let isLiveStateOp = Routing.for(capability: capability) == .requireOpen
        let docBytes = isLiveStateOp ? Data() : docBytes
        let readOnlySelectionRead = isLiveStateOp && Self.opName(of: spec) == "getSelection"
        return try await performRequest(docId: docId, capability: capability, timeout: strokeOpTimeout,
                                        sentBytes: docBytes, takesDocumentLock: takesDocumentLock,
                                        nothingSelected: { outcome in
                                            Self.saysNothingSelected(outcome,
                                                                     readOnly: readOnlySelectionRead)
                                        }) { broker, connection, requestId in
            // The strip decision needs the CHOSEN connection, so it lives here — the closure
            // runs isolated on the broker, which is what lets it read and update the ledger
            // synchronously. `sentBytes` above stays the WHOLE document regardless — it is what
            // the device's stripped REPLY is spliced back from (M2), and the device replies
            // against the whole content it reconstructs, never against what rode the wire.
            var payload = broker.requestPayload(for: connection, requestId: requestId,
                                                docId: docId, docBytes: docBytes,
                                                allowStripping: allowStripping)
            // A strict WRAPPER around whatever the document payload already was, so the blob
            // omission above is unchanged and simply travels inside — the device unwraps this,
            // then resolves `primary` by its own kind exactly as before.
            // The spec itself goes the same way once it is too big to sit inline: the text frame
            // is never chunked, and a spec of a few thousand full-attribute points (a large
            // `reshape_strokes`) passed the 1 MiB the app's socket receives — which drops the
            // connection instead of refusing the message.
            var parts = specParts
            var inlineSpec = spec
            if spec.count > OpSpecBundleWire.inlineSpecLimit {
                parts[.spec] = spec
                inlineSpec = Data("{}".utf8)
            }
            if !parts.isEmpty {
                let bundle = OpSpecBundle(primary: payload.bytes, primaryKind: payload.kind,
                                          parts: parts)
                payload = (bundle.encoded(), OpSpecBundleWire.kind)
            }
            connection.send(.strokeOpRequest(requestId: requestId, docId: docId,
                                             payload: .inline(payload.bytes), spec: inlineSpec,
                                             payloadKind: payload.kind,
                                             notAfter: Self.deadline(after: broker.strokeOpTimeout)))
        }
    }

    /// The spec's `op`, when it has one.
    static func opName(of spec: Data) -> String? {
        struct Peek: Decodable { let op: String? }
        return (try? JSONDecoder().decode(Peek.self, from: spec))?.op
    }

    /// Whether a device's answer to a live-selection op means "nothing is selected HERE" — which,
    /// with the document open on several devices, says nothing about the others.
    ///
    /// A refusal `noSelectionActive` always qualifies: every selection op that answers it checks
    /// for a selection before changing anything, so asking the next device is safe. A SUCCESS
    /// qualifies only for the read-only `getSelection` (`active: false`) — `select_all` on an
    /// empty document answers the same way, and asking the next device would select there too.
    static func saysNothingSelected(_ outcome: Result<StrokeOpReply, Error>, readOnly: Bool) -> Bool {
        switch outcome {
        case .failure(DeviceCommandError.deviceFailed(let reason)):
            return reason.hasPrefix("noSelectionActive")
        case .failure:
            return false
        case .success(let reply):
            guard readOnly, let meta = reply.meta,
                  let object = try? JSONSerialization.jsonObject(with: meta) as? [String: Any],
                  let active = object["active"] as? Bool else { return false }
            return !active
        }
    }

    /// Decide what a request's payload IS for this connection, and keep the ledger current.
    /// Nonisolated-unsafe free of suspension: called synchronously on the actor from inside
    /// `performRequest`'s send closure.
    private func requestPayload(for connection: Connection, requestId: UInt32,
                                docId: String, docBytes: Data,
                                allowStripping: Bool) -> (bytes: Data, kind: String?) {
        // Empty docBytes (provideContent) is never stripped and never ledgered — an empty entry
        // would poison the next strip. The capability gate mirrors the broadcast direction:
        // a peer that has not said `blobOmission` gets whole documents forever.
        guard !docBytes.isEmpty else { return (docBytes, nil) }
        // The memo the pending entry already holds for exactly these bytes, so the strip here, the
        // reply's rebuild and the NEXT request's base share one take of the digest and the blob
        // runs. That entry is created in this same actor turn, immediately above the send that
        // calls this, so the lookup always hits — and the fallback keeps a miss a matter of SPEED
        // rather than of correctness, because the BYTES come from the caller either way. Deriving
        // the document from the lookup instead would make a miss send the device an EMPTY one.
        let sent = pending[requestId]?.sentDoc ?? SentDocument(docId: docId, bytes: docBytes)
        defer { rememberSentDoc(connectionId: connection.id, document: sent) }
        guard allowStripping,
              connection.capabilities.contains("blobOmission"),
              let base = lastSentDocs[connection.id]?.first(where: { $0.docId == sent.docId })
        else { return (sent.bytes, nil) }
        let stripped = StrippedDocument.strip(
            document: sent.bytes, againstRuns: base.runs,
            basedOn: base.hash,
            originalSHA256: sent.hash)
        // Only pay for the alternative payload when something was actually left out — a document
        // with no shared blobs strips to one literal part, the same bytes in a wrapper (M1's rule).
        let omittedSomething = stripped.parts.contains {
            if case .blob = $0 { return true } else { return false }
        }
        guard omittedSomething else { return (sent.bytes, nil) }
        return (stripped.encoded(), BlobOmissionWire.strippedDocKind)
    }

    private func rememberSentDoc(connectionId: UUID, document: SentDocument) {
        var entries = lastSentDocs[connectionId] ?? []
        entries.removeAll { $0.docId == document.docId }
        entries.append(document)
        var total = entries.reduce(0) { $0 + $1.bytes.count }
        while total > ledgerBudgetPerConnection, !entries.isEmpty {
            total -= entries.removeFirst().bytes.count
        }
        lastSentDocs[connectionId] = entries
    }

    private func forgetSentDoc(docId: String) {
        for key in lastSentDocs.keys {
            lastSentDocs[key]?.removeAll { $0.docId == docId }
        }
    }

    /// M2c-1: ask ONE NAMED device to hand over a document's current bytes. Unlike every other
    /// request kind — which picks any capability-matching connection — this addresses a specific
    /// holder, because only a device that HAS the document can serve it. Rides the existing
    /// strokeOpRequest/strokeOpReply envelope (op `provideContent`); `docBytes` is deliberately
    /// EMPTY, since the device is the one supplying content, not transforming it.
    /// Throws `.noDeviceAvailable` when that device isn't connected (or lacks the capability),
    /// which is the caller's signal to try the next holder.
    public func requestProvideContent(docId: String, deviceId: String) async throws -> Data {
        let spec = try JSONEncoder().encode(["op": "provideContent", "docId": docId])
        return try await performRequest(
            docId: docId, capability: "provideContent", timeout: strokeOpTimeout,
            deviceId: deviceId
        ) { _, connection, requestId in
            connection.send(.strokeOpRequest(
                requestId: requestId, docId: docId, payload: .inline(Data()), spec: spec))
        }.bytes
    }

    /// WSAdapter routes createDocReply/strokeOpReply here — kind-agnostic,
    /// resolved purely by requestId. Unknown/expired requestId → log + drop.
    /// `meta` is non-nil only for replies that carry metadata (render/preview,
    /// selection descriptors, or an authoring op's created ids — see requestStrokeOp);
    /// createDocReply routing always passes the default `nil`.
    public func handleReply(requestId: UInt32, bytes: Data?, meta: Data? = nil,
                            failureReason: String?, payloadKind: String? = nil) {
        guard let entry = completePending(requestId) else {
            ServerLog.verbose("[DeviceCommandBroker] dropping reply for unknown/expired requestId \(requestId)")
            return
        }
        if let failureReason {
            entry.continuation.resume(throwing: DeviceCommandError.deviceFailed(failureReason))
            return
        }

        // The device may leave out the image blobs we sent it — it knows we have them, because we
        // are the ones who sent them. Rebuilt HERE, so every caller downstream receives a whole
        // document exactly as before and none of them learns that anything was omitted.
        //
        // Verified rather than trusted, for the same reason `DocumentSession.submit` verifies: these
        // bytes go on to be stored under a compare-and-swap. A rebuild that does not match the
        // device's own hash of its result is a failure, never a document.
        var resolved = bytes ?? Data()
        if payloadKind == BlobOmissionWire.strippedDocKind {
            guard let stripped = try? StrippedDocument(encoded: resolved),
                  stripped.basedOn == entry.sentDoc.hash,
                  let rebuilt = try? stripped.restore(usingRuns: entry.sentDoc.runs),
                  Data(SHA256.hash(data: rebuilt)) == stripped.originalSHA256
            else {
                entry.continuation.resume(
                    throwing: DeviceCommandError.deviceFailed("cannotReconstruct"))
                return
            }
            DocumentSession.report("\(entry.docId): rebuilt an agent reply, "
                                   + "\(rebuilt.count) B from a \(bytes?.count ?? 0) B payload")
            resolved = rebuilt
        }
        entry.continuation.resume(returning: StrokeOpReply(bytes: resolved, meta: meta))
    }

    /// Shared request path for `requestCreation`, `requestStrokeOp` and
    /// `requestProvideContent`: capability-filtered most-recently-active connection
    /// selection (`pickConnection`), one failover on timeout for pure ops — narrowed to ONE named device when `deviceId` is non-nil
    /// (M2c-1: only a device that HAS a document can serve its content;
    /// passing nil keeps the original "any capable device" behaviour) — the
    /// shared per-docId in-flight guard, atomic actor-turn continuation
    /// registration (no awaits before the send + timeout-task wiring), and a
    /// per-kind timeout. `send` fires synchronously inside the continuation
    /// closure — never suspends — so the reply-routing side can never race
    /// this registration into existence.
    private func performRequest(
        docId: String, capability: String, timeout: Duration, deviceId: String? = nil,
        sentBytes: Data = Data(), takesDocumentLock: Bool = true,
        nothingSelected: ((Result<StrokeOpReply, Error>) -> Bool)? = nil,
        send: @escaping (isolated DeviceCommandBroker, Connection, UInt32) -> Void
    ) async throws -> StrokeOpReply {
        // No device connected at all: wait a little for one (`deviceWait`).
        if deviceId == nil, deviceWait > .zero, connections.isEmpty {
            let wait = currentDeviceWait
            let deadline = ContinuousClock.now.advanced(by: wait)
            ServerLog.verbose("[DeviceCommandBroker] \(capability) on '\(docId)': no device connected; waiting up to \(wait) for one")
            while connections.isEmpty, ContinuousClock.now < deadline {
                await waitForARegistration(until: deadline)
            }
        }
        let routing = deviceId == nil ? Routing.for(capability: capability) : .any
        var open: Set<UUID>?
        if routing != .any, let subscriberLookup {
            let requestBegan = ContinuousClock.now
            var reported = subscriptionsReported[docId, default: 0]
            open = await subscriberLookup(docId)
            // A live-state op, and no capable device has the document open: one that has JUST
            // connected may be about to say so (`resubscribeWait`).
            if routing == .requireOpen {
                while pickConnection(capability: capability, deviceId: deviceId, excluding: [], within: open ?? []) == nil,
                      let deadline = resubscribeDeadline(capability: capability, deviceId: deviceId,
                                                         requestBegan: requestBegan) {
                    // A subscription reported WHILE the lookup above was under way is not waited
                    // for — it has happened, and nothing would report it again: ask again at once.
                    if subscriptionsReported[docId, default: 0] == reported {
                        ServerLog.verbose("[DeviceCommandBroker] \(capability) on '\(docId)': a device has just connected and has not subscribed yet; waiting for it")
                        await waitForASubscription(to: docId, until: deadline)
                    }
                    reported = subscriptionsReported[docId, default: 0]
                    open = await subscriberLookup(docId)
                }
            }
        }
        let now = ContinuousClock.now
        // A device with the document open first; for `.preferOpen`, any capable one after that.
        func pick(capability: String, excluding: Set<UUID>) -> Connection? {
            if let open, let preferred = pickConnection(capability: capability, deviceId: deviceId,
                                                        excluding: excluding, within: open) {
                // An op any device can serve does not wait on an open device that has gone quiet
                // (a suspended iPad) while another capable device is demonstrably awake: the pen
                // and viewport it would inherit are worth less than a `deviceTimeout`.
                if routing == .preferOpen, now - preferred.lastActivity > quietAfter,
                   let awake = pickConnection(capability: capability, deviceId: deviceId,
                                              excluding: excluding),
                   now - awake.lastActivity <= quietAfter {
                    return awake
                }
                return preferred
            }
            if routing == .requireOpen, open != nil { return nil }
            return pickConnection(capability: capability, deviceId: deviceId, excluding: excluding)
        }
        // The preferred kind first (`preferredKind`), for work any capable device can do and a
        // request that names no kind itself; with none of that kind able, the ordinary choice.
        let preferring: String? = routing == .preferOpen && !capability.contains(Self.kindPrefix)
            ? preferredKind.map { capability + "+" + Self.kindPrefix + $0 } : nil
        // A preference is not worth a timeout: a preferred device that has gone quiet (a
        // suspended iPad) does not get the work while the ordinary choice is awake (review
        // 2026-11-23 — it cost every op the stroke-op timeout before another device was tried).
        func pick(excluding: Set<UUID>) -> Connection? {
            let ordinary = pick(capability: capability, excluding: excluding)
            guard let preferring, let chosen = pick(capability: preferring, excluding: excluding) else { return ordinary }
            if now - chosen.lastActivity > quietAfter, let ordinary, now - ordinary.lastActivity <= quietAfter {
                return ordinary
            }
            return chosen
        }
        guard let first = pick(excluding: []) else {
            // "Nothing can do this at all" and "something could, but not with this document
            // open" have different cures, so they are different errors.
            if pickConnection(capability: capability, deviceId: deviceId) != nil {
                throw DeviceCommandError.documentNotOpen
            }
            // Devices are connected, none can do THIS: name the part that is missing. (A request
            // addressed to one named device keeps `noDeviceAvailable` — its caller tries the next
            // holder on exactly that.)
            if deviceId == nil, !connections.isEmpty {
                let needs = Self.parts(of: capability)
                let offered = connections.reduce(into: Set<String>()) { $0.formUnion($1.capabilities) }
                throw DeviceCommandError.capabilityMissing(
                    needs: needs.sorted(), missing: needs.subtracting(offered).sorted(), devices: connections.count)
            }
            throw DeviceCommandError.noDeviceAvailable
        }
        if routing == .requireOpen, let nothingSelected {
            // Live state: the document may be open on several devices, and the selection is on
            // (at most) one. The device asked first answering "nothing selected" says nothing about
            // the others, so ask each open device in turn; only when every one says so is that
            // the answer (the FIRST device's, the most recently active). Never a retry after a
            // timeout — a slow device may still apply the op (`neverRetriedCapabilities`).
            var tried: Set<UUID> = []
            var firstAnswer: Result<StrokeOpReply, Error>?
            var connection = first
            while true {
                tried.insert(connection.id)
                let outcome: Result<StrokeOpReply, Error>
                do {
                    outcome = .success(try await performRequest(
                        on: connection, docId: docId, timeout: timeout, sentBytes: sentBytes,
                        takesDocumentLock: takesDocumentLock, send: send))
                } catch {
                    outcome = .failure(error)
                }
                guard nothingSelected(outcome) else { return try outcome.get() }
                if firstAnswer == nil { firstAnswer = outcome }
                guard let next = pick(excluding: tried) else { return try firstAnswer!.get() }
                ServerLog.verbose("[DeviceCommandBroker] \(capability) on '\(docId)': nothing selected on one open device; asking another")
                connection = next
            }
        }
        do {
            return try await performRequest(
                on: first, docId: docId, timeout: timeout, sentBytes: sentBytes,
                takesDocumentLock: takesDocumentLock, send: send)
        } catch let error as DeviceCommandError
            where (error == .deviceTimeout || error == .deviceDisconnected || Self.refusedTheFormat(error))
                && deviceId == nil && Self.neverRetriedCapabilities.isDisjoint(with: Self.parts(of: capability)) {
            // One more try on ANOTHER capable device, for ops that only turn bytes into bytes: a
            // device that answers late (or went away) costs nothing but a discarded reply. A
            // request addressed to one named device (a holder fetch) has no other device to ask.
            //
            // The same for a device whose app is too OLD FOR THE DOCUMENT (`refusedTheFormat`):
            // while one device is updated and another is not, the older one may be the one that
            // spoke last, and it refuses a newer document before the op touches anything — with
            // the updated device connected and able the whole time.
            var next = pick(excluding: [first.id])
            if next == nil, error == .deviceDisconnected, deviceWait > .zero {
                // The only device went away mid-op (D7): wait for it — or any capable one — to
                // come back, and send the op again there.
                let deadline = ContinuousClock.now.advanced(by: reconnectWait)
                ServerLog.verbose("[DeviceCommandBroker] \(capability) on '\(docId)': the device left before answering; waiting up to \(reconnectWait) for one to come back")
                while next == nil, ContinuousClock.now < deadline {
                    await waitForARegistration(until: deadline)
                    next = pick(excluding: [first.id])
                }
            }
            guard let next else {
                throw error
            }
            ServerLog.verbose("[DeviceCommandBroker] \(capability) on '\(docId)' failed (\(error)); retrying once on another device")
            return try await performRequest(
                on: next, docId: docId, timeout: timeout, sentBytes: sentBytes,
                takesDocumentLock: takesDocumentLock, send: send)
        }
    }

    private func performRequest(
        on connection: Connection, docId: String, timeout: Duration,
        sentBytes: Data, takesDocumentLock: Bool,
        send: @escaping (isolated DeviceCommandBroker, Connection, UInt32) -> Void
    ) async throws -> StrokeOpReply {
        if takesDocumentLock {
            guard !docIdsInFlight.contains(docId) else {
                throw DeviceCommandError.requestInFlight
            }
            docIdsInFlight.insert(docId)
        }

        let requestId = nextRequestId
        nextRequestId &+= 1

        // Whichever completion path fires (reply / timeout / unregister)
        // releases docIdsInFlight via completePending — nothing further to
        // clean up here regardless of how this throws or returns.
        let kind = Self.kind(of: connection)
        defer { Self.servedBy?.note(kind) }
        return try await withCheckedThrowingContinuation { continuation in
            // Register BEFORE sending (the MirrorTransport-subscribe
            // idiom): the reply-routing side must always find an entry
            // to resume, never race it into existence.
            pending[requestId] = PendingRequest(
                docId: docId, connectionId: connection.id, continuation: continuation,
                sentDoc: SentDocument(docId: docId, bytes: sentBytes),
                holdsDocumentLock: takesDocumentLock)

            send(self, connection, requestId)

            let timeoutDuration = timeout
            let timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: timeoutDuration)
                guard !Task.isCancelled else { return }
                await self?.timeoutFired(requestId: requestId)
            }
            pending[requestId]?.timeoutTask = timeoutTask
        }
    }

    private func timeoutFired(requestId: UInt32) {
        guard let entry = completePending(requestId) else { return }
        entry.continuation.resume(throwing: DeviceCommandError.deviceTimeout)
    }

    /// The single deletion path for a pending request: removes the dict
    /// entry, releases the per-docId in-flight guard, and cancels the
    /// timeout task. Every completion path (reply, timeout, unregister)
    /// routes through here so none of the three can be forgotten.
    @discardableResult
    private func completePending(_ requestId: UInt32) -> PendingRequest? {
        guard let entry = pending.removeValue(forKey: requestId) else { return nil }
        if entry.holdsDocumentLock { docIdsInFlight.remove(entry.docId) }
        entry.timeoutTask?.cancel()
        return entry
    }
}
