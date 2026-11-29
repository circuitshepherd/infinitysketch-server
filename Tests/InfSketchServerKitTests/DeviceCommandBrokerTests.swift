import Foundation
import Crypto
import Testing
import InfSketchWire
@testable import InfSketchServerKit

/// Tiny test helper: captures ServerMessages handed to a `register(...)`
/// send closure (which itself is synchronous, so callers `Task { await
/// sent.set(msg) }` into it) and lets the test await the first one with a
/// bounded poll — mirrors the `for _ in 0..<50 { ...; try await
/// Task.sleep(for: .milliseconds(10)) }` idiom used throughout
/// WSAdapterTests for awaiting async effects.
private actor SentBox {
    private var messages: [ServerMessage] = []

    func set(_ message: ServerMessage) {
        messages.append(message)
    }

    func all() -> [ServerMessage] { messages }

    /// Returns the first captured message, polling briefly if none has
    /// landed yet. `nil` if nothing arrives within the budget.
    func awaitMessage() async -> ServerMessage? {
        for _ in 0..<50 {
            if let first = messages.first { return first }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return messages.first
    }
}

@Suite struct DeviceCommandBrokerTests {
    @Test func noConnectionThrowsNoDevice() async {
        let broker = DeviceCommandBroker()
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.noDeviceAvailable) {
            _ = try await broker.requestCreation(docId: "D")
        }
    }

    @Test func successRoundTrip() async throws {
        let broker = DeviceCommandBroker()
        let sent = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["createDoc"]) { msg in Task { await sent.set(msg) } }
        async let result = broker.requestCreation(docId: "D")
        let request = try #require(await sent.awaitMessage())
        guard case .createDocRequest(let rid, "D") = request else { Issue.record("wrong msg"); return }
        await broker.handleReply(requestId: rid, bytes: Data("T".utf8), failureReason: nil)
        #expect(try await result == Data("T".utf8))
    }

    @Test func failureReplyThrowsDeviceFailed() async throws {
        let broker = DeviceCommandBroker()
        let sent = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["createDoc"]) { msg in Task { await sent.set(msg) } }
        // `#expect(throws:)`'s closure can't capture an `async let`, so run
        // the call on a plain Task (a Sendable value, capturable normally).
        let task = Task { try await broker.requestCreation(docId: "D") }
        let request = try #require(await sent.awaitMessage())
        guard case .createDocRequest(let rid, "D") = request else { Issue.record("wrong msg"); return }
        await broker.handleReply(requestId: rid, bytes: nil, failureReason: "boom")
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.deviceFailed("boom")) {
            _ = try await task.value
        }
    }

    @Test func timeoutThrowsDeviceTimeout() async {
        let broker = DeviceCommandBroker(createTimeout: .milliseconds(50))
        await broker.register(connectionId: UUID(), capabilities: ["createDoc"]) { _ in }
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.deviceTimeout) {
            _ = try await broker.requestCreation(docId: "D")
        }
    }

    @Test func concurrentSameDocIdThrowsInProgress() async throws {
        let broker = DeviceCommandBroker()
        let sent = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["createDoc"]) { msg in Task { await sent.set(msg) } }
        async let first: Data = broker.requestCreation(docId: "D")
        let request = try #require(await sent.awaitMessage())
        guard case .createDocRequest(let rid, "D") = request else { Issue.record("wrong msg"); return }

        // Second request for the same docId while the first is still in
        // flight must be rejected immediately, without waiting for a reply
        // or timeout.
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.requestInFlight) {
            _ = try await broker.requestCreation(docId: "D")
        }

        // Release the first request so the test doesn't leak a pending Task.
        await broker.handleReply(requestId: rid, bytes: Data("T".utf8), failureReason: nil)
        #expect(try await first == Data("T".utf8))
    }

    @Test func lateReplyIsDropped() async {
        let broker = DeviceCommandBroker(createTimeout: .milliseconds(50))
        let sent = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["createDoc"]) { msg in Task { await sent.set(msg) } }
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.deviceTimeout) {
            _ = try await broker.requestCreation(docId: "D")
        }
        let request = await sent.awaitMessage()
        guard case .createDocRequest(let rid, "D") = request else { Issue.record("wrong msg"); return }

        // The request has already timed out (and its entry been cleaned
        // up); a late reply for the same requestId must be a harmless no-op
        // — no crash, and it must not resurrect/resume anything.
        await broker.handleReply(requestId: rid, bytes: Data("late".utf8), failureReason: nil)
    }

    @Test func unregisterFailsPendingImmediately() async {
        let broker = DeviceCommandBroker(createTimeout: .seconds(10))
        let connectionId = UUID()
        let sent = SentBox()
        await broker.register(connectionId: connectionId, capabilities: ["createDoc"]) { msg in
            Task { await sent.set(msg) }
        }
        let task = Task { try await broker.requestCreation(docId: "D") }
        // Wait for the REQUEST TO HAVE BEEN SENT rather than for 20 ms of wall
        // clock. `performRequest` registers the continuation BEFORE it sends
        // (deliberately — see its comment), so a sent message proves there is
        // a pending entry for `unregister` to fail. The fixed sleep did not
        // prove it: on a starved runner `requestCreation` had not yet run, so
        // `unregister` found nothing to fail and the request then threw
        // `noDeviceAvailable` instead of `deviceDisconnected` (a clean close is not a
        // timeout: v12 names it for what it is).
        _ = await sent.awaitMessage()
        await broker.unregister(connectionId: connectionId)
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.deviceDisconnected) {
            _ = try await task.value
        }
    }

    @Test func mostRecentConnectionWins() async throws {
        let broker = DeviceCommandBroker()
        let sentA = SentBox()
        let sentB = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["createDoc"]) { msg in Task { await sentA.set(msg) } }
        await broker.register(connectionId: UUID(), capabilities: ["createDoc"]) { msg in Task { await sentB.set(msg) } }
        async let result: Data = broker.requestCreation(docId: "D")
        let request = try #require(await sentB.awaitMessage())
        guard case .createDocRequest(let rid, "D") = request else { Issue.record("wrong msg"); return }

        // A's box must never receive the request.
        #expect(await sentA.awaitMessage() == nil)

        await broker.handleReply(requestId: rid, bytes: Data("T".utf8), failureReason: nil)
        #expect(try await result == Data("T".utf8))
    }

    // MARK: - Device choice by activity, and one failover (review finding 21)

    /// "Most recently CONNECTED" chose an iPad that connected later and then went to sleep over
    /// a Mac that was live all along; every agent call waited out the timeout. The device that
    /// last SPOKE is the better guess.
    @Test func theMostRecentlyActiveConnectionWins() async throws {
        let broker = DeviceCommandBroker()
        let sentA = SentBox()
        let sentB = SentBox()
        let a = UUID()
        await broker.register(connectionId: a, capabilities: ["createDoc"]) { msg in Task { await sentA.set(msg) } }
        await broker.register(connectionId: UUID(), capabilities: ["createDoc"]) { msg in Task { await sentB.set(msg) } }
        await broker.noteActivity(connectionId: a)
        async let result: Data = broker.requestCreation(docId: "D")
        let request = try #require(await sentA.awaitMessage())
        guard case .createDocRequest(let rid, "D") = request else { Issue.record("wrong msg"); return }
        #expect(await sentB.awaitMessage() == nil)
        await broker.handleReply(requestId: rid, bytes: Data("T".utf8), failureReason: nil)
        #expect(try await result == Data("T".utf8))
    }

    /// A pure bytes-in/bytes-out op that times out on one device is tried once on the next.
    @Test func aTimedOutOpIsRetriedOnceOnAnotherDevice() async throws {
        // A answers the moment it is asked, from inside its send: the retry's own timeout then
        // only has to outlast one hop, where the test used to poll every 10 ms and answer after
        // its loop — under load that came later than the 100 ms the retry allowed.
        let broker = DeviceCommandBroker(strokeOpTimeout: .milliseconds(300))
        let sentA = SentBox()
        let sentB = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["authorStrokes"]) { msg in
            Task {
                await sentA.set(msg)
                if case .strokeOpRequest(let rid, _, _, _, _, _) = msg {
                    await broker.handleReply(requestId: rid, bytes: Data("ok".utf8), failureReason: nil)
                }
            }
        }
        await broker.register(connectionId: UUID(), capabilities: ["authorStrokes"]) { msg in Task { await sentB.set(msg) } }
        // B (newest) is asked first and never answers; A gets the retry.
        let result = try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data())
        #expect(result.bytes == Data("ok".utf8))
        #expect(await sentB.all().count == 1)
        guard case .strokeOpRequest(_, "D", _, _, _, _)? = await sentA.all().first else {
            Issue.record("the op must be retried on the other device"); return
        }
    }

    /// Selection ops act on live state on the device: a device that was merely slow may still
    /// apply one, so a retry elsewhere could apply it twice. Never retried.
    @Test func aLiveSelectionOpIsNotRetried() async throws {
        let broker = DeviceCommandBroker(strokeOpTimeout: .milliseconds(100))
        let sentA = SentBox()
        let sentB = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["controlSelection"]) { msg in Task { await sentA.set(msg) } }
        await broker.register(connectionId: UUID(), capabilities: ["controlSelection"]) { msg in Task { await sentB.set(msg) } }
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.deviceTimeout) {
            _ = try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data(),
                                                 capability: "controlSelection")
        }
        #expect(await sentA.all().isEmpty, "a live-state op must not be sent to a second device")
    }

    // MARK: - Joined capabilities (arrows, 2026-10-14)

    /// `controlSelection+arrows` asks for a device with BOTH: an op naming arrows must never reach
    /// an older app that would ignore the arrows and answer success.
    @Test func aJoinedCapabilityNeedsEveryPart() async throws {
        let broker = DeviceCommandBroker()
        let sentOld = SentBox()
        let sentNew = SentBox()
        let old = UUID(), new = UUID()
        await broker.register(connectionId: old, capabilities: ["controlSelection"]) { msg in Task { await sentOld.set(msg) } }
        await broker.register(connectionId: new, capabilities: ["controlSelection", "arrows"]) { msg in Task { await sentNew.set(msg) } }
        await broker.noteActivity(connectionId: old)   // the old one is the most active
        await broker.setSubscriberLookup { _ in [old, new] }
        let task = Task { try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data(),
                                                           capability: "controlSelection+arrows") }
        guard case .strokeOpRequest(let rid, "D", _, _, _, _)? = await sentNew.awaitMessage() else {
            Issue.record("the op must reach the device that has both capabilities"); return
        }
        await broker.handleReply(requestId: rid, bytes: nil, meta: Data("{}".utf8), failureReason: nil)
        _ = try await task.value
        #expect(await sentOld.all().isEmpty)
    }

    /// A joined capability containing `controlSelection` is live state: it routes only to a device
    /// with the document open, and is never retried.
    @Test func aJoinedSelectionCapabilityIsLiveState() {
        #expect(DeviceCommandBroker.Routing.for(capability: "controlSelection+arrows") == .requireOpen)
        #expect(DeviceCommandBroker.Routing.for(capability: "transformElements+arrows") == .preferOpen)
    }

    /// A connected device without every part: the error names the part that is MISSING, so the
    /// agent learns the device's app is too old rather than that no device is there.
    @Test func noDeviceWithEveryPartNamesTheMissingPart() async {
        let broker = DeviceCommandBroker()
        await broker.register(connectionId: UUID(), capabilities: ["transformElements"]) { _ in }
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.capabilityMissing(
            needs: ["arrows", "transformElements"], missing: ["arrows"], devices: 1)) {
            _ = try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data(),
                                                 capability: "transformElements+arrows")
        }
        // Each part offered somewhere, by no single device: nothing is "missing", and it says so.
        await broker.register(connectionId: UUID(), capabilities: ["arrows"]) { _ in }
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.capabilityMissing(
            needs: ["arrows", "transformElements"], missing: [], devices: 2)) {
            _ = try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data(),
                                                 capability: "transformElements+arrows")
        }
    }

    /// What the agent reads: the token first, then the part that is missing and the cure.
    @Test func theMissingCapabilityIsNamedToTheAgent() {
        let one = MCPAdapter.capabilityMissingReason(needs: ["authorText", "textWrap"], missing: ["textWrap"], devices: 1)
        #expect(one.hasPrefix("noDeviceAvailable"))
        #expect(one.contains("none offers `textWrap`") && one.contains("`authorText` + `textWrap`") && one.contains("update it"))
        let whole = MCPAdapter.capabilityMissingReason(needs: ["arrows"], missing: ["arrows"], devices: 2)
        #expect(whole.contains("2 device(s) connected, none offers `arrows`.") && !whole.contains("this call needs"))
        let split = MCPAdapter.capabilityMissingReason(needs: ["arrows", "copyElements"], missing: [], devices: 2)
        #expect(split.contains("no single one offers all of `arrows` + `copyElements`"))
    }

    /// With NOTHING connected it stays `noDeviceAvailable` — and so does a request addressed to
    /// one named device, whose caller reads that as "try the next holder".
    @Test func nothingConnectedIsStillNoDeviceAvailable() async {
        let broker = DeviceCommandBroker()
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.noDeviceAvailable) {
            _ = try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data(), capability: "arrows")
        }
        await broker.register(connectionId: UUID(), deviceId: "devA", capabilities: ["authorStrokes"]) { _ in }
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.noDeviceAvailable) {
            _ = try await broker.requestProvideContent(docId: "D", deviceId: "devB")
        }
    }

    /// A device whose app is too old FOR THE DOCUMENT refuses before the op runs; the op is tried
    /// once on another capable device. While one device is updated and one is not, the older one
    /// may be the one that spoke last — it answered every op on a newer document with a refusal
    /// while the updated device sat connected and able.
    @Test func aFormatRefusalIsRetriedOnAnotherDevice() async throws {
        let broker = DeviceCommandBroker(strokeOpTimeout: .milliseconds(300))
        let sentOld = SentBox()
        let sentNew = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["authorStrokes"]) { msg in
            Task {
                await sentNew.set(msg)
                if case .strokeOpRequest(let rid, _, _, _, _, _) = msg {
                    await broker.handleReply(requestId: rid, bytes: Data("ok".utf8), failureReason: nil)
                }
            }
        }
        // The older app, registered last: asked first.
        await broker.register(connectionId: UUID(), capabilities: ["authorStrokes"]) { msg in
            Task {
                await sentOld.set(msg)
                if case .strokeOpRequest(let rid, _, _, _, _, _) = msg {
                    await broker.handleReply(requestId: rid, bytes: nil,
                                             failureReason: "documentFormatNewerThanApp: file 6, app supports 4")
                }
            }
        }
        let result = try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data())
        #expect(result.bytes == Data("ok".utf8))
        let askedOld = await sentOld.all().count, askedNew = await sentNew.all().count
        #expect(askedOld == 1 && askedNew == 1)
    }

    /// Any OTHER refusal is the answer: the device ran its checks and said no.
    @Test func anOrdinaryRefusalIsNotRetried() async throws {
        let broker = DeviceCommandBroker(strokeOpTimeout: .milliseconds(300))
        let sentOther = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["authorStrokes"]) { msg in Task { await sentOther.set(msg) } }
        await broker.register(connectionId: UUID(), capabilities: ["authorStrokes"]) { msg in
            Task {
                if case .strokeOpRequest(let rid, _, _, _, _, _) = msg {
                    await broker.handleReply(requestId: rid, bytes: nil, failureReason: "invalidSpec: canvasPoints")
                }
            }
        }
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.deviceFailed("invalidSpec: canvasPoints")) {
            _ = try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data())
        }
        #expect(await sentOther.all().isEmpty)
    }

    // MARK: - Routing to the device with the document open (review finding 20)

    /// A live-state op goes to the device that has the document OPEN, even when another device
    /// spoke more recently: the selection exists only on the first.
    @Test func aLiveStateOpGoesToTheDeviceWithTheDocumentOpen() async throws {
        let broker = DeviceCommandBroker()
        let sentOpen = SentBox()
        let sentOther = SentBox()
        let open = UUID()
        await broker.register(connectionId: open, capabilities: ["controlSelection"]) { msg in Task { await sentOpen.set(msg) } }
        let other = UUID()
        await broker.register(connectionId: other, capabilities: ["controlSelection"]) { msg in Task { await sentOther.set(msg) } }
        await broker.noteActivity(connectionId: other)   // the other one is newest AND most active
        await broker.setSubscriberLookup { docId in docId == "D" ? [open] : [] }
        let task = Task { try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data(),
                                                           capability: "controlSelection") }
        guard case .strokeOpRequest(let rid, "D", _, _, _, _)? = await sentOpen.awaitMessage() else {
            Issue.record("the op must reach the device with the document open"); return
        }
        await broker.handleReply(requestId: rid, bytes: nil, meta: Data("{}".utf8), failureReason: nil)
        _ = try await task.value
        #expect(await sentOther.all().isEmpty)
    }

    /// No capable device has it open: a distinct error, and nothing is sent anywhere.
    @Test func aLiveStateOpWithTheDocumentOpenNowhereIsRefused() async throws {
        let broker = DeviceCommandBroker()
        let sent = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["controlSelection"]) { msg in Task { await sent.set(msg) } }
        await broker.setSubscriberLookup { _ in [] }
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.documentNotOpen) {
            _ = try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data(),
                                                 capability: "controlSelection")
        }
        #expect(await sent.all().isEmpty)
    }

    /// An op on bytes prefers the device with the document open — its pen is the one an omitted
    /// colour inherits, its viewport the one a render reports — and falls back to any device.
    @Test func anOpOnBytesPrefersTheOpenDeviceAndFallsBackToAny() async throws {
        let broker = DeviceCommandBroker()
        let sentOpen = SentBox()
        let sentOther = SentBox()
        let open = UUID()
        await broker.register(connectionId: open, capabilities: ["authorStrokes"]) { msg in Task { await sentOpen.set(msg) } }
        await broker.register(connectionId: UUID(), capabilities: ["authorStrokes"]) { msg in Task { await sentOther.set(msg) } }
        await broker.setSubscriberLookup { docId in docId == "D" ? [open] : [] }

        let onOpen = Task { try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data()) }
        guard case .strokeOpRequest(let rid, "D", _, _, _, _)? = await sentOpen.awaitMessage() else {
            Issue.record("preferred the device with the document open"); return
        }
        await broker.handleReply(requestId: rid, bytes: Data("x".utf8), failureReason: nil)
        _ = try await onOpen.value

        let elsewhere = Task { try await broker.requestStrokeOp(docId: "E", docBytes: Data(), spec: Data()) }
        guard case .strokeOpRequest(let rid2, "E", _, _, _, _)? = await sentOther.awaitMessage() else {
            Issue.record("a document open nowhere still goes to a capable device (the newest)"); return
        }
        await broker.handleReply(requestId: rid2, bytes: Data("y".utf8), failureReason: nil)
        #expect(try await elsewhere.value.bytes == Data("y".utf8))
    }

    /// Every op request carries a deadline: its timeout plus the skew allowance, in Unix ms.
    @Test func anOpRequestCarriesItsDeadline() async throws {
        let broker = DeviceCommandBroker(strokeOpTimeout: .seconds(20))
        let sent = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["controlSelection"]) { msg in Task { await sent.set(msg) } }
        let before = Int(Date().timeIntervalSince1970 * 1000)
        let task = Task { try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data(),
                                                           capability: "controlSelection") }
        guard case .strokeOpRequest(let rid, _, _, _, _, let notAfter)? = await sent.awaitMessage(),
              let notAfter else {
            Issue.record("the request must carry notAfter"); return
        }
        let after = Int(Date().timeIntervalSince1970 * 1000)
        // The allowance is 2 s: the device judges the deadline in the SERVER's clock
        // (`ServerClock`), so it only has to cover the hello's one-way latency, not clock skew.
        #expect(notAfter >= before + 22_000 && notAfter <= after + 22_000)
        await broker.handleReply(requestId: rid, bytes: nil, meta: Data("{}".utf8), failureReason: nil)
        _ = try await task.value
    }

    // MARK: - Several devices with the document open (round 6, item 3)

    /// Waits for the first strokeOpRequest a box receives.
    private static func awaitRequest(_ box: SentBox) async -> (UInt32, BulkPayload)? {
        for _ in 0..<100 {
            for message in await box.all() {
                if case .strokeOpRequest(let rid, _, let payload, _, _, _) = message { return (rid, payload) }
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }

    /// Two devices have the document open; the one asked first has nothing selected. The
    /// selection may be on the other, so it is asked too — a device without a selection refuses
    /// without changing anything, so asking the next is safe.
    @Test func aNothingSelectedAnswerIsCheckedOnTheOtherOpenDevice() async throws {
        let broker = DeviceCommandBroker()
        let sentA = SentBox(), sentB = SentBox()
        let a = UUID(), b = UUID()
        await broker.register(connectionId: a, capabilities: ["controlSelection"]) { msg in Task { await sentA.set(msg) } }
        await broker.register(connectionId: b, capabilities: ["controlSelection"]) { msg in Task { await sentB.set(msg) } }
        await broker.setSubscriberLookup { _ in [a, b] }
        let task = Task { try await broker.requestStrokeOp(
            docId: "D", docBytes: Data(), spec: Data(#"{"op":"transformSelection"}"#.utf8),
            capability: "controlSelection") }
        let first = try #require(await Self.awaitRequest(sentB))
        await broker.handleReply(requestId: first.0, bytes: nil, failureReason: "noSelectionActive")
        let second = try #require(await Self.awaitRequest(sentA), "the other open device must be asked")
        await broker.handleReply(requestId: second.0, bytes: nil, meta: Data("{}".utf8), failureReason: nil)
        #expect(try await task.value.meta == Data("{}".utf8))
    }

    /// Only when EVERY open device says nothing is selected is that the answer.
    @Test func nothingSelectedOnEveryOpenDeviceIsTheAnswer() async throws {
        let broker = DeviceCommandBroker()
        let sentA = SentBox(), sentB = SentBox()
        let a = UUID(), b = UUID()
        await broker.register(connectionId: a, capabilities: ["controlSelection"]) { msg in Task { await sentA.set(msg) } }
        await broker.register(connectionId: b, capabilities: ["controlSelection"]) { msg in Task { await sentB.set(msg) } }
        await broker.setSubscriberLookup { _ in [a, b] }
        let task = Task { try await broker.requestStrokeOp(
            docId: "D", docBytes: Data(), spec: Data(#"{"op":"deleteSelection"}"#.utf8),
            capability: "controlSelection") }
        let first = try #require(await Self.awaitRequest(sentB))
        await broker.handleReply(requestId: first.0, bytes: nil, failureReason: "noSelectionActive")
        let second = try #require(await Self.awaitRequest(sentA))
        await broker.handleReply(requestId: second.0, bytes: nil, failureReason: "noSelectionActive")
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.deviceFailed("noSelectionActive")) {
            _ = try await task.value
        }
    }

    /// Any other refusal (a gesture in progress, a stale `expect`) is the device that HAS the
    /// selection speaking, so it is final.
    @Test func aUserBusyAnswerIsNotRetried() async throws {
        let broker = DeviceCommandBroker()
        let sentA = SentBox(), sentB = SentBox()
        let a = UUID(), b = UUID()
        await broker.register(connectionId: a, capabilities: ["controlSelection"]) { msg in Task { await sentA.set(msg) } }
        await broker.register(connectionId: b, capabilities: ["controlSelection"]) { msg in Task { await sentB.set(msg) } }
        await broker.setSubscriberLookup { _ in [a, b] }
        let task = Task { try await broker.requestStrokeOp(
            docId: "D", docBytes: Data(), spec: Data(#"{"op":"transformSelection"}"#.utf8),
            capability: "controlSelection") }
        let first = try #require(await Self.awaitRequest(sentB))
        await broker.handleReply(requestId: first.0, bytes: nil, failureReason: "userBusy")
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.deviceFailed("userBusy")) {
            _ = try await task.value
        }
        #expect(await sentA.all().isEmpty)
    }

    /// `get_selection` answers "nothing selected" as a SUCCESS (`active: false`), so it is asked
    /// of the next open device too, and a device with a selection wins.
    @Test func getSelectionFindsTheSelectionOnTheOtherOpenDevice() async throws {
        let broker = DeviceCommandBroker()
        let sentA = SentBox(), sentB = SentBox()
        let a = UUID(), b = UUID()
        await broker.register(connectionId: a, capabilities: ["controlSelection"]) { msg in Task { await sentA.set(msg) } }
        await broker.register(connectionId: b, capabilities: ["controlSelection"]) { msg in Task { await sentB.set(msg) } }
        await broker.setSubscriberLookup { _ in [a, b] }
        let task = Task { try await broker.requestStrokeOp(
            docId: "D", docBytes: Data(), spec: Data(#"{"op":"getSelection"}"#.utf8),
            capability: "controlSelection") }
        let first = try #require(await Self.awaitRequest(sentB))
        await broker.handleReply(requestId: first.0, bytes: nil,
                                 meta: Data(#"{"active":false,"sessionActive":false}"#.utf8), failureReason: nil)
        let second = try #require(await Self.awaitRequest(sentA))
        await broker.handleReply(requestId: second.0, bytes: nil,
                                 meta: Data(#"{"active":true,"sessionActive":true}"#.utf8), failureReason: nil)
        #expect(try await task.value.meta == Data(#"{"active":true,"sessionActive":true}"#.utf8))
    }

    /// A select op is NOT read-only, so an `active: false` answer (`select_all` on an empty
    /// document) is final — asking the other device would change ITS selection too.
    @Test func aSelectOpsInactiveAnswerIsFinal() async throws {
        let broker = DeviceCommandBroker()
        let sentA = SentBox(), sentB = SentBox()
        let a = UUID(), b = UUID()
        await broker.register(connectionId: a, capabilities: ["controlSelection"]) { msg in Task { await sentA.set(msg) } }
        await broker.register(connectionId: b, capabilities: ["controlSelection"]) { msg in Task { await sentB.set(msg) } }
        await broker.setSubscriberLookup { _ in [a, b] }
        let task = Task { try await broker.requestStrokeOp(
            docId: "D", docBytes: Data(), spec: Data(#"{"op":"selectAll"}"#.utf8),
            capability: "controlSelection") }
        let first = try #require(await Self.awaitRequest(sentB))
        await broker.handleReply(requestId: first.0, bytes: nil,
                                 meta: Data(#"{"active":false}"#.utf8), failureReason: nil)
        _ = try await task.value
        #expect(await sentA.all().isEmpty)
    }

    /// A live-selection op never reads the request's document (the device acts on its own live
    /// selection), so none is sent: a large document's upload would only eat the op's deadline.
    @Test func aSelectionOpSendsNoDocument() async throws {
        let broker = DeviceCommandBroker()
        let sent = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["controlSelection", "blobOmission"]) { msg in Task { await sent.set(msg) } }
        let task = Task { try await broker.requestStrokeOp(
            docId: "D", docBytes: Data(repeating: 7, count: 4096),
            spec: Data(#"{"op":"getSelection"}"#.utf8), capability: "controlSelection") }
        let request = try #require(await Self.awaitRequest(sent))
        guard case .inline(let bytes) = request.1 else { Issue.record("expected inline"); return }
        #expect(bytes.isEmpty)
        await broker.handleReply(requestId: request.0, bytes: nil, meta: Data("{}".utf8), failureReason: nil)
        _ = try await task.value
    }

    // MARK: - A sleeping open device (round 6, item 6)

    /// The open device has been quiet longer than the keepalive interval while another capable
    /// device is awake: an op on bytes goes to the awake one rather than wait out a timeout.
    ///
    /// The window is seconds, not milliseconds: the awake device must still count as awake when
    /// the request is routed, and on a 2-vCPU CI runner under the parallel suite the gap between
    /// `noteActivity` and the routing passed 50 ms (2 failures in 5 runs under `--cpus 2`).
    @Test func anOpOnBytesSkipsASleepingOpenDevice() async throws {
        let broker = DeviceCommandBroker(quietAfter: .seconds(2))
        let sentOpen = SentBox(), sentAwake = SentBox()
        let open = UUID(), awake = UUID()
        await broker.register(connectionId: open, capabilities: ["authorStrokes"]) { msg in Task { await sentOpen.set(msg) } }
        await broker.register(connectionId: awake, capabilities: ["authorStrokes"]) { msg in Task { await sentAwake.set(msg) } }
        await broker.setSubscriberLookup { _ in [open] }
        try await Task.sleep(for: .milliseconds(2300))
        await broker.noteActivity(connectionId: awake)
        let task = Task { try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data()) }
        let request = try #require(await Self.awaitRequest(sentAwake), "the awake device must be asked")
        await broker.handleReply(requestId: request.0, bytes: Data("x".utf8), failureReason: nil)
        _ = try await task.value
        #expect(await sentOpen.all().isEmpty)
    }

    /// The preferred kind of device has gone quiet and another capable device is awake: the
    /// awake one gets the work. A preference must not cost a timeout.
    @Test func aQuietPreferredDeviceDoesNotTakeWorkFromAnAwakeOne() async throws {
        let broker = DeviceCommandBroker(quietAfter: .seconds(2), preferredKind: "ipad")
        let sentPad = SentBox(), sentMac = SentBox()
        let pad = UUID(), mac = UUID()
        await broker.register(connectionId: pad, capabilities: ["authorStrokes", "kind:ipad"]) { msg in Task { await sentPad.set(msg) } }
        await broker.register(connectionId: mac, capabilities: ["authorStrokes", "kind:mac"]) { msg in Task { await sentMac.set(msg) } }
        // Both awake: the preference decides.
        let first = Task { try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data()) }
        let toPad = try #require(await Self.awaitRequest(sentPad), "awake, the preferred kind is asked")
        await broker.handleReply(requestId: toPad.0, bytes: Data("x".utf8), failureReason: nil)
        _ = try await first.value
        #expect(await sentMac.all().isEmpty)
        // The iPad goes quiet, the Mac stays awake.
        try await Task.sleep(for: .milliseconds(2300))
        await broker.noteActivity(connectionId: mac)
        let second = Task { try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data()) }
        let toMac = try #require(await Self.awaitRequest(sentMac), "the awake device must be asked")
        await broker.handleReply(requestId: toMac.0, bytes: Data("x".utf8), failureReason: nil)
        _ = try await second.value
        #expect(await sentPad.all().count == 1, "the quiet iPad was not asked again")
    }

    /// When every device is quiet, the open one is still the better guess.
    @Test func anOpOnBytesStillPrefersTheOpenDeviceWhenAllAreQuiet() async throws {
        let broker = DeviceCommandBroker(quietAfter: .milliseconds(50))
        let sentOpen = SentBox(), sentOther = SentBox()
        let open = UUID(), other = UUID()
        await broker.register(connectionId: open, capabilities: ["authorStrokes"]) { msg in Task { await sentOpen.set(msg) } }
        await broker.register(connectionId: other, capabilities: ["authorStrokes"]) { msg in Task { await sentOther.set(msg) } }
        await broker.setSubscriberLookup { _ in [open] }
        try await Task.sleep(for: .milliseconds(120))
        let task = Task { try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data()) }
        let request = try #require(await Self.awaitRequest(sentOpen))
        await broker.handleReply(requestId: request.0, bytes: Data("x".utf8), failureReason: nil)
        _ = try await task.value
        #expect(await sentOther.all().isEmpty)
    }

    @Test func retryAfterCompletionWorks() async throws {
        let broker = DeviceCommandBroker(createTimeout: .milliseconds(50))
        let sent = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["createDoc"]) { msg in Task { await sent.set(msg) } }
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.deviceTimeout) {
            _ = try await broker.requestCreation(docId: "D")
        }

        // The per-docId guard must have been cleaned up by the timeout path
        // — a fresh request for the same docId must proceed (not throw
        // .requestInFlight) and get its own new requestId sent.
        let sent2 = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["createDoc"]) { msg in Task { await sent2.set(msg) } }
        async let result: Data = broker.requestCreation(docId: "D")
        let request = try #require(await sent2.awaitMessage())
        guard case .createDocRequest(let rid, "D") = request else { Issue.record("wrong msg"); return }
        await broker.handleReply(requestId: rid, bytes: Data("T2".utf8), failureReason: nil)
        #expect(try await result == Data("T2".utf8))
    }

    // MARK: - requestStrokeOp (generalization, Task 2)

    @Test func strokeOpSuccessRoundTrip() async throws {
        let broker = DeviceCommandBroker()
        let sent = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["authorStrokes"]) { msg in
            Task { await sent.set(msg) }
        }
        let docBytes = Data("doc-bytes".utf8)
        let spec = Data("spec-bytes".utf8)
        async let result = broker.requestStrokeOp(docId: "D", docBytes: docBytes, spec: spec)
        let request = try #require(await sent.awaitMessage())
        guard case .strokeOpRequest(let rid, "D", .inline(let sentBytes), let sentSpec, _, _) = request else {
            Issue.record("wrong msg: \(request)"); return
        }
        #expect(sentBytes == docBytes)
        #expect(sentSpec == spec)
        await broker.handleReply(requestId: rid, bytes: Data("result-bytes".utf8), failureReason: nil)
        #expect(try await result.bytes == Data("result-bytes".utf8))
        #expect(try await result.meta == nil)
    }

    // MARK: - Capability filtering

    @Test func createDocOnlyConnectionNotSelectedForStrokeOp() async {
        let broker = DeviceCommandBroker()
        await broker.register(connectionId: UUID(), capabilities: ["createDoc"]) { _ in }
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.capabilityMissing(
            needs: ["authorStrokes"], missing: ["authorStrokes"], devices: 1)) {
            _ = try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data())
        }
    }

    @Test func strokeOpOnlyConnectionNotSelectedForCreateDoc() async {
        let broker = DeviceCommandBroker()
        await broker.register(connectionId: UUID(), capabilities: ["authorStrokes"]) { _ in }
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.capabilityMissing(
            needs: ["createDoc"], missing: ["createDoc"], devices: 1)) {
            _ = try await broker.requestCreation(docId: "D")
        }
    }

    @Test func bothCapabilitiesConnectionServesBothKinds() async throws {
        let broker = DeviceCommandBroker()
        let sent = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["createDoc", "authorStrokes"]) { msg in
            Task { await sent.set(msg) }
        }

        async let createResult: Data = broker.requestCreation(docId: "D1")
        let createRequest = try #require(await sent.awaitMessage())
        guard case .createDocRequest(let createRid, "D1") = createRequest else {
            Issue.record("wrong msg: \(createRequest)"); return
        }
        await broker.handleReply(requestId: createRid, bytes: Data("create".utf8), failureReason: nil)
        #expect(try await createResult == Data("create".utf8))

        let sent2 = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["createDoc", "authorStrokes"]) { msg in
            Task { await sent2.set(msg) }
        }
        async let strokeResult: DeviceCommandBroker.StrokeOpReply = broker.requestStrokeOp(docId: "D2", docBytes: Data(), spec: Data())
        let strokeRequest = try #require(await sent2.awaitMessage())
        guard case .strokeOpRequest(let strokeRid, "D2", _, _, _, _) = strokeRequest else {
            Issue.record("wrong msg: \(strokeRequest)"); return
        }
        await broker.handleReply(requestId: strokeRid, bytes: Data("stroke".utf8), failureReason: nil)
        #expect(try await strokeResult.bytes == Data("stroke".utf8))
    }

    // MARK: - Shared per-docId in-flight guard

    @Test func pendingCreateBlocksStrokeOpOnSameDocId() async throws {
        let broker = DeviceCommandBroker()
        let sent = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["createDoc", "authorStrokes"]) { msg in
            Task { await sent.set(msg) }
        }
        async let createResult: Data = broker.requestCreation(docId: "D")
        let createRequest = try #require(await sent.awaitMessage())
        guard case .createDocRequest(let rid, "D") = createRequest else {
            Issue.record("wrong msg: \(createRequest)"); return
        }

        await #expect(throws: DeviceCommandBroker.DeviceCommandError.requestInFlight) {
            _ = try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data())
        }

        await broker.handleReply(requestId: rid, bytes: Data("T".utf8), failureReason: nil)
        #expect(try await createResult == Data("T".utf8))
    }

    @Test func pendingStrokeOpBlocksCreateOnSameDocId() async throws {
        let broker = DeviceCommandBroker()
        let sent = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["createDoc", "authorStrokes"]) { msg in
            Task { await sent.set(msg) }
        }
        async let strokeResult: DeviceCommandBroker.StrokeOpReply = broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data())
        let strokeRequest = try #require(await sent.awaitMessage())
        guard case .strokeOpRequest(let rid, "D", _, _, _, _) = strokeRequest else {
            Issue.record("wrong msg: \(strokeRequest)"); return
        }

        await #expect(throws: DeviceCommandBroker.DeviceCommandError.requestInFlight) {
            _ = try await broker.requestCreation(docId: "D")
        }

        await broker.handleReply(requestId: rid, bytes: Data("T".utf8), failureReason: nil)
        #expect(try await strokeResult.bytes == Data("T".utf8))
    }

    // MARK: - The frame relay does not take the agents' per-document lock (review finding 22)

    /// Every accepted write to a watched, closed document starts a relay render. Holding the
    /// agents' lock made the agent's very next call on that document fail `opInProgress`. The
    /// relay only reads, and every agent write is compare-and-swap guarded, so it needs no lock.
    @Test func aRelayRenderDoesNotBlockAnAgentOpOnTheSameDocument() async throws {
        let broker = DeviceCommandBroker()
        let sent = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["render", "authorStrokes"]) { msg in
            Task { await sent.set(msg) }
        }
        let relay = Task {
            try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data(),
                                             capability: "render", takesDocumentLock: false)
        }
        let relayRequest = try #require(await sent.awaitMessage())
        guard case .strokeOpRequest(let relayId, "D", _, _, _, _) = relayRequest else {
            Issue.record("wrong msg: \(relayRequest)"); return
        }
        // The agent's op on the same document is sent, not refused.
        let agent = Task { try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data()) }
        var agentId: UInt32?
        for _ in 0..<100 where agentId == nil {
            for message in await sent.all() {
                if case .strokeOpRequest(let id, "D", _, _, _, _) = message, id != relayId { agentId = id }
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        let id = try #require(agentId, "the agent's op must be sent while the relay render is in flight")
        await broker.handleReply(requestId: id, bytes: Data("A".utf8), failureReason: nil)
        await broker.handleReply(requestId: relayId, bytes: Data("R".utf8), failureReason: nil)
        #expect(try await agent.value.bytes == Data("A".utf8))
        #expect(try await relay.value.bytes == Data("R".utf8))
    }

    /// …and the other way round: an agent op in flight does not refuse the relay.
    @Test func anAgentOpDoesNotBlockARelayRender() async throws {
        let broker = DeviceCommandBroker()
        let sent = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["render", "authorStrokes"]) { msg in
            Task { await sent.set(msg) }
        }
        let agent = Task { try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data()) }
        let agentRequest = try #require(await sent.awaitMessage())
        guard case .strokeOpRequest(let agentId, "D", _, _, _, _) = agentRequest else {
            Issue.record("wrong msg: \(agentRequest)"); return
        }
        let relay = Task {
            try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data(),
                                             capability: "render", takesDocumentLock: false)
        }
        var relayId: UInt32?
        for _ in 0..<100 where relayId == nil {
            for message in await sent.all() {
                if case .strokeOpRequest(let id, "D", _, _, _, _) = message, id != agentId { relayId = id }
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        let id = try #require(relayId)
        await broker.handleReply(requestId: id, bytes: Data("R".utf8), failureReason: nil)
        await broker.handleReply(requestId: agentId, bytes: Data("A".utf8), failureReason: nil)
        #expect(try await relay.value.bytes == Data("R".utf8))
        #expect(try await agent.value.bytes == Data("A".utf8))
    }

    // MARK: - Per-kind timeout

    @Test func strokeOpTimesOutIndependentlyOfCreateTimeout() async {
        // A short strokeOpTimeout with a long (untouched) createTimeout:
        // the stroke op must time out on its own schedule without waiting
        // for (or being affected by) the create timeout. The elapsed-time
        // bound is what makes a parameter swap (the stroke op accidentally
        // running on createTimeout) FAIL — 10 s > 5 s — instead of merely
        // making the test slow.
        //
        // The bound is 5 s rather than 1 s because it must separate 100 ms
        // from 10 s, and nothing finer: a 1 s bound was ALSO measuring how
        // promptly the runner gets round to a timer task, and a 2-vCPU CI
        // machine took 1.196 s to fire a 100 ms one. Tightening this back
        // down buys no extra defect detection and re-arms that flake.
        let broker = DeviceCommandBroker(createTimeout: .seconds(10), strokeOpTimeout: .milliseconds(100))
        await broker.register(connectionId: UUID(), capabilities: ["authorStrokes"]) { _ in }
        let clock = ContinuousClock()
        let start = clock.now
        await #expect(throws: DeviceCommandBroker.DeviceCommandError.deviceTimeout) {
            _ = try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data())
        }
        #expect(clock.now - start < .seconds(5))
    }

    // MARK: - Kind-agnostic replies

    @Test func twoPendingRequestsOfDifferentKindsResolveIndependently() async throws {
        let broker = DeviceCommandBroker()
        let sent = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["createDoc", "authorStrokes"]) { msg in
            Task { await sent.set(msg) }
        }

        async let createResult: Data = broker.requestCreation(docId: "D1")
        let createRequest = try #require(await sent.awaitMessage())
        guard case .createDocRequest(let createRid, "D1") = createRequest else {
            Issue.record("wrong msg: \(createRequest)"); return
        }

        let sent2 = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["createDoc", "authorStrokes"]) { msg in
            Task { await sent2.set(msg) }
        }
        async let strokeResult: DeviceCommandBroker.StrokeOpReply = broker.requestStrokeOp(docId: "D2", docBytes: Data(), spec: Data())
        let strokeRequest = try #require(await sent2.awaitMessage())
        guard case .strokeOpRequest(let strokeRid, "D2", _, _, _, _) = strokeRequest else {
            Issue.record("wrong msg: \(strokeRequest)"); return
        }

        // Resolve the stroke op first, then the create — each must resolve
        // its own continuation, unaffected by ordering or by the other kind.
        await broker.handleReply(requestId: strokeRid, bytes: Data("stroke".utf8), failureReason: nil)
        await broker.handleReply(requestId: createRid, bytes: Data("create".utf8), failureReason: nil)

        #expect(try await strokeResult.bytes == Data("stroke".utf8))
        #expect(try await createResult == Data("create".utf8))
    }
}

