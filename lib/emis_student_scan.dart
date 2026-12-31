import 'dart:async';
import 'dart:convert';
import 'emis_http.dart' as http;
import 'emis_options.dart';
import 'emis_api_client.dart';
import 'emis_data_engine.dart';
import 'emis_batch_control.dart';
import 'emis_roster_requests.dart';

String studentAuditPhoneReason(Object? value) {
  const arabic = '٠١٢٣٤٥٦٧٨٩', eastern = '۰۱۲۳۴۵۶۷۸۹';
  final digits = (value?.toString() ?? '').replaceAllMapped(
    RegExp(r'[٠-٩۰-۹]'), (m) {
      final ch = m.group(0)!;
      final i = arabic.indexOf(ch);
      return (i >= 0 ? i : eastern.indexOf(ch)).toString();
    }).replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isEmpty) return 'لا يوجد رقم هاتف';
  final wrongLength = digits.length != 11;
  final wrongPrefix = !digits.startsWith('078') && !digits.startsWith('077');
  if (wrongLength && wrongPrefix) return 'عدد الأرقام غير 11 والبادئة غير 077 أو 078';
  if (wrongLength) return 'عدد الأرقام ليس 11';
  if (wrongPrefix) return 'البادئة ليست 077 أو 078';
  return '';
}

bool missingStudentClosestLocation(Map<String, dynamic> student) {
  final address = student['address'] ?? student['Address'];
  if (address is! Map) return true;
  final value = (address['closestLocation'] ?? address['ClosestLocation'])
      ?.toString().trim() ?? '';
  return value.isEmpty || value == '0' || value == '٠';
}

bool missingStudentSurname(dynamic value) {
  final text = value?.toString().trim().toLowerCase() ?? '';
  return text.isEmpty || const {'null', '-', '0'}.contains(text);
}

bool missingStudentIssuingCountry(Map<String, dynamic> student) {
  final doc = student['identification'] ?? student['Identification'];
  if (doc is! Map) return true;
  final value = (doc['issuingCountry'] ?? doc['IssuingCountry'])?.toString().trim().toLowerCase() ?? '';
  return value.isEmpty || const {'null', '-', '0'}.contains(value);
}

bool compatibleStudentIssuingCountry(Map<String, dynamic> student, String country) {
  final doc = student['identification'] ?? student['Identification'];
  if (doc is! Map || country.trim().isEmpty) return false;
  final type = (doc['idType'] ?? doc['IdType'])?.toString();
  return country == 'العراق' ? const {'3', '12', '16', '22'}.contains(type) : type == '16';
}

String studentGeoId(Map<String, dynamic> student) {
  final address = student['address'] ?? student['Address'];
  if (address is! Map) return '';
  return (address['countryStructureId'] ?? address['CountryStructureId'] ?? '').toString().trim();
}

String geoOptionId(dynamic node) => node is Map
    ? (node['value'] ?? node['id'] ?? node['code'] ?? '').toString().trim() : '';
String geoOptionLabel(dynamic node) => node is Map
    ? (node['displayName'] ?? node['label'] ?? node['name'] ?? node['text'] ?? geoOptionId(node)).toString().trim() : '';

/// A picker key, not an ID sent to the server. A country or governorate may
/// have a nonnumeric grouping value; two labels can also share such a value.
String geoOptionKey(dynamic node) => jsonEncode([
  geoOptionId(node), EmisOptions.norm(geoOptionLabel(node)),
]);

List<dynamic> geoChildren(dynamic node) {
  if (node is! Map) return [];
  for (final key in ['children', 'items', 'subItems', 'childs']) {
    final children = node[key];
    if (children is List && children.isNotEmpty) return children;
  }
  return [];
}

bool validStudentGeoTarget(List<dynamic> path) =>
    path.length >= 3 && path.length <= 4 &&
    (int.tryParse(geoOptionId(path.last)) ?? 0) > 0;

/// Keep the valid prefix when a stored default at a deeper level is missing.
/// Never select a similarly named place under a different ancestor.
List<dynamic> resolveStudentGeoPrefix(List<dynamic> tree, List<String> defaults) {
  var options = tree;
  final path = <dynamic>[];
  for (var i = 0; i < defaults.length && i < 4; i++) {
    final wanted = EmisOptions.norm(defaults[i]);
    if (wanted.isEmpty) break;
    final labels = options.where((node) {
      final label = EmisOptions.norm(geoOptionLabel(node));
      return label == wanted ||
          (i == 0 && ((wanted == 'العراق' && label == 'iraq') ||
                      (wanted == 'iraq' && label == 'العراق')));
    }).toList();
    final matches = labels.isNotEmpty ? labels : options.where(
        (node) => EmisOptions.norm(geoOptionId(node)) == wanted).toList();
    final unique = {for (final node in matches) geoOptionKey(node): node};
    if (unique.length != 1) break;
    path.add(unique.values.single);
    options = geoChildren(path.last);
  }
  return path;
}

