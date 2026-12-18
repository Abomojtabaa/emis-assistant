import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

enum PhotoScanStatus { valid, missing, unknown }

/// Duplicate roster rows must not create duplicate photo tasks. Invalid IDs
/// stay in the scan as unknown, rather than disappearing from the total.
List<Map<String,dynamic>> uniquePhotoRecords(
    Iterable<Map<String,dynamic>> records,
    String Function(Map<String,dynamic>) idOf) {
  final seen = <String>{};
  return records.where((row) {
    final id = idOf(row).trim();
    return (int.tryParse(id) ?? 0) <= 0 || seen.add(id);
  }).toList();
}

class PhotoScanResult {
  const PhotoScanResult(this.status, [this.url, this.reason = '']);
  final PhotoScanStatus status;
  final String? url;
  final String reason;
}

/// A negative result must be supported by a successful record read and an
/// absent/placeholder image, a missing file, or a demonstrably invalid image.
/// Transport, authorization and unexpected responses remain unknown.
class EmisPhotoScanner {
  EmisPhotoScanner({required String token, required this.student,
    this.expectedTeacher, http.Client? client,
    Future<bool> Function(List<int>)? decodeImage,
  }) : _client = client ?? http.Client(), _ownsClient = client == null,
      _decode = decodeImage ?? _decodeImage,
      _headers = {
        'Authorization': token.trim().toLowerCase().startsWith('bearer ')
            ? token.trim() : 'Bearer ${token.trim()}',
        'Accept': 'application/json',
        'Cache-Control': 'no-cache, no-store',
        'Pragma': 'no-cache',
      };

  final bool student;
  final bool? expectedTeacher;
  final http.Client _client;
  final bool _ownsClient;
  final Future<bool> Function(List<int>) _decode;
  final Map<String,String> _headers;
  static final _origin = Uri.parse('https://emis.moedu.gov.iq/');
  static const _imageKeys = {
    'imageurl','avatarurl','photourl','pictureurl','image','photo',
    'imagepath','photopath','picturepath','avatarpath','profileimageurl',
    'profilephotourl','personalimageurl','personalphotourl',
  };
  static const _unknown = PhotoScanResult(PhotoScanStatus.unknown, null, 'استجابة غير حاسمة');
  static const _missing = PhotoScanResult(PhotoScanStatus.missing);

  static String _key(dynamic key) => key.toString().toLowerCase().replaceAll(RegExp(r'[_-]'), '');

  /// Read case-insensitive aliases, including objects with a URL/path.
  /// A missing property is not equivalent to an explicit null property.
  static ({Set<String> urls, bool present, bool unrecognized}) _candidates(Map row) {
    final urls = <String>{};
    var present = false, unrecognized = false;
    void add(dynamic raw) {
      if (raw == null) return;
      if (raw is String) {
        if (!isPlaceholder(raw)) urls.add(raw.trim().replaceAll('\\', '/'));
        return;
      }
      if (raw is Map) {
        var found = false;
        for (final entry in raw.entries) {
          if (const {'url','path','fileurl','imageurl','photourl'}.contains(_key(entry.key))) {
            found = true;
            if (entry.value is String || entry.value == null) { add(entry.value); }
            else { unrecognized = true; }
          }
        }
        if (!found) unrecognized = true;
      } else { unrecognized = true; }
    }
    for (final entry in row.entries) {
      if (_imageKeys.contains(_key(entry.key))) {
        present = true;
        add(entry.value);
      }
    }
    return (urls:urls,present:present,unrecognized:unrecognized);
  }

  void close() { if (_ownsClient) _client.close(); }