/// M2 — a device may answer with the image blobs left out, because the server just sent them. The
/// broker splices them back so every tool downstream receives a whole document exactly as before.
///
/// These matter more than most: the app's tests fake the server and the server's fake the device, so
/// a one-sided change to this envelope passes both suites and fails only on real hardware.
@Suite struct StrippedAgentReplyTests {
    private func document(blobId: UUID, tail: String) -> Data {
        let payload = String(repeating: "ab\\/cd", count: 4000)
        return Data("""
        {"a":"\(tail)","pastedImagesData":[{"data":"\(payload)","id":"\(blobId.uuidString)",\
        "thumbnailData":"AA=="}]}
        """.utf8)
    }
    private func sha(_ d: Data) -> Data { Data(SHA256.hash(data: d)) }

    private func requestAndReply(
        sentBytes: Data,
        makeReply: (UInt32) -> (bytes: Data?, kind: String?)
    ) async throws -> Result<Data, any Error> {
        let broker = DeviceCommandBroker()
        let sent = SentBox()
        await broker.register(connectionId: UUID(), capabilities: ["authorStrokes"]) { msg in
            Task { await sent.set(msg) }
        }
        let task = Task {
            try await broker.requestStrokeOp(docId: "D", docBytes: sentBytes, spec: Data("{}".utf8))
        }
        let request = try #require(await sent.awaitMessage())
        guard case .strokeOpRequest(let rid, _, _, _, _, _) = request else {
            Issue.record("wrong message"); return .failure(DeviceCommandBroker.DeviceCommandError.deviceTimeout)
        }
        let reply = makeReply(rid)
        await broker.handleReply(requestId: rid, bytes: reply.bytes, meta: nil,
                                 failureReason: nil, payloadKind: reply.kind)
        do { return .success(try await task.value.bytes) } catch { return .failure(error) }
    }

