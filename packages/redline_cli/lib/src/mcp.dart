import 'dart:async';
import 'dart:convert';

import 'store.dart';

/// Serves newline-delimited MCP messages without writing diagnostics to stdout.
Future<void> serveMcp(
  CommentStore store,
  Stream<List<int>> input,
  StreamSink<List<int>> output,
) async {
  await for (final line in input.transform(utf8.decoder).transform(const LineSplitter())) {
    Object? id;
    Map<String, dynamic> response;
    try {
      Object? decoded;
      try {
        decoded = jsonDecode(line);
      } on FormatException {
        throw const _RpcError(-32700, 'Parse error');
      }
      if (decoded is! Map<String, dynamic> ||
          decoded['jsonrpc'] != '2.0' ||
          decoded['method'] is! String ||
          (decoded.containsKey('id') &&
              decoded['id'] is! String &&
              decoded['id'] is! num &&
              decoded['id'] != null)) {
        throw const _RpcError(-32600, 'Invalid Request');
      }
      id = decoded['id'];
      // Notifications never receive responses, including unknown methods.
      if (!decoded.containsKey('id')) continue;
      final params = decoded['params'];
      if (params != null && params is! Map<String, dynamic>) {
        throw const _RpcError(-32602, 'Expected an object for params');
      }
      final result = _dispatch(
        store,
        decoded['method'] as String,
        params as Map<String, dynamic>? ?? const {},
      );
      response = {'jsonrpc': '2.0', 'id': id, 'result': result};
    } on _RpcError catch (error) {
      response = {
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': error.code, 'message': error.message},
      };
    } catch (_) {
      response = {
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': -32603, 'message': 'Internal error'},
      };
    }
    output.add(utf8.encode('${jsonEncode(response)}\n'));
  }
}

Object _dispatch(CommentStore store, String method, Map<String, dynamic> params) {
  switch (method) {
    case 'initialize':
      const supported = ['2024-11-05', '2025-03-26', '2025-06-18'];
      final requested = params['protocolVersion'];
      return {
        'protocolVersion': supported.contains(requested) ? requested : supported.last,
        'capabilities': {'tools': <String, dynamic>{}},
        'serverInfo': {'name': 'redline', 'version': '0.1.0'},
      };
    case 'ping':
      return <String, dynamic>{};
    case 'tools/list':
      return {'tools': _tools};
    case 'tools/call':
      final name = params['name'];
      if (name is! String || !_tools.any((tool) => tool['name'] == name)) {
        throw const _RpcError(-32602, 'Unknown tool');
      }
      final arguments = params['arguments'] ?? <String, dynamic>{};
      if (arguments is! Map<String, dynamic>) {
        throw const _RpcError(-32602, 'Expected an object for arguments');
      }
      try {
        return _callTool(store, name, arguments);
      } on _ToolError catch (error) {
        return {
          'isError': true,
          'content': [{'type': 'text', 'text': error.message}],
        };
      } catch (_) {
        return {
          'isError': true,
          'content': [{'type': 'text', 'text': 'Could not access the comment store'}],
        };
      }
    default:
      throw const _RpcError(-32601, 'Method not found');
  }
}

Map<String, dynamic> _callTool(
  CommentStore store,
  String name,
  Map<String, dynamic> arguments,
) {
  if (name == 'list_comments') {
    final status = arguments['status'] ?? 'open';
    if (!['open', 'fixed', 'wontfix'].contains(status)) {
      throw const _ToolError('status must be open, fixed or wontfix');
    }
    final preview = arguments['preview'];
    if (preview != null && preview is! String) {
      throw const _ToolError('preview must be a string');
    }
    final records = store.list(previewId: preview as String?)
        .where((record) => record['status'] == status)
        .toList()
      ..sort((a, b) => _createdAt(b).compareTo(_createdAt(a)));
    return _text(records);
  }
  final id = _requiredString(arguments, 'id');
  final matching = store.list().where((record) => record['id'] == id);
  if (matching.isEmpty) throw const _ToolError('Comment not found');
  final record = matching.first;
  if (name == 'get_comment') {
    final shot = store.shot(id);
    if (!shot.existsSync()) throw const _ToolError('Screenshot not found');
    return {
      'content': [
        {'type': 'text', 'text': jsonEncode(record)},
        {'type': 'image', 'mimeType': 'image/png', 'data': base64Encode(shot.readAsBytesSync())},
      ],
    };
  }
  final note = _requiredString(arguments, 'note');
  if (name == 'reply') {
    store.append({'type': 'replied', 'id': id, 'note': note});
  } else {
    final status = arguments['status'];
    if (!['fixed', 'wontfix'].contains(status)) {
      throw const _ToolError('status must be fixed or wontfix');
    }
    store.append({'type': 'resolved', 'id': id, 'note': note, 'status': status});
  }
  return _text(store.list().firstWhere((record) => record['id'] == id));
}

String _requiredString(Map<String, dynamic> arguments, String name) {
  final value = arguments[name];
  if (value is! String || value.trim().isEmpty) {
    throw _ToolError('$name must be a non-empty string');
  }
  return value;
}

DateTime _createdAt(Map<String, dynamic> record) =>
    DateTime.tryParse(record['createdAt'] as String? ?? '') ??
    DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

Map<String, dynamic> _text(Object value) => {
  'content': [{'type': 'text', 'text': jsonEncode(value)}],
};

const _tools = [
  {
    'name': 'list_comments',
    'description': 'List comments, newest first. Defaults to open comments.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'status': {'type': 'string', 'enum': ['open', 'fixed', 'wontfix'], 'default': 'open'},
        'preview': {'type': 'string'},
      },
      'additionalProperties': false,
    },
  },
  {
    'name': 'get_comment',
    'description': 'Read a comment and its PNG screenshot.',
    'inputSchema': {
      'type': 'object',
      'properties': {'id': {'type': 'string', 'minLength': 1}},
      'required': ['id'],
      'additionalProperties': false,
    },
  },
  {
    'name': 'reply',
    'description': 'Append a reply to a comment.',
    'inputSchema': {
      'type': 'object',
      'properties': {'id': {'type': 'string', 'minLength': 1}, 'note': {'type': 'string', 'minLength': 1}},
      'required': ['id', 'note'],
      'additionalProperties': false,
    },
  },
  {
    'name': 'resolve',
    'description': 'Resolve a comment with a note and a fixed or wontfix status.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'id': {'type': 'string', 'minLength': 1},
        'note': {'type': 'string', 'minLength': 1},
        'status': {'type': 'string', 'enum': ['fixed', 'wontfix']},
      },
      'required': ['id', 'note', 'status'],
      'additionalProperties': false,
    },
  },
];

class _RpcError implements Exception {
  const _RpcError(this.code, this.message);
  final int code;
  final String message;
}

class _ToolError implements Exception {
  const _ToolError(this.message);
  final String message;
}
