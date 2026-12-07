import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:redline/src/overlay.dart';

void main() {
  testWidgets('answers a pending capture with a content-only PNG', (tester) async {
    final sidecar = _CaptureSidecar();
    await tester.pumpWidget(_preview(sidecar.client, Colors.red));
    await _waitForUpload(tester, sidecar);

    expect(sidecar.requestedPreview, 'lib/capture.dart#capture');
    expect(sidecar.uploadedId, 'capture_1');
    final pixels = await tester.runAsync(() => _decode(sidecar.png!));
    expect(pixels!.width, 200);
    expect(pixels.height, 100);
    // The comment toggle is in the top-right corner. A solid image proves
    // the overlay chrome was excluded from the screenshot boundary.
    for (var offset = 0; offset < pixels.bytes.length; offset += 4) {
      expect(pixels.bytes.sublist(offset, offset + 4), [244, 67, 54, 255]);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('captures the painted content after reassemble', (tester) async {
    final sidecar = _CaptureSidecar()..pending = false;
    await tester.pumpWidget(_preview(sidecar.client, Colors.red));
    await tester.pump();
    final reload = tester.binding.reassembleApplication();
    await tester.pump();
    await reload;
    await tester.pumpWidget(_preview(sidecar.client, Colors.blue));
    sidecar.pending = true;
    await _waitForUpload(tester, sidecar);

    final pixels = await tester.runAsync(() => _decode(sidecar.png!));
    expect(pixels!.bytes.sublist(0, 4), [33, 150, 243, 255]);
    expect(sidecar.uploads, 1);
    await tester.pumpWidget(const SizedBox());
  });
}

Widget _preview(http.Client client, Color color) => MaterialApp(
  home: Center(
    child: SizedBox(
      width: 200,
      height: 100,
      child: RedlineOverlay(
        previewId: 'lib/capture.dart#capture',
        scenario: 'capture',
        client: client,
        child: ColoredBox(color: color),
      ),
    ),
  ),
);

Future<void> _waitForUpload(WidgetTester tester, _CaptureSidecar sidecar) async {
  for (var attempt = 0; attempt < 50 && sidecar.png == null; attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  expect(sidecar.png, isNotNull, reason: 'The preview must answer the request.');
}

class _CaptureSidecar {
  bool pending = true;
  Uint8List? png;
  String? requestedPreview;
  String? uploadedId;
  int uploads = 0;

  late final client = MockClient((request) async {
    if (request.method == 'GET' && request.url.path == '/comments') {
      return http.Response('[]', 200);
    }
    if (request.method == 'GET' && request.url.path == '/captures/pending') {
      requestedPreview = request.url.queryParameters['preview'];
      return http.Response(pending ? '[{"id":"capture_1"}]' : '[]', 200);
    }
    if (request.method == 'POST' && request.url.path == '/captures/capture_1') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      png = base64Decode(body['screenshot'] as String);
      uploadedId = request.url.pathSegments.last;
      uploads++;
      pending = false;
      return http.Response('{"status":"done"}', 200);
    }
    return http.Response('Not found', 404);
  });
}

Future<({int width, int height, Uint8List bytes})> _decode(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  try {
    final frame = await codec.getNextFrame();
    try {
      final bytes = await frame.image.toByteData();
      return (
        width: frame.image.width,
        height: frame.image.height,
        bytes: bytes!.buffer.asUint8List(),
      );
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}
