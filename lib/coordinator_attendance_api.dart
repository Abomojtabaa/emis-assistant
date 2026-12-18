import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:file_picker/file_picker.dart';

typedef AttendanceRow = Map<String, dynamic>;
bool attendanceBool(dynamic v) => v == true || v == 1 || v == '1' || v == 'true';
int attendanceId(dynamic v) {
  final id = int.tryParse('$v');
  if (id == null || id <= 0) throw const FormatException('معرّف EMIS غير صالح');
  return id;
}
String attendanceDate(DateTime v) => v.toIso8601String().substring(0, 10);

Map<String, dynamic> studentAttendancePayload({
  required int schoolId, required int stageId, required int classroomId,
  required int academicYearId, required String date, required int recordId,
  required bool absenceTaken, required List<AttendanceRow> rows,
}) => {
  if (recordId > 0) 'id': recordId,
  'schoolId': schoolId, 'stageId': stageId, 'classroomId': classroomId,
  'academicYearId': academicYearId, 'date': date, 'absenceTaken': absenceTaken,
  'studentDailyAbsences': [
    for (final row in rows)
      if (attendanceBool(row['isAbsent']))
        {
          'studentId': attendanceId(row['studentId']),
          'absenceType': row['absenceType'] ??
              (attendanceBool(row['hasLeave']) ? 'غائب بعذر' : 'غائب بدون عذر'),
        },
  ],
};
Map<String, dynamic> employeeAttendancePayload({
  required int schoolId, required String date, required bool attendanceTaken,
  required List<AttendanceRow> changed,
}) => {
  'ministryEntityId': schoolId, 'date': date, 'attendanceTaken': attendanceTaken,
  'employeeAbsenceChanges': [
    for (final row in changed)
      if (!attendanceBool(row['hasLeave']))
        {
          'employeeId': attendanceId(row['employeeId']),
          'isAbsent': attendanceBool(row['isAbsent']),
          'absenceType': attendanceBool(row['isAbsent']) ? 2 : null,
        },
  ],
};

