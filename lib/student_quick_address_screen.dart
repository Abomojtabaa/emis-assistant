import 'emis_page_design.dart';
import 'package:flutter/material.dart';
import 'app_core.dart';
import 'emis_dropdown_importer.dart';
import 'emis_options.dart';
import 'emis_student_scan.dart';
import 'emis_batch_control.dart';

class StudentQuickAddressScreen extends StatefulWidget {
  final String token, schoolId;
  const StudentQuickAddressScreen({
    super.key,
    required this.token,
    required this.schoolId,
  });

  @override
  State<StudentQuickAddressScreen> createState() =>
      _StudentQuickAddressScreenState();
}

class _StudentQuickAddressScreenState extends State<StudentQuickAddressScreen> {
  static const _labels = ['الدولة', 'المحافظة', 'القضاء', 'الناحية'];
  static const _allLevels = {0, 1, 2, 3};

  late final EmisStudentScan _service =
      EmisStudentScan(schoolId: widget.schoolId, token: widget.token);
  List<dynamic> _tree = [], _defaults = [], _target = [];
  Set<int> _fields = {..._allLevels};
  List<Map<String, dynamic>> _allRows = [], _rows = [];
  final Map<String, List<dynamic>> _plans = {};
  final Set<String> _selected = {};
  EmisBatchControl? _batch;
  String _scanSummary = '';
  bool _busy = false, _complete = false, _needsReview = true;
  bool _freshCatalog = false;
  bool _scopeBusy = false;
  String _scopeError = '';
  List<Map<String, dynamic>> _stages = [], _rooms = [];
  String _stageId = '', _roomId = '';
  StudentScanScope get _scope => StudentScanScope.fromCatalogs(
    stageId: _stageId, roomId: _roomId, stages: _stages, rooms: _rooms,
  );

  String _academicLabel(List<Map<String, dynamic>> options, String id) {
    for (final option in options) {
      if (geoOptionId(option) == id) return geoOptionLabel(option);
    }
    return id;
  }

  String get _scopeLabel => _stageId.isEmpty ? 'جميع الصفوف والشعب'
      : '${_academicLabel(_stages, _stageId)} — ${_roomId.isEmpty ? 'جميع الشعب' : _academicLabel(_rooms, _roomId)}';
  int _done = 0, _total = 0;
  String _status = '', _error = '';

  String get _fieldLabel =>
      _fields.length == 4 ? 'جميع الحقول' :
      [for (var i = 0; i < 4; i++) if (_fields.contains(i)) _labels[i]].join('، ');
  bool get _configured => !_needsReview && validStudentGeoTarget(_target) && _fields.isNotEmpty;
  String _id(Map<String, dynamic> s) => s['id'].toString();

  @override
  void initState() {
    super.initState();
    _loadDefaults();
    _loadStages();
  }

  void _invalidateScopeResults() {
    _scanSummary = '';
    _complete = false;
    _allRows = [];
    _rows = [];
    _plans.clear();
    _selected.clear();
    _done = 0;
    _total = 0;
    _error = '';
    _status = 'النطاق المحدد: $_scopeLabel. ابدأ فحصاً جديداً.';
  }

  Future<void> _loadStages() async {
    if (_scopeBusy) return;
    setState(() { _scopeBusy = true; _scopeError = ''; });
    try {
      final stages = await _service.academicStages();
      if (!mounted) return;
      setState(() {
        _stages = stages;
        if (stages.isEmpty) _scopeError = 'لا توجد صفوف متاحة من الخادم.';
        if (_stageId.isNotEmpty && !stages.any((s) => geoOptionId(s) == _stageId)) {
          _stageId = '';
          _roomId = '';
          _rooms = [];
          _invalidateScopeResults();
        }
      });
    } catch (_) {
      if (mounted) setState(() => _scopeError = 'تعذر تحميل الصفوف. أعد المحاولة.');
    } finally {
      if (mounted) setState(() => _scopeBusy = false);
    }
  }

