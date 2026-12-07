import 'package:get/get.dart';
import 'package:redline/redline.dart';

/// GetX is global: this deliberately tests resets, without promising isolation.
class GetxInjector extends Injector {
  GetxInjector(this.register);
  final void Function() register;

  @override
  void setUp() {
    Get.reset();
    register();
  }

  @override
  void tearDown() {
    Get.reset();
  }
}
