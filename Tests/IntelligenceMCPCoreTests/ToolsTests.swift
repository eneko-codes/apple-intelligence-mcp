import Foundation
import Testing

@testable import IntelligenceMCPCore

@Suite("Tools")
struct ToolsTests {

    private func store(files: [String] = []) -> FakeIntelligenceStore {
        let store = FakeIntelligenceStore()
        store.existing.files = Set(files)
        return store
    }

    @Test("intelligence_status reports the model and the chosen folders, and opens none of them")
    func statusReportsModelAndFolders() async throws {
        let fake = FakeIntelligenceStore()
        let output = await call(makeTools(fake), ToolCatalog.statusName)
        #expect(!output.isError)
        let text = output.text
        #expect(text.contains("\"availability\":\"available\""))
        #expect(text.contains("\"contextSize\":8192"))
        #expect(text.contains("Private Cloud Compute is never used"))
        #expect(text.contains("No folder is chosen yet"))
        #expect(text.contains("intelligence_choose_folder"))
        let chosen = await call(
            makeTools(fake, folders: ChosenFolders(paths: ["/Users/user/Work"], canWrite: true)), ToolCatalog.statusName)
        #expect(chosen.text.contains("can read and write the folders the person chose: /Users/user/Work."))
        #expect(fake.probed.isEmpty)
        #expect(output.objects.isEmpty)
    }

    @Test("intelligence_status takes no argument")
    func statusTakesNoArgument() async {
        let output = await call(makeTools(), ToolCatalog.statusName, ["limit": 1])
        #expect(output.isError)
        #expect(output.failure == "ToolError.badArgument")
        #expect(output.text.contains("this tool takes no arguments"))
    }

    @Test("An unavailable model is reported with its reason")
    func statusUnavailable() async {
        let fake = FakeIntelligenceStore()
        fake.model = ModelStatus(isAvailable: false, unavailableReason: "modelNotReady: still downloading")
        let output = await call(makeTools(fake), ToolCatalog.statusName)
        #expect(output.text.contains("\"availability\":\"unavailable\""))
        #expect(output.text.contains("modelNotReady"))
    }

    @Test("Languages come in pages that continue where the last one ended")
    func languagesPage() async {
        let first = await call(makeTools(), ToolCatalog.listLanguagesName, ["limit": 50])
        #expect(first.text.contains("Showing 1–50 of 120 languages. Pass offset=50 for the next page."))
        #expect(first.text.contains("xx-Latn-049"))
        #expect(!first.text.contains("xx-Latn-050"))
        let second = await call(makeTools(), ToolCatalog.listLanguagesName, ["limit": 50, "offset": 50])
        #expect(second.text.contains("xx-Latn-050"))
        #expect(second.text.contains("Showing 51–100 of 120 languages."))
    }

    @Test("A limit outside its range is moved and the result says which was used")
    func languagesLimitMoved() async {
        let output = await call(makeTools(), ToolCatalog.listLanguagesName, ["limit": 1000])
        #expect(output.text.contains("limit=1000 is outside 1–100; 100 was used."))
    }

    @Test("An offset past the end says so, and the bounds of limit and offset are kept or moved")
    func pagingEdges() async {
        let past = await call(makeTools(), ToolCatalog.listLanguagesName, ["offset": 500])
        #expect(past.text.contains("Showing 0 of 120 languages: offset=500 is past the end. That is all."))
        let negative = await call(makeTools(), ToolCatalog.listLanguagesName, ["offset": -3, "limit": 0])
        #expect(negative.text.contains("offset=-3 is outside 0–10000000; 0 was used."))
        #expect(negative.text.contains("limit=0 is outside 1–100; 1 was used."))
        let huge = await call(makeTools(), ToolCatalog.listLanguagesName, ["offset": 10_000_001])
        #expect(huge.text.contains("offset=10000001 is outside 0–10000000; 10000000 was used."))
        let exact = await call(makeTools(), ToolCatalog.listLanguagesName, ["limit": 1, "offset": 0])
        #expect(!exact.text.contains("is outside"))
        let top = await call(makeTools(), ToolCatalog.listLanguagesName, ["limit": 100])
        #expect(!top.text.contains("is outside"))
        #expect(top.text.contains("Showing 1–100 of 120 languages."))
    }

