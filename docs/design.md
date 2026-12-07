# redline: design

Status: Phase 1 and Phase 2 implemented for 0.1.0. Automated checks are recorded in phase2.md; live browser release checks remain with the orchestrator. Phase 0 established source lookup, PNG capture and HTTP, and exposed the
GetX and companion watcher limits addressed here. See [spike.md](spike.md) and [the setup guide](../README.md).

## What it is

redline sits on top of Flutter's built-in widget previewer (`flutter widget-preview start`, Flutter 3.38+). It adds
three things the previewer does not have:

1. **Scenarios.** A preview can set up fake state for apps that use GetX, Provider, Riverpod or plain singletons,
   so a screen renders in a known state without booting the app.
2. **Comments on the preview.** You switch on comment mode, tap a widget, and write what you want changed. The comment
   is saved with the widget's source `file:line`, the scenario and a screenshot.
3. **An agent loop.** An MCP server hands those comments to a coding agent. The agent edits the code, the previewer
   hot reloads, and the agent marks the comment fixed with a short note you see on the preview.

We do not build a renderer. The previewer already renders, reloads on save and runs in VS Code and Android Studio.
redline only uses the hooks the previewer gives us.

## Why this split

- The previewer runs previews as a Flutter **web** app. A preview cannot write files, so comments go over HTTP to a
  small local sidecar (`redline serve`), and that sidecar owns the files on disk.
- The only hook we get inside the previewer's scaffold is the per-preview `wrapper:`. The overlay, scenario setup and
  comment UI all live in that wrapper.
- Web build means no `dart:io` and no native plugins at runtime. Apps whose widgets reach native code directly have to
  inject it (see "What an app needs" below). That rule is the price of previews that run in under a second.

## Layout

```
redline/
  packages/
    redline/          Flutter package: preview annotation, RedlineScope, overlay, scenario helpers
    redline_getx/     Scope-owned GetX fakes, with factory registrations reasserted before builds
    redline_cli/      Dart CLI: `redline preview`, `serve` (HTTP sidecar) and `mcp` (MCP stdio server)
  example/            Small example app with GetX + Provider screens, fakes and previews
  previews_companion/ Companion preview package and imported reload stamp
  docs/
```

Riverpod and Provider need no adapter package. A recipe in the docs is enough (`ProviderScope(overrides:)`,
`MultiProvider`). Adapters exist only where the library is global (GetX, service locators).

## The preview model

A preview is a top-level function with an annotation, the same as the built-in one. Annotation arguments must be
const, so everything dynamic is a top-level function reference.

```dart
@RedlinePreview(
  name: 'Profile, empty',
  group: 'Profile',
  previewId: 'lib/profile/previews.dart#profileEmptyPreview',
  scenario: profileEmpty,          // top-level Scenario function
)
Widget profileEmptyPreview() => const ProfileScreen();

Scenario profileEmpty() => Scenario(
  name: 'profileEmpty',
  injectors: [
    GetxInjector<ProfileController>(() => FakeProfileController.empty()),
  ],
);
```

- `RedlinePreview` extends the built-in `Preview`. On 3.38.7 the generator reconstructs the annotation, including
  its scenario factory argument, then calls `transform()`. That method sets `wrapper:` to a closure carrying the
  factory and preview ID. That wrapper builds a
  `RedlineScope`, which runs the scenario's injectors before the first build and their teardown on dispose, then adds
  the comment overlay.
- `Scenario` holds a name and list of injectors. An injector is `setUp()` / `tearDown()`, an optional
  `beforeBuild()` hook and `wrap(Widget)` (for Provider and Riverpod scopes). Hooks run at the content boundary,
  inside deferred wrappers such as Navigator, just before the screen builds. Size/brightness belong to the annotation;
  theme and locale can be supplied by a wrapper. Instances are retained until disposal, so fake initialization
  changes may require remounting after hot reload.
- `GetxInjector<T>` creates one fake per scope. Before the scope's subtree builds it force-deletes the previous
  factory registration and installs `Get.create<T>(() => instance)`. In GetX 4.7.x a factory registration stores no
  dependency, so deleting it does not close the held instance. `onStart` is guarded by GetX; scope disposal calls
  `onDelete` once and removes the registration only if `Get.find<T>()` still returns that scope's instance.
  This avoids both the non-replacing `Get.put` behavior and repeated lifecycle shutdown during scope switches.
  The type/tag is owned by the preview; app bindings must not replace it. GetX remains global: callbacks, timers
  and independent descendant rebuilds can find a sibling's fake. Hold the controller, use scoped injection, or
  mount one GetX preview at a time with the previewer's filters. No focus-mode UI is implemented.
