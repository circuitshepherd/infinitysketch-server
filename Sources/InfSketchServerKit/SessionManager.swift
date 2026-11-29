import Foundation
import Crypto
import InfSketchWire

public struct LiveDocInfo: Sendable, Equatable, Codable {
    public var seq: Int
    public var subscriberCount: Int
    public init(seq: Int, subscriberCount: Int) {
        self.seq = seq
        self.subscriberCount = subscriberCount
    }
}

/// M2c-1: what the server knows about a document from a CONNECTED device's advertisement —
/// metadata + thumbnail + the set of devices that hold it. Purely live: it is rebuilt from
/// advertisements and pruned on disconnect, and is NEVER written to disk (the server's durable
/// state is content documents only). All holders are equal; any of them may serve a fetch.
public struct LiveDocEntry: Sendable, Equatable {
    public var name: String
    public var sizeBytes: Int
    public var modifiedAt: Date
    public var thumbnail: Data?
    public var holders: Set<String>
}

/// Failures of the holder-relay content fetch that are not store errors.
public enum ContentFetchError: Error, Equatable {
    /// The total per-call fetch budget (`SessionConfig.fetchTotalTimeout`) was spent
    /// before any holder produced bytes, so the remaining holders were not tried.
    /// Callers surface this the same way as any other fetch failure (the content is
    /// unavailable right now); it is a distinct case so a log or test can tell
    /// "every holder genuinely failed" from "we ran out of time to ask them all".
    case budgetExhausted
}

