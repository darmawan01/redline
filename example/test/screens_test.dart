import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:redline/redline.dart';
import 'package:redline_example/previews/fakes.dart';
import 'package:redline_example/screens.dart';
import 'package:redline_example/previews/screen_previews.dart' as previews;

void main() {
  testWidgets('GetX text-style extension renders through its preview scenario', (tester) async {
    await tester.pumpWidget(MaterialApp(home: RedlineScope(
      previewId: 'example-theme', scenario: getxThemeDark(), child: previews.themedText(),
    )));
    await tester.pump();
    final title = tester.widget<Text>(find.text('GetX themed text'));
    expect(title.style!.fontWeight, FontWeight.w700);
    expect(Get.isDarkMode, isTrue);
    await tester.pumpWidget(const SizedBox());
    Get.reset();
  });
  testWidgets('GetX data fake renders and receives taps', (tester) async {
    Get.put<ProfileController>(FakeProfileController.data());
    await tester.pumpWidget(const MaterialApp(home: ProfileScreen()));
    expect(find.text('Profile ready'), findsOneWidget);
    await tester.tap(find.text('Tap count: 0'));
    await tester.pump();
    expect(find.text('Tap count: 1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    Get.reset();
  });
  testWidgets('Provider error fake renders independently', (tester) async {
    await tester.pumpWidget(ChangeNotifierProvider<CatalogModel>(
      create: (_) => FakeCatalogModel.error(),
      child: const MaterialApp(home: CatalogScreen()),
    ));
    expect(find.text('Catalog failed'), findsOneWidget);
    await tester.tap(find.text('Tap count: 0'));
    await tester.pump();
    expect(find.text('Tap count: 1'), findsOneWidget);
  });
}
