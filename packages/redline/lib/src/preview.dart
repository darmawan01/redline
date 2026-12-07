import 'package:flutter/material.dart';
import 'package:flutter/widget_previews.dart';
import 'scenario.dart';
import 'scope.dart';

/// The generator reconstructs this annotation before invoking [transform].
final class RedlinePreview extends Preview {
  const RedlinePreview({
    required this.previewId,
    required this.scenario,
    super.name,
    super.group,
    super.size = const Size(390, 500),
    super.brightness,
  });

  final String previewId;
  final ScenarioFactory scenario;

  @override
  Preview transform() {
    final builder = super.transform().toBuilder();
    builder.addWrapper((child) => RedlineScope(
      previewId: previewId,
      scenario: scenario(),
      child: child,
    ));
    return builder.build();
  }
}

/// Two scenarios × light/dark. Scalar arguments avoid generator list literals.
final class RedlineMatrix extends MultiPreview {
  const RedlineMatrix({
    required this.previewId,
    required this.first,
    required this.second,
    this.group = 'Matrix',
  });
  final String previewId;
  final ScenarioFactory first;
  final ScenarioFactory second;
  final String group;

  @override
  List<Preview> get previews => [
    for (final entry in [(first, 'first'), (second, 'second')])
      for (final brightness in Brightness.values)
        RedlinePreview(
          previewId: '$previewId/${entry.$2}/${brightness.name}',
          scenario: entry.$1,
          name: '${entry.$2} / ${brightness.name}',
          group: group,
          brightness: brightness,
        ),
  ];
}
