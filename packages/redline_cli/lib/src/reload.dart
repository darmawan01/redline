import 'dart:async';
import 'dart:io';

/// Prepare the package without overwriting a user's ignore rules or stamp.
String initPackage(String root, {bool companion = false}) {
  final directory = Directory(root);
  if (!File('${directory.path}/pubspec.yaml').existsSync()) {
    throw const FormatException('Run init in a package containing pubspec.yaml');
  }
  final ignore = File('${directory.path}/.gitignore');
  final text = ignore.existsSync() ? ignore.readAsStringSync() : '';
  if (!text.split(RegExp(r'\r?\n')).any((line) => line.trim() == '.redline/' || line.trim() == '/.redline/')) {
    ignore.writeAsStringSync('$text${text.isNotEmpty && !text.endsWith('\n') ? '\n' : ''}.redline/\n');
  }
  if (companion) {
    final stamp = File('${directory.path}/lib/redline_reload.g.dart');
    if (!stamp.existsSync()) _writeStamp(stamp);
  }
  return companion ? "import 'redline_reload.g.dart';\n// Reference redlineReloadStamp in a preview so the import stays in use." : '.redline/ added to .gitignore';
}

int _lastStamp = 0;
void _writeStamp(File file) {
  final now = DateTime.now().microsecondsSinceEpoch;
  _lastStamp = now > _lastStamp ? now : _lastStamp + 1;
  file.parent.createSync(recursive: true);
  file.writeAsStringSync('// Updated by redline serve.\nconst redlineReloadStamp = "$_lastStamp";\n', flush: true);
}

/// Nudge the previewer's own package when a path dependency changes.
class ReloadWatcher {
  ReloadWatcher.fromChanges(Stream<String> changes, this.nudge, {void Function(Object)? onError}) {
    _subscriptions.add(changes.listen((path) {
      if (_closed || !path.endsWith('.dart') || File(path).absolute.uri.normalizePath() == nudge.absolute.uri.normalizePath()) return;
      _timer?.cancel();
      _timer = Timer(const Duration(milliseconds: 150), () {
        try {
          _writeStamp(nudge);
        } catch (error) {
          onError?.call(error);
        }
      });
    }, onError: (Object error) => onError?.call(error)));
  }

  factory ReloadWatcher.watch(List<Directory> directories, File nudge, {void Function(Object)? onError}) {
    for (final directory in directories) {
      if (!directory.existsSync()) throw FormatException('Watch directory not found: ${directory.path}');
    }
    final changes = StreamController<String>();
    final watcher = ReloadWatcher.fromChanges(changes.stream, nudge, onError: onError);
    try {
      for (final directory in directories) {
        watcher._subscriptions.add(directory.watch(recursive: true).listen(
          (event) => changes.add(event.path),
          onError: changes.addError,
        ));
      }
    } catch (_) {
      unawaited(watcher.close());
      unawaited(changes.close());
      rethrow;
    }
    watcher._changes = changes;
    return watcher;
  }

  final File nudge;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  StreamController<String>? _changes;
  Timer? _timer;
  bool _closed = false;

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    for (final subscription in _subscriptions.reversed) {
      await subscription.cancel();
    }
    await _changes?.close();
  }
}