/// Resolve only complete configured addresses; an invalid configured town
/// is not silently cleared.
List<dynamic> resolveDefaultStudentGeo(List<dynamic> tree, List<String> defaults) {
  final path = resolveStudentGeoPrefix(tree, defaults);
  if (!validStudentGeoTarget(path)) return [];
  if (defaults.length > 3 && defaults[3].trim().isNotEmpty && path.length != 4) {
    return [];
  }
  return path;
}

List<dynamic> findStudentGeoPath(List<dynamic> tree, String id) {
  if ((int.tryParse(id) ?? 0) <= 0) return [];
  final matches = <List<dynamic>>[];
  void visit(List<dynamic> options, List<dynamic> prefix) {
    if (prefix.length >= 4) return;
    for (final node in options) {
      final path = [...prefix, node];
      // Only district/town IDs are saved by the existing student form.
      if (path.length >= 3 && geoOptionId(node) == id) matches.add(path);
      visit(geoChildren(node), path);
    }
  }
  visit(tree, []);
  return matches.length == 1 ? matches.single : [];
}

/// A geographic address is stored as one leaf ID. Build a valid path using
/// the selected target levels and the student's exact unselected level IDs.
/// Null means the requested combination cannot be saved without changing
/// an unselected level (or the existing path is unknown).
List<dynamic>? planStudentGeoUpdate(
  List<dynamic> tree,
  String currentId,
  List<dynamic> target,
  Set<int> selectedLevels,
) {
  if (!validStudentGeoTarget(target) ||
      selectedLevels.isEmpty ||
      selectedLevels.any((level) => level < 0 || level > 3)) {
    return null;
  }
  final current = findStudentGeoPath(tree, currentId);
  if (selectedLevels.length != 4 &&
      (current.length < 3 || current.length > 4)) {
    return null;
  }
  String keyAt(List<dynamic> path, int level) =>
      level < path.length ? geoOptionKey(path[level]) : '';
  final result = <dynamic>[];
  var options = tree;
  for (var level = 0; level < 4; level++) {
    final wanted = keyAt(
      selectedLevels.contains(level) ? target : current, level,
    );
    if (wanted.isEmpty) {
      // Town is the only optional level.
      return level == 3 && validStudentGeoTarget(result) ? result : null;
    }
    final matches = options.where((node) => geoOptionKey(node) == wanted).toList();
    if (matches.length != 1) return null;
    result.add(matches.single);
    options = geoChildren(matches.single);
  }
  return validStudentGeoTarget(result) ? result : null;
}

/// Compare just the chosen fields. Unknown addresses need review rather
/// than being treated as already matching.
bool studentGeoFieldsDiffer(
  List<dynamic> tree,
  String currentId,
  List<dynamic> target,
  Set<int> selectedLevels,
) {
  if (selectedLevels.isEmpty) return false;
  final current = findStudentGeoPath(tree, currentId);
  if (current.length < 3 || current.length > 4) return true;
  String keyAt(List<dynamic> path, int level) =>
      level < path.length ? geoOptionKey(path[level]) : '';
  return selectedLevels.any(
    (level) => keyAt(current, level) != keyAt(target, level),
  );
}

/// Academic scope is identified by server IDs, never by repeated room names.
/// Null stage means the whole school; null room means every room in the stage.
/// Null means that the server did not provide an interpretable value.
bool? studentSocialWelfare(Map<dynamic, dynamic> student) {
  final raw = student['isCoveredBySocialWelfare'] ?? student['IsCoveredBySocialWelfare'];
  if (raw is bool) return raw;
  final value = raw?.toString().trim().toLowerCase();
  if (const ['true', '1', 'yes', 'نعم'].contains(value)) return true;
  if (const ['false', '0', 'no', 'لا'].contains(value)) return false;
  return null;
}

class StudentScanScope {
  const StudentScanScope({this.stageId, this.roomId,
    this.stageLabels = const {}, this.roomLabels = const {}})
      : assert(stageId != null || roomId == null);

  factory StudentScanScope.fromCatalogs({
    required String stageId, required String roomId,
    required List<Map<String, dynamic>> stages,
    required List<Map<String, dynamic>> rooms,
  }) => StudentScanScope(
    stageId: stageId.isEmpty ? null : stageId,
    roomId: stageId.isEmpty || roomId.isEmpty ? null : roomId,
    stageLabels: uniqueCatalogLabels(stages),
    roomLabels: uniqueCatalogLabels(rooms),
  );

  final String? stageId, roomId;
  final Map<String, String> stageLabels, roomLabels;

  static String _labelKey(Object? value) => EmisOptions.norm(value);

