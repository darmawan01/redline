import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'store.dart';

/// Serves newline-delimited MCP messages without writing diagnostics to stdout.
Future<void> serveMcp(
  CommentStore store,
  Stream<List<int>> input,
  StreamSink<List<int>> output, {
  Uri? sidecar,
}) async {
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
      final result = await _dispatch(
        store,
        decoded['method'] as String,
        params as Map<String, dynamic>? ?? const {},
        sidecar ?? Uri.parse('http://127.0.0.1:7878'),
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

Future<Object> _dispatch(CommentStore store, String method, Map<String, dynamic> params, Uri sidecar) async {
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
        if (name == 'capture') return await _capture(sidecar, arguments);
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
    'name': 'capture',
    'description': 'Capture fresh PNG content from an open browser preview after reload.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'previewId': {'type': 'string', 'minLength': 1},
        'timeoutSeconds': {'type': 'integer', 'minimum': 1, 'maximum': 300, 'default': 15},
      },
      'required': ['previewId'],
      'additionalProperties': false,
    },
  },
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

Future<Map<String, dynamic>> _capture(Uri sidecar, Map<String, dynamic> arguments) async {
  final preview = _requiredString(arguments, 'previewId');
  final seconds = arguments['timeoutSeconds'] ?? 15;
  if (seconds is! int || seconds < 1 || seconds > 300) throw const _ToolError('timeoutSeconds must be an integer from 1 to 300');
  final client = HttpClient();
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  final guidance = 'no open preview for $preview answered within ${seconds}s; is `redline preview` running and the preview visible in a browser?';
  Future<Map<String, dynamic>> request(String method, String path, [Object? body]) async {
    final remaining = deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) throw TimeoutException(guidance);
    return (() async {
      final request = await client.openUrl(method, sidecar.resolve(path));
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close();
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > 8 * 1024 * 1024) throw const _ToolError('Capture response exceeds 8 MiB');
      }
      if (response.statusCode != 200 && response.statusCode != 201) throw _ToolError('Sidecar returned HTTP ${response.statusCode} for capture. Is `redline preview` running?');
      final value = jsonDecode(utf8.decode(bytes));
      if (value is! Map<String, dynamic>) throw const _ToolError('Invalid capture response from sidecar');
      return value;
    })().timeout(remaining);
  }
  try {
    final queued = await request('POST', '/captures', {'previewId': preview, 'timeoutSeconds': seconds});
    final id = queued['id'];
    if (id is! String || !RegExp(r'^r_[a-zA-Z0-9_]+$').hasMatch(id)) throw const _ToolError('Invalid capture id from sidecar');
    while (DateTime.now().isBefore(deadline)) {
      final result = await request('GET', '/captures/$id');
      if (result['status'] == 'done') {
        final png = result['screenshot'];
        if (png is! String) throw const _ToolError('Sidecar returned no PNG');
        final bytes = base64Decode(png);
        if (bytes.length < 8 || base64Encode(bytes.sublist(0, 8)) != 'iVBORw0KGgo=') throw const _ToolError('Sidecar returned an invalid PNG');
        return {'content': [{'type': 'image', 'mimeType': 'image/png', 'data': png}]};
      }
      if (result['status'] == 'expired') break;
      if (result['status'] != 'pending') throw const _ToolError('Sidecar returned an unknown capture status');
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) break;
      await Future<void>.delayed(remaining < const Duration(milliseconds: 200) ? remaining : const Duration(milliseconds: 200));
    }
    throw _ToolError(guidance);
  } on TimeoutException {
    throw _ToolError(guidance);
  } on SocketException {
    throw _ToolError('Could not reach the capture sidecar at $sidecar; start `redline preview` and check --sidecar.');
  } on FormatException {
    throw const _ToolError('Invalid capture response from sidecar');
  } finally {
    client.close(force: true);
  }
}

class _RpcError implements Exception {
  const _RpcError(this.code, this.message);
  final int code;
  final String message;
}

class _ToolError implements Exception {
  const _ToolError(this.message);
  final String message;
}
