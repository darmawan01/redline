import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redline/redline.dart';
import 'package:redline_previews_companion/catalog_preview.dart';

void main() {
  testWidgets('companion wraps an app widget with its own fake', (tester) async {
    await tester.pumpWidget(MaterialApp(home: RedlineScope(
      previewId: 'companion#test', scenario: companionData(), child: catalog(),
    )));
    await tester.pump();
    await tester.pump();
    expect(find.text('Provider: companion fake'), findsOneWidget);
    expect(find.text('Catalog ready'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
