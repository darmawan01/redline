import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:redline/redline.dart';
import 'package:redline_getx/redline_getx.dart';

class _Controller extends GetxController {
  _Controller(this.name);

  final String name;
  int starts = 0;
  int closes = 0;

  @override
  void onInit() {
    starts++;
    super.onInit();
  }

  @override
  void onClose() {
    closes++;
    super.onClose();
  }
}

class _Reader extends StatefulWidget {
  const _Reader();

  @override
  State<_Reader> createState() => _ReaderState();
}

class _ReaderState extends State<_Reader> {
  late final _Controller initial;

  @override
  void initState() {
    super.initState();
    initial = Get.find<_Controller>();
  }

  @override
  Widget build(BuildContext context) {
    final current = Get.find<_Controller>();
    return Text('init ${initial.name}, build ${current.name}');
  }
}

void main() {
  setUp(() => Get.reset());
  tearDown(() => Get.reset());

  test('reassertion preserves instances and lifecycle ownership', () {
    final a = _Controller('A');
    final b = _Controller('B');
    var creations = 0;
    final first = GetxInjector<_Controller>(() {
      creations++;
      return a;
    });
    final second = GetxInjector<_Controller>(() => b);
    first.setUp();
    expect(Get.find<_Controller>(), same(a));
    second.setUp();
    expect(Get.find<_Controller>(), same(b));
    first.beforeBuild();
    expect(Get.find<_Controller>(), same(a));
    first.beforeBuild();
    expect(Get.find<_Controller>(), same(a));
    expect(creations, 1);
    expect(a.starts, 1);
    expect(a.closes, 0);
    expect(b.closes, 0);
    second.tearDown();
    expect(Get.find<_Controller>(), same(a));
    expect(b.closes, 1);
    first.tearDown();
    first.tearDown();
    expect(a.closes, 1);
    expect(Get.isRegistered<_Controller>(), isFalse);
  });

  testWidgets('three scopes find their own fake in initState and build', (
    tester,
  ) async {
    final controllers = [
      _Controller('A'),
      _Controller('B'),
      _Controller('C'),
    ];
    final creations = [0, 0, 0];
    final scenarios = List.generate(3, (index) {
      return Scenario(
        name: controllers[index].name,
        injectors: [
          GetxInjector<_Controller>(() {
            creations[index]++;
            return controllers[index];
          }),
        ],
      );
    });

    Widget tree(List<int> indices) => MaterialApp(
      home: Row(
        children: [
          for (final index in indices)
            Expanded(
              key: ValueKey(index),
              child: SizedBox(
                height: 300,
                child: RedlineScope(
                  previewId: 'scope-$index',
                  scenario: scenarios[index],
                  // A new widget ensures each child's build runs again.
                  // ignore: prefer_const_constructors
                  child: _Reader(),
                ),
              ),
            ),
        ],
      ),
    );

    await tester.pumpWidget(tree([0, 1, 2]));
    await tester.pump();
    for (final controller in controllers) {
      expect(
        find.text('init ${controller.name}, build ${controller.name}'),
        findsOneWidget,
      );
    }
    await tester.pumpWidget(tree([0, 1, 2]));
    await tester.pump();
    expect(creations, [1, 1, 1]);
    for (final controller in controllers) {
      expect(controller.starts, 1);
      expect(controller.closes, 0);
      expect(
        find.text('init ${controller.name}, build ${controller.name}'),
        findsOneWidget,
      );
    }

    await tester.pumpWidget(tree([0, 2]));
    await tester.pump();
    expect(controllers[1].closes, 1);
    expect(Get.find<_Controller>(), same(controllers[2]));
    for (final index in [0, 2]) {
      final controller = controllers[index];
      expect(controller.closes, 0);
      expect(
        find.text('init ${controller.name}, build ${controller.name}'),
        findsOneWidget,
      );
    }
    await tester.pumpWidget(const SizedBox.shrink());
    expect(controllers.map((controller) => controller.closes), [1, 1, 1]);
    expect(Get.isRegistered<_Controller>(), isFalse);
  });

  test('tagged registrations leave other dependencies alone', () {
    final untagged = _Controller('app');
    Get.put<_Controller>(untagged);
    final scoped = _Controller('preview');
    final injector = GetxInjector<_Controller>(
      () => scoped,
      tag: 'preview',
    );
    injector.setUp();
    expect(Get.find<_Controller>(tag: 'preview'), same(scoped));
    expect(Get.find<_Controller>(), same(untagged));
    injector.tearDown();
    expect(Get.find<_Controller>(), same(untagged));
    expect(scoped.closes, 1);
    expect(untagged.closes, 0);
  });
}
