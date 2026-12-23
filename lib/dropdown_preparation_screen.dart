import 'emis_page_design.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'emis_http.dart' as http;
import 'employees_list_screen.dart';
import 'teachers_list_screen.dart';
import 'app_core.dart';
import 'emis_live_sync.dart';
import 'emis_options.dart';
import 'emis_loading_log.dart';
import 'employment_status_options.dart';

/// Loads the EMIS dropdown catalogs only when Add Teacher/Employee is requested.
/// Each REST endpoint and each live form source is inspected once.
class DropdownPreparationScreen extends StatefulWidget {
  final String token;
  final String schoolId;
  final bool isTeacher;
  final bool prepareOnly;
  final List<dynamic> initialTeachers;
  const DropdownPreparationScreen({
    super.key,
    required this.token,
    required this.schoolId,
    required this.isTeacher,
    this.prepareOnly = false,
    this.initialTeachers = const <dynamic>[],
  });
  @override
  State<DropdownPreparationScreen> createState() => _DropdownPreparationScreenState();
}

class _DropdownPreparationScreenState extends State<DropdownPreparationScreen> {
  // In-memory guard: prepare each management catalog once per authenticated
  // session, school and entity. It is reset automatically when the app process
  // ends or a different access token is used.
  static final Set<String> _preparedSessionKeys = <String>{};

  String get _sessionPreparationKey {
    final normalizedToken = widget.token.trim().replaceFirst(
      RegExp(r'^Bearer\s+', caseSensitive: false),
      '',
    );
    final entity = widget.isTeacher ? 'teachers' : 'employees';
    return '${widget.schoolId}:${normalizedToken.hashCode}:$entity';
  }

  String _status = 'تهيئة قوائم EMIS...';
  double _progress = .05;
  String? _bridgeEntity;
  bool _phaseFinished = false;
  Timer? _phaseTimeout;
  final Map<String, List<Map<String, dynamic>>> _loaded = {};

  String get _bearer {
    final token = widget.token.trim();
    return token.toLowerCase().startsWith('bearer ') ? token : 'Bearer $token';
  }
  Map<String, String> get _headers => {
    'Authorization': _bearer,
    'Accept': 'application/json, text/plain, */*',
    'Cache-Control': 'no-cache',
    'Pragma': 'no-cache',
    'User-Agent': 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
  };

