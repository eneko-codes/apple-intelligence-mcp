<p align="center">
  <img src="Resources/icon.png" width="128" height="128" alt="apple-intelligence-mcp icon: a large four-pointed sparkle with two small ones on an indigo to violet background">
</p>

# apple-intelligence-mcp

A local MCP server, written in Swift, that prompts Apple's on-device language model for Claude through the Foundation Models framework (`SystemLanguageModel`). It ships as a Claude extension, and each of its 7 tools is a permission switch in Claude.

It runs on this Mac only. It never uses `PrivateCloudComputeLanguageModel`, has no network entitlement and sends nothing anywhere. No third-party dependency.

Not affiliated with or endorsed by Apple Inc.

## Tools

| Tool | Effect | What it does |
|---|---|---|
| `intelligence_status` | read | Shows whether the on-device model is available, its context size and capabilities, and the chosen folders. |
| `intelligence_choose_folder` | update | Opens the macOS folder panel, where you choose the folders the server may use. |
| `intelligence_list_languages` | read | Lists the languages the on-device model supports, and whether it supports a given locale. |
| `intelligence_respond` | create | Asks the on-device language model a prompt, with optional images, and gets its response. |
| `intelligence_respond_with_schema` | create | Asks the on-device language model a prompt and gets a response that follows a schema. |
| `intelligence_count_tokens` | read | Counts the tokens that a prompt, instructions, a schema, tools or a transcript file would take of the context window. |
| `intelligence_log_feedback` | create | Writes a feedback file for Feedback Assistant from a transcript file, a sentiment and the issues found. |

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

The server runs inside the macOS App Sandbox and no folder is written into its code or its entitlements. It reaches only the folders you choose, in the macOS folder panel that `intelligence_choose_folder` opens.

- A chosen folder is open to the server with everything inside it, for reading and for new files: images to attach, transcripts to continue, new transcripts and feedback files. Choose the narrowest folder that holds what you need.
- The choice is kept in the server's own sandbox container as a security-scoped bookmark and holds after a restart. To withdraw every choice, delete `chosen-folders.plist` from `~/Library/Containers/codes.eneko.apple-intelligence-mcp/Data/Library/Application Support` and restart Claude.
- It never overwrites or deletes a file, and creates no folder.
- A path that is a Finder alias, or that goes through a folder alias, is followed to the original, and the result says so. An alias whose original is gone or cannot be read fails the call, and an alias at the name of a new file is never followed.
- It has no network entitlement and sends no Apple event. The model is the one Apple Intelligence keeps on this Mac, and Apple Intelligence must be turned on in System Settings, Apple Intelligence & Siri.

A call for a file outside the chosen folders says to call `intelligence_choose_folder`, which opens the panel at that file's folder. An ordinary permission error (the file's own mode) says so instead.

## Log

Every call is logged to `~/Library/Logs/codes.eneko.mcp/apple-intelligence-mcp-<date>.jsonl`, one JSON object a line, readable by your account only and kept for 90 days. A line holds the time, the server and its version, the tool, its effect, the kind of object, the kind of request (a text request, a schema request or a token count request) and the file name and path of each image, transcript or feedback file the call names (names cut to 60 characters), or the languages listed or the folders chosen, how many there were, the outcome, the kind of error and the duration. It never holds a prompt, instructions, a schema, an answer or any other argument.

## Install

### Requirements

- macOS 27.3 or later on Apple silicon with Apple Intelligence available
- Swift 6.0 or later (Xcode 27.3 or later ships it)
- A code signing identity. Ad hoc works, but every rebuild then asks for permission again.

### Build and install

Releases on GitHub carry the source only, so you build the package yourself. Run `./scripts/pack.sh` from the repository folder, with `MCPB_SIGN_IDENTITY` set to the name or hash of your identity. It builds the release binary for Apple silicon, signs it with the entitlements in `Resources/entitlements.plist`, checks the sandbox and the tools, copies the icon and writes `dist/apple-intelligence-mcp.mcpb`. Open that file with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

The icon in `Resources/icon.icon` is drawn for this server with Icon Composer, and `Resources/icon.png` is its render.

### Development

```bash
swift build
swift test
```

The tests run against a fake model and a fake file system, with invented prompts and drawn images. `FolderTests` holds the entitlements and the manifest to what this README says, and checks that a log line holds no prompt. `ChosenFoldersTests` proves that neither the code nor the entitlements name a folder of yours. The suite needs no folder permission, no Apple Intelligence and no signing identity.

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
- **A transcript that cannot be saved does not lose the answer.** The result carries the answer and says why the file was not written, for example when the destination is outside the chosen folders; the refusal comes after the model has answered.
- **The first call that uses `OCRTool` after a restart can take about a minute** (69 seconds measured once, 3 seconds afterwards), while Vision loads its model. It still finishes inside the time limit.
- **Output is generated by a model and can be wrong.**
- **Run against the signed and sandboxed server, with invented data and no folder chosen:** `intelligence_status`, a transcript outside the chosen folders refused with the tool to call, and a text response from the real on-device model whose transcript destination was outside them (the answer returned with the notice that the transcript was not saved).
- **Not run:** reading an image or a transcript, or creating a file, in a chosen folder through the signed server, and the built-in `OCRTool` and `BarcodeReaderTool` under the sandbox. The tests cover those paths against fakes and a temporary folder.

## Licence

MIT.
