import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:redline/redline.dart';
import 'package:redline_example/screens.dart';
import 'redline_reload.g.dart';

class CompanionCatalogInjector extends Injector {
  late CatalogModel model;
  @override
  void setUp() { model = CatalogModel(state: LoadState.data, label: 'companion fake'); }
  @override
  Widget wrap(Widget child) => ChangeNotifierProvider<CatalogModel>.value(value: model, child: child);
  @override
  void tearDown() { model.dispose(); }
}

Scenario companionData() => Scenario(name: 'companionData', injectors: [CompanionCatalogInjector()]);

@RedlinePreview(name: 'Companion catalog', group: 'Companion', previewId: 'companion/lib/catalog_preview.dart#catalog', scenario: companionData)
Widget catalog() {
  // Keep the generated dependency in the previewer's import graph.
  assert(redlineReloadStamp.isNotEmpty);
  return const CatalogScreen();
}
