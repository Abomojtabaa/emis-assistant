import 'emis_staff_dates.dart';
import 'dart:convert';
import 'emis_http.dart' as http;

/// First appointment has a single authoritative field in the profile.
String? emisAppointmentDate(Map<String, dynamic> record) =>
    staffDate(record, StaffDateKind.appointment);

/// The successful addemployee response in the captured web request contains
/// the created record ID. Missing IDs cannot be verified safely.
String? emisAddedStaffId(String body) {
  try {
    dynamic data = jsonDecode(body);
    for (var depth = 0; depth < 3 && data is Map; depth++) {
      final nested = data['data'] ?? data['result'];
      if (nested is! Map) break;
      data = nested;
    }
    if (data is! Map) return null;
    final id = (data['id'] ?? data['Id'])?.toString().trim() ?? '';
    return (int.tryParse(id) ?? 0) > 0 ? id : null;
  } catch (_) {
    return null;
  }
}

Future<bool> confirmEmisAddedStaffAppointment({
  required String token,
  required String responseBody,
  required String expected,
}) async {
  final id = emisAddedStaffId(responseBody);
  if (id == null) return false;
  try {
    await verifyEmisAppointmentDate(token: token, employeeId: id, expected: expected);
    return true;
  } catch (_) {
    // The create call already succeeded. Never submit a duplicate create.
    return false;
  }
}

Future<void> verifyEmisAppointmentDate({
  required String token,
  required String employeeId,
  required String expected,
}) async {
  final uri = Uri.https('emis.moedu.gov.iq', '/api/employee/getemployee/$employeeId');
  final headers = {
    'Authorization': token.toLowerCase().startsWith('bearer ') ? token : 'Bearer $token',
    'Accept': 'application/json',
    'Cache-Control': 'no-cache, no-store',
    'Pragma': 'no-cache',
  };
  String readState = 'تعذر قراءة السجل';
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
      if (data is Map && (data['id'] ?? data['Id'])?.toString() == employeeId) {
        if (staffDate(data, StaffDateKind.appointment) == expected) return;
        readState = staffAppointmentReadState(data);
        if (readState == 'مسجل') readState = 'الخادم أعاد تاريخاً مختلفاً';
      }
    } catch (_) {}
  }
  throw Exception('لم يؤكد خادم EMIS حفظ تاريخ التعيين: $readState. تحقق من السجل قبل إعادة الحفظ.');
}
