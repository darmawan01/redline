# Phase 0 spike

## Live results (2026-12-07, Flutter 3.38.7, `flutter widget-preview start --web-server`, headless Chrome)

Verdict: **go**, with two items for Phase 1.

| # | Question | Result |
|---|---|---|
| 1 | Custom `Preview` subclass with `wrapper:` shows up | Yes. `RedlinePreview` cards render with the comment toggle. |
| 2 | `MultiPreview` available | Yes (SDK source, see below). |
| 3 | Tap resolves to creation `file:line` in the web build | Yes. Tapping `Tap count` gave `file:///.../example/lib/screens.dart:29:69`, the exact `Text(` call. |
| 4 | PNG capture | Yes. Stored shot is the preview content only, 390x500, no overlay. |
| 5 | Cross-origin POST/GET to `127.0.0.1:7878` | Yes. POST 201, GET 200 every 2s, pin appears. |
| 6 | Edit to paint | Hot reload fires on save by itself: 586ms. Comment mode and pins survive the reload. |
| 7 | GetX isolation across cards | **No.** All previews share one app and one GetX registry: A, B and C all showed `FAKE C error`. |
| 8 | Companion package | Tap-to-source points into the app's file (`example/lib/screens.dart:55:35`). **But the previewer only watches its own package**: an edit in the app did not reload. The next edit inside the companion reloaded in 474ms and picked up the app change too. |

Phase 1 follow-ups from this:

- **GetX (7):** the injector has to re-assert its scope's registrations right before its subtree builds, so
  `Get.find` in `build`/`initState` gets this scope's fake, and controllers already held by `GetBuilder`/`Obx` keep
  their own instance. If that is not enough, the fallback is one GetX preview mounted at a time (focus mode).
- **Companion reload (8):** `redline serve --watch <app>/lib` rewrites a tiny generated file in the companion
  (`lib/src/redline_reload.g.dart`, imported by the previews) whenever an app file changes. That edit is what the
  previewer's watcher sees, and the reload then includes the app change.
- The selection outline is drawn at selection time and goes stale after a reload. Clear it on reload.
- Pins sit at the normalised tap point and land a little off the widget. Anchor them to the widget's box instead.
- `--web-server` only starts the debug service once a browser connects. A watcher that waits for it will hang.

## Findings from a real production app (GetX, git dependency overrides, ~200 packages)

- **The built-in previewer drops `dependency_overrides`.** It generates its scaffold project in a fresh temp folder
  (`$TMPDIR/flutter_tools.*/widget_preview_scaffold*`) and that scaffold's pubspec only depends on the previewed
  package, so any override (git forks of SDKs, for example) is lost and the app fails to compile. A companion package
  hits this twice, because overrides never carry over from a path dependency either. This affects the previewer itself,
  not only redline. Working fix: run the previewer with `TMPDIR` pointing at a folder we own, wait for the scaffold
  folder to appear, and drop a `pubspec_overrides.yaml` (the app's overrides) into it before pub runs. Pub reads it
  for both `pub add` and `pub get`. `--scaffold-output-dir` does not help: it generates the scaffold and exits.
  This becomes `redline preview`, which also starts `serve --watch`.
- **`Get.size` / `Get.width` / `Get.height` throw** ("Unexpected null value") in the previewer: GetX reads the
  implicit view, and the previewer renders several views. `MediaQuery.sizeOf(context)` works and is more correct
  on split screen and tablets anyway. Add it to "what an app needs to fit".
- A companion package must also seed its `pubspec.lock` from the app's lock, or pub picks newer versions than the
  app was built with.
- **End to end on the real app worked** with `redline preview`: one command wrote the scaffold overrides, started
  the sidecar and the app watch. A comment on a button went through MCP (`list_comments` → edit → `resolve`), the
  previewer hot reloaded the fix and the pin turned green with the agent's note.
- Next fixes seen there: in a short preview (110px tall) the comment editor covers the widget and clips the source
  label, so it should float outside the preview or shrink. The `ancestors` list is mostly framework widgets, so keep
  only widgets created in the user's packages. Many real GetX widgets read `Get.theme` / `Get.textTheme` (through
  text-style extensions), which needs `Get.context` and fails in a preview. A redline_getx helper that provides
  a theme context is worth a look before telling apps to refactor.
- After those three, a real widget that imports the whole app graph (database, BLE, VoIP, background service
  packages) compiled for web and rendered. Native plugins are fine at compile time; they only fail if called.

This is a prototype for Flutter 3.38.7 / Dart 3.10.7. The implementation is in place; the live preview questions
remain for the orchestrator. No preview server or browser was started during implementation. MCP is omitted.

## Questions 1 and 2: SDK evidence