    @Test("A schema result that is partial, cut or not valid JSON is returned as jsonString")
    func schemaJSONString() async {
        let fake = store()
        let root: Value = ["object": ["name": "A", "properties": []]]
        fake.textResult = GenerationResult(
            text: "{\"a\":1}", isComplete: true, reachedTimeLimit: false, usage: UsageRecord(), transcriptPath: nil)
        let complete = await call(makeTools(fake), ToolCatalog.respondWithSchemaName, ["prompt": "Hi", "root": root])
        #expect(complete.text.contains("\"content\":{\"a\":1}"))
        #expect(!complete.text.contains("jsonString"))
        fake.textResult = GenerationResult(
            text: "{\"a\":", isComplete: false, reachedTimeLimit: true, usage: UsageRecord(), transcriptPath: nil)
        let partial = await call(makeTools(fake), ToolCatalog.respondWithSchemaName, ["prompt": "Hi", "root": root])
        #expect(partial.text.contains("\"jsonString\":\"{\\\"a\\\":\""))
        #expect(partial.text.hasPrefix("Partial: the time limit was reached after 5 characters."))
        fake.textResult = GenerationResult(
            text: "not json", isComplete: true, reachedTimeLimit: false, usage: UsageRecord(), transcriptPath: nil)
        let invalid = await call(makeTools(fake), ToolCatalog.respondWithSchemaName, ["prompt": "Hi", "root": root])
        #expect(invalid.text.contains("\"jsonString\":\"not json\""))
        fake.textResult = GenerationResult(
            text: "{\"a\":\"" + String(repeating: "x", count: 50_000) + "\"}", isComplete: true,
            reachedTimeLimit: false, usage: UsageRecord(), transcriptPath: nil)
        let long = await call(makeTools(fake), ToolCatalog.respondWithSchemaName, ["prompt": "Hi", "root": root])
        #expect(long.text.utf16.count <= ToolStandard.longestResult)
        #expect(long.text.contains("jsonString"))
        #expect(long.text.contains("the rest cannot be read again"))
    }

    @Test("Array element bounds outside their range are moved and the result says so")
    func elementBoundsMoved() async throws {
        let fake = store()
        let root: Value = [
            "arrayOf": ["itemSchema": ["null": true], "minimumElements": -1, "maximumElements": 5_000_000]
        ]
        let output = await call(makeTools(fake), ToolCatalog.respondWithSchemaName, ["prompt": "Hi", "root": root])
        #expect(output.text.contains("root.arrayOf.minimumElements=-1 is outside 0–1000000; 0 was used."))
        #expect(output.text.contains("root.arrayOf.maximumElements=5000000 is outside 0–1000000; 1000000 was used."))
        let schema = try #require(fake.lastSchema).schema
        #expect(schema.root == .arrayOf(item: .null, minimumElements: 0, maximumElements: 1_000_000))
        let atBounds: Value = ["arrayOf": ["itemSchema": ["null": true], "minimumElements": 0, "maximumElements": 1_000_000]]
        let exact = await call(makeTools(fake), ToolCatalog.respondWithSchemaName, ["prompt": "Hi", "root": atBounds])
        #expect(!exact.text.contains("is outside"))
    }

    @Test("A locale is tested with supportsLocale")
    func languagesLocale() async {
        let yes = await call(makeTools(), ToolCatalog.listLanguagesName, ["locale": "es-ES", "limit": 1])
        #expect(yes.text.contains("\"supported\":true"))
        let no = await call(makeTools(), ToolCatalog.listLanguagesName, ["locale": "eu-ES", "limit": 1])
        #expect(no.text.contains("\"supported\":false"))
    }

    @Test("An argument the tool does not list is refused with the names allowed")
    func unlistedArgumentRefused() async {
        let output = await call(makeTools(), ToolCatalog.respondName, ["prompt": "Hi", "model": "x"])
        #expect(output.isError)
        #expect(output.text.contains("'model'"))
        #expect(output.text.contains("Allowed:"))
        #expect(output.text.contains("maximumResponseTokens"))
    }

