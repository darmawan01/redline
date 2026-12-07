import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'reload.dart';
import 'server.dart';
import 'store.dart';

class PreviewException implements Exception {
  const PreviewException(this.message);
  final String message;
  @override
  String toString() => message;
}

class PreviewOptions {
  String app = '..';
  int port = 7878;
  String flutter = 'flutter';
  bool webServer = false;
  bool sidecar = true;
  bool seedLock = false;
  List<String> extraArgs = [];

  static PreviewOptions parse(List<String> arguments) {
    final options = PreviewOptions();
    for (var i = 0; i < arguments.length; i++) {
      final option = arguments[i];
      if (option == '--') {
        options.extraArgs = arguments.sublist(i + 1);
        break;
      }
      switch (option) {
        case '--web-server': options.webServer = true;
        case '--no-sidecar': options.sidecar = false;
        case '--seed-lock': options.seedLock = true;
        case '--app' || '--port' || '--flutter':
          if (++i >= arguments.length || arguments[i].startsWith('--')) {
            throw FormatException('Missing value for $option');
          }
          final value = arguments[i];
          switch (option) {
            case '--app': options.app = value;
            case '--flutter': options.flutter = value;
            case '--port':
              final port = int.tryParse(value);
              if (port == null || port < 0 || port > 65535) {
                throw const FormatException('Invalid port');
              }
              options.port = port;
          }
        default: throw FormatException('Unknown preview option: $option');
      }
    }
    return options;
  }
}

/// Resolve path overrides at their source, since the scaffold lives elsewhere.
Map<String, dynamic> _readOverrides(Directory package) {
  final file = File(p.join(package.path, 'pubspec.yaml'));
  final pubspec = loadYaml(file.readAsStringSync());
  if (pubspec is! Map) throw FormatException('Expected a YAML map in ${file.path}');
  final overrides = pubspec['dependency_overrides'];
  if (overrides == null) return {};
  if (overrides is! Map) throw FormatException('Expected dependency_overrides map in ${file.path}');
  // JSON conversion also removes YamlMap/YamlList wrappers, retaining scalars.
  final result = Map<String, dynamic>.from(jsonDecode(jsonEncode(overrides)) as Map);
  for (final value in result.values) {
    if (value is Map && value['path'] is String) {
      value['path'] = p.normalize(p.absolute(p.join(package.path, value['path'] as String)));
    }
  }
  return result;
}

Map<String, dynamic> mergePreviewOverrides(Directory app, Directory companion) => {
  ..._readOverrides(app),
  ..._readOverrides(companion),
};

/// JSON flow values are YAML too; quoting every scalar preserves strings such
/// as "yes", version numbers, refs and URLs without a second YAML dependency.
String _overridesYaml(Map<String, dynamic> overrides) {
  if (overrides.isEmpty) return 'dependency_overrides: {}\n';
  return 'dependency_overrides:\n${overrides.entries.map((entry) => '  ${jsonEncode(entry.key)}: ${jsonEncode(entry.value)}').join('\n')}\n';
}

File writePreviewOverrides(Directory directory, Map<String, dynamic> overrides) {
  final file = File(p.join(directory.path, 'pubspec_overrides.yaml'));
  file.writeAsStringSync(_overridesYaml(overrides), flush: true);
  return file;
}

/// Poll before starting Flutter, then keep repairing scaffolds for the session.
/// Synchronous writes keep each scan and its writes within the same event turn.
class ScaffoldWatcher {
  ScaffoldWatcher(this.root, this.overrides, {
    required this.onError,
    this.onFound,
    Duration timeout = const Duration(seconds: 120),
  }) {
    _deadline = Timer(timeout, () {
      close();
      onError(const PreviewException(
          'No widget preview scaffold appeared within 120s under TMPDIR. '
          'Check the Flutter previewer output and SDK version.'));
    });
    _poll = Timer.periodic(const Duration(milliseconds: 50), (_) => _scan());
    _scan();
  }

  final Directory root;
  final Map<String, dynamic> overrides;
  final void Function(Object) onError;
  final void Function(Directory)? onFound;
  Timer? _poll;
  Timer? _deadline;

