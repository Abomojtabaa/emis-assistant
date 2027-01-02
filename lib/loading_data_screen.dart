import 'emis_performance_engine.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'emis_http.dart' as http;
import 'emis_roster_requests.dart';
import 'emis_api_client.dart';
import 'emis_data_engine.dart';

import 'dashboard_screen.dart';
import 'app_core.dart';
import 'emis_webview_screen.dart';
import 'emis_options.dart';
import 'emis_dropdown_importer.dart';
import 'emis_loading_log.dart';

class LoadingDataScreen extends StatefulWidget {
  final String token;
  final String? refreshToken;
  final String schoolId;
  final Map<String,dynamic>? verifiedUserProfile;

  const LoadingDataScreen({
    super.key,
    required this.token,
    this.refreshToken,
    required this.schoolId,
    this.verifiedUserProfile,
  });

  @override
  State<LoadingDataScreen> createState() => _LoadingDataScreenState();
}

class _SessionExpired implements Exception {}

class _LoadingDataScreenState extends State<LoadingDataScreen> {
  String _statusText = 'جاري الاتصال بخوادم EMIS...';
  double _progressValue = .08;
  bool _hasTriedRefreshOn403 = false;
  bool _running=false,_canRetry=false,_mustLogin=false,_initialProfileConsumed=false;
  final EmisApiClient _sessionTransport = EmisApiClient.shared;

  List<Map<String, dynamic>> _stages = [];
  final List<String> _academicImportFailures = <String>[];
  final Map<String, List<Map<String, dynamic>>> _subjectsByStage = {};
  final Map<String, List<Map<String, dynamic>>> _examsBySubject = {};

