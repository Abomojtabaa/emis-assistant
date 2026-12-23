import 'dart:async';
import 'dart:convert';
import 'dart:io' show gzip;

import 'emis_http.dart' as http;

typedef ClassroomRecord = Map<String, dynamic>;

enum ClassroomDataset { rooms, teachers, stages, options }

/// A failed refresh does not erase a previously successful in-memory snapshot.
/// A stale snapshot is safe for viewing, but not for enabling dependent writes.
class ClassroomLoadState {
  final Set<ClassroomDataset> _loaded = {};
  final Map<ClassroomDataset, String> _errors = {};
  Map<ClassroomDataset, String> get errors => Map.unmodifiable(_errors);
  bool hasData(ClassroomDataset part) => _loaded.contains(part);
  bool ready(ClassroomDataset part) => hasData(part) && !_errors.containsKey(part);
  bool readyFor(Iterable<ClassroomDataset> parts) => parts.every(ready);
  List<ClassroomDataset> targets({bool failedOnly = false}) =>
      ClassroomDataset.values.where((part) => !failedOnly || !ready(part)).toList();
  void succeed(ClassroomDataset part) {
    _loaded.add(part);
    _errors.remove(part);
  }
  void fail(ClassroomDataset part, String diagnostic) {
    _errors[part] = diagnostic;
  }
}

/// Deliberately excludes server bodies, credentials, query parameters and IDs.
class ClassroomRequestFailure extends StateError {
  ClassroomRequestFailure(this.endpoint, this.reason, this.elapsedMs,
      {this.statusCode, this.invalidResponse = false}) : super(reason);
  final String endpoint, reason;
  final int elapsedMs;
  final int? statusCode;
  final bool invalidResponse;
  String get diagnostic =>
      '$endpoint: $reason${statusCode == null ? '' : ' (HTTP $statusCode)'} — $elapsedMs ms';
}

String classroomLoadDiagnostic(Object error, int elapsedMs) {
  if (error is ClassroomRequestFailure) return error.diagnostic;
  if (error is FormatException) return 'صيغة البيانات غير متوقعة — $elapsedMs ms';
  if (error is TimeoutException) return 'انتهت مهلة الاتصال — $elapsedMs ms';
  if (error is http.ClientException) return 'تعذر الاتصال بالخادم — $elapsedMs ms';
  if (error is StateError) return 'تعذر التحقق من اكتمال البيانات — $elapsedMs ms';
  return 'خطأ غير متوقع — $elapsedMs ms';
}

