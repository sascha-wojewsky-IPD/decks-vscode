# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

`com.nicollasr.streamdeckvsc` — an Elgato Stream Deck plugin that lets Stream Deck keys drive Visual Studio Code. Fork of `nicollasricas/decks-vscode` (upstream remote configured; `origin` points to this fork). The plugin is one half of a pair: the other half is the **`Stream Deck for Visual Studio Code`** VS Code extension (separate repo, not in this checkout), which the plugin connects to over a local WebSocket.

No business logic beyond "map Stream Deck key press → JSON message → send to VS Code." All actual VS Code command execution happens on the extension side.

## Architecture — message flow

Two independent connections meet in this process:

1. **Elgato Stream Deck software ↔ plugin**: standard Stream Deck SDK plugin protocol (SDKVersion 2), handled entirely by the `BarRaider.SdTools` (`StreamDeck-Tools`) library via `SDWrapper.Run(args)` in `Program.cs`. Claude will not find a hand-rolled implementation of this protocol — it's all inside the third-party package.
2. **Plugin ↔ VS Code extension**: a **Fleck WebSocket server** (`MessageServer.cs`) that the plugin hosts on `127.0.0.1:48969` (configurable). The VS Code extension is the client that connects to it. This is the only integration point with VS Code in this codebase — there is no CLI shell-out, no extension-host bridge, no IPC pipe. Everything VS Code-side is opaque to this repo; only the wire protocol (JSON messages below) is visible here.

```
Stream Deck HW/software --[SDK protocol, via BarRaider.SdTools]--> Program.cs / Keys/*
                                                                         |
                                                                         v
                                                            MessageServer.CurrentClient.Send(...)
                                                                         |
                                                              [Fleck WebSocket, ws://host:port]
                                                                         v
                                                          VS Code extension (external repo)
```

Startup sequence (`Program.cs`): read `settings.ini` (`[general] host=/port=`) → start `MessageServer` (Fleck) → hand control to `SDWrapper.Run(args)` (blocks, runs the Stream Deck SDK event loop) → on SDK exit, dispose the message server.

### Multi-window / multi-session activation

The VS Code extension can have multiple windows open, each opening its own WebSocket connection with an `X-VSSessionID` header. `MessageServer` tracks all connections in a static `Dictionary<Guid, Client>` but routes key presses only to `CurrentClient` — the single "active" session. Activation logic (`MessageServer.cs`):
- On connect/disconnect, if exactly one connection remains, it is auto-activated (`TryActivateRemainingClient`).
- The extension can explicitly switch focus by sending a `ChangeActiveSessionMessage` (matched by `sessionId`); the plugin then broadcasts `ActiveSessionChangedMessage` to all connected clients so every VS Code window knows which one is "live."
- Any key press when `CurrentClient` is null is silently dropped (`MessageServer.CurrentClient?.Send(...)` — null-conditional, no error surfaced).

### Message envelope

Every message sent to VS Code is wrapped by `Client.Send` (`Client.cs`) into `{ "id": "<ClassName>", "data": "<json-stringified-payload>" }` (`Messages/Message.cs`) — `id` is the .NET type name, `data` is a *double-serialized* JSON string (not a nested object). The extension is presumably keying off `id` to know how to deserialize `data`. Inbound messages from the extension are parsed the same way in `MessageServer.OnMessage`, but the only inbound message type actually handled is `ChangeActiveSessionMessage` — everything else inbound is ignored.

## Actions (Keys/) — one per manifest.json entry