  @override
  void initState() {
    super.initState();
    unawaited(EmisLoadingLog.startRun());
    unawaited(EmisLoadingLog.record('بدء تهيئة بيانات المدرسة؛ schoolId=${widget.schoolId}'));
    // Start background audio only once the loading screen has rendered.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(AppCore.playRelaxMusic());
    });
    _startFetchingData();
  }

  @override
  void dispose() {
    super.dispose();
  }

  Map<String, String> get _headers => {
        'Authorization': _sessionTransport.authorizationFor(
            widget.token.toLowerCase().startsWith('bearer ')
                ? widget.token : 'Bearer ${widget.token}'),
        'Accept': 'application/json, text/plain, */*',
        'Cache-Control': 'no-cache',
        'Pragma': 'no-cache',
        'User-Agent':
            'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
      };

  Future<http.Response> _get(Uri uri, {int retries = 2}) async {
    http.Response? last;
    for (int attempt = 0; attempt < retries; attempt++) {
      try {
        // The two school rosters may be reused by later pages. Live
        // select-options, account, grades and verification remain fresh.
        final response = await _sessionTransport.get(uri,
          EmisDataEngine.isRoster(uri)
            ? {'Authorization': _headers['Authorization']!, 'Accept': 'application/json'}
            : _headers,
          maxRetries: 0, timeout: const Duration(seconds: 15));
        last = response;

        if (response.statusCode >= 200 && response.statusCode < 300) {
          return response;
        }

        if (response.statusCode == 401) {
          // The shared transport already attempted a safe renewal and read retry.
          throw _SessionExpired();
        }

        if (response.statusCode == 403) {
          if (!_hasTriedRefreshOn403) {
            _hasTriedRefreshOn403 = true;
            if (await _sessionTransport.refreshAccessToken()) {
              await Future<void>.delayed(const Duration(milliseconds: 400));
              continue;
            }
          }
          break;
        }

        if (attempt < retries - 1) {
          await Future<void>.delayed(
            Duration(milliseconds: 800 * (attempt + 1)),
          );
        }
      } on _SessionExpired {
        rethrow;
      } catch (_) {
        if (attempt == retries - 1) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 700));
      }
    }
    throw Exception('EMIS HTTP ${last?.statusCode ?? 0}');
  }

  String _diagnosticUri(Uri uri) {
    // Keep endpoint path and query parameter names, never their values.
    final names = uri.queryParameters.keys.toList()..sort();
    return uri.replace(query: names.isEmpty ? null : names.map((k) => '${Uri.encodeQueryComponent(k)}=[redacted]').join('&')).toString();
  }

  String _payloadShape(dynamic value, {int depth = 0}) {
    if (value == null) return 'null';
    if (value is List) {
      final first = value.isNotEmpty ? value.first : null;
      return 'List(length=${value.length}, first=${first is Map ? 'Map(keys=${first.keys.take(30).join(',')})' : (first == null ? 'null' : first.runtimeType)})';
    }
    if (value is Map) {
      final keys = value.keys.map((k) => k.toString()).take(50).join(',');
      if (depth >= 2) return 'Map(keys=$keys)';
      final nested = <String>[];
      for (final key in value.keys.take(12)) {
        final child = value[key];
        if (child is List || child is Map) nested.add('$key:${_payloadShape(child, depth: depth + 1)}');
      }
      return 'Map(keys=$keys${nested.isEmpty ? '' : '; nested=${nested.join(' | ')}'})';
    }
    if (value is String) return 'String(length=${value.length})';
    return value.runtimeType.toString();
  }

  Future<dynamic> _safeGetDecoded(Uri uri, {String debugLabel = ''}) async {
    final label = debugLabel.trim().isEmpty ? 'بيانات EMIS' : debugLabel;
    final watch = Stopwatch()..start();
    final safeUri = _diagnosticUri(uri);
    await EmisLoadingLog.record('HTTP بدء: label=$label; GET $safeUri');
    try {
      final response = await _get(uri);
      final decoded = await _decode(response);
      await EmisLoadingLog.record(
        'HTTP نتيجة: label=$label; status=${response.statusCode}; '
        'durationMs=${watch.elapsedMilliseconds}; bytes=${response.bodyBytes.length}; '
        'contentType=${response.headers['content-type'] ?? 'غير محدد'}; '
        'jsonShape=${_payloadShape(decoded)}',
      );
      return decoded;
    } on _SessionExpired {
      await EmisLoadingLog.record('HTTP جلسة منتهية: label=$label; durationMs=${watch.elapsedMilliseconds}');
      rethrow;
    } catch (e) {
      await EmisLoadingLog.record(
        'HTTP فشل: label=$label; durationMs=${watch.elapsedMilliseconds}; '
        'errorType=${e.runtimeType}; error=$e',
      );
      debugPrint('⚠️ تعذر تحميل $label: $e');
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> _loadCompleteRoster({
    bool? isTeacher, required String label,
  }) async {
    Future<List<Map<String,dynamic>>> load() => EmisRosterRequests.readAll(
      schoolId: widget.schoolId, isTeacher: isTeacher,
      headers: {'Authorization': _headers['Authorization']!, 'Accept': 'application/json'},
      fresh: false, engine: _sessionTransport, cancelled: () => !mounted,
      timeout: const Duration(seconds: 15),
    );
    try {
      List<Map<String,dynamic>> rows;
      try {
        rows = await load();
      } on EmisRosterRequestFailure catch (error) {
        if (error.statusCode != 403 || _hasTriedRefreshOn403) rethrow;
        _hasTriedRefreshOn403 = true;
        if (!await _sessionTransport.refreshAccessToken()) rethrow;
        rows = await load();
      }
      await EmisLoadingLog.record('اكتمل استيراد $label: ${rows.length} سجل.');
      return rows;
    } on EmisRosterRequestFailure catch (error) {
      if (error.statusCode == 401) throw _SessionExpired();
      await EmisLoadingLog.record('تعذر استيراد $label: HTTP ${error.statusCode}.');
      return [];
    } catch (error) {
      await EmisLoadingLog.record('تعذر استيراد $label: ${error.runtimeType}.');
      return [];
    }
  }

  Future<dynamic> _decode(http.Response response) async {
    try {
      return await EmisPerformanceEngine.decodeJson(response.bodyBytes, lenient: true);
    } catch (e) {
      debugPrint('⚠️ تعذر قراءة استجابة JSON من EMIS.');
      return <String, dynamic>{};
    }
  }

  List<dynamic> _smartExtractList(dynamic decoded) {
    if (decoded == null) return <dynamic>[];
    if (decoded is List) return decoded;
    if (decoded is Map) {
      const candidateKeys = [
        'data',
        'items',
        'result',
        'results',
        'records',
        'value',
        'exams',
        'students',
        'employees',
        'stages',
        'subjects',
        'list',
      ];
      for (final key in candidateKeys) {
        final val = decoded[key];
        if (val is List) return val;
        if (val is Map) {
          for (final subKey in candidateKeys) {
            if (val[subKey] is List) return val[subKey] as List;
          }
        }
      }
      for (final val in decoded.values) {
        if (val is List) return val;
      }
    }
    return <dynamic>[];
  }

  List<Map<String, dynamic>> _smartMaps(dynamic value) {
    final list = _smartExtractList(value);
    return [
      for (final item in list)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  Map<String, dynamic> _smartExtractMap(dynamic decoded) {
    if (decoded == null) return <String, dynamic>{};
    if (decoded is Map) {
      if (decoded['data'] is Map) {
        return Map<String, dynamic>.from(decoded['data'] as Map);
      }
      if (decoded['result'] is Map) {
        return Map<String, dynamic>.from(decoded['result'] as Map);
      }
      return Map<String, dynamic>.from(decoded);
    }
    if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
      return Map<String, dynamic>.from(decoded.first as Map);
    }
    return <String, dynamic>{};
  }

  String _cleanNamePart(dynamic value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty || text.toLowerCase() == 'null') return '';
    return text.replaceAll(RegExp(r'\s+'), ' ');
  }

  bool _isTeacherProfile(Map<String, dynamic> userData) {
    // EMIS exposes both isTeacher and a roles array. Roles must take
    // precedence: some school-coordinator accounts can carry isTeacher=true
    // while also having school-management permissions.
    final rawRoles = userData['roles'];
    if (rawRoles is List && rawRoles.isNotEmpty) {
      final roles = rawRoles
          .map((role) => role.toString().trim().toLowerCase())
          .where((role) => role.isNotEmpty)
          .toSet();

      // A profile is restricted to the teacher dashboard only when its
      // effective roles are exclusively Teacher / SchoolExamScorer.
      // Any additional EMIS role means it is not a teacher-only account.
      const teacherOnlyRoles = <String>{
        'teacher',
        'schoolexamscorer',
      };
      return roles.contains('teacher') &&
          roles.every(teacherOnlyRoles.contains);
    }

    // Compatibility fallback for EMIS responses that omit roles entirely.
    final rawFlag = userData['isTeacher'];
    if (rawFlag is bool) return rawFlag;
    if (rawFlag is num) return rawFlag == 1;
    if (rawFlag is String) {
      final normalized = rawFlag.trim().toLowerCase();
      if (normalized == 'true' || normalized == '1') return true;
      if (normalized == 'false' || normalized == '0') return false;
    }
    return false;
  }

  String _resolveUserName(Map<String, dynamic> userData) {
    final candidates = <String>[
      _cleanNamePart(userData['employeeName']),
      _cleanNamePart(userData['employeeFullName']),
      _cleanNamePart(userData['fullName']),
      _cleanNamePart(userData['userName']),
      _cleanNamePart(userData['name']),
    ].where((value) => value.isNotEmpty).toList();

    final parts = <String>[
      _cleanNamePart(userData['firstName']),
      _cleanNamePart(userData['fatherName'] ?? userData['secondName']),
      _cleanNamePart(userData['grandFatherName'] ?? userData['thirdName']),
      _cleanNamePart(
        userData['lastName'] ?? userData['surname'] ?? userData['sureName'],
      ),
    ].where((value) => value.isNotEmpty).toList();

    final uniqueParts = <String>[];
    for (final part in parts) {
      if (uniqueParts.isEmpty || uniqueParts.last != part)
        uniqueParts.add(part);
    }
    final assembled = uniqueParts.join(' ');
    if (assembled.isNotEmpty) candidates.add(assembled);

    candidates.sort((a, b) {
      final aCount = a.split(RegExp(r'\s+')).length;
      final bCount = b.split(RegExp(r'\s+')).length;
      if (aCount != bCount) return bCount.compareTo(aCount);
      return b.length.compareTo(a.length);
    });
    return candidates.isNotEmpty ? candidates.first : 'مستخدم النظام';
  }

  String _catalogId(Map<String, dynamic> item) {
    final id = item['value'] ??
        item['id'] ??
        item['stageId'] ??
        item['subjectId'] ??
        item['key'] ??
        item['code'] ??
        '';
    return id.toString().trim();
  }

  Future<void> _runConcurrent<T>(
    List<T> items,
    Future<void> Function(T item) task, {
    int maxConcurrent = 2,
  }) async {
    if (items.isEmpty) return;
    var nextIndex = 0;
    final safeConcurrency = maxConcurrent > 4
        ? 4
        : (maxConcurrent < 1 ? 1 : maxConcurrent);
    final workerCount =
        items.length < safeConcurrency ? items.length : safeConcurrency;

    Future<void> worker() async {
      while (true) {
        final index = nextIndex++;
        if (index >= items.length) return;
        try {
          await task(items[index]);
        } on _SessionExpired {
          rethrow;
        } catch (e) {
          debugPrint('⚠️ تم تخطي عنصر أثناء مزامنة البيانات.');
        }
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    }

    await Future.wait(List.generate(workerCount, (_) => worker()));
  }

  Future<void> _loadAcademicCatalog() async {
    if (!mounted) return;
    await AppCore.loadTeacherDropdownOptions(widget.schoolId);
    _academicImportFailures.clear();
    // Keep the last successful school catalog while attempting a refresh.
    _stages = List<Map<String, dynamic>>.from(
      AppCore.cachedAvailableStages.whereType<Map>().map(
        (item) => Map<String, dynamic>.from(item),
      ),
    );
    _subjectsByStage
      ..clear()
      ..addAll({
        for (final entry in AppCore.sessionSubjectsByStage.entries)
          entry.key: List<Map<String, dynamic>>.from(entry.value),
      });
    _examsBySubject
      ..clear()
      ..addAll({
        for (final entry in AppCore.sessionExamsBySubject.entries)
          entry.key: List<Map<String, dynamic>>.from(entry.value),
      });
    setState(() {
      _statusText = 'جاري استيراد الصفوف الدراسية والشعب...';
      _progressValue = .44;
    });

    final stageResults = await Future.wait([
      _safeGetDecoded(
        Uri.parse(
          'https://emis.moedu.gov.iq/api/selectoption/getAvailableStagesForStudent?schoolId=${widget.schoolId}',
        ),
        debugLabel: 'صفوف الطلاب المتاحة',
      ),
      _safeGetDecoded(
        Uri.parse(
          'https://emis.moedu.gov.iq/api/selectoption/getschoolstages/${widget.schoolId}',
        ),
        debugLabel: 'صفوف المدرسة',
      ),
      _safeGetDecoded(
        Uri.parse(
          'https://emis.moedu.gov.iq/api/selectoption/getActiveAcademicYear',
        ),
        debugLabel: 'السنة الدراسية الفعالة',
      ),
    ]);
    final fetchedStudentStages = _smartMaps(stageResults[0]);
    final fetchedSchoolStages = EmisOptions.parseList(stageResults[1]);
    final fetchedAcademicYear = EmisOptions.parseList(stageResults[2]);
    final availableStudentStages = fetchedStudentStages.isNotEmpty
        ? fetchedStudentStages
        : List<Map<String, dynamic>>.from(
            AppCore.cachedAvailableStages.whereType<Map>().map(
              (item) => Map<String, dynamic>.from(item),
            ),
          );
    final schoolStages = fetchedSchoolStages.isNotEmpty
        ? fetchedSchoolStages
        : AppCore.sessionSchoolStages;
    final activeAcademicYear = fetchedAcademicYear.isNotEmpty
        ? fetchedAcademicYear
        : AppCore.sessionActiveAcademicYear;
    _stages = List<Map<String, dynamic>>.from(availableStudentStages);
    if (_stages.isEmpty) _academicImportFailures.add('صفوف الطلاب المتاحة');
    if (schoolStages.isEmpty) _academicImportFailures.add('صفوف المدرسة');
    if (activeAcademicYear.isEmpty) _academicImportFailures.add('السنة الدراسية');
    AppCore.setSessionAcademicCatalog(
      schoolStages: fetchedSchoolStages.isNotEmpty ? schoolStages : null,
      activeAcademicYear:
          fetchedAcademicYear.isNotEmpty ? activeAcademicYear : null,
    );
    final stagesToCache = availableStudentStages;
    if (stagesToCache.isEmpty && schoolStages.isEmpty) return;

    final allStageIds = <String>{
      ..._stages.map(_catalogId),
      ...stagesToCache.map(_catalogId),
      ...schoolStages.map(_catalogId),
    }.where((id) => id.isNotEmpty).toList();

    final cachedRoomsByStage = <String, List<dynamic>>{};
    final cachedDetailsByStage = <String, Map<String, dynamic>>{};
    final sessionSubjects = <String, List<Map<String, dynamic>>>{
      for (final entry in AppCore.sessionSubjectsByStage.entries)
        entry.key: List<Map<String, dynamic>>.from(entry.value),
    };

    if (!mounted) return;
    setState(() {
      _statusText = 'جاري استيراد الشعب والمواد المرتبطة بالصفوف...';
      _progressValue = .50;
    });

    await _runConcurrent(allStageIds, (stageId) async {
      final results = await Future.wait([
        _safeGetDecoded(
          Uri.parse(
            'https://emis.moedu.gov.iq/api/selectoption/getClassRooms?schoolId=${widget.schoolId}&stageId=$stageId',
          ),
          debugLabel: 'شعب الصف $stageId',
        ),
        _safeGetDecoded(
          Uri.parse(
            'https://emis.moedu.gov.iq/api/selectoption/getstagedetails/$stageId',
          ),
          debugLabel: 'تفاصيل الصف $stageId',
        ),
        _safeGetDecoded(
          Uri.parse(
            'https://emis.moedu.gov.iq/api/subject/getsubjectsselect?stageId=$stageId&schoolId=${widget.schoolId}',
          ),
          debugLabel: 'مواد الصف $stageId',
        ),
      ]);

      final fetchedRooms = _smartMaps(results[0]);
      if (fetchedRooms.isNotEmpty) {
        cachedRoomsByStage[stageId] = fetchedRooms;
      } else if (AppCore.cachedClassRoomsByStage.containsKey(stageId)) {
        cachedRoomsByStage[stageId] =
            List<dynamic>.from(AppCore.cachedClassRoomsByStage[stageId]!);
      }
      final detailsMap = _smartExtractMap(results[1]);
      if (detailsMap.isNotEmpty) {
        cachedDetailsByStage[stageId] = detailsMap;
      } else if (AppCore.cachedStageDetailsByStage.containsKey(stageId)) {
        cachedDetailsByStage[stageId] =
            Map<String, dynamic>.from(AppCore.cachedStageDetailsByStage[stageId]!);
      }
      final fetchedSubjects = _smartMaps(results[2]);
      final existingSubjects = AppCore.sessionSubjectsByStage[stageId] ?? [];
      final subjects = fetchedSubjects.isNotEmpty
          ? fetchedSubjects
          : List<Map<String, dynamic>>.from(existingSubjects);
      if (subjects.isNotEmpty) {
        _subjectsByStage[stageId] = subjects;
        sessionSubjects[stageId] = subjects;
      }
    });

    AppCore.setAcademicStagesCache(
      stages: stagesToCache,
      roomsByStage: cachedRoomsByStage,
      detailsByStage: cachedDetailsByStage,
    );
    if (sessionSubjects.isNotEmpty) {
      AppCore.setSessionAcademicCatalog(subjectsByStage: sessionSubjects);
    }

    final subjectKeys = <String>[];
    for (final entry in sessionSubjects.entries) {
      for (final subject in entry.value) {
        final subjectId = _catalogId(subject);
        if (subjectId.isNotEmpty) {
          subjectKeys.add('${entry.key}:$subjectId');
        }
      }
    }

    if (subjectKeys.isEmpty) {
      await AppCore.setTeacherDropdownOptions({
        'stageId': _stages,
        'schoolStages': AppCore.sessionSchoolStages,
        'activeAcademicYear': AppCore.sessionActiveAcademicYear,
        for (final entry in cachedRoomsByStage.entries)
          'classRoomId:${entry.key}': EmisOptions.parseList(entry.value),
        for (final entry in cachedDetailsByStage.entries)
          'stageDetails:${entry.key}': <Map<String, dynamic>>[entry.value],
        for (final entry in AppCore.sessionSubjectsByStage.entries)
          'subjectsByStage:${entry.key}': entry.value,
        for (final entry in AppCore.sessionRoomsByStageSubject.entries)
          'roomsByStageSubject:${entry.key}': entry.value,
        for (final entry in AppCore.sessionExamsBySubject.entries)
          'examsBySubject:${entry.key}': entry.value,
      }, schoolId: widget.schoolId);
      return;
    }

    if (!mounted) return;
    setState(() {
      _statusText = 'جاري استيراد الفصول الدراسية والشعب حسب المادة من EMIS...';
      _progressValue = .56;
    });

    final sessionRooms = <String, List<Map<String, dynamic>>>{
      for (final entry in AppCore.sessionRoomsByStageSubject.entries)
        entry.key: List<Map<String, dynamic>>.from(entry.value),
    };
    final sessionExams = <String, List<Map<String, dynamic>>>{
      for (final entry in AppCore.sessionExamsBySubject.entries)
        entry.key: List<Map<String, dynamic>>.from(entry.value),
    };
    int completedExams = 0;
    await _runConcurrent(subjectKeys, (key) async {
      final parts = key.split(':');
      if (parts.length != 2) return;
      final stageId = parts[0];
      final subjectId = parts[1];

      final fetched = await Future.wait([
        _safeGetDecoded(
          Uri.parse(
            'https://emis.moedu.gov.iq/api/examscore/getexamsformarks?schoolId=${widget.schoolId}&stageId=$stageId&subjectId=$subjectId',
          ),
          debugLabel: 'امتحانات $key',
        ),
        _safeGetDecoded(
          Uri.parse(
            'https://emis.moedu.gov.iq/api/selectoption/getClassRooms?stageId=$stageId&schoolId=${widget.schoolId}&subjectId=$subjectId',
          ),
          debugLabel: 'شعب $key',
        ),
      ]);
      final decoded = fetched[0];

      final rawExams = (decoded is Map && decoded['exams'] != null)
          ? decoded['exams']
          : decoded;
      final fetchedExamMaps = _smartMaps(rawExams);
      if (fetchedExamMaps.isNotEmpty) _examsBySubject[key] = fetchedExamMaps;

      final unwrappedExams = EmisOptions.unwrap(decoded);
      final examSource = unwrappedExams is Map
          ? (unwrappedExams['exams'] ??
              unwrappedExams['items'] ??
              unwrappedExams['results'] ??
              unwrappedExams)
          : unwrappedExams;
      final fetchedExamOptions = EmisOptions.parseList(examSource);
      if (fetchedExamOptions.isNotEmpty) sessionExams[key] = fetchedExamOptions;
      final fetchedRoomOptions = EmisOptions.parseList(fetched[1]);
      if (fetchedRoomOptions.isNotEmpty) sessionRooms[key] = fetchedRoomOptions;

      completedExams++;
      if (mounted && subjectKeys.isNotEmpty) {
        setState(() {
          _progressValue = .56 + (.06 * (completedExams / subjectKeys.length));
        });
      }
    });
    if (sessionRooms.isNotEmpty || sessionExams.isNotEmpty) {
      AppCore.setSessionAcademicCatalog(
        roomsByStageSubject: sessionRooms.isNotEmpty ? sessionRooms : null,
        examsBySubject: sessionExams.isNotEmpty ? sessionExams : null,
      );
    }
    await AppCore.setTeacherDropdownOptions({
      'stageId': _stages,
      'schoolStages': AppCore.sessionSchoolStages,
      'activeAcademicYear': AppCore.sessionActiveAcademicYear,
      for (final entry in cachedRoomsByStage.entries)
        'classRoomId:${entry.key}': EmisOptions.parseList(entry.value),
      for (final entry in cachedDetailsByStage.entries)
        'stageDetails:${entry.key}': <Map<String, dynamic>>[entry.value],
      for (final entry in AppCore.sessionSubjectsByStage.entries)
        'subjectsByStage:${entry.key}': entry.value,
      for (final entry in AppCore.sessionRoomsByStageSubject.entries)
        'roomsByStageSubject:${entry.key}': entry.value,
      for (final entry in AppCore.sessionExamsBySubject.entries)
        'examsBySubject:${entry.key}': entry.value,
    }, schoolId: widget.schoolId);
  }

  void _returnToLogin(){
    if(_running||!mounted)return;
    final rejected=<String>[];
    if(_mustLogin){
      rejected.add(widget.token);
      try{rejected.add(_sessionTransport.authorizationFor(widget.token));}catch(_){}
    }
    EmisApiClient.resetSession(loggedOut:true);
    Navigator.pushAndRemoveUntil(context,MaterialPageRoute(builder:(_)=>EmisWebviewScreen(
      startAtLogin:true,rejectedTokens:rejected)),(route)=>false);
  }

  Future<void> _startFetchingData() async {
    if(_running||!mounted)return;
    setState((){_running=true;_canRetry=false;_mustLogin=false;});
    try {
      _hasTriedRefreshOn403 = false;
      await EmisLoadingLog.record('بدء مراحل تحميل بيانات المستخدم والمدرسة والبيانات الأكاديمية والقوائم والسجلات.');

      if (!mounted) return;
      setState(() {
        _statusText = 'جاري جلب بيانات المستخدم...';
        _progressValue = .20;
      });
      Map<String,dynamic> userData;
      if(!_initialProfileConsumed&&widget.verifiedUserProfile!=null){
        _initialProfileConsumed=true;
        userData=Map<String,dynamic>.from(widget.verifiedUserProfile!);
      }else{
        final verification=await _sessionTransport.verifyLogin();
        if(!mounted)return;
        if(verification.status!=EmisLoginStatus.valid||verification.profile==null){
          setState((){
            _mustLogin=verification.status==EmisLoginStatus.rejected;
            _canRetry=!_mustLogin;
            _statusText=switch(verification.status){
              EmisLoginStatus.rejected=>'انتهت جلسة EMIS. اضغط إعادة تسجيل الدخول.',
              EmisLoginStatus.forbidden=>'رفض EMIS صلاحية الحساب (403).',
              _=>'تعذر التحقق من جلسة EMIS. تحقق من الاتصال وأعد المحاولة.',
            };
          });
          return;
        }
        userData=verification.profile!;
      }
      await EmisLoadingLog.record('اكتملت مرحلة جلب بيانات المستخدم؛ تم استلام بيانات قابلة للقراءة: ${userData.isNotEmpty}.');
      final realUserName = _resolveUserName(userData);

      if (!mounted) return;
      setState(() {
        _statusText = 'جاري جلب بيانات المدرسة...';
        _progressValue = .38;
      });
      String schoolName = 'المدرسة';
      final schoolDecoded = await _safeGetDecoded(
        Uri.parse(
          'https://emis.moedu.gov.iq/api/school/getschoolinformation/${widget.schoolId}',
        ),
        debugLabel: 'بيانات المدرسة',
      );
      final schoolData = _smartExtractMap(schoolDecoded);
      await EmisLoadingLog.record('اكتملت مرحلة جلب بيانات المدرسة؛ تم استلام بيانات قابلة للقراءة: ${schoolData.isNotEmpty}.');
      final extractedSchoolName = (schoolData['schoolName'] ??
              schoolData['name'] ??
              schoolData['entityName'] ??
              schoolData['title'] ??
              '')
          .toString()
          .trim();
      if (extractedSchoolName.isNotEmpty) schoolName = extractedSchoolName;

      // Start school-scoped form catalog preparation without blocking the
      // academic startup pipeline. Add forms join this same in-flight job.
      if (!_isTeacherProfile(userData)) {
        unawaited(EmisDropdownImporter.prepareSchoolForms(
          token: _headers['Authorization']!, schoolId: widget.schoolId,
        ).catchError((Object error) {
          debugPrint('تعذر تجهيز قوائم الإضافة في الخلفية: ${error.runtimeType}');
        }));
      }
      final academicWatch = Stopwatch()..start();
      await _loadAcademicCatalog();
      await EmisLoadingLog.record('انتهت مرحلة البيانات الأكاديمية خلال ${academicWatch.elapsed.inSeconds} ثانية؛ الإخفاقات: ${_academicImportFailures.join(', ')}');

      if (!mounted) return;
      setState(() {
        _statusText = 'اكتمل تحميل البيانات الأكاديمية — جاري تحميل سجلات الطلاب...';
        _progressValue = .72;
      });
      final studentsData = await _loadCompleteRoster(label: 'سجلات الطلاب');
      await EmisLoadingLog.record('مرحلة سجلات الطلاب: ${studentsData.length} سجل.');

      if (!mounted) return;
      setState(() {
        _statusText = 'جاري تحميل سجلات المعلمين...';
        _progressValue = .88;
      });
      final teachersData = await _loadCompleteRoster(isTeacher: true, label: 'سجلات المعلمين');
      // Account type comes from the authenticated EMIS user profile
      // returned by /account/getloggedinuser (user.isTeacher / user.roles).
      // The number of teacher records in a school is unrelated to the
      // permissions of the currently authenticated account.
      await EmisLoadingLog.record('مرحلة سجلات المعلمين: ${teachersData.length} سجل.');
      final isTeacherAccount = _isTeacherProfile(userData);
      debugPrint(
        'EMIS account capability: ${isTeacherAccount ? 'teacher' : 'school account'} '
        '(profile isTeacher=${userData['isTeacher']}, roles=${userData['roles']})',
      );

      // نقطة ربط بيانات الانتقالات (الصادرة والواردة للطلاب والموظفين) فور تزويد endpoints من HAR.

      if (!mounted) return;
      final allImportFailures = <String>[
        ..._academicImportFailures,
      ];
      setState(() {
        _statusText = allImportFailures.isEmpty
            ? 'اكتملت المزامنة — تم الوصول بنجاح!'
            : 'اكتملت المزامنة مع نقص في البيانات الأكاديمية: ${allImportFailures.join('، ')}.';
        _progressValue = 1.0;
      });

      await Future<void>.delayed(Duration(
        milliseconds: allImportFailures.isEmpty ? 1200 : 2600,
      ));

      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (_) => DashboardScreen(
            token: _headers['Authorization']!,
            schoolId: widget.schoolId,
            schoolName: schoolName,
            userName: realUserName,
            isTeacherAccount: isTeacherAccount,
            allStudents: studentsData,
            allTeachers: teachersData,
            stages: _stages,
            subjectsByStage: _subjectsByStage,
            examsBySubject: _examsBySubject,
          ),
        ),
        (route) => false,
      );
    } on _SessionExpired {
      if(!mounted)return;
      final verification=await _sessionTransport.verifyLogin();
      await EmisLoadingLog.record('فحص الجلسة بعد HTTP 401: ${verification.status.name}');
      if(!mounted)return;
      setState((){
        _mustLogin=verification.status==EmisLoginStatus.rejected;
        _canRetry=!_mustLogin;
        _statusText=switch(verification.status){
          EmisLoginStatus.rejected=>'انتهت جلسة EMIS. اضغط إعادة تسجيل الدخول.',
          EmisLoginStatus.forbidden=>'رفض EMIS صلاحية الحساب (403).',
          EmisLoginStatus.valid=>'الجلسة صالحة لكن تعذر تحميل إحدى البيانات (401). أعد المحاولة.',
          EmisLoginStatus.unavailable=>'تعذر التحقق من الجلسة. تحقق من الاتصال وأعد المحاولة.',
        };
      });
    } catch (e) {
      await EmisLoadingLog.record('خطأ غير متوقع أثناء التحميل: ${e.runtimeType}');
      debugPrint('EMIS data loading failed.');
      if (!mounted) return;
      setState(() {
        _statusText = 'تعذر تحميل بيانات المدرسة. أعد المحاولة.';
        _canRetry=true;
      });
    }finally{
      if(mounted)setState(()=>_running=false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isCompleted = _progressValue >= 1.0;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: AppCore.isWindows
              ? null
              : const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFF221535),
                    Color(0xFF161A30),
                    Color(0xFF3B1764),
                    Color(0xFF112A2E),
                  ],
                  stops: [0.0, 0.35, 0.7, 1.0],
                ),
          color: AppCore.isWindows
              ? AppCore.windowsGradientFallback(
                  const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xFF221535),
                      Color(0xFF161A30),
                      Color(0xFF3B1764),
                      Color(0xFF112A2E),
                    ],
                    stops: [0.0, 0.35, 0.7, 1.0],
                  ),
                )
              : null,
        ),
        child: SafeArea(
          child: Stack(
            children: [
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 20,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        height: 180,
                        width: 180,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.10),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.22),
                            width: 1.5,
                          ),
                        ),
                        child: isCompleted
                            ? const Icon(
                                Icons.check_circle_rounded,
                                size: 88,
                                color: Colors.white,
                              )
                            : Padding(
                                padding: const EdgeInsets.all(8),
                                child: Lottie.asset(
                                  'assets/animations/emis_assistant_workplace.json',
                                  fit: BoxFit.contain,
                                  repeat: true,
                                  animate: true,
                                  errorBuilder: (context, error, stackTrace) =>
                                      const Icon(
                                    Icons.school_rounded,
                                    size: 88,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                      ),
                      const SizedBox(height: 5),
                      const Text(
                        'تهيئة بيانات المدرسة',
                        style: TextStyle(fontFamily: 'Cairo', 
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'مساعد الإدارة المدرسية',
                        style: TextStyle(fontFamily: 'Cairo', 
                          color: Colors.white70,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 24),
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(.15),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.sync_rounded,
                                  color: Colors.white,
                                  size: 22,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    _statusText,
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(fontFamily: 'Cairo', 
                                      color: Colors.white,
                                      fontSize: 14,
                                      height: 1.4,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: LinearProgressIndicator(
                                value: _progressValue,
                                minHeight: 9,
                                backgroundColor: Colors.white24,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  isCompleted
                                      ? Colors.greenAccent
                                      : Colors.amberAccent,
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              '${(_progressValue * 100).round()}%',
                              style: const TextStyle(fontFamily: 'Cairo', 
                                color: Colors.white70,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                             if(!_running&&(_canRetry||_mustLogin))...[
                               const SizedBox(height:12),
                               Wrap(spacing:8,alignment:WrapAlignment.center,children:[
                                 if(_canRetry)FilledButton.icon(onPressed:_startFetchingData,
                                   icon:const Icon(Icons.refresh),label:const Text('إعادة المحاولة')),
                                 OutlinedButton.icon(onPressed:_returnToLogin,
                                   style:OutlinedButton.styleFrom(foregroundColor:Colors.white,
                                     side:const BorderSide(color:Colors.white70)),
                                   icon:const Icon(Icons.login),label:const Text('إعادة تسجيل الدخول')),
                               ]),
                             ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            ],
          ),
        ),
      ),
    );
  }
}
