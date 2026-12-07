import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Short-lived requests owned by one sidecar. Completed PNGs remain on disk.
class CaptureStore {
  CaptureStore(this.root, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;
  final String root;
  final DateTime Function() _clock;
  final _requests = <String, Map<String, dynamic>>{};
  final _random = Random.secure();

  Map<String, dynamic> create(String previewId, {int timeoutSeconds = 15}) {
    if (previewId.trim().isEmpty) throw const FormatException('previewId must be a non-empty string');
    if (timeoutSeconds < 1 || timeoutSeconds > 300) throw const FormatException('timeoutSeconds must be an integer from 1 to 300');
    _expire();
    final now = _clock().toUtc();
    final id = 'r_${now.microsecondsSinceEpoch}_${_random.nextInt(1 << 32)}';
    final record = <String, dynamic>{'id': id, 'previewId': previewId, 'status': 'pending',
      'expiresAt': now.add(Duration(seconds: timeoutSeconds)).toIso8601String()};
    _requests[id] = record;
    return Map.of(record);
  }

  void _expire() {
    final now = _clock().toUtc();
    for (final record in _requests.values) {
      if (record['status'] == 'pending' && !now.isBefore(DateTime.parse(record['expiresAt'] as String))) {
        record['status'] = 'expired';
      }
    }
  }

  List<Map<String, dynamic>> pending(String previewId) {
    _expire();
    return _requests.values.where((r) => r['previewId'] == previewId && r['status'] == 'pending').map(Map<String, dynamic>.of).toList();
  }

  Map<String, dynamic>? get(String id) {
    _expire();
    final record = _requests[id];
    if (record == null) return null;
    return {...record, if (record['status'] == 'done') 'screenshot': base64Encode(_file(id).readAsBytesSync())};
  }

  void complete(String id, String screenshot) {
    _expire();
    final record = _requests[id];
    if (record == null || record['status'] != 'pending') throw StateError('Capture is no longer pending');
    final bytes = base64Decode(screenshot);
    const signature = [137, 80, 78, 71, 13, 10, 26, 10];
    if (bytes.length < signature.length || List.generate(8, (i) => bytes[i] == signature[i]).contains(false)) {
      throw const FormatException('Expected a base64 PNG');
    }
    final file = _file(id);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes, flush: true);
    record['status'] = 'done';
  }

  File _file(String id) => File('$root/.redline/captures/$id.png');
}
