import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:redline_cli/redline_cli.dart';
import 'package:test/test.dart';

const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=';
Map<String, dynamic> input([String preview = 'test#one']) => {
  'previewId': preview, 'scenario': 'data', 'source': null,
  'widget': 'Text', 'ancestors': ['Column'], 'comment': 'Change this',
  'viewport': {'w': 390, 'h': 844}, 'anchor': {'x': .3, 'y': .4}, 'screenshot': png,
};

void main() {
  late Directory root;
  late CommentStore store;
  setUp(() { root = Directory.systemTemp.createTempSync('redline_test_'); store = CommentStore(root.path); });
  tearDown(() => root.deleteSync(recursive: true));

  test('folded replies, resolution and reopen survive reopening store', () {
    final id = store.create(input())['id'];
    store.append({'type': 'replied', 'id': id, 'note': 'Working on it'});
    store.append({'type': 'resolved', 'id': id, 'status': 'fixed', 'note': 'Changed'});
    expect(store.list().single['status'], 'fixed');
    store.append({'type': 'reopened', 'id': id, 'note': 'Try again'});
    final record = CommentStore(root.path).list().single;
    expect(record['status'], 'open');
    expect(record['replies'], ['Working on it']);
    expect(record['note'], 'Try again');
    expect(File('${root.path}/.redline/comments.jsonl').readAsLinesSync(), hasLength(4));
  });
  test('filtered records retain screenshots and distinct ids', () {
    final a = store.create(input());
    final b = store.create(input('test#two'));
    expect(a['id'], isNot(b['id']));
    expect(store.list(previewId: 'test#one'), hasLength(1));
    expect(store.shot(a['id']).readAsBytesSync(), base64Decode(png));
    expect(a.containsKey('screenshot'), isFalse);
  });
  test('wontfix folds and unknown events do not remove comments', () {
    final id = store.create(input())['id'];
    store.append({'type': 'resolved', 'id': id, 'status': 'wontfix', 'note': 'Intentional'});
    store.append({'type': 'future', 'id': id});
    expect(store.list().single['status'], 'wontfix');
  });
  test('invalid PNG creates no event', () {
    expect(() => store.create({...input(), 'screenshot': 'bad'}), throwsFormatException);
    expect(store.list(), isEmpty);
    expect(() => store.shot('../../escape'), throwsFormatException);
  });
  test('invalid pin geometry is rejected before persisting', () {
    expect(() => store.create({...input(), 'anchor': {'x': 'bad', 'y': 0}}), throwsFormatException);
    expect(() => store.create({...input(), 'viewport': {'w': 0, 'h': 500}}), throwsFormatException);
    expect(store.list(), isEmpty);
  });

  group('HTTP', () {
    late HttpServer server;
    late Uri url;
    setUp(() async { server = await serve(store, port: 0); url = Uri.parse('http://127.0.0.1:${server.port}/comments'); });
    tearDown(() => server.close(force: true));
    test('POST, GET filter and screenshot roundtrip', () async {
      final post = await http.post(url, body: jsonEncode(input()));
      expect(post.statusCode, 201);
      final record = jsonDecode(post.body);
      final get = await http.get(url.replace(queryParameters: {'preview': 'test#one'}));
      expect(jsonDecode(get.body), hasLength(1));
      final empty = await http.get(url.replace(queryParameters: {'preview': 'missing'}));
      expect(jsonDecode(empty.body), isEmpty);
      final shot = await http.get(Uri.parse('$url/${record['id']}/shot.png'));
      expect(shot.headers['content-type'], 'image/png');
      expect(shot.bodyBytes, base64Decode(png));
    });
    test('CORS accepts local origins and preflight', () async {
      for (final origin in ['http://localhost:9000', 'http://127.0.0.1:5000']) {
        final request = http.Request('OPTIONS', url)..headers['origin'] = origin;
        final client = http.Client();
        try {
          final result = await client.send(request);
          expect(result.statusCode, 204);
          expect(result.headers['access-control-allow-origin'], origin);
          await result.stream.drain<void>();
        } finally {
          client.close();
        }
      }
    });
    test('CORS rejects external, deceptive and null origins', () async {
      for (final origin in ['https://example.com', 'http://localhost.evil:80', 'null', 'http://localhost/path']) {
        final response = await http.get(url, headers: {'origin': origin});
        expect(response.statusCode, 403);
        expect(response.headers.containsKey('access-control-allow-origin'), isFalse);
      }
    });
    test('malformed requests return 400 and unknown paths return 404', () async {
      for (final body in ['{', '[]', '{}', jsonEncode({...input(), 'screenshot': 4})]) {
        expect((await http.post(url, body: body)).statusCode, 400);
      }
      expect((await http.get(Uri.parse('$url/c_missing/shot.png'))).statusCode, 404);
      expect((await http.get(url.resolve('/missing'))).statusCode, 404);
    });
  });
}