    @Test("A respond call with a prompt alone uses the defaults it advertises")
    func respondDefaults() async throws {
        let fake = store()
        let output = await call(makeTools(fake), ToolCatalog.respondName, ["prompt": "Say hello."])
        #expect(!output.isError)
        let request = try #require(fake.lastText)
        #expect(request.prompt.text == "Say hello.")
        #expect(request.settings.maximumResponseTokens == ToolCatalog.defaultMaximumResponseTokens)
        #expect(request.settings.useCase == .general)
        #expect(request.settings.guardrails == .default)
        #expect(request.settings.sampling == nil)
        #expect(request.settings.temperature == nil)
        #expect(request.conversation.tools.isEmpty)
        #expect(request.transcriptDestination == nil)
        #expect(fake.budgetsSeen == [ToolCatalog.generationBudget])
        #expect(output.text.contains("\"content\":\"Hello.\""))
        #expect(output.text.contains("\"isComplete\":true"))
        #expect(output.text.contains("\"totalTokenCount\":10"))
        #expect(output.text.contains("\"transcript\":null"))
    }

    @Test("Every setting reaches the store as given")
    func respondSettings() async throws {
        let fake = store(files: ["/work/a.png"])
        let output = await call(
            makeTools(fake), ToolCatalog.respondName,
            [
                "prompt": "Describe it.", "instructions": "You are terse.",
                "attachments": [["imageURL": "/work/a.png", "orientation": "right", "label": "first"]],
                "useCase": "contentTagging", "guardrails": "permissiveContentTransformations",
                "samplingMode": ["random": ["top": 5, "seed": 7]], "temperature": 0.2,
                "maximumResponseTokens": 200, "tools": ["OCRTool", "BarcodeReaderTool"],
                "toolCallingMode": "disallowed", "transcriptDestination": "/work/out/t.json",
            ])
        #expect(!output.isError, Comment(rawValue: output.text))
        let request = try #require(fake.lastText)
        #expect(request.prompt.images.map(\.label) == ["first"])
        #expect(request.prompt.images.first?.orientation == .right)
        #expect(request.conversation.instructions == "You are terse.")
        #expect(request.conversation.tools == [.ocr, .barcodeReader])
        #expect(request.settings.useCase == .contentTagging)
        #expect(request.settings.guardrails == .permissiveContentTransformations)
        #expect(request.settings.sampling == .top(5, seed: 7))
        #expect(request.settings.temperature == 0.2)
        #expect(request.settings.maximumResponseTokens == 200)
        #expect(request.settings.toolCallingMode == .disallowed)
        #expect(request.transcriptDestination?.path == "/work/out/t.json")
    }

    @Test("Sampling by probability threshold and greedy are read")
    func samplingModes() async throws {
        let fake = store()
        _ = await call(
            makeTools(fake), ToolCatalog.respondName,
            ["prompt": "Hi", "samplingMode": ["random": ["probabilityThreshold": 0.5, "seed": 3]]])
        #expect(fake.lastText?.settings.sampling == .probabilityThreshold(0.5, seed: 3))
        _ = await call(
            makeTools(fake), ToolCatalog.respondName, ["prompt": "Hi", "samplingMode": ["greedy": true]])
        #expect(fake.lastText?.settings.sampling == .greedy)
    }

    @Test("A sampling mode needs exactly one kind, and random exactly one of top and probabilityThreshold")
    func samplingModeShape() async {
        for mode: Value in [
            [:], ["greedy": true, "random": ["top": 3]], ["greedy": false], ["random": [:]],
            ["random": ["top": 3, "probabilityThreshold": 0.5]], ["random": ["top": 3, "seed": -1]],
        ] {
            let output = await call(
                makeTools(), ToolCatalog.respondName, ["prompt": "Hi", "samplingMode": mode])
            #expect(output.isError, "\(mode) was accepted")
        }
    }

