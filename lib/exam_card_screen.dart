import 'dart:convert';
import 'emis_batch_control.dart';
import 'emis_student_scan.dart';

import 'package:flutter/material.dart';
import 'emis_http.dart' as http;
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_core.dart';
import 'emis_file_storage.dart';
import 'emis_options.dart';
import 'emis_page_design.dart';

import 'exam_card_export.dart';
import 'oral_exam_models.dart';

String? cardStageId(String stage, Iterable<String> rosterIds,
    List<Map<String, dynamic>> catalog) {
  final ids =
      rosterIds.where((id) => RegExp(r'^[1-9]\d*$').hasMatch(id)).toSet();
  if (ids.isEmpty) {
    for (final item in catalog) {
      final name = oralFirst(
          item, ['name', 'stageName', 'title', 'label', 'displayName', 'text']);
      final id = oralFirst(item, ['id', 'stageId', 'value']);
      if (name == stage && RegExp(r'^[1-9]\d*$').hasMatch(id)) ids.add(id);
    }
  }
  return ids.length == 1 ? ids.single : null;
}

List<String> cardSubjectLabels(List<dynamic> data) {
  final options = EmisOptions.parseList(data, valueKeys: const [
    'subjectId',
    'id',
    'value'
  ], labelKeys: const [
    'subjectName',
    'displayName',
    'label',
    'name',
    'text',
    'title'
  ]);
  return options
      .where((e) => !EmisOptions.isPlaceholderOption(e))
      .map((e) => oralText(e['displayName']))
      .where((s) => s.isNotEmpty && !RegExp(r'^[0-9٠-٩]+$').hasMatch(s))
      .toSet()
      .toList();
}

class ExamCardScreen extends StatefulWidget {
  final String token, schoolId, schoolName;
  final List<dynamic> allStudents;
  final bool guest;

  const ExamCardScreen(
      {super.key,
      required this.token,
      required this.schoolId,
      required this.schoolName,
      required this.allStudents,
      this.guest = false});

  @override
  State<ExamCardScreen> createState() => _ExamCardScreenState();
}

class _ExamCardScreenState extends State<ExamCardScreen> {
  final _principal = TextEditingController();
  final _school = TextEditingController();
  final _year = TextEditingController();
  final Map<String, Map<dynamic, dynamic>> _rawById = {};
  List<OralStudent> _students = [];
  String? _stage, _room;
  String _status = '';
  String _importedPrincipal = '';
  String get _printedPrincipal => _principal.text.trim() == _importedPrincipal
      ? _importedPrincipal
      : oralDisplayName(_principal.text.trim());
  int _missing = 0;
  bool _loading = false, _busy = false;
  Map<String, String> get _headers => {
        'Authorization': widget.token.toLowerCase().startsWith('bearer ')
            ? widget.token
            : 'Bearer ${widget.token}',
        'Accept': 'application/json, text/plain, */*',
      };

  List<String> get _stages =>
      _students.map((s) => s.stage).toSet().toList()..sort();
  List<String> get _rooms => _students
      .where((s) => s.stage == _stage)
      .map((s) => s.room)
      .toSet()
      .toList()
    ..sort();
  @override
  void initState() {
    super.initState();
    _school.text = widget.schoolName;
    final now = DateTime.now();
    final y = now.month >= 8 ? now.year : now.year - 1;
    _year.text = '$y-${y + 1}';
    if (widget.guest) {
      _principal.text = 'أحمد عبد الله حسن';
    } else {
      for (final entry in AppCore.sessionActiveAcademicYear) {
        final value = oralFirst(entry,
            ['name', 'academicYearName', 'title', 'label', 'displayName']);
        if (value.isNotEmpty) {
          _year.text = oralAcademicYear(value);
          break;
        }
      }
    }
    _parse(widget.allStudents);
    _loadCards();
    if (!widget.guest) _refresh();
  }

  @override
  void dispose() {
    for (final c in [_principal, _school, _year]) {
      c.dispose();
    }
    _batch?.cancel();
    super.dispose();
  }

