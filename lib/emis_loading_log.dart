import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Persistent diagnostics for EMIS startup catalog loading.
/// Authentication headers, access tokens and refresh tokens are never accepted.
class EmisLoadingLog {
  static const String fileName = 'emis_loading_log.txt';
  static Future<void> _pendingWrites = Future<void>.value();

  static Future<File> _file() async {
    final directory = await getApplicationDocumentsDirectory();
    return File('${directory.path}/$fileName');
  }

  static Future<void> startRun() async {
    _pendingWrites = _pendingWrites.then((_) async {
      try {
        final file = await _file();
        if (await file.exists() && await file.length() > 2 * 1024 * 1024) {
          final old = await file.readAsString();
          final keepFrom = old.length - 1500 * 1024;
          await file.writeAsString(
            keepFrom > 0 ? old.substring(keepFrom) : old,
            flush: true,
          );
        }
        await file.writeAsString(
          '\n${'-' * 72}\n'
          'سجل تحميل بيانات EMIS — تشغيل جديد\n'
          'بدأ التشغيل: ${DateTime.now().toIso8601String()}\n'
          'ملاحظة: لا يتضمن هذا السجل رموز الدخول أو كلمات المرور.\n'
          '${'-' * 72}\n',
          mode: FileMode.append,
          flush: true,
        );
      } catch (_) {
        // Diagnostics must never prevent the app from continuing.
      }
    });
    await _pendingWrites;
  }

  static Future<void> recordDropdownPipeline({
    required String screen,
    required String field,
    required String stage,
    int? incomingCount,
    int? acceptedCount,
    int? placeholderCount,
    int? unverifiedCount,
    int? existingCount,
    int? resultCount,
    int? completeCount,
    Map<String, int>? sourceCounts,
    String? outcome,
    String? reason,
  }) async {
    await record(
      'مسار تشخيص القائمة: screen=$screen; field=$field; stage=$stage; '
      'incoming=${incomingCount ?? '-'}; accepted=${acceptedCount ?? '-'}; '
      'placeholders=${placeholderCount ?? '-'}; unverified=${unverifiedCount ?? '-'}; '
      'existing=${existingCount ?? '-'}; result=${resultCount ?? '-'}; '
      'complete=${completeCount ?? '-'}; sources=${sourceCounts == null ? '-' : sourceCounts.entries.map((entry) => '${entry.key}:${entry.value}').join(',')}; '
      'outcome=${outcome ?? '-'}; reason=${reason ?? '-'}',
    );
  }

  static Future<void> record(String message) async {
    final safe = message
        .replaceAll(RegExp(r'Bearer\s+[^\s,;]+', caseSensitive: false), '[AUTH_REDACTED]')
        .replaceAll(RegExp(r'(accessToken|refreshToken|password)\s*[:=]\s*[^\s,;]+', caseSensitive: false), r'$1=[REDACTED]');
    _pendingWrites = _pendingWrites.then((_) async {
      try {
        final file = await _file();
        await file.writeAsString(
          '[${DateTime.now().toIso8601String()}] $safe\n',
          mode: FileMode.append,
          flush: true,
        );
      } catch (_) {
        // Diagnostics must never prevent the app from continuing.
      }
    });
    await _pendingWrites;
  }

  static String _safeEndpoint(String endpoint) {
    final uri = Uri.tryParse(endpoint);
    if (uri == null) return endpoint.split('?').first;
    final keys = uri.queryParameters.keys.toList()..sort();
    return uri.replace(
      query: keys.isEmpty ? null : keys.map((key) => '${Uri.encodeQueryComponent(key)}=[redacted]').join('&'),
    ).toString();
  }

  static bool _isDropdownEndpoint(String endpoint) {
    final path = endpoint.toLowerCase();
    return path.contains('/selectoption/') ||
        path.contains('/countrystructure/') ||
        path.contains('/employee/getemployeesoptions') ||
        path.contains('/employeetransfer/getallemployeetransferoptions');
  }