/// Registry of live DocumentSessions. Sole entry point for subscribe /
/// unsubscribe / submit, so subscriber counting and grace teardown are
/// serialized on one actor. Also fans out server-status events.
public actor SessionManager {
    private let store: any DocumentStore
    private let config: SessionConfig
    /// The server's kept versions (spec §1), reached only through each document's FIFO queue
    /// (`VersionWork`), which every session shares; nil keeps none.
    private let versionWork: VersionWork?
    private var sessions: [String: DocumentSession] = [:]
    /// token → the docId and the SESSION it subscribed to. By session, not docId alone: a delete
    /// ends one session and a later open makes another under the same docId, and a release that
    /// arrives afterwards belongs to the first — charging it to the second tore that down under
    /// a live subscriber (review finding 19).
    /// Which document, session and CONNECTION each subscription belongs to. The connection is what
    /// lets the broker send a live-state op (the user's selection, the pen they hold, their
    /// viewport) to the device that actually has the document open (`subscribedConnections`).
    private var tokenDocs: [UUID: (docId: String, session: DocumentSession, connectionId: UUID?)] = [:]
    private var counts: [String: Int] = [:]
    private var tokenWatchDocs: [UUID: (docId: String, session: DocumentSession)] = [:]
    private var watcherCounts: [String: Int] = [:]
    private var graceTasks: [String: (id: UUID, task: Task<Void, Never>)] = [:]
    private var statusSubscribers: [UUID: AsyncStream<ServerMessage>.Continuation] = [:]
    /// docId → live advertisement entry. In-memory only (see LiveDocEntry).
    private var liveIndex: [String: LiveDocEntry] = [:]
    /// deviceId → its currently-live connectionIds. A device's holdings are pruned only when this
    /// set empties, so a stale connection's close can't wipe a reconnected connection's ads.
    private var deviceConnections: [String: Set<UUID>] = [:]
    /// M2c-1: pulls one document's bytes from ONE named holder. Injected by InfSketchServer
    /// (which routes it to DeviceCommandBroker.requestProvideContent); tests inject a fake.
    /// Nil until wired — a nil provider makes a content-less subscribe behave exactly as before.
    private var contentProvider: (@Sendable (String, String) async throws -> Data)?
    /// In-flight fetches, keyed by docId, so concurrent subscribers coalesce onto ONE pull
    /// instead of each hitting a holder (the broker would reject the second with requestInFlight).
    private var inFlightFetches: [String: Task<Data, Error>] = [:]

    /// This server INSTANCE's identity, sent in every `helloAck`. Persistent for a store that can
    /// keep it (a documents directory keeps it in a file beside the documents), otherwise random
    /// per process — an in-memory store's documents do not outlive the process either, so a new id
    /// each run is the honest answer.
    public nonisolated let serverId: String

    public init(store: any DocumentStore, config: SessionConfig = SessionConfig(),
                versions: (any VersionStore)? = nil) {
        self.store = store
        self.config = config
        self.versionWork = versions.map(VersionWork.init(store:))
        self.serverId = store.persistentServerId() ?? UUID().uuidString
    }

    // MARK: - docId letter case

    /// The one spelling a document goes by inside this actor.
    ///
    /// The store folds case (`RAINFALL` finds `Rainfall`) but the tables below were keyed by the
    /// exact spelling, so an agent writing `RAINFALL` opened a SECOND session on the same file:
    /// the app's session never heard of the write, and the app's next push — its base equal to
    /// its stale session's bytes — was accepted and overwrote the agent's edit on disk. Every
    /// public entry therefore canonicalises first: the spelling on disk when the document is
    /// stored, else a live session's or an advertisement's spelling, else the caller's own.
    ///
    /// An exact session hit returns at once (no directory listing), which is every op on an open
    /// document. Callers that talk back to a peer in the peer's own spelling (the WebSocket
    /// connection) map outgoing messages themselves.
    public func canonicalDocId(_ docId: String) -> String {
        if sessions[docId] != nil { return docId }
        if let stored = store.storedDocId(matching: docId) { return stored }
        let wanted = docId.lowercased()
        if let live = sessions.keys.filter({ $0.lowercased() == wanted }).min() { return live }
        if liveIndex[docId] != nil { return docId }
        if let advertised = liveIndex.keys.filter({ $0.lowercased() == wanted }).min() { return advertised }
        return docId
    }

    /// The live session for `docId` in ANY letter case — exact spelling first — with the key it is
    /// registered under. For the re-checks after an await: the spelling a caller canonicalised to
    /// before suspending may not be the one a racing opener registered.
    private func sessionMatching(_ docId: String) -> (key: String, session: DocumentSession)? {
        if let exact = sessions[docId] { return (docId, exact) }
        let wanted = docId.lowercased()
        guard let key = sessions.keys.filter({ $0.lowercased() == wanted }).min(),
              let session = sessions[key] else { return nil }
        return (key, session)
    }

    /// The live-index entry for a canonical docId, whatever spelling the device advertised it in.
    private func liveIndexEntry(_ docId: String) -> LiveDocEntry? {
        if let exact = liveIndex[docId] { return exact }
        let wanted = docId.lowercased()
        return liveIndex.keys.filter { $0.lowercased() == wanted }.min().flatMap { liveIndex[$0] }
    }

    public func setContentProvider(_ provider: @escaping @Sendable (String, String) async throws -> Data) {
        contentProvider = provider
    }

    // MARK: - Frames for a watched, unopened document

    /// Renders a frame for a document that has WATCHERS and NO SUBSCRIBER: the bytes to render,
    /// the largest long side any watcher asked for (nil = the device's default), and back the PNG
    /// plus the canvas rect it covers. Injected by `InfSketchServer`, which routes it through
    /// `DeviceCommandBroker` to a device advertising `render` — the relay `render_sketch` uses,
    /// so the deployed app already serves it. Nil until wired, which leaves the old behaviour
    /// (the cached frame, then the stored thumbnail) exactly as it was.
    public typealias FrameProvider =
        @Sendable (String, Data, Int?) async throws -> (png: Data, canvasRect: [Double]?)
    private var frameProvider: FrameProvider?
    /// One render in flight per document plus at most one pending — a burst of agent writes
    /// yields one render after the last, never a queue of ten (the app's `FrameScheduler` shape).
    private var relayRenders: [String: Task<Void, Never>] = [:]
    private var relayPending: Set<String> = []
    // There is deliberately NO record of "what the relay last rendered": the cached frame itself
    // is the only memory. A separate record was set by a handover during a refetch dance, then a
    // device frame at the same seq replaced the cached frame, and at the real close the record
    // still said "current" — so the relay skipped, silently (measured inside a landing,
    // 2026-09-08). One source of truth cannot disagree with itself.
    /// Failed relay attempts since the last success or explicit trigger, and the retry sleeping
    /// for the next one. A render that fails on the device used to be swallowed by a `try?` — the
    /// page kept what it had and nothing anywhere said why (measured 2026-09-08: every 2048 px
    /// request was refused as `renderTooLarge`, on every document, silently).
    private var relayAttempts: [String: Int] = [:]
    private var relayRetries: [String: Task<Void, Never>] = [:]

    public func setFrameProvider(_ provider: @escaping FrameProvider) {
        frameProvider = provider
    }

    /// Told after every successful `deleteDoc`, whoever asked for it. The MCP layer forgets the
    /// document's agent edit history here, so a recycled name cannot inherit it.
    private var documentDeletedHandler: (@Sendable (String) async -> Void)?

    public func setDocumentDeletedHandler(_ handler: @escaping @Sendable (String) async -> Void) {
        documentDeletedHandler = handler
    }

    /// A device that can render has connected: render whatever is watched and unopened. This is
    /// what a server restart produces every time — the page reconnects in 2 s and the device in
    /// 5, so the re-watch found no device and the page sat on the stored thumbnail until reloaded.
    /// `relayFrameIfNeeded` still decides; a document whose frame is current renders nothing.
    public func deviceAppeared(capabilities: Set<String>) async {
        guard capabilities.contains("render") else { return }
        for (docId, watchers) in watcherCounts where watchers > 0 {
            await relayFrameIfNeeded(docId: docId)
        }
    }

    /// The trigger: on `watch`, after every accepted write, when the LAST SUBSCRIBER leaves a
    /// watched document, and when a render-capable device connects. A subscriber present means
    /// a device will push its own frame, and the relay stays out of its way.
    ///
    /// `isRetry` is the timer coming back after a failure; an explicit trigger starts the attempt
    /// count over, so a document that failed three times is not stranded once something changes.
    private func relayFrameIfNeeded(docId: String, isRetry: Bool = false) async {
        if !isRetry { relayAttempts[docId] = 0 }
        guard frameProvider != nil, (counts[docId] ?? 0) == 0, (watcherCounts[docId] ?? 0) > 0,
              let session = sessions[docId] else { return }
        let seq = await session.seq
        // "No preference" IS the default size — comparing nil against 1024 rendered the same
        // picture twice when a page toggled Res from auto to 1024.
        let px = await session.requestedFramePx ?? WatcherFrame.defaultLongSidePx
        // The page already has a current picture when the cached frame — whoever rendered it —
        // is at this seq and at least this size. Anything else renders: a write moved the seq,
        // a page asked for more, or the device's last frame predates its close push.
        if let frame = await session.latestFrame, frame.seq == seq, frame.px >= px {
            ServerLog.verbose("[relay] '\(docId)' is current (seq \(seq), \(frame.px) px); nothing to render")
            return
        }
        if relayRenders[docId] != nil {
            ServerLog.verbose("[relay] '\(docId)': a render is in flight; one more queued")
            relayPending.insert(docId)
            return
        }
        relayRetries.removeValue(forKey: docId)?.cancel()
        ServerLog.verbose("[relay] rendering '\(docId)' at \(px) px (seq \(seq)) on a device")
        relayRenders[docId] = Task { await self.runRelay(docId: docId) }
    }

    private func runRelay(docId: String) async {
        if let provider = frameProvider, let session = sessions[docId] {
            let (bytes, seq) = await session.renderSnapshot
            let px = await session.requestedFramePx ?? WatcherFrame.defaultLongSidePx
            do {
                let frame = try await provider(docId, bytes, px)
                // The document may have gained a subscriber or lost its watchers meanwhile; the
                // frame is still the newest picture of these bytes, so it is cached either way —
                // stamped with THEIR seq, so a write that landed during the render is not read
                // as already rendered.
                await session.submitFrame(bytes: frame.png, canvasRect: frame.canvasRect,
                                          renderedFor: px, atSeq: seq)
                relayAttempts[docId] = 0
                ServerLog.verbose("[relay] '\(docId)' rendered: \(frame.png.count) bytes at seq \(seq)")
            } catch {
                noteRelayFailure(docId: docId, px: px, error: error)
            }
        }
        relayRenders[docId] = nil
        if relayPending.remove(docId) != nil {
            await relayFrameIfNeeded(docId: docId)
        }
    }

    /// A failed render is SAID and, unless no device is there to ask, TRIED AGAIN on a short
    /// backoff while the document stays watched and unopened. The page keeps what it has
    /// meanwhile — a stale picture is a defined state, a silently permanent one is not.
    private func noteRelayFailure(docId: String, px: Int, error: any Error) {
        var noDeviceCanRender = false
        if case DeviceCommandBroker.DeviceCommandError.noDeviceAvailable = error { noDeviceCanRender = true }
        if case DeviceCommandBroker.DeviceCommandError.capabilityMissing = error { noDeviceCanRender = true }
        if noDeviceCanRender {
            // A device that connects re-triggers the relay itself (`deviceAppeared`).
            ServerLog.verbose("[relay] no device can render '\(docId)' at \(px) px; waiting for one")
            return
        }
        let attempt = (relayAttempts[docId] ?? 0) + 1
        relayAttempts[docId] = attempt
        let delays = config.relayRetryDelays
        guard attempt <= delays.count else {
            ServerLog.error("[relay] render of '\(docId)' at \(px) px failed: \(error) — giving up until the document is watched or written again")
            return
        }
        let delay = delays[attempt - 1]
        ServerLog.error("[relay] render of '\(docId)' at \(px) px failed: \(error) — retrying in \(delay)")
        relayRetries[docId]?.cancel()
        relayRetries[docId] = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.relayFrameIfNeeded(docId: docId, isRetry: true)
        }
    }

    /// `acceptsStrippedDocuments` — the caller's connection advertised `blobOmission`, so its
    /// broadcasts may leave out image blobs it already holds. Defaults to false: a peer that never
    /// said so keeps receiving whole documents.
    public func subscribe(docId: String, createIfMissing: Bool = false,
                          acceptsStrippedDocuments: Bool = false,
                          connectionId: UUID? = nil,
                          name: String? = nil,
                          deviceId: String? = nil,
                          baseHash: String? = nil,
                          fileHash: String? = nil,
                          wantBase: Bool = false) async throws -> SubscribeResult {
        var docId = canonicalDocId(docId)
        graceTasks.removeValue(forKey: docId)?.task.cancel()
        let session: DocumentSession
        if let existing = sessions[docId] {
            session = existing
        } else {
            let opened: DocumentSession
            do {
                opened = try DocumentSession(docId: docId, store: store, bufferLimit: config.outboundBufferLimit,
                                        versionWork: versionWork)
            } catch DocumentStoreError.notFound where createIfMissing {
                // Mirror clients push docs the server has never seen: open an
                // in-memory empty session; the first op persists real bytes.
                //
                // This branch deliberately does NOT fetch from holders — pinned by
                // `SubscribeFetchTests.testCreateIfMissingDoesNotFetch`. `createIfMissing` IS the
                // app's create-push, and the subscribing device is itself typically the holder
                // that advertised this docId, so fetching would have the server turn around and
                // ask the very device that is mid-subscribe to supply the content.
                //
                // KNOWN, DEFERRED (M2c-1 review F4 — the "content-less createIfMissing shadow
                // window"): while this empty placeholder session is alive it SHADOWS the fetch
                // path for other readers. `currentBytes` returns the session's empty bytes, so
                // `currentBytesOrFetch` treats the doc as resident and an agent tool reads an
                // EMPTY document instead of pulling the holder's real content.
                //
                // The obvious fix — let `currentBytesOrFetch` ignore an unsaved empty placeholder
                // and fetch instead — is WRONG on its own, and the reason is worth recording:
                // `WriteExpectation.matchBytes` compares against this SESSION's in-memory bytes
                // (see `DocumentSession.submit`), not the store. A tool that read fetched content
                // would then write with `expectedBytes` = that content while the session still
                // holds empty, so every agent write would fail `docChangedDuringOp` with no way
                // to converge — trading a silently-wrong read for a permanently-broken write.
                // Closing F4 therefore requires the placeholder session to ADOPT the fetched
                // bytes (session + store + readers agreeing), which changes what the app's
                // create-push sees on its own subscribe (a non-empty snapshot => the M1.5
                // auto-union path) — a design decision, not a drive-by hardening fix.
                opened = DocumentSession(docId: docId, store: store,
                                         bufferLimit: config.outboundBufferLimit, bytes: Data(),
                                         versionWork: versionWork)
            } catch DocumentStoreError.notFound {
                // M2c-1: the server holds no bytes, but a connected device does — pull them from
                // any holder, PERSIST them (the doc is now an ordinary content doc, and it stays),
                // then open the session normally. With no holders/provider this rethrows notFound.
                opened = try await openSessionFetchingFromHolders(docId: docId)
            }
            // The fetch arm above is the ONLY branch here containing a suspension point, and this
            // actor is REENTRANT: a second concurrent subscribe for the SAME docId can have
            // fetched, opened and registered its own session while we were awaiting. Adopt that
            // winner instead of overwriting it — otherwise the loser's `SubscribeResult.events`
            // is bound to a session nothing ever broadcasts into, so that subscriber silently
            // freezes at its initial snapshot (and `sessionOpened` fires twice for one document).
            // For the two non-fetch branches there is no suspension, so `sessions[docId]` is still
            // nil here and this re-check is a no-op — their behaviour is unchanged.
            //
            // The re-check is CASE-FOLDED, and it re-canonicalises: the spelling was chosen BEFORE
            // the await, so two peers asking for a not-yet-stored document in different spellings
            // (each advertised by a different device, say) both reached here, and an exact-key
            // check let the second register a second session for the same document (round 5,
            // item 7) — the split `canonicalDocId` exists to prevent.
            if let raced = sessionMatching(docId) {
                session = raced.session
                docId = raced.key
            } else {
                session = opened
                sessions[docId] = opened
                emitStatus(docId: docId, kind: "sessionOpened", seq: 0, count: 0)
            }
        }
        // The base lookup is QUEUED FIRST — before `session.subscribe` queues its `delivered` hold
        // move, whose sweep would otherwise release the very version this subscribe names: a device
        // whose only hold on its base V is an old `delivered` (its `baseSaved` never went out, or it
        // saved offline) comes back after nine writes, and its own subscribe swept V before the
        // lookup ran — it took a union. The move also SPARES the named versions (`sparingBase`), so
        // V is still there for as long as nothing else sweeps it.
        let candidates = [fileHash, baseHash].compactMap { $0 }
        let lookupDocId = docId
        let lookup = versionWork.flatMap { work in
            candidates.isEmpty ? nil : work.schedule(lookupDocId) { versions -> (hash: String, bytes: Data)? in
                // IN ORDER until one actually LOADS: a version that cannot be rebuilt (a missing
                // blob) is answered exactly as one the server does not keep, and the next candidate
                // may still be whole.
                for hash in candidates {
                    if let bytes = versions.load(docId: lookupDocId, hash: hash) { return (hash, bytes) }
                }
                return nil
            }
        }
        let result = await session.subscribe(acceptsStrippedDocuments: acceptsStrippedDocuments,
                                             deviceId: deviceId, sparingBase: Set(candidates))
        // Reentrancy: a delete may have ended this session while we awaited it. Registering the
        // token then counted a subscriber no release would ever uncount, so the next session of
        // this docId could never tear down. The document is gone: say so.
        guard sessions[docId] === session else {
            await session.unsubscribe(result.token)
            throw DocumentStoreError.notFound
        }
        // A creating subscribe carries the document's name: label it, unless it already has one —
        // a name is changed only by `renameDoc`, never overwritten by a later subscribe. AFTER the
        // guard above: labelling first left a label behind for a document a racing delete had
        // already removed (and whose label the delete had already dropped).
        // A name that is only the id (a file already renamed to its id) is no label at all.
        if createIfMissing, let name, !Self.isIdItself(name, docId: docId), store.name(of: docId) == nil {
            try? store.setName(name, for: docId)
        }
        tokenDocs[result.token] = (docId, session, connectionId)
        let newCount = counts[docId, default: 0] + 1
        counts[docId] = newCount
        if case .subscribed(_, let seq, _, _, _) = result.snapshot {
            emitStatus(docId: docId, kind: "subscriberCount", seq: seq, count: newCount)
        }
        // `docId` is the canonical spelling here (and the session's own): the version store keys
        // by it verbatim.
        return await withBase(result, lookup: lookup, candidates: candidates, wantBase: wantBase)
    }

    /// The subscribe reply, naming the base version the device asked for when this server keeps it:
    /// the FILE's own version first (after a close push the file IS that version — the most recent
    /// common ancestor there is), else the noted/live base. With `wantBase` the base's bytes ride
    /// along, cut against the snapshot. Anything missing or unusable is simply no base: the device
    /// then takes the union, never a refusal (spec §6).
    private func withBase(_ result: SubscribeResult, lookup: ScheduledVersionJob<(hash: String, bytes: Data)?>?,
                          candidates: [String], wantBase: Bool) async -> SubscribeResult {
        guard let lookup,
              case .subscribed(let id, let seq, .inline(let snapshot), _, _) = result.snapshot,
              !snapshot.isEmpty else { return result }
        let versionWork = self.versionWork, docId = id
        // Off this actor: the lookup rebuilt (and hashed) a whole document on the version queue,
        // and the bundle strips the base against the snapshot, which parses both.
        let reply: ServerMessage? = await Task.detached(priority: .userInitiated) {
            // The lookup runs BEFORE this subscribe's `ensureCurrent`, so a snapshot that was not
            // yet a kept version (a document that predates the store) is not found there. A
            // candidate that IS the snapshot is looked up once more, queued AFTER `ensureCurrent` —
            // so it is confirmed only if that record actually succeeded.
            var found = await lookup.value
            if found == nil, let versionWork,
               let own = candidates.first(where: { $0 == VersionDigest.hex(of: snapshot) }) {
                found = await versionWork.run(docId) { versions in
                    versions.load(docId: docId, hash: own).map { (hash: own, bytes: $0) }
                }
            }
            guard let (chosen, base) = found,
                  let baseDigest = VersionHash.digest(hex: chosen) else { return nil }
            guard wantBase else {
                return .subscribed(docId: id, seq: seq, snapshot: .inline(snapshot), baseHash: chosen)
            }
            let bundle = SnapshotBundle.make(snapshot: snapshot, base: base, baseHash: chosen,
                                             snapshotDigest: Data(SHA256.hash(data: snapshot)),
                                             baseDigest: baseDigest)
            return .subscribed(docId: id, seq: seq, snapshot: .inline(bundle.encoded()),
                               baseHash: chosen, snapshotKind: SnapshotBundleWire.kind)
        }.value
        guard let reply else { return result }
        return SubscribeResult(snapshot: reply, events: result.events, token: result.token)
    }

    /// A device wrote its note: it now bases this document on `versionHash` (spec §2). Moves that
    /// device's `base` hold; an unknown version holds nothing and releases the old one. A document
    /// this server does not have (deleted while the device was away) gets NOTHING — no folder, no
    /// hold (review focus 4).
    public func noteBaseSaved(docId: String, versionHash: String, deviceId: String) {
        guard let versionWork else { return }
        // The session's own key first — that is the spelling its writes were kept under — else the
        // stored spelling. Never the caller's: `.versions/<docId>` is keyed verbatim.
        let canonical = canonicalDocId(docId)
        let docId = sessionMatching(canonical)?.key ?? canonical
        guard ((try? store.exists(docId: docId)) ?? false) || sessions[docId] != nil else { return }
        // Queued behind every record of this document, so a `baseSaved` answering a write's echo
        // finds that write's version kept.
        versionWork.enqueue(docId) { versions in
            if !versions.setHold(docId: docId, deviceId: deviceId, slot: .base, hash: versionHash, now: Date()) {
                ServerLog.verbose("[versions] \(deviceId) based '\(docId)' on \(versionHash.prefix(12)), which is not kept — no base held")
            }
        }
    }

    /// Wait until every version job queued so far for `docId` has run. For tests, which read the
    /// version store directly afterwards.
    func drainVersionWork(docId: String) async {
        await versionWork?.drain(canonicalDocId(docId))
    }

    #if DEBUG
    var versionWorkForTesting: VersionWork? { versionWork }
    #endif

    /// The connections holding a subscription to `docId`'s CURRENT session — the devices that have
    /// the document open. A subscription left on a session a delete already ended does not count.
    ///
    /// A connection that unsubscribed within `SessionConfig.unsubscribeRoutingGrace` still counts:
    /// a device's refetch unsubscribes and resubscribes, and the document is on its screen the
    /// whole time. A connection that has since CLOSED is filtered out by the broker, which only
    /// picks among connections it still has registered.
    public func subscribedConnections(docId: String) -> Set<UUID> {
        let docId = canonicalDocId(docId)
        let now = ContinuousClock.now
        var result = Set<UUID>()
        if var recent = recentlyUnsubscribed[docId] {
            recent = recent.filter { now - $0.value <= config.unsubscribeRoutingGrace }
            recentlyUnsubscribed[docId] = recent.isEmpty ? nil : recent
            result.formUnion(recent.keys)
        }
        guard let session = sessions[docId] else { return result }
        result.formUnion(tokenDocs.values.compactMap { entry in
            entry.docId == docId && entry.session === session ? entry.connectionId : nil
        })
        return result
    }

    /// docId → connections that unsubscribed from it recently, and when. See
    /// `subscribedConnections`. Pruned as it is read; a delete clears the document's entry.
    private var recentlyUnsubscribed: [String: [UUID: ContinuousClock.Instant]] = [:]

    /// The token decides which document and session this was; `docId` is the caller's spelling
    /// and is only checked to name the same document.
    public func unsubscribe(docId: String, token: UUID) async {
        guard let entry = tokenDocs[token],
              entry.docId.lowercased() == docId.lowercased() else { return }
        tokenDocs.removeValue(forKey: token)
        let docId = entry.docId
        let session = entry.session
        if let connectionId = entry.connectionId, sessions[docId] === session {
            recentlyUnsubscribed[docId, default: [:]][connectionId] = ContinuousClock.now
        }
        // A session a delete already ended has no count here any more; its successor's count is
        // not this subscriber's.
        let isCurrent = sessions[docId] === session
        if isCurrent { counts[docId] = max(0, (counts[docId] ?? 1) - 1) }
        await session.unsubscribe(token)
        guard isCurrent else { return }
        let seq = await session.seq
        guard sessions[docId] === session else { return }
        let remaining = counts[docId] ?? 0
        emitStatus(docId: docId, kind: "subscriberCount", seq: seq, count: remaining)
        if remaining == 0 && (watcherCounts[docId] ?? 0) == 0 {
            scheduleGraceTeardown(docId: docId)
        } else if remaining == 0 {
            // The device that was rendering this document's frames has just closed it. Its last
            // frame may predate its close push, and from here nobody renders unless asked — so
            // the relay takes over exactly where a subscriber's own frames stop.
            ServerLog.verbose("[relay] the last subscriber left '\(docId)' with \(watcherCounts[docId] ?? 0) watcher(s)")
            await relayFrameIfNeeded(docId: docId)
        }
    }

    /// Delete a document from the server: its stored bytes, its live session, and its holder
    /// index entry. Throws `DocumentStoreError.notFound` if the server holds neither content nor
    /// an advertisement for it.
    ///
    /// Deliberately NOT guarded by a `WriteExpectation` the way writes are — the user asked for
    /// the document to be gone, so a write that landed a moment before does not make the request
    /// stale. Equally deliberately, NOTHING is retained afterwards: no tombstone, no deleted-id
    /// list. A device that still holds a copy may re-advertise or re-push it and bring it back,
    /// which is accepted behaviour rather than a bug to design against.
    public func deleteDoc(docId: String) async throws {
        let docId = canonicalDocId(docId)
        let hadContent = (try? store.exists(docId: docId)) ?? false
        let hadAdvertisement = liveIndexEntry(docId) != nil
        guard hadContent || hadAdvertisement else { throw DocumentStoreError.notFound }

        // With a live session the delete happens INSIDE it, serialised after any save it is
        // making — deleting from here raced that save, which could land last and re-create the
        // file (review finding 19). Everything keyed by this docId is cleared in THIS turn,
        // before the await: a subscribe that opens a fresh session meanwhile owns the keys after
        // it, and clearing them later would wipe that session's counts.
        let wanted = docId.lowercased()
        // Drop the advertisement so the deleting device's own browser does not keep showing the
        // document as a remote row until the next advertisement refresh. A device that still holds
        // it re-advertises on its next push, which is the accepted resurrection path.
        let holders = liveIndexEntry(docId)?.holders.sorted() ?? []
        for key in liveIndex.keys where key.lowercased() == wanted { liveIndex.removeValue(forKey: key) }
        recentlyUnsubscribed.removeValue(forKey: docId)
        let session = sessions.removeValue(forKey: docId)
        if session != nil {
            counts.removeValue(forKey: docId)
            watcherCounts.removeValue(forKey: docId)
            graceTasks.removeValue(forKey: docId)?.task.cancel()
            emitStatus(docId: docId, kind: "sessionClosed", seq: nil, count: 0)
        }
        if let session {
            try await session.deleteFromStore()
        } else if hadContent {
            try store.delete(docId: docId)
            versionWork?.enqueue(docId) { [docId] versions in versions.removeAll(docId: docId) }
        } else {
            // Advertised only: no bytes to trash, but a `renameDoc` label may be stored — and a
            // label outranks every later advertisement, so left behind it would name whatever is
            // next advertised under this id with the deleted document's name.
            store.removeName(for: docId)
        }
        ServerLog.verbose("[live-index] \(Self.stamp()) deleteDoc \(docId): hadContent=\(hadContent) holders=\(holders)")

        // Unconditionally, and NOT folded into the branch above: a document with no live session
        // is the ordinary case for an agent `delete_doc`, and emitting only `sessionClosed` there
        // would tell status listeners nothing — a browser watching this channel would keep showing
        // the row until something else made it re-fetch.
        emitStatus(docId: docId, kind: "docDeleted", seq: nil, count: 0)
        await documentDeletedHandler?(docId)
    }

    /// Register a viewer. Opens the session from the store if needed (no
    /// createIfMissing analog — you can't watch a doc that doesn't exist).
    public func watch(docId: String, framePx: Int? = nil) async throws -> WatchResult {
        var docId = canonicalDocId(docId)
        graceTasks.removeValue(forKey: docId)?.task.cancel()
        let session: DocumentSession
        if let existing = sessions[docId] {
            session = existing
        } else {
            let opened: DocumentSession
            do {
                opened = try DocumentSession(docId: docId, store: store, bufferLimit: config.outboundBufferLimit,
                                        versionWork: versionWork)
            } catch DocumentStoreError.notFound {
                // The document a user reaches for first is one the DEVICE holds and has not opened
                // during this server's life: advertised, on the overview, and not in the store.
                // `subscribe` has pulled such a document from its holder since M2c-1; `watch` threw
                // `notFound` here instead, the page received a silent `unknownDoc`, no watcher was
                // registered, and the relay built for exactly this document never ran — so the
                // viewer sat on the 256 px thumbnail with the device's dot green (2026-09-07).
                opened = try await openSessionFetchingFromHolders(docId: docId)
            }
            // The fetch arm suspends and this actor is reentrant — a second watch or a subscribe
            // may have registered a session meanwhile, in any spelling; adopt it (see `subscribe`).
            if let raced = sessionMatching(docId) {
                session = raced.session
                docId = raced.key
            } else {
                session = opened
                sessions[docId] = opened
                emitStatus(docId: docId, kind: "sessionOpened", seq: 0, count: 0)
            }
        }
        let result = await session.watch(framePx: framePx)
        guard sessions[docId] === session else {   // deleted meanwhile — see `subscribe`
            await session.unwatch(result.token)
            throw DocumentStoreError.notFound
        }
        tokenWatchDocs[result.token] = (docId, session)
        watcherCounts[docId, default: 0] += 1
        await relayFrameIfNeeded(docId: docId)
        return result
    }

    public func unwatch(docId: String, token: UUID) async {
        guard let entry = tokenWatchDocs[token],
              entry.docId.lowercased() == docId.lowercased() else { return }
        tokenWatchDocs.removeValue(forKey: token)
        let docId = entry.docId
        let session = entry.session
        let isCurrent = sessions[docId] === session   // see `unsubscribe`
        if isCurrent { watcherCounts[docId] = max(0, (watcherCounts[docId] ?? 1) - 1) }
        await session.unwatch(token)
        guard isCurrent, sessions[docId] === session else { return }
        if (watcherCounts[docId] ?? 0) == 0 && (counts[docId] ?? 0) == 0 {
            scheduleGraceTeardown(docId: docId)
        }
    }

    /// Returns false when the doc has no live session (frame dropped).
    /// `atSeq` is the seq of the bytes the device rendered, when it says so — the frame is then
    /// stamped with it rather than with whatever seq is current on arrival (review finding 25: a
    /// render that finished after a write was labelled as showing that write). Nil keeps the
    /// arrival seq, which is all an older sender could offer.
    public func submitFrame(docId: String, bytes: Data, canvasRect: [Double]?,
                            atSeq: Int? = nil) async -> Bool {
        let docId = canonicalDocId(docId)
        guard let session = sessions[docId] else { return false }
        await session.submitFrame(bytes: bytes, canvasRect: canvasRect, atSeq: atSeq)
        return true
    }

    public func latestFrame(docId: String) async -> (png: Data, seq: Int, receivedAt: Date, canvasRect: [Double]?, px: Int)? {
        let docId = canonicalDocId(docId)
        guard let session = sessions[docId] else { return nil }
        return await session.latestFrame
    }

    /// `submitter` is the writer's own subscription token, when it has one. It is used for a single
    /// decision — whether a stripped broadcast is worth building — because a writer ignores the echo
    /// of its own op.
    /// `receivedAt` is when the write arrived at the server, from whoever took it off the socket.
    /// It travels down untouched so the session can report how long it WAITED — see
    /// `DocumentSession.submit`, which is already past the wait by the time it runs.
    public func submit(
        docId: String, opId: String, payload: OpPayload, expectation: WriteExpectation = .none,
        submitter: UUID? = nil, receivedAt: ContinuousClock.Instant? = nil,
        writer: String? = nil, holderDeviceId: String? = nil
    ) async -> SubmitOutcome {
        let docId = canonicalDocId(docId)
        guard let session = sessions[docId] else {
            return .rejected(.reject(docId: docId, opId: opId, reason: "notSubscribed", seq: 0))
        }
        let outcome = await session.submit(opId: opId, payload: payload,
                                           expectation: expectation, submitter: submitter,
                                           receivedAt: receivedAt, writer: writer,
                                           holderDeviceId: holderDeviceId)
        // The status event uses the seq the write itself returned — a
        // separate `await session.seq` read here could observe a LATER
        // racing write's seq (see SubmitOutcome).
        if case .accepted(let seq) = outcome {
            emitStatus(docId: docId, kind: "docUpdated", seq: seq, count: counts[docId] ?? 0)
            await relayFrameIfNeeded(docId: docId)
        }
        return outcome
    }

    /// Write path for callers with no subscription of their own (MCP tools):
    /// opens (or, with `createIfMissing`, creates) a session on demand if the
    /// doc has no live session, then delegates to `submit` so the write goes
    /// through the exact same seq-assignment/store-write/broadcast path as an
    /// app push. A freshly opened session has no subscribers, so grace
    /// teardown is scheduled immediately — otherwise it would leak forever.
    /// A session that was already live (has real subscribers/watchers) is
    /// left completely alone; only the absent-session branch runs.
    /// `writer` defaults to `agent` because this IS the agent path — the doc comment above says so,
    /// and every caller is an MCP tool. It carries no arrival instant, deliberately: opening a
    /// session can load a document from disk, and counting that as queue wait would report an
    /// inflated one.
    public func submitOpeningSession(
        docId: String, createIfMissing: Bool, opId: String, payload: OpPayload,
        expectation: WriteExpectation = .none, writer: String = "agent"
    ) async -> SubmitOutcome {
        let docId = canonicalDocId(docId)
        if sessions[docId] == nil {
            let session: DocumentSession
            do {
                session = try DocumentSession(docId: docId, store: store, bufferLimit: config.outboundBufferLimit,
                                        versionWork: versionWork)
            } catch DocumentStoreError.notFound where createIfMissing {
                session = DocumentSession(docId: docId, store: store,
                                          bufferLimit: config.outboundBufferLimit, bytes: Data(),
                                         versionWork: versionWork)
            } catch {
                return .rejected(.reject(docId: docId, opId: opId, reason: "unknownDoc", seq: 0))
            }
            sessions[docId] = session
            emitStatus(docId: docId, kind: "sessionOpened", seq: 0, count: 0)
            scheduleGraceTeardown(docId: docId)
        }
        // The freshly-opened session's `bytes` are the store's current
        // content (loaded synchronously above), so `.matchBytes` still
        // compares against live content at write time here — no separate
        // pre-check needed. `.absent` reads the store directly (see
        // `DocumentSession.submit`), so it's equally correct on this
        // just-opened session.
        return await submit(docId: docId, opId: opId, payload: payload, expectation: expectation,
                            writer: writer)
    }

    /// Live session bytes when a session is open, else the store's on-disk
    /// copy. `nil` only when neither exists (unknown doc).
    public func currentBytes(docId: String) async -> Data? {
        let docId = canonicalDocId(docId)
        if let live = await sessions[docId]?.currentBytes {
            return live
        }
        return try? store.load(docId: docId)
    }

    /// Resident bytes if present; otherwise, for a content-less doc that a connected device
    /// holds, pull them via the SAME `fetchFromHolders` relay a subscribe uses, PERSIST them
    /// (promoting the doc to ordinary server content, which then stays), and return them. Nil only
    /// when there is nothing here and no holder can supply it. This is the ONE fetch path shared by
    /// the transparent tool reads and the explicit `fetch_doc` tool — never a second mechanism.
    public func currentBytesOrFetch(docId: String) async -> Data? {
        let docId = canonicalDocId(docId)
        // An EMPTY `createIfMissing` placeholder is not content — it is a slot the app opened
        // moments before pushing (M2c-1 review F4). Treating it as resident is what made an agent
        // read a BLANK document while a holder had the real thing, and it disagreed with
        // `/api/docs`, which kept reporting the doc `hasContent: false` (fetchable) because nothing
        // was durable. `store.exists` is what tells a placeholder from a genuinely-empty SAVED doc;
        // a session's in-memory bytes cannot.
        //
        // Two honest consequences of fetching here, both narrow (this only fires when an agent
        // reads inside the app's create window) and neither a loss:
        //  - The holder is often the SAME device that just opened the doc, and `provideContent`
        //    serves its FILE — so the promoted bytes can be that device's own slightly-older disk
        //    state. The app's create-push then meets durable content and reroutes into the M1.5
        //    union, which is additive: an element the user deleted since the last save can come
        //    back, with the auto-merge notice, on a document they had open alone.
        //  - That reroute is guaranteed only for the INITIAL create-push, which is the one that
        //    carries expect-absent. A later (or retried) push carries no expectation and simply
        //    overwrites the promoted bytes — no loss, since the holder still has its own copy and
        //    reconciles on its next subscribe, but do not read the reroute as a general rule.
        let placeholder = await isEmptyPlaceholder(docId: docId)
        if !placeholder, let resident = await currentBytes(docId: docId) { return resident }
        // From here a placeholder must never be worse off than before: every failure path below
        // falls back to it, so a doc mid-creation still reads as the empty doc it is rather than
        // turning a working call into `unknownDoc`.
        guard liveIndexEntry(docId) != nil else { return await currentBytes(docId: docId) }
        guard let bytes = try? await fetchFromHolders(docId: docId) else {
            return await currentBytes(docId: docId)
        }
        // A concurrent writer may have landed content while we were fetching — the same reentrancy
        // window `subscribe`'s own notFound branch guards. Persisting our now-possibly-stale fetch
        // would silently revert it on disk, invisible until the session recycles and reloads.
        // Whatever is here now is authoritative: return it and save nothing.
        //
        // Both halves matter (M2c-1 review F5). A concurrent SUBSCRIBE leaves a live session…
        // (`!isEmpty`, so the placeholder we are fetching FOR doesn't count as a racing writer and
        // discard the very fetch it triggered — a real write is never empty.)
        if let live = await sessions[docId]?.currentBytes, !live.isEmpty { return live }
        // …and a concurrent PROMOTION leaves none — but the two promotion cases now diverge, so
        // they are handled separately below:
        //
        // (a) A LIVE session (necessarily the empty placeholder we fetched for, since a non-empty
        //     one returned just above): promote THROUGH it. The session persists and adopts in one
        //     of ITS actor turns, so the store write is serialized against `submit` and the
        //     session's bytes — what `.matchBytes` compares against — can never disagree with the
        //     file. Writing the store from HERE instead would race the app's create-push writing
        //     the same docId from the session actor, and `.atomic` renames after writing the whole
        //     file: with a multi-MB document the loser's rename can land last, silently discarding
        //     an already-`accepted` write. It returns the authoritative bytes, so a write that beat
        //     us is handed back rather than a fetch we already know is stale.
        if let session = sessions[docId] { return await session.adoptIfEmpty(bytes: bytes) }
        // (b) NO session — `currentBytesOrFetch` writes straight to the store and opens none, and a
        //     session that wrote and then grace-tore-down is the same observable state (bytes on
        //     disk, `sessions[docId] == nil`). A session-only re-check is blind to both and would
        //     clobber the newer bytes with our stale fetch, so consult the store (M2c-1 review F5).
        //
        //     Atomicity holds HERE for the original reason: the `sessions[docId]?` chain above
        //     short-circuits with NO suspension when no session exists, `store.load`/`save` are
        //     synchronous, and with no session there is no other writer for this docId (every write
        //     reaches the store through a `DocumentSession`, and opening one requires this actor) —
        //     so check-through-save is one uncontended actor turn.
        if let durable = try? store.load(docId: docId) { return durable }
        try? saveFetched(docId: docId, bytes: bytes)
        return bytes
    }

    /// Persists bytes fetched from a holder, LABELLED with the name the document was advertised
    /// under. A stored document without a label lists as its id, so without this an agent that had
    /// just read a document by name could not find it by that name again, and a device's connect
    /// prologue read the id as the document's new name and renamed the user's file to a UUID —
    /// until the device's next advertisement happened to restore the label. A label the document
    /// already has is kept: a name changes only through `renameDoc`.
    private func saveFetched(docId: String, bytes: Data) throws {
        try store.save(docId: docId, bytes: bytes)
        if store.name(of: docId) == nil, let name = liveIndexEntry(docId)?.name, !Self.isIdItself(name, docId: docId) {
            try? store.setName(name, for: docId)
        }
    }

    /// True when the only thing here is an EMPTY session with nothing durable behind it — the
    /// `createIfMissing` placeholder the app opens just before pushing. `store.exists` is the
    /// discriminator: a genuinely-empty SAVED document is real content and must NOT be treated
    /// as a placeholder (it would trigger a pointless fetch that could overwrite it).
    private func isEmptyPlaceholder(docId: String) async -> Bool {
        guard let live = await sessions[docId]?.currentBytes, live.isEmpty else { return false }
        return (try? store.exists(docId: docId)) != true
    }

    public func subscribeStatus() -> (events: AsyncStream<ServerMessage>, token: UUID) {
        let token = UUID()
        let (stream, continuation) = AsyncStream<ServerMessage>.makeStream(
            bufferingPolicy: .bufferingOldest(config.outboundBufferLimit))
        statusSubscribers[token] = continuation
        return (stream, token)
    }

    public func unsubscribeStatus(_ token: UUID) {
        statusSubscribers.removeValue(forKey: token)?.finish()
    }

    /// Tells every status subscriber that an agent is at work (`AgentWorkSignal`): a device keeps
    /// its screen on for a while from each one it hears. Names no document.
    public func announceAgentWork() {
        emitStatus(docId: "", kind: AgentWorkSignal.statusKind, seq: nil, count: nil)
    }

    /// Browsers watching `docId` right now. Lets a test wait for a watch to be registered
    /// instead of sleeping a fixed time.
    func watcherCount(docId: String) -> Int { watcherCounts[docId] ?? 0 }

    public func liveInfo() async -> [String: LiveDocInfo] {
        var info: [String: LiveDocInfo] = [:]
        for (docId, session) in sessions {
            info[docId] = LiveDocInfo(seq: await session.seq, subscriberCount: counts[docId] ?? 0)
        }
        return info
    }

    /// The WS twin of the REST listing: store contents + live session info, plus the live
    /// index's metadata-only documents. Content ALWAYS beats metadata — a docId with real
    /// bytes is reported hasContent:true and is never duplicated by an advertisement.
    /// When each stored document was first stored here, by id (`DocumentStore.creationDates`).
    /// Beside the listing, not in it: `DocListEntry` is a wire type, and this is the agent's.
    public func creationDates() -> [String: Date] { store.creationDates() }
    /// The last seq each document reached (B6, S19) — `list_docs`' `revision`.
    public func revisions() -> [String: Int] { store.revisions() }

    public func listDocuments() async throws -> [DocListEntry] {
        let live = await liveInfo()
        var entries = try store.list().map { info in
            DocListEntry(
                id: info.docId,
                name: listedName(stored: info),
                sizeBytes: info.sizeBytes,
                modifiedAt: info.modifiedAt,
                seq: live[info.docId]?.seq,
                subscriberCount: live[info.docId]?.subscriberCount,
                hasContent: true)
        }
        // Case-insensitively: a device advertising `rainfall` names the stored `Rainfall`.
        let contentIds = Set(entries.map { $0.id.lowercased() })
        for (docId, entry) in liveIndex where !contentIds.contains(docId.lowercased()) {
            entries.append(DocListEntry(
                id: docId, name: store.name(of: docId) ?? entry.name, sizeBytes: entry.sizeBytes, modifiedAt: entry.modifiedAt,
                seq: nil, subscriberCount: nil, hasContent: false))
        }
        return entries.sorted { $0.id < $1.id }
    }

    /// The name a stored document lists under: its label, else the name a device advertised it
    /// with, and its id only when neither exists. **No listing may show the id while a name is
    /// known**, because a device's connect prologue reads the listing before that device has
    /// advertised and takes a changed name for a rename made elsewhere — an id there renamed the
    /// user's file to a UUID, and that device then advertised the UUID stem as the name.
    /// (`StoredDocInfo.name` falls back to the id itself when there is no label.)
    private func listedName(stored info: StoredDocInfo) -> String {
        if info.labelled { return info.name }
        if let advertised = liveIndexEntry(info.docId)?.name, !Self.isIdItself(advertised, docId: info.docId) {
            return advertised
        }
        return info.name
    }

    /// Whether `name` is just the document's id (in any letter case) — what a device advertises
    /// for a file that was already renamed to its id. Never a label worth keeping.
    static func isIdItself(_ name: String, docId: String) -> Bool {
        name.caseInsensitiveCompare(docId) == .orderedSame
    }

    /// M2c-1: fold a connected device's advertisements into the live index. Multiple devices
    /// advertising the same docId UNION (holders accumulate); where their metadata differs the
    /// NEWEST `modifiedAt` is displayed. An advertisement from a device that sent no `deviceId`
    /// is ignored — it could never be selected to serve a fetch, so indexing it would list a
    /// document nobody can produce.
    public func applyAdvertisements(_ ads: [DocAdvertisement], connectionId: UUID, deviceId: String?) {
        guard let deviceId else { return }
        ServerLog.verbose("[live-index] \(Self.stamp()) advertise from \(deviceId): \(ads.map(\.docId).sorted())")
        let before = liveIndex
        // Track this connection as live for its device, so a LATER close of a DIFFERENT (stale)
        // connection for the same device can't wipe its advertisements (`removeConnection` below).
        deviceConnections[deviceId, default: []].insert(connectionId)
        // A batch is that device's COMPLETE current set (`advertiseLocalDocs` gathers every
        // syncEnabled local doc), so REPLACE its previous contribution rather than accumulating.
        // Accumulating would keep listing a document the device has since deleted or marked
        // local-only, and would keep offering that device as a fetch source for it — a stale
        // holder that sorts first is asked first and burns the full device timeout.
        dropDeviceFromHolders(deviceId)
        var unlabelled: [DocAdvertisement] = []
        for ad in ads {
            // A LABEL (set by `renameDoc`, a creating subscribe, or stored) wins over the name a
            // device advertises: a device offline across a rename, one holding a locally suffixed
            // "Plan 1", or one whose case-only rename failed re-advertises its OWN stem on every
            // connect, and taking that would revert the rename for everybody. An advertisement
            // only fills a missing label.
            let label = store.name(of: ad.docId)
            if label == nil, !Self.isIdItself(ad.name, docId: ad.docId) { unlabelled.append(ad) }
            if var existing = liveIndex[ad.docId] {
                existing.holders.insert(deviceId)
                if let label { existing.name = label }
                if ad.modifiedAt >= existing.modifiedAt {
                    if label == nil { existing.name = ad.name }
                    existing.sizeBytes = ad.sizeBytes
                    existing.modifiedAt = ad.modifiedAt
                    existing.thumbnail = ad.thumbnail
                }
                liveIndex[ad.docId] = existing
            } else {
                liveIndex[ad.docId] = LiveDocEntry(
                    name: label ?? ad.name, sizeBytes: ad.sizeBytes, modifiedAt: ad.modifiedAt,
                    thumbnail: ad.thumbnail, holders: [deviceId])
            }
        }
        // A STORED document without a label takes the advertised name — what restores the labels
        // after `.names.json` was lost. A labelled document keeps its label: a name changes only
        // through `renameDoc`.
        // The stored ids are listed ONCE for the batch — per advertisement it was a directory
        // listing per document, O(N²) on this actor for a device advertising a large library.
        if !unlabelled.isEmpty, let stored = try? store.list().map(\.docId) {
            let exact = Set(stored)
            var folded: [String: String] = [:]
            for id in stored.sorted() where folded[id.lowercased()] == nil { folded[id.lowercased()] = id }
            for ad in unlabelled {
                guard let docId = exact.contains(ad.docId) ? ad.docId : folded[ad.docId.lowercased()],
                      store.name(of: docId) == nil else { continue }
                try? store.setName(ad.name, forStoredId: docId)
            }
        }
        announceLiveIndexChange(from: before)
    }

    /// M2c-1: a connection closed. Its device's documents disappear from the index only when
    /// this was the device's LAST live connection — a reconnect (a fresh connection for the same
    /// device) races the old socket's close, and pruning by deviceId alone would let that stale
    /// close wipe the live connection's advertisements until it happened to re-advertise.
    public func removeConnection(connectionId: UUID, deviceId: String) {
        guard var live = deviceConnections[deviceId] else { return }
        let before = liveIndex
        live.remove(connectionId)
        if live.isEmpty {
            deviceConnections.removeValue(forKey: deviceId)
            dropDeviceFromHolders(deviceId)
        } else {
            deviceConnections[deviceId] = live
        }
        announceLiveIndexChange(from: before)
    }

    /// Tell status listeners that the metadata-only half of the listing moved.
    ///
    /// **Without this a device could connect, advertise its whole library, and nobody was told.**
    /// `/api/docs` and `listDocs` both merge the live index, so the new rows were there to be
    /// read — but the web page re-renders only on a `statusEvent`, and the app's browser refetches
    /// only on one, so both kept showing the listing from before the device arrived. What made
    /// them appear was OPENING a document: that pushes, which emits `docUpdated`, which re-listed
    /// everything including the advertisements. Reported as "the document list only appeared after
    /// opening a document in the app" (Josef, 2026-08-08).
    ///
    /// Gated on the index having ACTUALLY changed, by value: `advertiseLocalDocs` re-sends a
    /// device's complete set on every connect and on every local file change, and each event costs
    /// every listener a full re-listing — so a re-advertisement of an identical set must be silent.
    ///
    /// ONE event for the batch rather than one per document, with an empty `docId`: a device with
    /// a large library would otherwise emit an event per document into a bounded outbound buffer,
    /// and no listener uses the id — both of them re-list the lot. `kind` is deliberately its own
    /// value and not `docUpdated`: no document's CONTENT moved, and a listener that caches per-doc
    /// previews by `modifiedAt` would be told to throw them away for nothing.
    private func announceLiveIndexChange(from before: [String: LiveDocEntry]) {
        guard liveIndex != before else { return }
        emitStatus(docId: "", kind: "docsAdvertised", seq: nil, count: nil)
    }

    /// Remove `deviceId` from every holder set, dropping any entry whose last holder just left.
    /// Pure index surgery — does NOT touch `deviceConnections` (the caller owns that bookkeeping).
    private func dropDeviceFromHolders(_ deviceId: String) {
        for (docId, var entry) in liveIndex {
            guard entry.holders.remove(deviceId) != nil else { continue }
            if entry.holders.isEmpty {
                liveIndex.removeValue(forKey: docId)
            } else {
                liveIndex[docId] = entry
            }
        }
    }

    public func liveDocs() -> [String: LiveDocEntry] { liveIndex }

    // MARK: - names (labels)

    /// A document's name is a LABEL: renaming changes it here and on every device (each renames its
    /// own file), and changes nothing else — content, versions and subscriptions stay as they are.
    /// Every status subscriber is told, the renaming device included: two devices renaming at once
    /// then both end on the name applied last here, because everyone hears the renames in this order.
    public func renameDoc(docId: String, name: String) async throws {
        let docId = canonicalDocId(docId)
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { throw DocumentStoreError.invalidDocId }
        let stored = (try? store.exists(docId: docId)) ?? false
        let advertised = liveIndexEntry(docId) != nil
        guard stored || advertised || sessions[docId] != nil else { throw DocumentStoreError.notFound }
        try store.setName(label, for: docId)
        for key in liveIndex.keys where key.lowercased() == docId.lowercased() {
            liveIndex[key]?.name = label
        }
        broadcastToStatusSubscribers(.docRenamed(docId: docId, name: label))
    }

    /// Label a document an agent is about to create (the create itself is an ordinary submit).
    public func labelDocument(docId: String, name: String) {
        try? store.setName(name, for: canonicalDocId(docId))
    }

    public func resolveDocRef(_ ref: String) async -> DocRefResolution {
        // An id always wins over a name (`DocRefResolver`), so an EXACT id hit needs no listing —
        // and that is every call from an agent holding an id, or on an open document.
        if sessions[ref] != nil || store.storesExactly(docId: ref) { return .id(ref) }
        var candidates = ((try? await listDocuments()) ?? []).map {
            DocRefCandidate(id: $0.id, name: $0.name, modifiedAt: $0.modifiedAt)
        }
        // A session with nothing stored yet (a create in flight) is a document too.
        for id in sessions.keys where !candidates.contains(where: { $0.id == id }) {
            candidates.append(DocRefCandidate(id: id, name: store.name(of: id) ?? id, modifiedAt: Date()))
        }
        return DocRefResolver.resolve(ref, among: candidates)
    }

    public func liveEntry(docId: String) -> LiveDocEntry? { liveIndexEntry(canonicalDocId(docId)) }

    /// Try each holder in turn until one hands over the bytes. Holders are equal — there is no
    /// origin — so a failure (offline, doc deleted, timeout) just moves to the next. Throws the
    /// LAST error when every holder fails.
    ///
    /// M2c-1 review F9 — the walk is bounded by `config.fetchTotalTimeout`. Each individual
    /// attempt is already bounded (the broker's `strokeOpTimeout`), but the holders are tried
    /// SEQUENTIALLY, so N stale holders otherwise cost N x that timeout on ONE subscribe or agent
    /// tool call. The budget is checked BEFORE starting each attempt: an attempt already in flight
    /// is never abandoned (cancelling it would leave the device's reply unclaimed for a request the
    /// broker still has in flight), so the honest worst case is the budget plus one attempt. The
    /// deadline is computed per CALL — never stored on the entry — so a doc whose fetch timed out
    /// once is fully retryable later.
    static func stamp() -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: Date())
    }

    /// Opens a session for a document the store LACKS by pulling its bytes from a holder — the one
    /// branch `subscribe` and `watch` share. Returns a session that is NOT yet registered in
    /// `sessions` unless one raced in, in which case that one is returned and the caller adopts it.
    private func openSessionFetchingFromHolders(docId: String) async throws -> DocumentSession {
        let bytes = try await fetchFromHolders(docId: docId)
        // Re-check BEFORE persisting. This fetch is the only suspension point in the callers,
        // and the actor is REENTRANT: another subscribe or watch for this docId may already have
        // saved, opened and registered a session — which may since have accepted writes. Writing
        // our fetched (by now possibly stale) bytes here would silently revert those on disk,
        // invisible until the session recycles and reloads from the store. An adopting caller
        // must therefore persist nothing at all. Nothing below suspends, so once these checks
        // pass the save/open sequence completes without further reentrancy.
        if let raced = sessionMatching(docId) { return raced.session }
        // …and a session is not the only thing that can have landed content while we awaited: a
        // writer may have opened a session, written, and then had it GRACE TORN DOWN, leaving
        // durable bytes with NO session behind them (the same store-only state
        // `currentBytesOrFetch`'s own re-check guards). Relying on `gracePeriod` outlasting the
        // fetch would be a config coupling, not a guarantee — and with the F9 budget the
        // worst-case fetch (budget + one attempt) can legitimately approach it. So consult the
        // durable truth: if anything is stored now it WINS, and opening from the store loads it.
        if (try? store.exists(docId: docId)) != true {
            try saveFetched(docId: docId, bytes: bytes)
        }
        return try DocumentSession(docId: docId, store: store, bufferLimit: config.outboundBufferLimit,
                                        versionWork: versionWork)
    }

    private func fetchFromHolders(docId: String) async throws -> Data {
        guard let contentProvider, let entry = liveIndexEntry(docId), !entry.holders.isEmpty else {
            throw DocumentStoreError.notFound
        }
        if let existing = inFlightFetches[docId] { return try await existing.value }

        let holders = entry.holders.sorted()
        ServerLog.verbose("[live-index] \(Self.stamp()) fetchFromHolders \(docId): holders=\(holders)")
        let deadline = ContinuousClock.now.advanced(by: config.fetchTotalTimeout)
        let task = Task<Data, Error> {
            var lastError: Error = DocumentStoreError.notFound
            for holder in holders {
                // Spend no more of the caller's time once the budget is gone. The guard is
                // `now < deadline`, so a zero/negative budget refuses even the first attempt.
                guard ContinuousClock.now < deadline else {
                    lastError = ContentFetchError.budgetExhausted
                    break
                }
                do {
                    let bytes = try await contentProvider(docId, holder)
                    // Never persist an empty payload. A holder that returns 0 bytes (a truncated
                    // or corrupt local file) would otherwise be saved and reported hasContent:true
                    // FOREVER — permanently shadowing every real holder's copy, with no eviction.
                    // Treat it as a failure and try the next holder instead.
                    guard !bytes.isEmpty else { lastError = DocumentStoreError.notFound; continue }
                    return bytes
                } catch { lastError = error }
            }
            throw lastError
        }
        inFlightFetches[docId] = task
        defer { inFlightFetches.removeValue(forKey: docId) }
        return try await task.value
    }

    private func scheduleGraceTeardown(docId: String) {
        graceTasks[docId]?.task.cancel()
        let graceId = UUID()
        let task = Task { [gracePeriod = config.gracePeriod] in
            try? await Task.sleep(for: gracePeriod)
            guard !Task.isCancelled else { return }
            await self.tearDownIfIdle(docId: docId, graceId: graceId)
        }
        graceTasks[docId] = (graceId, task)
    }

    /// Tears down only if this invocation belongs to the CURRENTLY registered
    /// grace task. A resubscribe removes the registration on the actor, so a
    /// stale task that already passed its cancellation check fails this guard.
    /// The guard and the teardown run in one actor turn (no suspension), so
    /// no subscribe can interleave between check and mutation.
    private func tearDownIfIdle(docId: String, graceId: UUID) {
        guard graceTasks[docId]?.id == graceId else { return }
        guard (counts[docId] ?? 0) == 0, (watcherCounts[docId] ?? 0) == 0 else {
            graceTasks.removeValue(forKey: docId)
            return
        }
        sessions.removeValue(forKey: docId)
        counts.removeValue(forKey: docId)
        watcherCounts.removeValue(forKey: docId)
        graceTasks.removeValue(forKey: docId)
        emitStatus(docId: docId, kind: "sessionClosed", seq: nil, count: 0)
    }

    private func emitStatus(docId: String, kind: String, seq: Int?, count: Int?) {
        broadcastToStatusSubscribers(.statusEvent(
            payload: StatusPayload(docId: docId, kind: kind, seq: seq, subscriberCount: count)))
    }

    /// Every status subscriber, in the order this actor produces the messages. A subscriber whose
    /// bounded buffer overflowed is dropped (its stream finished), exactly as for status events.
    private func broadcastToStatusSubscribers(_ message: ServerMessage) {
        for (token, continuation) in statusSubscribers {
            switch continuation.yield(message) {
            case .dropped, .terminated:
                statusSubscribers.removeValue(forKey: token)?.finish()
            default:
                break
            }
        }
    }
}