    @Test("Quantities outside their range are moved and said so")
    func quantitiesMoved() async throws {
        let fake = store()
        let output = await call(
            makeTools(fake), ToolCatalog.respondName,
            [
                "prompt": "Hi", "temperature": 3, "maximumResponseTokens": 100_000,
                "samplingMode": ["random": ["top": 0]],
            ])
        let request = try #require(fake.lastText)
        #expect(request.settings.temperature == 1)
        #expect(request.settings.maximumResponseTokens == 4096)
        #expect(request.settings.sampling == .top(1, seed: nil))
        #expect(output.text.contains("temperature=3.0 is outside 0.0–1.0; 1.0 was used."))
        #expect(output.text.contains("maximumResponseTokens=100000 is outside 1–4096; 4096 was used."))
        #expect(output.text.contains("samplingMode.random.top=0 is outside 1–100000; 1 was used."))
    }

    @Test("A wrong type or an unknown choice is refused with the form expected")
    func wrongTypesRefused() async {
        let cases: [[String: Value]] = [
            ["prompt": 4], ["prompt": ""], ["prompt": "Hi", "temperature": "hot"],
            ["prompt": "Hi", "maximumResponseTokens": 1.5], ["prompt": "Hi", "useCase": "poetry"],
            ["prompt": "Hi", "tools": ["Nope"]], ["prompt": "Hi", "toolCallingMode": "required"],
            ["prompt": "Hi", "attachments": "a.png"], ["prompt": "Hi", "guardrails": "off"],
        ]
        for arguments in cases {
            let output = await call(makeTools(), ToolCatalog.respondName, arguments)
            #expect(output.isError, "\(arguments) was accepted")
        }
    }

    @Test("A prompt beyond the longest accepted is refused before the model is asked")
    func promptTooLong() async {
        let fake = store()
        let long = String(repeating: "a", count: ToolCatalog.maximumTextCharacters + 1)
        let output = await call(makeTools(fake), ToolCatalog.respondName, ["prompt": .string(long)])
        #expect(output.isError)
        #expect(fake.lastText == nil)
    }

    @Test("An image macOS refuses names the tool that lets the person choose its folder, one the mode refuses says it is not a privacy matter, and a missing one is not found")
    func imageRefusals() async {
        let fake = store(files: ["/other/b.png", "/work/locked.png", "/work/a.png"])
        fake.macOSRefused = ["/other"]
        fake.modeRefused = ["/work/locked.png"]
        func attach(_ path: String) async -> ToolOutput {
            await call(makeTools(fake), ToolCatalog.respondName, ["prompt": "Hi", "attachments": [["imageURL": .string(path)]]])
        }
        let outside = await attach("/other/b.png")
        #expect(outside.failure == "ToolError.macOSRefused")
        #expect(outside.text.contains("outside the folders the person chose"))
        #expect(outside.text.contains("intelligence_choose_folder"))
        let mode = await attach("/work/locked.png")
        #expect(mode.failure == "ToolError.filePermissionRefused")
        #expect(mode.text.contains("System Settings is not the fix"))
        let missing = await attach("/work/none.png")
        #expect(missing.text.contains("Nothing exists at"))
        #expect(fake.lastText == nil)
        #expect(missing.objects.map(\.name) == ["Text request", "none.png"])
    }

    @Test("Built-in tools need a label on every attachment, and labels are unique")
    func toolsNeedLabels() async {
        let fake = store(files: ["/work/a.png", "/work/b.png"])
        let unlabelled = await call(
            makeTools(fake), ToolCatalog.respondName,
            ["prompt": "Hi", "tools": ["OCRTool"], "attachments": [["imageURL": "/work/a.png"]]])
        #expect(unlabelled.text.contains("attachments[0].label"))
        let twice = await call(
            makeTools(fake), ToolCatalog.respondName,
            [
                "prompt": "Hi", "tools": ["OCRTool"],
                "attachments": [
                    ["imageURL": "/work/a.png", "label": "x"], ["imageURL": "/work/b.png", "label": "x"],
                ],
            ])
        #expect(twice.text.contains("share one label"))
        let duplicated = await call(
            makeTools(fake), ToolCatalog.respondName, ["prompt": "Hi", "tools": ["OCRTool", "OCRTool"]])
        #expect(duplicated.isError)
        #expect(fake.lastText == nil)
    }