    /// The document every tool downstream sees is byte-identical to what the device produced.
    @Test func aStrippedReplyIsRebuiltFromWhatWasSent() async throws {
        let id = UUID()
        let sent = document(blobId: id, tail: "before")
        let produced = document(blobId: id, tail: "after")
        let stripped = StrippedDocument.strip(document: produced, against: sent,
                                              basedOn: sha(sent), originalSHA256: sha(produced))
        #expect(stripped.encoded().count < produced.count / 2, "nothing was omitted")

        let result = try await requestAndReply(sentBytes: sent) { _ in
            (bytes: stripped.encoded(), kind: "strippedDoc")
        }
        #expect(try result.get() == produced)
    }

    /// Stripped against something other than what we sent: named, never guessed at.
    @Test func aReplyStrippedAgainstSomethingElseFails() async throws {
        let id = UUID()
        let sent = document(blobId: id, tail: "before")
        let elsewhere = document(blobId: UUID(), tail: "elsewhere")
        let produced = document(blobId: id, tail: "after")
        let stripped = StrippedDocument.strip(document: produced, against: elsewhere,
                                              basedOn: sha(elsewhere), originalSHA256: sha(produced))

        let result = try await requestAndReply(sentBytes: sent) { _ in
            (bytes: stripped.encoded(), kind: "strippedDoc")
        }
        #expect(throws: DeviceCommandBroker.DeviceCommandError.deviceFailed("cannotReconstruct")) {
            _ = try result.get()
        }
    }

    /// A request that carried NO document — `provideContent` sends empty bytes — cannot have
    /// anything spliced back into it, and must fail rather than return a half-document.
    @Test func aStrippedReplyToARequestThatSentNothingFails() async throws {
        let id = UUID()
        let produced = document(blobId: id, tail: "after")
        let stripped = StrippedDocument.strip(document: produced, against: produced,
                                              basedOn: sha(produced), originalSHA256: sha(produced))

        let result = try await requestAndReply(sentBytes: Data()) { _ in
            (bytes: stripped.encoded(), kind: "strippedDoc")
        }
        #expect(throws: DeviceCommandBroker.DeviceCommandError.deviceFailed("cannotReconstruct")) {
            _ = try result.get()
        }
    }

    /// The case the DIGEST checks exist for, and the only one that reaches them.
    ///
    /// The two tests above are refused earlier, by `restore` failing to find the blob at all — I
    /// wrote them believing they pinned the digests, and removing BOTH digest checks left them
    /// green. Here the same blob id names DIFFERENT bytes on the two sides, so the splice succeeds
    /// structurally and yields a document that is not the one the device produced. Only a digest
    /// can tell.
    ///
    /// It should be unreachable — a blob id names immutable bytes — which is exactly why the check
    /// has to be here rather than trusted away.
    ///
    /// Mutation-verified as a pair: removing BOTH digest checks fails this test, removing either
    /// alone does not. They are redundant for this case by design — `basedOn` is the cheap early
    /// answer and `originalSHA256` the definitive one — so what is pinned here is the OUTCOME, that
    /// a rebuild which is not the device's document is refused, not one particular guard.
    @Test func aRebuildThatSucceedsButProducesTheWrongBytesIsRefused() async throws {
        // The SAME blob id on both sides, naming different bytes.
        let id = UUID()
        func doc(payload: String, tail: String) -> Data {
            Data("""
            {"a":"\(tail)","pastedImagesData":[{"data":"\(payload)","id":"\(id.uuidString)",\
            "thumbnailData":"AA=="}]}
            """.utf8)
        }
        let mine = doc(payload: String(repeating: "ab\\/cd", count: 4000), tail: "before")
        let theirs = doc(payload: String(repeating: "zy\\/xw", count: 4000), tail: "before")
        let produced = doc(payload: String(repeating: "zy\\/xw", count: 4000), tail: "after")

        let stripped = StrippedDocument.strip(document: produced, against: theirs,
                                              basedOn: sha(theirs), originalSHA256: sha(produced))
        let result = try await requestAndReply(sentBytes: mine) { _ in
            (bytes: stripped.encoded(), kind: "strippedDoc")
        }
        #expect(throws: DeviceCommandBroker.DeviceCommandError.deviceFailed("cannotReconstruct")) {
            _ = try result.get()
        }
    }

    /// A whole reply is untouched — the ordinary case, and every render or selection reply.
    @Test func aReplyWithoutAKindIsPassedThroughUnchanged() async throws {
        let produced = document(blobId: UUID(), tail: "after")
        let result = try await requestAndReply(sentBytes: Data("{}".utf8)) { _ in
            (bytes: produced, kind: nil)
        }
        #expect(try result.get() == produced)
    }
}

