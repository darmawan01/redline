import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:redline/redline.dart';

/// Supplies the root Navigator context used by GetX's theme/media-query getters.
///
/// Each scope owns a key under [theme] (or the inherited Theme when omitted).
/// GetX still has one global root key: callbacks, timers and descendant rebuilds
/// that bypass this wrapper can see another scope's context. Window-based
/// Get.size/Get.width/Get.height do not report the preview's MediaQuery size.
class GetxContextInjector extends Injector {
  GetxContextInjector({this.theme});

  final ThemeData? theme;
  final _key = GlobalKey<NavigatorState>(debugLabel: 'redline GetX context');
  static final _scopes = <GetxContextInjector>[];
  static GlobalKey<NavigatorState>? _hostKey;

  @override
  void setUp() {
    if (_scopes.contains(this)) return;
    if (_scopes.isEmpty) _hostKey = Get.key;
    _scopes.add(this);
  }

  @override
  void beforeBuild() => Get.addKey(_key);

  @override
  Widget wrap(Widget child) {
    Widget navigator = Navigator(
      key: _key,
      pages: [MaterialPage<void>(child: Builder(builder: (context) {
        // Navigator routes may build after sibling scopes. Reassert here too,
        // when our Navigator is mounted and its themed context is available.
        beforeBuild();
        return child;
      }))],
      onDidRemovePage: (_) {},
    );
    if (theme case final data?) navigator = Theme(data: data, child: navigator);
    return navigator;
  }

  @override
  void tearDown() {
    if (!_scopes.remove(this)) return;
    if (identical(Get.key, _key)) {
      Get.addKey(_scopes.isEmpty ? _hostKey! : _scopes.last._key);
    }
    if (_scopes.isEmpty) _hostKey = null;
  }
}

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
