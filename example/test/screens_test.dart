import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:redline_example/previews/fakes.dart';
import 'package:redline_example/screens.dart';

void main() {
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