    @Test("More attachments than allowed are refused")
    func tooManyAttachments() async {
        let fake = store(files: ["/work/a.png"])
        let entries = Array(
            repeating: Value.object(["imageURL": "/work/a.png"]), count: ToolCatalog.maximumAttachments + 1)
        let output = await call(
            makeTools(fake), ToolCatalog.respondName, ["prompt": "Hi", "attachments": .array(entries)])
        #expect(output.text.contains("at most \(ToolCatalog.maximumAttachments)"))
    }

    @Test("A transcript is continued, and cannot be given new instructions")
    func transcriptContinuation() async throws {
        let fake = store(files: ["/work/t.json"])
        let continued = await call(
            makeTools(fake), ToolCatalog.respondName, ["prompt": "And then?", "transcript": "/work/t.json"])
        #expect(!continued.isError)
        #expect(fake.lastText?.conversation.transcript?.path == "/work/t.json")
        let both = await call(
            makeTools(fake), ToolCatalog.respondName,
            ["prompt": "Hi", "transcript": "/work/t.json", "instructions": "New."])
        #expect(both.text.contains("already holds its instructions"))
    }

    @Test("A destination must be new and in an existing folder")
    func destinationRules() async {
        let fake = store(files: ["/work/out/old.json"])
        let exists = await call(
            makeTools(fake), ToolCatalog.respondName,
            ["prompt": "Hi", "transcriptDestination": "/work/out/old.json"])
        #expect(exists.text.contains("never overwrites"))
        let noFolder = await call(
            makeTools(fake), ToolCatalog.respondName,
            ["prompt": "Hi", "transcriptDestination": "/work/out/missing/new.json"])
        #expect(noFolder.text.contains("does not exist"))
        #expect(fake.lastText == nil)
    }

    @Test("A partial response says so before the data")
    func partialResponse() async {
        let fake = store()
        fake.textResult = GenerationResult(
            text: "Once upon", isComplete: false, reachedTimeLimit: true, usage: UsageRecord(),
            transcriptPath: nil)
        let output = await call(makeTools(fake), ToolCatalog.respondName, ["prompt": "Story."])
        #expect(output.text.hasPrefix("Partial: the time limit was reached after 9 characters. Narrow by maximumResponseTokens."))
        #expect(output.text.contains("\"isComplete\":false"))
    }

    @Test("A response that used every token it was allowed says it may have been cut")
    func cutByTokens() async {
        let fake = store()
        fake.textResult = GenerationResult(
            text: "A cat is a small", isComplete: true, reachedTimeLimit: false,
            usage: UsageRecord(outputTokens: 5), transcriptPath: nil)
        let output = await call(
            makeTools(fake), ToolCatalog.respondName, ["prompt": "Cats.", "maximumResponseTokens": 5])
        #expect(output.text.contains("may have been cut at maximumResponseTokens=5"))
    }

    @Test("A transcript that was written is named in words before the data")
    func transcriptSaved() async {
        let fake = store()
        fake.textResult = GenerationResult(
            text: "Hi.", isComplete: true, reachedTimeLimit: false, usage: UsageRecord(),
            transcriptPath: "/work/out/t.json")
        let output = await call(makeTools(fake), ToolCatalog.respondName, ["prompt": "Hi"])
        #expect(output.text.hasPrefix("Created the transcript file t.json at /work/out/t.json."))
    }

    @Test("A transcript that could not be saved is reported and the answer still returned")
    func transcriptNotSaved() async {
        let fake = store()
        fake.textResult = GenerationResult(
            text: "Hi.", isComplete: true, reachedTimeLimit: false, usage: UsageRecord(),
            transcriptPath: nil, transcriptNotSaved: "Saving failed")
        let output = await call(makeTools(fake), ToolCatalog.respondName, ["prompt": "Hi"])
        #expect(!output.isError)
        #expect(output.text.contains("The transcript was not saved. Saving failed"))
        #expect(output.text.contains("Hi."))
    }