1. **Custom `Preview` subclasses are recognized by the detector.** In the supplied SDK,
   `flutter_tools/lib/src/widget_preview/utils.dart:29` checks `allSupertypes`, rather than requiring an exact
   annotation type. `preview_code_generator.dart:228` reconstructs the annotation and calls `.transform()`.
   `RedlinePreview` is a `final class` because `Preview` is a `base class`. The unit test confirms its transformed
   wrapper builds a `RedlineScope` carrying the custom scenario and ID. Actual appearance in the live previewer
   is still unverified; check the nine previews below.
2. **`MultiPreview` exists.** `flutter/lib/src/widget_previews/widget_previews.dart` defines it and its `transform()`
   expands and transforms each preview. The generator's multi branch at `preview_code_generator.dart:219` uses
   `buildMultiWidgetPreview`; the scaffold's `lib/src/utils.dart.tmpl:18` calls that transform. The matrix unit test
   produces four wrappers with distinct IDs and both brightness values. Live discovery and rendering are pending.

**Custom fields survive, subject to serializable constructor arguments.** The generator does not copy just
`Preview.wrapper` and other built-in fields. `_createInstance` at `preview_code_generator.dart:270` reads
`DartObject.constructorInvocation`, recursively emits its positional/named arguments, and reconstructs the original
annotation class. Function tear-offs are emitted by `_createTearoff` at line 250. Consequently `scenario:` can be a
public top-level factory stored in a custom field. `transform()` runs at runtime and closes over that factory when
setting the wrapper. The closure itself does not need to be a const function reference. This corrects the earlier
assumption that only a directly supplied top-level `wrapper:` could get state into the scaffold.

There is no explicit list-literal branch in `DartObject.toExpression()` at line 234. A list would go through the
generic interface constructor path; whether its `constructorInvocation` is available has not been exercised. The
spike avoids that risk: `RedlineMatrix(first: factoryA, second: factoryB, previewId: '...')` takes scalar arguments
and builds the list inside its runtime getter. It always crosses those two scenarios with light/dark.

The SDK sources above are under `$FLUTTER_ROOT/packages/`. No Flutter SDK changes were made.

## Implementation and checks

- `packages/redline`: annotation transforms, two-by-two matrix, async-capable injector lifecycle, inspector hit
  selection, source lookup, outline, comment input, PNG capture, HTTP submission and two-second polling with pins.
- `packages/redline_getx`: synchronous `Get.reset()` / registration / reset lifecycle. GetX 4.7.3 returns `void`
  from `Get.reset()`. Its test demonstrates replacement of one scope's global registration by another.
- `packages/redline_cli`: pure Dart loopback server, localhost CORS, POST/GET/PNG routes and append-only event
  folding. The POST format and all four event shapes are recorded in `docs/design.md`.
- `example`: loading/data/error GetX fakes of the same registered type, two Provider fakes, five single previews
  and a four-cell Provider matrix. `web/index.html` enables the web target.
- `previews_companion`: its own Provider injector and an annotated preview importing the app's `CatalogScreen`.

Verification performed:

| Package | Analysis | Tests |
| --- | --- | --- |
| `packages/redline` | `flutter analyze`: 0 issues | `flutter test`: 5 passed, 0 failed |
| `packages/redline_getx` | `flutter analyze`: 0 issues | `flutter test`: 1 passed, 0 failed |
| `example` | `flutter analyze`: 0 issues | `flutter test`: 2 passed, 0 failed |
| `previews_companion` | `flutter analyze`: 0 issues | `flutter test`: 1 passed, 0 failed |
| `packages/redline_cli` | `flutter analyze`: 0 issues; direct `dart analyze` aborted | 9 tests written; direct `dart test` aborted before running |

Direct Dart commands (including `pub get` and `format`), `flutter --version`, and `flutter build web` aborted in
this managed environment with `../../runtime/vm/cpuinfo_macos.cc:42: error: unreachable code`, exit 134, before
running the requested operation. Flutter analysis and Flutter tests did run, resolved dependencies, and produced
the results above. A second web build with `--no-pub` had the same startup failure. Web compilation and CLI test
results are therefore **unverified**, and must be rerun where the supplied SDK starts. No alternative SDK was used.

Run the missing CLI checks from `packages/redline_cli`:

```sh
cd path/to/redline/packages/redline_cli
$FLUTTER_ROOT/bin/dart pub get
$FLUTTER_ROOT/bin/dart analyze
$FLUTTER_ROOT/bin/dart test --reporter expanded
```

Run the missing web build:

```sh
cd path/to/redline/example
$FLUTTER_ROOT/bin/flutter build web
```

To repeat Flutter validation, run these two commands in each of `packages/redline`, `packages/redline_getx`,
`example`, and `previews_companion`:

