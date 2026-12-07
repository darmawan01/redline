import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';
import 'package:yaml/yaml.dart';

/// Prepare the package without overwriting a user's ignore rules or stamp.
String initPackage(String root, {bool companion = false, String? appRoot, bool local = false}) {
  final excluded = local ? excludeLocally(root) : null;
  final note = excluded == null ? '' : '$excluded\n';
  return note + _initPackage(root, companion: companion, appRoot: appRoot);
}

/// Hide [root] from git in this clone only, through `info/exclude`, which is
/// never committed. Returns a message, or why nothing was written.
String excludeLocally(String root) {
  final repo = _gitRepo(root);
  if (repo == null) return 'Not in a git repository; nothing excluded.';
  if (repo.relative == '.') return 'Package is the repository root; nothing excluded.';
  return _addExcludes(repo.common, ['/${repo.relative}/']);
}

/// Add [patterns], written relative to [root], to the clone's `info/exclude`.
/// Returns a message, or why nothing was written.
String addLocalExcludes(String root, List<String> patterns) {
  final repo = _gitRepo(root);
  if (repo == null) return 'Not in a git repository; nothing excluded.';
  final prefix = repo.relative == '.' ? '' : '/${repo.relative}';
  return _addExcludes(repo.common, [
    // A pattern with a slash is anchored to the repository root; a bare file
    // pattern such as *.redline.dart matches at any depth under the package.
    for (final pattern in patterns)
      pattern.startsWith('/') ? '$prefix$pattern' : prefix.isEmpty ? pattern : '$prefix/**/$pattern',
  ]);
}

({String common, String relative})? _gitRepo(String root) {
  final directory = Directory(root).absolute;
  final ProcessResult result;
  try {
    result = Process.runSync('git', ['-C', directory.path, 'rev-parse', '--path-format=absolute', '--show-toplevel', '--git-common-dir']);
  } on ProcessException {
    return null;
  }
  if (result.exitCode != 0) return null;
  final lines = (result.stdout as String).trim().split('\n');
  // rev-parse prints the resolved toplevel, so resolve the package path too
  // (macOS temp folders sit behind a /var -> /private/var link).
  final relative = p.relative(directory.resolveSymbolicLinksSync(), from: Directory(lines[0]).resolveSymbolicLinksSync());
  return (common: lines[1], relative: p.posix.joinAll(p.split(relative)));
}

String _addExcludes(String common, List<String> entries) {
  final exclude = File(p.join(common, 'info', 'exclude'));
  final text = exclude.existsSync() ? exclude.readAsStringSync() : '';
  final present = text.split(RegExp(r'\r?\n')).map((line) => line.trim()).toSet();
  final missing = entries.where((entry) => !present.contains(entry)).toList();
  if (missing.isEmpty) return '${entries.join(', ')} already in ${exclude.path}.';
  exclude.parent.createSync(recursive: true);
  exclude.writeAsStringSync('$text${text.isNotEmpty && !text.endsWith('\n') ? '\n' : ''}${missing.join('\n')}\n');
  return 'Added ${missing.join(', ')} to ${exclude.path} (this clone only; never committed).';
}

String _initPackage(String root, {bool companion = false, String? appRoot}) {
  final directory = Directory(root);
  if (!File('${directory.path}/pubspec.yaml').existsSync()) {
    throw const FormatException('Run init in a package containing pubspec.yaml');
  }
  final ignore = File('${directory.path}/.gitignore');
  final text = ignore.existsSync() ? ignore.readAsStringSync() : '';
  final lines = text.split(RegExp(r'\r?\n')).map((line) => line.trim()).toSet();
  final required = ['.redline/', if (companion) ...['pubspec_overrides.yaml', '.dart_tool/', 'build/']];
  final missing = required.where((entry) => !lines.contains(entry) && !lines.contains('/$entry')).toList();
  if (missing.isNotEmpty) ignore.writeAsStringSync('$text${text.isNotEmpty && !text.endsWith('\n') ? '\n' : ''}${missing.join('\n')}\n');
  if (companion) {
    final stamp = File('${directory.path}/lib/redline_reload.g.dart');
    if (!stamp.existsSync()) _writeStamp(stamp);
  }
  return companion ? "import 'redline_reload.g.dart';\n// Reference redlineReloadStamp in a preview so the import stays in use.\n${_assetsSnippet(directory, appRoot)}" : '.redline/ added to .gitignore';
}

String _dartString(String value) => jsonEncode(value).replaceAll(r'$', r'\$');

