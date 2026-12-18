<p align="center">
  <img src="Resources/icon.png" width="128" height="128" alt="apple-intelligence-mcp icon: a large four-pointed sparkle with two small ones on an indigo to violet background">
</p>

# apple-intelligence-mcp

A local MCP server, written in Swift, that prompts Apple's on-device language model for Claude through the Foundation Models framework (`SystemLanguageModel`). It ships as a Claude extension, and each of its 6 tools is a permission switch in Claude.

It runs on this Mac only. It never uses `PrivateCloudComputeLanguageModel`, has no network entitlement and sends nothing anywhere. No third-party dependency.

Not affiliated with or endorsed by Apple Inc.

## Tools

| Tool | Effect | What it does |
|---|---|---|
| `intelligence_status` | read | Reads `SystemLanguageModel.default`: availability with the reason when unavailable, `contextSize`, `variant` and `capabilities`, and names the four folders this server reaches. It opens no folder. |
| `intelligence_list_languages` | read | Lists `supportedLanguages`, a page at a time, and with `locale` answers `supportsLocale`. |
| `intelligence_respond` | create | Streams a response to a prompt in a new `LanguageModelSession`. Takes instructions, image attachments, `useCase`, `guardrails`, `samplingMode`, `temperature`, `maximumResponseTokens`, the built-in `OCRTool` and `BarcodeReaderTool`, `toolCallingMode`, a `transcript` to continue and a `transcriptDestination` to write. Returns the text and token usage. |
| `intelligence_respond_with_schema` | create | The same, with output constrained to a schema of `DynamicGenerationSchema` nodes. Returns the generated JSON. |
| `intelligence_count_tokens` | read | `tokenCount(for:)` for a prompt with its images, instructions, a schema, tools or a transcript. |
| `intelligence_log_feedback` | create | `logFeedbackAttachment` for a transcript file: writes the JSON file Feedback Assistant takes. |

`intelligence_respond` and `intelligence_respond_with_schema` are listed as creating because `transcriptDestination` writes one new file. Without it they write nothing.

### Schema nodes

A node is an object with exactly one key naming its kind, so no field is a union:

| Key | Maps to |
|---|---|
| `object` | `DynamicGenerationSchema(name:description:properties:)` with `properties` of `name`, `description`, `schema`, `isOptional` |
| `anyOfStrings`, `anyOfSchemas` | `init(name:description:anyOf:)` |
| `arrayOf` | `init(arrayOf:minimumElements:maximumElements:)` |
| `type` | `init(type:guides:)` for `String`, `Int`, `Double`, `Float`, `Decimal`, `Bool`, with guides `constant`, `anyOf`, `pattern`, `minimum`, `maximum`, `range` |
| `referenceTo` | `init(referenceTo:)`, with the named schemas in `dependencies` |
| `null` | `DynamicGenerationSchema.null` |

## What it can reach

The server runs inside the macOS App Sandbox, and the sandbox, not the server's own code, decides which files it can reach. It has no setting for folders.

- It can read `~/Desktop`, `~/Documents`, `~/Downloads` and `~/Code`: images to attach and transcripts to continue.
- It creates new files only in `~/Downloads`, through the standard entitlement `com.apple.security.files.downloads.read-write`: transcripts and feedback files. Desktop, Documents and Code are read-only home-relative exceptions.
- It never overwrites or deletes a file, and creates no folder.
- It has no network entitlement and sends no Apple event. The model is the one Apple Intelligence keeps on this Mac, and Apple Intelligence must be turned on in System Settings, Apple Intelligence & Siri.

The permission macOS asks for is the Files & Folders one, the first time a call reaches `~/Desktop`, `~/Documents` or `~/Downloads`. `~/Code` is not protected by macOS and asks for nothing. If the answer was no, turn the folder on under System Settings → Privacy & Security → Files & Folders → `apple-intelligence-mcp` (add the server with + first if it is not listed); it takes effect at once. Before macOS 27.3 that list cannot be edited, and the only way is Full Disk Access, which is the whole disk.