- `GetxContextInjector(theme: ThemeData?)` mounts a Navigator with a scope-owned key under the supplied Theme,
  or the inherited preview Theme when omitted. GetX 4.7.x `Get.context` is `Get.key.currentContext`;
  `Get.key` comes from its global `GetMaterialController`, and `Get.addKey` replaces that controller's key.
  The injector reasserts the key before content builds, supplying `Get.theme`, `Get.textTheme`, `Get.isDarkMode`
  and `Get.mediaQuery` without GetMaterialApp. Teardown restores a surviving scope's key or the original host key,
  only when GetX still points at the departing scope. As with registrations, callbacks/timers and independent
  descendant rebuilds can see a sibling's key. It does not isolate global navigation. `Get.size`/`Get.width`/
  `Get.height` read the view/window, so preview sizing still requires `MediaQuery.sizeOf(context)`.
- 3.38.7 has `MultiPreview`. The spike's `@RedlineMatrix(first: scenarioA, second: scenarioB, previewId: '...')`
  expands two scenarios × light/dark. Scalar factory arguments avoid the generator's missing explicit list-literal
  serialization branch; the list is created at runtime by the `previews` getter.

## Comment overlay

- A small floating toggle in the corner of each preview. In comment mode a tap does not reach the widget. It hit-tests,
  outlines the widget under the finger and opens a text box.
- Below 240 logical pixels tall, the editor and source label float beside the preview in the previewer's root
  Overlay. A composited follower keeps them attached to the preview. With no reachable root Overlay, a compact
  single-line editor stays inside the box; a local Overlay supplies text-selection controls. Closing comment mode,
  saving, hot reload and disposal remove the editor. Neither editor is inside the screenshot boundary.
- Source location comes from widget creation tracking (on in debug builds) through `WidgetInspectorService`. Phase 0
  confirms this works in the previewer's web build. Without tracking, widget type and geometry remain available.
- The screenshot comes from the preview's `RepaintBoundary`, as PNG.
- Saved comments show as numbered pins with their status (open, fixed, wontfix). An agent's note shows on the pin.
  The overlay polls the sidecar every 2s.
- Selection outlines and the editor clear in `reassemble`. A comment saves the normalized hit widget box and places
  its pin at that box's top-right corner. Existing anchor-only records still render. Boxes describe geometry at
  comment time, not a persistent widget identity; pins can drift after layout changes. Tooltips use the latest
  reply/resolution/reopen note in event order.

## Sidecar and store

`redline serve [--port 7878] [--root .] [--watch <dir> ... --nudge <file>]`:

- Binds 127.0.0.1 only. CORS allows `http://localhost:*` and `http://127.0.0.1:*` origins only.
- `POST /comments`, `GET /comments?preview=<id>`, `GET /comments/<id>/shot.png`.
- Store lives in `<root>/.redline/`: `comments.jsonl` (append-only events: created, replied, resolved, reopened)
  and `shots/<id>.png`. The current state of a comment is its events folded in order. HTTP and MCP readers/writers
  take the same blocking file lock (`store.lock`) while reading or appending complete event lines. This protects
  cooperating processes. A crash between PNG creation and append can leave an orphan image; corrupt JSONL still
  requires repair.
- `redline init [--companion] [--app <dir>] [--root .]` idempotently adds `.redline/` to the owning package's `.gitignore`.
  With `--companion` it also ignores generated overrides, `.dart_tool/` and `build/`, creates
  `lib/redline_reload.g.dart` containing a const stamp, and prints the import plus an app asset/font scenario.
- Repeatable `--watch` directories are watched recursively. Dart file events are debounced by 150ms and rewrite
  `--nudge` with a new stamp. The nudge itself and non-Dart paths are ignored. Watch and nudge are required together;
  paths are relative to the process working directory, independently of the store root.

Comment record:

```json
{"id":"c_01","previewId":"lib/profile/previews.dart#profileEmptyPreview","scenario":"profileEmpty",
 "source":{"file":"lib/profile/profile_screen.dart","line":42,"column":12},
 "widget":"ElevatedButton","ancestors":["Padding","Column","ProfileScreen"],
 "comment":"make this full width","viewport":{"w":390,"h":844},"createdAt":"..."}
```

Wire contract (Phase 1 additions remain compatible with Phase 0 records):