class ClassroomApi {
  ClassroomApi(this.token, this.schoolId, this.client);
  final String token;
  final String schoolId;
  final http.Client client;
  String? teacherRosterNotice;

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
      for (final key in ['data', 'result', 'items', 'stages', 'value', 'rows', 'records']) {
        if (raw[key] is List || raw[key] is Map) return records(raw[key]);
      }
    }
    if (raw is! List || raw.any((row) => row is! Map)) {
      throw const FormatException('تعذر قراءة قائمة EMIS');
    }
    return raw.cast<Map>().map((e) => ClassroomRecord.from(e)).toList();
  }

  /// Decode only actual JSON. Dart's IO client can already decompress gzip;
  /// check the byte signature rather than decompressing a response twice
  /// just because its original Content-Encoding header is still present.
  static dynamic decodeJsonBytes(List<int> bytes) {
    if (bytes.isEmpty) throw const FormatException('empty');
    var payload = bytes;
    if (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
      try {
        payload = gzip.decode(bytes);
      } catch (_) {
        throw const FormatException('gzip');
      }
    }
    String text;
    try {
      text = utf8.decode(payload).trim();
    } on FormatException {
      throw const FormatException('utf8');
    }
    if (text.startsWith('\uFEFF')) text = text.substring(1).trimLeft();
    if (text.isEmpty) throw const FormatException('empty');
    if (text.startsWith('<')) throw const FormatException('html');
    try {
      var decoded = jsonDecode(text);
      // Some gateways wrap a JSON document in a JSON string.
      if (decoded is String) decoded = jsonDecode(decoded);
      return decoded;
    } on FormatException {
      throw const FormatException('json');
    }
  }

  static String _formatReason(FormatException error, http.Response? response) {
    final encoding = response?.headers['content-encoding']?.trim().toLowerCase();
    final safeEncoding = const {'gzip', 'br', 'deflate', 'zstd', 'identity'}
        .contains(encoding) ? encoding! : encoding == null || encoding.isEmpty
            ? 'unspecified' : 'other';
    final mime = response?.headers['content-type']?.split(';').first.trim().toLowerCase();
    final safeMime = const {'application/json', 'text/plain', 'text/html',
      'application/octet-stream'}.contains(mime) ? mime! : mime == null || mime.isEmpty
        ? 'unspecified' : 'other';
    final type = switch (error.message) {
      'empty' => 'استجابة فارغة',
      'utf8' => 'تعذر فك ترميز UTF-8',
      'gzip' => 'تعذر فك ضغط gzip',
      'html' => 'استجابة HTML بدلاً من JSON',
      'json' => 'JSON غير صالح',
      _ => 'بنية JSON غير مطابقة',
    };
    // Only allowlisted metadata, never server content, URLs, or identifiers.
    return '$type [encoding=$safeEncoding; type=$safeMime; bytes=${response?.bodyBytes.length ?? 0}]';
  }

  Future<dynamic> _request(String path, {
    Map<String, String>? query,
    ClassroomRecord? body,
    Map<String, String> extraHeaders = const {},
    dynamic Function(dynamic)? validate,
  }) async {
    final uri = Uri.https('emis.moedu.gov.iq', '/api/$path', query);
    // The session transport owns the per-attempt timeout, including safe
    // read retries and token renewal. Never race it with an outer timeout.
    final watch = Stopwatch()..start();
    final endpoint = path.split('/').take(2).join('/');
    int? status;
    http.Response? received;
    try {
      final headers = {..._headers, ...extraHeaders};
      final response = await (body == null
          ? client.get(uri, headers: headers)
          : client.post(uri, headers: headers, body: jsonEncode(body)));
      received = response;
      status = response.statusCode;
      if (status < 200 || status >= 300) {
        final reason = status == 401 ? 'تعذر التحقق من الجلسة'
            : status == 403 ? 'رفض الخادم الوصول'
            : 'استجابة غير ناجحة من الخادم';
        throw ClassroomRequestFailure(endpoint, reason, watch.elapsedMilliseconds,
            statusCode: status);
      }
      if (response.bodyBytes.isEmpty && body != null) return null;
      final decoded = decodeJsonBytes(response.bodyBytes);
      return validate == null ? decoded : validate(decoded);
    } on ClassroomRequestFailure {
      rethrow;
    } on TimeoutException {
      throw ClassroomRequestFailure(endpoint, 'انتهت مهلة الاتصال',
          watch.elapsedMilliseconds, statusCode: status);
    } on http.ClientException {
      throw ClassroomRequestFailure(endpoint, 'تعذر الاتصال بالخادم',
          watch.elapsedMilliseconds, statusCode: status);
    } on FormatException catch (error) {
      throw ClassroomRequestFailure(endpoint, _formatReason(error, received),
          watch.elapsedMilliseconds, statusCode: status, invalidResponse: true);
    } on StateError {
      throw ClassroomRequestFailure(endpoint, 'تعذر استخدام جلسة الاتصال الحالية',
          watch.elapsedMilliseconds, statusCode: status);
    }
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
      final previousCount = result.length;
      for (final row in rows) {
        final id = row['id']?.toString().trim() ?? '';
        if (id.isEmpty) throw const FormatException('Missing classroom ID');
        if (ids.add(id)) result.add(row);
      }
      final meta = raw is Map ? raw['meta'] : null;
      final total = meta is Map ? int.tryParse('${meta['totalCount']}') : null;
      if (total != null && total < 0) {
        throw const FormatException('Invalid classroom total');
      }
      if (rows.isNotEmpty && result.length == previousCount) {
        throw StateError('تكررت صفحة الشعب دون بيانات جديدة');
      }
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

  static ClassroomRecord parseOptions(dynamic raw) {
    // Accept direct or commonly wrapped catalogs, but never invent enum IDs.
    if (raw is Map) {
      final normalized = <String, dynamic>{
        for (final entry in raw.entries) entry.key.toString().toLowerCase(): entry.value,
      };
      bool valid(dynamic list) => list is List && list.isNotEmpty &&
          list.every((value) => value is String && value.trim().isNotEmpty);
      if (valid(normalized['classroomgender']) && valid(normalized['language'])) {
        return normalized;
      }
      for (final key in ['data', 'result', 'value']) {
        if (normalized[key] is Map) return parseOptions(normalized[key]);
      }
    }
    throw const FormatException('Invalid classroom options');
  }

  Future<ClassroomRecord> options() async =>
      parseOptions(await _request('classroom/getallclassroomsoptions'));

  /// Both classroom HAR captures return an array of teacher records with
  /// numeric id, name components and explicit isTeacher/isDisabled flags.
  /// This remains the preferred source of classroom eligibility.
  static List<ClassroomRecord> parseTeachers(dynamic raw) {
    if (raw is Map && (raw['success'] == false || raw['isSuccess'] == false)) {
      throw const FormatException('teacher schema');
    }
    final rows = records(raw);
    final seen = <String>{};
    final result = <ClassroomRecord>[];
    for (final row in rows) {
      final id = row['id']?.toString() ?? '';
      if ((int.tryParse(id) ?? 0) <= 0 ||
          row['name'] is! String || (row['name'] as String).trim().isEmpty ||
          row['isTeacher'] is! bool || row['isDisabled'] is! bool ||
          !seen.add(id)) {
        throw const FormatException('teacher schema');
      }
      if (row['isTeacher'] == true && row['isDisabled'] == false) result.add(row);
    }
    return result;
  }

  /// The management roster is independently scoped to this school and
  /// isTeacher=true. Prefer explicit disable flags; where the roster does
  /// not expose them, only the recognized Active employment status is
  /// accepted. An unrecognized status is not silently treated as active.
  static bool? rosterTeacherEligibility(ClassroomRecord row) {
    if (row['isTeacher'] == false || row['isDisabled'] == true ||
        row['isActive'] == false) return false;
    if (row['isDisabled'] == false || row['isActive'] == true) return true;
    final status = (row['currentEmploymentStatus'] ?? '').toString().trim();
    if (status == 'مستمر' || status.toLowerCase() == 'active') return true;
    if (status.isNotEmpty) return false;
    return null;
  }

  static ClassroomRecord? normalizeRosterTeacher(ClassroomRecord row) {
    final id = int.tryParse(row['id']?.toString() ?? '');
    final fullName = (row['employeeFullName'] ?? row['fullName'] ?? '').toString().trim();
    final name = (row['name'] ?? '').toString().trim();
    final combined = ['name', 'fatherName', 'grandFatherName']
        .map((key) => (row[key] ?? '').toString().trim())
        .where((part) => part.isNotEmpty).join(' ');
    final label = fullName.isNotEmpty ? fullName : combined;
    if (id == null || id <= 0 || label.isEmpty) return null;
    return <String, dynamic>{
      'id': id, 'name': name.isNotEmpty ? name : label,
      'employeeFullName': label,
      'isTeacher': true, 'isDisabled': false,
    };
  }

  Future<List<ClassroomRecord>> _teachersFromSchoolRoster() async {
    final seen = <String>{};
    final result = <ClassroomRecord>[];
    var excluded = 0, unknown = 0;
    const size = 1000;
    final watch = Stopwatch()..start();
    for (var page = 1; page <= 200; page++) {
      // Same route and parameters as TeachersListScreen / dashboard.
      final raw = await _request('employee/getemployeesbyentities', query: {
        'page': '$page', 'rowsPerPage': '$size',
        'sortBy': 'id', 'sortOrder': 'desc',
        'entityId': schoolId, 'isTeacher': 'true',
      }, validate: (raw) {
        if (raw is Map && (raw['success'] == false || raw['isSuccess'] == false)) {
          throw const FormatException('roster schema');
        }
        records(raw);
        return raw;
      });
      final rows = records(raw);
      for (final row in rows) {
        final id = row['id']?.toString() ?? '';
        if ((int.tryParse(id) ?? 0) <= 0 || !seen.add(id)) {
          throw ClassroomRequestFailure('employee/getemployeesbyentities',
              'بيانات أو صفحات معلمين مكررة أو غير صالحة', watch.elapsedMilliseconds);
        }
        final eligibility = rosterTeacherEligibility(row);
        if (eligibility == false) { excluded++; continue; }
        final teacher = normalizeRosterTeacher(row);
        if (eligibility == null || teacher == null) {
          unknown++;
          continue;
        }
        result.add(teacher);
      }
      final meta = raw is Map ? raw['meta'] : null;
      final totalRaw = meta is Map ? meta['totalCount'] : null;
      final total = totalRaw == null ? null : int.tryParse('$totalRaw');
      if (totalRaw != null && (total == null || total < 0 || seen.length > total)) {
        throw ClassroomRequestFailure('employee/getemployeesbyentities',
            'عدد سجلات المعلمين غير متطابق', watch.elapsedMilliseconds);
      }
      if (total != null ? seen.length == total : rows.length < size) {
        if (unknown > 0 && result.isEmpty) {
          throw ClassroomRequestFailure('employee/getemployeesbyentities',
              'تعذر تأكيد أهلية المعلمين من قائمة المدرسة', watch.elapsedMilliseconds);
        }
        teacherRosterNotice = 'تم تحميل ${result.length} معلماً من قائمة معلمي المدرسة البديلة.'
            '${excluded > 0 ? ' استُبعد $excluded لعدم تحقق شرط النشاط.' : ''}'
            '${unknown > 0 ? ' لم تُدرج $unknown سجلات لتعذر التحقق من حالتها أو اسمها.' : ''}';
        return result;
      }
      if (rows.isEmpty) break;
    }
    throw ClassroomRequestFailure('employee/getemployeesbyentities',
        'لم يكتمل تحميل قائمة معلمي المدرسة', watch.elapsedMilliseconds);
  }

  Future<List<ClassroomRecord>> teachers() async {
    teacherRosterNotice = null;
    final path = 'classroom/getteachersbyschool/$schoolId';
    final browserHeaders = <String, String>{
      'Accept': 'application/json, text/plain, */*',
      'Referer': Uri.https('emis.moedu.gov.iq',
          '/centers/schools/$schoolId/classrooms').toString(),
      'User-Agent': 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
    };
    // Chrome advertises Brotli and Zstd in the HAR. The native Dart HTTP
    // client does not necessarily decode those encodings. Ask for identity
    // explicitly; retry once with gzip only if a successful HTTP response
    // cannot be decoded or validated. Never retry a denied request here.
    try {
      return await _request(path, extraHeaders: {
        ...browserHeaders, 'Accept-Encoding': 'identity',
      }, validate: parseTeachers) as List<ClassroomRecord>;
    } on ClassroomRequestFailure catch (error) {
      if (!error.invalidResponse || error.statusCode != 200) rethrow;
      // An actual HTML document is not a compressed JSON decoding error.
      // Switch to the supported school roster directly, not another
      // compression setting. Never use the alternative after a 401/403.
      if (error.reason.startsWith('استجابة HTML')) {
        return _teachersFromSchoolRoster();
      }
      try {
        return await _request(path, extraHeaders: {
          ...browserHeaders, 'Accept-Encoding': 'gzip',
        }, validate: parseTeachers) as List<ClassroomRecord>;
      } on ClassroomRequestFailure catch (second) {
        if (!second.invalidResponse || second.statusCode != 200) rethrow;
        return _teachersFromSchoolRoster();
      }
    }
  }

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
