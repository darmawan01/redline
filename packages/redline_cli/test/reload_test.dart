import 'dart:async';
import 'dart:io';
import 'package:redline_cli/redline_cli.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('redline_reload_'));
  tearDown(() => root.deleteSync(recursive: true));

  test('init preserves ignore contents and an existing companion stamp', () {
    File('${root.path}/pubspec.yaml').writeAsStringSync('name: sample\n');
    final ignore = File('${root.path}/.gitignore')..writeAsStringSync('build/');
    initPackage(root.path, companion: true);
    final stamp = File('${root.path}/lib/redline_reload.g.dart');
    expect(stamp.existsSync(), isTrue);
    stamp.writeAsStringSync('const redlineReloadStamp = "keep";\n');
    initPackage(root.path, companion: true);
    expect(ignore.readAsStringSync(), 'build/\n.redline/\npubspec_overrides.yaml\n.dart_tool/\n');
    expect(stamp.readAsStringSync(), contains('keep'));
  });

  test('companion init prints app assets and font families without duplicates', () {
    final app = Directory('${root.path}/app')..createSync();
    File('${app.path}/pubspec.yaml').writeAsStringSync('''
name: demo
flutter:
  assets:
    - assets/
    - images/logo.png
    - path: art/
  fonts:
    - family: Demo Sans
      fonts:
        - asset: fonts/regular.ttf
        - asset: fonts/bold.ttf
          weight: 700
''');
    final companion = Directory('${app.path}/previews')..createSync();
    File('${companion.path}/pubspec.yaml').writeAsStringSync('name: demo_previews\n');
    final output = initPackage(companion.path, companion: true);
    expect(output, contains('AppAssetsInjector('));
    expect(output, contains('package: "demo"'));
    expect(output, contains('"assets/"'));
    expect(output, contains('"images/logo.png"'));
    expect(output, contains('"art/"'));
    expect(output, contains('AppFont(family: "Demo Sans", assets: ["fonts/regular.ttf", "fonts/bold.ttf"])'));
    // The CLI's default root is '.', whose absolute path ends in '/.'.
    final previous = Directory.current;
    Directory.current = companion;
    try {
      expect(initPackage('.', companion: true), contains('package: "demo"'));
    } finally {
      Directory.current = previous;
    }
    initPackage(companion.path, companion: true);
    expect(File('${companion.path}/.gitignore').readAsLinesSync(), [
      '.redline/', 'pubspec_overrides.yaml', '.dart_tool/', 'build/',
    ]);
  });

  test('watch debounces Dart edits and ignores other files and nudge', () async {
    final source = Directory('${root.path}/app/lib/nested')..createSync(recursive: true);
    final nudge = File('${root.path}/app/lib/redline_reload.g.dart');
    final events = StreamController<String>();
    final watcher = ReloadWatcher.fromChanges(events.stream, nudge);
    events.add('${source.path}/screen.dart');
    events.add('${source.path}/fake.dart');
    events.add('${source.path}/notes.txt');
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final first = nudge.readAsStringSync();
    expect(first, contains('const redlineReloadStamp'));
    events.add(nudge.path);
    events.add('${source.path}/notes.txt');
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(nudge.readAsStringSync(), first);
    events.add('${source.path}/screen.dart');
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(nudge.readAsStringSync(), isNot(first));
    await watcher.close();
    await events.close();
  });

  test('watch recursively observes real file changes', () async {
    final source = Directory('${root.path}/lib/nested')..createSync(recursive: true);
    final nudge = File('${root.path}/reload.dart');
    final watcher = ReloadWatcher.watch([Directory('${root.path}/lib')], nudge);
    try {
      await watcher.ready;
      File('${source.path}/screen.dart').writeAsStringSync('const a = 1;');
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (!nudge.existsSync() && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(nudge.existsSync(), isTrue);
    } finally {
      await watcher.close();
    }
  });

  test('closing a watcher cancels a pending nudge', () async {
    final nudge = File('${root.path}/reload.dart');
    final events = StreamController<String>();
    final watcher = ReloadWatcher.fromChanges(events.stream, nudge);
    events.add('${root.path}/screen.dart');
    await Future<void>.delayed(Duration.zero);
    await watcher.close();
    await events.close();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(nudge.existsSync(), isFalse);
  });
}