  String _catalogLabel(dynamic item) {
    if (item is Map) {
      return oralFirst(item, [
        'name',
        'stageName',
        'classRoomName',
        'classroomName',
        'title',
        'label',
        'displayName'
      ]);
    }
    return oralText(item);
  }

  String _resolve(Map row, List<String> keys, List<dynamic> catalog) {
    for (final k in keys) {
      final raw = row[k];
      final label = _catalogLabel(raw);
      final candidate = label.isEmpty && raw is Map
          ? oralFirst(
              raw, ['id', 'value', 'stageId', 'classRoomId', 'classroomId'])
          : label;
      if (candidate.isEmpty) continue;
      if (RegExp(r'^\d+$').hasMatch(candidate)) {
        for (final e in catalog.whereType<Map>()) {
          if (oralFirst(e, ['id', 'value', 'stageId', 'classRoomId']) ==
              candidate) {
            final resolved = _catalogLabel(e);
            if (resolved.isNotEmpty) return resolved;
          }
        }
        continue;
      }
      return candidate;
    }
    return '';
  }

  void _parse(List<dynamic> source) {
    final results = <OralStudent>[];
    final seen = <String>{};
    _rawById.clear();

    var missing = 0;
    for (final raw in source.whereType<Map>()) {
      final stage = _resolve(
          raw,
          [
            '_stageName',
            'studentStage',
            'stageName',
            'stage',
            'stageDisplayName',
            'stageId',
            'studentStageId'
          ],
          AppCore.sessionSchoolStages);
      var sid = oralFirst(raw, ['stageId', 'studentStageId']);
      if (sid.isEmpty) {
        for (final e in AppCore.sessionSchoolStages) {
          if (_catalogLabel(e) == stage) {
            sid = oralFirst(e, ['id', 'stageId', 'value']);
            break;
          }
        }
      }
      final roomCatalog = <dynamic>[
        ...?AppCore.cachedClassRoomsByStage[sid],
        for (final entry in AppCore.sessionRoomsByStageSubject.entries)
          if (entry.key.startsWith('$sid:')) ...entry.value,
      ];
      var room = _resolve(
          raw,
          [
            '_classRoomName',
            'classRoomName',
            'classroomName',
            'classRoom',
            'classroom',
            'room',
            'sectionName',
            'section',
            'classRoomId',
            'classroomId'
          ],
          roomCatalog);
      if (room.isEmpty) room = 'غير محددة';
      final name = oralStudentName(raw);
      final id = oralFirst(raw, ['id', 'studentId', 'studentID']);
      if (stage.isEmpty || room.isEmpty || name.isEmpty || id.isEmpty) {
        missing++;
        continue;
      }
      if (seen.add(id)) {
        _rawById[id] = Map<dynamic, dynamic>.from(raw);
        results.add(OralStudent(id, name, stage, room));
      }
    }
    _students = results;
    _missing = missing;
    if (!_stages.contains(_stage)) {
      _stage = _stages.isEmpty ? null : _stages.first;
    }
    if (!_rooms.contains(_room)) _room = null;
  }

