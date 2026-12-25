import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'emis_http.dart' as http;

import 'app_core.dart';
import 'grade_report_export.dart';

class GradeSmartToolsCard extends StatefulWidget {
  final bool exportMode;
  final String token;
  final String schoolId;
  final String schoolName;
  final List<Map<String, dynamic>> stages;
  final Map<String, List<Map<String, dynamic>>> subjectsByStage;
  final Map<String, List<Map<String, dynamic>>> examsBySubject;

  const GradeSmartToolsCard({
    super.key,
    this.exportMode = false,
    required this.token,
    required this.schoolId,
    this.schoolName = '',
    required this.stages,
    required this.subjectsByStage,
    required this.examsBySubject,
  });

  @override
  State<GradeSmartToolsCard> createState() => _GradeSmartToolsCardState();
}

class _GradeSmartToolsCardState extends State<GradeSmartToolsCard>
    with SingleTickerProviderStateMixin {
  late List<Map<String, dynamic>> stages;
  late Map<String, List<Map<String, dynamic>>> subjectsByStage;
  late Map<String, List<Map<String, dynamic>>> examsBySubject;

  final Set<String> selectedTerms = {};
  final Set<String> selectedStages = {};
  final Set<String> selectedSubjects = {};

  bool loadingCatalog = false;
  bool allStagesAndSubjects = false;
  bool exemptionsEnabled = false;
  bool separateTerms = false;
  Set<String>? selectedRooms;
  final Map<String, List<Map<String, dynamic>>> _roomCache = {};
  GradeReportDesign selectedDesign = GradeReportDesign.classic;
  bool running = false;
  String? error;
  String status = 'تم استيراد بيانات الصفوف والمواد والفصول الدراسية مسبقاً.';

  late final AnimationController _ambientController;

  Map<String, String> get _headers => {
        'Authorization': widget.token.toLowerCase().startsWith('bearer ')
            ? widget.token
            : 'Bearer ${widget.token}',
        'Accept': 'application/json',
        'Content-Type': 'application/json',
      };

  dynamic _unwrap(dynamic value) =>
      value is Map && value['data'] != null ? value['data'] : value;

  List<Map<String, dynamic>> _maps(dynamic value) {
    final raw = _unwrap(value);
    if (raw is! List) return [];
    return [
      for (final item in raw)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  Future<dynamic> _get(String endpoint) async {
    final response = await http.get(
      Uri.parse('https://emis.moedu.gov.iq/api$endpoint'),
      headers: _headers,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'HTTP ${response.statusCode}: ${utf8.decode(response.bodyBytes)}',
      );
    }
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  String _id(Map<String, dynamic> x) =>
      '${x['value'] ?? x['id'] ?? x['stageId'] ?? ''}';

  String _label(Map<String, dynamic> x) =>
      '${x['displayName'] ?? x['label'] ?? x['name'] ?? x['text'] ?? x['labelAr'] ?? _id(x)}';

  @override
  void initState() {
    super.initState();
    _ambientController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..repeat();

    stages = [
      for (final stage in widget.stages) Map<String, dynamic>.from(stage),
    ];
    subjectsByStage = {
      for (final entry in widget.subjectsByStage.entries)
        entry.key: [
          for (final item in entry.value) Map<String, dynamic>.from(item),
        ],
    };
    examsBySubject = {
      for (final entry in widget.examsBySubject.entries)
        entry.key: [
          for (final item in entry.value) Map<String, dynamic>.from(item),
        ],
    };
  }

  @override
  void dispose() {
    _ambientController.dispose();
    super.dispose();
  }

  Future<void> _loadSubjectsForStages(Iterable<String> stageIds) async {
    final ids = stageIds.where((x) => x.isNotEmpty).toSet();
    if (ids.isEmpty) return;
    // المواد تُحمَّل مسبقاً أثناء LoadingDataScreen؛ لا طلبات إضافية هنا.
    for (final stageId in ids) {
      if (subjectsByStage.containsKey(stageId)) continue;
      subjectsByStage[stageId] = AppCore.getSessionSubjects(stageId);
    }
    if (mounted)
      setState(() {
        status = 'تم تحميل مواد الصفوف المختارة.';
      });
  }

  Future<void> _loadExamsForSubjects(Iterable<String> subjectKeys) async {
    for (final key in subjectKeys.toSet()) {
      if (examsBySubject.containsKey(key)) continue;
      final parts = key.split(':');
      if (parts.length != 2) continue;
      final stageId = parts[0], subjectId = parts[1];
      // الامتحانات تُحمَّل مسبقاً أثناء LoadingDataScreen.
      examsBySubject[key] = AppCore.getSessionExams(stageId, subjectId);
    }
    if (mounted) setState(() {});
  }

  List<Map<String, dynamic>> get _selectedStageSubjects {
    final seen = <String>{};
    final result = <Map<String, dynamic>>[];
    for (final stageId in selectedStages) {
      for (final subject in subjectsByStage[stageId] ?? const []) {
        final id = _id(subject);
        if (id.isNotEmpty && seen.add('$stageId:$id')) {
          result.add({...subject, '_stageId': stageId});
        }
      }
    }
    return result;
  }

  List<String> get _termLabels {
    final result = <String>[];
    final seen = <String>{};
    for (final exams in examsBySubject.values) {
      for (final exam in exams) {
        final label = _label(exam).trim();
        if (label.isNotEmpty && seen.add(label)) result.add(label);
      }
    }
    return result;
  }

  Future<void> _setAllStagesAndSubjects(bool enabled) async {
    selectedRooms = null;
    if (!enabled) {
      setState(() {
        allStagesAndSubjects = false;
        selectedStages.clear();
        selectedSubjects.clear();
        selectedTerms.clear();
      });
      return;
    }
    final ids = stages.map(_id).where((x) => x.isNotEmpty).toSet();
    setState(() {
      allStagesAndSubjects = true;
      selectedStages
        ..clear()
        ..addAll(ids);
    });
    await _loadSubjectsForStages(ids);
    final subjectKeys = <String>{
      for (final entry in subjectsByStage.entries)
        for (final subject in entry.value)
          if (_id(subject).isNotEmpty) '${entry.key}:${_id(subject)}',
    };
    setState(
      () => selectedSubjects
        ..clear()
        ..addAll(subjectKeys),
    );
    await _loadExamsForSubjects(subjectKeys);
  }

  Future<void> _chooseTerms() async {
    await _multiChoice(
      title: 'اختيار فصل أو عدة فصول من EMIS',
      items: _termLabels,
      selected: selectedTerms,
      allLabel: 'اختيار كل الفصول',
      onApply: (values) => setState(
        () => selectedTerms
          ..clear()
          ..addAll(values),
      ),
    );
  }

  Future<void> _chooseStages() async {
    final items = [for (final stage in stages) _label(stage)];
    final idsByLabel = <String, String>{
      for (final stage in stages) _label(stage): _id(stage),
    };
    final selectedLabels = <String>{
      for (final stage in stages)
        if (selectedStages.contains(_id(stage))) _label(stage),
    };

    await _multiChoice(
      title: 'اختيار الصف الدراسي',
      items: items,
      selected: selectedLabels,
      allLabel: 'اختيار كل الصفوف',
      onApply: (values) async {
        final ids =
            values.map((x) => idsByLabel[x]).whereType<String>().toSet();
        setState(() {
          selectedRooms = null;
          selectedStages
            ..clear()
            ..addAll(ids);
          selectedSubjects.removeWhere(
            (key) => !ids.contains(key.split(':').first),
          );
          selectedTerms.removeWhere((term) => !_termLabels.contains(term));
        });
        await _loadSubjectsForStages(ids);
      },
    );
  }

  Future<List<Map<String, dynamic>>> _roomsForSubject(String stageId, String subjectId) async {
    final key = '$stageId:$subjectId';
    if (_roomCache.containsKey(key)) return _roomCache[key]!;
    var rooms = AppCore.getSessionRooms(stageId, subjectId);
    if (rooms.isEmpty) {
      final raw = await _get(
        '/selectoption/getClassRooms?stageId=${Uri.encodeQueryComponent(stageId)}'
        '&schoolId=${Uri.encodeQueryComponent(widget.schoolId)}'
        '&subjectId=${Uri.encodeQueryComponent(subjectId)}',
      ).timeout(const Duration(seconds: 30));
      if (_unwrap(raw) is! List) {
        throw StateError('تعذر استيراد شعب الصف ${_stageLabel(stageId)}.');
      }
      rooms = _maps(raw);
    }
    _roomCache[key] = rooms;
    return rooms;
  }

  Future<void> _chooseRooms() async {
    if (running || loadingCatalog || selectedStages.isEmpty) return;
    setState(() { loadingCatalog = true; error = null; });
    final ids = <String, String>{};
    try {
      await _loadSubjectsForStages(selectedStages);
      for (final subject in _selectedStageSubjects) {
        final stageId = '${subject['_stageId']}';
        final rooms = await _roomsForSubject(stageId, _id(subject));
        for (final room in rooms) {
          final roomId = _id(room).trim();
          if (roomId.isEmpty) continue;
          ids['$stageId:$roomId'] = '${_stageLabel(stageId)} — ${_label(room)}';
        }
      }
      if (!mounted) return;
      if (ids.isEmpty) {
        _show('لا توجد شعب متاحة للصفوف المختارة.', Colors.orange);
        return;
      }
    } catch (_) {
      if (mounted) _show('تعذر تحميل الشعب من EMIS. أعد المحاولة.', Colors.red);
      return;
    } finally {
      if (mounted) setState(() => loadingCatalog = false);
    }
    if (!mounted) return;
    final labels = <String, String>{};
    for (final entry in ids.entries) {
      var label = entry.value;
      if (labels.containsKey(label)) label = '$label (${entry.key})';
      labels[label] = entry.key;
    }
    await _multiChoice(
      title: 'اختيار شعبة أو عدة شعب',
      items: labels.keys.toList(),
      selected: labels.entries.where((e) =>
          selectedRooms == null || selectedRooms!.contains(e.value)).map((e) => e.key).toSet(),
      allLabel: 'اختيار كل الشعب',
      onApply: (values) => setState(() {
        selectedRooms = values.map((v) => labels[v]!).toSet();
      }),
    );
  }

  Future<void> _chooseSubjects() async {
    final entries = _selectedStageSubjects;
    final labels = <String>[];
    final idsByLabel = <String, String>{};
    for (final subject in entries) {
      final stageId = '${subject['_stageId']}';
      final id = _id(subject);
      final label = '${_label(subject)} — ${_stageLabel(stageId)}';
      labels.add(label);
      idsByLabel[label] = '$stageId:$id';
    }
    final selectedLabels = <String>{
      for (final entry in idsByLabel.entries)
        if (selectedSubjects.contains(entry.value)) entry.key,
    };

    await _multiChoice(
      title: 'اختيار مادة دراسية أو عدة مواد',
      items: labels,
      selected: selectedLabels,
      allLabel: 'اختيار كل المواد',
      onApply: (values) async {
        final keys =
            values.map((x) => idsByLabel[x]).whereType<String>().toSet();
        setState(() {
          selectedSubjects
            ..clear()
            ..addAll(keys);
          selectedTerms.removeWhere((term) => !_termLabels.contains(term));
        });
        await _loadExamsForSubjects(keys);
      },
    );
  }

  String _stageLabel(String id) {
    for (final stage in stages) {
      if (_id(stage) == id) return _label(stage);
    }
    return id;
  }

  Future<void> _multiChoice({
    required String title,
    required List<String> items,
    required Set<String> selected,
    required String allLabel,
    required ValueChanged<Set<String>> onApply,
  }) async {
    final temp = {...selected};
    final isDark = AppCore.themeNotifier.value == ThemeMode.dark;

    final result = await showDialog<Set<String>>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialog) {
            final all = items.isNotEmpty && temp.length == items.length;
            return Directionality(
              textDirection: TextDirection.rtl,
              child: AlertDialog(
                backgroundColor:
                    isDark ? const Color(0xFF141829) : const Color(0xFFFFFFFF),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                  side: BorderSide(
                    color: const Color(0xFF3B82F6).withOpacity(0.45),
                    width: 1.5,
                  ),
                ),
                title: Text(
                  title,
                  style: TextStyle(fontFamily: 'Cairo', 
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                    fontWeight: FontWeight.w900,
                  ),
                ),
                content: SizedBox(
                  width: double.maxFinite,
                  height: 420,
                  child: Column(
                    children: [
                      CheckboxListTile(
                        value: all,
                        activeColor: const Color(0xFF3B82F6),
                        title: Text(
                          allLabel,
                          style: TextStyle(fontFamily: 'Cairo', 
                            fontWeight: FontWeight.bold,
                            color:
                                isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        onChanged: items.isEmpty
                            ? null
                            : (v) => setDialog(() {
                                  temp.clear();
                                  if (v == true) temp.addAll(items);
                                }),
                      ),
                      const Divider(),
                      Expanded(
                        child: ListView.builder(
                          itemCount: items.length,
                          itemBuilder: (_, index) {
                            final item = items[index];
                            return CheckboxListTile(
                              dense: true,
                              activeColor: const Color(0xFF3B82F6),
                              value: temp.contains(item),
                              title: Text(
                                item,
                                style: TextStyle(fontFamily: 'Cairo', 
                                  fontWeight: FontWeight.w800,
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF0F172A),
                                ),
                              ),
                              onChanged: (v) => setDialog(() {
                                if (v == true) {
                                  temp.add(item);
                                } else {
                                  temp.remove(item);
                                }
                              }),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(
                      'إلغاء',
                      style: TextStyle(fontFamily: 'Cairo', 
                        color: isDark
                            ? const Color(0xFFD9DFEF)
                            : const Color(0xFF475569),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF3B82F6),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () => Navigator.pop(ctx, temp),
                    child: const Text(
                      'اعتماد الاختيار',
                      style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    if (result != null) onApply(result);
  }

  Future<void> _export() async {
    if (running) return;
    if (selectedTerms.isEmpty || selectedStages.isEmpty || selectedSubjects.isEmpty) {
      _show('اختر الصفوف والمواد والفصول أولاً.', Colors.orange);
      return;
    }
    final terms = _termLabels.where(selectedTerms.contains).toList();
    final allStageSubjects = _selectedStageSubjects;
    final subjects = allStageSubjects.where((s) =>
        selectedSubjects.contains('${s['_stageId']}:${_id(s)}')).toList();
    final enableExemptions = exemptionsEnabled;
    final split = separateTerms;
    final roomFilter = selectedRooms == null ? null : Set<String>.from(selectedRooms!);
    if (roomFilter != null && roomFilter.isEmpty) {
      _show('اختر شعبة واحدة على الأقل.', Colors.orange);
      return;
    }
    final design = selectedDesign;
    final needsExemptions = enableExemptions &&
        terms.any(GradeReportExport.isFirstRound);
    if (terms.isEmpty || subjects.isEmpty) {
      _show('لا توجد مواد أو فصول مطابقة للاختيارات.', Colors.orange);
      return;
    }
    setState(() {
      running = true;
      error = null;
      status = 'جاري استيراد الشعب والدرجات من EMIS...';
    });
    try {
      final classrooms = <String, GradeReportClassroom>{};
      final subjectsForStage = <String, Map<String, String>>{};
      for (final subject in subjects) {
        final stageId = '${subject['_stageId']}';
        subjectsForStage.putIfAbsent(stageId, () => {})[_id(subject)] =
            _label(subject);
      }
      final annualSubjectsForStage = <String, Set<String>>{};
      final extraSubjects = <Map<String, dynamic>>[];
      if (needsExemptions || design.showsAverage) {
        for (final subject in allStageSubjects) {
          final stageId = '${subject['_stageId']}';
          if (!subjectsForStage.containsKey(stageId) ||
              (!design.showsAverage && GradeReportExport.isMinisterialStage(_stageLabel(stageId)))) {
            continue;
          }
          final subjectId = _id(subject);
          annualSubjectsForStage.putIfAbsent(stageId, () => {}).add(subjectId);
          if (!subjectsForStage[stageId]!.containsKey(subjectId)) {
            extraSubjects.add(subject);
          }
        }
      }
      // Selected subjects first, then read annual grades for other subjects.
      // Extra subjects may enrich existing students but never add rows/sheets.
      for (final subject in [...subjects, ...extraSubjects]) {
        if (!mounted) return;
        final stageId = '${subject['_stageId']}';
        final subjectId = _id(subject);
        final isSelected = subjectsForStage[stageId]!.containsKey(subjectId);
        final needAnnual = annualSubjectsForStage[stageId]?.contains(subjectId) == true;
        var exams = examsBySubject['$stageId:$subjectId'] ??
            AppCore.getSessionExams(stageId, subjectId);
        if (needAnnual && !exams.any((e) => GradeReportExport.isAnnualTerm(_label(e)))) {
          final rawExams = await _get(
            '/examscore/getexamsformarks?schoolId=${Uri.encodeQueryComponent(widget.schoolId)}'
            '&stageId=${Uri.encodeQueryComponent(stageId)}'
            '&subjectId=${Uri.encodeQueryComponent(subjectId)}',
          ).timeout(const Duration(seconds: 60));
          final data = _unwrap(rawExams);
          final examSource = data is Map
              ? data['exams'] ?? data['items'] ?? data['results']
              : data;
          final fetched = _maps(examSource);
          if (fetched.isNotEmpty) exams = fetched;
        }
        final wanted = isSelected
            ? exams.where((e) => terms.contains(_label(e).trim())).toList()
            : <Map<String, dynamic>>[];
        final annualExams = needAnnual
            ? exams.where((e) => GradeReportExport.isAnnualTerm(_label(e))).toList()
            : <Map<String, dynamic>>[];
        // Missing annual metadata means general exemption cannot be proven.
        if (!isSelected && annualExams.isEmpty) continue;
        // Same per-subject room catalog and classroomId filter as GradeEntryScreen.
        final rooms = await _roomsForSubject(stageId, subjectId);
        if (rooms.isEmpty) {
          if (!isSelected) continue;
          throw StateError('لا توجد شعب متاحة للمادة ${_label(subject)} / ${_stageLabel(stageId)}.');
        }
        final seenRooms = <String>{};
        for (final room in rooms) {
          if (!mounted) return;
          final roomId = _id(room).trim();
          if (roomId.isEmpty) {
            throw StateError('معرف الشعبة غير موجود في بيانات EMIS.');
          }
          if (!seenRooms.add(roomId)) continue;
          final key = '$stageId:$roomId';
          if (roomFilter != null && !roomFilter.contains(key)) continue;
          if (!isSelected && !classrooms.containsKey(key)) continue;
          final group = classrooms.putIfAbsent(key, () => GradeReportClassroom(
            stage: _stageLabel(stageId),
            room: _label(room),
            subjects: Map<String, String>.from(subjectsForStage[stageId]!),
            annualSubjectIds: annualSubjectsForStage[stageId] ?? <String>{},
          ));
          setState(() => status = 'جاري استيراد ${group.stage} / ${group.room} / ${_label(subject)}...');
          final raw = await _get(
            '/examscore/getstudentswithgrades?schoolId=${Uri.encodeQueryComponent(widget.schoolId)}'
            '&stageId=${Uri.encodeQueryComponent(stageId)}'
            '&subjectId=${Uri.encodeQueryComponent(subjectId)}'
            '&classroomId=${Uri.encodeQueryComponent(roomId)}',
          ).timeout(const Duration(seconds: 60));
          if (_unwrap(raw) is! List) {
            throw StateError('استجابة الدرجات غير متوقعة للشعبة ${group.room}.');
          }
          for (final student in _maps(raw)) {
            final studentId = (student['id'] ?? student['studentId'] ?? '').toString().trim();
            if (studentId.isEmpty) {
              throw StateError('معرف طالب مفقود في بيانات الشعبة ${group.room}.');
            }
            if (!isSelected && !group.students.containsKey(studentId)) continue;
            final name = GradeReportExport.studentName(student);
            final record = group.students.putIfAbsent(studentId, () =>
                GradeReportStudent(studentId, name.isEmpty ? 'طالب ($studentId)' : name));
            if (isSelected) {
              final values = record.gradesBySubject.putIfAbsent(subjectId, () => {});
              for (final exam in wanted) {
                final label = _label(exam).trim();
                values[label] = GradeReportExport.gradeValue(student, exam, exams);
              }
            }
            // Ambiguous annual columns are not guessed.
            if (annualExams.length == 1) {
              record.annualGrades[subjectId] =
                  GradeReportExport.gradeValue(student, annualExams.single, exams);
            }
          }
        }
      }
      if (!mounted) return;
      final groups = classrooms.values.toList();
      final count = groups.fold<int>(0, (sum, group) => sum + group.students.length);
      if (count == 0) {
        setState(() => status = 'لا توجد سجلات مطابقة للاختيارات.');
        return;
      }
      setState(() => status = 'جاري إنشاء ملف Excel (${groups.length} شعبة)...');
      final year = AppCore.sessionActiveAcademicYear;
      final academicYear = year.length == 1
          ? (year.single['displayName'] ?? year.single['label'] ??
              year.single['name'] ?? year.single['text'] ?? '').toString()
          : '';
      String principalName = '';
      setState(() => status = 'جاري استيراد اسم مدير المدرسة من EMIS...');
      try {
        final school = _unwrap(await _get(
          '/school/getschoolinformation/${Uri.encodeComponent(widget.schoolId)}',
        ).timeout(const Duration(seconds: 20)));
        if (school is Map) {
          principalName = GradeReportExport.principalFromSchoolInformation(school);
        }
      } catch (_) {
        // Export grades even if the school information endpoint is unavailable.
      }
      if (!mounted) return;
      final batches = split ? terms.map((term) => [term]).toList() : [terms];
      var savedCount = 0;
      for (final batch in batches) {
        if (!mounted) return;
        setState(() => status = split
            ? 'جاري حفظ الفصل ${savedCount + 1} من ${batches.length}: ${batch.single}'
            : 'جاري حفظ كشف الدرجات...');
        try {
          final saved = await GradeReportExport.save(groups, batch,
            horizontalSubjects: split, exemptionsEnabled: enableExemptions, design: design,
            schoolName: widget.schoolName, academicYear: academicYear, principalName: principalName);
          if (!saved) break;
          savedCount++;
        } catch (_) {
          if (savedCount == 0) rethrow;
          if (!mounted) return;
          setState(() => status = 'تم حفظ $savedCount من ${batches.length} ملفات؛ تعذر حفظ البقية.');
          _show(status, Colors.orange);
          return;
        }
      }
      if (!mounted) return;
      setState(() => status = savedCount == batches.length
          ? 'تم حفظ $savedCount ملف Excel ($count طالب / ${groups.length} شعبة).'
          : 'تم حفظ $savedCount من ${batches.length} ملفات؛ ألغي حفظ البقية.');
      if (savedCount > 0) {
        _show(principalName.isEmpty
            ? '$status اسم مدير المدرسة غير متوفر في EMIS.'
            : status, savedCount == batches.length && principalName.isNotEmpty
                ? Colors.green : Colors.orange);
      }
    } on StateError catch (e) {
      if (!mounted) return;
      setState(() {
        status = 'تعذر تنزيل كشف الدرجات.';
        error = e.message.toString();
      });
      _show(status, Colors.red);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        status = 'تعذر تنزيل كشف الدرجات.';
        error = 'تحقق من الاتصال بـ EMIS ومن إمكانية حفظ الملف ثم أعد المحاولة.';
      });
      _show(status, Colors.red);
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  Future<void> _run(bool ignore) async {
    if (selectedTerms.isEmpty ||
        selectedStages.isEmpty ||
        selectedSubjects.isEmpty) {
      _show('اختر الصفوف والمواد والفصول أولاً.', Colors.orange);
      return;
    }

    final selectedSubjectsData = <Map<String, dynamic>>[];
    for (final subject in _selectedStageSubjects) {
      final stageId = '${subject['_stageId']}';
      final subjectId = _id(subject);
      if (selectedSubjects.contains('$stageId:$subjectId')) {
        selectedSubjectsData.add(subject);
      }
    }

    final isDark = AppCore.themeNotifier.value == ThemeMode.dark;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor:
              isDark ? const Color(0xFF141829) : const Color(0xFFFFFFFF),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(
              color: const Color(0xFF3B82F6).withOpacity(0.45),
              width: 1.5,
            ),
          ),
          title: Text(
            ignore ? 'إهمال الامتحان' : 'إلغاء إهمال الامتحان',
            style: TextStyle(fontFamily: 'Cairo', 
              color: isDark ? Colors.white : const Color(0xFF0F172A),
              fontWeight: FontWeight.w900,
            ),
          ),
          content: Text(
            'سيتم ${ignore ? 'إهمال' : 'إلغاء إهمال'} الفصول المحددة '
            'لـ ${selectedSubjectsData.length} اختيار مادة/صف. '
            'سيتم تنفيذ العملية على طلاب الصف للمادة كما يفعل EMIS.',
            style: TextStyle(fontFamily: 'Cairo', 
              color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
              height: 1.45,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(
                'إلغاء',
                style: TextStyle(fontFamily: 'Cairo', 
                  color: isDark
                      ? const Color(0xFFD9DFEF)
                      : const Color(0xFF475569),
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF3B82F6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text(
                'تنفيذ',
                style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;

    setState(() {
      running = true;
      error = null;
      status = 'جاري تنفيذ العملية على EMIS...';
    });

    int ok = 0;
    int failed = 0;
    final failures = <String>[];

    try {
      for (final subject in selectedSubjectsData) {
        final stageId = '${subject['_stageId']}';
        final subjectId = _id(subject);
        final exams = examsBySubject['$stageId:$subjectId'] ?? [];

        final wantedExams = exams
            .where((exam) => selectedTerms.contains(_label(exam)))
            .toList();
        if (wantedExams.isEmpty) continue;

        final studentsRaw = await _get(
          '/examscore/getstudentswithgrades?schoolId=${widget.schoolId}'
          '&stageId=$stageId&subjectId=$subjectId',
        );
        final students = _maps(studentsRaw);
        final ids = students
            .map((s) => int.tryParse('${s['id']}'))
            .whereType<int>()
            .toSet()
            .toList();
        if (ids.isEmpty) {
          failures.add(
            '${_stageLabel(stageId)} / ${_label(subject)}: لا يوجد طلاب',
          );
          continue;
        }

        for (final exam in wantedExams) {
          if (ignore && exam['isIgnorable'] == false) {
            failures.add('${_label(exam)}: EMIS يعتبره غير قابل للإهمال');
            continue;
          }
          final endpoint = ignore
              ? '/examscore/ignoreexamgrade'
              : '/examScore/unignoreexamgrade';
          final response = await http.post(
            Uri.parse('https://emis.moedu.gov.iq/api$endpoint'),
            headers: _headers,
            body: jsonEncode({
              'examId': int.tryParse(_id(exam)),
              'studentIds': ids,
            }),
          );
          if (response.statusCode >= 200 && response.statusCode < 300) {
            ok++;
          } else {
            failed++;
            failures.add(
              '${_stageLabel(stageId)} / ${_label(subject)} / ${_label(exam)}: '
              'HTTP ${response.statusCode} ${utf8.decode(response.bodyBytes)}',
            );
          }
        }
      }

      if (!mounted) return;
      setState(() {
        status = 'اكتملت العملية: نجاح $ok — فشل $failed';
      });
      final details = failures.isEmpty ? '' : '\n${failures.first}';
      _show(
        'تم ${ignore ? 'إهمال' : 'إلغاء إهمال'} $ok عملية${failed == 0 ? '' : ' — فشل $failed'}$details',
        failed == 0 ? const Color(0xFF10B981) : const Color(0xFFF97316),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => error = '$e');
      _show('فشلت العملية: $e', const Color(0xFFEF4444));
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  void _show(String message, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold),
        ),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget _buildAmbientGlow({required Color color, required double size}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: AppCore.isWindows
            ? null
            : RadialGradient(colors: [color, color.withOpacity(0.0)]),
        color: AppCore.isWindows
            ? AppCore.windowsGradientFallback(
                RadialGradient(colors: [color, color.withOpacity(0.0)]),
              )
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppCore.themeNotifier,
      builder: (context, mode, child) {
        final isDark = mode == ThemeMode.dark;
        final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
        final mutedColor =
            isDark ? const Color(0xFFD9DFEF) : const Color(0xFF475569);

        const blueNeon = Color(0xFF3B82F6);
        const emeraldNeon = Color(0xFF10B981);
        const purpleNeon = Color(0xFFA855F7);
        const goldNeon = Color(0xFFF59E0B);
        const redNeon = Color(0xFFEF4444);

        return Directionality(
          textDirection: TextDirection.rtl,
          child: Stack(
            children: [
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: _ambientController,
                  builder: (context, _) {
                    final shift =
                        math.sin(_ambientController.value * 2 * math.pi) * 20;
                    return Stack(
                      children: [
                        Positioned(
                          top: -50 + shift,
                          right: -50,
                          child: _buildAmbientGlow(
                            color: isDark
                                ? blueNeon.withOpacity(0.18)
                                : purpleNeon.withOpacity(0.12),
                            size: 250,
                          ),
                        ),
                        Positioned(
                          top: 240 - shift,
                          left: -70,
                          child: _buildAmbientGlow(
                            color: isDark
                                ? purpleNeon.withOpacity(0.15)
                                : goldNeon.withOpacity(0.12),
                            size: 270,
                          ),
                        ),
                        Positioned(
                          bottom: -60 + shift,
                          right: 20,
                          child: _buildAmbientGlow(
                            color: isDark
                                ? emeraldNeon.withOpacity(0.12)
                                : purpleNeon.withOpacity(0.10),
                            size: 230,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              Card(
                elevation: 0,
                color: isDark
                    ? const Color(0xFF141829).withOpacity(0.95)
                    : Colors.white.withOpacity(0.96),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(26),
                  side: BorderSide(
                    color: blueNeon.withOpacity(isDark ? 0.45 : 0.30),
                    width: 1.4,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: blueNeon.withOpacity(0.15),
                            ),
                            child: const Icon(
                              Icons.auto_awesome_rounded,
                              color: blueNeon,
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.exportMode ? 'تنزيل الدرجات Excel' : 'الإهمال وإلغاء الإهمال',
                                  style: TextStyle(fontFamily: 'Cairo', 
                                    fontSize: 17.5,
                                    fontWeight: FontWeight.w900,
                                    color: textColor,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  widget.exportMode
                                      ? 'اختر الصفوف والمواد والفصول لتنزيل ملف Excel بورقة مستقلة لكل شعبة.'
                                      : 'إهمال أو إلغاء إهمال الامتحانات مباشرة وفق بيانات EMIS.',
                                  style: TextStyle(fontFamily: 'Cairo', 
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                    color: mutedColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (loadingCatalog)
                            const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: blueNeon,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        status,
                        style: TextStyle(fontFamily: 'Cairo', 
                          fontWeight: FontWeight.w700,
                          color: mutedColor,
                          fontSize: 12,
                        ),
                      ),
                      if (error != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          error!,
                          style: const TextStyle(fontFamily: 'Cairo', 
                            fontWeight: FontWeight.bold,
                            color: redNeon,
                            fontSize: 12,
                          ),
                        ),
                      ],
                      if (widget.exportMode) ...[
                        const SizedBox(height: 10),
                        Card(
                          elevation: 0,
                          child: CheckboxListTile(
                            value: exemptionsEnabled,
                            onChanged: running ? null : (v) =>
                                setState(() => exemptionsEnabled = v == true),
                            controlAffinity: ListTileControlAffinity.leading,
                            activeColor: blueNeon,
                            title: const Text('المدرسة مشمولة بالاعفاء العام والفردي',
                              style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold)),
                            subtitle: const Text(
                              'عند التأشير تطبق قواعد الإعفاء العام والفردي باستثناء الصفين الثالث والسادس.',
                            ),
                          ),
                        ),
                        Card(
                          elevation: 0,
                          child: CheckboxListTile(
                            value: separateTerms,
                            onChanged: running ? null : (v) =>
                                setState(() => separateTerms = v == true),
                            controlAffinity: ListTileControlAffinity.leading,
                            activeColor: blueNeon,
                            title: const Text('فصل الفصول الدراسية',
                              style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold)),
                            subtitle: const Text('ملف مستقل لكل فصل، والمواد أعمدة أفقية وصف واحد لكل طالب.'),
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      _choiceButton(
                        label: 'الصف الدراسي',
                        value: selectedStages.isEmpty
                            ? 'اختر صفاً أو عدة صفوف'
                            : selectedStages.map(_stageLabel).join('، '),
                        icon: Icons.school_rounded,
                        enabled: !running && !loadingCatalog && stages.isNotEmpty,
                        isDark: isDark,
                        textColor: textColor,
                        onTap: _chooseStages,
                      ),
                      if (widget.exportMode) ...[
                        const SizedBox(height: 10),
                        _choiceButton(
                          label: 'الشعبة الدراسية',
                          value: selectedRooms == null ? 'كل الشعب (افتراضي)' :
                            selectedRooms!.isEmpty ? 'اختر شعبة أو عدة شعب' : '${selectedRooms!.length} شعبة مختارة',
                          icon: Icons.groups_rounded,
                          enabled: !running && !loadingCatalog && selectedStages.isNotEmpty,
                          isDark: isDark, textColor: textColor,
                          onTap: _chooseRooms,
                        ),
                      ],
                      const SizedBox(height: 10),
                      _choiceButton(
                        label: 'المادة الدراسية',
                        value: selectedSubjects.isEmpty
                            ? 'اختر مادة أو عدة مواد'
                            : '${selectedSubjects.length} مادة/صف',
                        icon: Icons.menu_book_rounded,
                        enabled: !running && selectedStages.isNotEmpty,
                        isDark: isDark,
                        textColor: textColor,
                        onTap: _chooseSubjects,
                      ),
                      const SizedBox(height: 8),
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF0B0E1A).withOpacity(0.68)
                              : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: blueNeon.withOpacity(isDark ? 0.35 : 0.25),
                            width: 1.2,
                          ),
                        ),
                        child: CheckboxListTile(
                          dense: true,
                          activeColor: blueNeon,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: allStagesAndSubjects,
                          onChanged: running || loadingCatalog
                              ? null
                              : (v) => _setAllStagesAndSubjects(v == true),
                          title: Text(
                            widget.exportMode ? 'اختيار جميع الصفوف والمواد الدراسية' : 'تطبيق العملية على جميع الصفوف والمواد الدراسية',
                            style: TextStyle(fontFamily: 'Cairo', 
                              fontWeight: FontWeight.w900,
                              fontSize: 13,
                              color: textColor,
                            ),
                          ),
                          subtitle: Text(
                            'عند التفعيل لن تحتاج لاختيار الصفوف والمواد يدوياً.',
                            style: TextStyle(fontFamily: 'Cairo', 
                              fontWeight: FontWeight.w700,
                              fontSize: 11.5,
                              color: mutedColor,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      _choiceButton(
                        label: 'الفصول',
                        value: selectedTerms.isEmpty
                            ? 'اختر فصلاً أو عدة فصول'
                            : selectedTerms.join('، '),
                        icon: Icons.event_note_rounded,
                        enabled: !running && !loadingCatalog && _termLabels.isNotEmpty,
                        isDark: isDark,
                        textColor: textColor,
                        onTap: _chooseTerms,
                      ),
                      if (widget.exportMode) ...[
                        const SizedBox(height: 14),
                        Text('تصميم كشف الدرجات', style: TextStyle(fontFamily: 'Cairo', 
                          fontWeight: FontWeight.w900, color: textColor)),
                        const SizedBox(height: 6),
                        for (final design in GradeReportDesign.values)
                          Card(
                            elevation: 0,
                            child: RadioListTile<GradeReportDesign>(
                              value: design,
                              groupValue: selectedDesign,
                              onChanged: running ? null : (value) {
                                if (value != null) setState(() => selectedDesign = value);
                              },
                              activeColor: Color(design.accent),
                              title: Text(design.label, style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold)),
                              subtitle: Text(design.description),
                              secondary: SizedBox(
                                width: 88, height: 46,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    border: Border.all(color: Color(design.accent)),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.all(3),
                                    child: Image.asset(design.frameAsset,
                                      fit: BoxFit.contain, cacheWidth: 300,
                                      errorBuilder: (_, __, ___) => Icon(
                                        Icons.table_chart_rounded, color: Color(design.accent)),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),

                      ],
                      const SizedBox(height: 16),
                      if (widget.exportMode)
                        FilledButton.icon(
                          onPressed: running ? null : _export,
                          icon: const Icon(Icons.table_chart_rounded),
                          label: const Text('تنزيل Excel'),
                        )
                      else
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: running ? null : () => _run(true),
                              icon: const Icon(
                                Icons.visibility_off_rounded,
                                size: 18,
                              ),
                              label: const Text(
                                'إهمال الامتحان',
                                style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900),
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: redNeon,
                                side: BorderSide(
                                  color: redNeon.withOpacity(0.5),
                                ),
                                minimumSize: const Size.fromHeight(50),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: running ? null : () => _run(false),
                              icon: const Icon(
                                Icons.visibility_rounded,
                                size: 18,
                              ),
                              label: const Text(
                                'إلغاء الإهمال',
                                style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900),
                              ),
                              style: FilledButton.styleFrom(
                                backgroundColor: blueNeon,
                                minimumSize: const Size.fromHeight(50),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (running) ...[
                        const SizedBox(height: 12),
                        const LinearProgressIndicator(
                          minHeight: 4,
                          color: blueNeon,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _choiceButton({
    required String label,
    required String value,
    required IconData icon,
    required bool enabled,
    required bool isDark,
    required Color textColor,
    required VoidCallback onTap,
  }) {
    const blueNeon = Color(0xFF3B82F6);
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: enabled
              ? (isDark
                  ? const Color(0xFF0B0E1A).withOpacity(0.68)
                  : const Color(0xFFF1F5F9))
              : Colors.grey.withOpacity(.08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: blueNeon.withOpacity(isDark ? 0.35 : 0.25),
            width: 1.2,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, color: blueNeon, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(fontFamily: 'Cairo', 
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      color: isDark
                          ? const Color(0xFFD9DFEF)
                          : const Color(0xFF475569),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    value,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontFamily: 'Cairo', 
                      fontWeight: FontWeight.w900,
                      fontSize: 13.5,
                      color: textColor,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_drop_down_rounded,
              color: isDark ? Colors.white70 : Colors.black54,
            ),
          ],
        ),
      ),
    );
  }
}
