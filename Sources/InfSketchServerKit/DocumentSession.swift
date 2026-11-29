import Foundation
import Crypto
import InfSketchWire

public struct SessionConfig: Sendable {
    public var gracePeriod: Duration
    public var outboundBufferLimit: Int
    /// Bulk payloads at or below this raw byte count travel inline (v0 shape);
    /// larger ones become chunked binary transfers.
    public var inlineLimit: Int
    /// Payload bytes per binary chunk message. Header + payload stays under
    /// URLSessionWebSocketTask's 1 MiB default receive cap. See `TransferDefaults` for why the
    /// default is 64 KB.
    public var chunkSize: Int
    /// MCP sessions idle longer than this are reaped (the SDK's own client
    /// never sends `DELETE /mcp`, so idle reaping is the ORDINARY teardown
    /// path for MCP sessions, not a safety net — see MCPAdapter).
    public var mcpSessionIdleTimeout: Duration
    /// How often the MCP adapter sweeps for idle sessions.
    public var mcpSessionCleanupInterval: Duration
    /// After a relayed watcher-frame render FAILS on a device (timeout, refusal, a device that
    /// dropped mid-request), the waits before trying again — one entry per attempt, then the
    /// document waits for its next trigger. `noDeviceAvailable` is not retried on a timer: a
    /// device that connects triggers the relay itself. Injectable so a test need not wait seconds.
    /// The last wait is longer than the keepalive takes to drop a dead connection (30 s idle
    /// ping + 10 s grace): the broker always asks the MOST RECENTLY connected capable device,
    /// so with two devices and one asleep the earlier retries all hit the sleeping one, and only
    /// an attempt after it is gone reaches the other.
    public var relayRetryDelays: [Duration]
    /// How long `DeviceCommandBroker.requestCreation` waits for a device's
    /// `createDocReply` before failing with `.deviceTimeout`.
    public var createDocTimeout: Duration
    /// How long `DeviceCommandBroker.requestStrokeOp` waits for a device's
    /// `strokeOpReply` before failing with `.deviceTimeout`.
    public var strokeOpTimeout: Duration
    /// Total budget for ONE `SessionManager.fetchFromHolders` call, across all
    /// holders (M2c-1 review F9). Each individual attempt is already bounded by
    /// `strokeOpTimeout`, but holders are tried SEQUENTIALLY — so without a total
    /// budget a document advertised by N stale devices costs N x `strokeOpTimeout`
    /// on a single subscribe or agent tool call. Once the budget is spent no
    /// FURTHER holder is tried (an attempt already in flight still runs to its own
    /// timeout, so the true worst case is this budget plus one `strokeOpTimeout`).
    ///
    /// The default admits exactly two 20 s attempts (they start at 0 s and 20 s; a
    /// third would start at 40 s > 30 s and is refused), for a 50 s worst case. Two
    /// ceilings make a LARGER default a poor trade: it should stay under
    /// `gracePeriod`, so a fetch cannot outlive a session teardown it raced (see
    /// `subscribe`'s store-aware re-check, which no longer merely ASSUMES that), and
    /// under the ~60 s timeout typical MCP clients apply, since a client that gives
    /// up orphans the fetch.
    public var fetchTotalTimeout: Duration
    /// Bytes a connection may be sent since the peer last proved it is reading, before the
    /// server asks it to prove that again with a `ping`. Crossing this is NOT a disconnect —
    /// see `ConnectionHealth`, which explains why asking is load-bearing.
    ///
    /// 64 MB is roughly ten large documents in flight: one broadcast event carries a WHOLE
    /// document (the bundled Example B is ~2 MB, Example 1 ~5.8 MB), and a healthy client on a
    /// LAN drains one in milliseconds. Far above any legitimate burst, far below a memory
    /// problem.
    public var outboundByteBudget: Int
    /// Time with no proof of life before an unprompted `ping`. This is what reaps a half-open
    /// socket — a device that slept or lost WiFi without a FIN, whose subscriptions would
    /// otherwise hold its document session open forever.
    public var keepaliveIdleInterval: Duration
    /// How long a peer has to answer a `ping` before the connection is dropped.
    public var keepalivePingGrace: Duration
    /// How often the per-connection timer calls `ConnectionHealth.tick`. It only has to be fine
    /// enough to observe `keepalivePingGrace` with reasonable precision — the deadlines
    /// themselves are computed from timestamps, not from tick counts.
    public var keepaliveTickInterval: Duration
    /// Bytes per second a peer is assumed to be able to drain, used to extend a BUDGET ping's
    /// deadline by the time it takes the peer to reach the ping through the backlog queued ahead
    /// of it (see `ConnectionHealth`). It is not a measurement and not a rate limit — it is a
    /// floor that keeps the deadline from expiring before the question is even deliverable.
    ///
    /// 1 MB/s means a full 64 MB budget buys 64 s instead of the flat 10 s grace. A peer slower
    /// than this floor genuinely cannot keep up with a system whose broadcast events carry whole
    /// multi-MB documents (Example 1 is ~5.8 MB — six seconds for ONE event at this rate), so
    /// treating it as stalled is the correct verdict; the point of the floor is only that the
    /// deadline must at least cover DELIVERING the question.
    public var assumedMinimumDrainRate: Int
    /// A WebSocket connection that has not sent a valid `hello` this long after it opened is
    /// closed. An idle socket otherwise holds a file descriptor for ever, and enough of them end
    /// the server with EMFILE on `accept`. Observed at `keepaliveTickInterval` resolution.
    public var helloDeadline: Duration
    /// The largest document or payload one inbound chunked transfer may declare. See
    /// `TransferReassembler.maxTotalBytes`.
    public var maxTransferBytes: Int
    /// A socket write that has seen no drain for this long fails, which closes the connection.
    /// See `WriteStallTimeoutPool`: it is the only way a peer that stopped reading actually loses
    /// its socket rather than just its subscriptions.
    public var writeStallTimeout: Duration
    /// Host names a browser page may use to open `/ws`, beyond the built-in trusted ones (IP
    /// literals, `localhost`, `*.local`, this machine's name) — `--allow-host`. See
    /// `WebSocketOriginPolicy` for why a name has to be trusted at all.
    public var allowedHostNames: [String]
    /// How long a connection that just UNSUBSCRIBED from a document still counts as having it
    /// open when a live-state op is routed (`SessionManager.subscribedConnections`). A device's
    /// refetch is an unsubscribe followed by a subscribe; an agent's selection op arriving in that
    /// gap used to be refused `documentNotOpen` while the document never left the user's screen.
    /// A device that really closed the document answers `noSelectionActive` itself, which is the
    /// same answer.
    public var unsubscribeRoutingGrace: Duration
    /// How long an agent's request that finds no device connected waits for one
    /// (`DeviceCommandBroker.deviceWait`). Zero — the default, and every test's — answers at
    /// once; `main.swift` sets 15 s.
    public var deviceWait: Duration
    /// How long after a device's hello a live-state op waits for that device to subscribe to the
    /// op's document (`DeviceCommandBroker.resubscribeWait`). Zero — the default, and every
    /// test's — answers at once; `main.swift` sets 5 s.
    public var resubscribeWait: Duration
    /// The kind of device (`mac`, `ipad`, `iphone`) an agent's work is given to while one is
    /// connected and able (`--prefer-device`; `DeviceCommandBroker.preferredKind`). nil: the
    /// broker's own choice.
    public var preferredDeviceKind: String?
    public init(
        gracePeriod: Duration = .seconds(60),
        outboundBufferLimit: Int = 256,
        inlineLimit: Int = TransferDefaults.inlineLimit,
        chunkSize: Int = TransferDefaults.chunkSize,
        mcpSessionIdleTimeout: Duration = .seconds(3600),
        mcpSessionCleanupInterval: Duration = .seconds(60),
        createDocTimeout: Duration = .seconds(10),
        strokeOpTimeout: Duration = .seconds(20),
        fetchTotalTimeout: Duration = .seconds(30),
        outboundByteBudget: Int = 64 * 1024 * 1024,
        keepaliveIdleInterval: Duration = .seconds(30),
        keepalivePingGrace: Duration = .seconds(10),
        keepaliveTickInterval: Duration = .seconds(5),
        assumedMinimumDrainRate: Int = 1024 * 1024,
        relayRetryDelays: [Duration] = [.seconds(2), .seconds(6), .seconds(18), .seconds(60)],
        helloDeadline: Duration = .seconds(10),
        maxTransferBytes: Int = TransferReassembler<ClientMessage>.defaultMaxTotalBytes,
        writeStallTimeout: Duration = .seconds(30),
        allowedHostNames: [String] = [],
        unsubscribeRoutingGrace: Duration = .seconds(5),
        deviceWait: Duration = .zero,
        resubscribeWait: Duration = .zero,
        preferredDeviceKind: String? = nil
    ) {
        self.deviceWait = deviceWait
        self.resubscribeWait = resubscribeWait
        self.preferredDeviceKind = preferredDeviceKind
        self.unsubscribeRoutingGrace = unsubscribeRoutingGrace
        self.allowedHostNames = allowedHostNames
        self.writeStallTimeout = writeStallTimeout
        self.maxTransferBytes = maxTransferBytes
        self.helloDeadline = helloDeadline
        self.relayRetryDelays = relayRetryDelays
        self.gracePeriod = gracePeriod
        self.outboundBufferLimit = outboundBufferLimit
        self.inlineLimit = inlineLimit
        self.chunkSize = chunkSize
        self.mcpSessionIdleTimeout = mcpSessionIdleTimeout
        self.mcpSessionCleanupInterval = mcpSessionCleanupInterval
        self.createDocTimeout = createDocTimeout
        self.strokeOpTimeout = strokeOpTimeout
        self.fetchTotalTimeout = fetchTotalTimeout
        self.outboundByteBudget = outboundByteBudget
        self.keepaliveIdleInterval = keepaliveIdleInterval
        self.keepalivePingGrace = keepalivePingGrace
        self.keepaliveTickInterval = keepaliveTickInterval
        self.assumedMinimumDrainRate = assumedMinimumDrainRate
    }
}

