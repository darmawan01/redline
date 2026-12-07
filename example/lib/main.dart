import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'screens.dart';

void main() {
  Get.put<ProfileController>(ProfileController(initial: LoadState.data, label: 'app'));
  runApp(ChangeNotifierProvider(
    create: (_) => CatalogModel(state: LoadState.data, label: 'app'),
    child: const MaterialApp(home: ExampleHome()),
  ));
}

class ExampleHome extends StatelessWidget {
  const ExampleHome({super.key});
  @override
  Widget build(BuildContext context) => DefaultTabController(length: 2, child: Scaffold(
    appBar: AppBar(bottom: const TabBar(tabs: [Tab(text: 'GetX'), Tab(text: 'Provider')])),
    body: const TabBarView(children: [ProfileScreen(), CatalogScreen()]),
  ));
}