/// M4: the REQUEST direction leaves out the blobs this connection was already sent
/// (spec 2026-08-03-request-blob-stripping-design.md). Agent ops come in bursts against one
/// document, and each request is itself the base the next one is stripped against — the first op
/// pays full price, every later one ships the delta. A device that lost its copy answers
/// `cannotReconstructRequest`, and the broker retries the SAME op once, whole: a cache problem
/// must never surface as a tool error.
@Suite struct StrippedRequestTests {
    private func document(blobId: UUID, tail: String) -> Data {
        let payload = String(repeating: "ab\\/cd", count: 4000)
        return Data("""
        {"a":"\(tail)","pastedImagesData":[{"data":"\(payload)","id":"\(blobId.uuidString)",\
        "thumbnailData":"AA=="}]}
        """.utf8)
    }

    private actor Outbox {
        private var messages: [ServerMessage] = []
        func append(_ m: ServerMessage) { messages.append(m) }
        func message(at index: Int) async -> ServerMessage? {
            for _ in 0..<100 {
                if messages.count > index { return messages[index] }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return nil
        }
    }

    private func makeBrokerAndOutbox(capabilities: Set<String>) async -> (DeviceCommandBroker, Outbox) {
        let broker = DeviceCommandBroker()
        let outbox = Outbox()
        await broker.register(connectionId: UUID(), capabilities: capabilities) { msg in
            Task { await outbox.append(msg) }
        }
        return (broker, outbox)
    }

    private func completeRequest(_ broker: DeviceCommandBroker, _ message: ServerMessage?) async -> UInt32? {
        guard case .strokeOpRequest(let rid, _, _, _, _, _) = message else { return nil }
        await broker.handleReply(requestId: rid, bytes: Data("ok".utf8), meta: nil,
                                 failureReason: nil, payloadKind: nil)
        return rid
    }

    /// The heart of it: first request whole, second stripped — and the stripped payload restores
    /// against the FIRST request's bytes to exactly the second document.
    @Test func theSecondRequestIsStrippedAgainstTheFirst() async throws {
        let id = UUID()
        let doc1 = document(blobId: id, tail: "one")
        let doc2 = document(blobId: id, tail: "two")
        let (broker, outbox) = await makeBrokerAndOutbox(
            capabilities: ["authorStrokes", "blobOmission"])

        let t1 = Task { try await broker.requestStrokeOp(docId: "D", docBytes: doc1, spec: Data("{}".utf8)) }
        let first = await outbox.message(at: 0)
        guard case .strokeOpRequest(_, _, .inline(let bytes1), _, let kind1, _) = first else {
            Issue.record("no first request"); return
        }
        #expect(kind1 == nil, "the first request has no shared base and must be whole")
        #expect(bytes1 == doc1)
        _ = await completeRequest(broker, first)
        _ = try await t1.value

        let t2 = Task { try await broker.requestStrokeOp(docId: "D", docBytes: doc2, spec: Data("{}".utf8)) }
        let second = await outbox.message(at: 1)
        guard case .strokeOpRequest(_, _, .inline(let bytes2), _, let kind2, _) = second else {
            Issue.record("no second request"); return
        }
        _ = await completeRequest(broker, second)
        _ = try await t2.value

        #expect(kind2 == "strippedDoc")
        #expect(bytes2.count < doc2.count / 2, "the blob must actually be off the wire")
        let restored = try StrippedDocument(encoded: bytes2).restore(using: doc1)
        #expect(restored == doc2, "the device must be able to rebuild the exact document")
    }

    /// A peer that never said `blobOmission` gets whole documents forever — `infsketch-demo`
    /// subscribes to this wire without knowing what a StrippedDocument is.
    @Test func aConnectionWithoutTheCapabilityAlwaysGetsWhole() async throws {
        let id = UUID()
        let (broker, outbox) = await makeBrokerAndOutbox(capabilities: ["authorStrokes"])

        for (i, tail) in ["one", "two"].enumerated() {
            let doc = document(blobId: id, tail: tail)
            let t = Task { try await broker.requestStrokeOp(docId: "D", docBytes: doc, spec: Data("{}".utf8)) }
            let msg = await outbox.message(at: i)
            guard case .strokeOpRequest(_, _, .inline(let bytes), _, let kind, _) = msg else {
                Issue.record("no request \(i)"); return
            }
            #expect(kind == nil)
            #expect(bytes == doc)
            _ = await completeRequest(broker, msg)
            _ = try await t.value
        }
    }

    /// The device lost its copy: `cannotReconstructRequest` triggers exactly ONE whole retry of
    /// the same op, transparent to the agent — and the ledger resets, so the retry re-seeds it.
    @Test func aCannotReconstructReplyRetriesOnceWhole() async throws {
        let id = UUID()
        let doc1 = document(blobId: id, tail: "one")
        let doc2 = document(blobId: id, tail: "two")
        let (broker, outbox) = await makeBrokerAndOutbox(
            capabilities: ["authorStrokes", "blobOmission"])

        let t1 = Task { try await broker.requestStrokeOp(docId: "D", docBytes: doc1, spec: Data("{}".utf8)) }
        _ = await completeRequest(broker, await outbox.message(at: 0))
        _ = try await t1.value

        let t2 = Task { try await broker.requestStrokeOp(docId: "D", docBytes: doc2, spec: Data("{}".utf8)) }
        let strippedReq = await outbox.message(at: 1)
        guard case .strokeOpRequest(let rid2, _, _, _, "strippedDoc", _) = strippedReq else {
            Issue.record("second request was not stripped"); return
        }
        // The device cannot rebuild — relaunched, cache gone.
        await broker.handleReply(requestId: rid2, bytes: nil, meta: nil,
                                 failureReason: "cannotReconstructRequest: no retained copy",
                                 payloadKind: nil)
        // The broker must retry the SAME op, whole, without surfacing anything.
        let retry = await outbox.message(at: 2)
        guard case .strokeOpRequest(_, _, .inline(let retryBytes), _, let retryKind, _) = retry else {
            Issue.record("no whole retry was sent"); return
        }
        #expect(retryKind == nil, "the retry must be whole")
        #expect(retryBytes == doc2)
        _ = await completeRequest(broker, retry)
        let reply = try await t2.value
        #expect(reply.bytes == Data("ok".utf8), "the agent sees ONE successful op")
    }

    /// `provideContent` sends EMPTY docBytes — never stripped, and never allowed to poison the
    /// ledger: a stripping-eligible request after it must still strip against the last REAL doc.
    @Test func emptyRequestBytesNeitherStripNorPoisonTheLedger() async throws {
        let id = UUID()
        let doc1 = document(blobId: id, tail: "one")
        let doc3 = document(blobId: id, tail: "three")
        let (broker, outbox) = await makeBrokerAndOutbox(
            capabilities: ["authorStrokes", "blobOmission"])

        let t1 = Task { try await broker.requestStrokeOp(docId: "D", docBytes: doc1, spec: Data("{}".utf8)) }
        _ = await completeRequest(broker, await outbox.message(at: 0))
        _ = try await t1.value

        let t2 = Task { try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data("{}".utf8)) }
        let empty = await outbox.message(at: 1)
        guard case .strokeOpRequest(_, _, .inline(let emptyBytes), _, let emptyKind, _) = empty else {
            Issue.record("no empty request"); return
        }
        #expect(emptyBytes.isEmpty)
        #expect(emptyKind == nil)
        _ = await completeRequest(broker, empty)
        _ = try await t2.value

        let t3 = Task { try await broker.requestStrokeOp(docId: "D", docBytes: doc3, spec: Data("{}".utf8)) }
        let third = await outbox.message(at: 2)
        guard case .strokeOpRequest(_, _, .inline(let bytes3), _, let kind3, _) = third else {
            Issue.record("no third request"); return
        }
        _ = await completeRequest(broker, third)
        _ = try await t3.value

        #expect(kind3 == "strippedDoc", "the empty request must not have clobbered the base")
        let restored = try StrippedDocument(encoded: bytes3).restore(using: doc1)
        #expect(restored == doc3)
    }
}

