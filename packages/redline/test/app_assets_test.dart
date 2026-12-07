import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redline/src/app_assets.dart';

class _MemoryBundle extends CachingAssetBundle {
  _MemoryBundle(this.files);

  final Map<String, ByteData> files;
  final List<String> requests = [];

  @override
  Future<ByteData> load(String key) async {
    requests.add(key);
    final data = files[key];
    if (data == null) throw FlutterError('Missing $key');
    return data;
  }
}

ByteData _bytes(List<int> bytes) =>
    ByteData.sublistView(Uint8List.fromList(bytes));

void main() {
  testWidgets('rewrites app asset keys and falls back to companion assets', (
    tester,
  ) async {
    final parent = _MemoryBundle({
      'packages/demo/assets/logo.png': _bytes([1, 2]),
      'assets/local.png': _bytes([3]),
      'icons/mark.svg': _bytes([4]),
    });
    late AssetBundle bundle;
    await tester.pumpWidget(DefaultAssetBundle(
      bundle: parent,
      child: AppAssetsInjector(package: 'demo').wrap(Builder(
        builder: (context) {
          bundle = DefaultAssetBundle.of(context);
          return const SizedBox();
        },
      )),
    ));

    expect((await bundle.load('assets/logo.png')).getUint8(0), 1);
    expect((await bundle.load('assets/local.png')).getUint8(0), 3);
    expect((await bundle.load('icons/mark.svg')).getUint8(0), 4);
    expect(parent.requests, [
      'packages/demo/assets/logo.png',
      'packages/demo/assets/local.png',
      'assets/local.png',
      'icons/mark.svg',
    ]);
  });

  testWidgets('supports custom prefixes and leaves package keys unchanged', (
    tester,
  ) async {
    final parent = _MemoryBundle({
      'packages/demo/images/logo.png': _bytes([7]),
    });
    late AssetBundle bundle;
    await tester.pumpWidget(DefaultAssetBundle(
      bundle: parent,
      child: AppAssetsInjector(
        package: 'demo',
        prefixes: const ['images/'],
      ).wrap(Builder(
        builder: (context) {
          bundle = DefaultAssetBundle.of(context);
          return const SizedBox();
        },
      )),
    ));
    await bundle.load('images/logo.png');
    await bundle.load('packages/demo/images/logo.png');
    expect(parent.requests, [
      'packages/demo/images/logo.png',
      'packages/demo/images/logo.png',
    ]);
  });

  testWidgets('AssetImage resolves package density variants from app paths', (
    tester,
  ) async {
    const codec = StandardMessageCodec();
    final parent = _MemoryBundle({
      'AssetManifest.bin': codec.encodeMessage({
        'packages/demo/assets/logo.png': [
          {'asset': 'packages/demo/assets/logo.png', 'dpr': 1.0},
          {'asset': 'packages/demo/assets/2.0x/logo.png', 'dpr': 2.0},
        ],
      })!,
    });
    late AssetBundle bundle;
    await tester.pumpWidget(DefaultAssetBundle(
      bundle: parent,
      child: AppAssetsInjector(package: 'demo').wrap(Builder(
        builder: (context) {
          bundle = DefaultAssetBundle.of(context);
          return const SizedBox();
        },
      )),
    ));
    final key = await const AssetImage('assets/logo.png').obtainKey(
      ImageConfiguration(bundle: bundle, devicePixelRatio: 2),
    );
    expect(key.name, 'packages/demo/assets/2.0x/logo.png');
    expect(key.scale, 2);
  });

  testWidgets('aliases the web JSON asset manifest without dropping keys', (
    tester,
  ) async {
    const codec = StandardMessageCodec();
    final manifest = codec.encodeMessage({
      'packages/demo/assets/logo.png': [
        {'asset': 'packages/demo/assets/logo.png', 'dpr': 1.0},
      ],
      'assets/local.png': [
        {'asset': 'assets/local.png', 'dpr': 1.0},
      ],
    })!;
    final parent = _MemoryBundle({
      'AssetManifest.bin.json': _bytes(utf8.encode(jsonEncode(base64.encode(
        manifest.buffer.asUint8List(
          manifest.offsetInBytes,
          manifest.lengthInBytes,
        ),
      )))),
    });
    late AssetBundle bundle;
    await tester.pumpWidget(DefaultAssetBundle(
      bundle: parent,
      child: AppAssetsInjector(package: 'demo').wrap(Builder(
        builder: (context) {
          bundle = DefaultAssetBundle.of(context);
          return const SizedBox();
        },
      )),
    ));
    final encoded = await bundle.loadString('AssetManifest.bin.json');
    final decoded = codec.decodeMessage(ByteData.sublistView(
      base64.decode(jsonDecode(encoded) as String),
    )) as Map;
    expect(decoded.keys, containsAll([
      'assets/logo.png',
      'packages/demo/assets/logo.png',
      'assets/local.png',
    ]));
    expect(decoded['assets/logo.png'], decoded['packages/demo/assets/logo.png']);
  });

  testWidgets('Image.asset paints a package PNG through the inherited bundle', (
    tester,
  ) async {
    final png = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, 2, 2),
        ui.Paint()..color = const ui.Color(0xffff0000),
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(2, 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      return bytes!;
    });
    final parent = _MemoryBundle({
      'packages/demo/assets/logo.png': png!,
      'AssetManifest.bin': const StandardMessageCodec().encodeMessage({})!,
    });
    late BuildContext imageContext;
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: DefaultAssetBundle(
        bundle: parent,
        child: AppAssetsInjector(package: 'demo').wrap(Builder(
          builder: (context) {
            imageContext = context;
            return Image.asset('assets/logo.png', width: 20, height: 20);
          },
        )),
      ),
    ));
    await tester.runAsync(() => precacheImage(
      const AssetImage('assets/logo.png'),
      imageContext,
    ));
    await tester.pump();
    final rendered = tester.widget<RawImage>(find.byType(RawImage));
    expect(rendered.image, isNotNull);
    expect(rendered.image!.width, 2);
    expect(rendered.image!.height, 2);
    expect(parent.requests, contains('packages/demo/assets/logo.png'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('loads a font family once across injector instances', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final fontBytes = await File(
        '../../example/assets/fonts/Abel-Regular.ttf',
      ).readAsBytes();
      final requests = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'flutter/assets',
        (message) async {
          final key = utf8.decode(message!.buffer.asUint8List(
            message.offsetInBytes,
            message.lengthInBytes,
          ));
          requests.add(key);
          return ByteData.sublistView(fontBytes);
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMessageHandler(
          'flutter/assets',
          null,
        );
      });
      const font = AppFont(
        family: 'RedlineTestOnce',
        assets: ['assets/fonts/Abel-Regular.ttf'],
      );
      final first = AppAssetsInjector(package: 'demo', fonts: [font]);
      final second = AppAssetsInjector(package: 'demo', fonts: [font]);
      await Future.wait([first.setUp(), second.setUp()]);
      await first.setUp();
      expect(requests, ['packages/demo/assets/fonts/Abel-Regular.ttf']);
    });
  });

  testWidgets('retries font loading after a missing package font', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final fontBytes = await File(
        '../../example/assets/fonts/Abel-Regular.ttf',
      ).readAsBytes();
      var requests = 0;
      tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'flutter/assets',
        (message) async {
          requests++;
          if (requests == 1) return null;
          return ByteData.sublistView(fontBytes);
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMessageHandler(
          'flutter/assets',
          null,
        );
      });
      final injector = AppAssetsInjector(
        package: 'demo',
        fonts: const [AppFont(
          family: 'RedlineTestRetry',
          assets: ['assets/fonts/Abel-Regular.ttf'],
        )],
      );
      await expectLater(injector.setUp(), throwsFlutterError);
      await injector.setUp();
      expect(requests, 2);
    });
  });
}