- POST takes the record fields `previewId`, `scenario`, `source` (nullable), `widget`, `ancestors`, `comment`,
  `viewport`, plus `anchor: {"x": 0.4, "y": 0.6}` (normalized preview coordinates) and `screenshot` (base64 PNG).
  It assigns `id` and UTC `createdAt`, writes the PNG, appends a created event and returns the record with
  `status: "open"` and `replies: []` (201). The screenshot bytes are omitted from records and GET responses.
  New submissions also include `box: {"left": 0.2, "top": 0.3, "right": 0.7, "bottom": 0.5}` in normalized
  preview coordinates; it is validated and persisted when present. `anchor` remains for older consumers.
- `widget` is the deepest hit element's widget type. `source` prefers its nearest ancestor creation location
  in user code. `sourceWidget` names that element; `hitSource` preserves the deepest element's
  own location. Both locations may be null when creation tracking is unavailable. Paths are inspector URIs,
  potentially absolute `file:` URIs; line and column are one-based. No SDK URI rewriting is attempted.
- `ancestors` lists only ancestors whose tracked constructor calls are in local code, nearest first, stopping at
  the preview content boundary. Flutter/Dart SDK files and hosted/git packages in the pub cache are excluded;
  app files and path dependencies are kept. A framework widget constructed by the app (such as `Padding`) is
  still included. Missing creation locations are omitted, so the list can be empty without creation tracking.
  Filtering uses inspector file paths (including standard Unix/Windows cache paths); unresolved `package:` URIs
  are kept except known SDK packages. A custom pub-cache directory without a recognizable cache path cannot be
  identified from such a URI. Raw framework chains are not stored.
- GET returns a JSON array, optionally filtered by `?preview=<id>`. Screenshot GET returns `image/png` or 404.
  Invalid POST fields return 400, unrecognized routes return 404, disallowed origins return 403. OPTIONS returns
  204 with localhost CORS headers. Upload JSON is limited to 8 MiB.
- Event lines are `{"type":"created","id":"c_...","record":{...}}`,
  `{"type":"replied","id":"c_...","note":"..."}`,
  `{"type":"resolved","id":"c_...","status":"fixed|wontfix","note":"..."}`, or
  `{"type":"reopened","id":"c_...","note":"..."}`. Replies accumulate in order; resolution/reopen replace
  status and note. Folding also exposes `latestNote`, updated by each reply/resolution/reopen event, so a new
  reply after a resolution can appear on the pin. HTTP creates comments; MCP appends replies and resolutions.

## MCP server

`redline mcp [--root .] [--sidecar http://127.0.0.1:7878]` uses newline-delimited UTF-8 JSON-RPC 2.0 over stdio, with diagnostics on stderr.
The small server implements `initialize`, `ping`, `tools/list` and `tools/call`; notifications have no response.
It negotiates MCP versions 2024-11-05, 2025-03-26 or 2025-06-18 (returning the latest supported version for an
unknown requested version). Comment tools share the locked append-only store with `serve`; capture uses HTTP to reach the separate sidecar process. Tools:

| Tool | Does |
|---|---|
| `list_comments(status?, preview?)` | open comments by default, newest first, optionally restricted to a preview |
| `get_comment(id)` | full record plus the screenshot as an image |
| `reply(id, note)` | adds a note the user sees on the pin |
| `resolve(id, note, status=fixed\|wontfix)` | closes it with a note |
| `capture(previewId, timeoutSeconds=15)` | asks the open preview for a fresh screenshot so the agent can check its fix |

### Capture wire contract

- `POST /captures` takes `{previewId, timeoutSeconds?}` (1–300 seconds, default 15), returning a 201 record
  `{id, previewId, status: "pending", expiresAt}`.
- `GET /captures/pending?preview=<id>` returns an array of still-pending requests for that preview.
- `POST /captures/<id>` takes `{screenshot: <base64 PNG>}`. Only a pending request accepts an upload;
  it writes `.redline/captures/<id>.png` and becomes `done`. Late or duplicate uploads return 409.
- `GET /captures/<id>` returns the record; `done` includes base64 `screenshot`, and unanswered requests
  become `expired` at their deadline. Unknown IDs return 404. Uploads use the same 8 MiB limit and CORS rules.
- Requests live in the serve process and disappear on restart. Completed PNGs remain on disk until removed.
  MCP queues and polls over HTTP with its own deadline, returning an MCP image content block or guidance
  to start `redline preview` and open the matching browser preview.
- The overlay answers requests during its existing two-second poll, waiting for a painted frame. A reload
  during capture discards that image and waits again. Only the content RepaintBoundary is captured.

