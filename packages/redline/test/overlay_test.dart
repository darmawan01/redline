import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redline/redline.dart';

void main() {
  testWidgets('comment tap selects an element and does not activate the target', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(home: RedlineOverlay(
      previewId: 'unit#tap',
      scenario: 'tap',
      child: Center(child: TextButton(
        onPressed: () => taps++,
        child: const Text('Target'),
      )),
    )));
    await tester.tap(find.text('Target'));
    await tester.pump();
    expect(taps, 1);
    final targetPoint = tester.getCenter(find.text('Target'));
    await tester.tap(find.byTooltip('Comment mode'));
    await tester.pump();
    await tester.tapAt(targetPoint);
    await tester.pump();
    expect(taps, 1);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Save comment'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