```sh
$FLUTTER_ROOT/bin/flutter analyze
$FLUTTER_ROOT/bin/flutter test --reporter expanded
```

## Live setup (orchestrator only)

Use the supplied SDK throughout. Start the sidecar in one terminal:

```sh
cd path/to/redline/packages/redline_cli
$FLUTTER_ROOT/bin/dart run bin/redline.dart serve --port 7878 --root path/to/redline/example
```

This is the local source equivalent of the package's installed `redline serve --port 7878 --root <dir>` executable.
Leave it running in that terminal. The store will be under `example/.redline/`, already ignored by the root gitignore.

Start the previewer in another terminal:

```sh
cd path/to/redline/example
$FLUTTER_ROOT/bin/flutter widget-preview start
```

Open the URL the previewer prints. There should be three cards in **GetX isolation**, two in **Provider**, and
four in **Matrix**: nine total. Every card should have a red comment toggle at its upper right. This establishes
the live part of questions 1 and 2. If an annotation generates an error, inspect the generated file under
`example/.dart_tool/widget_preview_scaffold/lib/src/generated_preview.dart`, especially the reconstruction of
`RedlinePreview`, its factory tear-off, and `RedlineMatrix`.

### 3: hit testing and source locations

1. Use **Provider data**, whose center reads `Catalog ready`. Tap its `Tap count: 0` button in normal mode; it must
   become `Tap count: 1`.
2. Tap the upper-right comment toggle, then the counter button. Its count must stay at 1. The tap must open a
   comment field and outline the hit text/widget. Tap different text and padding to check selection changes.
3. Inspect the selection label. It includes the deepest element type and a source map containing `file`, `line`,
   and `column`. The preferred location should point into `example/lib/screens.dart`, at the widget's constructor.
   Compare the one-based line and column to that file. Framework-generated text elements can instead have a raw
   SDK location; the POST also retains `hitSource` and the ancestor chain to distinguish this.
4. Save a comment as in step 5 below and inspect the GET response. Record the actual source URI form (absolute
   `file:` URI, package URI, etc.) and whether tracking works in this web build. A null location with usable widget
   type/ancestors is a recorded fallback, not a positive answer to question 3.

### 4: PNG capture

1. In that comment field write `Phase 0 PNG check` and press **Save comment**. It should close and leave pin 1.
2. Inspect `example/.redline/shots/<returned-id>.png`. It must open as a real PNG showing the preview contents at
   390 × 500, without the overlay, pins or editor (only the content is inside the boundary). Check it is not blank.
3. Copy the ID from the POST or GET response and fetch the same screenshot through HTTP:

   ```sh
   curl --output /tmp/redline-shot.png http://127.0.0.1:7878/comments/REPLACE_WITH_COMMENT_ID/shot.png
   ```

4. Repeat on a dark matrix card to check brightness and capture on a separate wrapper. A failure is shown in the
   editor; record the full error. Do not count a successful file write as proof that the image content is correct.

### 5: HTTP, CORS and polling

1. Keep the browser's Network panel visible while saving. Verify POST goes to `http://127.0.0.1:7878/comments`,
   JSON includes the scenario/source/normalized anchor/base64 PNG, response is 201, and preflight (if sent) is 204.
2. Verify GET polls every two seconds with an encoded `preview` query, returns 200, and the saved pin survives a
   page refresh. In a terminal, inspect this preview's records:

   ```sh
   curl 'http://127.0.0.1:7878/comments?preview=lib%2Fpreviews%2Fscreen_previews.dart%23catalogReady'
   ```

3. Tap/hover the numbered pin to read the comment and status. It should only appear on the card with the matching
   preview ID; matrix cards have scenario-index and brightness suffixes.
4. To check folded status display before MCP exists, append a new line with an editor to `comments.jsonl`, replacing
   the ID with the real one (leave existing lines intact):

   ```json
   {"type":"resolved","id":"REPLACE_WITH_COMMENT_ID","status":"fixed","note":"Phase 0 status check"}
   ```

   Within about two seconds the pin should turn green and its tooltip should show the note. A subsequent
   `reopened` event with `note` should turn it red again.
5. Check the localhost boundary from a terminal:

   ```sh
   curl -i -H 'Origin: http://localhost:9000' http://127.0.0.1:7878/comments
   curl -i -H 'Origin: https://example.com' http://127.0.0.1:7878/comments
   ```

   The first returns the exact allowed origin header; the second is 403 without that header. If the previewer
   uses an HTTPS or nonlocal origin, record the browser error. Mixed-content/private-network policy remains a
   live question; the spike deliberately does not broaden CORS to get around it.

### 6: edit-to-paint timing

1. With **Provider data** visible, change `Catalog ready` in `example/lib/screens.dart` to `Catalog ready edited`.
   Start a timer on save, stop when the text changes in the browser. Record elapsed time and previewer logs.