  static Map<String, String> uniqueCatalogLabels(List<Map<String, dynamic>> options) {
    final ids = <String, Set<String>>{};
    for (final option in options) {
      final name = _labelKey(geoOptionLabel(option));
      final id = geoOptionId(option);
      if (name.isNotEmpty && (int.tryParse(id) ?? 0) > 0) {
        (ids[name] ??= <String>{}).add(id);
      }
    }
    return {for (final entry in ids.entries) if (entry.value.length == 1) entry.key: entry.value.single};
  }

  static String? _catalogId(Map<dynamic, dynamic> row,
      List<String> keys, Map<String, String> labels) {
    final matches=<String>{};
    for (final key in keys) {
      final value=row[key];
      final label=value is Map?geoOptionLabel(value):value;
      final wanted=_labelKey(label);
      for(final entry in labels.entries){
        if(wanted.isNotEmpty&&_labelKey(entry.key)==wanted)matches.add(entry.value);
      }
    }
    return matches.length==1?matches.single:null;
  }

  static String? _id(Map<dynamic, dynamic> record, List<String> keys) {
    for (final key in keys) {
      final value = record[key]?.toString().trim() ?? '';
      if ((int.tryParse(value) ?? 0) > 0) return value;
    }
    return null;
  }

  static const _stageKeys = ['stageId', 'studentStageId'];
  static const _roomKeys = ['classRoomId', 'classroomId'];

  static const _stageLabelKeys=['studentStage','stageName','stage'];
  String? summaryStage(Map<dynamic,dynamic> row) {
    final possible=<String>{};
    for(final key in _stageKeys){
      final id=_id(row,[key]);if(id!=null)possible.add(id);
    }
    for(final key in _stageLabelKeys){
      final value=row[key];
      if(value is Map){
        final id=geoOptionId(value);
        if((int.tryParse(id)??0)>0)possible.add(id);
      }
      final label=value is Map?geoOptionLabel(value):value;
      for(final entry in stageLabels.entries){
        if(_labelKey(label).isNotEmpty&&_labelKey(entry.key)==_labelKey(label))possible.add(entry.value);
      }
    }
    return possible.length==1?possible.single:null;
  }

  /// A small fingerprint of placement fields, not the student's personal data.
  static String placementSignature(Map<dynamic,dynamic> row)=>jsonEncode([
    for(final key in [..._stageKeys,..._stageLabelKeys]) [
      key,row[key] is Map? [geoOptionId(row[key]),_labelKey(geoOptionLabel(row[key]))]:_labelKey(row[key]),
    ],
  ]);

  /// Resolve names from unique official labels before fetching details.
  /// Unknown/ambiguous rows still require authoritative details.
  bool mayIncludeSummary(Map<dynamic, dynamic> row) {
    if (stageId == null) return true;
    final stage = summaryStage(row);
    if (stage != null && stage != stageId) return false;
    final room = _id(row, _roomKeys);
    if (roomId == null) return true;
    final resolvedRoom = room ?? (stage == null ? null :
        _catalogId(row, const ['classRoomName', 'classRoom', 'classroom'], roomLabels));
    return resolvedRoom == null || resolvedRoom == roomId;
  }

  /// Detailed records are authoritative. Null means membership cannot be
  /// verified. An explicit unassigned classroom is outside a room filter.
  bool? includesDetail(Map<dynamic, dynamic> row) {
    if (stageId == null) return roomId == null;
    final stage = _id(row, _stageKeys);
    if (stage == null) return null;
    if (stage != stageId) return false;
    if (roomId == null) return true;
    final room = _id(row, _roomKeys);
    if (room != null) return room == roomId;
    if (_roomKeys.any((key) => row.containsKey(key) &&
        (row[key] == null || row[key].toString().trim() == '0'))) return false;
    return null;
  }
}

class StudentScanReport {
  const StudentScanReport({required this.total, required this.loaded,
    required this.recovered, required this.failed, required this.inScope,
    this.schoolTotal=0,this.excludedBySummary=0,this.excludedByRecentStage=0});
  final int total, loaded, recovered, failed, inScope;
  final int schoolTotal,excludedBySummary,excludedByRecentStage;
  int get outsideScope=>loaded-inScope;
  String get summary => 'تم التحقق من $loaded/$total سجل، المستدركة: $recovered، '
      'المتعذر فحصها: $failed، داخل النطاق: $inScope.';
  String get rosterSummary=>'قائمة المدرسة: $schoolTotal | تفاصيل مقروءة: $loaded | داخل النطاق: $inScope'
      ' | خارج النطاق بعد القراءة: $outsideScope | استبعاد من القائمة: $excludedBySummary'
      ' | استبعاد من تحقق حديث: $excludedByRecentStage';
}

class _ScanHttpException implements Exception {
  const _ScanHttpException(this.status);
  final int status;
  bool get retryable => const {408, 429, 500, 502, 503, 504}.contains(status);
  @override
  String toString() => status == 401 || status == 403
      ? 'انتهت الجلسة أو لا توجد صلاحية للقراءة (HTTP $status)'
      : 'HTTP $status';
}

