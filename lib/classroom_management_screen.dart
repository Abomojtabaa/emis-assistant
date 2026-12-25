import 'emis_page_design.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'emis_http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_core.dart';
import 'classroom_api.dart';
import 'emis_options.dart';

class ClassroomManagementScreen extends StatefulWidget {
  const ClassroomManagementScreen({
    super.key, required this.token, required this.schoolId,
  }) : guestTeachers = null, guestStudents = null;

  const ClassroomManagementScreen.guest({
    super.key, required List<Map<String, String>> teachers,
    required List<Map<String, String>> students,
  }) : token = '', schoolId = '', guestTeachers = teachers, guestStudents = students;

  final String token;
  final String schoolId;
  final List<Map<String, String>>? guestTeachers;
  final List<Map<String, String>>? guestStudents;

  @override
  State<ClassroomManagementScreen> createState() => _ClassroomManagementScreenState();
}

class _ClassroomManagementScreenState extends State<ClassroomManagementScreen> {
  static const _guestKey = 'guest_classrooms_v1';
  final _client = http.sessionClient(
    timeout: const Duration(seconds: 30), readRetries: 1,
  );
  late final ClassroomApi _api = ClassroomApi(widget.token, widget.schoolId, _client);
  bool get _guest => widget.guestTeachers != null;
  bool _busy = true;
  String? _error; // Guest-mode local storage only.
  final _loadState = ClassroomLoadState();
  bool _loading = false, _guestLoaded = false;
  bool get _roomsKnown => _guest ? _guestLoaded : _loadState.hasData(ClassroomDataset.rooms);
  bool get _stagesKnown => _guest ? _guestLoaded : _loadState.hasData(ClassroomDataset.stages);
  bool _ready(Iterable<ClassroomDataset> parts) => _guest
      ? _guestLoaded && _error == null : _loadState.readyFor(parts);
  bool get _canAdd => !_busy && _ready(ClassroomDataset.values) &&
      _stages.isNotEmpty && _teachers.isNotEmpty &&
      _choices('classroomgender').isNotEmpty && _choices('language').isNotEmpty;
  bool get _canEdit => !_busy && _ready(const [
    ClassroomDataset.rooms, ClassroomDataset.teachers, ClassroomDataset.options,
  ]) && _teachers.isNotEmpty && _choices('classroomgender').isNotEmpty &&
      _choices('language').isNotEmpty;
  bool get _canAssign => !_busy && _ready(const [
    ClassroomDataset.rooms, ClassroomDataset.teachers,
  ]) && _teachers.isNotEmpty;
  List<ClassroomRecord> _rooms = [], _teachers = [], _stages = [];
  ClassroomRecord _options = {};
  final Map<String, Map<String, String>> _lastSubmitted = {};
  String? _filter;
  String _query = '';

  // Store only assignment IDs, scoped to the authenticated account, school,
  // academic year and classroom. Never store the token in preferences.
  String? get _accountScope {
    try {
      final parts = widget.token.trim().split(' ').last.split('.');
      if (parts.length != 3) return null;
      final claims = jsonDecode(utf8.decode(base64Url.decode(
        base64Url.normalize(parts[1]),
      )));
      if (claims is! Map) return null;
      final id = claims['sub'] ?? claims['nameid'] ??
          claims['http://schemas.xmlsoap.org/ws/2005/05/identity/claims/nameidentifier'];
      final value = id?.toString().trim() ?? '';
      if (value.isEmpty) return null;
      return base64Url.encode(utf8.encode(value));
    } catch (_) {
      return null;
    }
  }

  String _roomCacheId(ClassroomRecord room) =>
      '${room['academicYearId'] ?? ''}:${_id(room)}';

  String? _preferenceKey(ClassroomRecord room) {
    final account = _accountScope;
    final year = room['academicYearId']?.toString().trim() ?? '';
    if (_guest || account == null || year.isEmpty) return null;
    return 'classroom_assignments_v1:$account:${widget.schoolId}:$year:${_id(room)}';
  }

  Future<void> _restoreAssignments() async {
    if (_guest) return;
    final prefs = await SharedPreferences.getInstance();
    for (final room in _rooms) {
      final key = _preferenceKey(room);
      final roomKey = _roomCacheId(room);
      final live = ClassroomApi.assignmentsFromRoom(room);
      if (live != null) {
        _lastSubmitted.remove(roomKey);
        if (key != null) await prefs.remove(key);
        continue;
      }
      if (key == null) continue;
      final saved = prefs.getString(key);
      if (saved == null) continue;
      try {
        final raw = jsonDecode(saved);
        if (raw is Map && raw.values.every((v) => v is String)) {
          _lastSubmitted[roomKey] = Map<String, String>.from(raw);
        }
      } catch (_) {
        // A damaged cache is never considered a server result.
      }
    }
  }