  static bool isPlaceholder(String value) {
    final s = value.trim().toLowerCase();
    if (const {'','null','false','true','0','-','/','none','undefined','string'}.contains(s)) return true;
    // Match only known placeholder filenames. A folder called "default",
    // or a real filename containing "empty", is not proof of a placeholder.
    final uri = Uri.tryParse(s.replaceAll('\\', '/'));
    final basename = uri != null && uri.pathSegments.isNotEmpty
        ? uri.pathSegments.last : s;
    final stem = basename.replaceFirst(RegExp(r'\.[a-z0-9]+$'), '');
    return const {'default','placeholder','no-image','no_image','noimage',
      'empty','blank','anonymous','default-avatar','default_avatar',
      'default-user','default_user','no-photo','no_photo','nophoto'}.contains(stem);
  }

  static Future<bool> _decodeImage(List<int> bytes) async {
    final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    ui.Codec? codec;
    try {
      // Use the same full decode as the successful post-upload verifier.
      // Some decoders fail when an explicit target size is requested.
      codec = await ui.instantiateImageCodec(data);
      final frame = await codec.getNextFrame();
      try { if (frame.image.width > 0 && frame.image.height > 0) return true; }
      finally { frame.image.dispose(); }
    } catch (_) {}
    finally { codec?.dispose(); }
    // Independent decoder for image formats supported by the app.
    try {
      final image = img.decodeImage(data);
      return image != null && image.width > 0 && image.height > 0;
    } catch (_) { return false; }
  }

  static bool _looksLikeImage(List<int> b) =>
      (b.length >= 3 && b[0]==255 && b[1]==216 && b[2]==255) ||
      (b.length >= 4 && b[0]==137 && b[1]==80 && b[2]==78 && b[3]==71) ||
      (b.length >= 3 && b[0]==71 && b[1]==73 && b[2]==70) ||
      (b.length >= 12 && b[0]==82 && b[1]==73 && b[2]==70 && b[3]==70 &&
        b[8]==87 && b[9]==69 && b[10]==66 && b[11]==80) ||
      (b.length >= 2 && b[0]==66 && b[1]==77);

  static bool _trusted(Uri uri) => uri.scheme == 'https' &&
      uri.host == _origin.host && uri.port == 443 && uri.userInfo.isEmpty;

  Future<http.Response> _get(Uri uri, {bool image = false}) async {
    final request = http.Request('GET',uri)
      ..followRedirects = false
      ..headers.addAll({..._headers, if (image) 'Accept':'image/*'});
    return (() async {
      final response = await _client.send(request);
      return http.Response.fromStream(response);
    })().timeout(const Duration(seconds:12));
  }

  Future<PhotoScanResult> _checkUrl(String raw) async {
    // Follow only same-origin redirects; never forward the bearer token to
    // another domain. Preserve case and query string in the original link.
    var uri = _origin.resolve(raw);
    for (var redirect = 0; redirect <= 4; redirect++) {
      if (!_trusted(uri)) return const PhotoScanResult(PhotoScanStatus.unknown,null,'رابط غير معتمد');
      final response = await _get(uri,image:true);
      if (const {301,302,303,307,308}.contains(response.statusCode)) {
        final location = response.headers['location'];
        if (location == null || location.isEmpty) return _unknown;
        uri = uri.resolve(location);
        continue;
      }
      if (response.statusCode == 404 || response.statusCode == 410) {
        return const PhotoScanResult(PhotoScanStatus.missing,null,'ملف الصورة غير موجود');
      }
      if (response.statusCode != 200) {
        return PhotoScanResult(PhotoScanStatus.unknown,null,'تعذر تحميل الصورة (HTTP ${response.statusCode})');
      }
      if (await _decode(response.bodyBytes)) return PhotoScanResult(PhotoScanStatus.valid,raw);
      // A decoder failure on recognizable image bytes may be a device/codec
      // limitation. Never turn that into "no image" automatically.
      if (_looksLikeImage(response.bodyBytes)) {
        return const PhotoScanResult(PhotoScanStatus.unknown,null,'ملف صورة موجود لكن تعذر فتحه');
      }
      final type = (response.headers['content-type'] ?? '').toLowerCase();
      return type.startsWith('image/') && response.bodyBytes.isNotEmpty
          ? const PhotoScanResult(PhotoScanStatus.unknown,null,'استجابة صورة غير قابلة للقراءة')
          : const PhotoScanResult(PhotoScanStatus.unknown,null,'استجابة الرابط ليست صورة مؤكدة');
    }
    return _unknown;
  }

