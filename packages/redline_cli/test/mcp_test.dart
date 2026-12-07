import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:redline_cli/redline_cli.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late CommentStore store;

  setUp(() {
    root = Directory.systemTemp.createTempSync('redline_mcp_');
    store = CommentStore(root.path);
  });

  tearDown(() => root.deleteSync(recursive: true));

  Future<List<Map<String, dynamic>>> exchange(List<Object> requests) async {
    final input = StreamController<List<int>>();
    final output = StreamController<List<int>>();
    final responses = output.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .map((line) => jsonDecode(line) as Map<String, dynamic>)
        .toList();
    final serving = serveMcp(store, input.stream, output.sink);
    for (final request in requests) {
      final message = request is String ? request : jsonEncode(request);
      // Split messages across byte chunks to exercise the stream decoder.
      final bytes = utf8.encode('$message\n');
      input.add(bytes.sublist(0, bytes.length ~/ 2));
      input.add(bytes.sublist(bytes.length ~/ 2));
    }
    await input.close();
    await serving;
    await output.close();
    return responses;
  }

  Map<String, dynamic> request(String method, [Map<String, dynamic>? params]) => {
    'jsonrpc': '2.0', 'id': 1, 'method': method,
    if (params != null) 'params': params,
  };

  Map<String, dynamic> call(String name, Map<String, dynamic> arguments) =>
      request('tools/call', {'name': name, 'arguments': arguments});

  Object? textValue(Map<String, dynamic> response) => jsonDecode(
    ((response['result'] as Map)['content'] as List).first['text'] as String,
  );

  Map<String, dynamic> createComment({String preview = 'test#one'}) => store.create({
    'previewId': preview,
    'scenario': 'data',
    'source': null,
    'widget': 'Text',
    'ancestors': ['Column'],
    'comment': 'Change this',
    'viewport': {'w': 390, 'h': 844},
    'anchor': {'x': .3, 'y': .4},
    'screenshot': 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
  });

  test('negotiates initialization and advertises the five tools', () async {
    final responses = await exchange([
      request('initialize', {'protocolVersion': '2024-11-05'}),
      {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
      request('tools/list'),
      request('ping'),
    ]);
    expect(responses, hasLength(3));
    expect(responses[0]['result']['protocolVersion'], '2024-11-05');
    expect(responses[0]['result']['capabilities'], contains('tools'));
    expect(
      (responses[1]['result']['tools'] as List).map((tool) => tool['name']),
      ['capture', 'list_comments', 'get_comment', 'reply', 'resolve'],
    );
    expect(responses[2]['result'], isEmpty);
  });

  test('negotiates newer and unsupported protocol versions', () async {
    final responses = await exchange([
      request('initialize', {'protocolVersion': '2025-03-26'}),
      request('initialize', {'protocolVersion': '2025-06-18'}),
      request('initialize', {'protocolVersion': 'unknown'}),
    ]);
    expect(responses.map((r) => r['result']['protocolVersion']),
        ['2025-03-26', '2025-06-18', '2025-06-18']);
  });

  test('returns protocol errors and continues after malformed input', () async {
    final responses = await exchange([
      '{broken',
      [],
      request('missing'),
      request('tools/call', {'name': 'missing'}),
      request('tools/call', {'name': 'reply', 'arguments': []}),
      request('ping'),
    ]);
    expect(responses.take(5).map((r) => r['error']['code']),
        [-32700, -32600, -32601, -32602, -32602]);
    expect(responses.last['result'], isEmpty);
  });

  test('returns tool errors for invalid status, arguments and absent ids', () async {
    final responses = await exchange([
      call('list_comments', {'status': 'bad'}),
      call('list_comments', {'preview': 42}),
      call('get_comment', {}),
      call('get_comment', {'id': 'missing'}),
      call('reply', {'id': 'missing', 'note': 'Hello'}),
    ]);
    expect(responses.every((r) => r['result']['isError'] == true), isTrue);
    expect(store.list(), isEmpty);
  });

  test('lists an empty store as text', () async {
    final response = (await exchange([call('list_comments', {})])).single;
    expect(textValue(response), isEmpty);
  });

  test('returns the comment record and a PNG image content block', () async {
    final record = createComment();
    final response = (await exchange([
      call('get_comment', {'id': record['id']}),
    ])).single;
    final content = response['result']['content'] as List;
    expect(jsonDecode(content[0]['text'] as String), record);
    expect(content[1]['type'], 'image');
    expect(content[1]['mimeType'], 'image/png');
    expect(base64Decode(content[1]['data'] as String),
        store.shot(record['id'] as String).readAsBytesSync());
  });

  test('appends replies and resolutions through the shared store', () async {
    final record = createComment();
    final id = record['id'];
    final responses = await exchange([
      call('reply', {'id': id, 'note': 'Working on it'}),
      call('resolve', {'id': id, 'note': 'Adjusted spacing', 'status': 'fixed'}),
      call('list_comments', {}),
      call('list_comments', {'status': 'fixed'}),
    ]);
    expect((textValue(responses[0]) as Map)['replies'], ['Working on it']);
    expect((textValue(responses[1]) as Map)['status'], 'fixed');
    expect((textValue(responses[1]) as Map)['note'], 'Adjusted spacing');
    expect(textValue(responses[2]), isEmpty);
    expect((textValue(responses[3]) as List).single['id'], id);
    expect(CommentStore(root.path).list().single['status'], 'fixed');
  });

  test('filters by preview and permits wontfix resolutions', () async {
    final first = createComment();
    final second = createComment(preview: 'test#two');
    final responses = await exchange([
      call('list_comments', {'preview': 'test#one'}),
      call('resolve', {'id': second['id'], 'note': 'Intentional', 'status': 'wontfix'}),
      call('list_comments', {'status': 'wontfix', 'preview': 'test#two'}),
    ]);
    expect((textValue(responses[0]) as List).single['id'], first['id']);
    expect((textValue(responses[2]) as List).single['id'], second['id']);
  });

  test('lists newer comments before older comments', () async {
    final first = createComment();
    // Separate timestamps even on filesystems/clocks with millisecond precision.
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final second = createComment();
    final response = (await exchange([call('list_comments', {})])).single;
    expect((textValue(response) as List).map((record) => record['id']),
        [second['id'], first['id']]);
  });

  test('orders timestamps with different fractional precision chronologically', () async {
    final older = createComment();
    final newer = createComment();
    for (final entry in [
      {...older, 'createdAt': '2026-12-07T12:00:00.123Z'},
      {...newer, 'createdAt': '2026-12-07T12:00:00.123001Z'},
    ]) {
      store.append({'type': 'created', 'id': entry['id'], 'record': entry});
    }
    final response = (await exchange([call('list_comments', {})])).single;
    expect((textValue(response) as List).map((record) => record['id']),
        [newer['id'], older['id']]);
  });

  test('invalid writes leave existing comments unchanged', () async {
    final record = createComment();
    final responses = await exchange([
      call('reply', {'id': record['id'], 'note': '  '}),
      call('resolve', {'id': record['id'], 'note': 'Done', 'status': 'open'}),
    ]);
    expect(responses.every((r) => r['result']['isError'] == true), isTrue);
    expect(store.list().single, record);
  });
}
