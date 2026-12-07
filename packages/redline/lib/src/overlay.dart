import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:http/http.dart' as http;
import 'creation_inspector.dart';

class RedlineOverlay extends StatefulWidget {
  const RedlineOverlay({super.key, required this.previewId, required this.scenario, required this.child, this.client});
  final String previewId;
  final String scenario;
  final Widget child;
  /// Optional sidecar transport. Owned and closed by this overlay.
  final http.Client? client;

  @override
  State<RedlineOverlay> createState() => _RedlineOverlayState();
}

class _RedlineOverlayState extends State<RedlineOverlay> {
  final _boundary = GlobalKey();
  final _text = TextEditingController();
  late final _client = widget.client ?? http.Client();
  final _inspector = CreationInspector();
  static final _endpoint = Uri.parse('http://127.0.0.1:7878/comments');
  late final Timer _timer;
  bool _mode = false;
  bool _saving = false;
  bool _polling = false;
  String? _error;
  Rect? _outline;
  Offset? _anchor;
  Map<String, dynamic>? _selection;
  List<Map<String, dynamic>> _comments = [];

  @override
  void reassemble() {
    super.reassemble();
    _selection = null;
    _outline = null;
    _anchor = null;
    _text.clear();
    _error = null;
  }

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    unawaited(_poll());
  }

  Future<void> _poll() async {
    if (_polling) return;
    _polling = true;
    try {
      final response = await _client.get(_endpoint.replace(queryParameters: {'preview': widget.previewId})).timeout(const Duration(seconds: 3));
      if (response.statusCode != 200) throw StateError('GET ${response.statusCode}');
      final records = (jsonDecode(response.body) as List).cast<Map<String, dynamic>>();
      if (mounted) setState(() => _comments = records);
    } catch (_) {
      // Sidecar may start after the preview. Submission reports connection errors.
    } finally {
      _polling = false;
    }
  }

  Map<String, dynamic>? _location(Element element) {
    try {
      return _inspector.location(element);
    } catch (_) {
      return null;
    }
  }

  void _select(TapDownDetails details) {
    final boundary = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final point = boundary.globalToLocal(details.globalPosition);
    final hits = BoxHitTestResult();
    boundary.hitTest(hits, position: point);
    Element? deepest;
    RenderBox? box;
    for (final hit in hits.path) {
      if (hit.target case RenderObject(debugCreator: DebugCreator(:final element))) {
        if (deepest == null || element.depth > deepest.depth) {
          deepest = element;
          if (hit.target is RenderBox) box = hit.target as RenderBox;
        }
      }
    }
    if (deepest == null || box == null) return;
    final selected = deepest;
    final selectedBox = box;
    final ancestors = <String>[];
    final rawSource = _location(selected);
    Map<String, dynamic>? source;
    String? sourceWidget;
    void consider(Element element) {
      final location = _location(element);
      final file = location?['file'] as String? ?? '';
      if (source == null && file.isNotEmpty && !file.contains('/flutter/lib/') && !file.startsWith('package:flutter/')) {
        source = location;
        sourceWidget = element.widget.runtimeType.toString();
      }
    }
    consider(selected);
    selected.visitAncestorElements((element) {
      if (element == _boundary.currentContext) return false;
      ancestors.add(element.widget.runtimeType.toString());
      consider(element);
      return true;
    });
    final rect = MatrixUtils.transformRect(selectedBox.getTransformTo(boundary), Offset.zero & selectedBox.size);
    setState(() {
      _outline = rect;
      _anchor = Offset(point.dx / boundary.size.width, point.dy / boundary.size.height);
      _selection = {
        'box': {
          'left': (rect.left / boundary.size.width).clamp(0.0, 1.0),
          'top': (rect.top / boundary.size.height).clamp(0.0, 1.0),
          'right': (rect.right / boundary.size.width).clamp(0.0, 1.0),
          'bottom': (rect.bottom / boundary.size.height).clamp(0.0, 1.0),
        },
        'widget': selected.widget.runtimeType.toString(),
        'ancestors': ancestors,
        'source': source ?? rawSource,
        'sourceWidget': sourceWidget,
        'hitSource': rawSource,
      };
      _error = null;
    });
  }

  Future<void> _submit() async {
    if (_saving || _selection == null || _text.text.trim().isEmpty) return;
    setState(() { _saving = true; _error = null; });
    try {
      final boundary = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final image = await boundary.toImage(pixelRatio: 1);
      late final String png;
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes == null) throw StateError('PNG encoding returned no bytes');
        png = base64Encode(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
      } finally {
        image.dispose();
      }
      if (!mounted) return;
      final response = await _client.post(_endpoint,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          ..._selection!, 'previewId': widget.previewId, 'scenario': widget.scenario,
          'comment': _text.text.trim(), 'viewport': {'w': boundary.size.width, 'h': boundary.size.height},
          'anchor': {'x': _anchor!.dx, 'y': _anchor!.dy}, 'screenshot': png,
        }),
      ).timeout(const Duration(seconds: 5));
      if (response.statusCode != 201) throw StateError('POST ${response.statusCode}: ${response.body}');
      if (mounted) {
        setState(() { _selection = null; _outline = null; _text.clear(); });
        await _poll();
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _timer.cancel();
    _client.close();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      RepaintBoundary(key: _boundary, child: widget.child),
      if (_mode) Positioned.fill(child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: _saving ? (_) {} : _select,
        child: const SizedBox.expand(),
      )),
      if (_outline case final rect?) Positioned.fromRect(rect: rect, child: IgnorePointer(
        child: DecoratedBox(decoration: BoxDecoration(border: Border.all(color: Colors.red, width: 2))),
      )),
      ..._comments.indexed.map((entry) {
        final record = entry.$2;
        final box = record['box'] as Map?;
        final anchor = record['anchor'] as Map? ?? const {'x': 0, 'y': 0};
        final x = (box?['right'] ?? anchor['x']) as num;
        final y = (box?['top'] ?? anchor['y']) as num;
        final replies = record['replies'] as List? ?? const [];
        final note = record['latestNote'] ?? (replies.isNotEmpty ? replies.last : record['note']) ?? '';
        return Positioned.fill(child: LayoutBuilder(builder: (context, constraints) => Stack(children: [
          Positioned(
            left: (x.toDouble() * constraints.maxWidth).clamp(0, math.max(0, constraints.maxWidth - 28)),
            top: (y.toDouble() * constraints.maxHeight).clamp(0, math.max(0, constraints.maxHeight - 28)),
            child: Tooltip(
              triggerMode: TooltipTriggerMode.tap,
              message: '${record['status']}: ${record['comment']}\n$note',
              child: CircleAvatar(radius: 14, backgroundColor: record['status'] == 'open' ? Colors.red : Colors.green,
                child: Text('${entry.$1 + 1}', style: const TextStyle(color: Colors.white, fontSize: 12))),
            ),
          ),
        ])));
      }),
      Positioned(top: 4, right: 4, child: Material(child: IconButton(
        tooltip: _mode ? 'Exit comment mode' : 'Comment mode',
        icon: Icon(_mode ? Icons.close : Icons.add_comment, color: Colors.red),
        onPressed: _saving ? null : () => setState(() { _mode = !_mode; _selection = null; _outline = null; }),
      ))),
      if (_selection != null) Positioned(left: 8, right: 8, bottom: 8, child: Material(
        elevation: 8,
        child: Padding(padding: const EdgeInsets.all(8), child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('${_selection!['widget']} • ${_selection!['source'] ?? 'No creation location'}', maxLines: 3, overflow: TextOverflow.ellipsis),
          TextField(controller: _text, decoration: const InputDecoration(labelText: 'Comment'), maxLines: 2),
          if (_error != null) Text(_error!, maxLines: 3, style: const TextStyle(color: Colors.red)),
          TextButton(onPressed: _saving ? null : _submit, child: Text(_saving ? 'Saving…' : 'Save comment')),
        ])),
      )),
    ],
  );
}
