import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:redline/redline.dart';
import 'package:redline_getx/redline_getx.dart';
import '../screens.dart';

class FakeProfileController extends ProfileController {
  FakeProfileController.loading() : super(initial: LoadState.loading, label: 'FAKE A loading');
  FakeProfileController.data() : super(initial: LoadState.data, label: 'FAKE B data');
  FakeProfileController.error() : super(initial: LoadState.error, label: 'FAKE C error');
}

class FakeCatalogModel extends CatalogModel {
  FakeCatalogModel.data() : super(state: LoadState.data, label: 'fake data');
  FakeCatalogModel.error() : super(state: LoadState.error, label: 'fake error');
}

class CatalogInjector extends Injector {
  CatalogInjector(this.create);
  final CatalogModel Function() create;
  late CatalogModel model;
  @override
  void setUp() { model = create(); }
  @override
  Widget wrap(Widget child) => ChangeNotifierProvider<CatalogModel>.value(value: model, child: child);
  @override
  void tearDown() { model.dispose(); }
}

Scenario profileLoading() => Scenario(name: 'profileLoading', injectors: [
  GetxInjector<ProfileController>(FakeProfileController.loading),
]);
Scenario profileData() => Scenario(name: 'profileData', injectors: [
  GetxInjector<ProfileController>(FakeProfileController.data),
]);
Scenario profileError() => Scenario(name: 'profileError', injectors: [
  GetxInjector<ProfileController>(FakeProfileController.error),
]);
Scenario catalogData() => Scenario(name: 'catalogData', injectors: [CatalogInjector(FakeCatalogModel.data)]);
Scenario catalogError() => Scenario(name: 'catalogError', injectors: [CatalogInjector(FakeCatalogModel.error)]);

Scenario getxThemeLight() => Scenario(name: 'getxThemeLight', injectors: [
  GetxContextInjector(theme: ThemeData.light()),
]);
Scenario getxThemeDark() => Scenario(name: 'getxThemeDark', injectors: [
  GetxContextInjector(theme: ThemeData.dark()),
]);
