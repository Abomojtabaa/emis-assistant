import 'dart:convert';
import 'package:flutter/services.dart';
import 'emis_api_client.dart';
import 'emis_batch_control.dart';
import 'emis_edit_snapshot.dart';
import 'emis_http.dart' as http;
import 'emis_options.dart';
import 'emis_roster_requests.dart';

/// Shared UI formatter for first appointment date: insert separators as soon
/// as the fourth and sixth digits are entered, without waiting for digit 5/7.
/// Arabic and Persian digits become ASCII; editing keeps the logical cursor.
class EmisAppointmentDateInputFormatter extends TextInputFormatter {
  const EmisAppointmentDateInputFormatter();

  static String _digits(String text) {
    final result = StringBuffer();
    for (final code in text.codeUnits) {
      if (code >= 48 && code <= 57) {
        result.writeCharCode(code);
      } else if (code >= 0x0660 && code <= 0x0669) {
        result.writeCharCode(code - 0x0660 + 48);
      } else if (code >= 0x06F0 && code <= 0x06F9) {
        result.writeCharCode(code - 0x06F0 + 48);
      }
    }
    return result.toString();
  }

  static String _format(String digits) {
    final result = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      result.write(digits[i]);
      if (i == 3 || i == 5) result.write('-');
    }
    return result.toString();
  }

  static int _digitOffset(String text, int offset) =>
      _digits(text.substring(0, offset < 0 ? text.length : offset.clamp(0, text.length).toInt())).length;

  static int _textOffset(int digitOffset, int totalDigits) {
    final n = digitOffset.clamp(0, totalDigits).toInt();
    return n + (n >= 4 ? 1 : 0) + (n >= 6 ? 1 : 0);
  }

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    // Do not interrupt an IME while it is composing.
    if (newValue.composing.isValid && !newValue.composing.isCollapsed) {
      return newValue;
    }
    if (!RegExp(r'^[0-9٠-٩۰-۹/.\s-]*$').hasMatch(newValue.text)) {
      return oldValue;
    }
    var digits = _digits(newValue.text);
    if (digits.length > 8) return oldValue;
    var base = _digitOffset(newValue.text, newValue.selection.baseOffset);
    var extent = _digitOffset(newValue.text, newValue.selection.extentOffset);

    // Backspace over an inserted separator must delete the preceding digit,
    // rather than instantly re-inserting the separator and trapping the user.
    if (oldValue.selection.isCollapsed && newValue.selection.isCollapsed &&
        oldValue.text.length == newValue.text.length + 1 &&
        _digits(oldValue.text) == digits && newValue.selection.isValid) {
      final deletedAt = newValue.selection.extentOffset;
      if (deletedAt >= 0 && deletedAt < oldValue.text.length &&
          oldValue.text[deletedAt] == '-') {
        final backward = oldValue.selection.extentOffset > deletedAt;
        final index = backward ? extent - 1 : extent;
        if (index >= 0 && index < digits.length) {
          digits = digits.substring(0, index) + digits.substring(index + 1);
          base = extent = index;
        }
      }
    }
    final formatted = _format(digits);
    return TextEditingValue(
      text: formatted,
      selection: TextSelection(
        baseOffset: _textOffset(base, digits.length),
        extentOffset: _textOffset(extent, digits.length),
      ),
      composing: TextRange.empty,
    );
  }
}

enum StaffDateKind { appointment }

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

/// The current EMIS profile exposes exactly one appointment field at root.
class StaffDateField {
  const StaffDateField(this.key, this.raw);
  final String key;
  final dynamic raw;
  String? get date => validStaffDate(raw);
}

StaffDateField? staffDateField(Map record, StaffDateKind kind) {
  final key = EmisEditSnapshot.matchingKey(record, 'initiateDate');
  return key == null ? null : StaffDateField(key, record[key]);
}

String? staffDate(Map record, StaffDateKind kind) => staffDateField(record, kind)?.date;

/// Distinguish a genuinely empty value from a missing or unsupported response
/// field. Never infer an appointment from a legacy employment date.
String staffAppointmentReadState(Map record) {
  final field = staffDateField(record, StaffDateKind.appointment);
  if (field == null) {
    return 'حقل InitiateDate غائب من الاستجابة';
  }
  if (field.date != null) return 'مسجل';
  final value = field.raw?.toString().trim() ?? '';
  if (value.isEmpty || value.startsWith('0001-01-01')) return 'غير مسجل';
  return 'صيغة تاريخ غير معروفة من الخادم';
}

// The GET entity contains read-only data (user, audit timestamps, linked
// entities). The successful PUT captured in the teacher HAR uses this DTO.
// Map only observed writable fields; never manufacture missing values.
const _staffUpdateKeys = [
  'Id', 'EmployeeIdNumber', 'FamilyNumber', 'IsTeacher', 'EmploymentType',
  'EmployeeCategory', 'Classification', 'JobDesignation', 'EmploymentGrade',
  'EmploymentStage', 'WeeklyTeachingQuota', 'InitiateDate', 'EducationLevel',
  'GraduationYear', 'UniversityName', 'Specialization', 'Name', 'FatherName',
  'GrandFatherName', 'FathersGrandFatherName', 'SurName', 'MotherName',
  'MothersFatherName', 'MothersGrandFatherName', 'ImageUrl', 'DateOfBirth',
  'Gender', 'Nationality', 'CountryOfBirth', 'HomeTown', 'IdentificationId',
  'Identification', 'FatherIdentificationId', 'FatherIdentification',
  'MotherTongue', 'MaritalStatus', 'BloodGroup', 'Religion', 'HomePhoneNumber',
  'Status', 'Notes', 'SpecialNeedsInformation', 'EmergencyContactName',
  'EmergencyContactRelationship', 'EmergencyContactPhoneNumber', 'Address',
  'AgeExceptionReason', 'AgeExceptionAttachmentUrl', 'ageExceptionAttachment',
];
const _identityKeys = ['IdNumber', 'IssuingCountry', 'IdType', 'issuingDate'];
const _addressKeys = ['AddressType', 'Town', 'Area', 'Quarter', 'Street',
  'ClosestLocation', 'countryStructureId', 'Latitude', 'Longitude',
  'ApartmentNumber', 'BuildingNumber', 'Address1', 'Address2',
  'SchoolPhoneNumber', 'MobilePhoneNumber', 'Email', 'Fax', 'Website'];
