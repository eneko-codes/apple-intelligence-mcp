# CLAUDE.md

## Data

The server holds no data of the owner's: it prompts the on-device model and reads only the images and transcripts at paths it is given, inside the four folders the sandbox opens. It creates only new transcript and feedback files in `~/Downloads`. A transcript embeds its images and every prompt, so treat one as the data it holds.

Tests run against fakes (`FakeIntelligenceStore`, `FakeResolver`), with invented prompts and drawn images. Never an image, screenshot or document of the owner's.

## What this is

A server over Apple's Foundation Models framework, on-device only: `SystemLanguageModel` and nothing else. `PrivateCloudComputeLanguageModel` is never referenced, the sandbox has no network entitlement, and `CatalogueTests.onDeviceOnly` fails if a source file names the Private Cloud Compute model. Private Cloud Compute needs the managed entitlement `com.apple.developer.private-cloud-compute`; without it availability can still say `available` and the first prompt crashes the process.

## Apple frameworks

[Foundation Models](https://developer.apple.com/documentation/foundationmodels): `SystemLanguageModel` (availability, `contextSize`, `variant`, `capabilities`, `supportedLanguages`, `supportsLocale`, `tokenCount(for:)`), `LanguageModelSession` (`streamResponse`, `transcript`, `logFeedbackAttachment`), `Prompt`, `Attachment`, `Transcript`, `GenerationOptions`, `ContextOptions`, `DynamicGenerationSchema`, `GenerationSchema`, `GenerationGuide`, `LanguageModelError`. [Vision](https://developer.apple.com/documentation/vision) supplies the built-in `OCRTool` and `BarcodeReaderTool` through its cross-import with Foundation Models.

## Native surface not used

- `PrivateCloudComputeLanguageModel`, its quota and its entitlement.
- `reasoningLevel`: the on-device model reports `reasoning` unsupported.
- `ToolCallingMode.required`: it loops until a tool throws or a `DynamicProfile` changes the mode.
- Custom `Tool`s, `DynamicProfile`, `DynamicInstructions`, `SessionProperty`, other `LanguageModel`s, the executor protocols, adapters (`SystemLanguageModel.Adapter`) and `prewarm`.
- `LanguageModelSession.respond` (non-streaming): every call streams, so the time limit can return what was generated.
- `Transcript.DataAttachment` and `Transcript.DataEntry`; only image attachments exist here.

## Architecture

- **Streaming and the time limit.** `SystemIntelligenceStore.run` consumes `streamResponse` in a `Task`, keeps the latest snapshot, and at `ToolCatalog.generationBudget` cancels the task, waits `cancellationGrace` for it to end and returns the snapshot marked partial (`Notice.partial`). A partial result with no text is an error. `IntelligenceTools.handle` abandons any call at `ToolCatalog.callTimeout`.
- **Observed on macOS 27.3 (probed, not documented).** An invalid sampling value (`random(top: 0)`, a probability threshold above 1) fails in the model with an opaque error, so ranges are enforced before the call. `GenerationGuide.minimum` above `maximum` and an array minimum above its maximum fail at generation with `unsupportedGenerationGuide`, so `SchemaParser` refuses them. A `pattern` guide accepts `\d`, `\w`, groups and alternation but not bracket classes. `Data.write(options: [.atomic, .withoutOverwriting])` is a fatal error, so `writeNew` uses `open(O_CREAT | O_EXCL)`. `maximumResponseTokens` ends text without an error, and the output token count includes more than the text, so the result says "may have been cut" when the count reaches the limit.
- **Folders.** The sandbox is the only limit on a path: `Folders` names the four folders and `FolderTests` holds them to the entitlements. `PathScope` is the only way to a `ScopedPath`: it canonicalises, opens a source to tell which refusal it was (`EPERM` is macOS, `EACCES` the file's own mode) and checks that a destination does not exist and its folder does. Finder aliases are followed there with `FinderAlias`, before the resolver sees the path: every alias of a source, and only those of the parent folders of a destination. A write that macOS refuses after the model has answered is reported in the result, never as a failure that loses the answer.
- **The objects of a call** are the kind of request (`Text request`, `Schema request`, `Token count request`) and the files named in `imageURL`, `transcript`, `transcriptDestination` and `feedbackDestination`, found by `IntelligenceTools.objects`, so no tool can leave them out and no prompt or answer can reach the log.
- **Schema nodes.** A node is an object with exactly one key (`object`, `anyOfStrings`, `anyOfSchemas`, `arrayOf`, `type`, `referenceTo`, `null`), so no property is a union, which Claude Desktop's schema sanitiser drops. `SchemaParser` turns it into `SchemaNode`; `SystemSchemaBuilder` builds the `DynamicGenerationSchema`. The tool schema is recursive through `$defs`.
- **The text the model reads is code.** Update the tool and argument descriptions, the manifest `tools` and `long_description` and `README.md` together with the behaviour. `CatalogueTests` holds the stated limits to the constants.

## Diagnostics

Logs go to stderr through `Diagnostics`. stdout is the JSON-RPC stream: never `print`. Do not log an argument, a prompt, a result, an error's description or a path; log a fixed event, the tool name, the error's kind and a duration.