class AttendanceRoster {
  final int recordId;
  final bool taken;
  final List<AttendanceRow> rows;
  const AttendanceRoster(this.recordId, this.taken, this.rows);
}
class CoordinatorAttendanceApi {
  final String token;
  final int schoolId;
  final http.Client client;
  CoordinatorAttendanceApi(this.token, String schoolId, {http.Client? client})
      : schoolId = attendanceId(schoolId), client = client ?? http.Client();
  Map<String, String> get headers => {
    'Authorization': token.toLowerCase().startsWith('bearer ') ? token : 'Bearer $token',
    'Accept': 'application/json',
  };
  Uri uri(String path, [Map<String, String>? query]) =>
      Uri.https('emis.moedu.gov.iq', '/api$path', query);
  dynamic decode(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('HTTP ${response.statusCode}');
    }
    final body = utf8.decode(response.bodyBytes);
    return body.trim().isEmpty ? null : jsonDecode(body);
  }
  Future<dynamic> get(String path, [Map<String, String>? query]) async =>
      decode(await client.get(uri(path, query), headers: headers)
          .timeout(const Duration(seconds: 30)));
  Future<void> post(String path, {Map<String, dynamic>? body,
      Map<String, String>? query}) async {
    decode(await client.post(uri(path, query),
      headers: {...headers, if (body != null) 'Content-Type': 'application/json'},
      body: body == null ? null : jsonEncode(body),
    ).timeout(const Duration(seconds: 30)));
  }
  List<AttendanceRow> rows(dynamic raw) {
    if (raw is! List || raw.any((item) => item is! Map)) {
      throw const FormatException('استجابة القائمة غير متوقعة من EMIS');
    }
    return raw.map((item) => Map<String, dynamic>.from(item as Map)).toList();
  }
  Future<List<AttendanceRow>> rooms(String stage) async => rows(await get(
    '/selectoption/getClassRooms', {'stageId': stage, 'schoolId': '$schoolId'}));
  Future<int> activeYear() async {
    final list = rows(await get('/selectoption/getActiveAcademicYear'));
    if (list.length != 1) throw const FormatException('تعذر تحديد السنة الدراسية الفعالة');
    return attendanceId(list.single['value']);
  }
  Map<String, String> pageQuery(int page) => {
    'page': '$page', 'rowsPerPage': '20', 'sortBy': 'id', 'sortOrder': 'desc',
  };
  int total(dynamic meta) {
    final raw = meta is Map ? meta['totalCount'] : meta;
    final count = int.tryParse('$raw');
    if (count == null || count < 0) throw const FormatException('عدد السجلات غير صالح');
    return count;
  }
  Future<AttendanceRoster> roster({required bool employees, required String date,
      String? stage, String? room}) async {
    if (!employees && (stage == null || room == null)) {
      throw const FormatException('اختر الصف والشعبة');
    }
    final result = <AttendanceRow>[];
    final seen = <int>{};
    int? record, count;
    bool? taken;
    for (var page = 1; page <= 500; page++) {
      final raw = await get(employees ? '/EmployeeDailyAttendance' :
          '/DailyAbsence/GetDailyAbsences', {
        if (employees) 'ministryEntityId': '$schoolId' else 'schoolId': '$schoolId',
        'date': date,
        if (!employees) ...{'stageId': stage!, 'classroomId': room!, 'showOnlyAbsences': 'false'},
        ...pageQuery(page),
      });
      if (raw is! Map || raw['data'] is! Map) {
        throw const FormatException('استجابة سجل الغياب غير متوقعة');
      }
      final data = raw['data'] as Map;
      final id = int.tryParse('${data['id']}');
      final flag = data[employees ? 'attendanceTaken' : 'absenceTaken'];
      final n = total(raw['meta']);
      final returnedDate = data['date'] ?? raw['date'];
      final filters = raw['meta'] is Map ? (raw['meta'] as Map)['columnFilter'] : null;
      if (id == null || id < 0 || flag is! bool ||
          (returnedDate != null && !('$returnedDate'.startsWith(date))) ||
          (filters is Map && filters['date'] != null && '${filters['date']}' != date) ||
          (record != null && (record != id || count != n || taken != flag))) {
        throw const FormatException('تغيّر سجل الغياب أثناء الجلب. أعد المحاولة.');
      }
      record = id;
      count = n;
      taken = flag;
      final items = rows(data[employees ? 'employees' : 'data']);
      for (final item in items) {
        final key = attendanceId(item[employees ? 'employeeId' : 'studentId']);
        if (!seen.add(key) || (!employees && '${item['classroomId']}' != room)) {
          throw const FormatException('قائمة غير متطابقة أو تحتوي على تكرار');
        }
        result.add(item);
      }
      if (result.length == count) return AttendanceRoster(id, flag, result);
      if (items.isEmpty || result.length > count) break;
    }
    throw const FormatException('لم تكتمل قائمة الغياب. تم منع الحفظ.');
  }
  Future<void> saveStudents(Map<String, dynamic> payload) =>
      post('/DailyAbsence/AddDailyAbsences', body: payload);
  Future<void> saveEmployees(Map<String, dynamic> payload) =>
      post('/EmployeeDailyAttendance', body: payload);
  Future<List<AttendanceRow>> leaves(bool employee, int person) async {
    final list = <AttendanceRow>[];
    final seen = <int>{};
    int? expected;
    for (var page = 1; page <= 500; page++) {
      final raw = await get(employee ? '/EmployeeLeave' : '/StudentLeave/GetLeavesByStudent', {
        if (employee) ...{'employeeId': '$person', 'ministryEntityId': '$schoolId'}
        else 'studentId': '$person',
        ...pageQuery(page),
      });
      if (raw is! Map) throw const FormatException('استجابة الإجازات غير متوقعة');
      final count = total(raw['meta']);
      if (expected != null && expected != count) break;
      expected = count;
      final items = rows(raw['data']);
      for (final item in items) {
        if ('${item[employee ? 'employeeId' : 'studentId']}' != '$person' ||
            !seen.add(attendanceId(item['id']))) {
          throw const FormatException('سجل إجازات غير متطابق');
        }
        list.add(item);
      }
      if (list.length == count) return list;
      if (items.isEmpty || list.length > count) break;
    }
    throw const FormatException('لم تكتمل قائمة الإجازات');
  }
  Future<void> saveLeave({required bool employee, required int person,
      required String from, required String to, required String reason,
      AttendanceRow? existing, PlatformFile? attachment}) async {
    if (from.compareTo(to) > 0) throw const FormatException('تاريخ النهاية قبل البداية');
    final request = http.MultipartRequest('POST',
        uri(employee ? '/EmployeeLeave' : '/StudentLeave/AddLeave'));
    request.headers.addAll(headers);
    request.fields.addAll({
      if (existing != null) 'id': '${attendanceId(existing['id'])}',
      if (employee) ...{'employeeId': '$person', 'ministryEntityId': '$schoolId'}
      else 'studentId': '$person',
      'from': from, 'to': to,
      if (reason.isNotEmpty) 'reason': reason,
      if (!employee && attachment == null && existing?['attachmentURL'] != null)
        'attachmentURL': '${existing!['attachmentURL']}',
    });
    if (attachment != null) {
      final bytes = attachment.bytes;
      final ext = (attachment.extension ?? '').toLowerCase();
      final types = {'pdf': 'application/pdf', 'jpg': 'image/jpeg',
        'jpeg': 'image/jpeg', 'png': 'image/png'};
      final mime = types[ext];
      if (bytes == null || bytes.length > 5242880 || mime == null) {
        throw const FormatException('المرفق يجب أن يكون PDF أو JPG أو PNG وبحد أقصى 5 MB');
      }
      request.files.add(http.MultipartFile.fromBytes('attachmentFile', bytes,
          filename: attachment.name, contentType: MediaType.parse(mime)));
    }
    final response = await client.send(request).timeout(const Duration(seconds: 40));
    decode(await http.Response.fromStream(response).timeout(const Duration(seconds: 40)));
  }
  Future<void> removeLeave(bool employee, int id) => post(
    employee ? '/EmployeeLeave/Remove' : '/StudentLeave/RemoveStudentLeave',
    query: {'id': '$id', if (employee) 'ministryEntityId': '$schoolId'},
  );
}