/// A device that reconnects after its server slept leaves its old connection behind: the FIN
/// never arrived. The second hello is the sign, and the broker has the OLDER connection asked
/// whether it is still there.
@Suite struct SameDeviceReconnectTests {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func bump() { lock.lock(); value += 1; lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    }

    @Test func aSecondConnectionOfTheSameDeviceHasTheOlderOneAsked() async {
        let broker = DeviceCommandBroker()
        let older = Counter(), newer = Counter(), other = Counter()
        await broker.register(connectionId: UUID(), deviceId: "ipad", capabilities: ["render"],
                              send: { _ in }, confirmAlive: { older.bump() })
        await broker.register(connectionId: UUID(), deviceId: "mac", capabilities: ["render"],
                              send: { _ in }, confirmAlive: { other.bump() })
        #expect(older.count == 0, "another device connecting says nothing about this one")
        await broker.register(connectionId: UUID(), deviceId: "ipad", capabilities: ["render"],
                              send: { _ in }, confirmAlive: { newer.bump() })
        #expect(older.count == 1)
        #expect(newer.count == 0, "the connection that just said hello is not the doubtful one")
        #expect(other.count == 0)
    }

    @Test func connectionsWithoutADeviceIdAreNeverAsked() async {
        let broker = DeviceCommandBroker()
        let first = Counter()
        await broker.register(connectionId: UUID(), deviceId: nil, capabilities: ["render"],
                              send: { _ in }, confirmAlive: { first.bump() })
        await broker.register(connectionId: UUID(), deviceId: nil, capabilities: ["render"],
                              send: { _ in }, confirmAlive: {})
        #expect(first.count == 0)
    }
}

