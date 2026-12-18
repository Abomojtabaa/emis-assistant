import 'dart:convert';
import 'package:http/http.dart' as http;
import 'emis_options.dart';

/// Coalesce overlapping roster requests without storing personal data on disk.
class EmisRosterRequests {
  static final Map<String, Future<http.Response>> _inFlight = {};
  static Future<http.Response> get(Uri uri, Map<String, String> headers) {
    final key = '${headers['Authorization']}\n$uri';
    final existing = _inFlight[key];
    if (existing != null) return existing;
    final client = http.Client();
    final request = client.get(uri, headers: headers).timeout(const Duration(seconds: 20));
    _inFlight[key] = request;
    return request.whenComplete(() {
      if (identical(_inFlight[key], request)) _inFlight.remove(key);
      client.close();
    });
  }

  static List<Map<String, dynamic>> decodeRoster(http.Response response) {
    if (response.statusCode != 200) throw Exception('HTTP ${response.statusCode}');
    final data = EmisOptions.unwrap(jsonDecode(utf8.decode(response.bodyBytes)));
    if (data is! List || data.any((item) => item is! Map)) {
      throw const FormatException('استجابة قائمة السجلات غير صالحة');
    }
    return data.map((item) => Map<String, dynamic>.from(item as Map)).toList();
  }
}
