import Foundation

public enum Format {

    static func json(_ value: Value) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8)
        else { return "null" }
        return text
    }

    static func text(_ text: String?) -> Value { text.map(Value.string) ?? .null }

    static func status(_ model: ModelStatus, folders: [ReachableFolder], binaryPath: String) -> String {
        var modelFields: [String: Value] = [
            "availability": .string(model.isAvailable ? "available" : "unavailable"),
            "unavailableReason": text(model.unavailableReason),
            "contextSize": model.contextSize.map(Value.int) ?? .null,
            "variant": text(model.variantDisplayName),
            "runsOn": "this Mac only; Private Cloud Compute is never used",
        ]
        modelFields["capabilities"] = .object(model.capabilities.mapValues(Value.bool))
        let reachable = folders.map { folder -> Value in
            [
                "path": .string(folder.path), "access": .string(folder.access),
                "privacy": .string(folder.isProtectedByPrivacy ? "macOS asks for permission on first use" : "macOS asks for no permission"),
            ]
        }
        return json([
            "model": .object(modelFields), "folders": .array(reachable),
            "ifMacOSRefuses":
                "Open System Settings → Privacy & Security → Files & Folders → apple-intelligence-mcp (add the server with + first if it is not listed) and turn the folder on. It takes effect at once. Before macOS 27.3 that list cannot be edited, and the only way is Full Disk Access, which is the whole disk.",
            "binary": .string(binaryPath),
        ])
    }

    static func languages(
        _ rows: [LanguageRecord], locale: (identifier: String, supported: Bool)?
    ) -> String {
        let values = rows.map { row -> Value in
            [
                "name": .string(row.englishName),
                "maximalIdentifier": .string(row.maximalIdentifier),
                "minimalIdentifier": .string(row.minimalIdentifier),
                "languageCode": text(row.languageCode), "script": text(row.script),
                "region": text(row.region),
            ]
        }
        var fields: [String: Value] = ["languages": .array(values)]
        if let locale {
            fields["supportsLocale"] = [
                "locale": .string(ToolStandard.echo(locale.identifier)), "supported": .bool(locale.supported),
            ]
        }
        return json(.object(fields))
    }

    static func usage(_ usage: UsageRecord) -> Value {
        [
            "input": [
                "totalTokenCount": .int(usage.inputTokens), "cachedTokenCount": .int(usage.cachedInputTokens),
            ],
            "output": [
                "totalTokenCount": .int(usage.outputTokens),
                "reasoningTokenCount": .int(usage.reasoningTokens),
            ],
        ]
    }

    static func generation(
        _ result: GenerationResult, structured: Bool, size: Int
    ) -> (text: String, cut: String?) {
        let kept = String(result.text.prefix(size))
        let wasCut = kept.count < result.text.count
        var fields: [String: Value] = [
            "isComplete": .bool(result.isComplete), "usage": usage(result.usage),
            "transcript": text(result.transcriptPath),
        ]
        if structured, result.isComplete, !wasCut,
            let parsed = try? JSONDecoder().decode(Value.self, from: Data(kept.utf8))
        {
            fields["content"] = parsed
        } else if structured {
            fields["jsonString"] = .string(kept)
        } else {
            fields["content"] = .string(kept)
        }
        let notice = wasCut ? Notice.cutForGood(limit: kept.count, total: result.text.count) : nil
        return (json(.object(fields)), notice)
    }

    static func tokenCounts(_ counts: TokenCounts, contextSize: Int?) -> String {
        var fields: [String: Value] = ["contextSize": contextSize.map(Value.int) ?? .null]
        if let value = counts.prompt { fields["prompt"] = .int(value) }
        if let value = counts.instructions { fields["instructions"] = .int(value) }
        if let value = counts.schema { fields["schema"] = .int(value) }
        if let value = counts.tools { fields["tools"] = .int(value) }
        if let value = counts.transcript { fields["transcript"] = .int(value) }
        return json(.object(fields))
    }

    static func feedback(_ receipt: FeedbackReceipt, transcript: String) -> String {
        let name = URL(fileURLWithPath: receipt.path).lastPathComponent
        let source = URL(fileURLWithPath: transcript).lastPathComponent
        let sentence = "Created the feedback file \(name) (\(receipt.bytes) bytes) from the transcript \(source)."
        return sentence + "\n\n" + json(["feedbackDestination": .string(receipt.path), "bytes": .int(receipt.bytes)])
    }
}
