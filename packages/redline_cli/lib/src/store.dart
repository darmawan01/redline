import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Finds the comment store for an agent started in [root]: [root] itself when it
/// has a `.redline/` folder, otherwise a direct child that does (the usual
/// `previews/` companion next to the app). Falls back to [root].
String resolveStoreRoot(String root) {
  if (Directory('$root/.redline').existsSync()) return root;
  final dir = Directory(root);
  if (!dir.existsSync()) return root;
  final children = dir
      .listSync(followLinks: false)
      .whereType<Directory>()
      .where((child) => Directory('${child.path}/.redline').existsSync())
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  return children.isEmpty ? root : children.first.path;
}

/// Append-only events protected by a shared cross-process lock file.
class CommentStore {
  CommentStore(String root) : directory = Directory('$root/.redline');

  final Directory directory;
  File get _events => File('${directory.path}/comments.jsonl');

  T _locked<T>(T Function() action) {
    directory.createSync(recursive: true);
    final lock = File('${directory.path}/store.lock').openSync(mode: FileMode.append);
    try {
      lock.lockSync(FileLock.blockingExclusive);
      try {
        return action();
      } finally {
        lock.unlockSync();
      }
    } finally {
      lock.closeSync();
    }
  }

  File shot(String id) {
    if (!RegExp(r'^c_[a-zA-Z0-9_]+$').hasMatch(id)) {
      throw const FormatException('Invalid comment id');
    }
    return File('${directory.path}/shots/$id.png');
  }

  void append(Map<String, dynamic> event) {
    _locked(() => _events.writeAsStringSync('${jsonEncode(event)}\n', mode: FileMode.append, flush: true));
  }

  List<Map<String, dynamic>> list({String? previewId}) => _locked(() {
    final comments = <String, Map<String, dynamic>>{};
    if (!_events.existsSync()) return [];
    for (final line in _events.readAsLinesSync()) {
      if (line.isEmpty) continue;
      final event = jsonDecode(line) as Map<String, dynamic>;
      final id = event['id'] as String;
      switch (event['type']) {
        case 'created':
          comments[id] = {
            ...event['record'] as Map<String, dynamic>,
            'id': id,
            'status': 'open',
            'replies': <dynamic>[],
          };
        case 'replied':
          (comments[id]?['replies'] as List?)?.add(event['note']);
          comments[id]?['latestNote'] = event['note'];
        case 'resolved':
          comments[id]?.addAll({'status': event['status'], 'note': event['note'], 'latestNote': event['note']});
        case 'reopened':
          comments[id]?.addAll({'status': 'open', 'note': event['note'], 'latestNote': event['note']});
      }
    }
    return comments.values.where((c) => previewId == null || c['previewId'] == previewId).toList();
  });

  Map<String, dynamic> create(Map<String, dynamic> input) {
    for (final field in ['previewId', 'scenario', 'widget', 'comment']) {
      if (input[field] is! String || (input[field] as String).trim().isEmpty) {
        throw FormatException('Missing or invalid $field');
      }
    }
    if (input['viewport'] is! Map || input['anchor'] is! Map || input['ancestors'] is! List) {
      throw const FormatException('viewport, anchor and ancestors are required');
    }
    final viewport = input['viewport'] as Map;
    final anchor = input['anchor'] as Map;
    for (final key in ['w', 'h']) {
      final value = viewport[key];
      if (value is! num || !value.isFinite || value <= 0) {
        throw const FormatException('Viewport dimensions must be positive numbers');
      }
    }
    for (final key in ['x', 'y']) {
      final value = anchor[key];
      if (value is! num || !value.isFinite || value < 0 || value > 1) {
        throw const FormatException('Anchor coordinates must be between zero and one');
      }
    }
    if (input['box'] != null) {
      final box = input['box'];
      if (box is! Map || !['left', 'top', 'right', 'bottom'].every((key) {
        final value = box[key];
        return value is num && value.isFinite && value >= 0 && value <= 1;
      }) || (box['left'] as num) > (box['right'] as num) || (box['top'] as num) > (box['bottom'] as num)) {
        throw const FormatException('Box must be a normalized rect');
      }
    }
    if (!(input['ancestors'] as List).every((value) => value is String)) {
      throw const FormatException('Ancestors must be strings');
    }
    for (final field in ['source', 'hitSource']) {
      final value = input[field];
      if (value != null && (value is! Map || value['file'] is! String ||
          value['line'] is! int || value['column'] is! int)) {
        throw FormatException('Invalid $field location');
      }
    }
    final png = base64Decode(input['screenshot'] as String? ?? '');
    const signature = [137, 80, 78, 71, 13, 10, 26, 10];
    if (png.length < 8 || !List.generate(8, (i) => png[i] == signature[i]).every((v) => v)) {
      throw const FormatException('screenshot must be a base64 PNG');
    }
    final id = 'c_${DateTime.now().microsecondsSinceEpoch}_${Random.secure().nextInt(1 << 32)}';
    final record = <String, dynamic>{
      for (final key in ['previewId', 'scenario', 'source', 'sourceWidget', 'hitSource', 'widget', 'ancestors', 'comment', 'viewport', 'anchor', 'box'])
        key: input[key],
      'id': id,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    };
    final file = shot(id);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(Uint8List.fromList(png), flush: true);
    append({'type': 'created', 'id': id, 'record': record});
    return {...record, 'status': 'open', 'replies': <dynamic>[]};
  }
}
