import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Single-process append-only store. All writes are synchronous within an isolate.
class CommentStore {
  CommentStore(String root) : directory = Directory('$root/.redline');

  final Directory directory;
  File get _events => File('${directory.path}/comments.jsonl');

  File shot(String id) {
    if (!RegExp(r'^c_[a-zA-Z0-9_]+$').hasMatch(id)) {
      throw const FormatException('Invalid comment id');
    }
    return File('${directory.path}/shots/$id.png');
  }

  void append(Map<String, dynamic> event) {
    directory.createSync(recursive: true);
    _events.writeAsStringSync('${jsonEncode(event)}\n', mode: FileMode.append, flush: true);
  }

  List<Map<String, dynamic>> list({String? previewId}) {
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
        case 'resolved':
          comments[id]?.addAll({'status': event['status'], 'note': event['note']});
        case 'reopened':
          comments[id]?.addAll({'status': 'open', 'note': event['note']});
      }
    }
    return comments.values.where((c) => previewId == null || c['previewId'] == previewId).toList();
  }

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
      for (final key in ['previewId', 'scenario', 'source', 'sourceWidget', 'hitSource', 'widget', 'ancestors', 'comment', 'viewport', 'anchor'])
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
