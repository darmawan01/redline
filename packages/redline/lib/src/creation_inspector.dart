import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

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
