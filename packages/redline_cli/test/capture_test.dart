import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:redline_cli/redline_cli.dart';
import 'package:test/test.dart';

const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('redline_capture_'));
  tearDown(() => root.deleteSync(recursive: true));

  test('queue filters previews, expires and rejects late uploads', () {
    var now = DateTime.utc(2026);
    final store = CaptureStore(root.path, clock: () => now);
    final first = store.create('one');
    store.create('two');
    expect(store.pending('one').single['id'], first['id']);
    now = now.add(const Duration(seconds: 15));
    expect(store.pending('one'), isEmpty);
    expect(store.get(first['id'])!['status'], 'expired');
    expect(() => store.complete(first['id'], png), throwsStateError);
    expect(() => store.create(''), throwsFormatException);
    expect(() => store.create('one', timeoutSeconds: 0), throwsFormatException);
  });

  test('completed capture persists PNG and accepts only first valid upload', () {
    final store = CaptureStore(root.path);
    final id = store.create('one')['id'] as String;
    expect(() => store.complete(id, 'bad'), throwsFormatException);
    expect(store.get(id)!['status'], 'pending');
    store.complete(id, png);
    expect(store.get(id)!['screenshot'], png);
    expect(File('${root.path}/.redline/captures/$id.png').readAsBytesSync(), base64Decode(png));
    expect(() => store.complete(id, png), throwsStateError);
    expect(store.get('../escape'), isNull);
    expect(store.pending('one'), isEmpty);
  });

  test('HTTP queue, preview polling, upload, status and invalid requests', () async {
    final server = await serve(CommentStore(root.path), port: 0);
    addTearDown(() => server.close(force: true));
    final url = Uri.parse('http://127.0.0.1:${server.port}/captures');
    final queued = await http.post(url, body: jsonEncode({'previewId': 'one'}));
    expect(queued.statusCode, 201);
    final id = jsonDecode(queued.body)['id'];
    final pending = await http.get(url.resolve('/captures/pending?preview=one'));
    expect(jsonDecode(pending.body).single['id'], id);
    final status = url.resolve('/captures/$id');
    expect(jsonDecode((await http.get(status)).body)['status'], 'pending');
    expect((await http.post(status, body: jsonEncode({'screenshot': png}))).statusCode, 200);
    expect(jsonDecode((await http.get(status)).body)['screenshot'], png);
    expect((await http.post(status, body: jsonEncode({'screenshot': png}))).statusCode, 409);
    expect((await http.get(url.resolve('/captures/missing'))).statusCode, 404);
    for (final body in ['{}', '[]', '{', '{"previewId":"one","timeoutSeconds":0}']) {
      expect((await http.post(url, body: body)).statusCode, 400);
    }
  });

  test('MCP capture reaches fake sidecar and returns image', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var polls = 0;
    server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      if (request.method == 'POST') {
        final body = jsonDecode(await utf8.decoder.bind(request).join());
        expect(body['previewId'], 'one');
        expect(body['timeoutSeconds'], 15);
        request.response.statusCode = 201;
        request.response.write('{"id":"r_fake","status":"pending"}');
      } else {
        polls++;
        request.response.write(jsonEncode({'status': 'done', 'screenshot': png}));
      }
      await request.response.close();
    });
    final result = await captureMcp(root.path, Uri.parse('http://127.0.0.1:${server.port}'));
    expect(result['content'].single, {'type': 'image', 'mimeType': 'image/png', 'data': png});
    expect(polls, 1);
  });

  test('HTTP expiry removes pending requests and refuses late PNGs', () async {
    var now = DateTime.utc(2026);
    final captures = CaptureStore(root.path, clock: () => now);
    final server = await serve(CommentStore(root.path), port: 0, captures: captures);
    addTearDown(() => server.close(force: true));
    final base = Uri.parse('http://127.0.0.1:${server.port}');
    final post = await http.post(base.resolve('/captures'), body: '{"previewId":"one","timeoutSeconds":1}');
    final id = jsonDecode(post.body)['id'];
    now = now.add(const Duration(seconds: 1));
    expect(jsonDecode((await http.get(base.resolve('/captures/pending?preview=one'))).body), isEmpty);
    expect(jsonDecode((await http.get(base.resolve('/captures/$id'))).body)['status'], 'expired');
    expect((await http.post(base.resolve('/captures/$id'), body: jsonEncode({'screenshot': png}))).statusCode, 409);
  });

  test('MCP sidecar that never answers is bounded by the requested timeout', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {});
    final watch = Stopwatch()..start();
    final result = await captureMcp(root.path, Uri.parse('http://127.0.0.1:${server.port}'), timeoutSeconds: 1);
    expect(result['isError'], isTrue);
    expect(result['content'].single['text'], contains('within 1s'));
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });

  test('HTTP deadline crossing during final validation returns conflict', () async {
    var calls = 0;
    final captures = CaptureStore(root.path, clock: () {
      calls++;
      return DateTime.utc(2026).add(Duration(seconds: calls >= 5 ? 16 : 0));
    });
    final server = await serve(CommentStore(root.path), port: 0, captures: captures);
    addTearDown(() => server.close(force: true));
    final base = Uri.parse('http://127.0.0.1:${server.port}');
    final queued = await http.post(base.resolve('/captures'), body: '{"previewId":"one"}');
    final id = jsonDecode(queued.body)['id'];
    final response = await http.post(base.resolve('/captures/$id'), body: jsonEncode({'screenshot': png}));
    expect(response.statusCode, 409);
  });

  test('MCP expired capture gives actionable browser guidance', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      request.response.statusCode = request.method == 'POST' ? 201 : 200;
      request.response.write(request.method == 'POST' ? '{"id":"r_fake"}' : '{"status":"expired"}');
      await request.response.close();
    });
    final result = await captureMcp(root.path, Uri.parse('http://127.0.0.1:${server.port}'));
    expect(result['isError'], isTrue);
    expect(result['content'].single['text'], contains('no open preview for one answered within 15s'));
  });
}

Future<dynamic> captureMcp(String root, Uri sidecar, {int? timeoutSeconds}) async {
  final output = StreamController<List<int>>();
  final responses = output.stream.transform(utf8.decoder).join();
  await serveMcp(CommentStore(root), Stream.value(utf8.encode('${jsonEncode({
    'jsonrpc': '2.0', 'id': 1, 'method': 'tools/call',
    'params': {'name': 'capture', 'arguments': {'previewId': 'one', if (timeoutSeconds != null) 'timeoutSeconds': timeoutSeconds}},
  })}\n')), output.sink, sidecar: sidecar);
  await output.close();
  return jsonDecode(await responses)['result'];
}