  void _scan() {
    try {
      if (!root.existsSync()) return;
      for (final tools in root.listSync(followLinks: false).whereType<Directory>()) {
        if (!p.basename(tools.path).startsWith('flutter_tools.')) continue;
        for (final scaffold in tools.listSync(followLinks: false).whereType<Directory>()) {
          if (!p.basename(scaffold.path).startsWith('widget_preview_scaffold')) continue;
          final file = File(p.join(scaffold.path, 'pubspec_overrides.yaml'));
          final yaml = _overridesYaml(overrides);
          if (!file.existsSync() || file.readAsStringSync() != yaml) {
            writePreviewOverrides(scaffold, overrides);
            onFound?.call(scaffold);
          }
          _deadline?.cancel();
        }
      }
    } on FileSystemException catch (error) {
      // Flutter can delete a scaffold between listing and writing. The next
      // scan handles its replacement; other filesystem errors must surface.
      if (error.osError?.errorCode == 2) return;
      close();
      onError(error);
    } catch (error) {
      close();
      onError(error);
    }
  }

  void close() {
    _poll?.cancel();
    _deadline?.cancel();
  }
}

abstract interface class PreviewChild {
  Stream<List<int>> get stdout;
  Stream<List<int>> get stderr;
  Future<int> get exitCode;
  bool kill(ProcessSignal signal);
}

abstract interface class PreviewProcessLauncher {
  Future<PreviewChild> start(String executable, List<String> arguments,
      {required String workingDirectory, Map<String, String> environment = const {}});
}

class SystemPreviewProcessLauncher implements PreviewProcessLauncher {
  const SystemPreviewProcessLauncher();
  @override
  Future<PreviewChild> start(String executable, List<String> arguments,
      {required String workingDirectory, Map<String, String> environment = const {}}) async =>
      _SystemChild(await Process.start(executable, arguments,
          workingDirectory: workingDirectory, environment: environment));
}

class _SystemChild implements PreviewChild {
  _SystemChild(this.process);
  final Process process;
  @override
  Stream<List<int>> get stdout => process.stdout;
  @override
  Stream<List<int>> get stderr => process.stderr;
  @override
  Future<int> get exitCode => process.exitCode;
  @override
  bool kill(ProcessSignal signal) => process.kill(signal);
}

Future<void> _stopChild(PreviewChild child) async {
  child.kill(ProcessSignal.sigterm);
  try {
    await child.exitCode.timeout(const Duration(seconds: 5));
  } on TimeoutException {
    child.kill(ProcessSignal.sigkill);
    await child.exitCode;
  }
}

void _previewLine(String line, void Function(String) output) {
  // Flutter exposes the app URL in machine mode after Chrome connects. A
  // web-server launch also prints its serving URL before a browser connects.
  try {
    final events = jsonDecode(line);
    if (events is List) {
      for (final event in events.whereType<Map>()) {
        final params = event['params'];
        if (params is! Map) continue;
        if (event['event'] == 'widget_preview.started' && params['url'] is String) {
          output('Preview URL: ${params['url']}');
        } else if (event['event'] == 'widget_preview.logMessage' && params['message'] is String) {
          _previewLine(params['message'] as String, output);
        }
      }
      return;
    }
  } on FormatException { /* Plain output from Flutter or a subprocess. */ }
  output(line);
  final serving = RegExp(r'(?:is being served at|Serving at)\s+(https?://\S+)', caseSensitive: false).firstMatch(line);
  if (serving != null) output('Preview URL: ${serving.group(1)}');
}

