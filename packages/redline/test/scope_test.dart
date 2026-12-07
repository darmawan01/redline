import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redline/redline.dart';

class RecordingInjector extends Injector {
  RecordingInjector(this.name, this.events, {this.gate});
  final String name;
  final List<String> events;
  final Future<void>? gate;
  @override
  Future<void> setUp() async { events.add('setup $name'); await gate; }
  @override
  void tearDown() { events.add('teardown $name'); }
  @override
  Widget wrap(Widget child) { events.add('wrap $name'); return child; }
}

Scenario annotationScenario() => const Scenario(name: 'custom field');

void main() {
  test('annotation custom factory reaches transformed wrapper', () {
    final transformed = const RedlinePreview(previewId: 'unit#one', scenario: annotationScenario).transform();
    final scope = transformed.wrapper!(const SizedBox()) as RedlineScope;
    expect(scope.scenario.name, 'custom field');
    expect(scope.previewId, 'unit#one');
  });
  test('matrix expands both scenarios across light and dark', () {
    final previews = const RedlineMatrix(previewId: 'unit#matrix', first: annotationScenario, second: annotationScenario).transform();
    expect(previews, hasLength(4));
    expect(previews.map((p) => p.brightness), containsAll(Brightness.values));
    expect(previews.map((p) => (p.wrapper!(const SizedBox()) as RedlineScope).previewId).toSet(), hasLength(4));
  });
  testWidgets('setup finishes before child build, wrapping and teardown reverse order', (tester) async {
    final events = <String>[];
    final gate = Completer<void>();
    await tester.pumpWidget(MaterialApp(home: SizedBox(width: 390, height: 500, child: RedlineScope(
      previewId: 'unit#order',
      scenario: Scenario(name: 'order', injectors: [
        RecordingInjector('a', events, gate: gate.future), RecordingInjector('b', events),
      ]),
      child: Builder(builder: (_) { events.add('build'); return const Text('Ready'); }),
    ))));
    expect(events, ['setup a']);
    gate.complete();
    await tester.pump();
    await tester.pump();
    expect(events, ['setup a', 'setup b', 'wrap b', 'wrap a', 'build']);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(events.sublist(events.length - 2), ['teardown b', 'teardown a']);
  });
  testWidgets('dispose during setup waits before teardown and skips later setup', (tester) async {
    final events = <String>[];
    final gate = Completer<void>();
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: RedlineScope(
      previewId: 'unit#disposed',
      scenario: Scenario(name: 'disposed', injectors: [
        RecordingInjector('a', events, gate: gate.future), RecordingInjector('b', events),
      ]), child: const SizedBox(),
    )));
    await tester.pumpWidget(const SizedBox());
    gate.complete();
    await tester.pump();
    expect(events, ['setup a', 'teardown a']);
  });
}
