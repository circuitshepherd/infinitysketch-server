import Foundation
import Testing
import MCP
@testable import InfSketchServerKit

/// The drawing agents' note, round of 2026-11-29: S10 (a batch op uses an earlier op's result),
/// S16 (measure a text or a formula without adding it), S17 (listing filters), D7 (the
/// `noDeviceAvailable` text names the kind of device that left). The pure parts first.
@Suite struct AgentRound5PureTests {

    // MARK: S10

    @Test func aReferenceIsReplacedByTheEarlierResultsField() throws {
        let earlier: [Value?] = [
            .object(["id": .string("A"), "createdArrowIds": .array([.string("x"), .string("y")])]),
            .object(["arrowIds": .array([.string("z")])]),
        ]
        let args: [String: Value] = [
            "id": .object(["fromOp": .int(0), "field": .string("id")]),
            "arrowIds": .array([.object(["fromOp": .int(0), "field": .string("createdArrowIds")]),
                                .string("w"),
                                .object(["fromOp": .int(1), "field": .string("arrowIds")])]),
            "one": .object(["fromOp": .int(0), "field": .string("createdArrowIds"), "index": .int(1)]),
            "color": .string("#FF0000"),
        ]
        let out = try MCPAdapter.substitutingOpResults(args, earlier: earlier, opIndex: 2).get()
        #expect(out["id"] == .string("A"))
        #expect(out["arrowIds"] == .array([.string("x"), .string("y"), .string("w"), .string("z")]),
                "a list from a reference is spliced into the list it stands in")
        #expect(out["one"] == .string("y"))
        #expect(out["color"] == .string("#FF0000"))
    }

    @Test func aReferenceToALaterOpOrAMissingFieldIsRefusedByName() {
        let earlier: [Value?] = [.object(["id": .string("A")])]
        let forward = MCPAdapter.substitutingOpResults(
            ["id": .object(["fromOp": .int(1), "field": .string("id")])], earlier: earlier, opIndex: 1)
        guard case .failure(let e1) = forward else { Issue.record("a forward reference passed"); return }
        #expect(e1.message.contains("BEFORE"))
        let missing = MCPAdapter.substitutingOpResults(
            ["ids": .array([.object(["fromOp": .int(0), "field": .string("createdTextIds")])])], earlier: earlier, opIndex: 1)
        guard case .failure(let e2) = missing else { Issue.record("a missing field passed"); return }
        #expect(e2.message.contains("createdTextIds") && e2.message.contains("id"), "\(e2.message)")
        let index = MCPAdapter.substitutingOpResults(
            ["id": .object(["fromOp": .int(0), "field": .string("id"), "index": .int(0)])], earlier: earlier, opIndex: 1)
        guard case .failure(let e3) = index else { Issue.record("an index into a string passed"); return }
        #expect(e3.message.contains("not a list"))
    }

    @Test func aPlainObjectArgumentIsNotAReference() throws {
        // placeBy, nodes and spans are objects too; only an object with `fromOp` is a reference.
        let args: [String: Value] = ["placeBy": .object(["row": .string("top"), "column": .string("left")])]
        let out = try MCPAdapter.substitutingOpResults(args, earlier: [], opIndex: 0).get()
        #expect(out == args)
    }

    // MARK: S17

    static let listing = #"""
    [{"id":"a","tags":["card1","title"],"text":"A","canvasBounds":[0,0,10,10]},
     {"id":"b","tags":["card1"],"text":"B","canvasBounds":[0,20,10,10]},
     {"id":"c","tags":[],"text":"C","canvasBounds":[0,40,10,10]}]
    """#

    private func filtered(_ arguments: [String: Value]) throws -> [[String: Value]] {
        let result = CallTool.Result(content: [.text(text: Self.listing, annotations: nil, _meta: nil)])
        let out = MCPAdapter.filteredListing(result, arguments)
        let text = out.content.compactMap { if case .text(let t, _, _) = $0 { t } else { nil } }.joined()
        let array = try JSONDecoder().decode([Value].self, from: Data(text.utf8))
        return array.compactMap(\.objectValue)
    }

    @Test func aListingIsNarrowedByIdsTagsAndFields() throws {
        #expect(try filtered(["ids": .array([.string("b"), .string("c")])]).map { $0["id"] } == [.string("b"), .string("c")])
        #expect(try filtered(["tags": .array([.string("card1")])]).count == 2)
        #expect(try filtered(["tags": .array([.string("card1"), .string("title")]), "match": .string("all")])
            .map { $0["id"] } == [.string("a")])
        #expect(try filtered(["tags": .array([.string("title"), .string("nope")])]).map { $0["id"] } == [.string("a")],
                "any is the default")
        let slim = try filtered(["fields": .array([.string("canvasBounds")])])
        #expect(slim.count == 3)
        #expect(slim.allSatisfy { Set($0.keys) == ["id", "canvasBounds"] }, "id is always kept")
    }

    @Test func withoutFiltersTheListingIsUntouched() {
        let result = CallTool.Result(content: [.text(text: Self.listing, annotations: nil, _meta: nil)])
        let out = MCPAdapter.filteredListing(result, ["docId": .string("d")])
        #expect(out.content == result.content)
    }

    // MARK: B6 / S19

    @Test func aDocumentsRevisionIsKeptAndOnlyGrows() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("revisions-\(UUID().uuidString)", isDirectory: true)
        let store = DirectoryDocumentStore(directory: dir)
        #expect(store.revision(of: "d") == nil)
        store.recordRevision(5, for: "d")
        store.recordRevision(3, for: "d")
        #expect(store.revision(of: "d") == 5, "a lower revision changes nothing")
        // Read back by another store on the same folder: it is on disk.
        #expect(DirectoryDocumentStore(directory: dir).revisions() == ["d": 5])
        // A session starts from it.
        let session = DocumentSession(docId: "d", store: store, bufferLimit: 16, bytes: Data("{}".utf8))
        #expect(await session.seq == 5)
    }

    // MARK: D7

    @Test func theAdviceFollowsTheKindOfDevice() {
        #expect(!MCPAdapter.reconnectAdvice(forKind: "mac").contains("screen locks"))
        #expect(MCPAdapter.reconnectAdvice(forKind: "ipad").contains("An iPad disconnects when its screen locks"))
        #expect(MCPAdapter.reconnectAdvice(forKind: nil).contains("A phone or tablet"))
    }
}

#if MCP_SSE_CLIENT

import InfSketchWire

extension MCPAdapterTests {
/// The same through a real MCP client against a running server, with fake devices. Nested in
/// the serialized `MCPAdapterTests` for the reason `FormulaToolsTests` gives.
@Suite(.serialized) struct AgentRound5Tests {
    typealias D = FormulaDocJSONTests

    private func startServer() async throws -> (InfSketchServer, UInt16, Task<Void, any Error>) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-round5-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = DirectoryDocumentStore(directory: dir)
        try store.save(docId: "d", bytes: D.document)
        let server = InfSketchServer(port: 0, docsDirectory: dir, config: SessionConfig())
        let task = Task { try await server.run() }
        try await server.waitUntilListening()
        let port = try #require(await server.listeningPort)
        return (server, port, task)
    }

    private func connectedClient(port: UInt16) async throws -> Client {
        let transport = HTTPClientTransport(endpoint: URL(string: "http://127.0.0.1:\(port)/mcp")!,
                                            sseInitializationTimeout: 0.5)
        let client = Client(name: "agent-round5-test-client", version: "0.0.1")
        _ = try await client.connect(transport: transport)
        return client
    }

    private func text(_ content: [Tool.Content]) -> String {
        content.compactMap { if case .text(let t, _, _) = $0 { return t } else { return nil } }.joined()
    }

    private func raw(_ client: Client, _ docId: String) async throws -> Data {
        let contents = try await client.readResource(uri: "infsketch://doc/\(docId)/raw")
        return Data(base64Encoded: try #require(contents.first?.blob)) ?? Data()
    }

    static let reply = Data(#"{"aaa001_thumbnailData":"","placedObjects":["after"]}"#.utf8)
    static let formulaMeta = Data(#"{"canvasBaseline":[40,71],"canvasBounds":[40,50,30,28],"id":"EEEEEEEE-0000-0000-0000-000000000002","typeset":true}"#.utf8)

    /// S10 end to end: the second op's `id` is the first op's new formula.
    @Test func aBatchOpTakesTheIdAnEarlierOpMade() async throws {
        let (server, port, task) = try await startServer()
        defer { task.cancel() }
        let client = try await connectedClient(port: port)
        defer { Task { await client.disconnect() } }
        let device = try await FakeStrokeOpDevice(port: port, autoReply: .bytesWithMeta(bytes: Self.reply, meta: Self.formulaMeta),
                                                  capabilities: ["formulas"])
        defer { Task { await device.close() } }

        let (content, isError) = try await client.callTool(name: "batch", arguments: [
            "docId": "d",
            "ops": [
                ["tool": "add_formula", "arguments": ["latex": "x", "canvasX": 40, "canvasY": 71]],
                ["tool": "edit_formula", "arguments": ["id": ["fromOp": 0, "field": "id"], "fontSize": 30]],
            ],
        ])
        #expect(isError != true, "\(text(content))")
        let requests = await device.receivedRequests
        #expect(requests.count == 2)
        let last = try #require(requests.last)
        let second = try #require(try JSONSerialization.jsonObject(with: last.spec) as? [String: Any])
        #expect(second["id"] as? String == "EEEEEEEE-0000-0000-0000-000000000002")

        // A field the earlier result does not have fails the batch, naming it, and writes nothing.
        let before = try await raw(client, "d")
        let (bad, badError) = try await client.callTool(name: "batch", arguments: [
            "docId": "d",
            "ops": [
                ["tool": "add_formula", "arguments": ["latex": "x", "canvasX": 40, "canvasY": 71]],
                ["tool": "edit_formula", "arguments": ["id": ["fromOp": 0, "field": "createdArrowIds"], "fontSize": 30]],
            ],
        ])
        #expect(badError == true)
        #expect(text(bad).contains("createdArrowIds"), "\(text(bad))")
        #expect(try await raw(client, "d") == before)
        await server.stop()
    }

    /// S16: a dry run measures and writes nothing.
    @Test func aDryRunMeasuresAFormulaAndWritesNothing() async throws {
        let (server, port, task) = try await startServer()
        defer { task.cancel() }
        let client = try await connectedClient(port: port)
        defer { Task { await client.disconnect() } }
        let device = try await FakeStrokeOpDevice(port: port, autoReply: .bytesWithMeta(bytes: Self.reply, meta: Self.formulaMeta),
                                                  capabilities: ["formulas"])
        defer { Task { await device.close() } }
        let before = try await raw(client, "d")

        let (content, isError) = try await client.callTool(name: "add_formula", arguments: [
            "docId": "d", "latex": "x^2", "canvasX": 40, "canvasY": 71, "dryRun": true])
        #expect(isError != true, "\(text(content))")
        let reply = try #require(try JSONSerialization.jsonObject(with: Data(text(content).utf8)) as? [String: Any])
        #expect(reply["dryRun"] as? Bool == true)
        #expect(reply["canvasBounds"] as? [Double] == [40, 50, 30, 28])
        #expect(reply["canvasBaseline"] as? [Double] == [40, 71])
        #expect(reply["id"] == nil && reply["seq"] == nil)
        #expect(try await raw(client, "d") == before)
        await server.stop()
    }

    /// S16 for a text: even a call without a style goes to a device, which alone can measure.
    @Test func aDryRunMeasuresATextAndWritesNothing() async throws {
        let (server, port, task) = try await startServer()
        defer { task.cancel() }
        let client = try await connectedClient(port: port)
        defer { Task { await client.disconnect() } }
        let meta = Data(#"{"id": "11111111-2222-3333-4444-555555555555", "canvasBounds": "10.0, 20.0, 50.5, 21.0", "canvasBaseline": "10.0, 37.0"}"#.utf8)
        let device = try await FakeStrokeOpDevice(port: port, autoReply: .bytesWithMeta(bytes: Self.reply, meta: meta),
                                                  capabilities: ["authorText"])
        defer { Task { await device.close() } }
        let before = try await raw(client, "d")

        let (content, isError) = try await client.callTool(name: "add_text", arguments: [
            "docId": "d", "text": "label", "canvasX": 10, "canvasY": 20, "dryRun": true])
        #expect(isError != true, "\(text(content))")
        let reply = try #require(try JSONSerialization.jsonObject(with: Data(text(content).utf8)) as? [String: Any])
        #expect(reply["dryRun"] as? Bool == true)
        #expect(reply["canvasBounds"] as? [Double] == [10, 20, 50.5, 21])
        #expect(reply["canvasBaseline"] as? [Double] == [10, 37])
        #expect(await device.receivedRequests.count == 1)
        #expect(try await raw(client, "d") == before)

        // And a real add says the baseline too (S17).
        let (added, addedError) = try await client.callTool(name: "add_text", arguments: [
            "docId": "d", "text": "label", "canvasX": 10, "canvasY": 20, "fontSize": 17])
        #expect(addedError != true, "\(text(added))")
        #expect(text(added).contains("canvasBaseline: [10.0, 37.0]"), "\(text(added))")
        await server.stop()
    }

    /// B6: the count goes on after the server (and so every session) starts again, and list_docs
    /// says where it stands (S19).
    @Test func seqGoesOnAcrossAServerRestart() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-round5-restart-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try DirectoryDocumentStore(directory: dir).save(docId: "d", bytes: D.document)
        func run(_ body: (Client) async throws -> Void) async throws {
            let server = InfSketchServer(port: 0, docsDirectory: dir, config: SessionConfig())
            let task = Task { try await server.run() }
            defer { task.cancel() }
            try await server.waitUntilListening()
            let client = try await connectedClient(port: try #require(await server.listeningPort))
            try await body(client)
            await client.disconnect()
            await server.stop()
        }
        func addText(_ client: Client) async throws -> String {
            let (content, isError) = try await client.callTool(name: "add_text", arguments: [
                "docId": "d", "text": "t", "canvasX": 0, "canvasY": 0])
            #expect(isError != true, "\(text(content))")
            return text(content)
        }
        try await run { (client: Client) async throws in
            #expect(try await addText(client).hasSuffix("at seq 1"))
            #expect(try await addText(client).hasSuffix("at seq 2"))
        }
        try await run { (client: Client) async throws in
            #expect(try await addText(client).hasSuffix("at seq 3"), "the count goes on, it does not start at 1")
            let (listed, _) = try await client.callTool(name: "list_docs", arguments: [:])
            #expect(text(listed).contains("\"revision\":3"), "\(text(listed))")
        }
    }

    /// S12: a device that keeps batch sessions is told the session in each op of a batch (and is
    /// asked for the real bytes when the result is a token); one that does not is asked as before.
    @Test func aBatchNamesItsSessionOnlyToADeviceThatKeepsThem() async throws {
        let (server, port, task) = try await startServer()
        defer { task.cancel() }
        let client = try await connectedClient(port: port)
        defer { Task { await client.disconnect() } }
        let ops: Value = .array([
            ["tool": "add_formula", "arguments": ["latex": "x", "canvasX": 40, "canvasY": 71]],
            ["tool": "add_formula", "arguments": ["latex": "y", "canvasX": 40, "canvasY": 91]],
        ])
        let old = try await FakeStrokeOpDevice(port: port, autoReply: .bytesWithMeta(bytes: Self.reply, meta: Self.formulaMeta),
                                               capabilities: ["formulas"])
        _ = try await client.callTool(name: "batch", arguments: ["docId": "d", "ops": ops])
        for request in await old.receivedRequests {
            let spec = try #require(try JSONSerialization.jsonObject(with: request.spec) as? [String: Any])
            #expect(spec["batchSession"] == nil)
        }
        await old.close()
        // A state, not a time: the server has noticed the close when no device is listed.
        for _ in 0..<100 {
            let (listed, _) = try await client.callTool(name: "list_open_docs", arguments: [:])
            if text(listed).contains("\"count\":0") { break }
            try await Task.sleep(for: .milliseconds(10))
        }

        let keeper = try await FakeStrokeOpDevice(port: port, autoReply: .bytesWithMeta(bytes: Self.reply, meta: Self.formulaMeta),
                                                  capabilities: ["formulas", "batchSessions"])
        defer { Task { await keeper.close() } }
        let (content, isError) = try await client.callTool(name: "batch", arguments: ["docId": "d", "ops": ops])
        #expect(isError != true, "\(text(content))")
        let sessions = try await keeper.receivedRequests.map { request -> String? in
            (try JSONSerialization.jsonObject(with: request.spec) as? [String: Any])?["batchSession"] as? String
        }
        #expect(sessions.count == 2 && sessions.allSatisfy { $0 != nil } && Set(sessions).count == 1, "\(sessions)")
        await server.stop()
    }

    /// D7: the refusal names the kind of the device that left, and gives a Mac no advice about
    /// a locked screen.
    @Test func noDeviceAvailableNamesTheKindThatLeft() async throws {
        let (server, port, task) = try await startServer()
        defer { task.cancel() }
        let client = try await connectedClient(port: port)
        defer { Task { await client.disconnect() } }
        let device = try await FakeStrokeOpDevice(port: port, autoReply: .bytes(Self.reply),
                                                  capabilities: ["formulas", "kind:mac"])
        await device.close()
        var reply = ""
        for _ in 0..<50 {  // the server notices the close a moment later
            let (content, _) = try await client.callTool(name: "add_formula", arguments: [
                "docId": "d", "latex": "x", "canvasX": 0, "canvasY": 0])
            reply = text(content)
            if reply.contains("disconnected") { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(reply.contains("the last one, a Mac, disconnected"), "\(reply)")
        #expect(!reply.contains("screen locks"), "\(reply)")
        await server.stop()
    }
}
}

#endif  // MCP_SSE_CLIENT

/// The Bonjour announcement's TXT record and, on Linux, the keep-awake inhibitor's arguments.
@Suite struct ServiceAnnouncerTests {
    @Test func theTXTRecordIsOneLengthPrefixedEntry() {
        let txt = ServiceAnnouncer.txtRecord(serverId: "ABC")
        #expect(txt == Data([12]) + Data("serverId=ABC".utf8))
    }

    #if os(Linux)
    @Test func theInhibitorHoldsIdleForAsLongAsTheServerRuns() {
        let args = SystemHostAwake.inhibitArguments(pid: 42)
        #expect(args.contains("--what=idle") && args.contains("--pid=42"))
    }
    #endif
}
