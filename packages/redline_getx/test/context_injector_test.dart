import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:redline/redline.dart';
import 'package:redline_getx/redline_getx.dart';

class _ThemeReader extends StatelessWidget {
  const _ThemeReader(this.name, this.reads);
  final String name;
  final Map<String, List<Object?>> reads;

  @override
  Widget build(BuildContext context) {
    reads[name] = [
      Get.theme.colorScheme.primary,
      Get.textTheme.bodyMedium!.fontSize,
      Get.isDarkMode,
      Get.mediaQuery.size,
      Get.context,
      Get.find<String>(),
    ];
    return Text(name, style: Get.textTheme.bodyMedium);
  }
}

void main() {
  setUp(() => Get.reset());
  tearDown(() => Get.reset());

  testWidgets('two scopes read their own theme and media query during builds', (tester) async {
    final reads = <String, List<Object?>>{};
    final light = ThemeData.light().copyWith(
      colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue).copyWith(primary: Colors.blue),
      textTheme: ThemeData.light().textTheme.copyWith(bodyMedium: const TextStyle(fontSize: 17)),
    );
    final dark = ThemeData.dark().copyWith(
      colorScheme: ColorScheme.fromSeed(seedColor: Colors.red, brightness: Brightness.dark).copyWith(primary: Colors.red),
      textTheme: ThemeData.dark().textTheme.copyWith(bodyMedium: const TextStyle(fontSize: 23)),
    );
    final a = GetxContextInjector(theme: light);
    final b = GetxContextInjector(theme: dark);
    final scenarios = [
      Scenario(name: 'light', injectors: [GetxInjector<String>(() => 'light'), a]),
      Scenario(name: 'dark', injectors: [GetxInjector<String>(() => 'dark'), b]),
    ];
    Widget tree({bool includeDark = true}) => MaterialApp(home: Row(children: [
      for (final index in [0, if (includeDark) 1]) Expanded(
        key: ValueKey(index),
        child: MediaQuery(data: MediaQueryData(size: Size(index == 0 ? 390 : 320, 110)),
          child: SizedBox(height: 110, child: RedlineScope(
            previewId: 'theme-$index', scenario: scenarios[index],
            child: _ThemeReader(index == 0 ? 'light' : 'dark', reads),
          ))),
      ),
    ]));
    await tester.pumpWidget(tree());
    await tester.pump();
    expect(reads['light']!.take(4), [Colors.blue, 17.0, false, const Size(390, 110)]);
    expect(reads['dark']!.take(4), [Colors.red, 23.0, true, const Size(320, 110)]);
    expect(reads['light']![4], isNotNull);
    expect(reads['dark']![4], isNot(same(reads['light']![4])));
    expect(reads['light']![5], 'light');
    expect(reads['dark']![5], 'dark');
    reads.clear();
    await tester.pumpWidget(tree());
    await tester.pump();
    expect(reads['light']!.first, Colors.blue);
    expect(reads['dark']!.first, Colors.red);
    expect(reads['light']![5], 'light');
    expect(reads['dark']![5], 'dark');
    await tester.pumpWidget(tree(includeDark: false));
    await tester.pump();
    expect(Get.theme.colorScheme.primary, Colors.blue);
    await tester.pumpWidget(const SizedBox());
    expect(Get.context, isNull);
  });

  testWidgets('an omitted theme inherits the scope theme and restores the host key', (tester) async {
    final hostKey = GlobalKey<NavigatorState>();
    Get.addKey(hostKey);
    final reads = <String, List<Object?>>{};
    await tester.pumpWidget(MaterialApp(home: Theme(data: ThemeData.dark(),
      child: RedlineScope(previewId: 'inherited',
        scenario: Scenario(name: 'inherited', injectors: [GetxContextInjector(), GetxInjector<String>(() => 'inherited')]),
        child: _ThemeReader('inherited', reads)))));
    await tester.pump();
    expect(reads['inherited']![2], true);
    await tester.pumpWidget(const SizedBox());
    expect(Get.key, same(hostKey));
  });

  test('restores a live key when scopes leave in a different order', () {
    final hostKey = GlobalKey<NavigatorState>();
    Get.addKey(hostKey);
    final a = GetxContextInjector();
    final b = GetxContextInjector();
    a.setUp();
    a.beforeBuild();
    b.setUp();
    b.beforeBuild();
    a.tearDown();
    b.tearDown();
    expect(Get.key, same(hostKey));
  });

  test('teardown preserves a key installed outside the preview', () {
    final injector = GetxContextInjector();
    injector.setUp();
    injector.beforeBuild();
    final external = GlobalKey<NavigatorState>();
    Get.addKey(external);
    injector.tearDown();
    expect(Get.key, same(external));
  });
}