  Future<void> _refresh() async {
    if (_loading || widget.guest) return;
    setState(() => _loading = true);
    final errors = <String>[];
    try {
      final response = await http
          .get(
              Uri.parse(
                  'https://emis.moedu.gov.iq/api/school/getschoolinformation/${Uri.encodeComponent(widget.schoolId)}'),
              headers: _headers)
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw StateError('HTTP ${response.statusCode}');
      }
      final data =
          EmisOptions.unwrap(jsonDecode(utf8.decode(response.bodyBytes)));
      if (data is! Map) throw const FormatException('بيانات المدرسة غير متاحة');
      final director = oralPrincipalName(data);
      final name = oralFirst(data,
          ['schoolName', 'name', 'entityName', 'title', 'schoolArabicName']);
      if (mounted) {
        if (director.isNotEmpty) {
          _importedPrincipal = director;
          _principal.text = director;
        }
        if (name.isNotEmpty) _school.text = name;
        if (director.isEmpty) errors.add('اسم المدير غير متاح؛ أدخله يدوياً.');
      }
    } catch (_) {
      errors.add('تعذر جلب اسم المدير؛ يمكن إدخاله يدوياً.');
    }
    try {
      final data = await _scanner.rosterForScan(
          cancelled: () => !mounted, fresh: _forceRefresh);
      _forceRefresh = false;
      _rosterRevision = _scanner.revision;
      if (mounted) {
        setState(() {
          final previous = <String, Map>{
            for (final row in widget.allStudents.whereType<Map>())
              oralFirst(row, ['id', 'studentId', 'studentID']): row,
          };
          _cardNames.clear();
          _correctedRooms.clear();
          _parse(data.map((row) {
            final id = oralFirst(row, ['id', 'studentId', 'studentID']);
            return <dynamic, dynamic>{
              ...?previous[id],
              ...row,
            };
          }).toList());
        });
      }
      if (mounted) await _loadCards();
      if (data.length >= 5000) {
        errors.add('بلغت القائمة حد 5000؛ تحقق من اكتمالها.');
      }
    } catch (_) {
      errors.add('تعذر تحديث الطلاب؛ تعرض بيانات الجلسة الحالية.');
    }
    if (mounted) {
      setState(() {
        _loading = false;
        _status = errors.join('\n');
      });
    }
  }

  void _message(String value) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(value)));
    }
  }

  Widget _input(TextEditingController c, String label) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
            controller: c,
            textDirection: c == _year ? TextDirection.ltr : null,
            onChanged: (_) {
              if (c == _principal || c == _year) setState(() {});
            },
            decoration: InputDecoration(
                labelText: label, border: const OutlineInputBorder())),
      );
  Widget _check(String text, bool value, ValueChanged<bool> change) =>
      CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(text),
          value: value,
          onChanged: (v) => setState(() => change(v ?? false)));

  final _cardTemplates = <String, List<String>>{};
  final _alphabetical = <String, Set<String>>{};
  String? _cardStudent;
  final _sources = <String, String>{};
  final _updatedSubjects = <String, List<String>>{};
  String? get _stageId {
    if (widget.guest || _stage == null) return null;
    return cardStageId(
        _stage!,
        [
          for (final student in _students)
            if (student.stage == _stage)
              oralFirst(
                  _rawById[student.id] ?? {}, ['stageId', 'studentStageId'])
        ],
        AppCore.sessionSchoolStages);
  }

  List<String> get _liveSubjects {
    if (widget.guest) return [];
    final fresh = _updatedSubjects[_stage];
    if (fresh != null) return fresh;
    final id = _stageId;
    return id == null ? [] : cardSubjectLabels(AppCore.getSessionSubjects(id));
  }

  List<String> get _defaults {
    final preset = examSubjects(_stage ?? '');
    return widget.guest && preset.isEmpty
        ? oralSubjects.take(5).toList()
        : preset;
  }

  String get _source =>
      _sources[_stage] ??
      (_cardTemplates.containsKey(_stage)
          ? 'manual'
          : widget.guest
              ? 'default'
              : 'emis');
  List<String> get _cardSubjects {
    if (_source == 'manual') return _cardTemplates[_stage] ?? [];
    if (_source == 'default') return _defaults;
    final live = _liveSubjects;
    return live.isEmpty ? _defaults : live;
  }

  String _sourceKey(String stage) => 'source:${_cardKey(stage)}';
  Future<void> _selectSource(String source) async {
    final stage = _stage!;
    setState(() => _sources[stage] = source);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_sourceKey(stage), source)) {
        throw StateError('save');
      }
    } catch (_) {
      _message('تعذر حفظ اختيار المصدر.');
    }
  }

  Future<void> _refreshSubjects() async {
    final id = _stageId;
    if (widget.guest || _busy || id == null) return;
    final stage = _stage!;
    setState(() => _busy = true);
    try {
      final uri = Uri.https(
          'emis.moedu.gov.iq',
          '/api/subject/getsubjectsselect',
          {'stageId': id, 'schoolId': widget.schoolId});
      final response = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw StateError('HTTP ${response.statusCode}');
      }
      final data =
          EmisOptions.unwrap(jsonDecode(utf8.decode(response.bodyBytes)));
      if (data is! List) throw const FormatException();
      final labels = cardSubjectLabels(data);
      if (!mounted || stage != _stage || id != _stageId) return;
      if (labels.isEmpty) {
        _message('لم تُرجع المنصة مواد صالحة. بقيت القائمة السابقة.');
        return;
      }
      setState(() => _updatedSubjects[stage] = labels);
      await _selectSource('emis');
      _message('تم تحديث مواد $stage من EMIS.');
    } catch (_) {
      _message('تعذر تحديث المواد من EMIS. بقيت القائمة السابقة.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Set<String> get _sortedRooms =>
      _alphabetical.putIfAbsent(_stage ?? '', () => <String>{});
  List<OralStudent> get _ordered =>
      examRoster(_students, _stage ?? '', _sortedRooms);
  String _cardKey(String stage) =>
      jsonEncode(['exam-cards', widget.schoolId, stage]);

  Future<void> _loadCards() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        for (final stage in _stages) {
          final mode = prefs.getString(_sourceKey(stage));
          if (mode == 'manual' ||
              mode == 'default' ||
              (mode == 'emis' && !widget.guest)) {
            _sources.putIfAbsent(stage, () => mode!);
          }
          final saved = prefs.getStringList(_cardKey(stage));
          if (saved != null && saved.isNotEmpty && saved.length <= 20) {
            _cardTemplates.putIfAbsent(stage, () => saved);
          }
        }
      });
    } catch (_) {
      _message('تعذر استرجاع ترتيب المواد.');
    }
  }

  Future<void> _setSubjects(List<String> subjects) async {
    final stage = _stage!;
    if (_source != 'manual' && _cardTemplates.containsKey(stage)) {
      final replace = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                  title: const Text('استبدال تخصيص المواد؟'),
                  content: Text(
                      'سيحل هذا الترتيب محل قائمتك اليدوية المحفوظة للصف $stage.'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('إلغاء')),
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('استبدال')),
                  ]));
      if (replace != true || !mounted || _stage != stage) return;
    }
    setState(() {
      _cardTemplates[stage] = subjects;
      _sources[stage] = 'manual';
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setStringList(_cardKey(stage), subjects) ||
          !await prefs.setString(_sourceKey(stage), 'manual')) {
        throw StateError('save');
      }
    } catch (_) {
      _message('تغيّر الترتيب لهذه الجلسة فقط.');
    }
  }

  Future<void> _editSubjects() async {
    var value = _cardSubjects.join('\n');
    final result = await showDialog<List<String>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('مواد $_stage'),
        content: TextFormField(
          initialValue: value,
          minLines: 4,
          maxLines: 15,
          onChanged: (v) => value = v,
          decoration: const InputDecoration(
            helperText: 'مادة في كل سطر، حتى ٢٠ مادة',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          if (examSubjects(_stage!).isNotEmpty)
            TextButton(
              onPressed: () => Navigator.pop(ctx, examSubjects(_stage!)),
              child: const Text('استعادة الأصل'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(
              ctx,
              value
                  .split('\n')
                  .map((s) => s.trim())
                  .where((s) => s.isNotEmpty)
                  .toList(),
            ),
            child: const Text('اعتماد'),
          ),
        ],
      ),
    );
    if (!mounted || result == null) return;
    if (result.isEmpty || result.length > 20) {
      _message('أدخل من مادة واحدة إلى ٢٠ مادة.');
      return;
    }
    await _setSubjects(result);
  }

  Future<void> _exportCards(bool preview) async {
    if (_busy || _loading || _stage == null) return;
    if (_cardSubjects.length > 20) {
      _message('الحد الأقصى ٢٠ مادة.');
      return;
    }
    if ([_principal, _school, _year].any((c) => c.text.trim().isEmpty) ||
        _cardSubjects.isEmpty) {
      _message('أكمل بيانات المدرسة والمدير والسنة والمواد.');
      return;
    }
    final batch = EmisBatchControl();
    setState(() {
      _busy = true;
      _batch = batch;
      _done = _total = 0;
      _report = '';
      _phase = 'تحضير البطاقات';
    });
    try {
      await _prepareSelectedNames(batch);
      if (!await batch.checkpoint(externalCancel: () => !mounted)) return;
      if (!mounted) return;
      final roster = _ordered;
      final numbers = <String, int>{
        if (_numberCards)
          for (var i = 0; i < roster.length; i++) roster[i].id: i + 1,
      };
      final groups = <String, List<OralStudent>>{};
      for (final s in roster) {
        if ((_room == null || s.room == _room) &&
            (_cardStudent == null || s.id == _cardStudent)) {
          (groups[s.room] ??= []).add(s);
        }
      }
      if (groups.isEmpty) {
        _message('لا توجد بطاقات ضمن الاختيار.');
        return;
      }
      var saved = 0;
      setState(() {
        _phase = 'إنشاء ملفات الشعب';
        _done = 0;
        _total = groups.values.fold<int>(0, (sum, room) => sum + room.length);
      });
      for (final entry in groups.entries) {
        if (!await batch.checkpoint(externalCancel: () => !mounted)) return;
        _checkRevision();
        if (!mounted) return;
        final filename =
            'بطاقات_${_stage}_${entry.key}${_cardStudent == null ? "" : "_فردية"}.pdf'
                .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
        final offset = _done;
        final bytes = await examCardsPdf(
          beforePage: (index) async {
            if (index % 4 == 0) await Future<void>.delayed(Duration.zero);
            if (!await batch.checkpoint(externalCancel: () => !mounted) ||
                !mounted) {
              throw StateError('أُلغيت العملية');
            }
            _checkRevision();
            setState(() => _done = offset + index);
          },
          students: entry.value,
          subjects: _cardSubjects,
          school: _school.text.trim(),
          principal: _printedPrincipal,
          year: oralAcademicYear(_year.text),
          numbers: numbers,
        );
        if (!await batch.checkpoint(externalCancel: () => !mounted) ||
            !mounted) {
          return;
        }
        _checkRevision();
        setState(() => _done = offset + entry.value.length);
        if (preview) {
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => EmisPageScaffold(
                appBar: EmisPageAppBar(
                    icon: Icons.picture_as_pdf_outlined,
                    title: Text('معاينة الشعبة ${entry.key}')),
                body: PdfPreview(
                  build: (_) => bytes,
                  canChangePageFormat: false,
                  canChangeOrientation: false,
                  pdfFileName: filename,
                ),
              ),
            ),
          );
        } else {
          final path = await EmisFileStorage.saveBytes(
            dialogTitle: 'حفظ بطاقات الشعبة ${entry.key}',
            fileName: filename,
            bytes: bytes,
          );
          if (path == null) break;
          saved++;
        }
      }
      if (!preview) _message('تم حفظ $saved من ${groups.length} ملف.');
    } catch (e) {
      if (!batch.cancelled) _message('تعذر إنشاء البطاقات: $e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _batch = null;
          if (batch.cancelled) {
            _report = 'أُلغيت العملية. الملفات المحفوظة سابقًا لم تتغير.';
          }
        });
      }
    }
  }

  late final _scanner =
      EmisStudentScan(schoolId: widget.schoolId, token: widget.token);
  final _correctedRooms = <String>{};
  bool _forceRefresh = false;
  int? _rosterRevision;
  EmisBatchControl? _batch;
  int _done = 0, _total = 0;
  String _phase = '', _report = '';

  void _checkRevision() {
    if (!widget.guest && !_scanner.isCurrentRoster(_rosterRevision)) {
      throw StateError(
          'تغيّرت بيانات المدرسة أو لم يكتمل تحميلها. حدّث القائمة.');
    }
  }

  Future<void> _prepareSelectedNames(EmisBatchControl batch) async {
    if (widget.guest) return;
    _checkRevision();
    final stageId = _stageId;
    if (stageId == null) throw StateError('تعذر تحديد الصف. حدّث القائمة.');
    final selected = _students
        .where((s) =>
            s.stage == _stage &&
            (_room == null || s.room == _room) &&
            (_cardStudent == null || s.id == _cardStudent))
        .toList();
    final rooms = <Map<String, dynamic>>[
      for (final raw
          in (AppCore.cachedClassRoomsByStage[stageId] ?? []).whereType<Map>())
        Map<String, dynamic>.from(raw),
      for (final entry in AppCore.sessionRoomsByStageSubject.entries)
        if (entry.key.startsWith('$stageId:')) ...entry.value,
    ];
    final roomId = selected.any((s) => _correctedRooms.contains(s.id))
        ? ''
        : StudentScanScope.uniqueCatalogLabels(rooms)[_room] ?? '';
    final scope = StudentScanScope.fromCatalogs(
        stageId: stageId,
        roomId: roomId,
        stages: AppCore.sessionSchoolStages,
        rooms: rooms);
    final ids = selected.map((s) => s.id).toSet();
    final details = await _scanner.scan(
        scope: scope,
        studentIds: ids,
        reuseRoster: true,
        control: batch,
        cancelled: () => !mounted || batch.cancelled,
        onPhase: (phase) {
          if (mounted) setState(() => _phase = phase);
        },
        onProgress: (done, total) {
          if (mounted) {
            setState(() {
              _done = done;
              _total = total;
            });
          }
        },
        onReport: (report) {
          if (mounted) setState(() => _report = report.summary);
        });
    if (!mounted || batch.cancelled) return;
    _checkRevision();
    final names = <String, String>{};
    for (final row in details) {
      final id = row['id'].toString();
      final name = _cardNames[id] ?? oralStudentName(row);
      if (name.isNotEmpty && ids.contains(id)) names[id] = name;
    }
    if (names.length != ids.length) {
      throw StateError('لم تتطابق كل السجلات مع الاختيار. حدّث القائمة.');
    }
    setState(() {
      _students = [
        for (final s in _students)
          if (names.containsKey(s.id))
            OralStudent(s.id, names[s.id]!, s.stage, s.room)
          else
            s
      ];
    });
  }

  Widget _controls(EmisBatchControl batch) => Material(
      child: SafeArea(
          top: false,
          child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(batch.cancelled
                    ? 'جارٍ الإلغاء'
                    : batch.paused
                        ? 'متوقف مؤقتًا'
                        : _phase),
                LinearProgressIndicator(
                    value: _total == 0 ? null : _done / _total),
                if (_total > 0) Text('$_done / $_total'),
                Wrap(spacing: 8, children: [
                  OutlinedButton.icon(
                      onPressed: batch.cancelled
                          ? null
                          : () => setState(
                              batch.paused ? batch.resume : batch.pause),
                      icon: Icon(batch.paused ? Icons.play_arrow : Icons.pause),
                      label: Text(batch.paused ? 'استئناف' : 'إيقاف مؤقت')),
                  TextButton.icon(
                      onPressed:
                          batch.cancelled ? null : () => setState(batch.cancel),
                      icon: const Icon(Icons.stop),
                      label: const Text('إلغاء')),
                ]),
              ]))));
  final _cardNames = <String, String>{};

  Future<void> _correctCard() async {
    final student = _students.firstWhere((s) => s.id == _cardStudent);
    var name = _cardNames[student.id] ?? student.name;
    var room = student.room;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تصحيح البطاقة لهذه الجلسة فقط'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: name,
                onChanged: (v) => name = v.trim(),
                decoration: const InputDecoration(labelText: 'الاسم الثلاثي'),
              ),
              TextFormField(
                initialValue: room,
                onChanged: (v) => room = v.trim(),
                decoration: const InputDecoration(labelText: 'الشعبة'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('اعتماد'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (name.isEmpty || room.isEmpty) {
      _message('أدخل الاسم والشعبة.');
      return;
    }
    setState(() {
      if (room != student.room) _correctedRooms.add(student.id);
      if (name != student.name) _cardNames[student.id] = name;
      _students[_students.indexOf(student)] = OralStudent(
        student.id,
        name,
        student.stage,
        room,
      );
      if (_room != null) _room = room;
    });
  }

  bool _numberCards = false;
  @override
  Widget build(BuildContext context) {
    final subjects = _cardSubjects;
    final rooms = _room == null ? _rooms : [_room!];
    final roster = _ordered.where((s) => rooms.contains(s.room)).toList();
    void move(int i, int j) {
      if (subjects.length > 20) {
        _message("عدّل القائمة إلى ٢٠ مادة أولاً.");
        return;
      }
      final next = [...subjects];
      final item = next.removeAt(i);
      next.insert(j, item);
      _setSubjects(next);
    }

    return Directionality(
      textDirection: TextDirection.rtl,
      child: EmisPageScaffold(
        appBar: EmisPageAppBar(
          icon: Icons.assignment_outlined,
          title: const Text('البطاقات الامتحانية'),
          actions: [
            if (!widget.guest)
              IconButton(
                icon: const Icon(Icons.refresh),
                onPressed: _loading || _busy
                    ? null
                    : () {
                        _cardStudent = null;
                        _forceRefresh = true;
                        _refresh();
                      },
              ),
          ],
        ),
        bottomNavigationBar: _batch == null ? null : _controls(_batch!),
        body: Material(
            type: MaterialType.transparency,
            child: AbsorbPointer(
              absorbing: _busy || _loading,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_loading || _busy) const LinearProgressIndicator(),
                  if (_status.isNotEmpty) Text(_status),
                  if (_missing > 0)
                    Text('سجلات مستبعدة لنقص بيانات الطالب أو الصف: $_missing'),
                  if (_report.isNotEmpty && _batch == null) Text(_report),
                  EmisSection(
                      title: 'بيانات المدرسة',
                      icon: Icons.school_outlined,
                      children: [
                        _input(_school, 'اسم المدرسة'),
                        _input(_principal, 'اسم المدير الثلاثي'),
                        _input(_year, 'السنة الدراسية'),
                      ]),
                  if (_stage == null && !_loading)
                    const Text('لا توجد صفوف متاحة.'),
                  if (_stage != null) ...[
                    const Text('الصف الدراسي'),
                    DropdownButton<String>(
                      value: _stage,
                      isExpanded: true,
                      items: [
                        for (final g in _stages)
                          DropdownMenuItem(value: g, child: Text(g)),
                      ],
                      onChanged: (v) => setState(() {
                        _stage = v;
                        _room = null;
                        _cardStudent = null;
                      }),
                    ),
                    DropdownButton<String>(
                      value: _room ?? '',
                      isExpanded: true,
                      items: [
                        const DropdownMenuItem(
                            value: '', child: Text('كل الشعب')),
                        for (final r in _rooms)
                          DropdownMenuItem(value: r, child: Text('شعبة $r')),
                      ],
                      onChanged: (v) => setState(() {
                        _room = v == '' ? null : v;
                        _cardStudent = null;
                      }),
                    ),
                    DropdownButton<String>(
                      value: _cardStudent ?? '',
                      isExpanded: true,
                      items: [
                        DropdownMenuItem(
                          value: '',
                          child: Text('كل الطلاب (${roster.length})'),
                        ),
                        for (final s in roster)
                          DropdownMenuItem(
                            value: s.id,
                            child: Text('${s.name} — ${s.room}'),
                          ),
                      ],
                      onChanged: (v) =>
                          setState(() => _cardStudent = v == '' ? null : v),
                    ),
                    if (_cardStudent != null)
                      TextButton.icon(
                        onPressed: _correctCard,
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('تصحيح الاسم والشعبة للبطاقة'),
                      ),
                    _check(
                      'ترقيم متصل لشعب الصف',
                      _numberCards,
                      (v) => _numberCards = v,
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      tristate: true,
                      title: const Text('ترتيب أبجدي داخل كل شعبة محددة'),
                      value: rooms.every(_sortedRooms.contains)
                          ? true
                          : rooms.any(_sortedRooms.contains)
                              ? null
                              : false,
                      onChanged: (_) => setState(() {
                        if (rooms.every(_sortedRooms.contains)) {
                          _sortedRooms.removeAll(rooms);
                        } else {
                          _sortedRooms.addAll(rooms);
                        }
                      }),
                    ),
                    EmisSection(
                        title: 'مصدر المواد الدراسية',
                        icon: Icons.menu_book_outlined,
                        children: [
                          DropdownButton<String>(
                              value: _source,
                              isExpanded: true,
                              items: [
                                if (!widget.guest)
                                  const DropdownMenuItem(
                                      value: 'emis',
                                      child: Text('مواد EMIS تلقائيًا')),
                                const DropdownMenuItem(
                                    value: 'default',
                                    child: Text('المواد الافتراضية')),
                                const DropdownMenuItem(
                                    value: 'manual',
                                    child: Text('التخصيص اليدوي')),
                              ],
                              onChanged: (v) {
                                if (v == null) return;
                                if (v == 'manual' &&
                                    !_cardTemplates.containsKey(_stage)) {
                                  _editSubjects();
                                  return;
                                }
                                _selectSource(v);
                              }),
                          if (!widget.guest && _source == 'emis') ...[
                            if (_liveSubjects.isEmpty)
                              Text(subjects.isEmpty
                                  ? 'لم تتوفر مواد الصف في الجلسة.'
                                  : 'لم تتوفر مواد الصف في الجلسة. تظهر المواد الافتراضية مؤقتًا.'),
                            if (_stageId == null)
                              const Text(
                                  'تعذر تحديد معرّف صف واحد. تحقق من بيانات الصف.')
                            else
                              TextButton.icon(
                                  onPressed: _refreshSubjects,
                                  icon: const Icon(Icons.sync),
                                  label: const Text('تحديث المواد من EMIS')),
                          ],
                          if (_source != 'manual')
                            const Text(
                                'تعديل المواد أو ترتيبها يحفظ قائمة يدوية لهذا الصف.'),
                          if (subjects.length > 20)
                            const Text(
                                'تجاوزت القائمة ٢٠ مادة. عدّلها قبل التصدير.'),
                          if (_source == 'default' &&
                              widget.guest &&
                              examSubjects(_stage!).isEmpty)
                            const Text('مواد تجريبية قابلة للتعديل.'),
                          if (!widget.guest && subjects.isEmpty)
                            const Text('أضف مواد هذا الصف من تعديل المواد.'),
                        ]),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('مواد $_stage (${subjects.length})'),
                      trailing: TextButton(
                        onPressed: _editSubjects,
                        child: const Text('تعديل المواد'),
                      ),
                    ),
                    for (var i = 0; i < subjects.length; i++)
                      Row(
                        children: [
                          DropdownButton<int>(
                            value: i,
                            items: [
                              for (var j = 0; j < subjects.length; j++)
                                DropdownMenuItem(
                                    value: j, child: Text('${j + 1}')),
                            ],
                            onChanged: (j) {
                              if (j != null) move(i, j);
                            },
                          ),
                          Expanded(
                            child: Text(
                              subjects[i],
                              style: const TextStyle(
                                  fontFamily: 'Cairo',
                                  fontWeight: FontWeight.bold),
                            ),
                          ),
                          IconButton(
                            tooltip: 'رفع',
                            onPressed: i == 0 ? null : () => move(i, i - 1),
                            icon: const Icon(Icons.arrow_upward),
                          ),
                          IconButton(
                            tooltip: 'خفض',
                            onPressed: i + 1 == subjects.length
                                ? null
                                : () => move(i, i + 1),
                            icon: const Icon(Icons.arrow_downward),
                          ),
                        ],
                      ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: () => _exportCards(true),
                      child: const Text('معاينة وطباعة حسب الشعبة'),
                    ),
                    FilledButton(
                      onPressed: () => _exportCards(false),
                      child: const Text('حفظ PDF مستقل لكل شعبة'),
                    ),
                  ],
                ],
              ),
            )),
      ),
    );
  }
}
