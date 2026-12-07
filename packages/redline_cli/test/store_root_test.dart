import 'dart:io';

import 'package:redline_cli/redline_cli.dart';
import 'package:test/test.dart';

void main() {
  late Directory app;
  setUp(() => app = Directory.systemTemp.createTempSync('redline_root'));
  tearDown(() => app.deleteSync(recursive: true));

  test('uses the root when it has a store', () {
    Directory('${app.path}/.redline').createSync();
    Directory('${app.path}/previews/.redline').createSync(recursive: true);
    expect(resolveStoreRoot(app.path), app.path);
  });

  test('finds the companion store from the app folder', () {
    Directory('${app.path}/previews/.redline').createSync(recursive: true);
    expect(resolveStoreRoot(app.path), '${app.path}/previews');
  });

  test('falls back to the root when nothing has a store', () {
    Directory('${app.path}/lib').createSync();
    expect(resolveStoreRoot(app.path), app.path);
  });
}
