import 'package:flutter/material.dart';
import 'app_core.dart';
import 'emis_page_design.dart';
import 'emis_student_scan.dart';
import 'emis_data_engine.dart';
import 'emis_batch_control.dart';

class StudentQuickIssuingCountryScreen extends StatefulWidget {
  final String token, schoolId;
  const StudentQuickIssuingCountryScreen({
    super.key, required this.token, required this.schoolId,
  });
  @override
  State<StudentQuickIssuingCountryScreen> createState() => _StudentQuickIssuingCountryScreenState();
}

class _StudentQuickIssuingCountryScreenState extends State<StudentQuickIssuingCountryScreen> {
  late final EmisStudentScan _service = EmisStudentScan(schoolId: widget.schoolId, token: widget.token);
  List<Map<String, dynamic>> _stages = [], _rooms = [], _countries = [], _rows = [];
  String _stage = '', _room = '', _country = '', _status = '', _error = '', _scopeError = '', _countryError = '';
  EmisBatchControl? _batch;
  String _scanSummary = '';
  bool _busy = false, _loadingScope = false, _loadingCountries = false, _complete = false;
  int _done = 0, _total = 0, _scanned = 0;
  final Map<String, String> _failures = {};
  StudentScanScope get _scope => StudentScanScope.fromCatalogs(
    stageId: _stage, roomId: _room, stages: _stages, rooms: _rooms,
  );
  String _id(Map<String, dynamic> student) => student['id'].toString();
  String _name(Map<String, dynamic> student) {
    final parts = ['name', 'fatherName', 'grandFatherName', 'fathersGrandFatherName', 'surName']
        .map((key) => student[key]?.toString().trim() ?? '').where((part) => part.isNotEmpty).join(' ');
    return parts.isEmpty ? 'طالب رقم ${_id(student)}' : parts;
  }
  String _label(List<Map<String, dynamic>> options, String value) {
    for (final item in options) {
      if (geoOptionId(item) == value) return geoOptionLabel(item);
    }
    return value;
  }
  String get _scopeLabel => _stage.isEmpty ? 'المدرسة بالكامل' :
    '${_label(_stages, _stage)} — ${_room.isEmpty ? 'جميع الشعب' : _label(_rooms, _room)}';

  String _documentType(Map<String, dynamic> student) {
    final doc = student['identification'] ?? student['Identification'];
    if (doc is! Map) return 'لا توجد وثيقة';
    return switch ((doc['idType'] ?? doc['IdType'])?.toString()) {
      '3' => 'هوية الأحوال المدنية',
      '12' => 'البطاقة الوطنية الموحدة',
      '16' => 'أخرى',
      '22' => 'شهادة ولادة',
      _ => 'نوع الوثيقة غير محدد',
    };
  }

  @override
  void initState() {
    super.initState();
    _loadStages();
    _loadCountries();
  }
  void _invalidate() {
    _rows = [];
    _failures.clear();
    _scanSummary = '';
    _complete = false;
    _scanned = _done = _total = 0;
    _error = '';
    _status = 'ابدأ فحص النطاق المحدد.';
  }

  Future<void> _loadStages() async {
    if (_loadingScope || _busy) return;
    setState(() { _loadingScope = true; _scopeError = ''; });
    try {
      final stages = await _service.academicStages();
      if (mounted) setState(() {
        _stages = stages;
        if (_stage.isNotEmpty && !_stages.any((item) => geoOptionId(item) == _stage)) {
          _stage = _room = ''; _rooms = []; _invalidate();
        }
      });
    } catch (_) {
      if (mounted) setState(() => _scopeError = 'تعذر تحميل الصفوف. أعد المحاولة.');
    } finally {
      if (mounted) setState(() => _loadingScope = false);
    }
  }

