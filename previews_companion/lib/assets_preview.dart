import 'package:flutter/widgets.dart';
import 'package:redline/redline.dart';
import 'package:redline_example/asset_screen.dart';
import 'redline_reload.g.dart';

Scenario companionAssets() => Scenario(name: 'appAssets', alignTop: true, injectors: [
  AppAssetsInjector(package: 'redline_example', prefixes: ['assets/'], fonts: [
    AppFont(family: 'Abel', assets: ['assets/fonts/Abel-Regular.ttf']),
  ]),
]);

@RedlinePreview(name: 'App assets and fonts', group: 'Companion',
  size: Size(300, 180), previewId: 'lib/assets_preview.dart#assets', scenario: companionAssets)
Widget assets() {
  assert(redlineReloadStamp.isNotEmpty);
  return const AssetScreen();
}