  Future<void> _rememberAssignment(
    ClassroomRecord room, Map<String, String> assignments,
  ) async {
    _lastSubmitted[_roomCacheId(room)] = Map.of(assignments);
    final key = _preferenceKey(room);
    if (key == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(key, jsonEncode(assignments))) {
        _message('حُفظ التوزيع في EMIS لكن تعذر حفظ نسخة محلية.');
      }
    } catch (_) {
      _message('حُفظ التوزيع في EMIS لكن تعذر حفظ نسخة محلية.');
    }
  }

  String _id(ClassroomRecord record) =>
      '${record['id'] ?? record['value'] ?? record['stageId'] ?? ''}';
  String _stageId(ClassroomRecord record) =>
      '${record['value'] ?? record['id'] ?? record['stageId'] ?? ''}';
  String _label(ClassroomRecord record) =>
      '${record['displayName'] ?? record['name'] ?? record['label'] ?? record['stageName'] ?? _id(record)}';
  String _teacherLabel(ClassroomRecord record) {
    final full = '${record['employeeFullName'] ?? ''}'.trim();
    if (full.isNotEmpty) return full;
    return ['name', 'fatherName', 'grandFatherName']
        .map((k) => '${record[k] ?? ''}'.trim())
        .where((s) => s.isNotEmpty).join(' ');
  }
  String _teacherName(String id) {
    for (final teacher in _teachers) {
      if (_id(teacher) == id) return _teacherLabel(teacher);
    }
    return id.isEmpty ? 'غير محدد' : 'معلم رقم $id';
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  static const _partLabels = {
    ClassroomDataset.rooms: 'الشعب',
    ClassroomDataset.teachers: 'المعلمون',
    ClassroomDataset.stages: 'الصفوف',
    ClassroomDataset.options: 'خيارات الشعب',
  };
  static const _partEndpoints = {
    ClassroomDataset.rooms: 'classroom/getallclassrooms',
    ClassroomDataset.teachers: 'classroom/getteachersbyschool',
    ClassroomDataset.stages: 'selectoption/getschoolstages',
    ClassroomDataset.options: 'classroom/getallclassroomsoptions',
  };

  void _normalizeTeachers() {
    _teachers = {for (final t in _teachers) if (_id(t).isNotEmpty) _id(t): t}.values.toList()
      ..sort((a, b) => _teacherLabel(a).compareTo(_teacherLabel(b)));
  }

  void _normalizeStages() {
    _stages = {for (final s in _stages) if (_stageId(s).isNotEmpty) _stageId(s): s}.values.toList();
    if (!_stages.any((s) => _stageId(s) == _filter)) _filter = null;
  }

  Future<void> _loadPart<T>(ClassroomDataset part,
      Future<T> Function() fetch, void Function(T) apply) async {
    final watch = Stopwatch()..start();
    try {
      final value = await fetch();
      if (!mounted) return;
      setState(() {
        apply(value);
        _loadState.succeed(part);
      });
    } catch (error) {
      if (!mounted) return;
      final detail = classroomLoadDiagnostic(error, watch.elapsedMilliseconds);
      final diagnostic = error is ClassroomRequestFailure ? detail
          : '${_partEndpoints[part]}: $detail';
      // Never print the exception itself, response body or authorization.
      debugPrint('Classroom load: $diagnostic');
      setState(() => _loadState.fail(part, diagnostic));
    }
  }

  Future<void> _load({bool failedOnly = false, bool keepBusy = false}) async {
    if (!mounted || _loading) return;
    setState(() { _busy = true; _loading = true; _error = null; });
    try {
      if (_guest) {
        final students = widget.guestStudents!;
        final stages = <String>{for (final s in students) if ((s['stage'] ?? '').isNotEmpty) s['stage']!};
        _stages = [for (final stage in stages) {'id': stage, 'name': stage}];
        _teachers = widget.guestTeachers!.map((t) => ClassroomRecord.from(t)).toList();
        _options = {
          'classroomgender': ['بنين', 'بنات', 'مختلط'],
          'language': ['العربية', 'الكردية', 'التركمانية', 'الإنكليزية'],
        };
        final prefs = await SharedPreferences.getInstance();
        final saved = prefs.getString(_guestKey);
        if (saved != null) {
          _rooms = ClassroomApi.records(jsonDecode(saved));
          for (final room in _rooms) {
            final stage = '${room['stageId']}';
            if (stages.add(stage)) _stages.add({'id': stage, 'name': room['stageName']});
          }
        } else {
          final seed = <String, ClassroomRecord>{};
          for (final s in students) {
            final stage = s['stage'] ?? '';
            final room = s['room'] ?? '';
            if (stage.isEmpty || room.isEmpty) continue;
            final id = '$stage:$room';
            final entry = seed.putIfAbsent(id, () => {
              'id': id, 'name': room.replaceFirst('الشعبة ', ''),
              'stageId': stage, 'stageName': stage, 'maxCapacity': 40,
              'totalActiveStudents': 0, 'teacherAssignments': <ClassroomRecord>[],
            });
            entry['totalActiveStudents'] = (entry['totalActiveStudents'] as int) + 1;
          }
          _rooms = seed.values.toList();
        }
        _normalizeTeachers();
        _normalizeStages();
        _guestLoaded = true;
      } else {
        final targets = _loadState.targets(failedOnly: failedOnly);
        // Each task handles its own error and publishes successful data
        // immediately. Failure of a catalog cannot hide the classroom list.
        await Future.wait<void>([
          if (targets.contains(ClassroomDataset.rooms))
            _loadPart(ClassroomDataset.rooms, _api.classrooms, (value) => _rooms = value),
          if (targets.contains(ClassroomDataset.teachers))
            _loadPart(ClassroomDataset.teachers, _api.teachers, (value) {
              _teachers = value;
              _normalizeTeachers();
            }),
          if (targets.contains(ClassroomDataset.stages))
            _loadPart(ClassroomDataset.stages, _api.stages, (value) {
              _stages = value;
              _normalizeStages();
            }),
          if (targets.contains(ClassroomDataset.options))
            _loadPart(ClassroomDataset.options, _api.options, (value) => _options = value),
        ]);
        if (mounted && targets.contains(ClassroomDataset.rooms) &&
            _loadState.ready(ClassroomDataset.rooms)) {
          try { await _restoreAssignments(); } catch (_) { /* Optional cache. */ }
        }
      }
    } catch (_) {
      if (mounted) _error = 'تعذر تحميل البيانات المحلية. أعد المحاولة.';
    } finally {
      if (mounted) setState(() { _loading = false; _busy = keepBusy; });
    }
  }

  void _message(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _saveGuest(List<ClassroomRecord> rooms) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_guestKey, jsonEncode(rooms))) {
      throw StateError('تعذر الحفظ المحلي');
    }
    _rooms = rooms;
  }

  Map<int, String> _choices(String key) {
    final values = _options[key];
    if (values is! List) return {};
    // The recorded catalog is ordered and uses one-based numeric enum IDs.
    return {for (var i = 0; i < values.length; i++) i + 1: values[i].toString()};
  }

  Widget _teacherPicker(String title, String? selected, ValueChanged<String?> change) {
    final values = {for (final t in _teachers) _id(t): _teacherLabel(t)};
    if (selected != null && !values.containsKey(selected)) values[selected] = _teacherName(selected);
    return DropdownButtonFormField<String>(
      key: ValueKey(selected),
      value: selected, isExpanded: true,
      decoration: InputDecoration(labelText: title, border: const OutlineInputBorder()),
      items: [
        for (final entry in values.entries)
          DropdownMenuItem(value: entry.key, child: Text(entry.value, overflow: TextOverflow.ellipsis)),
      ],
      onChanged: change,
    );
  }

  Future<void> _editRoom(ClassroomRecord room) async {
    if (!_canEdit || room['isDisabled'] == true) return;
    if (!_guest) {
      setState(() => _busy = true);
      try {
        final fresh = await _api.classroom(_id(room));
        if (fresh['isDisabled'] == true ||
            ClassroomApi.assignmentsFromRoom(fresh) == null) {
          throw StateError('تعذر استيراد التوزيع السابق');
        }
        if (!mounted) return;
        room = fresh;
        final index = _rooms.indexWhere((r) => _id(r) == _id(room));
        if (index >= 0) _rooms[index] = fresh;
      } catch (_) {
        _message('تعذر تحميل بيانات الشعبة وتوزيعها. أعد المحاولة.');
        return;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
    if (!mounted) return;
    // Guest data is separate from EMIS. Do not move or rename populated
    // classrooms because their student membership is keyed by stage/name.
    final populated = _guest && _count(room['totalActiveStudents']) > 0;
    final genders = _choices('classroomgender');
    final languages = _choices('language');
    String name = '${room['name'] ?? ''}';
    String capacity = '${room['maxCapacity'] ?? 40}';
    String? supervisor = room['supervisorId']?.toString();
    int? gender = int.tryParse('${room['classRoomGender'] ?? ''}');
    int? language = int.tryParse('${room['language'] ?? ''}');
    if (!genders.containsKey(gender)) gender = null;
    if (!languages.containsKey(language)) language = null;
    bool special = room['specialEducation'] == true;
    final form = GlobalKey<FormState>();
    final confirmed = await showDialog<bool>(
      context: context, builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(_guest ? 'تعديل بيانات الشعبة التجريبية' : 'تعديل بيانات الشعبة'),
          content: SizedBox(width: 440, child: SingleChildScrollView(
            child: Form(key: form, child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('${room['stageName'] ?? ''}'),
              if (!_guest) const Text('الصف ثابت لحماية ارتباط الطلاب والمواد. يُحفظ التوزيع السابق دون تغيير.'),
              const SizedBox(height: 12),
              TextFormField(initialValue: name, enabled: !populated,
                decoration: const InputDecoration(labelText: 'اسم الشعبة'),
                onChanged: (v) => name = v,
                validator: (v) => (v ?? '').trim().isEmpty ? 'أدخل الاسم' : null),
              if (populated) const Text('لا يمكن تغيير اسم الشعبة التجريبية المرتبطة بطلاب.'),
              const SizedBox(height: 12),
              TextFormField(initialValue: capacity, keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'الطاقة الاستيعابية'),
                onChanged: (v) => capacity = v,
                validator: (v) => (int.tryParse(v ?? '') ?? 0) <= 0 ||
                  (int.tryParse(v ?? '') ?? 0) < _count(room['totalActiveStudents'])
                    ? 'أدخل عدداً صالحاً لا يقل عن عدد الطلاب' : null),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(value: gender,
                decoration: const InputDecoration(labelText: 'نوع الشعبة'),
                items: [for (final e in genders.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) => update(() => gender = v)),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(value: language,
                decoration: const InputDecoration(labelText: 'لغة التدريس'),
                items: [for (final e in languages.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) => update(() => language = v)),
              SwitchListTile(title: const Text('تربية خاصة'), value: special,
                onChanged: (v) => update(() => special = v)),
              _teacherPicker('مرشد الشعبة', supervisor, (v) => update(() => supervisor = v)),
            ])),
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('إلغاء')),
            FilledButton(onPressed: (!_guest && (gender == null || language == null || supervisor == null)) ? null : () {
              if (form.currentState!.validate()) Navigator.pop(dialog, true);
            }, child: const Text('حفظ التعديلات')),
          ],
        ),
      ),
    );
    if (!mounted || confirmed != true) return;
    if (_rooms.any((r) => _id(r) != _id(room) &&
        r['stageId'] == room['stageId'] && r['name'] == name.trim())) {
      _message('يوجد اسم شعبة مماثل في هذا الصف.'); return;
    }
    setState(() => _busy = true);
    try {
      if (!_guest) {
        final updated = await _api.update(original: room, name: name,
          gender: gender!, language: language!, special: special,
          capacity: int.parse(capacity), supervisor: supervisor!);
        final index = _rooms.indexWhere((r) => _id(r) == _id(room));
        if (index >= 0) _rooms[index] = updated;
        try {
          final stage = '${updated['stageId']}';
          final normalized = EmisOptions.parseList(await _api.roomOptions(stage));
          if (normalized.isNotEmpty) {
            await AppCore.setTeacherDropdownOptions(
              {'classRoomId:$stage': normalized}, schoolId: widget.schoolId);
            AppCore.cachedClassRoomsByStage[stage] = normalized;
          }
        } catch (_) { _message('تم الحفظ؛ قد تحتاج قوائم الطلاب إلى تحديث.'); }
        if (mounted) await _load(keepBusy: true);
        if (mounted) {
          final index = _rooms.indexWhere((r) => _id(r) == _id(room));
          if (index >= 0) setState(() => _rooms[index] = updated);
          _message('تم تعديل بيانات الشعبة وتأكيد بقاء توزيع المعلمين.');
        }
        return;
      }
      await _saveGuest([for (final r in _rooms) if (_id(r) == _id(room)) {
        ...r, 'name': name.trim(), 'maxCapacity': int.parse(capacity),
        'classRoomGender': gender, 'language': language,
        'supervisorId': supervisor, 'specialEducation': special,
      } else r]);
      _message('تم تعديل بيانات الشعبة التجريبية.');
    } catch (_) {
      if (!_guest && mounted) await _load(keepBusy: true);
      _message('تعذر تأكيد حفظ بيانات الشعبة والتوزيع. راجع البيانات قبل إعادة المحاولة.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    if (!_canAdd) return;
    if (_stages.isEmpty || _teachers.isEmpty) {
      _message('يلزم توفر صفوف ومعلمين نشطين قبل إنشاء شعبة.'); return;
    }
    final genders = _choices('classroomgender');
    final languages = _choices('language');
    if (genders.isEmpty || languages.isEmpty) {
      _message('تعذر استيراد خيارات نوع الشعبة أو اللغة.'); return;
    }
    final name = TextEditingController();
    final capacity = TextEditingController(text: '40');
    final form = GlobalKey<FormState>();
    String? stage = _filter, supervisor;
    int? gender, language;
    bool special = false;
    final confirmed = await showDialog<bool>(context: context, builder: (dialog) =>
      StatefulBuilder(builder: (context, update) => AlertDialog(
        title: const Text('إضافة شعبة جديدة'),
        content: SizedBox(width: 460, child: SingleChildScrollView(child: Form(key: form,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(controller: name, decoration: const InputDecoration(labelText: 'اسم الشعبة (مثلاً أ)'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'أدخل اسم الشعبة' : null),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(value: stage, isExpanded: true,
              decoration: const InputDecoration(labelText: 'الصف الدراسي'),
              items: [for (final s in _stages) DropdownMenuItem(value: _stageId(s), child: Text(_label(s), overflow: TextOverflow.ellipsis))],
              onChanged: (v) => update(() => stage = v),
              validator: (v) => v == null ? 'اختر الصف' : null),
            DropdownButtonFormField<int>(value: gender, decoration: const InputDecoration(labelText: 'نوع الشعبة'),
              items: [for (final e in genders.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => update(() => gender = v),
              validator: (v) => v == null ? 'اختر النوع' : null),
            DropdownButtonFormField<int>(value: language, decoration: const InputDecoration(labelText: 'لغة التدريس'),
              items: [for (final e in languages.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => update(() => language = v),
              validator: (v) => v == null ? 'اختر اللغة' : null),
            TextFormField(controller: capacity, keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'الطاقة الاستيعابية'),
              validator: (v) => (int.tryParse(v ?? '') ?? 0) <= 0 ? 'أدخل عدداً موجباً' : null),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('تربية خاصة'),
              value: special, onChanged: (v) => update(() => special = v)),
            _teacherPicker('مرشد الشعبة', supervisor, (v) => update(() => supervisor = v)),
            if (supervisor == null) const Padding(padding: EdgeInsets.only(top: 8), child: Text('اختر أحد المعلمين مرشداً للشعبة')),
          ])))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('إلغاء')),
          FilledButton(onPressed: supervisor == null ? null : () {
            if (form.currentState!.validate()) Navigator.pop(dialog, true);
          }, child: const Text('حفظ الشعبة')),
        ],
      )));
    final roomName = name.text.trim();
    final maxCapacity = int.tryParse(capacity.text);
    name.dispose();
    capacity.dispose();
    final chosenStage = stage;
    final chosenGender = gender;
    final chosenLanguage = language;
    final chosenSupervisor = supervisor;
    if (!mounted || confirmed != true || chosenStage == null || chosenSupervisor == null ||
        chosenGender == null || chosenLanguage == null || maxCapacity == null) return;
    if (_rooms.any((r) => '${r['stageId']}' == stage && '${r['name']}'.trim() == roomName && r['isDisabled'] != true)) {
      _message('يوجد اسم شعبة مماثل في هذا الصف.'); return;
    }
    setState(() => _busy = true);
    String? createdId;
    try {
      if (_guest) {
        final id = 'guest-${DateTime.now().microsecondsSinceEpoch}';
        await _saveGuest([..._rooms, {
          'id': id, 'name': roomName, 'stageId': stage,
          'stageName': _label(_stages.firstWhere((s) => _stageId(s) == stage)),
          'supervisorId': supervisor, 'classRoomGender': gender, 'language': language,
          'specialEducation': special, 'maxCapacity': maxCapacity,
          'totalActiveStudents': 0, 'teacherAssignments': <ClassroomRecord>[],
        }]);
        createdId = id;
      } else {
        createdId = await _api.add(name: roomName, stage: chosenStage, gender: chosenGender,
            language: chosenLanguage, special: special, capacity: maxCapacity, supervisor: chosenSupervisor);
        try {
          final rooms = await _api.roomOptions(chosenStage);
          final normalized = EmisOptions.parseList(rooms);
          if (normalized.isEmpty) throw StateError('Empty classroom catalog');
          await AppCore.setTeacherDropdownOptions(
            {'classRoomId:$chosenStage': normalized}, schoolId: widget.schoolId,
          );
          AppCore.cachedClassRoomsByStage[chosenStage] = normalized;
        } catch (_) {
          _message('تم إنشاء الشعبة؛ قد يتطلب تحديث قوائم الطلاب إعادة الدخول.');
        }
      }
      if (!mounted) return;
      await _load(keepBusy: true);
      if (!mounted) return;
      _message('تم إنشاء الشعبة بنجاح. اختر توزيع المعلمين من قائمة الشعب.');
      setState(() => _filter = stage);
    } catch (_) {
      if (mounted) {
        await _load(keepBusy: true);
        _message(createdId == null
            ? 'تعذر تأكيد إنشاء الشعبة. راجع القائمة قبل إعادة المحاولة.'
            : 'تم إنشاء الشعبة لكن تعذر تحديث القائمة.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _assign(ClassroomRecord room) async {
    if (!_canAssign || room['isDisabled'] == true) return;
    final id = _id(room);
    final stage = '${room['stageId']}';
    setState(() => _busy = true);
    List<ClassroomRecord> subjects;
    try {
      if (_guest) {
        final names = <String>{'اللغة العربية', 'الرياضيات', 'العلوم', 'اللغة الإنكليزية',
          ...widget.guestTeachers!.map((t) => t['specialty'] ?? '').where((s) => s.isNotEmpty)};
        subjects = [for (final s in names) {'id': s, 'name': s, 'isOptional': false}];
      } else {
        // Do not open an editor with a stale classroom snapshot.
        final results = await Future.wait<dynamic>([
          _api.subjects(stage), _api.classroom(id),
        ]);
        subjects = results[0] as List<ClassroomRecord>;
        final freshRoom = results[1] as ClassroomRecord;
        if (freshRoom['isDisabled'] == true ||
            '${freshRoom['stageId']}' != stage) {
          throw StateError('تغيرت بيانات الشعبة؛ حدّث القائمة');
        }
        if (ClassroomApi.assignmentsFromRoom(freshRoom) == null) {
          throw StateError('تعذر قراءة التوزيع من تفاصيل الشعبة');
        }
        room = freshRoom;
        final index = _rooms.indexWhere((r) => _id(r) == id);
        if (index >= 0) _rooms[index] = freshRoom;
        if (ClassroomApi.assignmentsFromRoom(room) != null) {
          _lastSubmitted.remove(_roomCacheId(room));
          final key = _preferenceKey(room);
          if (key != null) {
            try {
              final prefs = await SharedPreferences.getInstance();
              await prefs.remove(key);
            } catch (_) { /* A live result always wins. */ }
          }
        }
      }
      subjects = {for (final s in subjects) if (_id(s).isNotEmpty) _id(s): s}.values.toList();
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        _message('تعذر تحديث الشعبة أو تحميل مواد الصف. أعد المحاولة.');
      }
      return;
    }
    if (!mounted) return;
    if (subjects.isEmpty || _teachers.isEmpty) {
      setState(() => _busy = false);
      _message('لا تتوفر مواد أو معلمون للتوزيع.'); return;
    }
    final live = ClassroomApi.assignmentsFromRoom(room);
    final known = live != null;
    final cached = known ? null : _lastSubmitted[_roomCacheId(room)];
    final selected = <String, String>{...?live, ...?cached};
    final currentSubjectIds = subjects.map(_id).toSet();
    final hidden = selected.keys.where((s) => !currentSubjectIds.contains(s)).toList();
    if (known && hidden.isNotEmpty) {
      setState(() => _busy = false);
      _message('توجد تعيينات لمواد غير موجودة في القائمة الحالية. لم تُفتح شاشة الحفظ حفاظاً عليها.');
      return;
    }
    selected.removeWhere((subject, _) => !currentSubjectIds.contains(subject));
    final original = Map<String, String>.of(selected);
    var acknowledged = known;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) {
          final theme = Theme.of(context);
          final colors = theme.colorScheme;
          final required = subjects.where((s) => s['isOptional'] != true).toList();
          final ready = required.every((s) => selected.containsKey(_id(s)));
          final changed = original.length != selected.length ||
              selected.entries.any((e) => original[e.key] != e.value);
          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('توزيع المعلمين', style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 4),
                  Text('${room['stageName'] ?? ''} · الشعبة ${room['name']}',
                    style: theme.textTheme.bodyMedium),
                ],
              ),
              content: SizedBox(
                width: 540,
                child: SingleChildScrollView(child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: known ? colors.primaryContainer : colors.tertiaryContainer,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Icon(known ? Icons.cloud_done_outlined : Icons.info_outline),
                            const SizedBox(width: 8),
                            Expanded(child: Text(
                              known ? (_guest ? 'التوزيع التجريبي المحفوظ' : 'التوزيع المستورد من EMIS')
                                : cached != null ? 'آخر نسخة محلية من التوزيع' : 'التوزيع السابق غير متاح من الخادم',
                              style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold),
                            )),
                          ]),
                          if (!known) ...[
                            const SizedBox(height: 6),
                            Text(cached != null
                              ? 'هذه نسخة محلية من آخر استيراد أو إرسال ناجح، وقد لا تشمل التعديلات من أجهزة أخرى.'
                              : 'أعاد EMIS حقلاً فارغاً (null)، وليس قائمة تعيينات مؤكدة. راجع التوزيع الرسمي قبل إعادة إدخاله.'),
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('أفهم أن الحفظ قد يستبدل التوزيع السابق'),
                              value: acknowledged,
                              onChanged: (v) => update(() => acknowledged = v == true),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(children: [
                      Expanded(child: Text('المواد الموزعة', style: theme.textTheme.titleMedium)),
                      Text('${selected.length} / ${subjects.length}',
                        style: theme.textTheme.titleMedium),
                    ]),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: LinearProgressIndicator(
                        value: selected.length / subjects.length,
                        minHeight: 7,
                      ),
                    ),
                    const SizedBox(height: 18),
                    for (final subject in subjects)
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(12),
                        decoration: EmisDesign.panelDecoration(theme.brightness == Brightness.dark),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(children: [
                              Icon(selected.containsKey(_id(subject))
                                ? Icons.check_circle_outline : Icons.menu_book_outlined,
                                color: colors.primary, size: 20),
                              const SizedBox(width: 8),
                              Expanded(child: Text(_label(subject),
                                style: theme.textTheme.titleSmall)),
                              if (subject['isOptional'] == true)
                                Text('اختيارية', style: theme.textTheme.labelSmall),
                            ]),
                            const SizedBox(height: 10),
                            _teacherPicker('المعلم', selected[_id(subject)], (v) => update(() {
                              if (v != null) selected[_id(subject)] = v;
                            })),
                            if (subject['isOptional'] == true && selected.containsKey(_id(subject)))
                              Align(alignment: AlignmentDirectional.centerEnd,
                                child: TextButton(onPressed: () => update(() => selected.remove(_id(subject))),
                                  child: const Text('إزالة الاختيار'))),
                          ],
                        ),
                      ),
                  ],
                )),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('إلغاء')),
                FilledButton.icon(
                  onPressed: !acknowledged || !ready || selected.isEmpty ||
                      (known && !changed) ? null : () => Navigator.pop(dialog, true),
                  icon: const Icon(Icons.check),
                  label: const Text('مراجعة وحفظ'),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (!mounted) return;
    if (confirmed != true) { setState(() => _busy = false); return; }
    final finalConfirm = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
      title: const Text('تأكيد توزيع المعلمين'),
      content: Text('سيتم إرسال ${selected.length} تعيينات لهذه الشعبة دفعة واحدة. قد تستبدل التعيينات السابقة. هل تؤكد الحفظ؟'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('تأكيد الحفظ')),
      ],
    ));
    if (!mounted) return;
    if (finalConfirm != true) { setState(() => _busy = false); return; }
    try {
      if (_guest) {
        await _saveGuest([for (final r in _rooms) if (_id(r) == id) {
          ...r, 'teacherAssignments': [for (final e in selected.entries)
            {'subjectId': e.key, 'employeeId': e.value}],
        } else r]);
      } else {
        final before = await _api.classroom(id);
        if ('${before['stageId']}' != stage || before['isDisabled'] == true ||
            !ClassroomApi.sameAssignments(live, ClassroomApi.assignmentsFromRoom(before))) {
          throw StateError('تغير توزيع الشعبة قبل الحفظ');
        }
        await _api.assign(id, selected);
        final after = await _api.classroom(id);
        if (!ClassroomApi.sameAssignments(selected, ClassroomApi.assignmentsFromRoom(after))) {
          throw StateError('لم يؤكد الخادم حفظ التوزيع');
        }
        await _rememberAssignment(after, selected);
      }
      _message('تم حفظ توزيع المعلمين بنجاح.');
      if (mounted) {
        await _load(keepBusy: true);
        if (!_guest && mounted) {
          final fresh = await _api.classroom(id);
          final index = _rooms.indexWhere((r) => _id(r) == id);
          if (index >= 0 && mounted) setState(() => _rooms[index] = fresh);
        }
      }
    } catch (_) {
      _message('تعذر تأكيد حفظ توزيع المعلمين. تحقق من EMIS قبل إعادة الإرسال.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  int _count(dynamic value) => int.tryParse('${value ?? ''}') ?? 0;

  Widget _stat(IconData icon, String value, String label) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Expanded(child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(children: [
        Icon(icon, color: colors.primary, size: 21),
        const SizedBox(height: 6),
        Text(value, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
        Text(label, textAlign: TextAlign.center, style: theme.textTheme.labelSmall),
      ]),
    ));
  }

  Widget _summary(List<ClassroomRecord> visible) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = visible.where((r) => r['isDisabled'] != true).toList();
    final students = active.fold<int>(0, (sum, r) => sum + _count(r['totalActiveStudents']));
    final capacity = active.fold<int>(0, (sum, r) => sum + _count(r['maxCapacity']));
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: EmisDesign.panelDecoration(theme.brightness == Brightness.dark),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(color: colors.surface.withOpacity(.8), borderRadius: BorderRadius.circular(14)),
            child: Icon(Icons.meeting_room_outlined, color: colors.primary, size: 26),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('إدارة الصفوف والشعب', style: theme.textTheme.titleLarge?.copyWith(
              color: colors.onSurface, fontWeight: FontWeight.w900)),
            const SizedBox(height: 4),
            Text('المرشدون · الطاقة الاستيعابية · توزيع المعلمين',
              style: theme.textTheme.bodySmall),
          ])),
        ]),
        const SizedBox(height: 16),
        Row(children: [
          _stat(Icons.groups_outlined, _roomsKnown ? '${visible.length}' : '—', 'الشعب'),
          const SizedBox(width: 8),
          _stat(Icons.school_outlined, _roomsKnown ? '$students' : '—', 'الطلاب'),
          const SizedBox(width: 8),
          _stat(Icons.event_seat_outlined, _roomsKnown ? '$capacity' : '—', 'الاستيعاب'),
        ]),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: _canAdd ? _add : null,
          icon: const Icon(Icons.add),
          label: const Text('إضافة شعبة جديدة'),
        ),
      ]),
    );
  }

  Widget _roomCard(ClassroomRecord room) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final disabled = room['isDisabled'] == true;
    final supervisor = _teacherName('${room['supervisorId'] ?? ''}');
    final students = _count(room['totalActiveStudents']);
    final capacity = _count(room['maxCapacity']);
    final fraction = capacity > 0 ? (students / capacity).clamp(0.0, 1.0).toDouble() : 0.0;
    final live = ClassroomApi.assignmentsFromRoom(room);
    final cached = live == null ? _lastSubmitted[_roomCacheId(room)] : null;
    final status = live != null ? '${live.length} مادة موزعة'
        : cached != null ? '${cached.length} مادة · نسخة محلية'
        : 'يُحمّل التوزيع عند فتح الشعبة';
    final fillColor = capacity > 0 && students >= capacity ? colors.tertiary : colors.primary;
    return DecoratedBox(
      decoration: EmisDesign.panelDecoration(theme.brightness == Brightness.dark),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              width: 48, height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text('${room['name'] ?? '—'}',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge?.copyWith(
                  color: colors.onPrimaryContainer, fontWeight: FontWeight.bold)),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('الشعبة ${room['name'] ?? '—'}',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
              Text('${room['stageName'] ?? room['stageId'] ?? ''}',
                style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
            ])),
            if (disabled)
              Icon(Icons.block, color: colors.error, semanticLabel: 'شعبة غير مفعلة'),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Icon(Icons.person_outline, size: 19, color: colors.onSurfaceVariant),
            const SizedBox(width: 7),
            Expanded(child: Text('المرشد: $supervisor', style: theme.textTheme.bodyMedium)),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: Text('الإشغال', style: theme.textTheme.labelMedium)),
            Text('$students / ${capacity > 0 ? capacity : '—'}',
              style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.bold)),
          ]),
          const SizedBox(height: 7),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(
              value: fraction, minHeight: 7, color: fillColor,
              backgroundColor: colors.surfaceContainerHighest,
            ),
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: colors.outlineVariant),
          const SizedBox(height: 12),
          Row(children: [
            Icon(live != null ? Icons.check_circle_outline :
              cached != null ? Icons.history : Icons.info_outline,
              color: live != null ? colors.primary : colors.onSurfaceVariant, size: 18),
            const SizedBox(width: 6),
            Expanded(child: Text(status, style: theme.textTheme.bodySmall)),
          ]),
          if (!disabled) ...[
            const SizedBox(height: 10),
            FilledButton.tonalIcon(
              onPressed: _canAssign ? () => _assign(room) : null,
              icon: const Icon(Icons.assignment_ind_outlined),
              label: const Text('إدارة توزيع المعلمين'),
            ),
          ],
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _canEdit && !disabled ? () => _editRoom(room) : null,
            icon: const Icon(Icons.edit_outlined),
            label: const Text('تعديل بيانات الشعبة'),
          ),
          if (disabled) Text('شعبة غير مفعلة', style: TextStyle(fontFamily: 'Cairo', color: colors.error)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final query = _query.trim().toLowerCase();
    final visible = _rooms.where((r) {
      if (_filter != null && '${r['stageId']}' != _filter) return false;
      final name = 'الشعبة ${r['name'] ?? ''} ${r['stageName'] ?? ''} '
          '${_teacherName('${r['supervisorId'] ?? ''}')}';
      return query.isEmpty || name.toLowerCase().contains(query);
    }).toList();
    return Directionality(
      textDirection: TextDirection.rtl,
      child: EmisPageScaffold(
        appBar: EmisPageAppBar(icon: Icons.meeting_room_outlined, 
          title: const Text('إدارة الشعب'),
          actions: [
            IconButton(tooltip: 'تحديث الشعب', onPressed: _busy ? null : _load,
              icon: const Icon(Icons.refresh)),
          ],
        ),
        body: SafeArea(child: Column(children: [
          if (_busy) const LinearProgressIndicator(),
          Expanded(child: RefreshIndicator(
            onRefresh: () async { if (!_busy) await _load(); },
            child: LayoutBuilder(builder: (context, constraints) {
              final padding = constraints.maxWidth > 1100
                  ? (constraints.maxWidth - 1040) / 2 : 14.0;
              return CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(padding, 12, padding, 12),
                    sliver: SliverToBoxAdapter(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_guest) const Padding(padding: EdgeInsets.only(bottom: 12),
                          child: Text('بيانات تجريبية محفوظة محلياً فقط')),
                        _summary(visible),
                        if (!_guest && _api.teacherRosterNotice != null &&
                            _loadState.ready(ClassroomDataset.teachers))
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text(_api.teacherRosterNotice!,
                                style: theme.textTheme.bodySmall),
                          ),
                        if (_error != null || _loadState.errors.isNotEmpty) Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Card(child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(children: [
                              if (_error != null)
                                Text(_error!, style: TextStyle(fontFamily: 'Cairo', color: colors.error)),
                              for (final entry in _loadState.errors.entries) ...[
                                Text('تعذر تحميل ${_partLabels[entry.key]}${_loadState.hasData(entry.key) ? ' — عرض آخر بيانات ناجحة' : ''}',
                                  style: TextStyle(fontFamily: 'Cairo', color: colors.error, fontWeight: FontWeight.bold)),
                                Text(entry.value, textDirection: TextDirection.ltr,
                                  style: theme.textTheme.bodySmall),
                                const SizedBox(height: 6),
                              ],
                              TextButton(onPressed: _busy ? null : () => _load(failedOnly: true),
                                child: const Text('إعادة محاولة البيانات المتعثرة')),
                            ]),
                          )),
                        ),
                        const SizedBox(height: 16),
                        EmisSection(title: 'البحث والتصفية', icon: Icons.manage_search_rounded, children: [
                        TextField(
                          enabled: !_busy || _loading,
                          onChanged: (v) => setState(() => _query = v),
                          decoration: InputDecoration(
                            hintText: 'البحث عن شعبة أو صف أو مرشد',
                            prefixIcon: const Icon(Icons.search),
                            filled: true,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                        ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          key: ValueKey(_filter),
                          value: _filter ?? '',
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: 'الصف الدراسي',
                            prefixIcon: const Icon(Icons.filter_list),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          items: [
                            const DropdownMenuItem(value: '', child: Text('جميع الصفوف')),
                            for (final s in _stages)
                              DropdownMenuItem(value: _stageId(s),
                                child: Text(_label(s), overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: (!_busy || _loading) && _stagesKnown
                              ? (v) => setState(() => _filter = v == '' ? null : v) : null,
                        ),
                        ]),
                        const SizedBox(height: 16),
                        Row(children: [
                          Expanded(child: Text('قائمة الشعب', style: theme.textTheme.titleMedium)),
                          Text(_roomsKnown ? '${visible.length} من ${_rooms.length}' : '—',
                            style: theme.textTheme.labelMedium),
                        ]),
                      ],
                    )),
                  ),
                  if (visible.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.meeting_room_outlined, size: 48, color: colors.onSurfaceVariant),
                        const SizedBox(height: 12),
                        Text(!_roomsKnown
                            ? (_loading && !_loadState.errors.containsKey(ClassroomDataset.rooms)
                                ? 'جارٍ تحميل الشعب...' : 'بيانات الشعب غير متاحة')
                            : 'لا توجد شعب مطابقة'),
                      ])),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(padding, 0, padding, 20),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate((context, index) {
                          final columns = constraints.maxWidth - padding * 2 >= 680 ? 2 : 1;
                          final start = index * columns;
                          if (start >= visible.length) return null;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              for (var column = 0; column < columns; column++) ...[
                                if (column > 0) const SizedBox(width: 12),
                                Expanded(child: start + column < visible.length
                                    ? _roomCard(visible[start + column]) : const SizedBox.shrink()),
                              ],
                            ]),
                          );
                        }, childCount: constraints.maxWidth - padding * 2 >= 680
                            ? (visible.length + 1) ~/ 2 : visible.length),
                      ),
                    ),
                ],
              );
            }),
          )),
        ])),
      ),
    );
  }
}