/// Only publishes a complete scan. Every requested student is fetched once
/// successfully, or the whole operation is reported as incomplete.
class EmisStudentScan {
  final String schoolId;
  final Map<String, String> headers;
  final http.Client? client;
  final EmisApiClient _transport = EmisApiClient.shared;
  late final EmisDataEngine _data = client == null ? _transport.data : EmisDataEngine();
  int get revision => _data.revision;
  bool isCurrentRoster(int? generation) => generation == revision &&
      _data.pendingWrites == 0 &&
      (client != null || identical(_transport, EmisApiClient.shared));

  /// Share only complete school summaries with the subsequent scoped scan.
  Future<List<Map<String, dynamic>>> rosterForScan({
    required bool Function() cancelled, bool fresh = false,
  }) async {
    if (client != null) {
      return (await _loadRoster(cancelled: cancelled, reuseRoster: !fresh)).values.toList();
    }
    final generation = revision;
    final cached = fresh ? null : _data.studentSnapshot(schoolId, headers);
    if (cancelled()) throw StateError('تم إلغاء الفحص');
    if (cached != null) return cached.values.toList();
    final rows = await EmisRosterRequests.readAll(
      schoolId: schoolId, headers: headers, cancelled: cancelled, fresh: fresh,
    );
    if (cancelled() || generation != revision || !identical(_transport, EmisApiClient.shared)) {
      throw StateError('تغيّرت بيانات المدرسة. أعد الفحص.');
    }
    _data.storeStudentSnapshot(schoolId, headers, {
      for (final row in rows) row['id'].toString(): row,
    }, generation);
    return rows;
  }

  void clearRosterCache() => _data.invalidate();
  EmisStudentScan({required this.schoolId, required String token, this.client})
      : headers = {
          'Authorization': token.toLowerCase().startsWith('bearer ') ? token : 'Bearer $token',
          'Accept': 'application/json, text/plain, */*',
          'Content-Type': 'application/json',
          'Cache-Control': 'no-cache, no-store',
          'Pragma': 'no-cache',
        };

  static bool _retryable(Object error) =>
      error is TimeoutException || error is http.ClientException ||
      error is FormatException ||
      (error is _ScanHttpException && error.retryable);

