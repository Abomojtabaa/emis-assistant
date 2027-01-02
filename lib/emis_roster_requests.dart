import 'emis_performance_engine.dart';
import 'dart:convert';
import 'emis_http.dart' as http;
import 'emis_options.dart';
import 'emis_api_client.dart';

class EmisRosterRequestFailure implements Exception {
  const EmisRosterRequestFailure(this.statusCode);
  final int statusCode;
  @override
  String toString() => 'HTTP $statusCode';
}

/// Coalesce overlapping roster requests without storing personal data on disk.
class EmisRosterRequests {
  static Future<http.Response> get(Uri uri, Map<String, String> headers, {bool fresh = false}) =>
      EmisApiClient.shared.get(uri, headers, coalesce: true, fresh: fresh);

  /// Complete, school-scoped roster. Never publish a partial or mixed
  /// snapshot, and never invalidate another reader simply to fetch a page.
  static Future<List<Map<String, dynamic>>> readAll({
    required String schoolId,
    required Map<String, String> headers,
    bool? isTeacher,
    int pageSize = 500,
    bool fresh = true,
    Duration timeout = const Duration(seconds: 30),
    bool Function()? cancelled,
    void Function(int loaded, int? total)? onProgress,
    EmisApiClient? engine,
    Future<void> Function()? beforePage,
    Future<http.Response> Function(Uri, Map<String,String>)? loadPage,
  }) async {
    if (schoolId.trim().isEmpty || pageSize < 1 || pageSize > 1000) {
      throw ArgumentError('Invalid school roster scope or page size');
    }
    final session = engine ?? EmisApiClient.shared;
    final revision = session.data.revision;
    void check() {
      if ((cancelled?.call() ?? false) ||
          (engine == null && !identical(session, EmisApiClient.shared))) {
        throw StateError('تم إلغاء استيراد السجلات');
      }
      if (session.data.pendingWrites != 0 || session.data.revision != revision) {
        throw StateError('تغيرت السجلات أثناء الاستيراد. أعد المحاولة.');
      }
    }
    final requestHeaders = fresh ? <String, String>{
      for (final e in headers.entries)
        if (!const {'cache-control', 'pragma'}.contains(e.key.toLowerCase()))
          e.key: e.value,
      'Cache-Control': 'no-cache', 'Pragma': 'no-cache',
    } : Map<String, String>.from(headers);
    final result = <Map<String, dynamic>>[];
    final seen = <int>{};
    int? total;
    for (var page = 1; page <= 500; page++) {
      check();
      if(beforePage!=null)await beforePage();
      check();
      final uri = Uri.https('emis.moedu.gov.iq',
        isTeacher == null ? '/api/student/getstudents' : '/api/employee/getemployeesbyentities',
        {
          'page': '$page', 'rowsPerPage': '$pageSize',
          'sortBy': 'id', 'sortOrder': 'desc', 'entityId': schoolId,
          if (isTeacher != null) 'isTeacher': '$isTeacher',
        });
      // No-cache headers bypass cached pages without mutating session revision.
      final response = await (loadPage==null?session.get(uri, requestHeaders,
        coalesce: !fresh, maxRetries: 1, timeout: timeout):loadPage(uri,requestHeaders));
      check();
      if (response.statusCode != 200) throw EmisRosterRequestFailure(response.statusCode);
      final raw = await EmisPerformanceEngine.decodeJson(response.bodyBytes);
      check();
      final rows = _decodeRosterValue(raw);
      final count = _reportedTotalValue(raw);
      if (count != null) {
        if (total != null && count != total) {
          throw const FormatException('عدد السجلات تغير أثناء الاستيراد');
        }
        total = count;
      }
      for (final row in rows) {
        final id = int.tryParse('${row['id'] ?? ''}');
        if (id == null || id <= 0 || !seen.add(id)) {
          throw const FormatException('معرف سجل غير صالح أو صفحة مكررة');
        }
        if(isTeacher==null&&row['schoolId']!=null&&row['schoolId'].toString()!=schoolId){
          throw const FormatException('قائمة الطلاب تحتوي سجلاً خارج المدرسة');
        }
        final role = row['isTeacher'];
        if (isTeacher != null && role is bool && role != isTeacher) {
          throw const FormatException('نوع السجل غير مطابق');
        }
        result.add(row);
      }
      if (total != null && result.length > total) {
        throw const FormatException('عدد السجلات لا يطابق استجابة الخادم');
      }
      onProgress?.call(result.length, total);
      check();
      if (total != null && result.length == total) return result;
      if (rows.isEmpty) {
        if (total != null) throw const FormatException('قائمة السجلات غير مكتملة');
        return result;
      }
      // Without a total, require a terminal empty page, even if the server
      // silently reduces rowsPerPage.
    }
    throw StateError('لم يكتمل استيراد جميع صفحات السجلات');
  }

  /// Total from the same roster response, never the cached dashboard count.
  static int? reportedTotal(http.Response response) {
    return _reportedTotalValue(jsonDecode(utf8.decode(response.bodyBytes)));
  }

  static int? _reportedTotalValue(dynamic raw) {
    if (raw is! Map) return null;
    final meta = raw['meta'];
    final count = (meta is Map ? meta['totalCount'] : null) ?? raw['totalCount'];
    if (count == null) return null;
    final parsed = int.tryParse('$count');
    if (parsed == null || parsed < 0) {
      throw const FormatException('عدد السجلات المعلن غير صالح');
    }
    return parsed;
  }

  static List<Map<String, dynamic>> decodeRoster(http.Response response) {
    if (response.statusCode != 200) throw EmisRosterRequestFailure(response.statusCode);
    return _decodeRosterValue(jsonDecode(utf8.decode(response.bodyBytes)));
  }

  static List<Map<String, dynamic>> _decodeRosterValue(dynamic raw) {
    if (raw is Map && (raw['success'] == false || raw['isSuccess'] == false)) {
      throw const FormatException('رفض الخادم طلب السجلات');
    }
    final data = EmisOptions.unwrap(raw);
    if (data is! List || data.any((item) => item is! Map)) {
      throw const FormatException('استجابة قائمة السجلات غير صالحة');
    }
    return data.map((item) => Map<String, dynamic>.from(item as Map)).toList();
  }
}
