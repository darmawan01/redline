import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:redline_cli/redline_cli.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('redline_preview_'));
  tearDown(() => root.deleteSync(recursive: true));

  test('preview parses defaults, flags and arguments after the separator', () {
    final defaults = PreviewOptions.parse([]);
    expect(defaults.app, '..');
    expect(defaults.port, 7878);
    expect(defaults.flutter, 'flutter');
    expect(defaults.sidecar, isTrue);
    final options = PreviewOptions.parse([
      '--app', '../app', '--port', '9000', '--flutter', '/sdk/flutter',
      '--web-server', '--no-sidecar', '--seed-lock', '--', '--port', '5555',
    ]);
    expect(options.app, '../app');
    expect(options.port, 9000);
    expect(options.flutter, '/sdk/flutter');
    expect(options.webServer, isTrue);
    expect(options.sidecar, isFalse);
    expect(options.seedLock, isTrue);
    expect(options.extraArgs, ['--port', '5555']);
  });

  test('preview rejects invalid arguments', () {
    for (final args in [
      ['--app'], ['--port', 'abc'], ['--port', '-1'],
      ['--port', '65536'], ['--unknown'], ['extra'],
      ['--redline', '/r'], ['--in-app', '--seed-lock'], ['--in-app', '--redline'],
    ]) {
      expect(() => PreviewOptions.parse(args), throwsFormatException);
    }
  });

  test('merges companion overrides over app and writes lossless YAML', () {
    final app = Directory('${root.path}/app')..createSync();
    final companion = Directory('${root.path}/previews')..createSync();
    File('${app.path}/pubspec.yaml').writeAsStringSync('''
name: app
dependency_overrides:
  fork:
    git:
      url: https://example.com/fork.git
      ref: "yes"
      path: packages/fork
  local:
    path: ../local
  shared: "1.2.3"
''');
    File('${companion.path}/pubspec.yaml').writeAsStringSync('''
name: previews
dependency_overrides:
  shared: "2.0.0"
  own:
    path: ./own
''');
    final overrides = mergePreviewOverrides(app, companion);
    final output = writePreviewOverrides(companion, overrides);
    final decoded = loadYaml(output.readAsStringSync())['dependency_overrides'];
    expect(decoded['shared'], '2.0.0');
    expect(decoded['fork']['git']['ref'], 'yes');
    expect(decoded['fork']['git']['path'], 'packages/fork');
    expect(decoded['local']['path'], '${root.path}/local');
    expect(decoded['own']['path'], '${companion.path}/own');
  });

  test('in-app overrides keep the app overrides, add redline and nested packages', () {
    final app = Directory('${root.path}/app')..createSync();
    File('${app.path}/pubspec.yaml').writeAsStringSync('''
name: app
dependency_overrides:
  fork:
    path: ../fork
''');
    final nested = Directory('${app.path}/previews')..createSync();
    File('${nested.path}/pubspec.yaml').writeAsStringSync('name: app_previews\n');
    Directory('${app.path}/build/x').createSync(recursive: true);
    File('${app.path}/build/x/pubspec.yaml').writeAsStringSync('name: ignored\n');
    final local = inAppOverrides(app, '/src/redline');
    expect(local['fork'], {'path': '${root.path}/fork'});
    expect(local['redline'], {'path': '/src/redline/packages/redline'});
    expect(local['redline_getx'], {'path': '/src/redline/packages/redline_getx'});
    final git = inAppOverrides(app, null)['redline_getx'] as Map;
    expect(git['git'], {'url': redlineGitUrl, 'path': 'packages/redline_getx', 'ref': redlineGitRef});
    expect(nestedPackageOverrides(app), {'app_previews': {'path': nested.path}});
  });

  test('in-app session writes overrides, then restores the lock exactly', () async {
    final app = Directory('${root.path}/app')..createSync();
    expect(Process.runSync('git', ['init', '-q', app.path]).exitCode, 0);
    File('${app.path}/pubspec.yaml').writeAsStringSync('name: app\n');
    final lock = File('${app.path}/pubspec.lock')..writeAsStringSync('original lock\n');
    final overridesFile = File('${app.path}/pubspec_overrides.yaml');
    final launcher = FakeLauncher(onStart: (arguments) {
      if (arguments.first != 'pub') return;
      // pub get rewrites the tracked lock while the session runs.
      expect(overridesFile.readAsStringSync(), startsWith(inAppMarker));
      lock.writeAsStringSync('changed lock\n');
    });
    final messages = <String>[];
    final signals = StreamController<ProcessSignal>();
    final result = await runPreview(PreviewOptions.parse(['--in-app', '--no-sidecar', '--redline', '/src/redline']),
        companion: app, launcher: launcher, signals: signals.stream, log: messages.add);
    await signals.close();
    expect(result, 0);
    expect(launcher.calls.map((call) => call.$2.first), ['pub', 'widget-preview']);
    expect(overridesFile.existsSync(), isFalse);
    expect(lock.readAsStringSync(), 'original lock\n');
    expect(File('${app.path}/.dart_tool/redline/pubspec.lock.orig').existsSync(), isFalse);
    expect(messages.join('\n'), isNot(contains('redline_reload.g.dart')));
    final exclude = File('${app.path}/.git/info/exclude').readAsLinesSync();
    expect(exclude, containsAll(['/pubspec_overrides.yaml', '/.redline/', '*.redline.dart']));
    expect(Process.runSync('git', ['-C', app.path, 'status', '--porcelain', '--', 'pubspec_overrides.yaml', 'lib/a.redline.dart']).stdout, isEmpty);
  });

  test('in-app refuses a pubspec_overrides.yaml that redline did not write', () async {
    final app = Directory('${root.path}/app')..createSync();
    File('${app.path}/pubspec.yaml').writeAsStringSync('name: app\n');
    final own = File('${app.path}/pubspec_overrides.yaml')..writeAsStringSync('dependency_overrides: {}\n');
    final launcher = FakeLauncher();
    await expectLater(runPreview(PreviewOptions.parse(['--in-app', '--no-sidecar']),
        companion: app, launcher: launcher, signals: const Stream.empty(), log: (_) {}),
        throwsA(isA<PreviewException>()));
    expect(launcher.calls, isEmpty);
    expect(own.readAsStringSync(), 'dependency_overrides: {}\n');
  });

  test('in-app restores a lock left changed by a session that did not stop', () {
    final app = Directory('${root.path}/app')..createSync();
    File('${app.path}/pubspec.yaml').writeAsStringSync('name: app\n');
    final lock = File('${app.path}/pubspec.lock')
      ..writeAsStringSync('packages:\n  redline:\n    dependency: "direct overridden"\n');
    File('${app.path}/.dart_tool/redline/pubspec.lock.orig')
      ..createSync(recursive: true)
      ..writeAsStringSync('true original\n');
    final messages = <String>[];
    final restore = prepareInApp(app, {}, messages.add);
    expect(messages.first, contains('left changed by an earlier session'));
    lock.writeAsStringSync('changed again\n');
    restore();
    expect(lock.readAsStringSync(), 'true original\n');
  });

  test('missing overrides produce an empty YAML map', () {
    File('${root.path}/pubspec.yaml').writeAsStringSync('name: app\n');
    final output = writePreviewOverrides(root, mergePreviewOverrides(root, root));
    expect(loadYaml(output.readAsStringSync())['dependency_overrides'], isEmpty);
  });

  test('poller writes only matching scaffolds and repairs recreation', () async {
    final found = Completer<void>();
    final watcher = ScaffoldWatcher(root, {'fork': '1.0.0'},
        onFound: (_) { if (!found.isCompleted) found.complete(); },
        onError: (error) => fail('$error'));
    try {
      final unrelated = Directory('${root.path}/other/widget_preview_scaffold')
        ..createSync(recursive: true);
      final scaffold = Directory('${root.path}/flutter_tools.abc/widget_preview_scaffold.xyz')
        ..createSync(recursive: true);
      await found.future.timeout(const Duration(seconds: 2));
      expect(File('${unrelated.path}/pubspec_overrides.yaml').existsSync(), isFalse);
      final output = File('${scaffold.path}/pubspec_overrides.yaml');
      expect(loadYaml(output.readAsStringSync())['dependency_overrides']['fork'], '1.0.0');
      scaffold.deleteSync(recursive: true);
      scaffold.createSync();
      await waitFor(() => output.existsSync());
      expect(loadYaml(output.readAsStringSync())['dependency_overrides']['fork'], '1.0.0');
    } finally {
      watcher.close();
    }
  });

  test('poller times out clearly and stops on close', () async {
    final error = Completer<Object>();
    final watcher = ScaffoldWatcher(root, {},
        timeout: const Duration(milliseconds: 100), onError: error.complete);
    expect(await error.future, isA<PreviewException>());
    watcher.close();
    final scaffold = Directory('${root.path}/flutter_tools.abc/widget_preview_scaffold')
      ..createSync(recursive: true);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(File('${scaffold.path}/pubspec_overrides.yaml').existsSync(), isFalse);
  });

  test('preview seeds lock, runs pub then preview with private TMPDIR', () async {
    final app = Directory('${root.path}/app')..createSync();
    final companion = Directory('${app.path}/previews')..createSync();
    File('${app.path}/pubspec.yaml').writeAsStringSync('name: app\n');
    File('${app.path}/pubspec.lock').writeAsStringSync('app lock');
    File('${companion.path}/pubspec.yaml').writeAsStringSync('name: previews\n');
    final temp = Directory('${companion.path}/.dart_tool/redline/tmp')..createSync(recursive: true);
    File('${temp.path}/stale').writeAsStringSync('old');
    final launcher = FakeLauncher();
    final messages = <String>[];
    final signals = StreamController<ProcessSignal>();
    final result = await runPreview(
      PreviewOptions.parse(['--no-sidecar', '--web-server', '--', '--verbose']),
      companion: companion, launcher: launcher, signals: signals.stream,
      log: messages.add,
    );
    await signals.close();
    expect(result, 0);
    expect(File('${companion.path}/pubspec.lock').readAsStringSync(), 'app lock');
    expect(File('${temp.path}/stale').existsSync(), isFalse);
    expect(launcher.calls[0].$2, ['pub', 'get']);
    expect(launcher.calls[1].$2, ['widget-preview', 'start', '--machine', '--web-server', '--verbose']);
    expect(launcher.calls[1].$3['TMPDIR'], temp.path);
    expect(messages.join('\n'), contains('Preview URL: http://localhost:1234'));
  });

  test('preview preserves an existing lock unless seed-lock is requested', () async {
    final (app, companion) = createPackages(root);
    final lock = File('${companion.path}/pubspec.lock')..writeAsStringSync('companion lock');
    final signals = StreamController<ProcessSignal>.broadcast();
    try {
      await runPreview(PreviewOptions.parse(['--no-sidecar']), companion: companion,
          launcher: FakeLauncher(), signals: signals.stream, log: (_) {});
      expect(lock.readAsStringSync(), 'companion lock');
      await runPreview(PreviewOptions.parse(['--no-sidecar', '--seed-lock']), companion: companion,
          launcher: FakeLauncher(), signals: signals.stream, log: (_) {});
      expect(lock.readAsStringSync(), File('${app.path}/pubspec.lock').readAsStringSync());
    } finally {
      await signals.close();
    }
  });

  test('preview reports the app URL from machine events and streams logs', () async {
    final (_, companion) = createPackages(root);
    final events = [
      jsonEncode([{'event': 'widget_preview.logMessage', 'params': {'message': 'Compiling previews'}}]),
      'The Dart VM service is available at: http://127.0.0.1:9999/debug/',
      jsonEncode([{'event': 'widget_preview.started', 'params': {'url': 'http://localhost:4321/'}}]),
    ].join('\n');
    final messages = <String>[];
    final signals = StreamController<ProcessSignal>();
    await runPreview(PreviewOptions.parse(['--no-sidecar']), companion: companion,
        launcher: FakeLauncher(preview: FakeChild(events)), signals: signals.stream, log: messages.add);
    await signals.close();
    expect(messages, contains('Compiling previews'));
    expect(messages.where((line) => line.startsWith('Preview URL:')), ['Preview URL: http://localhost:4321/']);
  });

  test('failed pub get does not launch the previewer', () async {
    final (_, companion) = createPackages(root);
    final launcher = FakeLauncher(pubCode: 65);
    final signals = StreamController<ProcessSignal>();
    try {
      await expectLater(runPreview(PreviewOptions.parse(['--no-sidecar']),
          companion: companion, launcher: launcher, signals: signals.stream, log: (_) {}),
          throwsA(isA<PreviewException>()));
      expect(launcher.calls, hasLength(1));
    } finally {
      await signals.close();
    }
  });

  test('Ctrl-C stops preview, sidecar, scaffold polling and reload watch', () async {
    final (app, companion) = createPackages(root);
    initPackage(companion.path, companion: true);
    final nudge = File('${companion.path}/lib/redline_reload.g.dart');
    final initialStamp = nudge.readAsStringSync();
    final child = RunningChild();
    final launcher = FakeLauncher(preview: child);
    final signals = StreamController<ProcessSignal>();
    final messages = <String>[];
    final result = runPreview(PreviewOptions.parse(['--port', '0']), companion: companion,
        launcher: launcher, signals: signals.stream, log: messages.add);
    await waitFor(() => launcher.calls.length == 2);
    final scaffold = Directory('${companion.path}/.dart_tool/redline/tmp/flutter_tools.test/widget_preview_scaffold')
      ..createSync(recursive: true);
    final overrides = File('${scaffold.path}/pubspec_overrides.yaml');
    await waitFor(overrides.existsSync);
    signals.add(ProcessSignal.sigint);
    expect(await result, 130);
    await signals.close();
    expect(child.stopped, isTrue);
    overrides.deleteSync();
    File('${app.path}/lib/changed.dart').writeAsStringSync('const changed = true;');
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(overrides.existsSync(), isFalse);
    expect(nudge.readAsStringSync(), initialStamp);
    final address = RegExp(r'http://127\.0\.0\.1:(\d+)').firstMatch(messages.join('\n'))!;
    final rebound = await HttpServer.bind(InternetAddress.loopbackIPv4, int.parse(address.group(1)!));
    await rebound.close(force: true);
  });

  test('Ctrl-C also stops a running pub get', () async {
    final (_, companion) = createPackages(root);
    final pub = RunningChild();
    final launcher = FakeLauncher(pub: pub);
    final signals = StreamController<ProcessSignal>();
    final result = runPreview(PreviewOptions.parse(['--no-sidecar']), companion: companion,
        launcher: launcher, signals: signals.stream, log: (_) {});
    await waitFor(() => launcher.calls.isNotEmpty);
    signals.add(ProcessSignal.sigint);
    expect(await result, 130);
    await signals.close();
    expect(pub.stopped, isTrue);
    expect(launcher.calls, hasLength(1));
  });
}

