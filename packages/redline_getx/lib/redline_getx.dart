import 'package:get/get.dart';
import 'package:get/instance_manager.dart';
import 'package:redline/redline.dart';

/// Makes this scope's instance current while its subtree builds.
///
/// GetX has one global registry. Lookups from callbacks or timers may still see
/// another scope's instance. Hold the injected instance, or mount one GetX
/// preview at a time when an app needs lookups outside the build phase.
class GetxInjector<T extends Object> extends Injector {
  GetxInjector(this.create, {this.tag});

  final T Function() create;
  final String? tag;
  T? _instance;

  @override
  void setUp() {
    _instance ??= create();
    beforeBuild();
  }

  @override
  void beforeBuild() {
    final instance = _instance;
    if (instance == null) return;
    final registry = GetInstance();
    // A create registration stores a factory rather than a dependency. Removing
    // it does not close the instance held by this scope or a sibling scope.
    registry.delete<T>(tag: tag, force: true);
    registry.create<T>(() => instance, tag: tag, permanent: true);
  }

  @override
  void tearDown() {
    final instance = _instance;
    if (instance == null) return;
    _instance = null;
    final registry = GetInstance();
    if (registry.isRegistered<T>(tag: tag) &&
        identical(registry.find<T>(tag: tag), instance)) {
      registry.delete<T>(tag: tag, force: true);
    }
    // Get.create intentionally leaves lifecycle ownership to the scope. Its
    // onStart is guarded by GetX, so repeated finds do not repeat onInit.
    if (instance is GetLifeCycleBase) instance.onDelete();
  }
}
