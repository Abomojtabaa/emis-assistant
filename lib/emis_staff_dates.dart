import 'dart:convert';
import 'emis_api_client.dart';
import 'emis_batch_control.dart';
import 'emis_edit_snapshot.dart';
import 'emis_http.dart' as http;
import 'emis_options.dart';
import 'emis_roster_requests.dart';

enum StaffDateKind { appointment, commencement }

String? validStaffDate(dynamic raw) {
  final m = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?:$|[T ])')
      .firstMatch(raw?.toString().trim() ?? '');
  if (m == null) return null;
  final y = int.parse(m.group(1)!), mo = int.parse(m.group(2)!), d = int.parse(m.group(3)!);
  if (y < 1900 || y > 2100 || mo < 1 || mo > 12 || d < 1 || d > 31) return null;
  final value = DateTime(y, mo, d);
  if (value.year != y || value.month != mo || value.day != d) return null;
  return value.toIso8601String().split('T').first;
}

const _appointmentKeys = ['dateOfStartWorking', 'firstAppointmentDate',
  'firstEmploymentDate', 'appointmentDate'];
// InitiateDate may refer to a position/status record, not commencement.
// Never infer that it is the separate commencement field.
const _commencementKeys = ['commencementDate', 'dateOfCommencement',
  'dateOfAssumingDuty', 'assumptionOfDutyDate'];

Map _employment(Map record) {
  final value = EmisEditSnapshot.read(record, 'employmentRecord');
  return value is Map ? value : const {};
}
class StaffDateField {
  const StaffDateField(this.key, this.nested, this.raw);
  final String key;
  final bool nested;
  final dynamic raw;
  String? get date => validStaffDate(raw);
}
StaffDateField? staffDateField(Map record, StaffDateKind kind) {
  final keys = kind == StaffDateKind.appointment ? _appointmentKeys : _commencementKeys;
  final nested = _employment(record);
  for (final key in keys) {
    for (final isNested in [false, true]) {
      final owner = isNested ? nested : record;
      final actual = EmisEditSnapshot.matchingKey(owner, key);
      if (actual != null) return StaffDateField(actual, isNested, owner[actual]);
    }
  }
  return null;
}
String? staffDate(Map record, StaffDateKind kind) => staffDateField(record, kind)?.date;
String? staffRecordInitiation(Map record) => validStaffDate(
  EmisEditSnapshot.read(record, 'initiateDate') ??
      EmisEditSnapshot.read(_employment(record), 'initiateDate'));

Map<String, dynamic> staffDatePayload(Map<String, dynamic> raw, StaffDateKind kind, String date) {
  if (validStaffDate(date) != date) throw ArgumentError('تاريخ غير صالح');
  final field = staffDateField(raw, kind);
  if (kind == StaffDateKind.commencement && (field == null || field.nested)) {
    throw StateError('حقل المباشرة المستقل غير مؤكد في سجل EMIS');
  }
  final result = EmisEditSnapshot.copy(raw);
  if (field != null) {
    if (field.nested) {
      final employmentKey = EmisEditSnapshot.matchingKey(result, 'employmentRecord')!;
      final nested = Map<String, dynamic>.from(result[employmentKey] as Map);
      EmisEditSnapshot.write(nested, field.key, date);
      result[employmentKey] = nested;
    } else {
      EmisEditSnapshot.write(result, field.key, date);
    }
  }
  // Existing updateemployee contract uses DateOfStartWorking at root.
  if (kind == StaffDateKind.appointment) {
    EmisEditSnapshot.write(result, 'DateOfStartWorking', date);
  }
  return result;
}