(Directory, Directory) createPackages(Directory root) {
  final app = Directory('${root.path}/app')..createSync();
  Directory('${app.path}/lib').createSync();
  final companion = Directory('${app.path}/previews')..createSync();
  File('${app.path}/pubspec.yaml').writeAsStringSync('name: app\n');
  File('${app.path}/pubspec.lock').writeAsStringSync('app lock');
  File('${companion.path}/pubspec.yaml').writeAsStringSync('name: previews\n');
  return (app, companion);
}

Future<void> waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(condition(), isTrue);
}

class FakeLauncher implements PreviewProcessLauncher {
  FakeLauncher({this.pubCode = 0, this.preview, this.pub, this.onStart});
  final int pubCode;
  final PreviewChild? preview;
  final PreviewChild? pub;
  final void Function(List<String>)? onStart;
  final calls = <(String, List<String>, Map<String, String>)>[];
  @override
  Future<PreviewChild> start(String executable, List<String> arguments,
      {required String workingDirectory, Map<String, String> environment = const {}}) async {
    calls.add((executable, arguments, environment));
    onStart?.call(arguments);
    if (arguments.first == 'pub') return pub ?? FakeChild('', code: pubCode);
    return preview ?? FakeChild('Serving at http://localhost:1234\n');
  }
}

class FakeChild implements PreviewChild {
  FakeChild(this.output, {this.code = 0});
  final String output;
  final int code;
  @override
  Stream<List<int>> get stdout => Stream.value(utf8.encode(output));
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  Future<int> get exitCode async => code;
  @override
  bool kill(ProcessSignal signal) => true;
}

class RunningChild implements PreviewChild {
  final _exit = Completer<int>();
  bool stopped = false;
  @override
  Stream<List<int>> get stdout => const Stream.empty();
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  Future<int> get exitCode => _exit.future;
  @override
  bool kill(ProcessSignal signal) {
    stopped = true;
    if (!_exit.isCompleted) _exit.complete(0);
    return true;
  }
}
