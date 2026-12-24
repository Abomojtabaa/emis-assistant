import 'dart:convert';
import 'emis_api_client.dart';
import 'emis_roster_requests.dart';
import 'emis_edit_snapshot.dart';
import 'emis_options.dart';
import 'emis_http.dart' as http;

enum StaffAccountState { unlinked, linked, unknown }

enum StaffSchoolScope { matches, missing, mismatch }

/// Current EMIS responses may flatten employment fields to the root.
/// Accept the captured nested form as well; explicit conflicting or invalid
/// identifiers must never be overridden by membership in an older roster.
StaffSchoolScope staffAccountSchoolScope(Map record, String schoolId) {
  final expected = int.tryParse(schoolId.trim());
  if (expected == null || expected <= 0) return StaffSchoolScope.mismatch;
  final employment = EmisEditSnapshot.read(record, 'employmentRecord');
  final values = [
    EmisEditSnapshot.read(record, 'currentBelongToEntityId'),
    if (employment is Map)
      EmisEditSnapshot.read(employment, 'currentBelongToEntityId'),
  ];
  var found = false;
  for (final value in values) {
    if (value == null || (value is String && value.trim().isEmpty)) continue;
    final parsed = int.tryParse(value.toString().trim());
    if (parsed != expected) return StaffSchoolScope.mismatch;
    found = true;
  }
  return found ? StaffSchoolScope.matches : StaffSchoolScope.missing;
}

class StaffAccountProfile {
  const StaffAccountProfile(this.state, {this.userName, this.email, this.disabled});
  final StaffAccountState state;
  final String? userName, email;
  final bool? disabled;

  factory StaffAccountProfile.fromRecord(Map row) {
    final account = EmisEditSnapshot.read(row, 'userAccount');
    final user = EmisEditSnapshot.read(row, 'user');
    final id = EmisEditSnapshot.read(row, 'userId');
    if (id != null || account != null || user != null) {
      final details = account is Map ? account : user is Map ? user : const {};
      final disabled = EmisEditSnapshot.read(details, 'isDisabled');
      final name = EmisEditSnapshot.read(details, 'userName');
      final email = EmisEditSnapshot.read(details, 'email');
      return StaffAccountProfile(StaffAccountState.linked,
        userName: name is String ? name : null,
        email: email is String ? email : null,
        disabled: disabled is bool ? disabled : null);
    }
    return StaffAccountProfile(
      ['userId', 'userAccount', 'user'].every((key) =>
        EmisEditSnapshot.matchingKey(row, key) != null)
        ? StaffAccountState.unlinked : StaffAccountState.unknown);
  }
}

bool validStaffAccountPassword(String value) =>
    value.length >= 8 && RegExp(r'\d').hasMatch(value) &&
    RegExp(r'[A-Z]').hasMatch(value) &&
    RegExp(r'[!@#$%^&*(),.?":{}|<>]').hasMatch(value);

bool validStaffAccountEmail(String value) =>
    RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value.trim());

class StaffAccountFailure implements Exception {
  const StaffAccountFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Only account creation is documented by the captured EMIS flow.
/// Never send creation requests to change or replace existing accounts.
class EmisStaffAccounts {
  EmisStaffAccounts({required this.token, required this.schoolId, required this.isTeacher})
    : _engine = EmisApiClient.shared;
  final String token, schoolId;
  final bool isTeacher;
  final EmisApiClient _engine;
  final Set<int> _rosterIds = {};
  Map<String,String> get _headers => {
    'Authorization': token, 'Accept': 'application/json',
    'Cache-Control': 'no-cache', 'Pragma': 'no-cache',
  };

  void _checkSession() {
    if (!identical(_engine, EmisApiClient.shared)) {
      throw const StaffAccountFailure('تغيرت جلسة الدخول؛ أعد فتح الأداة.');
    }
  }

  Future<List<Map<String,dynamic>>> roster({bool Function()? cancelled}) async {
    _checkSession();
    _rosterIds.clear();
    final rows = await EmisRosterRequests.readAll(schoolId: schoolId,
      headers: _headers, isTeacher: isTeacher, engine: _engine,
      cancelled: () => !identical(_engine, EmisApiClient.shared) || (cancelled?.call() ?? false));
    _checkSession();
    _rosterIds.addAll(rows.map((row) => int.parse(row['id'].toString())));
    return rows;
  }