class EmisStaffDates {
  EmisStaffDates({required this.token, required this.schoolId, required this.isTeacher})
      : _engine = EmisApiClient.shared;
  final String token, schoolId;
  final bool isTeacher;
  final EmisApiClient _engine;
  Map<String, String> get _headers => {
    'Authorization': token, 'Accept': 'application/json',
    'Cache-Control': 'no-cache', 'Pragma': 'no-cache',
    'Content-Type': 'application/json; charset=utf-8',
  };
  void _checkSession() {
    if (!identical(_engine, EmisApiClient.shared)) throw StateError('تغيرت جلسة العمل');
  }
  Future<Map<String, dynamic>> fetch(String id) async {
    _checkSession();
    final res = await _engine.get(
      Uri.https('emis.moedu.gov.iq', '/api/employee/getemployee/$id'),
      _headers, fresh: true, maxRetries: 2, timeout: const Duration(seconds: 20),
    );
    _checkSession();
    if (res.statusCode != 200) throw StateError('تعذر استيراد السجل');
    final raw = EmisOptions.unwrap(jsonDecode(utf8.decode(res.bodyBytes)));
    if (raw is! Map || EmisEditSnapshot.read(raw, 'id')?.toString() != id) {
      throw StateError('استجابة سجل غير مطابقة');
    }
    final role = EmisEditSnapshot.read(raw, 'isTeacher');
    if (role is bool && role != isTeacher) throw StateError('نوع السجل غير مطابق');
    final entity = EmisEditSnapshot.read(raw, 'currentBelongToEntityId');
    if (entity != null && entity.toString() != schoolId) {
      throw StateError('السجل خارج المدرسة الحالية');
    }
    return Map<String, dynamic>.from(raw);
  }
  Future<List<Map<String, dynamic>>> scan({
    required EmisBatchControl control, required bool Function() cancelled,
    required void Function(int, int) onProgress, required void Function(String) onPhase,
  }) async {
    _checkSession();
    onPhase('جاري استيراد قائمة المدرسة...');
    final roster = await EmisRosterRequests.readAll(
      schoolId: schoolId, headers: _headers, isTeacher: isTeacher, engine: _engine,
      cancelled: () => cancelled() || control.cancelled,
    );
    final revision = _engine.data.revision;
    onPhase('جاري فحص تواريخ السجلات...');
    return readEmisBatch<Map<String, dynamic>>(
      count: roster.length, concurrency: 4, control: control,
      cancelled: () => cancelled() || control.cancelled ||
          revision != _engine.data.revision || !identical(_engine, EmisApiClient.shared),
      read: (i) => fetch(roster[i]['id'].toString()), onProgress: onProgress,
    );
  }
  Future<Map<String, dynamic>> update({
    required String id, required StaffDateKind kind, required String date,
    required StaffDateField? scannedField,
  }) async {
    _checkSession();
    final roster = await EmisRosterRequests.readAll(
      schoolId: schoolId, headers: _headers, isTeacher: isTeacher, engine: _engine,
    );
    if (!roster.any((row) => row['id'].toString() == id)) {
      throw StateError('السجل لم يعد في نطاق المدرسة');
    }
    final raw = await fetch(id);
    final current = staffDateField(raw, kind);
    if (current?.key.toLowerCase() != scannedField?.key.toLowerCase() ||
        current?.nested != scannedField?.nested ||
        !EmisEditSnapshot.equal(current?.raw, scannedField?.raw)) {
      throw StateError('تغير التاريخ بعد الفحص؛ أعد الفحص');
    }
    if (current?.date == date) return raw;
    final otherKind = kind == StaffDateKind.appointment ? StaffDateKind.commencement : StaffDateKind.appointment;
    final other = staffDateField(raw, otherKind);
    final initiate = staffRecordInitiation(raw);
    final payload = staffDatePayload(raw, kind, date);
    final uri = Uri.https('emis.moedu.gov.iq', '/api/employee/updateemployee');
    final body = jsonEncode(payload);
    _checkSession();
    final client = http.sessionClient(timeout: const Duration(seconds: 30));
    try {
      var response = await client.put(uri, headers: _headers, body: body);
      if (response.statusCode == 405 || response.statusCode == 415) {
        response = await client.post(uri, headers: _headers, body: body);
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('لم يقبل الخادم التعديل (HTTP ${response.statusCode})');
      }
    } finally { client.close(); }
    for (var attempt = 0; attempt < 4; attempt++) {
      if (attempt > 0) await Future<void>.delayed(Duration(milliseconds: 500 * attempt));
      final saved = await fetch(id);
      if (staffDate(saved, kind) != date) continue;
      if (staffDate(saved, otherKind) != other?.date ||
          staffRecordInitiation(saved) != initiate) {
        throw StateError('تغير تاريخ آخر في الخادم؛ راجع السجل قبل أي تعديل إضافي');
      }
      return saved;
    }
    throw StateError('لم يؤكد الخادم حفظ التاريخ؛ أعد الفحص ولا تكرر الحفظ تلقائياً');
  }
}