/// If `events` finishes server-side (e.g. buffer-overflow disconnect), the
/// consumer MUST call SessionManager.unsubscribe(docId:token:) — otherwise
/// the subscriber count leaks and the session never tears down. (The WS
/// adapter's pump does this.)
public struct SubscribeResult: Sendable {
    public let snapshot: ServerMessage
    public let events: AsyncStream<ServerMessage>
    public let token: UUID
}

/// A watcher receives ONLY frameAvailable notifications — no snapshot, no op
/// events. Browsers watch; apps subscribe.
public struct WatchResult: Sendable {
    public let events: AsyncStream<ServerMessage>
    public let token: UUID
}

/// Outcome of a document write. `accepted` carries the seq this write was
/// assigned, threaded back from the ONE place that knows it atomically —
/// `DocumentSession.submit`, the same actor turn that increments the
/// counter. Callers must use THIS seq for acks, never a separate read-back
/// after the write returns: both actors are reentrant, so a racing
/// concurrent write to the same doc can land in the gap between the write
/// and a follow-up `seq`/`liveInfo()` read, making the read-back report the
/// LATER write's seq (Task 7 review, Important #1 — empirically reproduced).
/// `rejected` carries the `.reject` ServerMessage to deliver to the
/// submitter only.
public enum SubmitOutcome: Equatable, Sendable {
    case accepted(seq: Int)
    case rejected(ServerMessage)

