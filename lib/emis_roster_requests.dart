import 'dart:convert';
import 'package:http/http.dart' as http;
import 'emis_options.dart';
import 'emis_api_client.dart';

/// Coalesce overlapping roster requests without storing personal data on disk.
class EmisRosterRequests {
  static Future<http.Response> get(Uri uri, Map<String, String> headers, {bool fresh = false}) =>
      EmisApiClient.shared.get(uri, headers, coalesce: true, fresh: fresh);

  static List<Map<String, dynamic>> decodeRoster(http.Response response) {
    if (response.statusCode != 200) throw Exception('HTTP ${response.statusCode}');
    final data = EmisOptions.unwrap(jsonDecode(utf8.decode(response.bodyBytes)));
    if (data is! List || data.any((item) => item is! Map)) {
      throw const FormatException('استجابة قائمة السجلات غير صالحة');
    }
    return data.map((item) => Map<String, dynamic>.from(item as Map)).toList();
  }
}
