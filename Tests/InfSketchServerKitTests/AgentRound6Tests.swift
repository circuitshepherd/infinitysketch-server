import Foundation
import Testing
import MCP
@testable import InfSketchServerKit

/// The drawing agents' note, round of 2026-12-05: S23 (a render's candidate arrows without their
/// styles), S24 (a formula's math axis), S13's missing sentence, and the small ones (`add_text`
/// given a `styleBase`, what `list_arrows`' box is, why `list_fonts` takes a document).
@Suite struct AgentRound6PureTests {

    // MARK: S23

    static let metadata = #"""
    {"arrows":[{"canvasBounds":[1,2,3,4],"index":0,"style":{"color":"#000000FF","drawnWidth":2,"headAngle":32.005}},{"canvasBounds":[5,6,7,8],"index":1,"style":{"color":"#FF0000FF","drawnWidth":4,"headAngle":20}}],"canvasRect":[0,0,10,10],"restyledArrows":[{"canvasBounds":[9,9,1,1],"id":"A","style":{"color":"#00FF00FF","drawnWidth":1,"headAngle":40}}]}
    """#

    private func narrowed(_ fields: [String]?) throws -> [String: Value] {
        let text = MCPAdapter.renderMetadata(Self.metadata, arrowFields: fields)
        return try #require(try JSONDecoder().decode(Value.self, from: Data(text.utf8)).objectValue)
    }

    @Test func withoutArrowFieldsTheMetadataIsUntouched() {
        #expect(MCPAdapter.renderMetadata(Self.metadata, arrowFields: nil) == Self.metadata)
        #expect(MCPAdapter.renderMetadata("not json", arrowFields: []) == "not json")
        #expect(MCPAdapter.renderMetadata(#"{"canvasRect":[0,0,1,1]}"#, arrowFields: []) == #"{"canvasRect":[0,0,1,1]}"#,
                "a render without arrows is not rewritten")
    }

    @Test func anEmptyListLeavesTheBoxAndWhatNamesTheArrow() throws {
        let out = try narrowed([])
        let arrows = try #require(out["arrows"]?.arrayValue).compactMap(\.objectValue)
        #expect(arrows.count == 2)
        #expect(arrows.allSatisfy { Set($0.keys) == ["index", "canvasBounds"] })
        #expect(arrows[1]["canvasBounds"] == .array([.int(5), .int(6), .int(7), .int(8)]))
        let restyled = try #require(out["restyledArrows"]?.arrayValue).compactMap(\.objectValue)
        #expect(restyled.allSatisfy { Set($0.keys) == ["id", "canvasBounds"] })
        #expect(out["canvasRect"] != nil, "the rest of the metadata stays")
    }

    @Test func aStyleFieldsNameKeepsThatFieldAndStyleKeepsAllOfThem() throws {
        let some = try #require(try narrowed(["drawnWidth", "color"])["arrows"]?.arrayValue).compactMap(\.objectValue)
        #expect(some.allSatisfy { Set($0.keys) == ["index", "canvasBounds", "style"] })
        #expect(some.allSatisfy { Set($0["style"]?.objectValue?.keys.map { $0 } ?? []) == ["drawnWidth", "color"] })
        let all = try #require(try narrowed(["style"])["arrows"]?.arrayValue).compactMap(\.objectValue)
        #expect(all.allSatisfy { $0["style"]?.objectValue?.count == 3 })
        let none = try #require(try narrowed(["noSuchField"])["arrows"]?.arrayValue).compactMap(\.objectValue)
        #expect(none.allSatisfy { Set($0.keys) == ["index", "canvasBounds"] }, "a style with nothing left is left out")
    }

    @Test func renderSketchDeclaresArrowFieldsAndDoesNotRelayIt() throws {
        let tool = try #require(MCPAdapter.toolDefinitions.first { $0.name == "render_sketch" })
        #expect(MCPAdapter.declaredArguments(of: tool).contains("arrowFields"))
        #expect(!MCPAdapter.renderSpecParameterNames.contains("arrowFields"),
                "the server narrows the device's answer; the device is not asked")
    }

    // MARK: add_text and styleBase

    @Test func addTextTakesTheFactoryStyleBaseAndRefusesTheUsers() {
        #expect(MCPAdapter.addTextStyleBaseRefusal(["styleBase": .string("factory")]) == nil)
        #expect(MCPAdapter.addTextStyleBaseRefusal([:]) == nil)
        #expect(MCPAdapter.addTextStyleBaseRefusal(nil) == nil)
        let refusal = MCPAdapter.addTextStyleBaseRefusal(["styleBase": .string("user")])
        #expect(refusal?.hasPrefix("invalidArgument: styleBase") == true)
        #expect(refusal?.contains("factory") == true, "\(refusal ?? "nil")")
        #expect(MCPAdapter.addTextStyleBaseRefusal(["styleBase": .int(1)])?.hasPrefix("invalidArgument: styleBase") == true)
    }

    // MARK: a pair that is not a pair

    /// `scale: 2` was relayed and came back as the device's bare `invalidSpec`; every other wrong
    /// argument is named by the server (the drawing agents' check of round 6).
    @Test func aPairArgumentThatIsNotAPairIsRefusedByName() {
        #expect(MCPAdapter.pairArgumentRefusal(["scale": .int(2)])
                == "invalidArgument: scale — [sx, sy], two numbers (a uniform scale of 2 is [2, 2])")
        #expect(MCPAdapter.pairArgumentRefusal(["scale": .double(0.5)])
                == "invalidArgument: scale — [sx, sy], two numbers (a uniform scale of 0.5 is [0.5, 0.5])")
        #expect(MCPAdapter.pairArgumentRefusal(["scale": .array([.int(2)])]) == "invalidArgument: scale — [sx, sy], two numbers")
        #expect(MCPAdapter.pairArgumentRefusal(["scale": .array([.int(2), .string("x")])]) == "invalidArgument: scale — [sx, sy], two numbers")
        #expect(MCPAdapter.pairArgumentRefusal(["canvasTranslate": .double(5)]) == "invalidArgument: canvasTranslate — [dx, dy], two numbers")
        #expect(MCPAdapter.pairArgumentRefusal(["canvasAnchor": .string("center")]) == "invalidArgument: canvasAnchor — [x, y], two numbers")
        #expect(MCPAdapter.pairArgumentRefusal(["scale": .array([.int(2), .double(0.5)]),
                                               "canvasTranslate": .array([.int(1), .int(2)])]) == nil)
        #expect(MCPAdapter.pairArgumentRefusal(["scale": .null]) == nil)
        #expect(MCPAdapter.pairArgumentRefusal(["rotate": .int(90)]) == nil)
        #expect(MCPAdapter.pairArgumentRefusal(nil) == nil)
    }

    // MARK: what the descriptions say

    private func description(_ name: String) throws -> String {
        try #require(MCPAdapter.toolDefinitions.first { $0.name == name }?.description)
    }

    private func propertyDescription(_ tool: String, _ property: String) throws -> String {
        let t = try #require(MCPAdapter.toolDefinitions.first { $0.name == tool })
        guard case .object(let schema) = t.inputSchema, case .object(let properties)? = schema["properties"],
              case .object(let p)? = properties[property], case .string(let d)? = p["description"] else {
            Issue.record("\(tool) has no described property \(property)"); return ""
        }
        return d
    }

    /// S13: how large a formula in a text is, and what a span's size means for it.
    @Test func theTextToolsSayHowLargeAFormulaInATextIs() throws {
        for tool in ["add_text", "edit_text"] {
            let d = try propertyDescription(tool, "inlineMath")
            #expect(d.contains("x-height"), "\(tool).inlineMath: \(d)")
            #expect(d.contains("span"), "\(tool).inlineMath says what a span's fontSize does")
            // Inter's x-height follows its optical size: 1.235 times up to 14 pt, 1.167 from
            // 32 pt. The app pins the numbers (`MathXHeightMarkerTests`); the text said 1.27 and
            // 1.2, worked out from the math font's x-height entry (0.431) where the app matches
            // the top of its x's ink (0.442) — the drawing agents measured the difference.
            #expect(d.contains("1.235") && d.contains("1.167") && d.contains("32 pt"), "\(tool).inlineMath: \(d)")
            #expect(!d.contains("1.27"), "\(tool).inlineMath: \(d)")
        }
        #expect(AgentGuide.markdown.contains("x-height"))
    }

    /// S24 and the small ones.
    @Test func theDescriptionsNameTheNewFacts() throws {
        for tool in ["add_formula", "edit_formula", "list_formulas"] {
            #expect(try description(tool).contains("canvasAxis"), "\(tool)")
        }
        let arrows = try description("list_arrows")
        #expect(arrows.lowercased().contains("center line") && arrows.contains("add_shape"), "which box list_arrows gives")
        #expect(arrows.contains("32.005"), "the default head angle as listed")
        #expect(try description("add_arrow").contains("canvasBounds"), "add_arrow's reply names the ink's box")
        #expect(try propertyDescription("list_fonts", "docId").contains("any document"))
        #expect(try propertyDescription("add_text", "styleBase").contains("factory"))
    }
}