  Future<void> _confirmRosterMembership(int id) async {
    final rows = await EmisRosterRequests.readAll(schoolId: schoolId,
      headers: _headers, isTeacher: isTeacher, engine: _engine,
      cancelled: () => !identical(_engine, EmisApiClient.shared));
    _checkSession();
    final matches = rows.where((row) =>
      int.tryParse(row['id'].toString()) == id && row['isTeacher'] == isTeacher);
    if (matches.length != 1) {
      _rosterIds.remove(id);
      throw const StaffAccountFailure('تعذر تأكيد وجود السجل في قائمة المدرسة الحالية.');
    }
    _rosterIds.add(id);
  }

  Future<StaffAccountProfile> read(int id) async {
    _checkSession();
    if (!_rosterIds.contains(id)) {
      throw const StaffAccountFailure('السجل ليس ضمن القائمة الحالية.');
    }
    final response = await _engine.get(
      Uri.https('emis.moedu.gov.iq', '/api/employee/getemployee/$id'),
      _headers, fresh: true, maxRetries: 0);
    _checkSession();
    if (response.statusCode != 200) {
      throw StaffAccountFailure('تعذر قراءة الحساب (HTTP ' + response.statusCode.toString() + ').');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is Map &&
        (decoded['success'] == false || decoded['isSuccess'] == false)) {
      throw const StaffAccountFailure('رفض الخادم قراءة السجل.');
    }
    final raw = EmisOptions.unwrap(decoded);
    if (raw is! Map ||
        int.tryParse(EmisEditSnapshot.read(raw, 'id').toString()) != id ||
        EmisEditSnapshot.read(raw, 'isTeacher') != isTeacher) {
      throw const StaffAccountFailure('استجابة السجل غير مطابقة.');
    }
    final scope = staffAccountSchoolScope(raw, schoolId);
    if (scope == StaffSchoolScope.mismatch) {
      throw const StaffAccountFailure('السجل لا يتبع المدرسة الحالية أو توجد بيانات ارتباط متعارضة.');
    }
    if (scope == StaffSchoolScope.missing) {
      // The detail response may omit the school field. Require independent,
      // fresh school- and role-scoped roster membership instead of guessing.
      await _confirmRosterMembership(id);
    }
    return StaffAccountProfile.fromRecord(raw);
  }

  Future<void> create(int id, {required String userName, required String email,
      required String password, required bool disabled}) async {
    if (userName.trim().isEmpty || !validStaffAccountEmail(email) ||
        !validStaffAccountPassword(password)) {
      throw const StaffAccountFailure('تحقق من بيانات الحساب.');
    }
    // Revalidate membership before each write even if the detail has an ID.
    await _confirmRosterMembership(id);
    if ((await read(id)).state != StaffAccountState.unlinked) {
      throw const StaffAccountFailure('الحساب مرتبط بالفعل أو تعذر تأكيد عدم وجوده.');
    }
    _checkSession();
    final client = http.sessionClient(timeout: const Duration(seconds: 30));
    try {
      final response = await client.post(
        Uri.https('emis.moedu.gov.iq', '/api/employee/createaccountforemployee'),
        headers: {..._headers, 'Content-Type': 'application/json'},
        body: jsonEncode({'employeeId': id, 'userName': userName.trim(),
          'email': email.trim(), 'password': password, 'isDisabled': disabled}));
      _checkSession();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StaffAccountFailure(response.statusCode == 403
          ? 'ليس لديك صلاحية إنشاء الحساب.'
          : 'رفض الخادم إنشاء الحساب (HTTP ' + response.statusCode.toString() +
              '). تحقق من الاسم والبريد والصلاحيات.');
      }
      if ((await read(id)).state != StaffAccountState.linked) {
        throw const StaffAccountFailure('لم يتأكد الربط بعد؛ أعد قراءة الحساب قبل أي محاولة أخرى.');
      }
    } finally { client.close(); }
  }
}