  Future<T> _retry<T>(Future<T> Function() action,
      {bool Function()? cancelled}) async {
    for (var attempt = 0; attempt < 4; attempt++) {
      if (cancelled?.call() ?? false) throw StateError('تم إلغاء الفحص');
      try {
        return await action();
      } catch (error) {
        if (attempt == 3 || !_retryable(error) || (cancelled?.call() ?? false)) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 350 * (attempt + 1)));
      }
    }
    throw StateError('تعذر تحميل البيانات');
  }

  Future<http.Response> _read(Uri uri) => client == null
      ? _transport.get(uri, headers, maxRetries: 0, timeout: const Duration(seconds: 20))
      : client!.get(uri, headers: headers).timeout(const Duration(seconds: 20));

  /// Write the original, freshly read record once; the verification may
  /// repeat reads, never the mutation. No other fields receive defaults.
  Future<void> _saveVerifiedStudent(String id, Map<String,dynamic> student,
      bool Function(Map<String,dynamic>) verify) async {
    final uri = Uri.https('emis.moedu.gov.iq', '/api/student/updatestudent');
    final body = jsonEncode(student);
    final response = await (client == null
        ? _transport.post(uri, headers, body, timeout: const Duration(seconds: 25))
        : client!.post(uri, headers: headers, body: body).timeout(const Duration(seconds: 25)));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _ScanHttpException(response.statusCode);
    }
    clearRosterCache();
    await _retry(() async {
      if (!verify(await fetchStudent(id))) {
        throw const FormatException('لم يؤكد الخادم حفظ التعديل المطلوب');
      }
    });
  }

  void _checkSchool(Map<String,dynamic> student) {
    if (student['schoolId'] != null && student['schoolId'].toString() != schoolId) {
      throw StateError('السجل خارج نطاق المدرسة الحالية');
    }
  }

  /// Distribution and stage promotion share this operation. The source
  /// stage is verified again immediately before the one-time write.
  Future<void> updateAcademicPlacement({
    required String id, required String originalStageId,
    required String targetStageId, String? targetRoomId,
    bool Function()? cancelled,
  }) async {
    final stage = int.tryParse(targetStageId);
    final room = targetRoomId == null ? null : int.tryParse(targetRoomId);
    if ((stage ?? 0) <= 0 || (int.tryParse(originalStageId) ?? 0) <= 0 ||
        (targetRoomId != null && (room ?? 0) <= 0)) {
      throw ArgumentError('Invalid academic placement');
    }
    final student = await fetchStudent(id, cancelled: cancelled);
    _checkSchool(student);
    if (StudentScanScope(stageId: originalStageId).includesDetail(student) != true) {
      throw StateError('تغير صف الطالب. أعد تحميل القائمة.');
    }
    if (cancelled?.call() ?? false) throw StateError('تم إلغاء العملية');
    student['stageId'] = stage;
    student['classRoomId'] = room;
    if (student.containsKey('studentStageId')) student['studentStageId'] = stage;
    if (student.containsKey('classroomId')) student['classroomId'] = room;
    await _saveVerifiedStudent(id, student, (saved) {
      _checkSchool(saved);
      if (StudentScanScope(stageId: targetStageId).includesDetail(saved) != true) return false;
      if (targetRoomId != null) {
        return StudentScanScope(stageId: targetStageId, roomId: targetRoomId).includesDetail(saved) == true;
      }
      return StudentScanScope._roomKeys.any((key) => saved.containsKey(key)) &&
          StudentScanScope._roomKeys.every((key) => !saved.containsKey(key) ||
            saved[key] == null || saved[key].toString().trim() == '0');
    });
  }

  /// Remove the AA prefix only when the exact original identity is still
  /// present; keep the full address and every unrelated field unchanged.
  Future<void> updateAaIdentity({
    required String id, required String original, required String replacement,
    bool Function()? cancelled,
  }) async {
    final wanted = original.trim().replaceFirst(RegExp(r'^AA', caseSensitive: false), '')
        .replaceFirst(RegExp(r'^0+'), '');
    if (!RegExp(r'^AA', caseSensitive: false).hasMatch(original.trim()) ||
        wanted != replacement || !RegExp(r'^\d{12}$').hasMatch(replacement)) {
      throw ArgumentError('Invalid identity correction');
    }
    final student = await fetchStudent(id, cancelled: cancelled);
    _checkSchool(student);
    final raw = student['identification'] ?? student['Identification'];
    if (raw is! Map) throw StateError('لا توجد وثيقة كاملة للتحقق');
    final current = (raw['idNumber'] ?? raw['IdNumber'])?.toString().trim();
    if (current == replacement) return;
    if (current != original.trim()) throw StateError('تغير رقم الوثيقة. أعد الفحص.');
    if (cancelled?.call() ?? false) throw StateError('تم إلغاء العملية');
    final doc = Map<String,dynamic>.from(raw)..remove('IdNumber');
    doc['idNumber'] = replacement;
    student.remove('Identification');
    student['identification'] = doc;
    await _saveVerifiedStudent(id, student, (saved) {
      _checkSchool(saved);
      final value = saved['identification'] ?? saved['Identification'];
      return value is Map &&
          (value['idNumber'] ?? value['IdNumber'])?.toString().trim() == replacement;
    });
  }

  Future<dynamic> _get(Uri uri, {bool Function()? cancelled}) => _retry(() async {
    final res = await _read(uri);
    if (res.statusCode != 200) throw _ScanHttpException(res.statusCode);
    return EmisOptions.unwrap(jsonDecode(utf8.decode(res.bodyBytes)));
  }, cancelled: cancelled);

  Future<Map<String, dynamic>> fetchStudent(String id, {bool Function()? cancelled}) => _retry(() async {
    final uri = Uri.https('emis.moedu.gov.iq', '/api/student/getstudent/$id');
    final res = await _read(uri);
    if (res.statusCode != 200) throw _ScanHttpException(res.statusCode);
    final data = EmisOptions.unwrap(jsonDecode(utf8.decode(res.bodyBytes)));
    if (data is! Map || data['id']?.toString() != id) {
      throw const FormatException('استجابة سجل غير مطابقة');
    }
    return Map<String, dynamic>.from(data);
  }, cancelled: cancelled);

  Future<List<Map<String, dynamic>>> academicStages() async =>
      _academicOptions(await _get(Uri.https('emis.moedu.gov.iq',
        '/api/selectoption/getAvailableStagesForStudent', {'schoolId': schoolId})));

  Future<List<Map<String, dynamic>>> academicRooms(String stageId) async =>
      _academicOptions(await _get(Uri.https('emis.moedu.gov.iq',
        '/api/selectoption/getClassRooms',
        {'schoolId': schoolId, 'stageId': stageId})));

  static List<Map<String, dynamic>> _academicOptions(dynamic raw) {
    if (raw is! List) throw const FormatException('تعذر قراءة قائمة الصفوف أو الشعب');
    final result = <String, Map<String, dynamic>>{};
    for (final item in EmisOptions.parseList(raw)) {
      final id = geoOptionId(item);
      if ((int.tryParse(id) ?? 0) > 0 && !EmisOptions.isPlaceholderOption(item)) {
        result[id] = item;
      }
    }
    if (raw.isNotEmpty && result.isEmpty) {
      throw const FormatException('قائمة الصفوف أو الشعب غير صالحة');
    }
    return result.values.toList();
  }

  Future<Map<String, Map<String, dynamic>>> _loadRoster({
    required bool Function() cancelled, required bool reuseRoster,
    EmisBatchControl? control,
  }) async {
    final cached = reuseRoster ? _data.studentSnapshot(schoolId, headers) : null;
    if (cached != null) {
      if (cancelled()) throw StateError('تم إلغاء الفحص');
      return cached;
    }
    final generation = _data.revision;
    final summaries = <String, Map<String, dynamic>>{};
    const pageSize = 500;
    int? reportedTotal;
    for (var page = 1; ; page++) {
      if (cancelled() || (control != null && !await control.checkpoint(externalCancel: cancelled))) {
        throw StateError('تم إلغاء الفحص');
      }
      final uri = Uri.https('emis.moedu.gov.iq', '/api/student/getstudents', {
        'page': '$page', 'rowsPerPage': '$pageSize', 'sortBy': 'id',
        'sortOrder': 'desc', 'entityId': schoolId,
      });
      final response=await _retry(() async {
        final response=await _read(uri);
        if(response.statusCode!=200)throw _ScanHttpException(response.statusCode);
        return response;
      },cancelled:cancelled);
      final data=EmisRosterRequests.decodeRoster(response);
      final count=EmisRosterRequests.reportedTotal(response);
      if(count!=null){
        if(reportedTotal!=null&&reportedTotal!=count)throw const FormatException('عدد طلاب المدرسة تغير أثناء الاستيراد');
        reportedTotal=count;
      }
      for(final row in data){
        final id=row['id']?.toString()??'';
        if((int.tryParse(id)??0)<=0||summaries.containsKey(id))throw const FormatException('معرف طالب غير صالح أو صفحة مكررة');
        if(row['schoolId']!=null&&row['schoolId'].toString()!=schoolId)throw const FormatException('قائمة الطلاب تحتوي سجلاً خارج المدرسة');
        summaries[id]=row;
      }
      if(reportedTotal!=null&&summaries.length>reportedTotal)throw const FormatException('عدد القائمة لا يطابق العدد المعلن من الخادم');
      if(reportedTotal!=null&&summaries.length==reportedTotal)break;
      if(data.isEmpty){
        if(reportedTotal!=null)throw const FormatException('قائمة المدرسة غير مكتملة مقارنة بالعدد المعلن من الخادم');
        break;
      }
      // Without a declared count, require the terminal empty page.
      if (page >= 100) throw Exception('تعذر إكمال جميع صفحات القائمة');
    }

    if (cancelled()) throw StateError('تم إلغاء الفحص');
    if (generation != _data.revision) throw StateError('تغيرت بيانات المدرسة أثناء الجلب. أعد الفحص.');
    if (reuseRoster) _data.storeStudentSnapshot(schoolId, headers, summaries, generation);
    return summaries;
  }

  Future<List<Map<String, dynamic>>> scan({
    StudentScanScope scope = const StudentScanScope(),
    bool reuseRoster = false,
    bool reuseAcademicHints = false,
    Set<String>? studentIds,
    required void Function(int completed, int total) onProgress,
    required bool Function() cancelled,
    EmisBatchControl? control,
    void Function(String phase)? onPhase,
    void Function(StudentScanReport report)? onReport,
    void Function(int schoolTotal,int candidates,int recentExclusions)? onRoster,
  }) async {
    final generation = _data.revision;
    bool stopped() => cancelled() || (control?.cancelled ?? false) ||
        generation != _data.revision || _data.pendingWrites!=0 ||
        (client==null&&!identical(_transport,EmisApiClient.shared));
    void ensureCurrent() {
      if (generation != _data.revision) {
        throw StateError('تغيرت بيانات المدرسة أثناء الفحص. أعد الفحص.');
      }
      if (stopped()) throw StateError('تم إلغاء الفحص');
    }
    onPhase?.call('تحميل قائمة الطلاب وتحديد النطاق...');
    late final Map<String, Map<String, dynamic>> summaries;
    try {
      summaries = await _loadRoster(cancelled: stopped, reuseRoster: reuseRoster, control: control);
    } catch (_) {
      ensureCurrent();
      rethrow;
    }
    ensureCurrent();
    final useHints=reuseAcademicHints&&scope.stageId!=null&&scope.roomId==null;
    final hints=useHints?_data.academicStageHints(schoolId,headers):<String,Map<String,dynamic>>{};
    final verified=<String,Map<String,String>>{};
    var excludedBySummary=0,excludedByRecentStage=0;
    final ids = summaries.keys.where((id) {
      if(studentIds!=null&&!studentIds.contains(id))return false;
      final summary=summaries[id]!;
      if(!scope.mayIncludeSummary(summary)){excludedBySummary++;return false;}
      final hint=hints[id];
      // The fresh summary takes precedence. Only unknown stages may use
      // recent placement evidence, and only if placement fields are unchanged.
      if(useHints&&scope.summaryStage(summary)==null&&hint!=null&&
          hint['signature']==StudentScanScope.placementSignature(summary)&&
          hint['stageId']!=scope.stageId){
        excludedByRecentStage++;return false;
      }
      return true;
    }).toList()..sort((a, b) {
      final ai = int.tryParse(a), bi = int.tryParse(b);
      if (ai != null && bi != null) return ai.compareTo(bi);
      return a.compareTo(b);
    });
    final result = List<Map<String, dynamic>?>.filled(ids.length, null);
    final failed = <int>[];
    var loaded = 0, recovered = 0;
    Object? fatal;
    bool abort() => stopped() || fatal != null;
    onRoster?.call(summaries.length,ids.length,excludedByRecentStage);
    onProgress(0, ids.length);
    Future<void> load(int index) async {
      ensureCurrent();
      final id = ids[index];
      final detail = await fetchStudent(id, cancelled: abort);
      ensureCurrent();
      if (detail['schoolId'] != null && detail['schoolId'].toString() != schoolId) {
        throw const FormatException('سجل لا ينتمي إلى المدرسة المحددة');
      }
      final inScope = scope.includesDetail(detail);
      if (inScope == null) throw const FormatException('تعذر التحقق من صف أو شعبة الطالب');
      final summary = summaries[id]!;
      final stage=StudentScanScope._id(detail,StudentScanScope._stageKeys);
      if(useHints&&stage!=null&&detail['schoolId']?.toString()==schoolId){
        verified[id]={'stageId':stage,'signature':StudentScanScope.placementSignature(summary)};
      }
      if (!inScope) return;
      detail['_stageName'] = (detail['studentStage'] ?? detail['stageName'] ??
          summary['studentStage'] ?? summary['stageName'] ?? '').toString();
      detail['_classRoomName'] = (detail['classRoomName'] ?? detail['classRoom'] ??
          summary['classRoomName'] ?? summary['classRoom'] ?? '').toString();
      result[index] = detail;
    }
    void report() => onReport?.call(StudentScanReport(total: ids.length,
      loaded: loaded, recovered: recovered, failed: ids.length - loaded,
      inScope: result.whereType<Map<String, dynamic>>().length,schoolTotal:summaries.length,
      excludedBySummary:excludedBySummary,excludedByRecentStage:excludedByRecentStage));
    var workers = 3;
    const window = 12;
    for (var offset = 0; offset < ids.length; offset += window) {
      ensureCurrent();
      if (fatal != null) break;
      final count = (ids.length - offset).clamp(0, window).toInt();
      final failedBefore = failed.length;
      var elapsedMs = 0;
      var measured = 0;
      onPhase?.call('فحص التفاصيل — $workers مسارات');
      await runEmisBatch(count: count, cancelled: abort, control: control,
        concurrency: workers, pace: const Duration(milliseconds: 60),
        onProgress: (_, __) {},
        task: (index) async {
          final watch = Stopwatch()..start();
          try {
            await load(offset + index);
            loaded++;
            if (!abort()) onProgress(loaded, ids.length);
          } catch (e) {
            failed.add(offset + index);
            if (!_retryable(e) && !stopped()) fatal ??= e;
          } finally {
            elapsedMs += watch.elapsedMilliseconds;
            measured++;
          }
        });
      ensureCurrent();
      if (fatal != null) break;
      final slow = measured > 0 && elapsedMs / measured > 1800;
      if (failed.length > failedBefore || slow) {
        workers = (workers - 1).clamp(1, 4).toInt();
      } else if (measured == count && elapsedMs / measured < 700) {
        workers = (workers + 1).clamp(1, 4).toInt();
      }
    }
    if (fatal != null) { report(); throw fatal!; }
    var recoveryIndex = 0;
    for (final index in failed..sort()) {
      ensureCurrent();
      if (control != null && !await control.checkpoint(externalCancel: stopped)) {
        ensureCurrent();
        throw StateError('تم إلغاء الفحص');
      }
      recoveryIndex++;
      onPhase?.call('الاستدراك التسلسلي: $recoveryIndex من ${failed.length}');
      try {
        await load(index);
        recovered++;
        loaded++;
        onProgress(loaded, ids.length);
      } catch (e) {
        if (!_retryable(e) && !stopped()) { fatal = e; break; }
      }
    }
    ensureCurrent();
    report();
    if (fatal != null) throw fatal!;
    if (loaded != ids.length) {
      throw Exception('الفحص غير مكتمل: تعذر تحميل أو التحقق من نطاق ${ids.length - loaded} من ${ids.length} سجل. أعد الفحص.');
    }
    if(useHints)_data.storeAcademicStageHints(schoolId,headers,verified,summaries.keys.toSet(),generation);
    return result.whereType<Map<String, dynamic>>().toList();
  }

  Future<List<Map<String, dynamic>>> issuingCountries() async {
    final raw = await _get(Uri.https('emis.moedu.gov.iq', '/api/selectoption/بلد الإصدار'));
    if (raw is! List) throw const FormatException('تعذر تحميل بلدان الإصدار');
    final result = <String, Map<String, dynamic>>{};
    for (final item in EmisOptions.parseList(raw)) {
      final value = geoOptionId(item);
      if (value.isNotEmpty && !EmisOptions.isPlaceholderOption(item)) result[value] = item;
    }
    if (result.isEmpty) throw const FormatException('قائمة بلدان الإصدار فارغة');
    return result.values.toList();
  }

  /// Only disable records that are explicitly covered and still in scope.
  Future<void> disableSocialWelfare({
    required String id,
    required StudentScanScope scope,
  }) async {
    final student = await fetchStudent(id);
    _checkSchool(student);
    if (scope.includesDetail(student) != true) {
      throw StateError('تغير نطاق الطالب بعد الفحص. أعد الفحص.');
    }
    final status = studentSocialWelfare(student);
    if (status == false) return;
    if (status != true) throw StateError('حالة الرعاية غير مؤكدة');
    student.remove('IsCoveredBySocialWelfare');
    student['isCoveredBySocialWelfare'] = false;
    await _saveVerifiedStudent(id, student,
        (saved) => studentSocialWelfare(saved) == false);
  }

  Future<void> updateIssuingCountry({
    required String id, required String country,
    StudentScanScope scope = const StudentScanScope(),
  }) async {
    final student = await fetchStudent(id);
    if (scope.includesDetail(student) != true ||
        (student['schoolId'] != null && student['schoolId'].toString() != schoolId)) {
      throw StateError('تغير نطاق الطالب بعد الفحص. أعد الفحص.');
    }
    if (!missingStudentIssuingCountry(student)) {
      throw StateError('أصبح بلد الإصدار مسجلاً. لن يتم استبداله.');
    }
    if (!compatibleStudentIssuingCountry(student, country)) {
      throw StateError('نوع الوثيقة غير متوافق مع البلد أو الوثيقة غير مكتملة.');
    }
    final doc = Map<String, dynamic>.from((student['identification'] ?? student['Identification']) as Map);
    doc.remove('IssuingCountry');
    doc['issuingCountry'] = country;
    student.remove('Identification');
    student['identification'] = doc;
    final uri = Uri.https('emis.moedu.gov.iq', '/api/student/updatestudent');
    final response = await (client?.post(uri, headers: headers, body: jsonEncode(student)) ??
        _transport.post(uri, headers, jsonEncode(student))).timeout(const Duration(seconds: 25));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('HTTP ${response.statusCode}');
    }
    clearRosterCache();
    await _retry(() async {
      final saved = await fetchStudent(id);
      final identification = saved['identification'] ?? saved['Identification'];
      if (identification is! Map ||
          (identification['issuingCountry'] ?? identification['IssuingCountry'])?.toString().trim() != country) {
        throw const FormatException('لم يؤكد الخادم حفظ بلد الإصدار');
      }
    });
  }

  Future<void> updateGeo({required String id, required String originalId, required String targetId,
    StudentScanScope scope = const StudentScanScope(),
  }) async {
    final student = await fetchStudent(id);
    if (scope.includesDetail(student) != true ||
        (student['schoolId'] != null && student['schoolId'].toString() != schoolId)) {
      throw StateError('تغير صف أو شعبة الطالب بعد الفحص. أعد الفحص.');
    }
    final current = studentGeoId(student);
    if (current == targetId) return;
    if (current != originalId) throw Exception('تغير عنوان الطالب بعد الفحص. أعد الفحص.');
    final rawAddress = student['address'] ?? student['Address'];
    if (rawAddress is! Map) throw Exception('لا يوجد سجل عنوان كامل للطالب');
    final address = Map<String, dynamic>.from(rawAddress);
    address.remove('CountryStructureId');
    address['countryStructureId'] = int.parse(targetId);
    student.remove('Address');
    student['address'] = address;
    final uri = Uri.https('emis.moedu.gov.iq', '/api/student/updatestudent');
    final response = await (client?.post(uri, headers: headers, body: jsonEncode(student)) ??
        _transport.post(uri, headers, jsonEncode(student))).timeout(const Duration(seconds: 25));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('HTTP ${response.statusCode}');
    }
    clearRosterCache();
    await _retry(() async {
      if (studentGeoId(await fetchStudent(id)) != targetId) {
        throw const FormatException('لم يؤكد الخادم حفظ الموقع الجغرافي');
      }
    });
  }
}