  @override
  void initState() {
    super.initState();
    // Returning to this management area during the same login session must
    // bypass the loading/import page and open the list immediately.
    if (_preparedSessionKeys.contains(_sessionPreparationKey)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_openManagement());
      });
    } else {
      unawaited(_prepare());
    }
  }
  @override
  void dispose() {
    _phaseTimeout?.cancel();
    super.dispose();
  }

  Future<dynamic> _get(String path) async {
    final uri = Uri.parse('https://emis.moedu.gov.iq/api$path');
    final response = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 12));
    final body = utf8.decode(response.bodyBytes, allowMalformed: true);
    await EmisLoadingLog.recordDropdownExchange(
      screen: 'dropdown_preparation', endpoint: uri.toString(), phase: 'response',
      statusCode: response.statusCode, responseBody: body,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('HTTP ${response.statusCode}');
    }
    return jsonDecode(body);
  }

  Future<void> _prepare() async {
    try {
      await AppCore.ensureLoaded();
      await AppCore.loadTeacherDropdownOptions(widget.schoolId);
      if (mounted) setState(() { _status = 'جاري تحديث القوائم الأساسية من EMIS...'; _progress = .12; });

      // Known EMIS catalog paths only. The four missing employee fields are
      // intentionally collected from the actual form, not guessed REST URLs.
      const endpoints = <String, String>{
        'countryOfBirth': '/selectoption/بلد الولادة',
        'nationality': '/selectoption/الجنسية',
        'issuingCountry': '/selectoption/بلد الإصدار',
        'idType': '/selectoption/IdentificationType',
        'gender': '/selectoption/Gender',
        'motherTongue': '/selectoption/لغة',
        'studyLanguage': '/selectoption/لغة',
        'specialNeeds': '/selectoption/ذوي الإحتياجات الخاصة',
        'maritalStatus': '/selectoption/الحالة الاجتماعية',
        'bloodGroup': '/selectoption/فصيلة الدم',
        'religion': '/selectoption/الديانة',
        'economicLevel': '/selectoption/حالة الاقتصادية',
        'educationLevel': '/selectoption/تحصیل الدراسي',
        'positionType': '/SelectOption/نوع الوظيفة',
        'classification': '/selectoption/التصنيف',
        'status': '/selectoption/الحالة الوظيفية',
        'specialization': '/selectoption/الإختصاص',
        'ministryEntitiesWithSchools': '/MinistryEntity/GetMinistryEntitiesWithSchools',
        'vaccinations': '/selectoption/Vaccination',
        'countryStructure': '/CountryStructure/getcountrystructure',
      };
      var completed = 0;
      final endpointJobs = endpoints.entries.toList(growable: false);
      for (var offset = 0; offset < endpointJobs.length; offset += 4) {
        final batch = endpointJobs.skip(offset).take(4);
        await Future.wait(batch.map((entry) async {
          try {
            final decoded = await _get(entry.value);
            final parsed = (entry.key == 'countryStructure'
                ? EmisOptions.parseGeographicTree(decoded)
                : EmisOptions.parseList(decoded))
                .where((item) => !EmisOptions.isPlaceholderOption(item))
                .toList(growable: false);
            if (parsed.isNotEmpty) _loaded[entry.key] = parsed;
          } catch (error) {
            await EmisLoadingLog.record('تعذر تحميل قائمة ${entry.key} في مرحلة الدخول إلى الإدارة: $error');
          } finally {
            completed++;
            if (mounted) {
              setState(() => _progress = .12 + (.48 * completed / endpoints.length));
            }
          }
        }));
      }

      try {
        final decoded = await _get('/employee/getemployeesoptions');
        final catalog = EmisOptions.extractCatalog(decoded);
        for (final entry in catalog.entries) {
          if (entry.value.isNotEmpty) {
            _loaded[entry.key] = EmisOptions.mergeCatalogs([
              _loaded[entry.key] ?? const <Map<String, dynamic>>[], entry.value,
            ]);
          }
        }
        final statuses = EmisEmploymentStatusOptions.extract(decoded) ?? catalog['employmentStatus'];
        if (statuses != null && statuses.isNotEmpty) {
          _loaded['employmentStatus'] = EmisOptions.mergeCatalogs([
            _loaded['employmentStatus'] ?? const <Map<String, dynamic>>[],
            statuses, AppCore.getDropdownOptions('employmentStatus'),
          ]);
          _loaded['status'] = List<Map<String, dynamic>>.from(_loaded['employmentStatus']!);
        }
      } catch (error) {
        await EmisLoadingLog.record('تعذر تحميل كتالوج الموظفين في مرحلة الدخول إلى الإدارة: $error');
      }

      // توحيد مفتاح الحالة الوظيفية بين نموذج الإضافة وقائمة الإدارة،
      // مع إبقاء القيم الرسمية كاحتياط عند تعذر استيرادها مباشرة.
      final statusSource = _loaded['employmentStatus'] ??
          _loaded['status'] ??
          AppCore.getDropdownOptions('employmentStatus');
      final mergedStatuses = EmisOptions.mergeCatalogs([
        statusSource,
        EmisEmploymentStatusOptions.officialOptions,
      ]);
      if (mergedStatuses.isNotEmpty) {
        _loaded['employmentStatus'] = mergedStatuses;
        _loaded['status'] = EmisOptions.mergeCatalogs([
          _loaded['status'] ?? const <Map<String, dynamic>>[],
          mergedStatuses,
        ]);
      }

      final allKeys = <String>{..._loaded.keys, 'employmentStatus', 'status'};
      for (final key in allKeys) {
        final cached = AppCore.getDropdownOptions(key);
        if (cached.isNotEmpty) {
          if (key == 'countryStructure') {
            if (!EmisOptions.hasUsableFormCatalog(key, _loaded[key])) {
              _loaded[key] = cached;
            }
          } else {
            _loaded[key] = EmisOptions.mergeCatalogs([
              _loaded[key] ?? const <Map<String, dynamic>>[], cached,
            ]);
          }
        }
      }
      await AppCore.setTeacherDropdownOptions(_loaded, schoolId: widget.schoolId);

      if (!mounted) return;
      setState(() {
        _status = 'جاري قراءة القوائم من نموذج EMIS الفعلي...';
        _progress = .68;
        _bridgeEntity = widget.isTeacher ? 'teacher' : 'employee';
      });
      await EmisLoadingLog.record(
        'بدء تهيئة القوائم عند دخول الإدارة؛ النوع=${widget.isTeacher ? 'teacher' : 'employee'}؛ محاولة واحدة فقط.',
      );
      _phaseTimeout = Timer(const Duration(seconds: 18), _finishBridgePhase);
    } catch (error) {
      await EmisLoadingLog.record('خطأ أثناء تهيئة قوائم الإدارة: $error');
      if (!mounted) return;
      setState(() {
        _status = 'تعذر تحديث بعض القوائم؛ سيتم فتح إدارة السجلات بالبيانات المتاحة.';
        _progress = .82;
      });
      await Future<void>.delayed(const Duration(milliseconds: 700));
      // Do not show the preparation screen repeatedly after a partial network
      // failure; the management list can still use the available cached data.
      _preparedSessionKeys.add(_sessionPreparationKey);
      unawaited(_openManagement());
    }
  }

  void _onOptions(Map<String, List<Map<String, dynamic>>> incoming) {
    final accepted = <String, List<Map<String, dynamic>>>{};
    for (final entry in incoming.entries) {
      final safe = EmisOptions.filterSelectableLiveOptions(entry.value);
      if (safe.isEmpty) continue;
      final current = _loaded[entry.key] ?? AppCore.getDropdownOptions(entry.key);
      final merged = EmisOptions.mergeLive(current, safe);
      if (merged.isEmpty) continue;
      _loaded[entry.key] = merged;
      accepted[entry.key] = merged;
      if (entry.key == 'employmentStatus') {
        _loaded['status'] = List<Map<String, dynamic>>.from(merged);
      }
    }
    if (accepted.isNotEmpty) {
      unawaited(AppCore.mergeLiveDropdownOptions(accepted));
      unawaited(AppCore.setTeacherDropdownOptions(_loaded, schoolId: widget.schoolId));
    }
  }

  void _onBridgeStatus(String message) {
    if (!mounted) return;
    setState(() => _status = message);
    if (message.startsWith('تم فتح نموذج EMIS وجلب بنيته وخياراته') ||
        message.startsWith('لم يعثر جسر EMIS على خيارات ظاهرة للحقول')) {
      _finishBridgePhase();
    }
  }

  void _finishBridgePhase() {
    if (!mounted || _phaseFinished) return;
    _phaseFinished = true;
    _phaseTimeout?.cancel();
    if (_bridgeEntity == 'statusDialog') {
      _finishPreparation();
      return;
    }
    setState(() {
      _bridgeEntity = 'statusDialog';
      _phaseFinished = false;
      _status = 'تم فحص نموذج الإضافة؛ جاري فحص قائمة الحالة الوظيفية مرة واحدة...';
      _progress = .86;
    });
    _phaseTimeout = Timer(const Duration(seconds: 14), _finishBridgePhase);
  }

  Future<void> _finishPreparation() async {
    if (!mounted) return;
    _phaseTimeout?.cancel();
    await AppCore.setTeacherDropdownOptions(_loaded, schoolId: widget.schoolId);
    // Mark this entity as prepared only after its REST and live-form phases
    // have both completed. The other management entity has its own key.
    _preparedSessionKeys.add(_sessionPreparationKey);
    await EmisLoadingLog.record('انتهى فحص قوائم الإدارة بمحاولة واحدة لكل مصدر؛ فتح إدارة السجلات.');
    if (!mounted) return;
    setState(() { _bridgeEntity = null; _status = 'اكتمل تجهيز القوائم — جاري فتح إدارة السجلات...'; _progress = 1; });
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await _openManagement();
  }

  Future<void> _openManagement() async {
    if (!mounted) return;
    if (widget.prepareOnly) {
      Navigator.of(context).pop(true);
      return;
    }
    final page = widget.isTeacher
        ? TeachersListScreen(
            token: widget.token,
            schoolId: widget.schoolId,
            initialTeachers: widget.initialTeachers,
          )
        : EmployeesListScreen(
            token: widget.token,
            schoolId: widget.schoolId,
            initialEmployees: const <dynamic>[],
          );
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => page),
    );
    if (mounted) Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final entity = _bridgeEntity;
    final url = entity == 'statusDialog'
        ? 'https://emis.moedu.gov.iq/centers/schools/${widget.schoolId}/individuals/${widget.isTeacher ? 'teachers' : 'employees'}/management'
        : 'https://emis.moedu.gov.iq/centers/schools/${widget.schoolId}/individuals/${widget.isTeacher ? 'teachers' : 'employees'}/management/add';
    final keys = entity == 'statusDialog'
        ? const <String>['employmentStatus']
        : const <String>['employmentType', 'employeeCategory', 'currentPosition', 'employmentGrade'];
    return EmisPageScaffold(
      appBar: EmisPageAppBar(icon: Icons.checklist_rounded, automaticallyImplyLeading: false, title: const Text('تهيئة قوائم الإدارة'), centerTitle: true),
      body: Stack(children: [
        Center(child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.fact_check_rounded, size: 56),
            const SizedBox(height: 18),
            Text(_status, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 20),
            LinearProgressIndicator(value: _progress),
            const SizedBox(height: 8),
            Text('${(_progress * 100).round()}%'),
          ]),
        )),
        if (entity != null)
          Positioned(left: 0, bottom: 0, child: EmisLiveSync(
            key: ValueKey('dropdown-prep-$entity'),
            url: url, mode: 'add', entity: entity, token: widget.token,
            aliases: EmisOptions.dropdownFieldAliases, optionKeys: keys,
            singlePassOptionCapture: true,
            onSnapshot: (_) {}, onOptions: _onOptions, onStatus: _onBridgeStatus,
          )),
      ]),
    );
  }
}
