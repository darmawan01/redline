import 'dart:async';
import 'package:flutter/widgets.dart';

typedef ScenarioFactory = Scenario Function();

abstract class Injector {
  FutureOr<void> setUp();
  FutureOr<void> tearDown();
  /// Reassert global registrations immediately before this scope builds.
  void beforeBuild() {}
  Widget wrap(Widget child) => child;
}

class Scenario {
  const Scenario({required this.name, this.injectors = const []});
  final String name;
  final List<Injector> injectors;
}