  Future<void> _changeStage(String value) async {
    if (_busy || _loadingScope) return;
    setState(() {
      _stage = value; _room = ''; _rooms = []; _scopeError = '';
      _invalidate(); _loadingScope = value.isNotEmpty;
    });
    if (value.isEmpty) return;
    try {
      final rooms = await _service.academicRooms(value);
      if (mounted) setState(() => _rooms = rooms);
    } catch (_) {
      if (mounted) setState(() => _scopeError = 'تعذر تحميل الشعب. أعد المحاولة.');
    } finally {
      if (mounted) setState(() => _loadingScope = false);
    }
  }

  Future<void> _loadCountries() async {
    if (_busy || _loadingCountries) return;
    setState(() { _loadingCountries = true; _countryError = ''; });
    try {
      await AppCore.ensureLoaded();
      final countries = await _service.issuingCountries();
      if (!mounted) return;
      setState(() {
        _countries = countries;
        if (!_countries.any((item) => geoOptionId(item) == _country)) {
          final preferred = AppCore.defaultIssuingCountry;
          _country = _countries.any((item) => geoOptionId(item) == preferred) ? preferred : '';
        }
      });
    } catch (_) {
      if (mounted) setState(() {
        _countries = []; _country = ''; _countryError = 'تعذر تحميل قائمة بلدان الإصدار من EMIS.';
      });
    } finally {
      if (mounted) setState(() => _loadingCountries = false);
    }
  }

