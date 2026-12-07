import 'package:flutter_test/flutter_test.dart';
import 'package:redline/src/creation_inspector.dart';

void main() {
  test('creation locations exclude SDKs and cached packages, retain local code', () {
    for (final file in [
      'file:///opt/flutter/packages/flutter/lib/src/widgets/text.dart',
      'package:flutter/src/widgets/text.dart',
      'file:///opt/flutter/bin/cache/pkg/sky_engine/lib/ui/text.dart',
      'file:///opt/flutter/bin/cache/dart-sdk/lib/core/object.dart',
      'org-dartlang-sdk:///sdk/lib/core/object.dart',
      'dart:core',
      'file:///home/dev/.pub-cache/hosted/pub.dev/widgets-1.0/lib/card.dart',
      'file:///home/dev/.pub-cache/git/widgets-abc/lib/card.dart',
      r'file:///C:/Users/dev/AppData/Local/Pub/Cache/hosted/pub.dev/widgets/lib/card.dart',
      r'C:\sdk\flutter\packages\flutter\lib\src\widgets\text.dart',
    ]) {
      expect(isUserCreationLocation({'file': file}), isFalse, reason: file);
    }
    for (final file in [
      'file:///work/app/lib/card.dart',
      'file:///work/shared_widgets/lib/card.dart',
      'package:my_app/card.dart',
      'package:shared_widgets/card.dart',
      'file:///work/flutter/lib/card.dart',
    ]) {
      expect(isUserCreationLocation({'file': file}), isTrue, reason: file);
    }
    expect(isUserCreationLocation(null), isFalse);
    expect(isUserCreationLocation({'file': ''}), isFalse);
  });
}