Future<int> runPreview(PreviewOptions options, {
  Directory? companion,
  PreviewProcessLauncher launcher = const SystemPreviewProcessLauncher(),
  Stream<ProcessSignal>? signals,
  void Function(String)? log,
}) async {
  final void Function(String) output = log ?? (line) => stdout.writeln(line);
  companion = (companion ?? Directory.current).absolute;
  final app = Directory(p.normalize(p.join(companion.path, options.app)));
  final overrides = mergePreviewOverrides(app, companion);
  final file = writePreviewOverrides(companion, overrides);
  output('Wrote ${file.path} (${overrides.length} dependency overrides; companion wins).');
  final lock = File(p.join(companion.path, 'pubspec.lock'));
  if (options.seedLock || !lock.existsSync()) {
    final source = File(p.join(app.path, 'pubspec.lock'));
    if (!source.existsSync()) {
      throw PreviewException('App lockfile not found: ${source.path}. Run flutter pub get in the app first.');
    }
    source.copySync(lock.path);
    output('Seeded ${lock.path} from ${source.path}.');
  } else {
    output('Kept existing ${lock.path}. Use --seed-lock to copy the app lock again.');
  }

  final stop = Completer<void>();
  void requestStop(ProcessSignal _) { if (!stop.isCompleted) stop.complete(); }
  final subscriptions = <StreamSubscription<ProcessSignal>>[];
  if (signals != null) {
    subscriptions.add(signals.listen(requestStop));
  } else {
    subscriptions.add(ProcessSignal.sigint.watch().listen(requestStop));
    subscriptions.add(ProcessSignal.sigterm.watch().listen(requestStop));
  }
  PreviewChild? child;
  HttpServer? server;
  ReloadWatcher? reload;
  ScaffoldWatcher? scaffolds;
  Future<void>? launching;
  final streamTasks = <Future<void>>[];
  void streamOutput(PreviewChild process, {bool preview = false}) {
    for (final stream in [process.stdout, process.stderr]) {
      streamTasks.add(stream.transform(utf8.decoder).transform(const LineSplitter()).forEach((line) {
        if (preview) {
          _previewLine(line, output);
        } else {
          output(line);
        }
      }));
    }
  }
  try {
    if (stop.isCompleted) return 130;
    output('Running ${options.flutter} pub get in ${companion.path}');
    child = await launcher.start(options.flutter, ['pub', 'get'], workingDirectory: companion.path);
    streamOutput(child);
    final pubCode = await Future.any([child.exitCode, stop.future.then((_) => 130)]);
    if (stop.isCompleted) return 130;
    await Future.wait(streamTasks);
    streamTasks.clear();
    if (pubCode != 0) throw PreviewException('flutter pub get failed (exit $pubCode).');
    child = null;
    output('flutter pub get completed.');

    final temp = Directory(p.join(companion.path, '.dart_tool', 'redline', 'tmp'));
    if (temp.existsSync()) temp.deleteSync(recursive: true);
    temp.createSync(recursive: true);
    output('Using private TMPDIR: ${temp.path}');
    if (options.sidecar) {
      server = await serve(CommentStore(companion.path), port: options.port);
      output('redline listening on http://127.0.0.1:${server.port} (root: ${companion.path})');
    }
    final nudge = File(p.join(companion.path, 'lib', 'redline_reload.g.dart'));
    if (nudge.existsSync()) {
      final source = Directory(p.join(app.path, 'lib'));
      reload = ReloadWatcher.watch([source], nudge, onError: (error) => output('Reload watcher: $error'));
      output('Watching ${source.path} for app edits.');
    } else {
      output('Warning: ${nudge.path} is missing; reload watch skipped. Run redline init --companion.');
    }
    final failure = Completer<int>();
    scaffolds = ScaffoldWatcher(temp, overrides,
        onError: failure.completeError,
        onFound: (directory) => output('Wrote scaffold overrides: ${directory.path}/pubspec_overrides.yaml'));
    // Attach the error handler before spawning, which can itself take time.
    launching = (() async {
      child = await launcher.start(options.flutter,
          ['widget-preview', 'start', '--machine', if (options.webServer) '--web-server', ...options.extraArgs],
          workingDirectory: companion!.path, environment: {'TMPDIR': temp.path});
      streamOutput(child!, preview: true);
    })();
    final result = Future.any([
      failure.future,
      stop.future.then((_) => 130),
      launching.then((_) => child!.exitCode),
    ]);
    return await result;
  } finally {
    scaffolds?.close();
    // A signal can arrive while Process.start is pending. Wait for the handle
    // before cleanup so that the newly spawned process cannot escape shutdown.
    try { await launching; } catch (_) { /* Reported by the result future. */ }
    await reload?.close();
    await server?.close(force: true);
    if (child != null) await _stopChild(child!);
    await Future.wait(streamTasks);
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
  }
}
