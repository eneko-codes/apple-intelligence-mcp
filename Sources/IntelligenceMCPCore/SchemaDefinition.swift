import Foundation

public struct SchemaDefinition: Sendable, Equatable {
    public let root: SchemaNode
    public let dependencies: [SchemaNode]

    public init(root: SchemaNode, dependencies: [SchemaNode]) {
        self.root = root
        self.dependencies = dependencies
    }
}

public struct SchemaProperty: Sendable, Equatable {
    public let name: String
    public let description: String?
    public let schema: SchemaNode
    public let isOptional: Bool

    public init(name: String, description: String?, schema: SchemaNode, isOptional: Bool) {
        self.name = name
        self.description = description
        self.schema = schema
        self.isOptional = isOptional
    }
}

public enum ScalarKind: String, Sendable, CaseIterable {
    case string = "String"
    case int = "Int"
    case double = "Double"
    case float = "Float"
    case decimal = "Decimal"
    case bool = "Bool"
}

public struct ScalarGuides: Sendable, Equatable {
    public var constant: String?
    public var anyOf: [String]?
    public var pattern: String?
    public var minimum: Decimal?
    public var maximum: Decimal?
    public var range: ClosedRange<Decimal>?

    public init(
        constant: String? = nil, anyOf: [String]? = nil, pattern: String? = nil,
        minimum: Decimal? = nil, maximum: Decimal? = nil, range: ClosedRange<Decimal>? = nil
    ) {
        self.constant = constant
        self.anyOf = anyOf
        self.pattern = pattern
        self.minimum = minimum
        self.maximum = maximum
        self.range = range
    }
}

public indirect enum SchemaNode: Sendable, Equatable {
    case object(
        name: String, description: String?, representNilExplicitly: Bool,
        properties: [SchemaProperty])
    case anyOfStrings(name: String, description: String?, choices: [String])
    case anyOfSchemas(name: String, description: String?, choices: [SchemaNode])
    case arrayOf(item: SchemaNode, minimumElements: Int?, maximumElements: Int?)
    case scalar(kind: ScalarKind, guides: ScalarGuides)
    case referenceTo(String)
    case null
}

public enum SchemaLimits {
    public static let maximumDepth = 10
    public static let maximumNodes = 200
    public static let maximumDependencies = 30
}

struct SchemaParser {
    static let nodeKeys = [
        "object", "anyOfStrings", "anyOfSchemas", "arrayOf", "type", "referenceTo", "null",
    ]

    private var nodeCount = 0
    private var notices: [String] = []
    static let elementRange = 0...1_000_000

    static func definition(from fields: Fields, notices: inout [String]) throws -> SchemaDefinition {
        var parser = SchemaParser()
        defer { notices += parser.notices }
        let root = try parser.node(try fields.requiredObject("root"), depth: 1)
        var dependencies: [SchemaNode] = []
        if let entries = try fields.objects("dependencies") {
            guard entries.count <= SchemaLimits.maximumDependencies else {
                throw ToolError.badArgument(
                    name: "dependencies",
                    reason: "it has \(entries.count) schemas; at most \(SchemaLimits.maximumDependencies) are accepted")
            }
            dependencies = try entries.map { try parser.node($0, depth: 1) }
        }
        return SchemaDefinition(root: root, dependencies: dependencies)
    }

    private mutating func node(_ fields: Fields, depth: Int) throws -> SchemaNode {
        guard depth <= SchemaLimits.maximumDepth else {
            throw ToolError.badArgument(
                name: fields.location,
                reason: "schemas nest at most \(SchemaLimits.maximumDepth) levels; use referenceTo for deeper structures")
        }
        nodeCount += 1
        guard nodeCount <= SchemaLimits.maximumNodes else {
            throw ToolError.badArgument(
                name: fields.location,
                reason: "a schema holds at most \(SchemaLimits.maximumNodes) nodes")
        }
        try fields.allowOnly(Self.nodeKeys)
        switch try fields.exactlyOne(of: Self.nodeKeys) {
        case "object":
            return try object(try fields.requiredObject("object"), depth: depth)
        case "anyOfStrings":
            return try anyOfStrings(try fields.requiredObject("anyOfStrings"))
        case "anyOfSchemas":
            return try anyOfSchemas(try fields.requiredObject("anyOfSchemas"), depth: depth)
        case "arrayOf":
            return try arrayOf(try fields.requiredObject("arrayOf"), depth: depth)
        case "type":
            return try scalar(try fields.requiredObject("type"))
        case "referenceTo":
            return .referenceTo(try fields.requiredString("referenceTo"))
        default:
            guard try fields.bool("null") == true else {
                throw ToolError.badArgument(name: fields.name("null"), reason: "true was expected")
            }
            return .null
        }
    }

    private mutating func object(_ fields: Fields, depth: Int) throws -> SchemaNode {
        try fields.allowOnly(
            ["name", "description", "representNilExplicitlyInGeneratedContent", "properties"])
        let name = try fields.requiredString("name")
        let entries = try fields.objects("properties") ?? []
        var properties: [SchemaProperty] = []
        for entry in entries {
            try entry.allowOnly(["name", "description", "schema", "isOptional"])
            properties.append(
                SchemaProperty(
                    name: try entry.requiredString("name"),
                    description: try entry.nonEmptyString("description"),
                    schema: try node(try entry.requiredObject("schema"), depth: depth + 1),
                    isOptional: try entry.bool("isOptional") ?? false))
        }
        return .object(
            name: name, description: try fields.nonEmptyString("description"),
            representNilExplicitly: try fields.bool("representNilExplicitlyInGeneratedContent")
                ?? false,
            properties: properties)
    }