const _employmentKeys = ['EmploymentStatuses', 'IsCurrentlyActive',
  'CurrentBelongToEntityId', 'CurrentEmploymentPosition', 'CurrentPosition'];
const _statusKeys = ['StatusType', 'DisEngagementDate',
  'MinistryOfficialDocumentNumber', 'Reason', 'AssignedEntityName',
  'CurrentBelongToEntityId'];

Map<String, dynamic> _staffWriteFields(Map source, List<String> keys) {
  final result = <String, dynamic>{};
  for (final key in keys) {
    final actual = EmisEditSnapshot.matchingKey(source, key);
    if (actual != null) result[key] = source[actual];
  }
  return result;
}

/// Current web PUT DTO: appointment and employment properties are root
/// fields. Never copy GET-only metadata or historical status/position dates.
Map<String, dynamic> staffUpdatePayload(Map<String, dynamic> raw, {String? appointment}) {
  if (appointment != null && validStaffDate(appointment) != appointment) {
    throw ArgumentError('تاريخ غير صالح');
  }
  final result = _staffWriteFields(raw, _staffUpdateKeys);
  if (appointment != null) {
    result['InitiateDate'] = appointment;
  } else if (result.containsKey('InitiateDate')) {
    result['InitiateDate'] = validStaffDate(result['InitiateDate']);
  }
  for (final name in ['Identification', 'FatherIdentification', 'Address']) {
    final value = result[name];
    if (value is Map) {
      result[name] = _staffWriteFields(value, name == 'Address' ? _addressKeys : _identityKeys);
    }
  }
  final employment = EmisEditSnapshot.read(raw, 'employmentRecord');
  for (final key in _employmentKeys) {
    final root = EmisEditSnapshot.matchingKey(raw, key);
    if (root != null) {
      result[key] = raw[root];
    } else if (employment is Map) {
      final nested = EmisEditSnapshot.matchingKey(employment, key);
      if (nested != null) result[key] = employment[nested];
    }
  }
  final statuses = result['EmploymentStatuses'];
  if (statuses is List) {
    result['EmploymentStatuses'] = statuses.whereType<Map>()
        .map((row) => _staffWriteFields(row, _statusKeys)).toList();
  }
  return result;
}

Map<String, dynamic> staffDatePayload(Map<String, dynamic> raw, StaffDateKind kind, String date) =>
    staffUpdatePayload(raw, appointment: date);

/// Only expose structured validation messages, never the entire response body
/// or authentication/record metadata. Keep the message bounded.
String staffSaveError(int statusCode, String responseBody) {
  final base = 'فشل الحفظ (HTTP $statusCode)';
  try {
    final decoded = jsonDecode(responseBody);
    if (decoded is Map && decoded['errors'] is Map) {
      final errors = decoded['errors'] as Map;
      final fields = errors.keys.map((key) => key.toString())
          .where((key) => RegExp(r'^[A-Za-z0-9_.\[\]-]{1,100}$').hasMatch(key))
          .take(6).join('، ');
      if (fields.isNotEmpty) return '$base. حقول رفضها الخادم: $fields';
    }
  } catch (_) {}
  return '$base. لم يحدد الخادم حقول الخطأ في استجابة التحقق.';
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
        !EmisEditSnapshot.equal(current?.raw, scannedField?.raw)) {
      throw StateError('تغير التاريخ بعد الفحص؛ أعد الفحص');
    }
    if (current?.date == date) return raw;
    final payload = staffDatePayload(raw, kind, date);
    final uri = Uri.https('emis.moedu.gov.iq', '/api/employee/updateemployee');
    final body = jsonEncode(payload);
    _checkSession();
    final client = http.sessionClient(timeout: const Duration(seconds: 30));
    var statusCode = 0;
    try {
      final response = await client.put(uri, headers: _headers, body: body);
      statusCode = response.statusCode;
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError(staffSaveError(response.statusCode, utf8.decode(response.bodyBytes, allowMalformed: true)));
      }
    } finally { client.close(); }
    String readState = 'تعذر التحقق';
    for (var attempt = 0; attempt < 4; attempt++) {
      if (attempt > 0) await Future<void>.delayed(Duration(milliseconds: 500 * attempt));
      final saved = await fetch(id);
      if (staffDate(saved, kind) == date) return saved;
      readState = staffAppointmentReadState(saved);
      if (readState == 'مسجل') readState = 'الخادم أعاد تاريخاً مختلفاً';
    }
    throw StateError('HTTP $statusCode؛ $readState. لم يؤكد الخادم حفظ التاريخ؛ لا تكرر الحفظ تلقائياً');
  }
}
