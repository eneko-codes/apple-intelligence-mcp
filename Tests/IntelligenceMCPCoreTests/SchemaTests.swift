import Foundation
import Testing

@testable import IntelligenceMCPCore

@Suite("Schema nodes")
struct SchemaTests {

    private func parse(_ root: Value, dependencies: [Value]? = nil) throws -> SchemaDefinition {
        var arguments: [String: Value] = ["root": root]
        if let dependencies { arguments["dependencies"] = .array(dependencies) }
        var notices: [String] = []
        return try SchemaParser.definition(from: Fields(arguments), notices: &notices)
    }

    private func refusal(_ root: Value, dependencies: [Value]? = nil) -> String? {
        do {
            _ = try parse(root, dependencies: dependencies)
            return nil
        } catch let error as ToolError {
            return error.message
        } catch {
            return "other: \(error)"
        }
    }

    @Test("An object with typed, described, optional properties is read as written")
    func objectNode() throws {
        let definition = try parse([
            "object": [
                "name": "Person", "description": "Someone invented",
                "properties": [
                    ["name": "reasoning", "schema": ["type": ["name": "String"]]],
                    [
                        "name": "age", "description": "Years", "isOptional": true,
                        "schema": ["type": ["name": "Int", "guides": ["range": ["lowerBound": 0, "upperBound": 120]]]],
                    ],
                ],
            ]
        ])
        guard case .object(let name, let description, let explicitNil, let properties) = definition.root else {
            Issue.record("not an object")
            return
        }
        #expect(name == "Person")
        #expect(description == "Someone invented")
        #expect(!explicitNil)
        #expect(properties.map(\.name) == ["reasoning", "age"])
        #expect(properties[1].isOptional)
        #expect(
            properties[1].schema
                == .scalar(kind: .int, guides: ScalarGuides(range: Decimal(0)...Decimal(120))))
    }

    @Test("Every node kind has its own key and is read")
    func everyKind() throws {
        let strings = try parse(["anyOfStrings": ["name": "Colour", "choices": ["red", "blue"]]])
        #expect(strings.root == .anyOfStrings(name: "Colour", description: nil, choices: ["red", "blue"]))
        let schemas = try parse([
            "anyOfSchemas": [
                "name": "Shape",
                "choices": [["referenceTo": "Circle"], ["type": ["name": "Bool"]]],
            ]
        ])
        #expect(
            schemas.root
                == .anyOfSchemas(
                    name: "Shape", description: nil,
                    choices: [.referenceTo("Circle"), .scalar(kind: .bool, guides: ScalarGuides())]))
        let array = try parse([
            "arrayOf": ["itemSchema": ["type": ["name": "Double"]], "minimumElements": 1, "maximumElements": 3]
        ])
        #expect(
            array.root
                == .arrayOf(
                    item: .scalar(kind: .double, guides: ScalarGuides()), minimumElements: 1,
                    maximumElements: 3))
        #expect(try parse(["null": true]).root == .null)
        #expect(try parse(["referenceTo": "Node"]).root == .referenceTo("Node"))
        let dependent = try parse(
            ["referenceTo": "Circle"],
            dependencies: [["object": ["name": "Circle", "properties": []]]])
        #expect(dependent.dependencies.count == 1)
    }

    @Test("Scalar guides are typed: string guides on strings, bounds on numbers")
    func guides() throws {
        let string = try parse([
            "type": ["name": "String", "guides": ["constant": "a", "anyOf": ["a", "b"], "pattern": "\\d{3}"]]
        ])
        #expect(
            string.root
                == .scalar(
                    kind: .string,
                    guides: ScalarGuides(constant: "a", anyOf: ["a", "b"], pattern: "\\d{3}")))
        let decimal = try parse(["type": ["name": "Decimal", "guides": ["minimum": 1.5, "maximum": 9]]])
        #expect(
            decimal.root
                == .scalar(
                    kind: .decimal,
                    guides: ScalarGuides(minimum: Decimal(string: "1.5"), maximum: Decimal(9))))
    }

    @Test("An Int bound up to the largest Int is accepted")
    func largestIntBound() throws {
        let definition = try parse(["type": ["name": "Int", "guides": ["maximum": .int(Int.max)]]])
        #expect(
            definition.root == .scalar(kind: .int, guides: ScalarGuides(maximum: Decimal(Int.max))))
    }

    @Test("Refused: no kind, two kinds, an unknown key, an unknown type")
    func shapeRefusals() {
        #expect(refusal([:])?.contains("exactly one of") == true)
        #expect(refusal(["null": true, "referenceTo": "A"])?.contains("exactly one of") == true)
        #expect(refusal(["union": ["a"]])?.contains("Allowed:") == true)
        #expect(refusal(["type": ["name": "Date"]])?.contains("one of String, Int, Double, Float, Decimal, Bool") == true)
        #expect(refusal(["null": false])?.contains("true was expected") == true)
        #expect(refusal(["object": ["name": "A", "properties": [["name": "p"]]]])?.contains("schema") == true)
    }

    @Test("Refused: a minimum above its maximum, which the model fails on at generation")
    func boundsOrder() {
        #expect(refusal(["type": ["name": "Int", "guides": ["minimum": 9, "maximum": 3]]])?.contains("above") == true)
        #expect(
            refusal(["type": ["name": "Int", "guides": ["range": ["lowerBound": 9, "upperBound": 3]]]])?
                .contains("above") == true)
        #expect(
            refusal(["type": ["name": "Double", "guides": ["minimum": 5, "range": ["lowerBound": 0, "upperBound": 2]]]])?
                .contains("above") == true)
        #expect(refusal(["type": ["name": "Int", "guides": ["minimum": 1.5]]])?.contains("whole number") == true)
        #expect(refusal(["arrayOf": ["itemSchema": ["null": true], "minimumElements": 5, "maximumElements": 2]])?.contains("above") == true)
    }

    @Test("Refused: guides that do not belong to the type, empty choices, a pattern that is not a regular expression")
    func guideRefusals() {
        #expect(refusal(["type": ["name": "Int", "guides": ["pattern": "a"]]])?.contains("Allowed:") == true)
        #expect(refusal(["type": ["name": "String", "guides": ["minimum": 1]]])?.contains("Allowed:") == true)
        #expect(refusal(["type": ["name": "Bool", "guides": ["constant": "a"]]]) != nil)
        #expect(refusal(["type": ["name": "String", "guides": ["anyOf": []]]])?.contains("no choices") == true)
        #expect(refusal(["anyOfStrings": ["name": "A", "choices": []]])?.contains("no choices") == true)
        #expect(refusal(["anyOfSchemas": ["name": "A", "choices": []]])?.contains("no choices") == true)
        #expect(refusal(["type": ["name": "String", "guides": ["pattern": "("]]])?.contains("regular expression") == true)
    }

    @Test("Refused: a schema nested deeper than allowed, or with more nodes than allowed")
    func sizeLimits() {
        var deep: Value = ["null": true]
        for _ in 0..<(SchemaLimits.maximumDepth + 1) {
            deep = ["arrayOf": ["itemSchema": deep]]
        }
        #expect(refusal(deep)?.contains("nest at most") == true)

        let many = (0..<(SchemaLimits.maximumNodes + 1)).map { _ in Value.object(["null": true]) }
        #expect(
            refusal(["anyOfSchemas": ["name": "Many", "choices": .array(many)]])?.contains("at most") == true)
    }

    @Test("Refused: more dependencies than allowed")
    func dependencyLimit() {
        let dependencies = (0..<(SchemaLimits.maximumDependencies + 1)).map { _ in Value.object(["null": true]) }
        #expect(refusal(["null": true], dependencies: dependencies)?.contains("at most") == true)
    }
}
