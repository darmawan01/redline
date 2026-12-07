import 'dart:convert';
import 'dart:io';

import 'store.dart';
import 'captures.dart';

Future<HttpServer> serve(CommentStore store, {int port = 7878, CaptureStore? captures}) async {
  final captureStore = captures ?? CaptureStore(store.directory.parent.path);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  server.listen((request) async {
    final response = request.response;
    final origin = request.headers.value('origin');
    if (origin != null) {
      final uri = Uri.tryParse(origin);
      if (uri == null || uri.scheme != 'http' ||
          !['localhost', '127.0.0.1'].contains(uri.host) ||
          uri.userInfo.isNotEmpty || uri.path.isNotEmpty || uri.hasQuery || uri.hasFragment) {
        response.statusCode = HttpStatus.forbidden;
        await response.close();
        return;
      }
      response.headers.set('Access-Control-Allow-Origin', origin);
      response.headers.set('Vary', 'Origin');
      response.headers.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
      response.headers.set('Access-Control-Allow-Headers', 'Content-Type');
    }
    void json(Object data, [int status = HttpStatus.ok]) {
      response.statusCode = status;
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(data));
    }

    try {
      final path = request.uri.path;
      if (request.method == 'OPTIONS') {
        response.statusCode = HttpStatus.noContent;
      } else if (path == '/captures/pending' && request.method == 'GET') {
        final preview = request.uri.queryParameters['preview'];
        if (preview == null || preview.isEmpty) throw const FormatException('preview is required');
        json(captureStore.pending(preview));
      } else if (path == '/captures' && request.method == 'POST') {
        final input = await _readJson(request);
        final preview = input['previewId'];
        final timeout = input['timeoutSeconds'] ?? 15;
        if (preview is! String || timeout is! int) throw const FormatException('Expected previewId string and timeoutSeconds integer');
        json(captureStore.create(preview, timeoutSeconds: timeout), HttpStatus.created);
      } else if (RegExp(r'^/captures/r_[a-zA-Z0-9_]+$').hasMatch(path) && ['GET', 'POST'].contains(request.method)) {
        final id = path.split('/').last;
        final record = captureStore.get(id);
        if (record == null) {
          json({'error': 'Capture not found'}, HttpStatus.notFound);
        } else if (request.method == 'GET') {
          json(record);
        } else if (record['status'] != 'pending') {
          json({'error': 'Capture is no longer pending'}, HttpStatus.conflict);
        } else {
          final input = await _readJson(request);
          if (input['screenshot'] is! String) throw const FormatException('screenshot must be a base64 PNG');
          // Reading an upload can cross the request's deadline.
          if (captureStore.get(id)!['status'] != 'pending') {
            json({'error': 'Capture is no longer pending'}, HttpStatus.conflict);
          } else {
            try {
              captureStore.complete(id, input['screenshot'] as String);
              json(captureStore.get(id)!);
            } on StateError {
              json({'error': 'Capture is no longer pending'}, HttpStatus.conflict);
            }
          }
        }
      } else if (path == '/comments' && request.method == 'GET') {
        json(store.list(previewId: request.uri.queryParameters['preview']));
      } else if (path == '/comments' && request.method == 'POST') {
        // Bound the upload before decoding. Screenshots are limited to 8 MiB JSON.
        final input = await _readJson(request);
        json(store.create(input), HttpStatus.created);
      } else if (request.method == 'GET' && RegExp(r'^/comments/c_[a-zA-Z0-9_]+/shot\.png$').hasMatch(path)) {
        final file = store.shot(path.split('/')[2]);
        if (file.existsSync()) {
          response.headers.contentType = ContentType('image', 'png');
          response.add(file.readAsBytesSync());
        } else {
          json({'error': 'Screenshot not found'}, HttpStatus.notFound);
        }
      } else {
        json({'error': 'Route not found'}, HttpStatus.notFound);
      }
    } on FormatException catch (error) {
      json({'error': error.message}, HttpStatus.badRequest);
    } on TypeError {
      json({'error': 'Invalid field type'}, HttpStatus.badRequest);
    } catch (_) {
      json({'error': 'Store operation failed'}, HttpStatus.internalServerError);
    } finally {
      await response.close();
    }
  });
  return server;
}

Future<Map<String, dynamic>> _readJson(HttpRequest request) async {
  final bytes = <int>[];
  await for (final chunk in request) {
    bytes.addAll(chunk);
    if (bytes.length > 8 * 1024 * 1024) throw const FormatException('Request exceeds 8 MiB');
  }
  final input = jsonDecode(utf8.decode(bytes));
  if (input is! Map<String, dynamic>) throw const FormatException('Expected JSON object');
  return input;
}
