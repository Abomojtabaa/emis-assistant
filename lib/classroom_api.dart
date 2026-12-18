import 'dart:convert';

import 'package:http/http.dart' as http;

typedef ClassroomRecord = Map<String, dynamic>;

class ClassroomApi {
  ClassroomApi(this.token, this.schoolId, this.client);
  final String token;
  final String schoolId;
  final http.Client client;

  Map<String, String> get _headers => {
    'Authorization': token.trim().toLowerCase().startsWith('bearer ')
        ? token.trim() : 'Bearer ${token.trim()}',
    'Cache-Control': 'no-cache',
    'Pragma': 'no-cache',
    'Accept': 'application/json',
    'Content-Type': 'application/json',
  };

  static List<ClassroomRecord> records(dynamic raw) {
    if (raw is Map) {
      for (final key in ['data', 'result', 'items', 'stages', 'value']) {
        if (raw[key] is List || raw[key] is Map) return records(raw[key]);
      }
    }
    if (raw is! List) throw const FormatException('تعذر قراءة قائمة EMIS');
    return raw.whereType<Map>().map((e) => ClassroomRecord.from(e)).toList();
  }

  Future<dynamic> _request(String path, {
    Map<String, String>? query,
    ClassroomRecord? body,
  }) async {
    final uri = Uri.https('emis.moedu.gov.iq', '/api/$path', query);
    final response = await (body == null
        ? client.get(uri, headers: _headers)
        : client.post(uri, headers: _headers, body: jsonEncode(body)))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('استجابة EMIS: ${response.statusCode}');
    }
    if (response.bodyBytes.isEmpty) return null;
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  Future<List<ClassroomRecord>> classrooms() async {
    final result = <ClassroomRecord>[];
    final ids = <String>{};
    const size = 100;
    for (var page = 1; page <= 200; page++) {
      final raw = await _request('classroom/getallclassrooms', query: {
        'schoolId': schoolId, 'page': '$page', 'rowsPerPage': '$size',
        'sortBy': 'id', 'sortOrder': 'desc',
      });
      final rows = records(raw);
      for (final row in rows) {
        final id = row['id']?.toString();
        if (id != null && ids.add(id)) result.add(row);
      }
      final meta = raw is Map ? raw['meta'] : null;
      final total = meta is Map ? int.tryParse('${meta['totalCount']}') : null;
      if (total != null ? result.length >= total : rows.length < size) {
        return result;
      }
      if (rows.isEmpty) break;
    }
    throw StateError('لم يكتمل تحميل جميع الشعب');
  }

  /// A null or malformed field is unknown, not an empty assignment list.
  static Map<String, String>? assignmentsFromRoom(ClassroomRecord room) {
    final raw = room['teacherAssignments'];
    if (raw is! List) return null;
    final result = <String, String>{};
    for (final row in raw) {
      if (row is! Map) return null;
      final subject = row['subjectId']?.toString().trim() ?? '';
      final employee = row['employeeId']?.toString().trim() ?? '';
      if (subject.isEmpty || employee.isEmpty ||
          result.containsKey(subject)) return null;
      result[subject] = employee;
    }
    return result;
  }

  /// The detailed GET is documented by the edit-classroom HAR.
  /// The paginated list deliberately omits teacherAssignments.
  Future<ClassroomRecord> classroom(String id) async {
    if ((int.tryParse(id) ?? 0) <= 0) throw ArgumentError('رقم الشعبة غير صالح');
    final raw = await _request('classroom/getclassroom/$id');
    if (raw is! Map || raw['id']?.toString() != id ||
        raw['schoolId']?.toString() != schoolId ||
        (raw['classRoomId'] != null && raw['classRoomId'].toString() != id)) {
      throw StateError('بيانات الشعبة غير مطابقة');
    }
    return ClassroomRecord.from(raw);
  }

  static bool sameAssignments(Map<String, String>? a, Map<String, String>? b) =>
      a != null && b != null && a.length == b.length &&
      a.entries.every((e) => b[e.key] == e.value);

  static const _editFields = [
    'id', 'name', 'stageId', 'schoolId', 'classRoomGender', 'language',
    'specialEducation', 'maxCapacity', 'academicYearId', 'supervisorId',
  ];

