import 'dart:async';
import 'package:flutter/widgets.dart';
import 'overlay.dart';
import 'scenario.dart';

class RedlineScope extends StatefulWidget {
  const RedlineScope({super.key, required this.previewId, required this.scenario, required this.child});
  final String previewId;
  final Scenario scenario;
  final Widget child;

  @override
  State<RedlineScope> createState() => _RedlineScopeState();
}

class _RedlineScopeState extends State<RedlineScope> {
  late final Scenario _scenario = widget.scenario;
  late final Future<void> _ready;
  final _started = <Injector>[];

  @override
  void initState() {
    super.initState();
    _ready = _setUp();
  }

  Future<void> _setUp() async {
    for (final injector in _scenario.injectors) {
      if (!mounted) return;
      _started.add(injector);
      await injector.setUp();
    }
  }

  Future<void> _tearDown() async {
    try {
      await _ready;
    } catch (_) {
      // A failed setup still owns its partial resources.
    }
    for (final injector in _started.reversed) {
      try {
        await injector.tearDown();
      } catch (error, stack) {
        FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack, library: 'redline'));
      }
    }
  }

  @override
  void dispose() {
    unawaited(_tearDown());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: _ready,
    builder: (context, snapshot) {
      if (snapshot.hasError) return Text('Scenario setup failed: ${snapshot.error}');
      if (snapshot.connectionState != ConnectionState.done) return const SizedBox.shrink();
      // LayoutBuilder/Overlay/Navigator wrappers may defer their children until
      // after sibling scopes have built. Reassert at the content boundary so
      // the global registrations and context are current when the screen builds.
      Widget child = Builder(builder: (context) {
        for (final injector in _scenario.injectors) {
          injector.beforeBuild();
        }
        return _scenario.alignTop ? Align(alignment: Alignment.topCenter, child: widget.child) : widget.child;
      });
      for (final injector in _scenario.injectors.reversed) {
        child = injector.wrap(child);
      }
      return RedlineOverlay(previewId: widget.previewId, scenario: _scenario.name, child: child);
    },
  );
}
