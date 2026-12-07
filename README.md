# redline

Comment on your Flutter widget previews, and let a coding agent fix what you marked.

redline builds on Flutter's built-in widget previewer (3.38+). It adds scenarios with fake state for GetX, Provider,
Riverpod or singletons, a tap-to-comment overlay that records the widget's source line and a screenshot, and an MCP
server that hands those comments to an agent.

0.1.0: scenarios, source-linked comments, companion reload, app assets/fonts and fresh MCP captures work.
The core preview/comment flow was verified on a real app with Flutter 3.38.7 / Dart 3.10.7; new capture and
asset behavior has automated coverage and awaits live browser checks. GetX still uses a global registry;
`Get.size` reads the window; service singletons need app injection. The [live spike results](docs/spike.md#live-results-2026-12-07-flutter-3387-flutter-widget-preview-start---web-server-headless-chrome)
explain those limits. See [the design](docs/design.md) for the wire format.

## Install

Clone this repository to `/path/to/redline`. The packages are local and are not published to pub.dev yet.
Use Dart from your Flutter SDK, and add its `bin` directory and Dart's pub-cache `bin` to PATH.

```sh
dart pub global activate --source path /path/to/redline/packages/redline_cli
```

Add `redline` to the Flutter package that owns your previews. Add `redline_getx` only if you use GetX:

```yaml
name: my_app_previews
publish_to: none
environment:
  sdk: '>=3.10.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
  my_app:
    path: ..
  redline:
    path: /path/to/redline/packages/redline
  redline_getx:
    path: /path/to/redline/packages/redline_getx
flutter:
  uses-material-design: true
```

## Companion layout

Keep preview dependencies and fakes in a separate Flutter package. Your app's pubspec stays unchanged.

```text
my_app/
  pubspec.yaml
  lib/
  previews/
    pubspec.yaml          # dependencies above; name: my_app_previews
    .gitignore            # .redline/, pubspec_overrides.yaml, .dart_tool/, build/
    lib/
      redline_reload.g.dart
      profile/
        fakes.dart
        profile_previews.dart
```

The repository's runnable examples are `example/` and `previews_companion/`.

## Five-minute quickstart

Starting with a Flutter app and the companion pubspec above, run these commands inside `my_app/previews/`:

```sh
flutter pub get
redline init --companion
```

`init` adds `.redline/` to this package's `.gitignore`. `--companion` also ignores
`pubspec_overrides.yaml`, `.dart_tool/` and `build/`, creates `lib/redline_reload.g.dart` without overwriting
an existing file, and prints the import and an app-assets scenario to paste into a preview. It reads the app's
pubspec at `..`, or its single app path dependency; use `--app <dir>` for another layout.
To try redline on an app without committing the companion, add `--local`: it lists the companion folder in
the clone's `.git/info/exclude`, which git never commits, so `git status` stays clean for that clone only.
For previews in a subdirectory, adjust the relative import. Create `lib/hello_preview.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:redline/redline.dart';
import 'redline_reload.g.dart';

Scenario helloState() => const Scenario(name: 'hello');

@RedlinePreview(
  name: 'Hello',
  previewId: 'lib/hello_preview.dart#hello',
  scenario: helloState,
)
Widget hello() {
  assert(redlineReloadStamp.isNotEmpty);
  return const Material(child: Center(child: Text('Hello preview')));
}
```

Start the previewer and sidecar together, still inside the companion:

```sh
redline preview
```

`preview` reads the app at `..` (set `--app <dir>` for another layout), merges its dependency overrides with the
companion's overrides, and writes `pubspec_overrides.yaml` in the companion and Flutter's generated scaffold.
The companion's overrides win. Relative path overrides are resolved from the package that declared them.
It copies the app's `pubspec.lock` if the companion has none, then runs `flutter pub get`. Use `--seed-lock` to
copy the app lock again. Keep the app lockfile up to date before starting.

For a headless server or a specific Flutter SDK:

```sh
redline preview --web-server --flutter /path/to/flutter/bin/flutter
```

Extra previewer arguments go after `--`, for example `redline preview -- --verbose`.
The sidecar defaults to port 7878 (`--port` changes it); `--no-sidecar` skips it when one is already running.
The bundled browser overlay connects to `127.0.0.1:7878`; keep that port for the standard preview workflow.
Ctrl-C stops the previewer, reload watcher and sidecar. The private `.dart_tool/redline/tmp` folder is emptied
at startup and polled for new scaffolds throughout the session.

Open the **Preview URL** it prints. Toggle comment mode, tap the text, write a note and save. A numbered pin appears.
The sidecar stores records and PNGs in `previews/.redline/` and the overlay polls for replies every two seconds.
Saving an app Dart file now updates the generated companion stamp after about 150ms; that edit triggers the
previewer's own watcher. If the stamp is missing, `preview` warns and skips the reload watch; run
`redline init --companion` and import the stamp as shown above. For additional path dependencies, the lower-level
`redline serve --root . --watch ../lib --watch <dir> --nudge lib/redline_reload.g.dart` remains available.
Use it with `redline preview --no-sidecar`. Paths for `serve` are relative to the shell's working directory;
`--root` chooses the comment store only. `--watch` requires `--nudge`, and vice versa.

### Previews inside the app, nothing committed

To try redline on an app without a companion package or any change git would commit, put previews in files
ending in `.redline.dart` next to the widgets, and run this in the app folder:

```sh
redline preview --in-app
```

```dart
// lib/widgets/inbox_badge.redline.dart
import 'package:flutter/material.dart';
import 'package:redline/redline.dart';
import 'inbox_badge.dart';

Scenario plain() => const Scenario(name: 'plain');

@RedlinePreview(previewId: 'lib/widgets/inbox_badge.redline.dart#seven', scenario: plain, size: Size(390, 120))
Widget inboxSeven() => Material(child: Center(child: InboxBadge(count: 7)));
```

For the session it writes an app-root `pubspec_overrides.yaml` holding the app's own dependency overrides plus
`redline` and `redline_getx`. An override adds a package the app does not list, so `pubspec.yaml` is never edited.
That file replaces the pubspec's overrides rather than adding to them, which is why the app's overrides are copied.
redline comes from this repository's `v0.1.0` tag; `--redline <checkout>` uses a local clone instead.

`flutter pub get` rewrites the tracked `pubspec.lock`, so the lock is saved at startup and written back byte for
byte when the session stops; a lock left changed by a session that did not stop cleanly is restored next time.
It adds `/pubspec_overrides.yaml`, `/.redline/` and `*.redline.dart` to the clone's `.git/info/exclude`, which
git never commits, so `git status` stays clean. A `pubspec_overrides.yaml` that redline did not write stops it.
The previewer watches the app itself here, so no reload stamp is needed. It also scans packages under the app,
such as a `previews/` companion; those are added to the scaffold's overrides so both kinds load together.

Between sessions `package:redline` is not resolvable, so the IDE and `flutter analyze` report errors in the
`.redline.dart` files. Delete them when you are done, or keep a companion package for previews you keep.

Connect a coding agent to the **same absolute store root**. For Claude Code:

```sh
claude mcp add --transport stdio redline -- redline mcp --root /absolute/path/my_app/previews
```

For Codex, add this to `~/.codex/config.toml`:

```toml
[mcp_servers.redline]
command = "/absolute/path/to/redline"
args = ["mcp", "--root", "/absolute/path/my_app/previews"]
```

Use the executable path from your pub-cache `bin` directory if the agent does not inherit your PATH.
Client setup references: [Claude Code](https://code.claude.com/docs/en/mcp),
[Codex](https://developers.openai.com/codex/mcp).

MCP tool calls need approval in non-interactive Codex runs. Configure the runner's tool approvals before
starting an unattended comment loop; a configured server alone does not approve its calls.

Ask the agent to list open comments, inspect a comment and screenshot, edit the app, and resolve it with a note.
The tools are `list_comments(status?, preview?)` (open by default, newest first), `get_comment(id)`,
`reply(id, note)`, `resolve(id, note, status)` where status is `fixed` or `wontfix`, and
`capture(previewId, timeoutSeconds=15)`. Capture waits for a visible browser preview to answer and returns
a fresh content-only PNG. Keep `redline preview` running, wait for reload, inspect the new capture, then resolve.
MCP reads/replies through the shared store; capture reaches the separate sidecar over HTTP. Set
`redline mcp --root <absolute companion path> --sidecar http://127.0.0.1:7878` when configuring the server
(change the URL for a custom sidecar port). A missing/hidden preview produces timeout guidance after 15s.

### Claude Code plugin

Install the included plugin through this checkout's local marketplace:

```sh
claude plugin marketplace add /absolute/path/to/redline
claude plugin install redline@redline
```

Or use this repository directly:

```sh
claude plugin marketplace add darmawan01/redline
claude plugin install redline@redline
```

For one session, `claude --plugin-dir /absolute/path/to/redline/claude-plugin` loads the plugin without installing.
The plugin adds the redline MCP server and `/redline:redline-comments` skill. Install the `redline` executable
on PATH first. Its `.mcp.json` uses `${CLAUDE_PROJECT_DIR}` for the store root. For a companion store, set
the `--root` argument in `claude-plugin/.mcp.json` to the companion's absolute path before local installation,
or use the explicit `claude mcp add` setup above and the bundled skill as your workflow. Use one redline
MCP connection for that store. Also set `--sidecar` when using a custom port.

The manifest, root-level `.mcp.json`, skill layout and project-directory substitution follow the
[public plugin reference](https://code.claude.com/docs/en/plugins/manifest-reference).
Both plugin and marketplace were checked with `claude plugin validate`; install sources follow
the [installation guide](https://code.claude.com/docs/en/plugins/install).

## Scenarios

A scenario is a named list of injectors. Its factory must be a public top-level function so the preview generator
can reconstruct the annotation. `RedlineScope` runs `setUp` before mounting the screen, applies each injector's
`wrap`, calls `beforeBuild` at the content boundary before the screen builds, and runs `tearDown` in reverse
order on disposal. This also handles wrappers such as Navigator that defer their children's builds.
Async setup is supported. Instances live for the scope's lifetime; changing fake initialization during hot reload
may require remounting the preview. Size and brightness belong to the annotation; theme and locale can be supplied
by an injector wrapper. `RedlineMatrix(first:, second:, previewId:)` expands two scenarios across light and dark.

Compact widgets such as chat bubbles may stretch to fill a preview's height. Give the annotation a finite
`size: Size(390, 140)` and use `Scenario(name: 'bubble', alignTop: true)` to wrap content in
`Align(alignment: Alignment.topCenter)`. This gives the child loose constraints while keeping the capture
at the annotation's full size.

### App assets and fonts

When a companion depends on the app, Flutter bundles declared app assets under `packages/<app>/...`.
Keep app widgets' original paths and add this injector to the scenario:

```dart
Scenario appAssets() => Scenario(name: 'assets', alignTop: true, injectors: [
  AppAssetsInjector(package: 'my_app', prefixes: ['assets/', 'images/'], fonts: [
    AppFont(family: 'My Font', assets: ['assets/fonts/regular.ttf', 'assets/fonts/bold.ttf']),
  ]),
]);
```

`Image.asset`, context-configured `AssetImage`, and widgets that use `DefaultAssetBundle.of(context)`
resolve matching keys to the app package, then fall back to the original key. Package-prefixed keys stay as
they are; density variants are preserved. SVG widgets work when their loader uses the inherited bundle;
pass `DefaultAssetBundle.of(context)` explicitly if their API needs it. Direct `rootBundle.load` calls,
explicitly supplied bundles and image providers resolved without a widget context bypass the injector.
Use a context bundle or an explicit `packages/<app>/...` path in those cases.

Fonts load once per family per process under the app's original family name. List every weight/style file
for a family. Conflicting families in different previews share Flutter's global font registration; font
edits need a restart. Fonts still need a `TextStyle(fontFamily: ...)` or the app theme; this injector does
not supply the app's theme. `init --companion` prints the families and asset prefixes from the app pubspec.
See [the bundled example and Flutter source findings](docs/assets.md).

### GetX

```dart
Scenario profileEmpty() => Scenario(name: 'empty', injectors: [
  GetxInjector<ProfileController>(() => FakeProfileController.empty()),
  GetxContextInjector(theme: ThemeData.light()),
]);
```

Create the fake with the factory; the adapter handles GetX registration. It creates one instance per scope and
replaces a `Get.create` factory before the scope's subtree builds. This factory registration does not close a
sibling's controller when switched. `onInit` runs once when first found; scope teardown runs `onClose` once and
removes the registration only when it still points at that scope's instance. GetX 4.7.x `Get.put` alone cannot
replace a registered value. Do not register additional app bindings for the same type/tag inside the preview.

Add `GetxContextInjector` when widgets use `Get.context`, `Get.theme`, `Get.textTheme` (including text-style
extensions), `Get.isDarkMode` or `Get.mediaQuery` in build. It mounts a scope-owned Navigator under the supplied
`ThemeData` and reasserts that Navigator's key as GetX's root key before the content builds. Omit `theme:` to inherit
the preview's Theme; pass your app's light/dark theme to match it exactly. It needs no `GetMaterialApp` or app startup.
The two 390×110 **GetX theme** previews in `example/lib/previews/screen_previews.dart` demonstrate a text-style
extension on `Get.textTheme`. The helper restores a surviving scope's key (or the original host key) on teardown.

`Get.size`, `Get.width` and `Get.height` remain unsupported for preview sizing: they read the Flutter view/window,
not the preview's MediaQuery. Use `MediaQuery.sizeOf(context)`; supplying a theme context does not change that.

**Limit:** GetX still has one global registry and root navigator key. Code that calls `Get.find` or the context/theme
getters later from a timer, callback, or a descendant rebuild that bypasses the scope's content boundary can see
another preview's instance or theme. This helper does not provide concurrent global context isolation. Hold the injected
controller in the widget, as `GetBuilder`/`Obx` consumers normally do. If the screen needs repeated global lookups,
mount **one GetX preview at a time**, or refactor to constructor/scoped injection. Use the previewer's filters only
if they unmount other cards; otherwise remove or disable the other GetX preview annotations for that session.
redline does not provide a focus-mode UI. `tag:` is available for apps that already use tagged lookups.

### Provider

Provider needs no redline adapter. Supply a normal widget scope, and dispose the model you created:

```dart
class CatalogInjector extends Injector {
  late CatalogModel model;
  @override
  void setUp() { model = FakeCatalogModel.empty(); }
  @override
  Widget wrap(Widget child) => ChangeNotifierProvider<CatalogModel>.value(
    value: model, child: child,
  );
  @override
  void tearDown() { model.dispose(); }
}

Scenario catalogEmpty() => Scenario(name: 'empty', injectors: [CatalogInjector()]);
```

### Riverpod

Use your provider's override API inside a `ProviderScope`. For a simple `Provider<ProfileRepository>`:

```dart
class RepositoryInjector extends Injector {
  late ProfileRepository repository;
  @override
  void setUp() { repository = FakeProfileRepository.empty(); }
  @override
  Widget wrap(Widget child) => ProviderScope(
    overrides: [profileRepositoryProvider.overrideWithValue(repository)],
    child: child,
  );
  @override
  void tearDown() { repository.dispose(); }
}
```

Adapt disposal to the interface you own; notifier providers can use `overrideWith` to create a fake notifier.
Provider and Riverpod widget scopes keep siblings separate without a global-registry adapter.

## What an app needs to fit

- A screen can build without booting the app. Inject controllers, repositories and state through constructors,
  GetX, Provider or Riverpod rather than constructing live services in `build` or field initializers.
- Controllers depend on replaceable interfaces. Scenarios can construct empty, loading, data and error states
  as plain data, with no network login or database startup.
- Widgets run on Flutter web. Put storage, platform channels, sound and other native side effects behind
  injectable interfaces and supply web-safe fakes. A native import that cannot compile for web also needs separation.
- Use finite preview dimensions. Debug creation tracking supplies source locations and user-created ancestors;
  without it comments retain widget type and geometry. PNGs capture preview content, excluding the overlay.
- Use `MediaQuery.sizeOf(context)` instead of `Get.size`, `Get.width` or `Get.height`. GetX reads the view/window
  rather than preview constraints; those getters can throw in a previewer with multiple views.

Hot reload clears the selection outline and editor. Saved pins retain normalized widget boxes from comment time,
so they can drift after layout changes; they do not track widget identity. Older tap-anchor records still render.
The tooltip shows status and the latest reply or resolution note. Fresh agent-triggered capture is available through MCP.

The HTTP server binds to `127.0.0.1:7878`, accepts localhost HTTP origins and limits uploads to 8 MiB. HTTP and MCP
lock the append-only event log for reads and writes. A crash can leave an orphan PNG; damaged JSONL needs manual
repair. This is local tooling with no hosted account or service.
