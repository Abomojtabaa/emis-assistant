import 'package:flutter/material.dart';
import 'emis_student_scan.dart';
import 'emis_batch_control.dart';

class StudentQuickWelfareScreen extends StatefulWidget {
  final String token, schoolId;
  const StudentQuickWelfareScreen({super.key, required this.token, required this.schoolId});
  @override
  State<StudentQuickWelfareScreen> createState() => _StudentQuickWelfareScreenState();
}

class _StudentQuickWelfareScreenState extends State<StudentQuickWelfareScreen> {
  late final _service = EmisStudentScan(schoolId: widget.schoolId, token: widget.token);
  List<Map<String, dynamic>> _stages = [], _rooms = [], _rows = [];
  final _selected = <String>{};
  final _failures = <String, String>{};
  String _stage = '', _room = '', _query = '', _status = '';
  int _done = 0, _total = 0, _scanned = 0, _unknown = 0, _notCovered = 0;
  bool _loading = false, _busy = false, _complete = false;
  EmisBatchControl? _batch;

  StudentScanScope get _scope => StudentScanScope.fromCatalogs(
    stageId: _stage, roomId: _room, stages: _stages, rooms: _rooms,
  );
  String _id(Map row) => '${row['id']}';
  String _name(Map row) => ['name', 'fatherName', 'grandFatherName', 'fathersGrandFatherName', 'surName']
      .map((key) => '${row[key] ?? ''}'.trim()).where((v) => v.isNotEmpty).join(' ');
  @override
  void initState() { super.initState(); _loadStages(); }
  @override
  void dispose() { _batch?.cancel(); super.dispose(); }