/// Counts calls from any thread.
private final class AskCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func bumpAndGet() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
}

/// Who has a document open, as the test says it (the broker asks through `SubscriberLookup`).
private actor OpenBox {
    private var open: Set<UUID> = []
    func set(_ ids: Set<UUID>) { open = ids }
    func get() -> Set<UUID> { open }
}

/// A live-state op that finds a device which has JUST connected, and nobody with the document
/// open, waits for that device to subscribe.
///
/// After a reconnect a device says hello first and subscribes to its open documents a moment
/// later. An agent's selection call arriving in that moment was refused `documentNotOpen` for a
/// document that had never left the user's screen.
@Suite struct ResubscribeWaitTests {
    typealias BrokerError = DeviceCommandBroker.DeviceCommandError

    private func selectionOp(_ broker: DeviceCommandBroker) async throws -> DeviceCommandBroker.StrokeOpReply {
        try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data(), capability: "controlSelection")
    }

    @Test func anOpForAJustConnectedDeviceIsServedWhenItSubscribes() async throws {
        let broker = DeviceCommandBroker(resubscribeWait: .seconds(30))
        let open = OpenBox(), sent = SentBox()
        await broker.setSubscriberLookup { _ in await open.get() }
        let device = UUID()
        await broker.register(connectionId: device, capabilities: ["controlSelection"]) { msg in Task { await sent.set(msg) } }

        let task = Task { try await selectionOp(broker) }
        // The request is waiting — a state the broker reports, not a pause of the test's.
        await waitFor { await broker.requestsWaitingForASubscription == 1 }
        #expect(await broker.requestsWaitingForASubscription == 1)
        #expect(await sent.all().isEmpty, "nothing is sent to a device that has not said it has the document")

        // A subscription to ANOTHER document does not end it.
        await broker.noteSubscribed(docId: "Other")
        #expect(await broker.requestsWaitingForASubscription == 1)

        await open.set([device])
        await broker.noteSubscribed(docId: "D")
        guard case .strokeOpRequest(let rid, "D", _, _, _, _)? = await sent.awaitMessage() else {
            Issue.record("the device that subscribed is asked"); return
        }
        await broker.handleReply(requestId: rid, bytes: nil, meta: Data("{}".utf8), failureReason: nil)
        _ = try await task.value
        #expect(await broker.requestsWaitingForASubscription == 0)
    }

    /// The device does not have the document: the same answer as before, after the wait.
    @Test func withoutASubscriptionItIsRefusedOnlyAfterTheWait() async {
        let wait = Duration.milliseconds(300)
        let broker = DeviceCommandBroker(resubscribeWait: wait)
        await broker.setSubscriberLookup { _ in [] }
        let before = ContinuousClock.now
        await broker.register(connectionId: UUID(), capabilities: ["controlSelection"]) { _ in }
        await #expect(throws: BrokerError.documentNotOpen) { _ = try await selectionOp(broker) }
        #expect(ContinuousClock.now - before >= wait)
        #expect(await broker.requestsWaitingForASubscription == 0)
    }

    /// A device that has been connected LONGER than the wait has said what it has open: the
    /// answer comes at once. (The wait counts from its hello, not from the request.)
    @Test func aDeviceConnectedLongerThanTheWaitIsNotWaitedOn() async throws {
        let wait = Duration.seconds(2)
        let broker = DeviceCommandBroker(resubscribeWait: wait)
        await broker.setSubscriberLookup { _ in [] }
        await broker.register(connectionId: UUID(), capabilities: ["controlSelection"]) { _ in }
        try await Task.sleep(for: wait + .milliseconds(100))
        let before = ContinuousClock.now
        await #expect(throws: BrokerError.documentNotOpen) { _ = try await selectionOp(broker) }
        #expect(ContinuousClock.now - before < .milliseconds(1500), "it waited \(ContinuousClock.now - before)")
    }

    /// A page that is merely WATCHING the document (subscribed, no capabilities) is not a device
    /// that has it open: the wait goes on for the device.
    @Test func aSubscriberThatCannotServeTheOpDoesNotEndTheWait() async throws {
        let broker = DeviceCommandBroker(resubscribeWait: .seconds(30))
        let open = OpenBox(), sent = SentBox()
        await broker.setSubscriberLookup { _ in await open.get() }
        let viewer = UUID(), device = UUID()
        await broker.register(connectionId: viewer, capabilities: []) { _ in }
        await broker.register(connectionId: device, capabilities: ["controlSelection"]) { msg in Task { await sent.set(msg) } }
        await open.set([viewer])

        let task = Task { try await selectionOp(broker) }
        await waitFor { await broker.requestsWaitingForASubscription == 1 }
        await broker.noteSubscribed(docId: "D")            // the viewer's own (re)subscription
        await waitFor { await broker.requestsWaitingForASubscription == 1 }
        #expect(await sent.all().isEmpty)

        await open.set([viewer, device])
        await broker.noteSubscribed(docId: "D")
        guard case .strokeOpRequest(let rid, "D", _, _, _, _)? = await sent.awaitMessage() else {
            Issue.record("the device is asked once it has the document"); return
        }
        await broker.handleReply(requestId: rid, bytes: nil, meta: Data("{}".utf8), failureReason: nil)
        _ = try await task.value
    }

    /// The wait is bounded per REQUEST: a device that says hello again and again does not keep
    /// one request waiting for ever (review of 2026-11-24 — the bound was per hello only).
    @Test func theWaitNeverOutlastsItsRequest() async {
        let wait = Duration.seconds(30)
        let broker = DeviceCommandBroker(resubscribeWait: wait)
        await broker.register(connectionId: UUID(), capabilities: ["controlSelection"]) { _ in }   // a hello just now
        let now = ContinuousClock.now
        // A request that began a whole wait ago is over, however fresh the newest hello is.
        #expect(await broker.resubscribeDeadline(capability: "controlSelection", deviceId: nil,
                                                 requestBegan: now.advanced(by: .seconds(-31))) == nil)
        // A request that begins now waits at most `wait` from now — and at most `wait` from the hello.
        let deadline = await broker.resubscribeDeadline(capability: "controlSelection", deviceId: nil, requestBegan: now)
        #expect(deadline != nil && deadline! <= now.advanced(by: wait))
        // A request that began 20 s ago has 10 s left, not 30.
        let late = await broker.resubscribeDeadline(capability: "controlSelection", deviceId: nil,
                                                    requestBegan: now.advanced(by: .seconds(-20)))
        #expect(late != nil && late! <= now.advanced(by: .seconds(10)))
        // Nothing that could serve the op: no wait at all.
        #expect(await broker.resubscribeDeadline(capability: "controlSelection+arrows", deviceId: nil, requestBegan: now) == nil)
    }

    /// A subscription that is reported WHILE the request is asking who has the document open is
    /// not waited for a second time: nothing would report it again, and the request used to sit
    /// out the rest of the wait (review of 2026-11-24).
    @Test func aSubscriptionReportedDuringTheLookupIsNotMissed() async throws {
        let broker = DeviceCommandBroker(resubscribeWait: .seconds(30))
        let open = OpenBox(), sent = SentBox(), asked = AskCounter()
        let device = UUID()
        await broker.register(connectionId: device, capabilities: ["controlSelection"]) { msg in Task { await sent.set(msg) } }
        await broker.setSubscriberLookup { _ in
            // The first answer is "nobody" — and before it is back with the broker, the device
            // subscribes and that is reported.
            let before = await open.get()
            if asked.bumpAndGet() == 1 {
                await open.set([device])
                await broker.noteSubscribed(docId: "D")
            }
            return before
        }
        let task = Task { try await selectionOp(broker) }
        guard case .strokeOpRequest(let rid, "D", _, _, _, _)? = await sent.awaitMessage() else {
            Issue.record("the request waited although the subscription had been reported"); return
        }
        #expect(await broker.requestsWaitingForASubscription == 0)
        await broker.handleReply(requestId: rid, bytes: nil, meta: Data("{}".utf8), failureReason: nil)
        _ = try await task.value
    }

    /// Without the setting — every other test's broker — nothing waits.
    @Test func withoutTheSettingTheAnswerIsAtOnce() async {
        let broker = DeviceCommandBroker()
        await broker.setSubscriberLookup { _ in [] }
        await broker.register(connectionId: UUID(), capabilities: ["controlSelection"]) { _ in }
        await #expect(throws: BrokerError.documentNotOpen) { _ = try await selectionOp(broker) }
        #expect(await broker.requestsWaitingForASubscription == 0)
    }

    /// An op any device can serve never waits for a subscription.
    @Test func anOpThatNeedsNoOpenDocumentDoesNotWait() async throws {
        let broker = DeviceCommandBroker(resubscribeWait: .seconds(30))
        let sent = SentBox()
        await broker.setSubscriberLookup { _ in [] }
        await broker.register(connectionId: UUID(), capabilities: ["authorStrokes"]) { msg in Task { await sent.set(msg) } }
        let task = Task { try await broker.requestStrokeOp(docId: "D", docBytes: Data(), spec: Data()) }
        guard case .strokeOpRequest(let rid, "D", _, _, _, _)? = await sent.awaitMessage() else {
            Issue.record("sent at once"); return
        }
        #expect(await broker.requestsWaitingForASubscription == 0)
        await broker.handleReply(requestId: rid, bytes: Data(), meta: nil, failureReason: nil)
        _ = try await task.value
    }
}