  /// Records option-list traffic only; personal record endpoints are excluded.
  static Future<void> recordDropdownExchange({
    required String screen,
    required String endpoint,
    required String phase,
    int? statusCode,
    int? durationMs,
    String? responseBody,
    String? error,
  }) async {
    if (!_isDropdownEndpoint(endpoint)) return;
    final details = StringBuffer(
      'تبادل قائمة أثناء الاستخدام: screen=$screen; phase=$phase; endpoint=${_safeEndpoint(endpoint)}',
    );
    if (statusCode != null) details.write('; status=$statusCode');
    if (durationMs != null) details.write('; durationMs=$durationMs');
    if (error != null) details.write('; error=$error');
    if (responseBody != null) {
      const maxChars = 300000;
      final clipped = responseBody.length > maxChars ? responseBody.substring(0, maxChars) : responseBody;
      details.write('; responseChars=${responseBody.length}; response=$clipped');
      if (responseBody.length > maxChars) details.write('; responseTruncated=true');
    }
    await record(details.toString());
  }

  static Future<void> recordDropdownSnapshot({
    required String screen,
    required Map<String, dynamic> options,
    String reason = 'form_loaded',
  }) async {
    final keys = options.keys.toList()..sort();
    await record('لقطة قوائم النموذج: screen=$screen; reason=$reason; keys=${keys.join(',')}');
    for (final key in keys) {
      final raw = options[key];
      if (raw is! List) continue;
      final rows = raw.whereType<Map>().map((item) => <String, dynamic>{
        'value': item['value'] ?? item['id'] ?? item['code'],
        'displayName': item['displayName'] ?? item['label'] ?? item['name'] ?? item['text'],
      }).toList();
      final valueCounts = <String, int>{};
      for (final row in rows) {
        final value = '${row['value'] ?? ''}'.trim();
        if (value.isNotEmpty) valueCounts[value] = (valueCounts[value] ?? 0) + 1;
      }
      final duplicateValues = valueCounts.entries
          .where((entry) => entry.value > 1)
          .map((entry) => entry.key)
          .toList(growable: false);
      final emptyLabels = rows.where((row) =>
          '${row['displayName'] ?? ''}'.trim().isEmpty).length;
      final emptyValues = rows.where((row) =>
          '${row['value'] ?? ''}'.trim().isEmpty).length;
      await record(
        'قائمة معروضة: screen=$screen; key=$key; count=${rows.length}; '
        'uniqueValues=${valueCounts.length}; duplicateValueCount=${duplicateValues.length}; '
        'emptyLabels=$emptyLabels; emptyValues=$emptyValues; options=${jsonEncode(rows)}',
      );
    }
  }

  /// Records dropdown UI lifecycle and interaction events without storing
  /// the selected value itself (which may be user-entered or identifying data).
  static Future<void> recordDropdownUiEvent({
    required String screen,
    required String field,
    required String event,
    int? itemCount,
    bool? enabled,
    bool? selectedValuePresent,
    int? duplicateValueCount,
    int? emptyLabelCount,
    String? outcome,
    String? error,
  }) async {
    final parts = <String>[
      'تشخيص واجهة القائمة',
      'screen=$screen',
      'field=$field',
      'event=$event',
      if (itemCount != null) 'itemCount=$itemCount',
      if (enabled != null) 'enabled=$enabled',
      if (selectedValuePresent != null) 'selectedValuePresent=$selectedValuePresent',
      if (duplicateValueCount != null) 'duplicateValueCount=$duplicateValueCount',
      if (emptyLabelCount != null) 'emptyLabelCount=$emptyLabelCount',
      if (outcome != null) 'outcome=$outcome',
      if (error != null) 'error=$error',
    ];
    await record(parts.join('; '));
  }

  /// Captures safe runtime errors with stack traces for correlation with
  /// dropdown failures and broken widget builds.
  static Future<void> recordRuntimeError({
    required String source,
    required Object error,
    StackTrace? stack,
  }) async {
    await record(
      'خطأ وقت التشغيل: source=$source; error=$error'
      '${stack == null ? '' : '; stack=$stack'}',
    );
  }

}