Each key type follows the same pattern: `Keys/<X>Key.cs` (extends `KeyBase<TSettings>`, `[PluginActionId]` attribute matches a `manifest.json` UUID) + `Settings/<X>Settings.cs` (POCO, `KeySettings` base, Newtonsoft `[JsonProperty]`) + `Messages/<X>Message.cs` (outbound payload) + `PropertyInspector/<X>.html` (Stream Deck's per-key settings UI, static HTML/JS using the `sdpi.css`/`common.js`/`pi.js` shared assets).

| UUID | Key class | Message sent |
|---|---|---|
| `com.nicollasr.streamdeckvsc.executecommand` | `ExecuteCommandKey` | `ExecuteCommandMessage` — runs a VS Code command by Command ID + optional arguments |
| `com.nicollasr.streamdeckvsc.executeterminalcommand` | `ExecuteTerminalCommandKey` | `ExecuteTerminalCommandMessage` — types/runs a shell command in the active terminal |
| `com.nicollasr.streamdeckvsc.insertsnippet` | `InsertSnippetKey` | `InsertSnippetMessage` — inserts a named user snippet |
| `com.nicollasr.streamdeckvsc.changelanguage` | `ChangeLanguageKey` | `ChangeLanguageMessage` — sets the language mode of the active document |
| `com.nicollasr.streamdeckvsc.createterminal` | `CreateTerminalKey` | `CreateTerminalMessage` — opens a new terminal (name/shell/args/cwd/preserveFocus) |
| `com.nicollasr.streamdeckvsc.openfolder` | `OpenFolderKey` | `OpenFolderMessage` — opens a folder/workspace (path + newWindow) |

`KeyBase<T>` (`Keys/KeyBase.cs`) handles the shared plumbing: hydrates `settings` from the Stream Deck payload on construction (or writes fresh defaults back via `Connection.SetSettingsAsync` if none exist yet), and reacts to `ReceivedSettings`/`ReceivedGlobalSettings` callbacks from the SDK. Subclasses only override `KeyPressed` to build and send their specific message.

`PluginSettings.cs` (`Feedback` bool) is the one *global* setting (shared across all keys), separate from per-key `KeySettings`.

## Build & packaging

Target framework: **.NET 8.0** (`net8.0`), self-contained, `PublishReadyToRun=true`, dual RID (`win-x64`, `osx-x64`). Migrated from .NET Framework 4.7.2 to net8.0 cross-platform recently (see `git log` — "update project to .NET 8.0 and improve build scripts for cross-platform support"); `App.config` (`.NETFramework,Version=v4.7.2`) is a leftover from that era and has no effect under the SDK-style `net8.0` project — do not treat it as authoritative.

Key packages (`StreamDeckVSC/StreamDeckVSC.csproj`): `StreamDeck-Tools` 6.2.0 (`BarRaider.SdTools` — Stream Deck SDK protocol), `Fleck` 1.1.0 (WebSocket server), `Newtonsoft.Json` 13.0.3, `Microsoft.Extensions.Configuration.*` 3.1.4 (INI config binding).

Note: `<DefineConstants>OSXX64</DefineConstants>` is set when `RuntimeIdentifier=osx-x64`, but **no source file actually branches on `OSXX64`** — grep confirms zero references outside the csproj. There is currently no macOS-specific code path; macOS/Windows differences live entirely in the *build/packaging* scripts, not in the plugin source.

### Windows build (Visual Studio / dotnet CLI)

```
dotnet build StreamDeckVSC.sln -c Release
```
A `PostBuild` MSBuild target (only fires when `Configuration=Debug` and `OS=Windows_NT`) runs `postbuild.ps1`, which kills any running `StreamDeck.exe`/plugin process, replaces the installed plugin under `%APPDATA%\Elgato\StreamDeck\Plugins\<name>.sdPlugin`, and restarts Stream Deck — this is the fast local dev-install loop on Windows. It does nothing on macOS or in Release builds.

Full Windows packaging (`export.ps1`): builds both `win-x64` and `osx-x64` RIDs, assembles a unified `.sdPlugin` folder (Windows build as the base, `manifest.json`/`PropertyInspector`/`Images` copied in), then invokes **`tools/DistributionTool.exe`** (Elgato's official packer, checked into `tools/`) with `-b -i <pluginFolder> -o <outputDir>` to produce the distributable `.streamDeckPlugin` archive. `DistributionTool.exe` is Windows-only (it's a `.exe`), so the final packaging step for distribution must run on Windows even though it bundles the macOS binary too.

### macOS build

```
./build-macos.sh
```
Builds both RIDs via `dotnet publish` (not `build` — self-contained, `PublishSingleFile=false`), manually assembles the unified `.sdPlugin` folder (Windows publish output copied first, macOS publish output overlaid to replace platform-specific files, `chmod +x` on the mac executable and any `.dylib`s), then zips it directly with `zip` into `<identifier>.streamDeckPlugin` — **`build-macos.sh` does not use `DistributionTool.exe`** (Windows-only tool), so the macOS-built package is a plain zip rather than whatever Elgato's tool produces on Windows. Treat output parity between the two scripts as unverified; if a `.streamDeckPlugin` built by each script behaves differently on install, that divergence is the first place to look.

Install manually: double-click the `.streamDeckPlugin`, or copy the `.sdPlugin` folder to `~/Library/Application Support/com.elgato.StreamDeck/Plugins/` (mac) / `%appdata%\Elgato\StreamDeck\Plugins\` (Windows).

### Version bump locations

Two places must stay in sync — there is no single source of truth:
- `manifest.json` → `"Version"` (currently `5.1.3`) — the version Stream Deck's plugin store/UI shows.
- `CHANGELOG.md` — Keep a Changelog format; add an entry under `[Unreleased]` moved to a new version heading on release.

`AssemblyInfo.cs` exists (`Properties/AssemblyInfo.cs`) but `GenerateAssemblyInfo` is `false` in the csproj and no version fields are set there — not a version source.

## Configuration

Runtime host/port for the WebSocket server is read from `settings.ini` next to the executable (`[general]` section, `host`/`port` keys — see `Configuration.cs` for defaults: `127.0.0.1:48969`). This file is **not** checked into the repo; it's user-provided at the install location (README documents the per-OS path). Must match what the VS Code extension is configured to dial.

## Key constraints / what NOT to do

- Do not implement or modify the Stream Deck SDK protocol by hand — it's entirely inside `BarRaider.SdTools`/`SDWrapper.Run`. Only touch `Keys/*` (action behavior) and `Messages/*`/`Settings/*` (payload shape).
- Any new action needs four things kept in sync: a `manifest.json` entry (UUID + PropertyInspector path), a `Keys/<X>Key.cs` (+ `[PluginActionId]` matching the manifest UUID exactly), a `Settings/<X>Settings.cs`, a `Messages/<X>Message.cs`, and a `PropertyInspector/<X>.html`. Missing any one breaks either the Stream Deck UI or the VS Code-side dispatch.
- `Message.Data` is a JSON string, not a nested object — don't "fix" `Client.Send` to nest the object directly; the extension on the other end expects the double-encoded string shape.
- Don't add logic that assumes only one VS Code window/session is ever connected — the active-session broadcast (`ActiveSessionChangedMessage`) exists specifically because multiple windows can be connected simultaneously.
- Don't rely on `OSXX64` as a live conditional-compilation flag — it's defined but unused; OS-specific behavior currently only exists in the build scripts, not in C# source.
- `tools/DistributionTool.exe` is a vendored third-party binary (Elgato's), not built from this repo — don't try to "fix" or rebuild it; replace only by getting a newer copy from Elgato's SDK.
- No test project exists in the solution and no C# linter is configured — Trunk (`.trunk/trunk.yaml`) only lints markdown/JSON/SVG/secrets (`markdownlint`, `prettier`, `svgo`, `trufflehog`, `checkov`), not C#. Verify changes by building both RIDs and manually exercising the plugin against the real VS Code extension; there's no automated safety net.
