# redline: design

Status: draft, Phase 0 spike implemented; live preview checks pending. See [spike.md](spike.md).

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
    redline_getx/     GetX injector (Get.reset + Get.put fakes per preview)
    redline_cli/      Dart CLI: `redline serve` (HTTP sidecar) and `redline mcp` (MCP stdio server)
  example/            Small example app with GetX + Provider screens, fakes and previews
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
    GetxInjector(() => Get.put<ProfileController>(FakeProfileController.empty())),
  ],
);
```

- `RedlinePreview` extends the built-in `Preview`. On 3.38.7 the generator reconstructs the annotation, including
  its scenario factory argument, then calls `transform()`. That method sets `wrapper:` to a closure carrying the
  factory and preview ID. That wrapper builds a
  `RedlineScope`, which runs the scenario's injectors before the first build and their teardown on dispose, then adds
  the comment overlay.
- `Scenario` holds a list of injectors plus optional theme, locale and size overrides. An injector is
  `setUp()` / `tearDown()` and an optional `wrap(Widget)` (for Provider and Riverpod scopes).
- 3.38.7 has `MultiPreview`. The spike's `@RedlineMatrix(first: scenarioA, second: scenarioB, previewId: '...')`
  expands two scenarios × light/dark. Scalar factory arguments avoid the generator's missing explicit list-literal
  serialization branch; the list is created at runtime by the `previews` getter.

## Comment overlay

- A small floating toggle in the corner of each preview. In comment mode a tap does not reach the widget. It hit-tests,
  outlines the widget under the finger and opens a text box.
- Source location comes from widget creation tracking (on in debug builds) through `WidgetInspectorService`. Phase 0
  confirms this works in the previewer's web build. The fallback is the widget type and its ancestor chain only.
- The screenshot comes from the preview's `RepaintBoundary`, as PNG.
- Saved comments show as numbered pins with their status (open, fixed, wontfix). An agent's note shows on the pin.
  The overlay polls the sidecar every 2s.

## Sidecar and store

`redline serve [--port 7878] [--root .]`:

- Binds 127.0.0.1 only. CORS allows `http://localhost:*` and `http://127.0.0.1:*` origins only.
- `POST /comments`, `GET /comments?preview=<id>`, `GET /comments/<id>/shot.png`.
- Store lives in `<root>/.redline/`: `comments.jsonl` (append-only events: created, replied, resolved, reopened)
  and `shots/<id>.png`. The current state of a comment is its events folded in order. The spike has one writer
  process; append-only alone does not guarantee safe concurrent writes by a future MCP process.
- `.redline/` should be gitignored by the app. `redline init` adds the line.

Comment record:

```json
{"id":"c_01","previewId":"lib/profile/previews.dart#profileEmptyPreview","scenario":"profileEmpty",
 "source":{"file":"lib/profile/profile_screen.dart","line":42,"column":12},
 "widget":"ElevatedButton","ancestors":["Padding","Column","ProfileScreen"],
 "comment":"make this full width","viewport":{"w":390,"h":844},"createdAt":"..."}
```

Phase 0 wire contract:

- POST takes the record fields `previewId`, `scenario`, `source` (nullable), `widget`, `ancestors`, `comment`,
  `viewport`, plus `anchor: {"x": 0.4, "y": 0.6}` (normalized preview coordinates) and `screenshot` (base64 PNG).
  It assigns `id` and UTC `createdAt`, writes the PNG, appends a created event and returns the record with
  `status: "open"` and `replies: []` (201). The screenshot bytes are omitted from records and GET responses.
- `widget` is the deepest hit element's widget type. `source` prefers its nearest ancestor creation location
  outside Flutter framework code. `sourceWidget` names that element; `hitSource` preserves the deepest element's
  own location. Both locations may be null when creation tracking is unavailable. Paths are inspector URIs,
  potentially absolute `file:` URIs; line and column are one-based. No SDK URI rewriting is attempted.
- GET returns a JSON array, optionally filtered by `?preview=<id>`. Screenshot GET returns `image/png` or 404.
  Invalid POST fields return 400, unrecognized routes return 404, disallowed origins return 403. OPTIONS returns
  204 with localhost CORS headers. Upload JSON is limited to 8 MiB.
- Event lines are `{"type":"created","id":"c_...","record":{...}}`,
  `{"type":"replied","id":"c_...","note":"..."}`,
  `{"type":"resolved","id":"c_...","status":"fixed|wontfix","note":"..."}`, or
  `{"type":"reopened","id":"c_...","note":"..."}`. Replies accumulate in order; resolution/reopen replace
  status and note. Only creation has an HTTP write endpoint in Phase 0. The store supports folding the others
  for tests and the future MCP writer.

## MCP server

`redline mcp [--root .]` (stdio). Tools:

| Tool | Does |
|---|---|
| `list_comments(status?)` | open comments by default, newest first |
| `get_comment(id)` | full record plus the screenshot as an image |
| `reply(id, note)` | adds a note the user sees on the pin |
| `resolve(id, note, status=fixed\|wontfix)` | closes it with a note |
| `capture(previewId)` *(Phase 2)* | asks the open preview for a fresh screenshot so the agent can check its fix |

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
```

`flutter widget-preview start` runs inside `previews/`. The app's `lib/` and `pubspec.yaml` get no annotations, no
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
5. Fakes and previews live next to the feature, in a `previews/` folder.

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

### Phase 1: core

`redline` package (annotation, scope, overlay), `redline_getx`, `redline_cli serve` + `mcp`, example app with a GetX
screen and a Provider screen. Tests: store event folding, HTTP endpoints, MCP tools, the injector setUp/tearDown order,
and an overlay widget test that submits a comment to a fake client.

### Phase 2: agent check

`capture(previewId)`: the sidecar queues a request, the overlay picks it up on its next poll and uploads a fresh
screenshot. Scenario × theme matrix if Phase 0 found `MultiPreview`.

### Not in scope

- Running previews on a device or desktop. The built-in previewer is web, and we stay with it.
- Publishing to pub.dev before Phase 1 is used on a real app.
- A hosted service. Everything is local files.