  Future<PhotoScanResult> _once(String id, Map<String,dynamic>? roster) async {
    if ((int.tryParse(id) ?? 0) <= 0) return _unknown;
    final entity = student ? 'student' : 'employee';
    final response = await _get(_origin.resolve('api/$entity/get$entity/${Uri.encodeComponent(id)}'));
    if (response.statusCode != 200) return PhotoScanResult(PhotoScanStatus.unknown,null,'تعذر قراءة السجل (HTTP ${response.statusCode})');
    dynamic record = jsonDecode(utf8.decode(response.bodyBytes));
    for (var depth=0; depth<3 && record is Map; depth++) {
      final nested = record['data'] ?? record['result'];
      if (nested is! Map) break;
      record = nested;
    }
    if (record is! Map || (record['id'] ?? record['Id'])?.toString() != id) return _unknown;
    final role = record['isTeacher'] ?? record['IsTeacher'];
    if (expectedTeacher != null && role is bool && role != expectedTeacher) return _unknown;
    final detail = _candidates(record);
    PhotoScanResult? problem = detail.unrecognized ? _unknown : null;
    for (final url in detail.urls) {
      try {
        final result = await _checkUrl(url);
        if (result.status == PhotoScanStatus.valid) return result;
        if (result.status == PhotoScanStatus.unknown) problem = result;
      } catch (_) { problem = _unknown; }
    }
    // The roster is a secondary source of candidate URLs, never cached
    // verification. Confirm the file over the network every time.
    final hint = _candidates(roster ?? const {});
    for (final url in hint.urls.difference(detail.urls)) {
      try {
        final result = await _checkUrl(url);
        if (result.status == PhotoScanStatus.valid) {
          // If detail omits the photo field, the existing roster link is
          // usable evidence. An explicit conflicting detail is ambiguous.
          if (!detail.present && !detail.unrecognized) return result;
          return const PhotoScanResult(PhotoScanStatus.unknown,null,'تعارض بين صورة القائمة والسجل التفصيلي');
        }
        if (result.status == PhotoScanStatus.unknown) problem = result;
      } catch (_) { problem = _unknown; }
    }
    if (problem != null) return problem;
    if (hint.unrecognized) return _unknown;
    if (!detail.present) return const PhotoScanResult(PhotoScanStatus.unknown,null,'حقل الصورة غير موجود في استجابة السجل');
    return _missing;
  }

  Future<PhotoScanResult> check(String id, {Map<String,dynamic>? roster}) async {
    var last = _unknown;
    for (var attempt=0; attempt<3; attempt++) {
      try {
        last = await _once(id,roster);
        if (last.status != PhotoScanStatus.unknown) return last;
      } catch (_) { last = _unknown; }
      if (attempt < 2) await Future<void>.delayed(Duration(milliseconds:350*(attempt+1)));
    }
    return last;
  }

  Future<List<PhotoScanResult>> scan(List<String> ids, {
    required bool Function() cancelled,
    required void Function(int,int) onProgress,
    int concurrency = 3, bool paced = true,
    List<Map<String,dynamic>>? roster,
  }) async {
    if (roster != null && roster.length != ids.length) throw ArgumentError('Roster length mismatch');
    final results = List<PhotoScanResult>.filled(ids.length,_unknown);
    var next=0, done=0;
    Future<void> worker() async {
      while (!cancelled()) {
        final i=next++;
        if (i>=ids.length) return;
        results[i]=await check(ids[i],roster:roster?[i]);
        if (cancelled()) return;
        onProgress(++done,ids.length);
        if (paced) await Future<void>.delayed(const Duration(milliseconds:100));
      }
    }
    await Future.wait(List.generate(ids.length < concurrency ? ids.length : concurrency, (_) => worker()));
    return results;
  }
}
