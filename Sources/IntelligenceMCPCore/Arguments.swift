import Foundation

struct Fields {
    let values: [String: Value]
    let location: String

    init(_ values: [String: Value]?, location: String = "") {
        self.values = values ?? [:]
        self.location = location
    }

    func name(_ key: String) -> String { location.isEmpty ? key : "\(location).\(key)" }

    func allowOnly(_ allowed: [String]) throws {
        guard let unknown = values.keys.sorted().first(where: { !allowed.contains($0) }) else {
            return
        }
        throw ToolError.badArgument(
            name: ToolStandard.echo(name(unknown)),
            reason: allowed.isEmpty
                ? "this tool takes no arguments"
                : "no such argument here. Allowed: " + allowed.sorted().joined(separator: ", "))
    }

    func given(_ key: String) -> Value? {
        guard let raw = values[key], !raw.isNull else { return nil }
        return raw
    }

    func has(_ key: String) -> Bool { given(key) != nil }

    func string(_ key: String) throws -> String? {
        guard let raw = given(key) else { return nil }
        guard let text = raw.stringValue else {
            throw ToolError.badArgument(name: name(key), reason: "text was expected")
        }
        return text
    }

    func nonEmptyString(_ key: String) throws -> String? {
        guard let text = try string(key) else { return nil }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ToolError.badArgument(name: name(key), reason: "it is empty")
        }
        return text
    }

    func requiredString(_ key: String) throws -> String {
        guard let text = try nonEmptyString(key) else { throw ToolError.missingArgument(name(key)) }
        return text
    }

    func bool(_ key: String) throws -> Bool? {
        guard let raw = given(key) else { return nil }
        guard let flag = raw.boolValue else {
            throw ToolError.badArgument(name: name(key), reason: "true or false was expected")
        }
        return flag
    }

    func int(_ key: String) throws -> Int? {
        guard let raw = given(key) else { return nil }
        guard let number = raw.intValue else {
            throw ToolError.badArgument(name: name(key), reason: "a whole number was expected")
        }
        return number
    }

    func double(_ key: String) throws -> Double? {
        guard let raw = given(key) else { return nil }
        guard let number = raw.doubleValue, number.isFinite else {
            throw ToolError.badArgument(name: name(key), reason: "a number was expected")
        }
        return number
    }

    func decimal(_ key: String) throws -> Decimal? {
        guard let raw = given(key) else { return nil }
        switch raw {
        case .int(let number):
            return Decimal(number)
        case .double(let number) where number.isFinite:
            return Decimal(string: String(number))
        default:
            throw ToolError.badArgument(name: name(key), reason: "a number was expected")
        }
    }

    func object(_ key: String) throws -> Fields? {
        guard let raw = given(key) else { return nil }
        guard let fields = raw.objectValue else {
            throw ToolError.badArgument(name: name(key), reason: "an object was expected")
        }
        return Fields(fields, location: name(key))
    }

    func requiredObject(_ key: String) throws -> Fields {
        guard let fields = try object(key) else { throw ToolError.missingArgument(name(key)) }
        return fields
    }

    func objects(_ key: String) throws -> [Fields]? {
        guard let raw = given(key) else { return nil }
        guard let items = raw.arrayValue else {
            throw ToolError.badArgument(name: name(key), reason: "an array of objects was expected")
        }
        return try items.enumerated().map { index, item in
            guard let fields = item.objectValue else {
                throw ToolError.badArgument(
                    name: "\(name(key))[\(index)]", reason: "an object was expected")
            }
            return Fields(fields, location: "\(name(key))[\(index)]")
        }
    }

    func strings(_ key: String) throws -> [String]? {
        guard let raw = given(key) else { return nil }
        guard let items = raw.arrayValue else {
            throw ToolError.badArgument(name: name(key), reason: "an array of strings was expected")
        }
        return try items.enumerated().map { index, item in
            guard let text = item.stringValue else {
                throw ToolError.badArgument(
                    name: "\(name(key))[\(index)]", reason: "text was expected")
            }
            return text
        }
    }

    func choice<Case: RawRepresentable & CaseIterable>(_ key: String, as type: Case.Type) throws
        -> Case? where Case.RawValue == String
    {
        guard let raw = given(key) else { return nil }
        guard let text = raw.stringValue, let value = Case(rawValue: text) else {
            let allowed = Case.allCases.map(\.rawValue).joined(separator: ", ")
            throw ToolError.badArgument(name: name(key), reason: "one of \(allowed) was expected")
        }
        return value
    }

    func choices<Case: RawRepresentable & CaseIterable>(_ key: String, as type: Case.Type) throws
        -> [Case]? where Case.RawValue == String
    {
        guard let texts = try strings(key) else { return nil }
        let allowed = Case.allCases.map(\.rawValue).joined(separator: ", ")
        return try texts.enumerated().map { index, text in
            guard let value = Case(rawValue: text) else {
                throw ToolError.badArgument(
                    name: "\(name(key))[\(index)]", reason: "one of \(allowed) was expected")
            }
            return value
        }
    }

    func exactlyOne(of keys: [String]) throws -> String {
        let present = keys.filter { has($0) }
        guard present.count == 1, let key = present.first else {
            let place = location.isEmpty ? "the argument" : location
            let found = present.isEmpty ? "none" : present.joined(separator: ", ")
            throw ToolError.badArgument(
                name: location.isEmpty ? "(root)" : location,
                reason: "\(place) needs exactly one of \(keys.joined(separator: ", ")); it has \(found)")
        }
        return key
    }
}

public final class Arguments {
    let fields: Fields

    public private(set) var notices: [String] = []

    public init(_ values: [String: Value]?) {
        self.fields = Fields(values)
    }

    public func allowOnly(_ allowed: [String]) throws {
        try fields.allowOnly(allowed)
    }

    func int(_ name: String, default fallback: Int, in range: ClosedRange<Int>) throws -> Int {
        guard let number = try fields.int(name) else { return fallback }
        return ToolStandard.clamp(number, to: range, argument: name, notices: &notices)
    }

    func optionalInt(_ name: String, in range: ClosedRange<Int>) throws -> Int? {
        guard let number = try fields.int(name) else { return nil }
        return ToolStandard.clamp(number, to: range, argument: name, notices: &notices)
    }

    func optionalDouble(_ name: String, in range: ClosedRange<Double>) throws -> Double? {
        guard let number = try fields.double(name) else { return nil }
        let used = Swift.min(Swift.max(number, range.lowerBound), range.upperBound)
        if used != number {
            notices.append(Notice.adjusted(argument: name, asked: number, range: range, used: used))
        }
        return used
    }

    func append(_ notice: String) { notices.append(notice) }

    func page(defaultLimit: Int, limits: ClosedRange<Int>) throws -> (limit: Int, offset: Int) {
        (
            try int("limit", default: defaultLimit, in: limits),
            try int("offset", default: 0, in: ToolCatalog.offsetRange)
        )
    }
}
