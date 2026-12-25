import 'emis_page_design.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'emis_http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_core.dart';

class OptionalSubjectsScreen extends StatefulWidget {
  final String token;
  final String schoolId;
  final String schoolName;

  const OptionalSubjectsScreen({
    super.key,
    required this.token,
    required this.schoolId,
    required this.schoolName,
  });

  @override
  State<OptionalSubjectsScreen> createState() => _OptionalSubjectsScreenState();
}

class _OptionalSubjectsScreenState extends State<OptionalSubjectsScreen> {
  static const String _baseUrl = 'https://emis.moedu.gov.iq/api';

  final Set<int> _selectedIds = <int>{};
  List<Map<String, dynamic>> _stages = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _subjects = <Map<String, dynamic>>[];
  String? _stageId;
  int? _academicYearId;
  bool _loadingStages = true;
  bool _loadingSubjects = false;
  bool _saving = false;
  int _activeTab = 0;
  String? _error;
  List<Map<String, dynamic>> get _enabledSubjects => _subjects.where((s) => _selectedIds.contains(_subjectValue(s))).toList();
  List<Map<String, dynamic>> get _disabledSubjects => _subjects.where((s) => !_selectedIds.contains(_subjectValue(s))).toList();
  List<Map<String, dynamic>> get _visibleSubjects => _activeTab == 0 ? _enabledSubjects : _disabledSubjects;
  String get _subjectCacheKey => 'emis_optional_subject_catalog_v1_${widget.schoolId}_${_stageId ?? ''}';

  Map<String, String> get _headers => <String, String>{
        'Authorization': widget.token,
        'Accept': 'application/json',
        'Content-Type': 'application/json',
      };

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$_baseUrl/$path').replace(queryParameters: query);

  dynamic _decode(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('استجابة EMIS: ${response.statusCode}');
    }
    if (response.body.trim().isEmpty) return null;
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  int? _intValue(dynamic value) => int.tryParse(value?.toString() ?? '');
  dynamic _unwrap(dynamic value) {
    for (var depth = 0; depth < 5; depth++) {
      if (value is Map && value['data'] != null) {
        value = value['data'];
        continue;
      }
      if (value is Map && value['result'] != null) {
        value = value['result'];
        continue;
      }
      break;
    }
    return value;
  }