/// A request that finds no device connected WAITS a little for one, instead of failing at once.
///
/// The devices come back within seconds of the host's standby ending, of the app returning to the
/// front, of a server restart — and an agent's call that arrived in exactly those seconds was
/// answered `noDeviceAvailable` for a device that was already on its way.
@Suite struct DeviceWaitTests {
    typealias BrokerError = DeviceCommandBroker.DeviceCommandError

    @Test func aRequestWithNoDeviceIsServedByOneThatConnectsMeanwhile() async throws {
        let broker = DeviceCommandBroker(deviceWait: .seconds(30))
        let sent = SentBox()
        let task = Task { try await broker.requestCreation(docId: "D") }
        // The request is waiting — a state the broker reports, not a pause of the test's.
        await waitFor { await broker.requestsWaitingForADevice == 1 }
        #expect(await broker.requestsWaitingForADevice == 1)

        await broker.register(connectionId: UUID(), capabilities: ["createDoc"]) { msg in Task { await sent.set(msg) } }
        let request = try #require(await sent.awaitMessage(), "the device that connected is asked")
        guard case .createDocRequest(let rid, "D") = request else { Issue.record("wrong msg"); return }
        await broker.handleReply(requestId: rid, bytes: Data("T".utf8), failureReason: nil)
        #expect(try await task.value == Data("T".utf8))
        #expect(await broker.requestsWaitingForADevice == 0)
    }