### Companion assets

`AppAssetsInjector(package:, prefixes:, fonts: List<AppFont>)` wraps content in a remapping DefaultAssetBundle,
including manifest aliases for density variants. It loads font files with FontLoader under the original family
names once per process. `Scenario(alignTop: true)` wraps compact content in an Align at topCenter. Companion
init prints a scenario from the app's declared fonts/assets and ignores generated files. See [assets.md](assets.md).

## Keeping the app clean

Previews, fakes and the redline dependency do not go in the app. They go in a companion package next to it:

```
my_app/
  lib/                 the app, unchanged
  pubspec.yaml         no redline dependency
  previews/            its own Flutter package
    pubspec.yaml       depends on my_app (path: ..), redline, redline_getx
    lib/
      profile/
        fakes.dart
        profile_previews.dart
      redline_reload.g.dart  # imported and referenced by a preview
```

`redline init --companion` and `redline preview` run inside `previews/`. The latter merges app and companion
dependency overrides (companion wins), writes `pubspec_overrides.yaml`, seeds a missing companion lock from the app,
and runs `flutter pub get`. It launches the previewer with a private TMPDIR, polling every 50ms to write overrides
into each generated scaffold before pub runs, including recreated scaffolds. It fails after 120s if none appears.
It also starts the sidecar and reload watcher in the same process; Ctrl-C stops all three.
The previewer only watches its own package; the generated file bridges app dependency edits into that watcher.
The app's `lib/` and `pubspec.yaml` get no annotations, no
fakes and no new dependency. Release builds are not affected at all. The only changes an app ever takes are the
injection refactors listed below, and those are the same changes that make a widget testable.

## What an app needs to fit

1. Screens and components get their controller or state through injection (`Get.find`, `Provider.of`, `ref.watch`,
   a constructor argument). They do not build it in `build` or in a field initialiser that reaches app singletons.
2. Controllers depend on interfaces, not on a concrete service or a global singleton. That is what lets a scenario
   swap in a fake.
3. State can be built as plain data. Named fakes (`FakeX.empty()`, `FakeX.loading()`, `FakeX.error()`) become the
   scenarios.
4. Platform side effects (sound, vibration, platform channels, storage) sit behind an injectable interface.
5. Fakes and previews live in the companion package, organized by feature.
6. Read viewport size through `MediaQuery.sizeOf(context)` instead of `Get.size`, `Get.width` or `Get.height`.
   GetX reads the view/window rather than the preview's MediaQuery, and can throw with multiple views.

## Phases

### Phase 0: spike (go / no-go)

Done in `example/` on Flutter 3.38.7. Each answer goes in `docs/spike.md` with the evidence.

1. A custom annotation that extends `Preview` and sets `wrapper:` shows up in `flutter widget-preview start`.
2. Is `MultiPreview` (or an equivalent) available in 3.38?
3. Inside the wrapper, a tap resolves to the widget's creation `file:line` in the previewer's web build.
4. `RepaintBoundary.toImage` gives a PNG in the previewer.
5. A preview can `POST` to `http://127.0.0.1:7878` (CORS, mixed origin).
6. Edit a widget file → how long until the preview shows the change? Same for editing a scenario or fake.
7. Does `Get.reset()` + `Get.put` in the wrapper keep previews apart when several are on screen at once?
8. Run from a companion `previews/` package that depends on the app by path: does an edit in the app's `lib/` still
   hot reload the preview, and does tap-to-source still point at the app's file?

If 3 fails, comments carry widget type plus ancestors, and the agent finds the file itself. If 5 fails, the overlay
falls back to downloading a `.redline.json` the user drops in. That is worse, but it still works.

### Phase 1: core (done)

`redline` package (annotation, scope, overlay), `redline_getx`, `redline_cli serve` + `mcp`, example app with a GetX
screen and a Provider screen. Tests: store event folding, HTTP endpoints, MCP tools, the injector setUp/tearDown order,
and an overlay widget test that submits a comment to a fake client.

### Phase 2: agent check (done)

`capture(previewId, timeoutSeconds=15)`: the sidecar queues a request, the overlay picks it up on its next poll and uploads a fresh
screenshot. The scenario × light/dark matrix already uses the `MultiPreview` confirmed in Phase 0.

### Not in scope

- Running previews on a device or desktop. The built-in previewer is web, and we stay with it.
- Publishing to pub.dev before Phase 1 is used on a real app.
- A hosted service. Everything is local files.