    @Test("A response longer than a result may be is shortened with its notice, never past the limit")
    func longResponseFits() async {
        let fake = store()
        fake.textResult = GenerationResult(
            text: String(repeating: "é", count: 60_000), isComplete: true, reachedTimeLimit: false,
            usage: UsageRecord(), transcriptPath: nil)
        let output = await call(makeTools(fake), ToolCatalog.respondName, ["prompt": "Long."])
        #expect(!output.isError)
        #expect(output.text.utf16.count <= ToolStandard.longestResult)
        #expect(output.text.contains("the rest cannot be read again"))
    }

    @Test("A store failure is reported as an error, with its words")
    func failureReported() async {
        let fake = store()
        fake.failure = .modelUnavailable(reason: "modelNotReady: still downloading")
        let output = await call(makeTools(fake), ToolCatalog.respondName, ["prompt": "Hi"])
        #expect(output.isError)
        #expect(output.text.contains("modelNotReady"))
        #expect(output.text.contains("never Private Cloud Compute"))
    }

    @Test("A call that never answers is abandoned at its limit with an error")
    func timesOut() async {
        struct Hanging: IntelligenceStore {
            func status() -> ModelStatus { ModelStatus(isAvailable: true) }
            func supportedLanguages() -> [LanguageRecord] { [] }
            func supportsLocale(identifier: String) -> Bool { false }
            func respond(_ request: TextRequest, budget: Duration) async throws -> GenerationResult {
                await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in }
                throw ToolError.storeFailure("unreachable")
            }
            func respond(_ request: SchemaRequest, budget: Duration) async throws -> GenerationResult {
                throw ToolError.storeFailure("unreachable")
            }
            func countTokens(_ request: TokenCountRequest) async throws -> TokenCounts { TokenCounts() }
            func logFeedback(_ request: FeedbackRequest) async throws -> FeedbackReceipt {
                FeedbackReceipt(path: "", bytes: 0)
            }
        }
        let tools = IntelligenceTools(store: Hanging(), timeout: .milliseconds(200))
        let output = await call(tools, ToolCatalog.respondName, ["prompt": "Hi"])
        #expect(output.isError)
        #expect(output.text.contains("did not finish within"))
        #expect(output.text.contains("transcriptDestination"))
    }

    @Test("intelligence_count_tokens needs something to count and counts what it is given")
    func countTokens() async throws {
        let fake = store(files: ["/work/a.png"])
        let none = await call(makeTools(fake), ToolCatalog.countTokensName)
        #expect(none.isError)
        let attachmentsAlone = await call(
            makeTools(fake), ToolCatalog.countTokensName, ["attachments": [["imageURL": "/work/a.png"]]])
        #expect(attachmentsAlone.isError)
        let output = await call(
            makeTools(fake), ToolCatalog.countTokensName,
            [
                "prompt": "Count me", "instructions": "Be brief", "tools": ["OCRTool"],
                "attachments": [["imageURL": "/work/a.png"]],
                "root": ["type": ["name": "String"]],
            ])
        #expect(!output.isError, Comment(rawValue: output.text))
        let request = try #require(fake.lastTokens)
        #expect(request.prompt?.images.count == 1)
        #expect(request.instructions == "Be brief")
        #expect(request.tools == [.ocr])
        #expect(request.schema != nil)
        #expect(output.text.contains("\"prompt\":7"))
        #expect(output.text.contains("\"contextSize\":8192"))
    }

    @Test("intelligence_log_feedback writes to a new file and refuses both desired responses")
    func logFeedback() async throws {
        let fake = store(files: ["/work/t.json"])
        let arguments: [String: Value] = [
            "transcript": "/work/t.json", "feedbackDestination": "/work/out/f.json",
            "sentiment": "negative",
            "issues": [["category": "incorrect", "explanation": "Wrong capital."]],
            "desiredResponseText": "Canberra.",
        ]
        let output = await call(makeTools(fake), ToolCatalog.logFeedbackName, arguments)
        #expect(!output.isError, Comment(rawValue: output.text))
        let request = try #require(fake.lastFeedback)
        #expect(request.sentiment == .negative)
        #expect(request.issues == [FeedbackIssue(category: .incorrect, explanation: "Wrong capital.")])
        #expect(request.desiredResponse == .text("Canberra."))
        #expect(output.text.contains("\"feedbackDestination\":\"/work/out/f.json\""))
        #expect(output.text.hasPrefix("Created the feedback file f.json (99 bytes) from the transcript t.json."))

        var both = arguments
        both["desiredResponseContent"] = "{}"
        let refused = await call(makeTools(fake), ToolCatalog.logFeedbackName, both)
        #expect(refused.isError)

        var badCategory = arguments
        badCategory["issues"] = [["category": "rude"]]
        let wrong = await call(makeTools(fake), ToolCatalog.logFeedbackName, badCategory)
        #expect(wrong.text.contains("issues[0].category"))
    }

    @Test("The three read-only tools and the three that generate or write say so in their annotations")
    func annotations() {
        let byName = Dictionary(uniqueKeysWithValues: ToolCatalog.all().map { ($0.name, $0) })
        for name in [ToolCatalog.statusName, ToolCatalog.listLanguagesName, ToolCatalog.countTokensName] {
            #expect(byName[name]?.annotations.readOnlyHint == true)
        }
        for name in [ToolCatalog.respondName, ToolCatalog.respondWithSchemaName, ToolCatalog.logFeedbackName] {
            #expect(byName[name]?.annotations.readOnlyHint == false)
            #expect(byName[name]?.annotations.destructiveHint == false)
        }
    }

    @Test("The most attachments allowed are accepted")
    func attachmentsAtTheLimit() async {
        let fake = store(files: ["/work/a.png"])
        let entries = Array(
            repeating: Value.object(["imageURL": "/work/a.png"]), count: ToolCatalog.maximumAttachments)
        let output = await call(
            makeTools(fake), ToolCatalog.respondName, ["prompt": "Hi", "attachments": .array(entries)])
        #expect(!output.isError, Comment(rawValue: output.text))
        #expect(fake.lastText?.prompt.images.count == ToolCatalog.maximumAttachments)
    }

    @Test("A schema reaches the store with its dependencies, and includeSchemaInPrompt defaults to true")
    func schemaRequest() async throws {
        let fake = store()
        let root: Value = ["referenceTo": "Circle"]
        let dependencies: Value = [["object": ["name": "Circle", "properties": []]]]
        let output = await call(
            makeTools(fake), ToolCatalog.respondWithSchemaName,
            ["prompt": "Hi", "root": root, "dependencies": dependencies, "temperature": 0.5])
        #expect(!output.isError, Comment(rawValue: output.text))
        let request = try #require(fake.lastSchema)
        #expect(request.schema.root == .referenceTo("Circle"))
        #expect(request.schema.dependencies.count == 1)
        #expect(request.includeSchemaInPrompt)
        #expect(request.settings.temperature == 0.5)
        _ = await call(
            makeTools(fake), ToolCatalog.respondWithSchemaName,
            ["prompt": "Hi", "root": root, "includeSchemaInPrompt": false])
        #expect(fake.lastSchema?.includeSchemaInPrompt == false)
    }

    @Test("A schema call needs root, refuses guardrails, and a bad schema never reaches the model")
    func schemaRefusals() async {
        let fake = store()
        let noRoot = await call(makeTools(fake), ToolCatalog.respondWithSchemaName, ["prompt": "Hi"])
        #expect(noRoot.isError)
        #expect(noRoot.text.contains("root"))
        let guardrails = await call(
            makeTools(fake), ToolCatalog.respondWithSchemaName,
            ["prompt": "Hi", "root": ["null": true], "guardrails": "permissiveContentTransformations"])
        #expect(guardrails.isError)
        #expect(guardrails.text.contains("'guardrails'"))
        let invalid = await call(
            makeTools(fake), ToolCatalog.respondWithSchemaName,
            ["prompt": "Hi", "root": ["type": ["name": "Int", "guides": ["minimum": 9, "maximum": 3]]]])
        #expect(invalid.isError)
        #expect(fake.lastSchema == nil)
    }

    @Test("Counting tokens refuses dependencies without a root, an unlisted argument and a transcript macOS refuses")
    func countTokensRefusals() async {
        let fake = store(files: ["/other/t.json", "/work/t.json"])
        fake.macOSRefused = ["/other"]
        let dependencies = await call(
            makeTools(fake), ToolCatalog.countTokensName,
            ["prompt": "Hi", "dependencies": [["null": true]]])
        #expect(dependencies.text.contains("give root too"))
        let unlisted = await call(makeTools(fake), ToolCatalog.countTokensName, ["prompt": "Hi", "temperature": 1])
        #expect(unlisted.text.contains("Allowed:"))
        let outside = await call(makeTools(fake), ToolCatalog.countTokensName, ["transcript": "/other/t.json"])
        #expect(outside.failure == "ToolError.macOSRefused")
        let inside = await call(makeTools(fake), ToolCatalog.countTokensName, ["transcript": "/work/t.json"])
        #expect(!inside.isError, Comment(rawValue: inside.text))
        #expect(fake.lastTokens?.transcript?.path == "/work/t.json")
        #expect(fake.lastTokens?.prompt == nil)
    }

    @Test("Feedback accepts the most issues allowed and refuses one more, with nothing written")
    func feedbackIssueLimit() async {
        func issues(_ count: Int) -> Value {
            .array(Array(repeating: ["category": "incorrect"], count: count))
        }
        let arguments: [String: Value] = ["transcript": "/work/t.json", "feedbackDestination": "/work/out/f.json"]
        let accepting = store(files: ["/work/t.json"])
        let atLimit = await call(
            makeTools(accepting), ToolCatalog.logFeedbackName,
            arguments.merging(["issues": issues(ToolCatalog.maximumIssues)]) { $1 })
        #expect(!atLimit.isError, Comment(rawValue: atLimit.text))
        #expect(accepting.lastFeedback?.issues.count == ToolCatalog.maximumIssues)
        let refusing = store(files: ["/work/t.json"])
        let past = await call(
            makeTools(refusing), ToolCatalog.logFeedbackName,
            arguments.merging(["issues": issues(ToolCatalog.maximumIssues + 1)]) { $1 })
        #expect(past.isError)
        #expect(past.text.contains("at most \(ToolCatalog.maximumIssues)"))
        #expect(refusing.lastFeedback == nil)
    }

    @Test("Feedback needs a readable transcript and a new destination in an existing folder")
    func feedbackScope() async {
        let fake = store(files: ["/work/t.json", "/other/t.json", "/work/out/taken.json"])
        fake.macOSRefused = ["/other"]
        func run(_ transcript: String, _ destination: String) async -> ToolOutput {
            await call(
                makeTools(fake), ToolCatalog.logFeedbackName,
                ["transcript": .string(transcript), "feedbackDestination": .string(destination)])
        }
        #expect(await run("/work/none.json", "/work/out/f.json").text.contains("Nothing exists at"))
        #expect(await run("/other/t.json", "/work/out/f.json").failure == "ToolError.macOSRefused")
        #expect(await run("/work/t.json", "/work/out/taken.json").text.contains("never overwrites"))
        #expect(await run("/work/t.json", "/work/out/missing/f.json").text.contains("does not exist"))
        #expect(fake.lastFeedback == nil)
        let unlisted = await call(
            makeTools(fake), ToolCatalog.logFeedbackName,
            ["transcript": "/work/t.json", "feedbackDestination": "/work/out/f.json", "prompt": "x"])
        #expect(unlisted.text.contains("Allowed:"))
        let minimal = await run("/work/t.json", "/work/out/f.json")
        #expect(!minimal.isError, Comment(rawValue: minimal.text))
        #expect(fake.lastFeedback?.sentiment == nil)
        #expect(fake.lastFeedback?.issues.isEmpty == true)
        #expect(fake.lastFeedback?.desiredResponse == nil)
    }

    @Test("A desired structured response reaches the store as JSON text")
    func feedbackContent() async {
        let fake = store(files: ["/work/t.json"])
        let output = await call(
            makeTools(fake), ToolCatalog.logFeedbackName,
            [
                "transcript": "/work/t.json", "feedbackDestination": "/work/out/f.json",
                "desiredResponseContent": "{\"a\":1}",
            ])
        #expect(!output.isError, Comment(rawValue: output.text))
        #expect(fake.lastFeedback?.desiredResponse == .contentJSON("{\"a\":1}"))
    }
}
