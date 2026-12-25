import 'emis_page_design.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'emis_api_client.dart';
import 'emis_dropdown_importer.dart';
import 'employees_list_screen.dart';
import 'teachers_list_screen.dart';
import 'app_core.dart';
import 'emis_live_sync.dart';
import 'emis_options.dart';
import 'emis_loading_log.dart';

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
  // A refreshed token remains part of the same login; a new login never
  // inherits a previous session's preparation flag.
  static final Expando<Set<String>> _preparedBySession = Expando<Set<String>>();
  late final EmisApiClient _session = EmisApiClient.shared;
  Set<String> get _preparedSessionKeys =>
      _preparedBySession[_session] ??= <String>{};
  String get _sessionPreparationKey =>
      '${widget.schoolId}:${widget.isTeacher ? 'teachers' : 'employees'}';
  bool get _sessionCurrent => identical(_session, EmisApiClient.shared) &&
      AppCore.hasDropdownCatalogForSchool(widget.schoolId);
  Future<void> _pendingLiveSave = Future<void>.value();

  String _status = 'تهيئة قوائم EMIS...';
  double _progress = .05;
  String? _bridgeEntity;
  bool _phaseFinished = false;
  Timer? _phaseTimeout;
  final Map<String, List<Map<String, dynamic>>> _loaded = {};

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

  Future<void> _prepare() async {
    try {
      await AppCore.ensureLoaded();
      await AppCore.loadTeacherDropdownOptions(widget.schoolId);
      if (mounted) setState(() { _status = 'جاري تحديث القوائم الأساسية من EMIS...'; _progress = .12; });

      final failures = await EmisDropdownImporter.importForSchool(
        token: widget.token, schoolId: widget.schoolId, includeTransfers: false,
        onProgress: (completed, total) {
          if (mounted && _sessionCurrent && total > 0) {
            setState(() => _progress = .12 + (.48 * completed / total));
          }
        },
      );
      if (!mounted || !_sessionCurrent) return;
      _loaded
        ..clear()
        ..addAll(AppCore.getTeacherDropdownOptionsSnapshot());
      if (failures.isNotEmpty) {
        await EmisLoadingLog.record('تعذر تحديث بعض القوائم الأساسية: ${failures.length}.');
      }
      if (!mounted || !_sessionCurrent) return;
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
      await EmisLoadingLog.record('خطأ أثناء تهيئة قوائم الإدارة: ${error.runtimeType}');
      if (!mounted || !_sessionCurrent) return;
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
    if (!mounted || !_sessionCurrent) return;
    final accepted = <String, List<Map<String, dynamic>>>{};
    for (final entry in incoming.entries) {
      final safe = EmisOptions.filterSelectableLiveOptions(entry.value);
      if (safe.isEmpty) continue;
      final current = _loaded[entry.key] ?? AppCore.getDropdownOptions(entry.key);
      final merged = EmisOptions.mergeFieldLive(entry.key, current, safe);
      if (merged.isEmpty) continue;
      _loaded[entry.key] = merged;
      accepted[entry.key] = merged;
      if (entry.key == 'employmentStatus') {
        _loaded['status'] = List<Map<String, dynamic>>.from(merged);
        accepted['status'] = List<Map<String, dynamic>>.from(merged);
      }
    }
    if (accepted.isNotEmpty) {
      _pendingLiveSave = _pendingLiveSave.then((_) async {
        if (!_sessionCurrent) return;
        await AppCore.mergeLiveDropdownOptions(accepted);
      }).catchError((Object error) {
        debugPrint('تعذر حفظ قوائم النموذج: ${error.runtimeType}');
      });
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
    if (!mounted || !_sessionCurrent) return;
    _phaseTimeout?.cancel();
    await _pendingLiveSave;
    if (!mounted || !_sessionCurrent) return;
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
    if (!mounted || !_sessionCurrent) return;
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
            Text(_status, textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700, fontSize: 15)),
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