2. Change the `fake data` label in `example/lib/previews/fakes.dart`. Record whether a hot reload updates it, whether
   a reload/remount is needed, and time to paint. The injector currently initializes once per scope lifetime.
3. Change the `name` of the `catalogData` scenario in that file; submit a fresh comment and check its `scenario`
   field. Then change a preview annotation's `name` in `screen_previews.dart` and time rediscovery of the card title.
4. Repeat each type of edit three times; report individual times and median, plus whether state/pins survived.
   Revert the temporary edits after recording results. A stale fake on hot reload is a finding to fix in Phase 1,
   not a successful scenario update.

### 7: GetX isolation

1. Keep **GetX A loading** and **GetX B data** visible at the same time (C error is an additional stress case).
   Their titles must remain `FAKE A loading` and `FAKE B data`; states must remain loading/data respectively.
2. Exit comment mode. Tap each counter, then **Rebuild / find controller** on A and B repeatedly. This forces
   `Get.find<ProfileController>()` again. Observe whether one title/state changes to another fake or a lookup fails.
3. Filter a card out and back in, if the previewer unmounts filtered cards; also hot reload one fake. Observe whether
   teardown resets the registration used by a still-visible sibling. Record whether those filters actually dispose.
4. The adapter unit test proves registrations are global: B's setup replaces A's, and A's teardown removes B's
   registration. True concurrent isolation is therefore not promised. The remaining live question is whether the
   previewer's runtime separates cards into isolates or whether they share that global. A collision is an expected
   go/no-go finding for the adapter, rather than something to hide with tags or a different controller type.

### 8: companion package

Stop the example previewer with Ctrl-C. Keep the sidecar running with the same root so its records remain together.
Start the previewer from the companion package:

```sh
cd path/to/redline/previews_companion
$FLUTTER_ROOT/bin/flutter pub get
$FLUTTER_ROOT/bin/flutter widget-preview start
```

1. Find **Companion catalog** in group **Companion**. It must say `Provider: companion fake` and `Catalog ready`.
2. Comment on `Catalog ready`. The source must resolve into the dependency's `example/lib/screens.dart`, rather
   than `previews_companion/lib/catalog_preview.dart`. Inspect the saved GET record for preview ID
   `companion/lib/catalog_preview.dart#catalog`, the ancestor chain and both source maps.
3. Edit `Catalog ready` in the app's `example/lib/screens.dart`. Measure time from save to visible update without
   restarting the companion previewer. Record whether the watcher notices edits in this path dependency.
4. Change `companion fake` in the companion injector, check reload behavior, then revert both temporary edits.
   If the app edit requires a restart, distinguish dependency discovery from dependency watching in the result.

## Concerns and limits

- GetX's global registry is the largest concern. Setup/teardown is deterministic within a scope but cannot promise
  sibling isolation. Provider uses a widget scope and separate model instances instead.
- Scopes capture a scenario on mount. Ordinary hot reload may preserve injected instances; scenario/fake edits
  need the live checks above. Async teardown cannot be awaited by Flutter's synchronous `dispose()` and can overlap
  a newly mounted scope, which makes global registries particularly fragile.
- The inspector adapter mixes in `WidgetInspectorService` and owns temporary object groups, disposing them after
  every lookup. It uses the service's debug serialization, not private `_Location` types or DevTools selection.
  Hit tests depend on `RenderObject.debugCreator` in debug mode; release hit selection is not supported. Missing
  creation tracking in debug falls back to type/ancestors. Source tracking in web previews still needs proof.
  Source filtering is a simple Flutter-path heuristic,
  and wrappers from other packages may be reported as the nearest non-framework constructor.
- Normalized pins do not follow widgets after layout changes. The outline is selection-time geometry. This is a
  spike, not a persistent widget-identity scheme. The viewport must have finite width/height (annotations set it).
- PNGs use pixel ratio 1 and uploads are bounded. Polling failures are quiet so starting the sidecar later works;
  save failures are shown in the editor. No download fallback is implemented until HTTP is tested live.
- The event store assumes one writer and intact JSONL. A crash between PNG write and event append can leave an
  orphan shot. Partial/corrupt event lines currently fail a read; multi-process locking/recovery is future work.
  Resolution and reply events are store operations only, with no MCP or HTTP mutation route yet.
- Theme/locale/size scenario overrides are omitted; preview annotations supply size and matrix brightness. Fakes
  intentionally live in the example app for the requested discovery tests; the companion proves the alternate
  packaging without requiring the example to move its preview files.
- CLI tests and the web build must be rerun after the SDK startup failure is fixed. The source review and Flutter
  tests do not substitute for those two outstanding checks or for live questions 3–8.