    private func anyOfStrings(_ fields: Fields) throws -> SchemaNode {
        try fields.allowOnly(["name", "description", "choices"])
        let choices = try fields.strings("choices") ?? []
        guard !choices.isEmpty else {
            throw ToolError.badArgument(name: fields.name("choices"), reason: "it has no choices")
        }
        return .anyOfStrings(
            name: try fields.requiredString("name"),
            description: try fields.nonEmptyString("description"), choices: choices)
    }

    private mutating func anyOfSchemas(_ fields: Fields, depth: Int) throws -> SchemaNode {
        try fields.allowOnly(["name", "description", "choices"])
        let entries = try fields.objects("choices") ?? []
        guard !entries.isEmpty else {
            throw ToolError.badArgument(name: fields.name("choices"), reason: "it has no choices")
        }
        let choices = try entries.map { try node($0, depth: depth + 1) }
        return .anyOfSchemas(
            name: try fields.requiredString("name"),
            description: try fields.nonEmptyString("description"), choices: choices)
    }

    private mutating func arrayOf(_ fields: Fields, depth: Int) throws -> SchemaNode {
        try fields.allowOnly(["itemSchema", "minimumElements", "maximumElements"])
        let item = try node(try fields.requiredObject("itemSchema"), depth: depth + 1)
        let minimum = try fields.int("minimumElements").map { clamp($0, name: fields.name("minimumElements")) }
        let maximum = try fields.int("maximumElements").map { clamp($0, name: fields.name("maximumElements")) }
        if let minimum, let maximum, minimum > maximum {
            throw ToolError.badArgument(
                name: fields.name("minimumElements"),
                reason: "it is \(minimum), above maximumElements (\(maximum))")
        }
        return .arrayOf(item: item, minimumElements: minimum, maximumElements: maximum)
    }

    private mutating func clamp(_ value: Int, name: String) -> Int {
        ToolStandard.clamp(value, to: Self.elementRange, argument: name, notices: &notices)
    }

    private func scalar(_ fields: Fields) throws -> SchemaNode {
        try fields.allowOnly(["name", "guides"])
        guard let kind = try fields.choice("name", as: ScalarKind.self) else {
            throw ToolError.missingArgument(fields.name("name"))
        }
        let guides = try guides(try fields.object("guides"), for: kind)
        return .scalar(kind: kind, guides: guides)
    }

    private func guides(_ fields: Fields?, for kind: ScalarKind) throws -> ScalarGuides {
        guard let fields else { return ScalarGuides() }
        switch kind {
        case .string:
            try fields.allowOnly(["constant", "anyOf", "pattern"])
            var guides = ScalarGuides()
            guides.constant = try fields.string("constant")
            guides.anyOf = try fields.strings("anyOf")
            if guides.anyOf?.isEmpty == true {
                throw ToolError.badArgument(name: fields.name("anyOf"), reason: "it has no choices")
            }
            if let pattern = try fields.nonEmptyString("pattern") {
                do {
                    _ = try Regex(pattern)
                } catch {
                    throw ToolError.badArgument(
                        name: fields.name("pattern"),
                        reason: "it is not a valid regular expression: \(ToolStandard.echo(String(describing: error)))"
                    )
                }
                guides.pattern = pattern
            }
            return guides
        case .int, .double, .float, .decimal:
            try fields.allowOnly(["minimum", "maximum", "range"])
            var guides = ScalarGuides()
            guides.minimum = try bound(fields, "minimum", kind: kind)
            guides.maximum = try bound(fields, "maximum", kind: kind)
            if let range = try fields.object("range") {
                try range.allowOnly(["lowerBound", "upperBound"])
                guard let lower = try bound(range, "lowerBound", kind: kind),
                    let upper = try bound(range, "upperBound", kind: kind)
                else {
                    throw ToolError.badArgument(
                        name: range.location, reason: "lowerBound and upperBound are both required")
                }
                guard lower <= upper else {
                    throw ToolError.badArgument(
                        name: range.location, reason: "lowerBound \(lower) is above upperBound \(upper)")
                }
                guides.range = lower...upper
            }
            let lowest = [guides.minimum, guides.range?.lowerBound].compactMap { $0 }.max()
            let highest = [guides.maximum, guides.range?.upperBound].compactMap { $0 }.min()
            if let lowest, let highest, lowest > highest {
                throw ToolError.badArgument(
                    name: fields.location,
                    reason: "the lowest bound \(lowest) is above the highest bound \(highest)")
            }
            return guides
        case .bool:
            try fields.allowOnly([])
            return ScalarGuides()
        }
    }

    private func bound(_ fields: Fields, _ key: String, kind: ScalarKind) throws -> Decimal? {
        guard let value = try fields.decimal(key) else { return nil }
        if kind == .int {
            var rounded = Decimal()
            var source = value
            NSDecimalRound(&rounded, &source, 0, .plain)
            guard rounded == value, value >= Decimal(Int.min), value <= Decimal(Int.max) else {
                throw ToolError.badArgument(name: fields.name(key), reason: "a whole number was expected")
            }
        }
        return value
    }
}
