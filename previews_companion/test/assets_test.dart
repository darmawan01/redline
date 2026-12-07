import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redline/redline.dart';
import 'package:redline_example/asset_screen.dart';
import 'package:redline_previews_companion/assets_preview.dart';

void main() {
  testWidgets('companion bundles app image and fonts under package paths', (tester) async {
    await tester.pumpWidget(MaterialApp(home: RedlineScope(
      previewId: 'assets-test', scenario: companionAssets(), child: const AssetScreen(),
    )));
    for (var attempt = 0; attempt < 100 && find.byType(AssetScreen).evaluate().isEmpty; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(find.byType(AssetScreen), findsOneWidget);
    final context = tester.element(find.byType(AssetScreen));
    final bundle = DefaultAssetBundle.of(context);
    await tester.runAsync(() async {
      expect((await bundle.load('assets/images/redline.png')).lengthInBytes, greaterThan(8));
      expect((await bundle.load('packages/redline_example/assets/fonts/Abel-Regular.ttf')).lengthInBytes, greaterThan(1000));
      await precacheImage(const AssetImage('assets/images/redline.png'), context);
    });
    await tester.pump();
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    expect(tester.widget<Text>(find.text('App assets and Abel')).style!.fontFamily, 'Abel');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
