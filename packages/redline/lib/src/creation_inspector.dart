import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Whether a tracked constructor call belongs to local application/dependency
/// code. Class names do not tell us who created a widget: a Padding constructed
/// in an app is useful, while one constructed inside Flutter is not.
bool isUserCreationLocation(Map<String, dynamic>? location) {
  final file = location?['file'] as String?;
  if (file == null || file.isEmpty) return false;
  final normalized = file.replaceAll('\\', '/');
  final uri = Uri.tryParse(normalized);
  if (uri == null || uri.scheme == 'dart' || uri.scheme == 'org-dartlang-sdk') return false;
  final path = uri.path.toLowerCase();
  if (uri.scheme == 'package' &&
      (path.startsWith('flutter/') || path.startsWith('flutter_test/') || path.startsWith('sky_engine/'))) return false;
  return !path.contains('/packages/flutter/lib/') &&
      !path.contains('/packages/flutter_test/lib/') &&
      !path.contains('/pkg/sky_engine/lib/') &&
      !path.contains('/dart-sdk/lib/') &&
      !path.contains('/.pub-cache/') &&
      !path.contains('/pub/cache/');
}

/// Owns temporary inspector references without changing DevTools' selection.
class CreationInspector with WidgetInspectorService {
  Map<String, dynamic>? location(Element element) {
    if (!kDebugMode) return null;
    const group = 'redline-location';
    try {
      final id = toId(element, group)!;
      final node = jsonDecode(getDetailsSubtree(id, group, subtreeDepth: 0));
      return (node?['creationLocation'] as Map?)?.cast<String, dynamic>();
    } finally {
      disposeGroup(group);
    }
  }
}
