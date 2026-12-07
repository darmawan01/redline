import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'scenario.dart';

/// A font family declared in the app's pubspec.
class AppFont {
  const AppFont({required this.family, required this.assets});

  final String family;
  final List<String> assets;
}

/// Makes a companion preview use the app's asset paths and font families.
class AppAssetsInjector extends Injector {
  AppAssetsInjector({
    required this.package,
    this.prefixes = const ['assets/'],
    this.fonts = const [],
  });

  final String package;
  final List<String> prefixes;
  final List<AppFont> fonts;

  final Map<AssetBundle, _AppAssetBundle> _bundles = {};

  static final Map<String, Future<void>> _loadedFonts = {};

  @override
  Future<void> setUp() async {
    for (final font in fonts) {
      final existing = _loadedFonts[font.family];
      if (existing != null) {
        await existing;
        continue;
      }
      final loader = FontLoader(font.family);
      for (final asset in font.assets) {
        loader.addFont(rootBundle.load('packages/$package/$asset'));
      }
      final loading = loader.load();
      _loadedFonts[font.family] = loading;
      try {
        await loading;
      } catch (_) {
        _loadedFonts.remove(font.family);
        rethrow;
      }
    }
  }

  @override
  Widget wrap(Widget child) => Builder(
    builder: (context) => DefaultAssetBundle(
      bundle: _bundleFor(DefaultAssetBundle.of(context)),
      child: child,
    ),
  );

  AssetBundle _bundleFor(AssetBundle parent) => _bundles.putIfAbsent(
    parent,
    () => _AppAssetBundle(parent, package, prefixes),
  );

  @override
  void tearDown() => _bundles.clear();
}

class _AppAssetBundle extends CachingAssetBundle {
  _AppAssetBundle(this.parent, this.package, this.prefixes);

  final AssetBundle parent;
  final String package;
  final List<String> prefixes;

  bool _matches(String key) => prefixes.any(key.startsWith);

  @override
  Future<ByteData> load(String key) async {
    if (key == 'AssetManifest.bin' || key == 'AssetManifest.bin.json') {
      final original = await parent.load(key);
      final Uint8List bytes;
      if (key.endsWith('.json')) {
        final json = utf8.decode(original.buffer.asUint8List(
          original.offsetInBytes,
          original.lengthInBytes,
        ));
        bytes = base64.decode(jsonDecode(json) as String);
      } else {
        bytes = original.buffer.asUint8List(
          original.offsetInBytes,
          original.lengthInBytes,
        );
      }
      const codec = StandardMessageCodec();
      final manifest = Map<Object?, Object?>.from(
        codec.decodeMessage(ByteData.sublistView(bytes))! as Map,
      );
      final packagePrefix = 'packages/$package/';
      for (final entry in manifest.entries.toList()) {
        final path = entry.key;
        if (path is String && path.startsWith(packagePrefix)) {
          final local = path.substring(packagePrefix.length);
          if (_matches(local)) {
            // Variant values retain their real package paths.
            manifest[local] = entry.value;
          }
        }
      }
      final encoded = codec.encodeMessage(manifest)!;
      if (!key.endsWith('.json')) return encoded;
      return ByteData.sublistView(Uint8List.fromList(utf8.encode(jsonEncode(
        base64.encode(encoded.buffer.asUint8List(
          encoded.offsetInBytes,
          encoded.lengthInBytes,
        )),
      ))));
    }
    if (_matches(key)) {
      try {
        return await parent.load('packages/$package/$key');
      } catch (_) {
        // Companion-owned assets can still use the same prefixes.
      }
    }
    return parent.load(key);
  }
}