String _assetsSnippet(Directory companion, String? appRoot) {
  var app = File(p.join(appRoot ?? p.dirname(p.normalize(companion.absolute.path)), 'pubspec.yaml'));
  if (appRoot == null && !app.existsSync()) {
    final own = loadYaml(File(p.join(companion.path, 'pubspec.yaml')).readAsStringSync());
    final dependencies = own is Map ? own['dependencies'] : null;
    final candidates = <File>[];
    if (dependencies is Map) {
      for (final dependency in dependencies.entries) {
        final value = dependency.value;
        if (value is! Map || value['path'] is! String || ['redline', 'redline_getx'].contains(dependency.key)) continue;
        final candidate = File(p.join(companion.path, value['path'] as String, 'pubspec.yaml'));
        if (candidate.existsSync()) candidates.add(candidate);
      }
    }
    if (candidates.length == 1) app = candidates.single;
  }
  if (!app.existsSync()) return '// App pubspec not found; use redline init --companion --app <app directory> for an asset scenario.';
  final pubspec = loadYaml(app.readAsStringSync());
  if (pubspec is! Map || pubspec['name'] is! String) throw const FormatException('App pubspec needs a name');
  final flutter = pubspec['flutter'];
  final prefixes = <String>{};
  final fonts = <String>[];
  if (flutter is Map) {
    final assets = flutter['assets'];
    if (assets is List) {
      for (final entry in assets) {
        final path = entry is String ? entry : entry is Map ? entry['path'] : null;
        if (path is String && !path.startsWith('packages/')) prefixes.add(path);
      }
    }
    final families = flutter['fonts'];
    if (families is List) {
      for (final family in families) {
        if (family is! Map || family['family'] is! String || family['fonts'] is! List) continue;
        final paths = (family['fonts'] as List).whereType<Map>().map((font) => font['asset']).whereType<String>();
        fonts.add('AppFont(family: ${_dartString(family['family'] as String)}, assets: [${paths.map(_dartString).join(', ')}])');
      }
    }
  }
  return '''
// Add import 'package:redline/redline.dart'; then use this scenario in @RedlinePreview.
Scenario appAssets() => Scenario(name: 'appAssets', injectors: [
  AppAssetsInjector(
    package: ${_dartString(pubspec['name'] as String)},
    prefixes: [${prefixes.map(_dartString).join(', ')}],
    fonts: [${fonts.join(', ')}],
  ),
]);''';
}

int _lastStamp = 0;
void _writeStamp(File file) {
  final now = DateTime.now().microsecondsSinceEpoch;
  _lastStamp = now > _lastStamp ? now : _lastStamp + 1;
  file.parent.createSync(recursive: true);
  file.writeAsStringSync('// Updated by redline serve.\nconst redlineReloadStamp = "$_lastStamp";\n', flush: true);
}

/// Nudge the previewer's own package when a path dependency changes.
class ReloadWatcher {
  ReloadWatcher.fromChanges(Stream<String> changes, this.nudge, {void Function(Object)? onError}) {
    _subscriptions.add(changes.listen((path) {
      if (_closed || !path.endsWith('.dart') || File(path).absolute.uri.normalizePath() == nudge.absolute.uri.normalizePath()) return;
      _timer?.cancel();
      _timer = Timer(const Duration(milliseconds: 150), () {
        try {
          _writeStamp(nudge);
        } catch (error) {
          onError?.call(error);
        }
      });
    }, onError: (Object error) => onError?.call(error)));
  }

  factory ReloadWatcher.watch(List<Directory> directories, File nudge, {void Function(Object)? onError}) {
    for (final directory in directories) {
      if (!directory.existsSync()) throw FormatException('Watch directory not found: ${directory.path}');
    }
    final changes = StreamController<String>();
    final watcher = ReloadWatcher.fromChanges(changes.stream, nudge, onError: onError);
    try {
      // package:watcher, not Directory.watch(recursive: true): Dart does not
      // support recursive watching on Linux, so nested app edits were missed.
      final ready = <Future<void>>[];
      for (final directory in directories) {
        final directoryWatcher = DirectoryWatcher(directory.path);
        watcher._subscriptions.add(directoryWatcher.events.listen(
          (event) => changes.add(event.path),
          onError: changes.addError,
        ));
        ready.add(directoryWatcher.ready);
      }
      watcher.ready = Future.wait(ready);
    } catch (_) {
      unawaited(watcher.close());
      unawaited(changes.close());
      rethrow;
    }
    watcher._changes = changes;
    return watcher;
  }

  final File nudge;

  /// Completes once every watched directory is being observed.
  Future<void> ready = Future<void>.value();
  final _subscriptions = <StreamSubscription<dynamic>>[];
  StreamController<String>? _changes;
  Timer? _timer;
  bool _closed = false;

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    for (final subscription in _subscriptions.reversed) {
      await subscription.cancel();
    }
    await _changes?.close();
  }
}