  Future<void> _changeStage(String id) async {
    if (_busy || _scopeBusy) return;
    setState(() {
      _stageId = id;
      _roomId = '';
      _rooms = [];
      _scopeError = '';
      _invalidateScopeResults();
      _scopeBusy = id.isNotEmpty;
    });
    if (id.isEmpty) return;
    try {
      final rooms = await _service.academicRooms(id);
      if (!mounted) return;
      setState(() {
        _rooms = rooms;
        if (rooms.isEmpty) _scopeError = 'لا توجد شعب لهذا الصف.';
      });
    } catch (_) {
      if (mounted) setState(() => _scopeError = 'تعذر تحميل شعب الصف. أعد المحاولة.');
    } finally {
      if (mounted) setState(() => _scopeBusy = false);
    }
  }

  Widget _scopeSection() => EmisSection(
    title: 'نطاق الفحص والتعديل',
    subtitle: 'اختر الصف والشعبة أو جميع الصفوف',
    icon: Icons.groups_rounded,
    children: [
      DropdownButtonFormField<String>(
        key: ValueKey('address-stage-$_stageId'),
        value: _stageId,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'الصف الدراسي',
          prefixIcon: Icon(Icons.school_outlined)),
        items: [
          const DropdownMenuItem(value: '', child: Text('جميع الصفوف')),
          for (final stage in _stages)
            DropdownMenuItem(value: geoOptionId(stage),
              child: Text(geoOptionLabel(stage), overflow: TextOverflow.ellipsis)),
        ],
        onChanged: _busy || _scopeBusy ? null : (v) {
          if (v != null && v != _stageId) _changeStage(v);
        },
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        key: ValueKey('address-room-$_stageId-$_roomId'),
        value: _roomId,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'الشعبة',
          prefixIcon: Icon(Icons.meeting_room_outlined)),
        items: [
          const DropdownMenuItem(value: '', child: Text('جميع الشعب')),
          for (final room in _rooms)
            DropdownMenuItem(value: geoOptionId(room),
              child: Text(geoOptionLabel(room), overflow: TextOverflow.ellipsis)),
        ],
        onChanged: _busy || _scopeBusy || _stageId.isEmpty || _rooms.isEmpty
            ? null : (v) {
          if (v != null && v != _roomId) setState(() {
            _roomId = v;
            _invalidateScopeResults();
          });
        },
      ),
      if (_scopeBusy) const Padding(
        padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
      if (_scopeError.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(_scopeError, style: TextStyle(fontFamily: 'Cairo', color: Theme.of(context).colorScheme.error)),
        TextButton.icon(
          onPressed: _busy || _scopeBusy ? null :
              () { if (_stageId.isEmpty) { _loadStages(); } else { _changeStage(_stageId); } },
          icon: const Icon(Icons.refresh),
          label: const Text('إعادة تحميل الخيارات'),
        ),
      ],
      const SizedBox(height: 12),
      Row(children: [
        Icon(Icons.filter_alt_outlined, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(child: Text(_scopeLabel, style: Theme.of(context).textTheme.titleSmall)),
      ]),
    ],
  );

  String _pathLabel(List<dynamic> path) =>
      path.isEmpty ? 'غير محدد' : path.map(geoOptionLabel).join(' / ');

  String _name(Map<String, dynamic> s) {
    final parts = [
      'name', 'fatherName', 'grandFatherName', 'fathersGrandFatherName', 'surName',
    ].map((key) => s[key]?.toString().trim() ?? '')
        .where((v) => v.isNotEmpty && v != 'null').join(' ');
    return parts.isNotEmpty ? parts : (s['fullName'] ?? 'طالب').toString();
  }

  String _location(Map<String, dynamic> s) {
    final id = studentGeoId(s);
    final path = findStudentGeoPath(_tree, id);
    if (path.isNotEmpty) return _pathLabel(path);
    return id.isEmpty || id == '0' || id == 'null'
        ? 'غير محدد' : 'موقع غير معروف ($id)';
  }