An error says which of two things refused a path. A refusal by macOS (the sandbox or the privacy permission) names the folders above and says what to do. An ordinary permission error (the file's own mode) says so, and System Settings is not the fix. `intelligence_status` opens no folder, so it never shows a permission dialog, and the server shows none at launch either.

## Log

Every call is logged to `~/Library/Logs/codes.eneko.mcp/apple-intelligence-mcp-<date>.jsonl`, one JSON object a line, readable by your account only and kept for 90 days. A line holds the time, the server and its version, the tool, its effect, the kind of object, the kind of request (a text request, a schema request or a token count request) and the file name and path of each image, transcript or feedback file the call names (names cut to 60 characters), how many there were, the outcome, the kind of error and the duration. It never holds a prompt, instructions, a schema, an answer or any other argument.

## Install

### Requirements

- macOS 27 or later on Apple silicon with Apple Intelligence available
- Swift 6.0 or later (Xcode 27.2 or later ships it)
- A code signing identity. Ad hoc works, but every rebuild then asks for permission again.

### Build and install

Releases on GitHub carry the source only, so you build the package yourself. Run `./scripts/pack.sh` from the repository folder, with `MCPB_SIGN_IDENTITY` set to the name or hash of your identity. It builds the release binary for Apple silicon, signs it with the entitlements in `Resources/entitlements.plist`, checks the sandbox and the tools, copies the icon and writes `dist/apple-intelligence-mcp.mcpb`. Open that file with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

The icon in `Resources/icon.icon` is drawn for this server with Icon Composer, and `Resources/icon.png` is its render.

### Development

```bash
swift build
swift test
```

The tests run against a fake model and a fake file system, with invented prompts and drawn images. `FolderTests` holds the entitlements, the usage descriptions and the manifest to what this README says, and checks that a log line holds no prompt. The suite needs no folder permission, no Apple Intelligence and no signing identity.

## Known limits

- **Private Cloud Compute is not offered.** It needs a managed entitlement that only certain App Store apps hold, and it sends the prompt off the Mac.
- **`reasoningLevel` is not offered.** Apple lists reasoning as unsupported on the on-device model, and `intelligence_status` reports `reasoning` as false.
- **`toolCallingMode` `required` is not offered.** It repeats tool calls until a tool throws or a dynamic profile changes the mode, and neither exists here.
- **Custom tools, dynamic profiles, adapters and other language models are not offered.** They need compiled code.
- **`guardrails` applies to `intelligence_respond` only.** Apple applies `permissiveContentTransformations` to text output alone.
- **`pattern` guides accept part of the syntax.** `\d`, `\w`, groups and alternation work on this Mac; bracket classes such as `[A-Z]` fail when the model generates. The error says so.
- **A seed is best effort,** and does not make the text repeat.
- **`maximumResponseTokens` cuts text without an error.** The result says when the response used every token it was allowed.
- **Sizes are bounded.** A prompt or instructions text holds at most 200000 characters, a call attaches at most 8 images of at most 50 MB each, a transcript file is at most 64 MB, a schema has at most 10 levels, 200 nodes and 30 dependencies, and feedback takes at most 20 issues. Anything beyond is refused with the number.
- **The context window is small** (4K or 8K tokens, input and output together). A longer request fails with the counts.
- **A transcript with images is large,** because the images are embedded in it.
- **A transcript that cannot be saved does not lose the answer.** The result carries the answer and says why the file was not written, for example when the destination is outside `~/Downloads`; the refusal comes after the model has answered.
- **The first call that uses `OCRTool` after a restart can take about a minute** (69 seconds measured once, 3 seconds afterwards), while Vision loads its model. It still finishes inside the time limit.
- **Output is generated by a model and can be wrong.**
- **Run against the packed, signed and sandboxed server, with invented data:** `initialize`, `tools/list`, a wrong and a missing argument, `intelligence_status`, `intelligence_list_languages`, `intelligence_count_tokens`, a text response and a schema response from the real on-device model, an image outside the four folders (refused by macOS, naming the folders), a transcript destination outside `~/Downloads` (the answer returned with the notice that the transcript was not saved) and a destination in a folder that does not exist.
- **Not run:** reading an image or a transcript, or creating a file, inside `~/Desktop`, `~/Documents`, `~/Code` or `~/Downloads` through the packed server, so the macOS permission dialog, the refusal of a denied folder, `com.apple.security.files.downloads.read-write` and the built-in `OCRTool` and `BarcodeReaderTool` under the sandbox were not seen working. The tests cover those paths against fakes and a temporary folder, and a trial with a small model ran them against an unsandboxed build.

## Licence

MIT.
