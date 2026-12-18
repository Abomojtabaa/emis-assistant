import 'dart:convert';
import 'dart:ui' as ui;
import 'package:http/http.dart' as http;

final _emisOrigin = Uri.parse('https://emis.moedu.gov.iq/');

Uri? _imageUri(dynamic raw) {
  final value = raw?.toString().trim() ?? '';
  if (value.isEmpty || value == '-' || value == 'null') return null;
  final uri = _emisOrigin.resolve(value);
  if (uri.scheme != 'https' || uri.host != _emisOrigin.host) return null;
  return uri;
}

/// A successful HTTP update is insufficient: the record must contain the
/// uploaded path and the image must decode successfully on the server.
Future<void> verifyEmisPhoto({
  required String token,
  required String recordId,
  required bool student,
  required String uploadedUrl,
}) async {
  final expected = _imageUri(uploadedUrl);
  if (expected == null) throw Exception('رابط الصورة المرفوعة غير صالح');
  final headers = <String, String>{
    'Authorization': token.toLowerCase().startsWith('bearer ') ? token : 'Bearer $token',
    'Accept': 'application/json',
    'Cache-Control': 'no-cache, no-store',
    'Pragma': 'no-cache',
  };
  final entity = student ? 'student' : 'employee';
  final endpoint = _emisOrigin.resolve('api/$entity/get$entity/${Uri.encodeComponent(recordId)}');
  for (var attempt = 0; attempt < 5; attempt++) {
    if (attempt > 0) await Future<void>.delayed(Duration(milliseconds: 600 * attempt));
    try {
      final response = await http.get(endpoint, headers: headers)
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) continue;
      dynamic data = jsonDecode(utf8.decode(response.bodyBytes));
      for (var depth = 0; depth < 3 && data is Map; depth++) {
        final nested = data['data'] ?? data['result'];
        if (nested is! Map) break;
        data = nested;
      }
      if (data is! Map) continue;
      final returnedId = data['id'] ?? data['Id'];
      if (returnedId != null && returnedId.toString() != recordId) continue;
      final saved = _imageUri(data['imageUrl'] ?? data['ImageUrl'] ??
          data['photoUrl'] ?? data['avatarUrl']);
      if (saved == null || saved.path != expected.path) continue;
      final image = await http.get(saved, headers: {...headers, 'Accept': 'image/*'})
          .timeout(const Duration(seconds: 12));
      if (image.statusCode != 200 || image.bodyBytes.isEmpty) continue;
      final codec = await ui.instantiateImageCodec(image.bodyBytes);
      try {
        final frame = await codec.getNextFrame();
        frame.image.dispose();
      } finally {
        codec.dispose();
      }
      return;
    } catch (_) {
      // The server may still be processing the update. Read again, never
      // report success or advance until the record and photo are verified.
    }
  }
  throw Exception('لم يتم تأكيد حفظ الصورة في سجل EMIS. أعد المحاولة قبل الانتقال.');
}