  /// Update only the documented metadata payload. Confirm the current
  /// record has not changed, and verify both metadata and assignments.
  Future<ClassroomRecord> update({
    required ClassroomRecord original,
    required String name, required int gender, required int language,
    required bool special, required int capacity, required String supervisor,
  }) async {
    final id = original['id'].toString();
    final before = await classroom(id);
    final assignments = assignmentsFromRoom(original);
    if (before['isDisabled'] == true || assignments == null ||
        !sameAssignments(assignments, assignmentsFromRoom(before)) ||
        _editFields.any((key) => before[key] != original[key])) {
      throw StateError('تغيرت بيانات الشعبة أو توزيعها. أعد فتح التعديل');
    }
    int number(String key) {
      final n = int.tryParse('${before[key]}');
      if (n == null || n <= 0) throw StateError('معرف غير صالح: $key');
      return n;
    }
    final supervisorId = int.tryParse(supervisor);
    if (name.trim().isEmpty || capacity <= 0 || gender <= 0 ||
        language <= 0 || supervisorId == null || supervisorId <= 0 ||
        capacity < (int.tryParse('${before['totalActiveStudents']}') ?? 0)) {
      throw ArgumentError('بيانات الشعبة غير صالحة');
    }
    final body = <String, dynamic>{
      'id': number('id'), 'name': name.trim(), 'stageId': number('stageId'),
      'schoolId': number('schoolId'), 'classRoomGender': gender,
      'language': language, 'specialEducation': special,
      'maxCapacity': capacity, 'academicYearId': number('academicYearId'),
      'supervisorId': supervisorId,
    };
    await _request('classroom/updateclassroom', body: body);
    var after = await classroom(id);
    if (_editFields.any((key) => after[key] != body[key])) {
      throw StateError('لم يؤكد الخادم حفظ جميع بيانات الشعبة');
    }
    final afterAssignments = assignmentsFromRoom(after);
    // The official flow submits assignments separately after updating.
    // Restore the exact previous list only if the update cleared it.
    // Never replace a different nonempty distribution.
    if (afterAssignments != null && afterAssignments.isEmpty && assignments.isNotEmpty) {
      await assign(id, assignments);
      after = await classroom(id);
    }
    if (!sameAssignments(assignments, assignmentsFromRoom(after)) ||
        _editFields.any((key) => after[key] != body[key])) {
      throw StateError('تعذر تأكيد بقاء التوزيع السابق؛ راجع الشعبة قبل إعادة الحفظ');
    }
    return after;
  }

  Future<ClassroomRecord> options() async =>
      ClassroomRecord.from(await _request('classroom/getallclassroomsoptions') as Map);

  Future<List<ClassroomRecord>> teachers() async => records(
      await _request('classroom/getteachersbyschool/$schoolId'))
      .where((e) => e['isDisabled'] != true && e['isTeacher'] != false).toList();

  Future<List<ClassroomRecord>> stages() async => records(await _request(
      'selectoption/getschoolstages/$schoolId'));

  Future<List<ClassroomRecord>> subjects(String stage) async => records(
      await _request('classroom/getsubjectsbystage/$stage', query: {'schoolId': schoolId}));

  Future<List<ClassroomRecord>> roomOptions(String stage) async => records(
      await _request('selectoption/getClassRooms', query: {
        'schoolId': schoolId, 'stageId': stage,
      }));

  Future<String> add({
    required String name, required String stage, required int gender,
    required int language, required bool special, required int capacity,
    required String supervisor,
  }) async {
    final raw = await _request('classroom/addclassroom', body: {
      'name': name.trim(), 'stageId': int.parse(stage),
      'schoolId': int.parse(schoolId), 'classRoomGender': gender,
      'language': language, 'specialEducation': special,
      'maxCapacity': capacity, 'supervisorId': int.parse(supervisor),
    });
    final id = raw is Map ? raw['id']?.toString() : null;
    if (id == null || int.tryParse(id) == null) {
      throw StateError('لم يرجع EMIS رقم الشعبة؛ حدّث القائمة قبل إعادة المحاولة');
    }
    return id;
  }

  Future<void> assign(String room, Map<String, String> assignments) async {
    if (assignments.isEmpty) throw ArgumentError('لا توجد تعيينات');
    await _request('classroom/assignteachers', body: {
      'classRoomId': int.parse(room),
      'teacherAssignments': [
        for (final entry in assignments.entries)
          {'subjectId': int.parse(entry.key), 'employeeId': int.parse(entry.value)},
      ],
    });
  }
}