  void _invalidate() {
    _rows = []; _selected.clear(); _failures.clear(); _complete = false;
    _done = _total = _scanned = _unknown = _notCovered = 0;
  }
  Future<void> _loadStages() async {
    if (_loading || _busy) return;
    setState(() { _loading = true; _status = 'تحميل الصفوف...'; });
    try {
      final rows = await _service.academicStages();
      if (mounted) setState(() { _stages = rows; _status = 'حدد النطاق ثم ابدأ الفحص.'; });
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر تحميل الصفوف. أعد المحاولة.');
    } finally { if (mounted) setState(() => _loading = false); }
  }
  Future<void> _changeStage(String value) async {
    if (_loading || _busy) return;
    setState(() {
      _stage = value; _room = ''; _rooms = []; _invalidate();
      _loading = value.isNotEmpty; _status = '';
    });
    if (value.isEmpty) return;
    try {
      final rooms = await _service.academicRooms(value);
      if (mounted) setState(() => _rooms = rooms);
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر تحميل الشعب؛ اختر الصف من جديد.');
    } finally { if (mounted) setState(() => _loading = false); }
  }
  Future<void> _scan() async {
    if (_busy || _loading) return;
    final scope = _scope;
    final batch = EmisBatchControl(); _batch = batch;
    setState(() { _invalidate(); _busy = true; _status = 'جاري الفحص...'; });
    try {
      final rows = await _service.scan(scope: scope, reuseRoster: true,
        cancelled: () => !mounted || batch.cancelled, control: batch,
        onPhase: (phase) { if (mounted) setState(() => _status = phase); },
        onProgress: (done, total) { if (mounted) setState(() { _done = done; _total = total; }); },
      );
      if (!mounted || batch.cancelled) return;
      setState(() {
        _scanned = rows.length;
        _rows = rows.where((row) => studentSocialWelfare(row) == true).toList();
        _unknown = rows.where((row) => studentSocialWelfare(row) == null).length;
        _notCovered = rows.length - _rows.length - _unknown;
        _complete = true;
        _status = 'اكتمل الفحص. حدد الطلاب المطلوب إيقاف شمولهم.';
      });
    } catch (_) {
      if (mounted) setState(() => _status = batch.cancelled ? 'أُلغي الفحص.' : 'لم يكتمل الفحص؛ لا يمكن الحفظ. أعد المحاولة.');
    } finally { if (mounted) setState(() { _busy = false; _batch = null; }); }
  }
  Future<void> _save(Set<String> ids) async {
    if (!_complete || _busy || ids.isEmpty) return;
    final scope = _scope;
    final targets = _rows.where((row) => ids.contains(_id(row))).toList();
    if (targets.isEmpty) return;
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('تأكيد إيقاف الشمول'),
      content: Text('سيتم إيقاف الشمول بالرعاية الاجتماعية لـ ${targets.length} طالباً فقط. تحقق من صحة الاختيار قبل الحفظ. لن تُعدّل أي بيانات أخرى.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تأكيد الحفظ')),
      ],
    ));
    if (!mounted || confirmed != true || _busy) return;
    final batch = EmisBatchControl(); _batch = batch;
    final saved = <String>{};
    var failed = 0;
    setState(() { _busy = true; _done = 0; _total = targets.length; _status = 'جاري الحفظ والتحقق من EMIS...'; });
    try {
      for (final row in targets) {
        if (!await batch.checkpoint(externalCancel: () => !mounted)) break;
        final id = _id(row);
        try {
          await _service.disableSocialWelfare(id: id, scope: scope);
          saved.add(id); _failures.remove(id);
        } catch (_) { failed++; _failures[id] = 'تعذر تأكيد الحفظ؛ أعد الفحص.'; }
        if (mounted) setState(() => _done++);
      }
      if (!mounted) return;
      setState(() {
        _rows.removeWhere((row) => saved.contains(_id(row)));
        _selected.removeAll(saved); _notCovered += saved.length;
        _status = 'تم تأكيد إيقاف الشمول: ${saved.length}، تعذر: $failed، المتبقي: ${_rows.length}.';
        if (batch.cancelled) _status = 'أُوقفت العملية. $_status';
      });
    } finally { if (mounted) setState(() { _busy = false; _batch = null; }); }
  }
  Widget _picker(String label, String selected, List<Map<String, dynamic>> values, ValueChanged<String?>? changed) {
    final options = <String, String>{};
    for (final item in values) {
      final id = geoOptionId(item);
      if (id.isNotEmpty) options[id] = geoOptionLabel(item);
    }
    return DropdownButtonFormField<String>(
      value: options.containsKey(selected) ? selected : '',
      isExpanded: true,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      items: [const DropdownMenuItem(value: '', child: Text('الكل')),
        for (final e in options.entries) DropdownMenuItem(value: e.key,
          child: Text(e.value, overflow: TextOverflow.ellipsis))],
      onChanged: changed,
    );
  }
  @override
  Widget build(BuildContext context) {
    final visible = _rows.where((row) => _name(row).contains(_query)).toList();
    return Directionality(textDirection: TextDirection.rtl, child: Scaffold(
      appBar: AppBar(title: const Text('التعديل السريع لإيقاف الشمول بالرعاية الاجتماعية', style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900, fontSize: 16))),
      body: SafeArea(child: Column(children: [
        Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (!_busy && !_complete) ...[
            _picker('الصف الدراسي', _stage, _stages, _loading ? null : (v) => _changeStage(v ?? '')),
            const SizedBox(height: 8),
            _picker('الشعبة', _room, _rooms, _loading || _stage.isEmpty ? null : (v) => setState(() { _room = v ?? ''; _invalidate(); })),
            const SizedBox(height: 8),
            FilledButton.icon(onPressed: _loading ? null : _scan, icon: const Icon(Icons.search), label: const Text('بدء الفحص')),
            if (!_loading && _stages.isEmpty) TextButton(onPressed: _loadStages, child: const Text('إعادة تحميل الصفوف')),
          ],
          if (_busy || _loading) LinearProgressIndicator(value: _total > 0 ? (_done / _total).clamp(0.0, 1.0).toDouble() : null),
          if (_busy) Row(children: [Expanded(child: Text('$_done / $_total')), TextButton(onPressed: () => _batch?.cancel(), child: const Text('إيقاف'))]),
          Text(_status, style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700)),
          if (_complete) ...[
            Text('المفحوصون: $_scanned | مشمولون: ${_rows.length} | غير مشمولين: $_notCovered | غير مؤكدة: $_unknown', style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900)),
            TextField(onChanged: (v) => setState(() => _query = v.trim()), decoration: const InputDecoration(labelText: 'البحث عن طالب', prefixIcon: Icon(Icons.search))),
            Wrap(spacing: 8, runSpacing: 4, children: [
              TextButton(onPressed: _busy ? null : () => setState(() { _selected.addAll(_rows.map(_id)); }), child: const Text('تحديد الكل')),
              TextButton(onPressed: _busy ? null : () => setState(_selected.clear), child: const Text('إلغاء التحديد')),
              OutlinedButton(onPressed: _busy ? null : () => setState(_invalidate), child: const Text('تغيير النطاق')),
              FilledButton(onPressed: _busy || _selected.isEmpty ? null : () => _save(Set.of(_selected)), child: Text('إيقاف شمول المحددين (${_selected.length})')),
              OutlinedButton(onPressed: _busy || _rows.isEmpty ? null : () => _save(_rows.map(_id).toSet()), child: const Text('إيقاف شمول الجميع')),
            ]),
          ],
        ])),
        Expanded(child: ListView.builder(itemCount: visible.length, itemBuilder: (_, i) {
          final row = visible[i], id = _id(row);
          return Card(child: ListTile(
            leading: Checkbox(value: _selected.contains(id), onChanged: _busy ? null : (checked) => setState(() { if (checked == true) { _selected.add(id); } else { _selected.remove(id); } })),
            title: Text(_name(row), style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900)),
            subtitle: Text(_failures[id] ?? 'مشمول بالرعاية الاجتماعية'),
            trailing: IconButton(tooltip: 'إيقاف شمول هذا الطالب', onPressed: _busy ? null : () => _save({id}), icon: const Icon(Icons.person_remove_outlined)),
          ));
        })),
      ])),
    ));
  }
}
