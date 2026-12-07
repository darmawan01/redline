import 'package:flutter/widgets.dart';
import 'package:redline/redline.dart';
import '../screens.dart';
import 'fakes.dart';

@RedlinePreview(name: 'GetX A loading', group: 'GetX isolation', previewId: 'lib/previews/screen_previews.dart#loading', scenario: profileLoading)
Widget loading() => const ProfileScreen();

@RedlinePreview(name: 'GetX B data', group: 'GetX isolation', previewId: 'lib/previews/screen_previews.dart#data', scenario: profileData)
Widget data() => const ProfileScreen();

@RedlinePreview(name: 'GetX C error', group: 'GetX isolation', previewId: 'lib/previews/screen_previews.dart#error', scenario: profileError)
Widget error() => const ProfileScreen();

@RedlinePreview(name: 'Provider data', group: 'Provider', previewId: 'lib/previews/screen_previews.dart#catalogReady', scenario: catalogData)
Widget catalogReady() => const CatalogScreen();

@RedlinePreview(name: 'Provider error', group: 'Provider', previewId: 'lib/previews/screen_previews.dart#catalogFailed', scenario: catalogError)
Widget catalogFailed() => const CatalogScreen();

@RedlineMatrix(previewId: 'lib/previews/screen_previews.dart#catalogMatrix', first: catalogData, second: catalogError)
Widget catalogMatrix() => const CatalogScreen();

@RedlinePreview(name: 'GetX theme light', group: 'GetX theme', size: Size(390, 110),
  previewId: 'lib/previews/screen_previews.dart#themedText', scenario: getxThemeLight)
Widget themedText() => const GetxThemeScreen();

@RedlinePreview(name: 'GetX theme dark', group: 'GetX theme', size: Size(390, 110),
  previewId: 'lib/previews/screen_previews.dart#themedTextDark', scenario: getxThemeDark)
Widget themedTextDark() => const GetxThemeScreen();