    /// No device comes: the same error as before, after the wait and not sooner.
    @Test func withNoDeviceTheRequestFailsOnlyAfterTheWait() async {
        let wait = Duration.milliseconds(300)
        let broker = DeviceCommandBroker(deviceWait: wait)
        let before = ContinuousClock.now
        await #expect(throws: BrokerError.noDeviceAvailable) {
            _ = try await broker.requestCreation(docId: "D")
        }
        #expect(ContinuousClock.now - before >= wait)
        #expect(await broker.requestsWaitingForADevice == 0)
    }

    /// A device that cannot do this job is connected: waiting changes nothing, the cure is to
    /// update the app, and the error says so at once. (The wait is far longer than this test.)
    @Test func aConnectedDeviceWithoutTheCapabilityIsNotWaitedOn() async {
        let broker = DeviceCommandBroker(deviceWait: .seconds(120))
        await broker.register(connectionId: UUID(), capabilities: ["render"]) { _ in }
        let before = ContinuousClock.now
        do {
            _ = try await broker.requestCreation(docId: "D")
            Issue.record("expected an error")
        } catch let error as BrokerError {
            guard case .capabilityMissing = error else { Issue.record("got \(error)"); return }
        } catch { Issue.record("got \(error)") }
        #expect(ContinuousClock.now - before < .seconds(60))
    }

    /// A content fetch names ONE device, and its caller tries the next holder on a refusal: a wait
    /// here would stall every subscribe behind a holder that is away.
    @Test func aRequestForOneNamedDeviceDoesNotWait() async {
        let broker = DeviceCommandBroker(deviceWait: .seconds(120))
        let before = ContinuousClock.now
        await #expect(throws: BrokerError.noDeviceAvailable) {
            _ = try await broker.requestProvideContent(docId: "D", deviceId: "holder")
        }
        #expect(ContinuousClock.now - before < .seconds(60))
    }

    /// A device that connects WITHOUT the capability ends the wait: the answer is then the one
    /// that names the missing part.
    @Test func aDeviceThatCannotServeItEndsTheWait() async {
        let broker = DeviceCommandBroker(deviceWait: .seconds(120))
        let task = Task { try await broker.requestCreation(docId: "D") }
        await waitFor { await broker.requestsWaitingForADevice == 1 }
        await broker.register(connectionId: UUID(), capabilities: ["render"]) { _ in }
        do {
            _ = try await task.value
            Issue.record("expected an error")
        } catch let error as BrokerError {
            guard case .capabilityMissing = error else { Issue.record("got \(error)"); return }
        } catch { Issue.record("got \(error)") }
    }

    /// D7: the only device leaves before it answers a pure op, and comes back (a new connection)
    /// within the reconnect wait: the op is sent again there and the caller gets its answer.
    @Test func anOpWhoseDeviceLeftIsSentAgainToTheDeviceThatComesBack() async throws {
        let broker = DeviceCommandBroker(deviceWait: .seconds(5))   // reconnect wait 20 s
        let first = SentBox(), second = SentBox()
        let a = UUID()
        await broker.register(connectionId: a, capabilities: ["authorStrokes"]) { msg in Task { await first.set(msg) } }
        let task = Task { try await broker.requestStrokeOp(docId: "D", docBytes: Data("B".utf8), spec: Data("{}".utf8)) }
        _ = try #require(await first.awaitMessage(), "the first device is asked")
        await broker.unregister(connectionId: a)
        await broker.register(connectionId: UUID(), capabilities: ["authorStrokes"]) { msg in Task { await second.set(msg) } }
        let again = try #require(await second.awaitMessage(), "the op is sent again to the device that came back")
        guard case .strokeOpRequest(let rid, "D", _, _, _, _) = again else { Issue.record("wrong msg: \(again)"); return }
        await broker.handleReply(requestId: rid, bytes: Data("R".utf8), failureReason: nil)
        #expect(try await task.value.bytes == Data("R".utf8))
    }

    /// Right after the last device left, a request that finds none waits the longer reconnect
    /// wait; long after, the ordinary one.
    @Test func theWaitIsLongerRightAfterTheLastDeviceLeft() async {
        let broker = DeviceCommandBroker(deviceWait: .seconds(5))
        #expect(await broker.currentDeviceWait == .seconds(5), "no device ever left")
        let a = UUID()
        await broker.register(connectionId: a, capabilities: ["createDoc"]) { _ in }
        await broker.unregister(connectionId: a)
        #expect(await broker.currentDeviceWait == .seconds(20))
    }

    /// The wording of an absence: seconds while it is short, minutes after that.
    @Test func anAbsenceIsWordedInSecondsThenMinutes() {
        #expect(DeviceCommandBroker.worded(.seconds(12)) == "12 s")
        #expect(DeviceCommandBroker.worded(.milliseconds(400)) == "under a second")
        #expect(DeviceCommandBroker.worded(.seconds(89)) == "89 s")
        #expect(DeviceCommandBroker.worded(.seconds(200)) == "3 min")
        #expect(DeviceCommandBroker.worded(.seconds(7300)) == "2 h")
    }

    /// What the error text is made from: when the last device left.
    @Test func theBrokerKnowsWhenTheLastDeviceLeft() async {
        let broker = DeviceCommandBroker()
        #expect(await broker.lastDeviceLeftAgo == nil, "no device was ever connected")
        let id = UUID()
        await broker.register(connectionId: id, capabilities: ["render"]) { _ in }
        #expect(await broker.lastDeviceLeftAgo == nil, "one is connected")
        await broker.unregister(connectionId: id)
        let ago = await broker.lastDeviceLeftAgo
        #expect(ago != nil)
    }
}
