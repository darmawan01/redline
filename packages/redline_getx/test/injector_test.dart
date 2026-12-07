import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:redline_getx/redline_getx.dart';

class FakeController extends GetxController {
  FakeController(this.label);
  final String label;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('setup replaces the global registration and teardown clears it', () async {
    final first = GetxInjector(() => Get.put<FakeController>(FakeController('first')));
    final second = GetxInjector(() => Get.put<FakeController>(FakeController('second')));
    first.setUp();
    expect(Get.find<FakeController>().label, 'first');
    second.setUp();
    expect(Get.find<FakeController>().label, 'second');
    first.tearDown();
    expect(Get.isRegistered<FakeController>(), isFalse);
    second.tearDown();
  });
}