  List<Map<String, dynamic>> _maps(dynamic raw) {
    dynamic value = _unwrap(raw);
    const keys = <String>[
      'data', 'items', 'result', 'results', 'records', 'value',
      'stages', 'subjects', 'list',
    ];
    for (var depth = 0; depth < 4 && value is Map; depth++) {
      dynamic next;
      for (final key in keys) {
        if (value[key] is List || value[key] is Map) {
          next = value[key];
          break;
        }
      }
      if (next == null) {
        for (final candidate in value.values) {
          if (candidate is List) {
            next = candidate;
            break;
          }
        }
      }
      if (next == null) break;
      value = next;
    }
    if (value is! List) return <Map<String, dynamic>>[];
    return value
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  int? _stageValue(Map<String, dynamic> stage) =>
      _intValue(stage['value'] ?? stage['id'] ?? stage['stageId'] ?? stage['stageID']);

  int? _subjectValue(Map<String, dynamic> subject) =>
      _intValue(subject['id'] ?? subject['subjectId'] ?? subject['value']);

  String _stageLabel(Map<String, dynamic> stage) =>
      (stage['displayName'] ?? stage['name'] ?? stage['label'] ??
              stage['stageName'] ?? _stageValue(stage)?.toString() ?? '')
          .toString();

  String _subjectLabel(Map<String, dynamic> subject) =>
      (subject['name'] ?? subject['subjectName'] ??
              subject['displayName'] ?? subject['title'] ?? 'مادة بدون اسم')
          .toString();


  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _loadingStages = true;
      _error = null;
    });
    try {
      await AppCore.ensureLoaded();
      await AppCore.loadTeacherDropdownOptions(widget.schoolId);
      final schoolResponse = await http.get(
        _uri('school/getschool/${Uri.encodeComponent(widget.schoolId)}'),
        headers: _headers,
      );
      final school = _unwrap(_decode(schoolResponse));
      if (school is! Map) throw Exception('تعذر قراءة بيانات المدرسة');
      final academicYear = _intValue(school['startedOnAcademicYearId']);
      if (academicYear == null) {
        throw Exception('لم يتم العثور على السنة الدراسية الفعالة للمدرسة');
      }
      _academicYearId = academicYear;

      // Use the school-scoped stage catalog used by EMIS student records,
      // rather than every stage belonging to the school's broad classification.
      final stageResponses = await Future.wait<http.Response>([
        http.get(
          _uri('selectoption/getAvailableStagesForStudent',
              <String, String>{'schoolId': widget.schoolId}),
          headers: _headers,
        ),
        http.get(
          _uri('selectoption/getschoolstages/${Uri.encodeComponent(widget.schoolId)}'),
          headers: _headers,
        ),
      ]);
      final availableStages = _maps(_decode(stageResponses[0]));
      final schoolStages = _maps(_decode(stageResponses[1]));
      _stages = (availableStages.isNotEmpty ? availableStages : schoolStages)
          .where((item) => _stageValue(item) != null)
          .toList();
      if (_stages.isEmpty) {
        throw Exception('لم يعثر EMIS على صفوف دراسية مرتبطة بهذه المدرسة');
      }
      _stageId = _stageValue(_stages.first)!.toString();
      if (mounted) setState(() => _loadingStages = false);
      await _loadStageSubjects();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingStages = false;
        _error = 'تعذر تحميل بيانات المواد الاختيارية: $error';
      });
    }
  }

  Future<void> _loadStageSubjects() async {
    final stageId = _stageId;
    final yearId = _academicYearId;
    if (stageId == null || yearId == null) return;
    setState(() {
      _loadingSubjects = true;
      _error = null;
      _subjects = <Map<String, dynamic>>[];
      _selectedIds.clear();
    });
    try {
      final results = await Future.wait<http.Response>([
        // This endpoint returns the full list of subjects assigned to this
        // school and stage, not only subjects already configured as optional.
        http.get(
          _uri('subject/getsubjectsselect', <String, String>{
            'stageId': stageId,
            'schoolId': widget.schoolId,
          }),
          headers: _headers,
        ),
        http.get(
          _uri('SchoolOptionalSubjectSelection/getall', <String, String>{
            'schoolId': widget.schoolId,
            'stageId': stageId,
            'academicYearId': yearId.toString(),
          }),
          headers: _headers,
        ),
      ]);
      final fetchedSubjects = _maps(_decode(results[0]))
          .where((item) => _subjectValue(item) != null).toList();
      final exclusions = _maps(_decode(results[1]));
      final excludedIds = exclusions
          .map((item) => _intValue(item['subjectId'] ?? item['id']))
          .whereType<int>().toSet();
      final prefs = await SharedPreferences.getInstance();
      List<Map<String, dynamic>> cachedSubjects = <Map<String, dynamic>>[];
      final cachedRaw = prefs.getString(_subjectCacheKey);
      if (cachedRaw != null && cachedRaw.isNotEmpty) {
        try { cachedSubjects = _maps(jsonDecode(cachedRaw)); } catch (_) {}
      }
      final sessionSubjects = AppCore.sessionSubjectsByStage[stageId] ??
          const <Map<String, dynamic>>[];
      final merged = <int, Map<String, dynamic>>{};
      for (final subject in [...sessionSubjects, ...cachedSubjects, ...fetchedSubjects]) {
        final id = _subjectValue(subject);
        if (id != null) merged[id] = Map<String, dynamic>.from(subject);
      }
      // Keep every server-reported excluded ID available for reactivation,
      // even if EMIS has already removed its details from getsubjectsselect.
      for (final id in excludedIds) {
        merged.putIfAbsent(id, () => <String, dynamic>{
          'id': id,
          'name': 'مادة غير متاحة حالياً في قائمة EMIS (معرّف: $id)',
        });
      }
      final subjects = merged.values.toList()
        ..sort((a, b) => _subjectLabel(a).compareTo(_subjectLabel(b)));
      if (subjects.isNotEmpty) await prefs.setString(_subjectCacheKey, jsonEncode(subjects));
      final selected = subjects.map((s) => _subjectValue(s)!)
          .where((id) => !excludedIds.contains(id)).toSet();
      if (!mounted) return;
      setState(() {
        _subjects = subjects;
        _selectedIds
          ..clear()
          ..addAll(selected);
        _activeTab = 0;
        _loadingSubjects = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingSubjects = false;
        _error = 'تعذر تحميل مواد المرحلة: $error';
      });
    }
  }

  Future<void> _save() async {
    if (_saving || _stageId == null || _academicYearId == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // EMIS expects the IDs of excluded subjects, not the selected subjects.
      final excludedIds = _subjects
          .map(_subjectValue)
          .whereType<int>()
          .where((id) => !_selectedIds.contains(id))
          .toList();
      final response = await http.post(
        _uri('SchoolOptionalSubjectSelection/saveselections',
            <String, String>{
              'schoolId': widget.schoolId,
              'stageId': _stageId!,
              'academicYearId': _academicYearId.toString(),
            }),
        headers: _headers,
        body: jsonEncode(excludedIds),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('استجابة EMIS: ${response.statusCode}');
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_subjectCacheKey, jsonEncode(_subjects));
      if (!mounted) return;
      setState(() => _activeTab = 0);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم حفظ اختيارات المواد الاختيارية بنجاح'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = 'تعذر حفظ الاختيارات: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final foreground = dark ? Colors.white : const Color(0xFF0F172A);
    final muted = EmisDesign.muted(dark);
    final selectedCount = _selectedIds.length;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: EmisPageScaffold(
        appBar: EmisPageAppBar(icon: Icons.menu_book_rounded, 
          title: const Text('المواد الاختيارية'),
          centerTitle: true,
        ),
        body: _loadingStages
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _loadInitialData,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                  children: [
                    EmisSection(
                      title: widget.schoolName,
                      subtitle: 'إدارة المواد الاختيارية حسب المرحلة',
                      icon: Icons.menu_book_rounded,
                      children: [
                    DropdownButtonFormField<String>(
                      value: _stageId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'المرحلة الدراسية',
                        prefixIcon: Icon(Icons.school_outlined),
                        border: OutlineInputBorder(),
                      ),
                      items: _stages.map((stage) {
                        final id = _stageValue(stage)!.toString();
                        return DropdownMenuItem<String>(
                          value: id,
                          child: Text(
                            _stageLabel(stage),
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }).toList(),
                      onChanged: _loadingSubjects
                          ? null
                          : (value) {
                              if (value == null || value == _stageId) return;
                              setState(() => _stageId = value);
                              _loadStageSubjects();
                            },
                    ),
                      ],
                    ),
                    if (_error != null)
                      Container(
                        padding: const EdgeInsets.all(12),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: Colors.red.withOpacity(.08),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.red.withOpacity(.3)),
                        ),
                        child: Text(_error!,
                            style: const TextStyle(fontFamily: 'Cairo', color: Colors.red)),
                      ),
                    if (_loadingSubjects)
                      const Padding(
                        padding: EdgeInsets.all(36),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_subjects.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          children: [
                            Icon(Icons.folder_open_rounded,
                                size: 42, color: muted),
                            const SizedBox(height: 10),
                            Text('لا توجد مواد دراسية مرتبطة بهذا الصف في EMIS',
                                style: TextStyle(fontFamily: 'Cairo', color: muted)),
                          ],
                        ),
                      )
                    else ...[
                      Row(
                        children: [
                          Expanded(child: InkWell(
                            onTap: () => setState(() => _activeTab = 0),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
                              decoration: BoxDecoration(
                                color: _activeTab == 0 ? Theme.of(context).colorScheme.primary.withOpacity(.12) : Colors.transparent,
                                border: Border.all(color: _activeTab == 0 ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outlineVariant),
                                borderRadius: BorderRadius.circular(12)),
                              child: Center(child: Text('المواد المفعّلة (${_enabledSubjects.length})',
                                style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700, color: _activeTab == 0 ? Theme.of(context).colorScheme.primary : foreground))),
                            ),
                          )),
                          const SizedBox(width: 8),
                          Expanded(child: InkWell(
                            onTap: () => setState(() => _activeTab = 1),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
                              decoration: BoxDecoration(
                                color: _activeTab == 1 ? Theme.of(context).colorScheme.primary.withOpacity(.12) : Colors.transparent,
                                border: Border.all(color: _activeTab == 1 ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outlineVariant),
                                borderRadius: BorderRadius.circular(12)),
                              child: Center(child: Text('المواد الملغى تفعيلها (${_disabledSubjects.length})',
                                style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700, color: _activeTab == 1 ? Theme.of(context).colorScheme.primary : foreground))),
                            ),
                          )),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(13),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0EA5E9).withOpacity(.09),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          _activeTab == 0 ? 'عدد المواد المفعّلة: $selectedCount' : 'المواد المستبعدة من المواد الاختيارية، ويمكنك إعادة تفعيلها من هنا.',
                          style: TextStyle(fontFamily: 'Cairo', 
                              color: foreground, fontSize: 12, height: 1.6),
                        ),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: _saving || _loadingSubjects || _visibleSubjects.isEmpty
                            ? null
                            : () => setState(() {
                                  if (_activeTab == 0) {
                                    _selectedIds.removeAll(_visibleSubjects.map(_subjectValue).whereType<int>());
                                  } else {
                                    _selectedIds.addAll(_visibleSubjects.map(_subjectValue).whereType<int>());
                                  }
                                }),
                        icon: Icon(_activeTab == 0 ? Icons.remove_done_rounded : Icons.done_all_rounded),
                        label: Text(_activeTab == 0 ? 'إلغاء تفعيل المواد المعروضة' : 'إعادة تفعيل المواد المعروضة'),
                      ),
                      const SizedBox(height: 10),
                      if (_visibleSubjects.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(24),
                          child: Center(child: Text(
                            _activeTab == 0 ? 'لا توجد مواد مفعّلة حالياً' : 'لا توجد مواد ملغى تفعيلها لهذا الصف',
                            style: TextStyle(fontFamily: 'Cairo', color: muted))),
                        ),
                      ..._visibleSubjects.map((subject) {
                        final id = _subjectValue(subject)!;
                        final selected = _selectedIds.contains(id);
                        final weekly = subject['numberOfWeeklyClassesForSubject'];
                        final subtitle = [
                          if (subject['alternativeName']?.toString().isNotEmpty == true)
                            subject['alternativeName'].toString(),
                          if (weekly != null) '$weekly حصص أسبوعياً',
                          if (subject['subjectTypeStr'] != null)
                            subject['subjectTypeStr'].toString(),
                        ].join(' • ');
                        return Card(
                          elevation: 0,
                          margin: const EdgeInsets.only(bottom: 8),
                          child: CheckboxListTile(
                            value: selected,
                            onChanged: (value) {
                              setState(() {
                                if (value == true) {
                                  _selectedIds.add(id);
                                } else {
                                  _selectedIds.remove(id);
                                }
                              });
                            },
                            controlAffinity: ListTileControlAffinity.leading,
                            activeColor: Theme.of(context).colorScheme.primary,
                            title: Text(
                              _subjectLabel(subject),
                              style: TextStyle(fontFamily: 'Cairo', 
                                  color: foreground,
                                  fontWeight: FontWeight.w700),
                            ),
                            subtitle: subtitle.isEmpty
                                ? null
                                : Text(subtitle,
                                    style: TextStyle(fontFamily: 'Cairo', 
                                        color: muted, fontSize: 11)),
                            secondary: Icon(
                              selected
                                  ? Icons.check_circle_rounded
                                  : Icons.remove_circle_outline_rounded,
                              color: selected
                                  ? const Color(0xFF059669)
                                  : const Color(0xFFDC6B45),
                            ),
                          ),
                        );
                      }),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _saving ? null : _save,
                        icon: _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.save_rounded),
                        label: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ الاختيارات'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                          backgroundColor: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
      ),
    );
  }
}
