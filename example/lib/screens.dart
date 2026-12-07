import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

enum LoadState { loading, data, error }

extension PreviewTextStyles on TextTheme {
  TextStyle get previewTitle => titleLarge!.copyWith(fontWeight: FontWeight.w700);
}

/// Reads the global GetX context, as existing app text-style getters often do.
class GetxThemeScreen extends StatelessWidget {
  const GetxThemeScreen({super.key});

  @override
  Widget build(BuildContext context) => Material(
    color: Get.theme.colorScheme.surface,
    child: Center(child: Text('GetX themed text', style: Get.textTheme.previewTitle)),
  );
}

class ProfileController extends GetxController {
  ProfileController({required LoadState initial, required this.label}) : state = initial.obs;
  final Rx<LoadState> state;
  final String label;
  final taps = 0.obs;
}

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});
  @override
  Widget build(BuildContext context) {
    // Intentionally find on each build so global registration collisions are visible.
    final controller = Get.find<ProfileController>();
    return Scaffold(
      appBar: AppBar(title: Text('GetX: ${controller.label}')),
      body: Center(child: Obx(() => Column(mainAxisSize: MainAxisSize.min, children: [
        Text('State: ${controller.state.value.name}'),
        switch (controller.state.value) {
          LoadState.loading => const CircularProgressIndicator(),
          LoadState.data => const Text('Profile ready'),
          LoadState.error => const Text('Profile failed'),
        },
        TextButton(onPressed: () => controller.taps.value++, child: Text('Tap count: ${controller.taps.value}')),
        TextButton(onPressed: () { (context as Element).markNeedsBuild(); }, child: const Text('Rebuild / find controller')),
      ]))),
    );
  }
}

class CatalogModel extends ChangeNotifier {
  CatalogModel({required this.state, required this.label});
  final LoadState state;
  final String label;
  int taps = 0;
  void tap() { taps++; notifyListeners(); }
}

class CatalogScreen extends StatelessWidget {
  const CatalogScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final model = context.watch<CatalogModel>();
    return Scaffold(
      appBar: AppBar(title: Text('Provider: ${model.label}')),
      body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('State: ${model.state.name}'),
        switch (model.state) {
          LoadState.loading => const CircularProgressIndicator(),
          LoadState.data => const Text('Catalog ready'),
          LoadState.error => const Text('Catalog failed'),
        },
        TextButton(onPressed: model.tap, child: Text('Tap count: ${model.taps}')),
      ])),
    );
  }
}
