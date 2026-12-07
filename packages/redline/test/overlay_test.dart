import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:redline/redline.dart';

void main() {
  testWidgets('pins use widget box corners, legacy anchors and latest notes', (tester) async {
    final client = MockClient((request) async => http.Response(jsonEncode([
      {'status': 'fixed', 'comment': 'Box pin', 'anchor': {'x': .1, 'y': .1},
       'box': {'left': .2, 'top': .3, 'right': .6, 'bottom': .5},
       'replies': ['Old reply'], 'note': 'Old resolution', 'latestNote': 'Newest reply'},
      {'status': 'open', 'comment': 'Legacy pin', 'anchor': {'x': .2, 'y': .7}, 'replies': []},
    ]), 200));
    await tester.pumpWidget(MaterialApp(home: Center(child: SizedBox(width: 400, height: 400,
      child: RedlineOverlay(previewId: 'pins', scenario: 'pins', client: client, child: const SizedBox.expand()),
    ))));
    await tester.pump();
    final first = find.byTooltip('fixed: Box pin\nNewest reply');
    final legacy = find.byTooltip('open: Legacy pin\n');
    expect(first, findsOneWidget);
    expect(legacy, findsOneWidget);
    final origin = tester.getTopLeft(find.byType(RedlineOverlay));
    expect(tester.getTopLeft(first) - origin, const Offset(240, 120));
    expect(tester.getTopLeft(legacy) - origin, const Offset(80, 280));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('submission includes normalized widget bounds and screenshot', (tester) async {
    Map<String, dynamic>? posted;
    final client = MockClient((request) async {
      if (request.method == 'GET') return http.Response('[]', 200);
      posted = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response('{}', 201);
    });
    await tester.pumpWidget(MaterialApp(home: SizedBox(width: 400, height: 400,
      child: RedlineOverlay(previewId: 'submit', scenario: 'data', client: client,
        child: const Center(child: Text('Select me'))),
    )));
    await tester.pump();
    final target = tester.getRect(find.text('Select me'));
    final preview = tester.getRect(find.byType(RedlineOverlay));
    await tester.tap(find.byTooltip('Comment mode'));
    await tester.pump();
    await tester.tapAt(target.center);
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Move this label');
    await tester.runAsync(() async {
      await tester.tap(find.text('Save comment'));
      await tester.pump();
      for (var i = 0; i < 100 && posted == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(posted, isNotNull);
    expect(posted!['comment'], 'Move this label');
    expect(posted!['previewId'], 'submit');
    final box = posted!['box'] as Map;
    expect(box['right'], closeTo((target.right - preview.left) / preview.width, .001));
    expect(box['top'], closeTo((target.top - preview.top) / preview.height, .001));
    expect(base64Decode(posted!['screenshot'] as String).take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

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
    await tester.enterText(find.byType(TextField), 'Discard stale selection');
    final reload = tester.binding.reassembleApplication();
    await tester.pump();
    await reload;
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Save comment'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
