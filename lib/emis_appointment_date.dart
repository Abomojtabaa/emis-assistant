import 'emis_staff_dates.dart';
import 'dart:convert';
import 'emis_http.dart' as http;

/// Read the first appointment date from the employee response, including
/// the employment record used by older EMIS responses.
String? emisAppointmentDate(Map<String, dynamic> record) {
  String? valid(dynamic raw) {
    if (raw == null) return null;
    final match = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?:$|[T ])')
        .firstMatch(raw.toString().trim());
    if (match == null) return null;
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    if (year < 1900 || year > 2100) return null;
    final date = DateTime(year, month, day);
    if (date.year != year || date.month != month || date.day != day) return null;
    return date.toIso8601String().split('T').first;
  }

  final employment = record['employmentRecord'] ?? record['EmploymentRecord'];
  final nested = employment is Map ? employment : const {};
  for (final map in [record, nested]) {
    for (final key in ['dateOfStartWorking', 'DateOfStartWorking',
      'firstAppointmentDate', 'firstEmploymentDate', 'appointmentDate']) {
      final value = valid(map[key]);
      if (value != null) return value;
    }
  }
  for (final map in [record, nested]) {
    final value = valid(map['initiateDate']) ?? valid(map['InitiateDate']);
    if (value != null) return value;
  }
  return null;
}

Future<void> verifyEmisAppointmentDate({
  required String token,
  required String employeeId,
  required String expected,
  bool strict = false,
}) async {
  final uri = Uri.https('emis.moedu.gov.iq', '/api/employee/getemployee/$employeeId');
  final headers = {
    'Authorization': token.toLowerCase().startsWith('bearer ') ? token : 'Bearer $token',
    'Accept': 'application/json',
    'Cache-Control': 'no-cache, no-store',
    'Pragma': 'no-cache',
  };
  for (var attempt = 0; attempt < 4; attempt++) {
    if (attempt > 0) await Future<void>.delayed(Duration(milliseconds: 500 * attempt));
    try {
      final response = await http.get(uri, headers: headers).timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) continue;
      dynamic data = jsonDecode(utf8.decode(response.bodyBytes));
      for (var depth = 0; depth < 3 && data is Map; depth++) {
        final nested = data['data'] ?? data['result'];
        if (nested is! Map) break;
        data = nested;
      }
      if (data is Map && (strict ? staffDate(data, StaffDateKind.appointment) : emisAppointmentDate(Map<String, dynamic>.from(data))) == expected) return;
    } catch (_) {}
  }
  throw Exception('لم يؤكد خادم EMIS حفظ تاريخ التعيين المدخل. تحقق من البيانات وأعد المحاولة.');
}
