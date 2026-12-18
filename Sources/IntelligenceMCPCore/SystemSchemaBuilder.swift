import Foundation
import FoundationModels

enum SystemSchemaBuilder {

    static func generationSchema(for definition: SchemaDefinition) throws -> GenerationSchema {
        try GenerationSchema(
            root: try dynamic(definition.root),
            dependencies: try definition.dependencies.map(dynamic))
    }

    static func dynamic(_ node: SchemaNode) throws -> DynamicGenerationSchema {
        switch node {
        case .object(let name, let description, let representNilExplicitly, let properties):
            let built = try properties.map { property in
                DynamicGenerationSchema.Property(
                    name: property.name, description: property.description,
                    schema: try dynamic(property.schema), isOptional: property.isOptional)
            }
            if representNilExplicitly {
                return DynamicGenerationSchema(
                    name: name, description: description, representNilExplicitlyInGeneratedContent: true,
                    properties: built)
            }
            return DynamicGenerationSchema(name: name, description: description, properties: built)

        case .anyOfStrings(let name, let description, let choices):
            return DynamicGenerationSchema(name: name, description: description, anyOf: choices)

        case .anyOfSchemas(let name, let description, let choices):
            return DynamicGenerationSchema(
                name: name, description: description, anyOf: try choices.map(dynamic))

        case .arrayOf(let item, let minimumElements, let maximumElements):
            return DynamicGenerationSchema(
                arrayOf: try dynamic(item), minimumElements: minimumElements,
                maximumElements: maximumElements)

        case .scalar(let kind, let guides):
            return try scalar(kind, guides)

        case .referenceTo(let name):
            return DynamicGenerationSchema(referenceTo: name)

        case .null:
            return .null
        }
    }

    private static func scalar(_ kind: ScalarKind, _ guides: ScalarGuides) throws
        -> DynamicGenerationSchema
    {
        switch kind {
        case .string:
            var built: [GenerationGuide<String>] = []
            if let constant = guides.constant { built.append(.constant(constant)) }
            if let choices = guides.anyOf { built.append(.anyOf(choices)) }
            if let pattern = guides.pattern { built.append(.pattern(try Regex(pattern))) }
            return DynamicGenerationSchema(type: String.self, guides: built)

        case .int:
            var built: [GenerationGuide<Int>] = []
            if let value = guides.minimum { built.append(.minimum(Self.int(value))) }
            if let value = guides.maximum { built.append(.maximum(Self.int(value))) }
            if let range = guides.range {
                built.append(.range(Self.int(range.lowerBound)...Self.int(range.upperBound)))
            }
            return DynamicGenerationSchema(type: Int.self, guides: built)

        case .double:
            var built: [GenerationGuide<Double>] = []
            if let value = guides.minimum { built.append(.minimum(Self.double(value))) }
            if let value = guides.maximum { built.append(.maximum(Self.double(value))) }
            if let range = guides.range {
                built.append(.range(Self.double(range.lowerBound)...Self.double(range.upperBound)))
            }
            return DynamicGenerationSchema(type: Double.self, guides: built)

        case .float:
            var built: [GenerationGuide<Float>] = []
            if let value = guides.minimum { built.append(.minimum(Float(Self.double(value)))) }
            if let value = guides.maximum { built.append(.maximum(Float(Self.double(value)))) }
            if let range = guides.range {
                built.append(
                    .range(Float(Self.double(range.lowerBound))...Float(Self.double(range.upperBound))))
            }
            return DynamicGenerationSchema(type: Float.self, guides: built)

        case .decimal:
            var built: [GenerationGuide<Decimal>] = []
            if let value = guides.minimum { built.append(.minimum(value)) }
            if let value = guides.maximum { built.append(.maximum(value)) }
            if let range = guides.range { built.append(.range(range)) }
            return DynamicGenerationSchema(type: Decimal.self, guides: built)

        case .bool:
            return DynamicGenerationSchema(type: Bool.self)
        }
    }

    private static func int(_ value: Decimal) -> Int {
        Int(truncating: NSDecimalNumber(decimal: value))
    }

    private static func double(_ value: Decimal) -> Double {
        NSDecimalNumber(decimal: value).doubleValue
    }
}