  Future<void> _loadDefaults() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _done = 0;
      _total = 0;
      _error = '';
      _status = 'تحميل قوائم الموقع الجغرافي والقيم الافتراضية...';
    });
    try {
      await AppCore.ensureLoaded();
      await AppCore.loadTeacherDropdownOptions(widget.schoolId);
      final fresh = await EmisDropdownImporter.refreshCountryStructure(
        token: widget.token, schoolId: widget.schoolId,
      );
      final tree = EmisOptions.parseGeographicTree(
        AppCore.getDropdownOptions('countryStructure'),
      );
      if (tree.isEmpty) throw Exception('تعذر تحميل قوائم الموقع الجغرافي.');
      final configuredValues = [
        AppCore.defaultCountry, AppCore.defaultGovernorate,
        AppCore.defaultDistrict, AppCore.defaultTown,
      ];
      final defaults = resolveDefaultStudentGeo(tree, configuredValues);
      final prefix = resolveStudentGeoPrefix(tree, configuredValues);
      if (!mounted) return;
      setState(() {
        _tree = tree;
        _freshCatalog = fresh;
        _needsReview = defaults.isEmpty;
        _defaults = defaults.isNotEmpty ? defaults : prefix;
        _target = List<dynamic>.of(_defaults);
        _fields = {..._allLevels};
        _selected.clear();
        _rebuildResults();
        if (!_complete) {
          _status = defaults.isEmpty
              ? 'تم استيراد القيم المتاحة. أكمل أو راجع الموقع قبل الفحص.'
              : 'تم استيراد القيم الافتراضية. يمكنك تعديلها قبل الفحص.';
        }
      });
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _status = 'تعذر تحميل الموقع'; });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _configure() async {
    if (_busy || _tree.isEmpty) return;
    var draft = List<dynamic>.of(_target);
    var fields = Set<int>.of(_fields);
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          Widget field(int level) {
            final parent = level == 0 ? _tree :
                level <= draft.length ? geoChildren(draft[level - 1]) :
                <dynamic>[];
            final byId = <String, dynamic>{};
            for (final node in parent) {
              if (geoOptionLabel(node).isNotEmpty) {
                byId[geoOptionKey(node)] = node;
              }
            }
            final chosen = level < draft.length ? geoOptionKey(draft[level]) : '';
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                Checkbox(
                  value: fields.contains(level),
                  onChanged: (v) => refresh(() {
                    if (v == true) {
                      fields.add(level);
                    } else {
                      fields.remove(level);
                    }
                  }),
                ),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_labels[level]),
                    DropdownButton<String>(
                      isExpanded: true,
                      value: byId.containsKey(chosen) ? chosen : '',
                      items: [
                        DropdownMenuItem(
                          value: '',
                          child: Text(level == 3 ? 'بدون ناحية' : 'اختر ${_labels[level]}'),
                        ),
                        for (final entry in byId.entries)
                          DropdownMenuItem(
                            value: entry.key,
                            child: Text(geoOptionLabel(entry.value), overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: level > draft.length ? null : (v) => refresh(() {
                        if (v == chosen) return;
                        final prefix = draft.take(level).toList();
                        final node = byId[v];
                        if (node != null) prefix.add(node);
                        draft = prefix;
                      }),
                    ),
                  ],
                )),
              ]),
            );
          }
          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('تعديل قيم الموقع واختيار الحقول'),
              content: SizedBox(
                width: 480,
                child: SingleChildScrollView(child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('عدّل القيم المستوردة حسب الحاجة، وضع علامة أمام الحقول التي تريد تطبيقها فقط. اختيار القيم لا يغير إعدادات التطبيق.'),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('جميع حقول الموقع الجغرافي'),
                      tristate: true,
                      value: fields.isEmpty ? false : fields.length == 4 ? true : null,
                      onChanged: (_) => refresh(() {
                        fields = fields.length == 4 ? <int>{} : {..._allLevels};
                      }),
                    ),
                    for (var i = 0; i < 4; i++) field(i),
                    TextButton.icon(
                      onPressed: _defaults.isEmpty ? null : () => refresh(() {
                        draft = List<dynamic>.of(_defaults);
                      }),
                      icon: const Icon(Icons.restore),
                      label: const Text('استعادة القيم الافتراضية'),
                    ),
                    const Text('اختر الدولة والمحافظة والقضاء لتحديد المسار الصحيح. الناحية اختيارية. إذا تعارض تغيير حقل مع موقع غير محدد للتعديل، فلن يحفظ ذلك السجل.'),
                  ],
                )),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
                FilledButton(
                  onPressed: !validStudentGeoTarget(draft) || fields.isEmpty ? null :
                      () => Navigator.pop(ctx, true),
                  child: const Text('اعتماد القيم والحقول'),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (accepted != true || !mounted || _busy) return;
    setState(() {
      _target = List<dynamic>.of(draft);
      _needsReview = false;
      _fields = Set<int>.of(fields);
      _selected.clear();
      _error = '';
      _rebuildResults();
      if (!_complete) _status = 'تم اعتماد القيم والحقول. ابدأ الفحص.';
    });
  }

  void _rebuildResults() {
    _rows = [];
    _plans.clear();
    if (!_complete || !_configured) return;
    for (final student in _allRows) {
      final current = studentGeoId(student);
      if (!studentGeoFieldsDiffer(_tree, current, _target, _fields)) continue;
      _rows.add(student);
      final plan = planStudentGeoUpdate(_tree, current, _target, _fields);
      if (plan != null && plan.isNotEmpty && geoOptionId(plan.last) != current) {
        _plans[_id(student)] = plan;
      }
    }
    _selected.retainAll(_plans.keys.toSet());
    _status = 'النطاق: $_scopeLabel\nتم فحص ${_allRows.length} طالب — المختلفون: ${_rows.length} — '
        'القابلون للتعديل: ${_plans.length} — المتعارضون: ${_rows.length - _plans.length}';
  }

  Future<void> _scan() async {
    if (_busy || _scopeBusy || !_configured) return;
    final scope = _scope;
    final batch = EmisBatchControl();
    _batch = batch;
    _scanSummary = '';
    setState(() {
      _busy = true;
      _complete = false;
      _allRows = [];
      _rows = [];
      _plans.clear();
      _selected.clear();
      _error = '';
      _status = 'فحص الموقع الجغرافي: $_scopeLabel...';
      _done = 0;
      _total = 0;
    });
    try {
      final rows = await _service.scan(
        scope: scope, reuseRoster: true,
        cancelled: () => !mounted || batch.cancelled,
        control: batch,
        onPhase: (phase) { if (mounted) setState(() => _status = phase); },
        onReport: (report) { if (mounted) setState(() => _scanSummary = report.summary); },
        onProgress: (done, total) {
          if (mounted) setState(() { _done = done; _total = total; });
        },
      );
      if (!mounted || batch.cancelled) return;
      setState(() {
        _allRows = rows;
        _complete = true;
        _rebuildResults();
      });
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _status = 'لم يكتمل الفحص'; });
    } finally {
      if (mounted) setState(() { _busy = false; _batch = null; });
    }
  }

  Future<void> _save(List<Map<String, dynamic>> rows) async {
    if (_busy || _scopeBusy || !_complete) return;
    final scope = _scope;
    final changes = rows.where((s) =>
        scope.includesDetail(s) == true && _plans.containsKey(_id(s))).toList();
    if (changes.isEmpty) return;
    final targets = {
      for (final s in changes) _id(s): geoOptionId(_plans[_id(s)]!.last),
    };
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تأكيد تعديل الموقع الجغرافي'),
          content: Text('تعديل $_fieldLabel لـ ${changes.length} طالب.\n'
              'النطاق: $_scopeLabel\n'
              'القيم المختارة: ${_pathLabel(_target)}\n'
              'ستحفظ الحقول المحددة فقط وفق الموقع النهائي المعروض لكل طالب. '
              'لن تتغير المحلة أو الزقاق أو بقية العنوان.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تأكيد الحفظ')),
          ],
        ),
      ),
    );
    if (yes != true || !mounted || _busy) return;
    setState(() {
      _busy = true;
      _done = 0;
      _total = changes.length;
      _error = '';
      _status = 'حفظ المواقع المحددة...';
    });
    final batch = EmisBatchControl();
    _batch = batch;
    final saved = <String>{};
    var failed = 0;
    try {
      for (final student in changes) {
        if (!await batch.checkpoint(externalCancel: () => !mounted)) break;
        final id = _id(student);
        final targetId = targets[id]!;
        try {
          await _service.updateGeo(
            id: id, originalId: studentGeoId(student), targetId: targetId,
            scope: scope,
          );
          final original = student['address'] ?? student['Address'];
          student['address'] = {
            if (original is Map) ...Map<String, dynamic>.from(original),
            'countryStructureId': int.parse(targetId),
          };
          saved.add(id);
        } catch (_) {
          failed++;
        }
        if (mounted) setState(() => _done++);
      }
      if (!mounted) return;
      setState(() {
        _selected.removeAll(saved);
        _rebuildResults();
        _status = 'تم تأكيد حفظ ${saved.length}، تعذر حفظ $failed، '
            'المتبقي: ${_rows.length} (منها ${_rows.length - _plans.length} متعارض)';
        if (batch.cancelled) _status = 'أُوقفت العملية. ' + _status;
        if (failed > 0) {
          _error = 'بقيت السجلات التي لم يؤكد الخادم حفظها. أعد الفحص قبل المحاولة مجدداً.';
        }
      });
    } finally {
      if (mounted) setState(() { _busy = false; _batch = null; });
    }
  }

  Widget _header() => Padding(
    padding: const EdgeInsets.all(12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _scopeSection(),
        EmisSection(
            title: 'الموقع الجغرافي المستهدف',
            subtitle: 'مستورد من الإعدادات وقابل للتعديل',
            icon: Icons.location_on_outlined,
            children: [
              for (var i = 0; i < 4; i++)
                Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(children: [
                  Icon(_fields.contains(i) ? Icons.check_box : Icons.check_box_outline_blank, size: 18),
                  const SizedBox(width: 6),
                  Expanded(child: Text('${_labels[i]}: ${i < _target.length ? geoOptionLabel(_target[i]) : i == 3 && _target.length >= 3 ? "بدون ناحية" : "غير محدد"}')),
                ])),
              const SizedBox(height: 8),
              Text('الحقول المختارة: $_fieldLabel', style: Theme.of(context).textTheme.labelLarge),
              OutlinedButton.icon(
                onPressed: _busy || _tree.isEmpty ? null : _configure,
                icon: const Icon(Icons.edit_location_alt),
                label: const Text('تعديل القيم واختيار الحقول'),
              ),
              if (_tree.isNotEmpty)
                Text('عدد الدول في القائمة: ${_tree.length} — ${_freshCatalog ? 'محدثة من EMIS' : 'نسخة محلية؛ تعذر التحديث'}'),
              TextButton.icon(
                onPressed: _busy ? null : _loadDefaults,
                icon: const Icon(Icons.refresh),
                label: const Text('تحديث قائمة الدول واستعادة القيم الافتراضية'),
              ),
            ],
        ),
        EmisSection(title: 'الفحص والنتائج', icon: Icons.manage_search_rounded,
          subtitle: 'فحص الحقول المختارة ضمن النطاق المحدد دون تغيير السجلات',
          children: [
        FilledButton.icon(
          onPressed: _busy || _scopeBusy || !_configured ? null : _scan,
          icon: const Icon(Icons.manage_search),
          label: Text(_stageId.isEmpty ? 'فحص جميع الطلاب' : _roomId.isEmpty ? 'فحص طلاب الصف المحدد' : 'فحص طلاب الشعبة المحددة'),
        ),
        TextButton.icon(onPressed: _busy || _scopeBusy || !_configured ? null : () {
          _service.clearRosterCache(); _scan();
        }, icon: const Icon(Icons.refresh), label: const Text('تحديث قائمة الطلاب وإعادة الفحص')),
        if (_busy) LinearProgressIndicator(value: _total > 0 ? _done / _total : null),
        if (_batch != null) Wrap(spacing: 8, children: [
            OutlinedButton.icon(
              onPressed: _batch!.cancelled ? null : () => setState(() {
                if (_batch!.paused) { _batch!.resume(); } else { _batch!.pause(); }
              }),
              icon: Icon(_batch!.paused ? Icons.play_arrow : Icons.pause),
              label: Text(_batch!.paused ? 'استئناف' : 'إيقاف مؤقت')),
            OutlinedButton.icon(
              onPressed: _batch!.cancelled ? null : () => setState(() => _batch!.cancel()),
              icon: const Icon(Icons.stop), label: const Text('إلغاء بعد الطلب الحالي')),
          ]),
        if (_status.isNotEmpty) Text(_status),
          if (_scanSummary.isNotEmpty) Text(_scanSummary, style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800)),
        if (_error.isNotEmpty) Text(_error, style: TextStyle(fontFamily: 'Cairo', color: Theme.of(context).colorScheme.error)),
        if (_complete && _rows.length > _plans.length)
          const Text('السجلات المتعارضة تحتاج اختيار الحقول المرتبطة أو تصحيح الموقع؛ لا يمكن حفظها دون تغيير حقل غير مختار.'),
        if (_complete && _plans.isNotEmpty) ...[
          CheckboxListTile(
            value: _selected.length == _plans.length,
            onChanged: _busy ? null : (value) => setState(() {
              _selected.clear();
              if (value == true) _selected.addAll(_plans.keys);
            }),
            title: Text('تحديد الجميع (${_selected.length}/${_plans.length})'),
          ),
          FilledButton.icon(
            onPressed: _busy || _selected.isEmpty ? null :
                () => _save(_rows.where((s) => _selected.contains(_id(s))).toList()),
            icon: const Icon(Icons.save),
            label: const Text('حفظ الحقول المختارة للطلاب المحددين'),
          ),
        ],
        ]),
        if (_rows.isEmpty && !_busy)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Center(child: Text(_complete
                ? (_allRows.isEmpty ? 'لا يوجد طلاب ضمن النطاق المحدد.' : 'لا توجد اختلافات في الحقول المختارة ضمن النطاق.')
                : 'ابدأ الفحص لعرض النتائج.')),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: EmisPageScaffold(
      appBar: EmisPageAppBar(icon: Icons.edit_location_alt_rounded, title: const Text('التعديل السريع للعنوان')),
      body: ListView.builder(
        itemCount: _rows.length + 1,
        itemBuilder: (ctx, index) {
          if (index == 0) return _header();
          final student = _rows[index - 1];
          final id = _id(student);
          final plan = _plans[id];
          return Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: ListTile(
              leading: Checkbox(
                value: _selected.contains(id),
                onChanged: _busy || plan == null ? null : (value) => setState(() {
                  if (value == true) {
                    _selected.add(id);
                  } else {
                    _selected.remove(id);
                  }
                }),
              ),
              title: Text(_name(student)),
              subtitle: Text('${student['_stageName'] ?? ''} / ${student['_classRoomName'] ?? ''}\n'
                  'الموقع الحالي: ${_location(student)}\n'
                  '${plan == null ? "تعذر التطبيق: تعارض الحقول أو الموقع غير معروف" : "الموقع بعد التعديل: ${_pathLabel(plan)}"}'),
              trailing: IconButton(
                tooltip: 'حفظ الحقول المختارة لهذا الطالب',
                icon: const Icon(Icons.save_outlined),
                onPressed: _busy || plan == null ? null : () => _save([student]),
              ),
            ),
          );
        },
      ),
    ),
  );
}
