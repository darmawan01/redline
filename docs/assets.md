# Companion assets and fonts

`example/lib/asset_screen.dart` uses `assets/images/redline.png` and the `Abel` font family without
package prefixes. `previews_companion/lib/assets_preview.dart` renders the same screen with an
`AppAssetsInjector(package: 'redline_example', ...)`. The app declares the PNG and font in its pubspec.
The image was drawn for this example; the font is distributed under the SIL Open Font License in
`example/assets/fonts/OFL.txt`, from [the font's source directory](https://github.com/google/fonts/tree/main/ofl/abel).

## Flutter tool source inspection

Inspected the local Flutter source in `$FLUTTER_ROOT/packages/flutter_tools`, revision
`3b62efc2a3d`, and compared `preview_pubspec_builder.dart` with the local `3.38.7` tag.

- `lib/src/asset.dart`, `ManifestAssetBundle.build`, walks transitive package dependencies, reads each
  dependency's pubspec, and calls `_parseAssets(packageName: package.name)` and `_parseFonts(primary: false)`.
  This includes a companion's app path dependency. `_parseAssets` constructs package-prefixed bundle entries:
  `packages/redline_example/assets/images/redline.png`. Font files are included as assets too.
- `_parseFonts` prefixes dependency font families as `packages/<name>/<family>` and their files as
  `packages/<name>/<asset>`. App code that asks for plain `Abel` therefore needs a `FontLoader('Abel')`
  registering those packaged bytes. The injector does that once per family per process.
- `lib/src/widget_preview/preview_pubspec_builder.dart`, `populatePreviewPubspec`, calls `buildPubspec`
  then adds a path dependency on the previewed package. `transformAssetUri` can turn root asset paths into
  absolute paths while preserving package paths. **In the inspected revision and 3.38.7 tag, `buildPubspec`
  copies the scaffold manifest, removes dependencies, and transforms deferred-component assets; it does
  not explicitly copy ordinary root assets or font declarations.** Its surrounding comment says it includes
  root assets, but that is broader than the actual body. Dependency bundling supplies the app assets here:
  scaffold → companion → app. No copied assets or generated pubspec patch is needed for these ordinary assets.

The companion widget test loads the actual packaged app PNG and font, then renders the app's original
`AssetImage`. That is executable evidence of dependency bundling in a Flutter test build. It is not a live
preview-browser check; the orchestrator performs those checks.

## Widget source inspection

In Flutter's `lib/src/widgets/image.dart`, `createLocalImageConfiguration` uses
`DefaultAssetBundle.of(context)`; `Image.asset` resolves its provider with that configuration.
`lib/src/painting/image_resolution.dart`, `AssetImage.obtainKey`, uses the configuration bundle when no
explicit bundle is supplied, and loads `AssetManifest` through it. The injector aliases manifest keys while
retaining the packaged paths for density variants. It supports both `AssetManifest.bin` and web's base64
JSON manifest. Its `CachingAssetBundle.loadBuffer` path goes through the overridden `load`.

SVG and other loaders need to use the inherited bundle (or accept it explicitly); redline does not patch
their internals. Direct `rootBundle.load`, a supplied `AssetImage(bundle: ...)`, and providers resolved
without context bypass the wrapper. Refactor those calls to a context bundle or pass a package path.

The wrapper tries matching app paths first and falls back to the parent bundle's original key. Customize
`prefixes` for app directories such as `images/` or `icons/`; `init --companion` prints declared asset entries
as prefixes, including file entries. Nested directory declarations keep Flutter's usual bundling semantics.
Font weights/styles must all be listed. Font registration is global: use distinct family names for different
fonts, and restart after changing font files. The app theme must still be injected separately.