  Future<void> _scan() async {
    if (_busy || _loadingScope) return;
    final scope = _scope;
    final batch = EmisBatchControl();
    _batch = batch;
    _scanSummary = '';
    setState(() { _invalidate(); _busy = true; _status = 'جاري فحص سجلات الطلاب...'; });
    try {
      final rows = await _service.scan(
        scope: scope, reuseRoster: true, cancelled: () => !mounted || batch.cancelled,
        control: batch,
        onPhase: (phase) { if (mounted) setState(() => _status = phase); },
        onReport: (report) { if (mounted) setState(() => _scanSummary = report.summary); },
        onProgress: (done, total) {
          if (mounted) setState(() { _done = done; _total = total; });
        },
      );
      if (!mounted || batch.cancelled) return;
      setState(() {
        _scanned = rows.length;
        _rows = rows.where(missingStudentIssuingCountry).toList();
        _complete = true;
        _status = 'اكتمل الفحص: $_scanned طالب، الناقصون: ${_rows.length}.';
      });
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _status = 'لم يكتمل الفحص. أعد المحاولة.'; });
    } finally {
      if (mounted) setState(() { _busy = false; _batch = null; });
    }
  }

  Future<void> _save(List<Map<String, dynamic>> rows, String country) async {
    if (_busy || !_complete || _loadingCountries || !_countries.any((item) => geoOptionId(item) == country)) return;
    final scope = _scope;
    final eligible = rows.where((student) => compatibleStudentIssuingCountry(student, country)).toList();
    final skipped = rows.length - eligible.length;
    if (eligible.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تأكيد حفظ بلد الإصدار', style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900)),
          content: Text('حفظ بلد الإصدار: ${_label(_countries, country)}\nعدد الطلاب: ${eligible.length}\nالنطاق: $_scopeLabel\n'
              '${skipped > 0 ? "سيتم تجاوز $skipped سجل غير متوافق.\n" : ""}'
              'لن يتم تعديل نوع الوثيقة أو رقمها أو استبدال بلد إصدار مسجل مسبقاً.',
              style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تأكيد الحفظ')),
          ],
        ),
      ),
    );
    if (!mounted || confirmed != true || _busy) return;
    setState(() { _busy = true; _done = 0; _total = eligible.length; _error = ''; _status = 'جاري الحفظ والتحقق...'; });
    final batch = EmisBatchControl();
    _batch = batch;
    final saved = <String>{};
    var failed = 0;
    try {
      for (final student in eligible) {
        if (!await batch.checkpoint(externalCancel: () => !mounted)) break;
        final id = _id(student);
        try {
          await _service.updateIssuingCountry(id: id, country: country, scope: scope);
          saved.add(id);
          _failures.remove(id);
        } catch (e) {
          failed++;
          _failures[id] = '$e';
        }
        if (mounted) setState(() => _done++);
      }
      if (!mounted) return;
      setState(() {
        _rows.removeWhere((student) => saved.contains(_id(student)));
        _status = 'تم تأكيد حفظ ${saved.length}، تعذر حفظ $failed، تم تجاوز $skipped، المتبقي ${_rows.length}.';
        if (batch.cancelled) _status = 'أُوقفت العملية. ' + _status;
        if (failed > 0) _error = 'بقيت السجلات التي تعذر تأكيد حفظها. أعد الفحص للتحقق من أحدث البيانات.';
      });
    } finally {
      if (mounted) setState(() { _busy = false; _batch = null; });
    }
  }

  Widget _countryPicker(String selected, ValueChanged<String?>? onChanged, {List<Map<String, dynamic>>? options}) {
    final available = options ?? _countries;
    return DropdownButtonFormField<String>(
      key: ValueKey('country-$selected-${available.length}'),
      value: available.any((item) => geoOptionId(item) == selected) ? selected : '',
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'بلد الإصدار', prefixIcon: Icon(Icons.public)),
      items: [
        const DropdownMenuItem(value: '', child: Text('اختر بلد الإصدار', style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800))),
        for (final item in available) DropdownMenuItem(
          value: geoOptionId(item),
          child: Text(geoOptionLabel(item), overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800)),
        ),
      ],
      onChanged: onChanged,
    );
  }

  Future<void> _editOne(Map<String, dynamic> student) async {
    final options = _countries.where((item) => compatibleStudentIssuingCountry(student, geoOptionId(item))).toList();
    if (options.isEmpty || _busy) return;
    var selected = options.any((item) => geoOptionId(item) == _country) ? _country : '';
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تعديل بلد الإصدار', style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900)),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(_name(student), style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            _countryPicker(selected, (value) => refresh(() => selected = value ?? ''), options: options),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(onPressed: selected.isEmpty ? null : () => Navigator.pop(ctx, selected), child: const Text('حفظ')),
          ],
        ),
      )),
    );
    if (mounted && result != null && result.isNotEmpty) await _save([student], result);
  }

  Widget _academicPicker({required String label, required String value,
    required String all, required List<Map<String, dynamic>> options,
    required ValueChanged<String?>? onChanged}) => DropdownButtonFormField<String>(
    key: ValueKey('$label-$_stage-$value'),
    value: value, isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      DropdownMenuItem(value: '', child: Text(all, style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800))),
      for (final item in options) DropdownMenuItem(value: geoOptionId(item),
        child: Text(geoOptionLabel(item), overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800))),
    ],
    onChanged: onChanged,
  );

  Widget _header() {
    final eligible = _country.isEmpty ? 0 : _rows.where((student) => compatibleStudentIssuingCountry(student, _country)).length;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        EmisSection(title: 'نطاق الفحص', subtitle: 'المدرسة أو الصف الدراسي أو الشعبة', icon: Icons.groups_rounded, children: [
          _academicPicker(label: 'الصف الدراسي', value: _stage, all: 'جميع الصفوف', options: _stages,
            onChanged: _busy || _loadingScope ? null : (value) { if (value != null && value != _stage) _changeStage(value); }),
          const SizedBox(height: 12),
          _academicPicker(label: 'الشعبة', value: _room, all: 'جميع الشعب', options: _rooms,
            onChanged: _busy || _loadingScope || _stage.isEmpty || _rooms.isEmpty ? null :
              (value) { if (value != null && value != _room) setState(() { _room = value; _invalidate(); }); }),
          if (_loadingScope) const LinearProgressIndicator(),
          if (_scopeError.isNotEmpty) ...[
            Text(_scopeError),
            TextButton.icon(onPressed: _busy || _loadingScope ? null : () { if (_stage.isEmpty) { _loadStages(); } else { _changeStage(_stage); } },
              icon: const Icon(Icons.refresh), label: const Text('إعادة تحميل الصفوف والشعب')),
          ],
        ]),
        EmisSection(title: 'الفحص والنتائج', subtitle: 'إظهار الطلاب الذين لا يوجد بلد إصدار لوثيقتهم', icon: Icons.manage_search_rounded, children: [
          FilledButton.icon(onPressed: _busy || _loadingScope ? null : _scan, icon: const Icon(Icons.search), label: Text('فحص $_scopeLabel')),
          TextButton.icon(onPressed: _busy || _loadingScope ? null : () {
            _service.clearRosterCache();
            _scan();
          }, icon: const Icon(Icons.refresh), label: const Text('تحديث قائمة الطلاب وإعادة الفحص')),
          Text('تُعاد استخدام القائمة المختصرة لمدة تصل إلى ${EmisDataEngine.lifetime.inMinutes} دقيقة، وتُجلب البيانات التفصيلية للنطاق المختار عند كل فحص.'),
          if (_busy) ...[
            LinearProgressIndicator(value: _total == 0 ? null : _done / _total),
            Text('$_done / $_total', style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800)),
          ],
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
          if (_status.isNotEmpty) Text(_status, style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800)),
          if (_scanSummary.isNotEmpty) Text(_scanSummary, style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800)),
          if (_error.isNotEmpty) Text(_error, style: TextStyle(fontFamily: 'Cairo', color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.w800)),
          if (_complete) Text('المفحوصون: $_scanned  |  المتبقي: ${_rows.length}', style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900)),
        ]),
        EmisSection(title: 'التعديل والحفظ الجماعي', subtitle: 'اختر بلد الإصدار للطلاب الناقصين فقط', icon: Icons.public_rounded, children: [
          _countryPicker(_country, _busy || _loadingCountries ? null : (value) => setState(() => _country = value ?? '')),
          if (_loadingCountries) const LinearProgressIndicator(),
          if (_countryError.isNotEmpty) Text(_countryError),
          TextButton.icon(onPressed: _busy || _loadingCountries ? null : _loadCountries, icon: const Icon(Icons.refresh), label: const Text('تحديث قائمة البلدان')),
          if (_complete && _rows.isNotEmpty && _country.isNotEmpty) Text('القابلون للحفظ: $eligible من ${_rows.length}'),
          FilledButton.icon(onPressed: _busy || _loadingCountries || !_complete || eligible == 0 ? null : () => _save(List.of(_rows), _country),
            icon: const Icon(Icons.save), label: const Text('تعديل وحفظ جميع الطلاب')),
        ]),
        if (_complete && _rows.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Center(child: Text('لا توجد سجلات ناقصة في النطاق المفحوص.', style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800)))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: EmisPageScaffold(
      appBar: EmisPageAppBar(icon: Icons.public_rounded, title: const Text('التعديل السريع لبلد الإصدار')),
      body: ListView.builder(
        itemCount: _rows.length + 1,
        itemBuilder: (ctx, index) {
          if (index == 0) return _header();
          final student = _rows[index - 1], id = _id(_rows[index - 1]);
          final editable = _countries.any((item) => compatibleStudentIssuingCountry(student, geoOptionId(item)));
          return Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(_name(student), style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900, fontSize: 16)),
                const SizedBox(height: 6),
                Text('${student['_stageName'] ?? ''} / ${student['_classRoomName'] ?? ''}', style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800)),
                Text('نوع الوثيقة: ${_documentType(student)}\nبلد الإصدار: غير مسجل', style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700)),
                if (!editable && _countries.isNotEmpty) const Text('يجب استكمال نوع الوثيقة في صفحة تعديل الطالب أولاً.'),
                if (_failures.containsKey(id)) Text(_failures[id]!, style: TextStyle(fontFamily: 'Cairo', color: Theme.of(ctx).colorScheme.error)),
                OutlinedButton.icon(onPressed: _busy || _loadingCountries || !editable ? null : () => _editOne(student),
                  icon: const Icon(Icons.edit_rounded), label: const Text('تعديل وحفظ', style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800))),
              ]),
            ),
          );
        },
      ),
    ),
  );
}
