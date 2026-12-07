import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:redline/redline.dart';

class _UserCard extends StatelessWidget {
  const _UserCard();
  @override
  Widget build(BuildContext context) => Center(child: TextButton(
    onPressed: () {}, child: const Text('Select me')));
}

void main() {
  for (final rootOverlay in [true, false]) {
    testWidgets('short preview editor ${rootOverlay ? 'floats outside' : 'fits without root overlay'}', (tester) async {
      Map<String, dynamic>? posted;
      final client = MockClient((request) async {
        if (request.method == 'GET') return http.Response('[]', 200);
        posted = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response('{}', 201);
      });
      final preview = Center(child: SizedBox(width: 390, height: 110,
        child: RedlineOverlay(previewId: 'short', scenario: 'short', client: client,
          child: const ColoredBox(color: Colors.blue, child: Center(child: Text('Short target')))),
      ));
      await tester.pumpWidget(rootOverlay
        ? MaterialApp(home: preview)
        : MaterialApp(builder: (context, child) => preview));
      await tester.pump();
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.descendant(
        of: find.byType(RedlineOverlay), matching: find.byType(RepaintBoundary)).first);
      final contentOnly = await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          return base64Encode(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
        } finally {
          image.dispose();
        }
      });
      final target = tester.getCenter(find.text('Short target'));
      final bounds = tester.getRect(find.byType(RedlineOverlay));
      await tester.tap(find.byIcon(Icons.add_comment));
      await tester.pump();
      await tester.tapAt(target);
      await tester.pump();
      await tester.pump();
      final field = find.byType(TextField);
      expect(field, findsOneWidget);
      final fieldBounds = tester.getRect(field);
      if (rootOverlay) {
        expect(bounds.overlaps(fieldBounds), isFalse);
        expect(bounds.overlaps(tester.getRect(find.byKey(const ValueKey('redline-selection-label')))), isFalse);
      } else {
        expect(bounds.contains(fieldBounds.topLeft), isTrue);
        expect(bounds.contains(fieldBounds.bottomRight), isTrue);
        expect(tester.widget<TextField>(field).maxLines, 1);
      }
      expect(tester.takeException(), isNull);
      await tester.enterText(field, 'Short note');
      await tester.runAsync(() async {
        await tester.tap(find.text('Save comment'));
        await tester.pump();
        for (var i = 0; i < 100 && posted == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      expect(posted, isNotNull);
      expect(posted!['viewport'], {'w': 390.0, 'h': 110.0});
      final codec = await tester.runAsync(() => ui.instantiateImageCodec(base64Decode(posted!['screenshot'] as String)));
      final frame = await tester.runAsync(() => codec!.getNextFrame());
      expect(frame!.image.width, 390);
      expect(frame.image.height, 110);
      // Opening the editor must not change any pixels in the content capture.
      expect(posted!['screenshot'], contentOnly);
      frame.image.dispose();
      codec!.dispose();
      await tester.pump();
      await tester.pump();
      expect(field, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('short editor uses the root overlay and clears with its preview', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Center(child: SizedBox(width: 390, height: 110,
      child: Overlay.wrap(child: RedlineOverlay(previewId: 'lifecycle', scenario: 'short',
        client: MockClient((_) async => http.Response('[]', 200)),
        child: const Center(child: Text('Lifecycle target')))),
    ))));
    await tester.pump();
    final bounds = tester.getRect(find.byType(RedlineOverlay));
    final target = tester.getCenter(find.text('Lifecycle target'));
    await tester.tap(find.byTooltip('Comment mode'));
    await tester.pump();
    Future<void> select() async {
      await tester.tapAt(target);
      await tester.pump();
      await tester.pump();
      expect(find.byType(TextField), findsOneWidget);
      expect(bounds.overlaps(tester.getRect(find.byType(TextField))), isFalse);
    }
    await select();
    final reload = tester.binding.reassembleApplication();
    await tester.pump();
    await reload;
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    await select();
    await tester.tap(find.byTooltip('Exit comment mode'));
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.byTooltip('Comment mode'));
    await tester.pump();
    await select();
    await tester.pumpWidget(const SizedBox());
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  });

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
        child: const _UserCard()),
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
    expect(posted!['ancestors'], containsAll(['_UserCard', 'TextButton']));
    expect(posted!['ancestors'], isNot(contains('Semantics')));
    expect(posted!['ancestors'], isNot(contains('InkWell')));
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