    /// The `.reject` message when rejected, nil when accepted — for callers
    /// (the WS adapter) that only need to forward a rejection.
    public var rejectMessage: ServerMessage? {
        if case .rejected(let message) = self { return message }
        return nil
    }
}

/// Per-document hub: current bytes, seq counter, subscriber fan-out.
/// Grace-period teardown lives in SessionManager, not here.
actor DocumentSession {
    let docId: String
    private let store: any DocumentStore
    private let bufferLimit: Int
    private var bytes: Data
    private(set) var seq = 0
    private var subscribers: [UUID: AsyncStream<ServerMessage>.Continuation] = [:]
    /// Subscribers that advertised `blobOmission` and may therefore receive a document with its
    /// already-known image blobs left out. A separate set rather than a richer `subscribers` value,
    /// so every existing use of that dictionary reads exactly as it did.
    private var strippedCapableSubscribers: Set<UUID> = []
    private var watchers: [UUID: AsyncStream<ServerMessage>.Continuation] = [:]
    /// A watcher's requested live-frame long side, in pixels — capped here so no page can ask
    /// the device for an unbounded raster. 2048 is the 4-megapixel ceiling the rest of the
    /// render surface already uses.
    static let maxWatcherFramePx = 2048
    private var watcherFramePx: [UUID: Int] = [:]
    /// The server's kept versions (spec §1), reached ONLY through this document's FIFO queue
    /// (`VersionWork`); nil for a server that keeps none (tests, in-memory).
    private let versionWork: VersionWork?
    /// Which DEVICE each subscription belongs to, for the `delivered` holds a broadcast moves.
    /// A subscription whose connection said no deviceId in its hello holds nothing.
    private var subscriberDevices: [UUID: String] = [:]
    /// One-slot live-frame cache; dies with the session (the HTTP route then
    /// falls back to the stored thumbnail, marked stale).
    /// `canvasRect` is the canvas region the whole square PNG covers, as the device
    /// reported it — `nil` from a device that drew nothing. It travels WITH the bytes
    /// rather than on the frameAvailable nudge so a browser can never pair a new PNG
    /// with an older rect.
    /// `px` is the long side the frame was RENDERED FOR: the relay's request, or, for a frame the
    /// device pushed, what the watchers were asking at the time — the one fact the relay needs
    /// to decide whether the page already has a current picture (see `SessionManager.relayFrameIfNeeded`).
    private(set) var latestFrame: (png: Data, seq: Int, receivedAt: Date, canvasRect: [Double]?, px: Int)?

    /// Designated: session over already-known bytes (createIfMissing path uses
    /// empty bytes; nothing is persisted until the first op's store.save).
    /// `docId` must be the CANONICAL spelling (the one the store saves under): the version store
    /// keys `.versions/<docId>` verbatim. `SessionManager` only ever constructs sessions that way.
    init(docId: String, store: any DocumentStore, bufferLimit: Int, bytes: Data,
         versionWork: VersionWork? = nil) {
        self.docId = docId
        self.store = store
        self.bufferLimit = bufferLimit
        self.bytes = bytes
        self.versionWork = versionWork
        // Where the document's count stopped, so that `seq` only grows (B6).
        self.seq = store.revision(of: docId) ?? 0
    }

    /// Loads the document from the store (the pre-existing path).
    init(docId: String, store: any DocumentStore, bufferLimit: Int,
         versionWork: VersionWork? = nil) throws {
        self.init(docId: docId, store: store, bufferLimit: bufferLimit,
                  bytes: try store.load(docId: docId), versionWork: versionWork)
    }

    /// Keep this write as a version, and move the transit holds it implies (spec §1; `HoldSlot`).
    /// QUEUED, not done here (`VersionWork`): the caller queues it in the same actor turn as
    /// `store.save`, before the write's echo or broadcast goes out, so every later job on the
    /// document's queue — a `baseSaved` answering that echo included — runs after it.
    ///
    /// The `delivered` holds are moved for every subscriber the broadcast is ABOUT to reach, before
    /// it is sent. A subscriber the broadcast then drops (its buffer full, or its stream already
    /// gone) keeps a `delivered` hold on a version it never received — accepted: the version it
    /// really has is still held by its OWN `pushed`/`base` holds or is within the recent eight, so
    /// the worst case is that after eight more writes its subscribe finds no base and takes the
    /// union, which never loses content. The hold itself moves on with its next delivery.
    ///
    /// A failed record is logged and the write stands: a version not kept only means a later
    /// subscribe naming it gets no base (a union), never a refused write.
    private func keepVersion(_ newBytes: Data, digest: Data, pusher: String?, submitter: UUID?) {
        guard let versionWork, !newBytes.isEmpty else { return }
        // One hold per DEVICE, not per subscription: a device with two subscriptions (two
        // connections) is moved once. The writer's own subscription is skipped — it holds this
        // version as `pushed` already, and it ignores the echo of its own op.
        let receivers = Set(subscriberDevices.filter { $0.key != submitter }.values)
        let docId = self.docId
        let queuedAt = ContinuousClock.now
        versionWork.enqueue(docId) { versions in
            let started = ContinuousClock.now
            let hash8 = VersionHash.hex(digest).prefix(8)
            do {
                try versions.recordWrite(docId: docId, bytes: newBytes, digest: digest, pusher: pusher,
                                         deliveredTo: receivers, now: Date())
            } catch {
                ServerLog.error("could not keep version \(hash8) of '\(docId)': \(error)")
            }
            // The queue's backlog is only visible from here: a wait that keeps growing means writes
            // arrive faster than they can be kept.
            func ms(_ d: Duration) -> String {
                String(format: "%.1f", Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15)
            }
            ServerLog.verbose("[versions] kept \(docId) \(hash8) waited \(ms(started - queuedAt)) ms, took \(ms(ContinuousClock.now - started)) ms")
        }
    }

    var subscriberCount: Int { subscribers.count }

    /// Set by `deleteFromStore`. A deleted session writes nothing more: every save of this
    /// document goes through this actor, so after this turn nothing can bring the file back.
    private var deleted = false

    /// The document's current in-memory bytes — always in sync with the
    /// store's on-disk copy, since `submit` writes through before updating
    /// this. Read-only accessor for callers (e.g. MCP tools) that just need
    /// the live content without subscribing.
    var currentBytes: Data { bytes }

    /// Promote content fetched from a holder into an EMPTY `createIfMissing` placeholder (M2c-1
    /// review F4), persisting it and adopting it in ONE actor turn. Returns this session's
    /// authoritative bytes afterwards — the adopted content, or whatever already won.
    ///
    /// Why the session and not just the store — TWO reasons, both load-bearing:
    ///
    /// 1. `submit`'s `.matchBytes` CAS compares against THESE bytes, so a reader handed fetched
    ///    content while this session still held empty would have every read-then-write-back
    ///    rejected `docChangedDuringOp`, non-convergently. Adoption keeps session, store and
    ///    readers on one value.
    /// 2. The STORE WRITE MUST HAPPEN HERE, not on the manager. `SessionManager`'s own
    ///    fetch-promotion write is safe only under "no session ⇒ no concurrent writer" (every
    ///    write reaches the store through a `DocumentSession`, and opening one needs the manager
    ///    actor). A placeholder breaks that premise: it is a LIVE session, so the manager's
    ///    `store.save` could race this session's `submit` writing the app's create-push —
    ///    `.atomic` writes rename after writing the whole file, so with a multi-MB document the
    ///    loser's rename can land last and leave store and session DISAGREEING, silently
    ///    discarding an already-`accepted` write until the session recycles. Doing it inside this
    ///    actor serializes it against `submit` by construction.
    ///
    /// Conditional, so a real write that landed while the caller was suspended wins and is never
    /// rolled back; a failed `store.save` adopts NOTHING (the doc stays a placeholder, so a later
    /// read retries the fetch rather than serving in-memory-only content the store never got).
    /// `seq` is deliberately NOT bumped and nothing is broadcast: this is not a document edit, it
    /// is the session learning what it should have been holding all along. Subscribers converge
    /// through the ordinary path — see `SessionManager.currentBytesOrFetch` for what the app's
    /// create-push does once this content is durable, and for the two narrow consequences.
    func adoptIfEmpty(bytes newBytes: Data) -> Data {
        guard !deleted else { return bytes }
        guard bytes.isEmpty else { return bytes }          // a real write landed; it persisted itself
        if let durable = try? store.load(docId: docId), !durable.isEmpty {
            bytes = durable                                 // a store-only promotion beat us
            return durable
        }
        guard (try? store.save(docId: docId, bytes: newBytes)) != nil else { return bytes }
        bytes = newBytes
        keepVersion(newBytes, digest: Data(SHA256.hash(data: newBytes)), pusher: nil, submitter: nil)
        return newBytes
    }

    /// `acceptsStrippedDocuments` — this subscriber understands a `strippedDoc` event and will
    /// splice the blobs back from its own copy. Defaults to FALSE, so a peer that never said so
    /// keeps receiving whole documents: `infsketch-demo` subscribes to document events too.
    /// `deviceId` — the subscribing connection's device (from its hello), which is then held as
    /// having been DELIVERED the snapshot, and every later broadcast.
    /// `sparingBase` — the versions this subscribe named as its base (`fileHash`, `baseHash`): the
    /// `delivered` move below must not sweep them, or a device whose only hold on its base was an
    /// old `delivered` would release, with its own subscribe, the version it is merging against.
    func subscribe(acceptsStrippedDocuments: Bool = false, deviceId: String? = nil,
                   sparingBase: Set<String> = []) -> SubscribeResult {
        let token = UUID()
        let (stream, continuation) = AsyncStream<ServerMessage>.makeStream(
            bufferingPolicy: .bufferingOldest(bufferLimit))
        subscribers[token] = continuation
        if acceptsStrippedDocuments { strippedCapableSubscribers.insert(token) }
        if let deviceId { subscriberDevices[token] = deviceId }
        // The snapshot this subscriber is about to receive must be a kept version: a document that
        // predates the store, or one a holder fetch or the manager put on disk without a session,
        // has none yet. Cheap when it already is (one rebuild to check it is healthy).
        // Queued (`VersionWork`), so it runs before any base lookup or `baseSaved` that follows.
        if let versionWork, !bytes.isEmpty {
            let snapshot = bytes, docId = self.docId
            versionWork.enqueue(docId) { versions in
                let hash = VersionDigest.hex(of: snapshot)
                do { try versions.ensureCurrent(docId: docId, bytes: snapshot, hash: hash, sparing: sparingBase) }
                catch { ServerLog.error("could not keep version \(hash.prefix(12)) of '\(docId)': \(error)") }
                if let deviceId {
                    versions.setHold(docId: docId, deviceId: deviceId, slot: .delivered, hash: hash, now: Date(),
                                     sparing: sparingBase)
                }
            }
        }
        // A reconnecting app must learn it is already watched: deliver the
        // current watcher count as this subscription's first event.
        if !watchers.isEmpty {
            continuation.yield(.watchers(docId: docId, count: watchers.count,
                                         framePx: watcherFramePx.values.max()))
        }
        return SubscribeResult(
            snapshot: .subscribed(docId: docId, seq: seq, snapshot: .inline(bytes)),
            events: stream,
            token: token)
    }

    func unsubscribe(_ token: UUID) {
        strippedCapableSubscribers.remove(token)
        subscriberDevices.removeValue(forKey: token)
        subscribers.removeValue(forKey: token)?.finish()
    }

    var watcherCount: Int { watchers.count }
    /// The largest long side any watcher asked for; nil when none did (the device's default).
    var requestedFramePx: Int? { watcherFramePx.values.max() }

    func watch(framePx: Int? = nil) -> WatchResult {
        let token = UUID()
        let (stream, continuation) = AsyncStream<ServerMessage>.makeStream(
            bufferingPolicy: .bufferingOldest(bufferLimit))
        watchers[token] = continuation
        // A non-positive request means "no preference" — the page never sends one,
        // but the wire cannot promise that.
        if let px = framePx, px > 0 {
            watcherFramePx[token] = min(px, Self.maxWatcherFramePx)
        }
        // A new watcher learns at once that a frame is there to fetch. Without this nudge a
        // page that reconnected (a laptop waking with the tab in front, a server restart) kept
        // its pre-disconnect picture until the next edit: the cached frame is current, so the
        // device renders nothing and no other nudge ever comes (review finding 24).
        if let frame = latestFrame {
            continuation.yield(.frameAvailable(docId: docId, seq: frame.seq))
        }
        notifyWatcherCount()
        return WatchResult(events: stream, token: token)
    }

    func unwatch(_ token: UUID) {
        guard watchers.removeValue(forKey: token) != nil else { return }
        watcherFramePx.removeValue(forKey: token)
        notifyWatcherCount()
    }

    /// A canvas rect is kept only if a viewer could actually divide by it. The
    /// browser reads an ABSENT rect as "unknown" and falls back to holding the
    /// frame-pixel region, which is a defined behaviour; a zero width would instead
    /// give it an infinity to compute a transform from. Rejecting here rather than at
    /// the route keeps the one rule off the two read paths.
    static func validCanvasRect(_ rect: [Double]?) -> [Double]? {
        guard let rect, rect.count == 4, rect.allSatisfy({ $0.isFinite }),
              rect[2] > 0, rect[3] > 0 else { return nil }
        return rect
    }

    /// Cache the frame and nudge every watcher. Ephemeral: no seq, no store,
    /// no subscriber echo.
    /// The bytes and the seq they are at, read in ONE actor turn — a relay that read them in two
    /// could render seq N's bytes and stamp the frame N+1, which then reads as current.
    var renderSnapshot: (bytes: Data, seq: Int) { (bytes, seq) }

    /// `renderedFor` is the long side this frame was rendered for; nil means "whatever the
    /// watchers are asking now", which is what a device renders its own frames at. `atSeq` is
    /// the seq of the bytes the frame shows; nil means the session's current seq, which is what
    /// a device's own frame of its live state is stamped with. A relayed render finishing after
    /// a write MUST name the older seq, or the write's re-render is skipped as already done.
    func submitFrame(bytes: Data, canvasRect: [Double]?, renderedFor: Int? = nil, atSeq: Int? = nil) {
        latestFrame = (png: bytes, seq: atSeq ?? seq, receivedAt: Date(),
                       canvasRect: DocumentSession.validCanvasRect(canvasRect),
                       px: renderedFor ?? requestedFramePx ?? WatcherFrame.defaultLongSidePx)
        let message = ServerMessage.frameAvailable(docId: docId, seq: seq)
        for (token, continuation) in watchers {
            switch continuation.yield(message) {
            case .dropped, .terminated:
                // Frame nudges are refetch hints — a stalled watcher is dropped;
                // the page reconnects like the overview does.
                watchers.removeValue(forKey: token)?.finish()
                watcherFramePx.removeValue(forKey: token)
                notifyWatcherCount()
            default:
                break
            }
        }
    }

    /// Tell subscribers (the app) the current viewer count.
    private func notifyWatcherCount() {
        broadcast(.watchers(docId: docId, count: watchers.count,
                            framePx: watcherFramePx.values.max()))
    }

    /// Returns `.accepted(seq:)` carrying the newly assigned seq (the
    /// broadcast echo remains the subscriber-facing ack; the returned seq is
    /// the submitter-facing one — see `SubmitOutcome`), or `.rejected` with
    /// a .reject to deliver to the submitter only.
    /// One line about a stripped push, through the `--verbose` gate (the flush now lives in
    /// `ServerLog`, along with the block-buffering trap it exists for). The `[blob-omission]`
    /// prefix is a greppable contract — `scripts/e2e-blob-omission` and friends read these lines
    /// from the dev server's log, which is why `scripts/worktree-server` always passes
    /// `--verbose`.
    ///
    /// It reports at all because a correct rebuild and a whole-document push store byte-identical
    /// content, so nothing downstream can tell you whether any of this engaged.
    static func report(_ message: String) {
        ServerLog.verbose("[blob-omission] \(message)")
    }

    /// `receivedAt` is when this write ARRIVED at the server, from the caller that took it off the
    /// socket. It is the only way the QUEUE is knowable: everything inside this method is already
    /// past the wait, so the instant has to come from outside. Absent means "not measured" — an
    /// agent write that opens its own session has no socket receipt — and the row then omits the
    /// wait rather than reporting a zero, which would read as "served instantly".
    func submit(opId: String, payload: OpPayload, expectation: WriteExpectation = .none,
                submitter: UUID? = nil,
                receivedAt: ContinuousClock.Instant? = nil,
                writer: String? = nil,
                holderDeviceId: String? = nil) -> SubmitOutcome {
        // The document was deleted while this write was on its way: saving it would re-create
        // the file the user just deleted.
        guard !deleted else {
            return .rejected(.reject(docId: docId, opId: opId, reason: "unknownDoc", seq: seq))
        }
        // Telemetry, off by default and only assembled when the flag is on (`SyncTelemetry`). The
        // clock reads stay unconditional: `ContinuousClock.now` is nanoseconds against a write that
        // costs tens of milliseconds, and a branch per phase would be more code than it saves.
        // MONOTONIC on purpose — a wall-clock adjustment mid-write must not produce a negative
        // phase, which is why `Date` appears only in the row's own timestamp.
        let began = ContinuousClock.now
        var rebuildEnded: ContinuousClock.Instant?
        var casEnded: ContinuousClock.Instant?
        var saveEnded: ContinuousClock.Instant?
        var versionTook: Double?
        var broadcastBytes: Int?
        func millis(_ from: ContinuousClock.Instant, _ to: ContinuousClock.Instant) -> Double {
            Double((to - from).components.attoseconds) / 1e15
                + Double((to - from).components.seconds) * 1000
        }
        /// One row, whatever way this method leaves. `payloadBytes`/`documentBytes` are passed
        /// rather than read from `bytes`, because a rejected write never becomes the document.
        func recordTelemetry(kind: String, payloadBytes: Int, documentBytes: Int, outcome: String) {
            guard SyncTelemetry.isEnabled else { return }
            let ended = ContinuousClock.now
            let stripBegan = saveEnded ?? casEnded ?? rebuildEnded
            SyncTelemetry.record(SyncTelemetry.WriteRow(
                docId: docId, opId: opId, payloadKind: kind,
                payloadBytes: payloadBytes, documentBytes: documentBytes,
                waitMs: receivedAt.map { millis($0, began) },
                rebuildMs: rebuildEnded.map { millis(began, $0) },
                casMs: casEnded.map { millis(rebuildEnded ?? began, $0) },
                saveMs: saveEnded.map { millis(casEnded ?? began, $0) },
                stripMs: outcome == "accepted"
                    ? stripBegan.map { millis($0, ended) - (versionTook ?? 0) } : nil,
                versionMs: versionTook,
                totalMs: millis(began, ended),
                outcome: outcome, subscribers: subscribers.count,
                broadcastBytes: broadcastBytes, writer: writer))
        }

        // The adapter reassembles transfers before ops reach the session.
        guard case .inline(let inline) = payload.bulk else {
            recordTelemetry(kind: payload.type, payloadBytes: 0, documentBytes: bytes.count,
                            outcome: "unresolvedTransfer")
            return .rejected(.reject(docId: docId, opId: opId, reason: "unresolvedTransfer", seq: seq))
        }

        // This session's content as it stands, captured once. `submit` has no `await` in it, so
        // nothing can move `bytes` underneath the body below — and naming it makes the two readers
        // that must agree (the rebuild's splice source, and the broadcast's strip base) provably
        // the same document.
        let sessionBytes = bytes

        // Hashed once and shared with the compare-and-swap below, which asks the same question of
        // the same bytes — on a 5.8 MB document that is 10 ms not worth paying twice.
        lazy var currentHash: Data = Data(SHA256.hash(data: sessionBytes))

        // The blob runs of `sessionBytes`, taken AT MOST ONCE per submit — the single biggest cost
        // in this whole path (~62 ms on a 6.7 MB document; see `BlobRunIndex`). Two callers below
        // want the runs of exactly this document: the rebuild of a stripped push splices them IN,
        // and the broadcast's strip cuts them OUT. It used to be computed separately for each, so
        // an ordinary two-device push paid for the identical answer twice.
        //
        // Lazily, for the same reason `currentHash` is: a whole-document push with no
        // stripped-capable audience needs neither, and forcing it there would ADD cost to the
        // single-device case this change exists to speed up.
        var takenRuns: BlobRunIndex?
        func sessionBlobRuns() -> BlobRunIndex {
            if let takenRuns { return takenRuns }
            let index = BlobRunIndex(of: sessionBytes)
            takenRuns = index
            return index
        }

        // A whole document, or one rebuilt from the blobs THIS SESSION already holds. The rebuild
        // happens here, before anything else in `submit` — so the compare-and-swap below, the
        // store, the broadcast and every agent relay carry on seeing a complete document and none
        // of them learns that anything was omitted.
        //
        // It is VERIFIED, not trusted: the sender says which document its omissions came from and
        // what the rebuild must hash to, and both are checked. That is what keeps a bug here to the
        // cost of a whole-document resend — these bytes become the stored document, the sync
        // lineage and the merge base, so a wrong rebuild must be unable to reach them.
        let newBytes: Data
        /// The rebuild already hashes the result to verify it; `broadcastDocument` needs the same
        /// digest and used to compute it a second time over the same megabytes.
        var rebuiltHash: Data?
        switch payload.type {
        case "fullDoc":
            newBytes = inline
        case BlobOmissionWire.strippedDocKind:
            func refuseRebuild(_ why: String) -> SubmitOutcome {
                Self.report("\(docId): \(why)")
                recordTelemetry(kind: payload.type, payloadBytes: inline.count,
                                documentBytes: bytes.count, outcome: "cannotReconstruct")
                return .rejected(.reject(docId: docId, opId: opId,
                                         reason: "cannotReconstruct", seq: seq))
            }
            guard let stripped = try? StrippedDocument(encoded: inline) else {
                return refuseRebuild("payload did not decode")
            }
            guard stripped.basedOn == currentHash else {
                return refuseRebuild("stripped against a document this session does not hold")
            }
            guard let rebuilt = try? stripped.restore(usingRuns: sessionBlobRuns()),
                  Data(SHA256.hash(data: rebuilt)) == stripped.originalSHA256
            else {
                return refuseRebuild("the rebuild did not match the sender's hash")
            }
            rebuildEnded = ContinuousClock.now
            // Verified equal to the sender's digest a line above, so it IS the rebuild's hash.
            rebuiltHash = stripped.originalSHA256
            // Reported because it is otherwise invisible: a correct rebuild and a whole-document
            // push produce exactly the same stored bytes, so nothing downstream can tell you
            // whether any of this engaged. `scripts/e2e-blob-omission` reads this line.
            Self.report("\(docId): rebuilt \(rebuilt.count) B from a \(inline.count) B payload")
            newBytes = rebuilt
        default:
            recordTelemetry(kind: payload.type, payloadBytes: inline.count,
                            documentBytes: bytes.count, outcome: "unsupportedPayloadType")
            return .rejected(.reject(docId: docId, opId: opId, reason: "unsupportedPayloadType", seq: seq))
        }
        /// Every remaining exit describes the SAME write, so the two sizes are fixed here rather
        /// than repeated at each one.
        func refuse(_ reason: String) -> SubmitOutcome {
            recordTelemetry(kind: payload.type, payloadBytes: inline.count,
                            documentBytes: bytes.count, outcome: reason)
            return .rejected(.reject(docId: docId, opId: opId, reason: reason, seq: seq))
        }
        // Compare-and-swap guard for callers that read-then-compute-then-write
        // (MCP tools spanning a device round-trip): the token MUST be the
        // document's bytes, never `seq`. `seq` is scoped to this
        // DocumentSession's in-memory lifetime (`private(set) var seq = 0`
        // above), and a grace-period teardown/reopen resets it to 0 while the
        // CONTENT carries on from the store. That desync cuts both ways:
        //   - false REJECT: recycle over identical content, seq 1 -> 0, a
        //     seq CAS refuses a write that was perfectly safe; and worse,
        //   - false ACCEPT: caller reads seq 0 from a fresh session -> the
        //     user pushes (seq 1, content changes) -> teardown -> reopen at
        //     seq 0 over the USER'S NEW content -> a stale expectedSeq 0
        //     matches, and the guard waves through the very clobber it
        //     exists to stop. (Out of reach today only because gracePeriod
        //     60s > strokeOpTimeout 20s — a config coincidence, not a
        //     structural guarantee. Do not rely on it.)
        // Byte equality is exact and recycle-proof. This guard runs in the
        // same actor turn as the write below, so nothing can interleave
        // between the compare and the store.save — and it must stay ABOVE
        // that save: below it, a rejected write would already have hit disk.
        //
        // `.absent` is the creation-side twin: "this document must not
        // already exist". The STORE is the durable truth for that check —
        // never `bytes` (a `createIfMissing` session starts `bytes = Data()`,
        // indistinguishable in-memory from a genuinely-empty saved doc) and
        // never `seq` (resets to 0 on recycle). Same actor turn, directly
        // above `store.save`, single writer per docId -> atomic: a second
        // `.absent` submit racing the first sees the first's write only
        // after this turn completes, so it correctly loses.
        switch expectation {
        case .none:
            break
        case .matchBytes(let expected):
            if bytes != expected { return refuse("docChangedDuringOp") }
        case .matchHash(let expected):
            // The same guarantee as `.matchBytes` — this session's current content is what the
            // writer read — with a digest standing in for the bytes, so the APP can afford to
            // carry it on every settle-push (spec 2026-07-27-app-push-write-expectation-design).
            // Same actor turn, same position above `store.save`, same rejection reason.
            if currentHash != expected { return refuse("docChangedDuringOp") }
        case .absent:
            let alreadyExists = (try? store.exists(docId: docId)) ?? false
            if alreadyExists { return refuse("docExists") }
        }
        casEnded = ContinuousClock.now
        do {
            try store.save(docId: docId, bytes: newBytes)
        } catch {
            ServerLog.error("store.save failed for '\(docId)': \(error)")
            return refuse("storeFailure")
        }
        saveEnded = ContinuousClock.now
        bytes = newBytes
        seq += 1
        store.recordRevision(seq, for: docId)
        let newDigest = rebuiltHash ?? Data(SHA256.hash(data: newBytes))
        // Kept BEFORE anyone hears of the write: the echo is the pusher's ack and the broadcast a
        // peer's delivery, and either may be answered at once with a `baseSaved` naming this
        // version — which must find it kept (and held), or it would release the device's hold.
        let versionBegan = ContinuousClock.now
        keepVersion(newBytes, digest: newDigest, pusher: holderDeviceId, submitter: submitter)
        if versionWork != nil { versionTook = millis(versionBegan, ContinuousClock.now) }
        // The REBUILT bytes, never the payload that arrived. Forwarding a `strippedDoc` here would
        // hand every other subscriber a binary blob they have no idea how to read: measured, a
        // second device took 210 bytes of `StrippedDocument` as its document, failed to decode it,
        // and sat behind a permanent "Changed on the server" banner having never seen the stroke.
        //
        // Stripping this direction too is milestone 3, and it needs the `blobOmission` hello
        // capability first — `infsketch-demo` subscribes to document events as well.
        broadcastBytes = broadcastDocument(
            newBytes, previous: sessionBytes, previousRuns: sessionBlobRuns,
            previousHash: { currentHash },
            newBytesHash: { newDigest },
            opId: opId, submitter: submitter)
        recordTelemetry(kind: payload.type, payloadBytes: inline.count,
                        documentBytes: newBytes.count, outcome: "accepted")
        return .accepted(seq: seq)
    }

    /// Tell every live subscriber the document was deleted on the server, then close their streams.
    ///
    /// Their copy is not touched — a subscriber holding the document keeps it and turns it into a
    /// LOCAL-ONLY document. Without this push a device with the doc open would keep mirroring and
    /// re-create it on the server within seconds, which looks like the delete silently failing.
    /// Delete the document from the store IN THIS ACTOR, then tell everyone.
    ///
    /// The manager used to delete the file on its own actor while this one might be mid-`submit`:
    /// two actors run at once, so a save already in flight could land after the delete and
    /// re-create the file (review finding 19 — the "single writer per docId" comment above
    /// `store.save` did not hold for deletion). Here the delete is serialised after any save,
    /// and `deleted` refuses every later one.
    func deleteFromStore() throws {
        deleted = true
        if (try? store.exists(docId: docId)) == true {
            try store.delete(docId: docId)
        }
        // Behind every record already queued for this document — and `deleted` refuses every later
        // write — so nothing can re-create its versions afterwards.
        versionWork?.enqueue(docId) { [docId] versions in versions.removeAll(docId: docId) }
        announceDeleted()
    }

    func announceDeleted() {
        broadcast(.docDeleted(docId: docId))
        for (_, continuation) in subscribers { continuation.finish() }
        subscribers.removeAll()
        strippedCapableSubscribers.removeAll()
        subscriberDevices.removeAll()
        // Watchers end here too. Left open, a browser on the deleted document sat on a socket
        // that would never carry another nudge; a finished stream is what `WSAdapter` turns
        // into a close, and a close is what makes the page reconnect and learn the truth.
        for (_, continuation) in watchers { continuation.finish() }
        watchers.removeAll()
        watcherFramePx.removeAll()
    }

    /// Send a document to every subscriber — whole, or with the image blobs it already has left
    /// out, per what each one said it understands.
    ///
    /// The omissions are taken from the PREVIOUS content, which every caught-up subscriber holds:
    /// this session keeps only current `bytes` and `seq`, with no history replay, so a subscriber is
    /// either caught up or was given a full snapshot when it subscribed. One that cannot rebuild
    /// says so and re-subscribes, which is an existing path.
    /// `previousRuns`, `previousHash` and `newBytesHash` are closures rather than values because
    /// this function returns without needing any of them whenever there is nobody to strip for —
    /// the ordinary single-device case — and `submit` has already computed each of them for its own
    /// reasons. Forcing them at the call site would put a whole-document parse and two
    /// multi-megabyte digests back on the path this exists to keep clear; passing already-computed
    /// values through is what stops them being computed a SECOND time (measured: 6 ms of duplicated
    /// SHA-256 per write, plus the parse).
    /// Returns the byte count each stripped-capable subscriber was actually SENT — the whole
    /// document when nothing was omitted. Reported so telemetry can say what the broadcast cost
    /// without re-deriving it, and nil when nobody was worth stripping for.
    @discardableResult
    private func broadcastDocument(_ newBytes: Data, previous: Data,
                                   previousRuns: () -> BlobRunIndex,
                                   previousHash: () -> Data,
                                   newBytesHash: () -> Data,
                                   opId: String, submitter: UUID?) -> Int {
        func event(_ payload: OpPayload) -> ServerMessage {
            .event(docId: docId, seq: seq, kind: "op", opId: opId, payload: payload)
        }
        let whole = event(OpPayload(type: "fullDoc", data: newBytes))

        // Nobody but the WRITER is worth stripping for. A writer matches this echo by `opId` and
        // never looks at the payload, so on the ordinary single-device setup the strip would be
        // computed — tens of milliseconds of parsing on this actor, serialised against every other
        // operation on the document — and then thrown away by the only peer that receives it.
        let audience = strippedCapableSubscribers.subtracting(submitter.map { [$0] } ?? [])
        guard !audience.isEmpty, !previous.isEmpty else {
            broadcast(whole)
            return newBytes.count
        }
        let candidate = StrippedDocument.strip(document: newBytes, againstRuns: previousRuns(),
                                               basedOn: previousHash(),
                                               originalSHA256: newBytesHash())
        let omittedSomething = candidate.parts.contains {
            if case .blob = $0 { return true } else { return false }
        }
        guard omittedSomething else {
            broadcast(whole)
            return newBytes.count
        }
        // Encoded ONCE — it is a multi-megabyte copy, and the second call existed only to count
        // its bytes for the line below.
        let encoded = candidate.encoded()
        let stripped = event(OpPayload(type: BlobOmissionWire.strippedDocKind, data: encoded))
        Self.report("\(docId): broadcasting \(encoded.count) B instead of "
                    + "\(newBytes.count) B to \(audience.count) subscriber(s)")
        for (token, continuation) in subscribers {
            deliver(audience.contains(token) ? stripped : whole, to: token, continuation)
        }
        return encoded.count
    }

    private func broadcast(_ message: ServerMessage) {
        for (token, continuation) in subscribers {
            deliver(message, to: token, continuation)
        }
    }

    /// One subscriber, one message — shared by `broadcast` and `broadcastDocument`, so a peer that
    /// receives a stripped document is dropped on overflow by exactly the same rule as one that
    /// receives a whole document.
    private func deliver(_ message: ServerMessage, to token: UUID,
                         _ continuation: AsyncStream<ServerMessage>.Continuation) {
        switch continuation.yield(message) {
        case .dropped, .terminated:
            // Bounded-buffer overflow (or consumer gone): disconnect; the
            // client recovers by re-subscribing (fresh snapshot in v0).
            //
            // NOT the primary guard against a slow SOCKET, despite appearances.
            // `WSAdapter.Connection.pump` drains this stream as fast as events arrive and
            // re-yields into the connection's unbounded `output`, so this bound does not
            // engage for a slow reader — `ConnectionHealth` handles that case. What this
            // still covers is a `pump` task that is itself suspended or descheduled, which
            // nothing else notices.
            subscribers.removeValue(forKey: token)?.finish()
            strippedCapableSubscribers.remove(token)
            subscriberDevices.removeValue(forKey: token)
        default:
            break
        }
    }
}
