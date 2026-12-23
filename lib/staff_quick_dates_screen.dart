import 'dart:async';
import 'package:flutter/material.dart';
import 'emis_staff_dates.dart';
import 'emis_batch_control.dart';
import 'emis_edit_snapshot.dart';
import 'google_speech_service.dart';
import 'platform_permissions.dart';
import 'voice_result_processor.dart';

class StaffQuickDatesScreen extends StatefulWidget {
  final String token, schoolId;
  final bool isTeacher;
  const StaffQuickDatesScreen({super.key, required this.token, required this.schoolId,
    required this.isTeacher});
  @override
  State<StaffQuickDatesScreen> createState() => _StaffQuickDatesScreenState();
}
class _StaffQuickDatesScreenState extends State<StaffQuickDatesScreen> {
  late final _service = EmisStaffDates(token: widget.token,
    schoolId: widget.schoolId, isTeacher: widget.isTeacher);
  List<Map<String, dynamic>> _rows = [];
  String _query = '', _status = 'اضغط بدء الفحص لاستيراد التواريخ من EMIS.';
  int _done = 0, _total = 0;
  bool _busy = false, _complete = false, _missingOnly = false;
  EmisBatchControl? _batch;
  String _id(Map row) => '${EmisEditSnapshot.read(row, 'id')}';
  String _name(Map row) => ['name', 'fatherName', 'grandFatherName', 'fathersGrandFatherName', 'surName']
      .map((key) => '${EmisEditSnapshot.read(row, key) ?? ''}'.trim())
      .where((v) => v.isNotEmpty).join(' ');
  @override
  void dispose() { _batch?.cancel(); super.dispose(); }

  Future<void> _scan() async {
    if (_busy) return;
    final control = EmisBatchControl(); _batch = control;
    setState(() { _busy = true; _complete = false; _rows = []; _done = _total = 0; });
    try {
      final rows = await _service.scan(control: control, cancelled: () => !mounted,
        onPhase: (phase) { if (mounted) setState(() => _status = phase); },
        onProgress: (done, total) { if (mounted) setState(() { _done = done; _total = total; }); });
      if (!mounted || control.cancelled) return;
      setState(() { _rows = rows; _complete = true; _status = 'اكتمل فحص ${rows.length} سجل.'; });
    } catch (_) {
      if (mounted) setState(() => _status = control.cancelled ? 'أُلغي الفحص.' : 'لم يكتمل الفحص؛ أعد المحاولة.');
    } finally { if (mounted) setState(() { _busy = false; _batch = null; }); }
  }
  Future<void> _edit(Map<String, dynamic> row, StaffDateKind kind) async {
    if (_busy || !_complete) return;
    final field = staffDateField(row, kind);
    if (kind == StaffDateKind.commencement && (field == null || field.nested)) return;
    final label = kind == StaffDateKind.appointment ? 'تاريخ أول تعيين' : 'تاريخ المباشرة';
    final value = await showDialog<String>(context: context,
      builder: (_) => _StaffDateDialog(name: _name(row), label: label, initial: field?.date ?? ''));
    if (!mounted || value == null || _busy) return;
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('تأكيد تعديل التاريخ'),
      content: Text('${_name(row)}\n$label: ${field?.date ?? 'غير مسجل'} ← $value\nسيتم تعديل هذا التاريخ فقط.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ والتحقق')),
      ],
    ));
    if (!mounted || confirmed != true || _busy) return;
    setState(() { _busy = true; _status = 'جاري حفظ التاريخ والتحقق من EMIS...'; _done = _total = 0; });
    try {
      final saved = await _service.update(id: _id(row), kind: kind, date: value, scannedField: field);
      if (mounted) setState(() {
        _rows = _rows.map((r) => _id(r) == _id(saved) ? saved : r).toList();
        _status = 'تم تأكيد حفظ $label لـ ${_name(saved)}.';
      });
    } catch (e) {
      if (mounted) setState(() {
        _complete = false;
        _status = 'تعذر تأكيد التعديل. $e';
      });
    } finally { if (mounted) setState(() => _busy = false); }
  }
  @override
  Widget build(BuildContext context) {
    final rows = _rows.where((r) => _name(r).contains(_query) &&
      (!_missingOnly || staffDate(r, StaffDateKind.appointment) == null ||
        staffDate(r, StaffDateKind.commencement) == null)).toList();
    final independent = _rows.where((row) {
      final f = staffDateField(row, StaffDateKind.commencement);
      return f != null && !f.nested;
    }).length;
    return Directionality(textDirection: TextDirection.rtl, child: Scaffold(
      appBar: AppBar(title: Text('التعديل السريع لتواريخ ${widget.isTeacher ? 'المعلمين' : 'الموظفين'}',
        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
      body: SafeArea(child: Column(children: [
        Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (!_busy) FilledButton.icon(onPressed: _scan, icon: const Icon(Icons.search), label: const Text('بدء الفحص / تحديث')),
          if (_busy) LinearProgressIndicator(value: _total > 0 ? (_done / _total).clamp(0.0, 1.0).toDouble() : null),
          if (_busy && _batch != null) Row(children: [Expanded(child: Text('$_done / $_total')), TextButton(onPressed: () => _batch?.cancel(), child: const Text('إيقاف'))]),
          Text(_status, style: const TextStyle(fontWeight: FontWeight.w800)),
          if (_complete) Text('المفحوصون: ${_rows.length} | حقل مباشرة مستقل متاح: $independent', style: const TextStyle(fontWeight: FontWeight.w900)),
          if (_complete && independent < _rows.length) const Text('لا يُستبدل تاريخ التعيين بتاريخ بدء السجل. تُعطّل مباشرة غير مؤكدة حتى يتوفر حقل مستقل.', style: TextStyle(fontSize: 12)),
          if (_rows.isNotEmpty) ...[
            TextField(onChanged: (v) => setState(() => _query = v.trim()), decoration: const InputDecoration(labelText: 'البحث بالاسم', prefixIcon: Icon(Icons.search))),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('عرض التواريخ الناقصة أو غير المؤكدة فقط'), value: _missingOnly, onChanged: (v) => setState(() => _missingOnly = v)),
          ],
        ])),
        Expanded(child: ListView.builder(itemCount: rows.length, itemBuilder: (_, i) {
          final row = rows[i];
          final commencement = staffDateField(row, StaffDateKind.commencement);
          final canCommence = commencement != null && !commencement.nested;
          final initiate = staffRecordInitiation(row);
          return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(_name(row), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
            Text('تاريخ أول تعيين: ${staffDate(row, StaffDateKind.appointment) ?? 'غير مسجل'}'),
            Text('تاريخ المباشرة: ${commencement?.date ?? (canCommence ? 'غير مسجل' : 'غير مؤكد')}'),
            if (initiate != null && !canCommence) Text('تاريخ بدء السجل (InitiateDate): $initiate — للعرض فقط'),
            Wrap(spacing: 8, runSpacing: 4, children: [
              OutlinedButton.icon(onPressed: _busy || !_complete ? null : () => _edit(row, StaffDateKind.appointment), icon: const Icon(Icons.edit_calendar), label: const Text('تعديل التعيين')),
              OutlinedButton.icon(onPressed: _busy || !_complete || !canCommence ? null : () => _edit(row, StaffDateKind.commencement), icon: const Icon(Icons.edit_calendar), label: const Text('تعديل المباشرة')),
            ]),
          ])));
        })),
      ])),
    ));
  }
}

class _StaffDateDialog extends StatefulWidget {
  final String name, label, initial;
  const _StaffDateDialog({required this.name, required this.label, required this.initial});
  @override
  State<_StaffDateDialog> createState() => _StaffDateDialogState();
}
class _StaffDateDialogState extends State<_StaffDateDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial);
  StreamSubscription<Map<String, dynamic>>? _subscription;
  int? _session;
  bool _listening = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _subscription = GoogleSpeechService.events.listen(_onSpeech);
  }
  @override
  void dispose() {
    unawaited(_subscription?.cancel() ?? Future<void>.value());
    unawaited(GoogleSpeechService.cancelListeningForSession(_session));
    _controller.dispose();
    super.dispose();
  }
  void _onSpeech(Map<String, dynamic> event) {
    if (!mounted || _session == null || int.tryParse('${event['sessionId']}') != _session) return;
    final type = event['type'];
    if (type == 'stopped' || type == 'error') {
      setState(() { _listening = false; _session = null; if (type == 'error') _error = 'تعذر التعرف الصوتي.'; });
      return;
    }
    if (type != 'result') return;
    final alternatives = event['alternates'];
    final candidates = ['${event['text'] ?? ''}', if (alternatives is List) ...alternatives.map((v) => '$v')];
    String? date;
    for (final candidate in candidates) {
      final parsed = VoiceResultProcessor.resolveSpokenDate(candidate, fieldKey: 'dateOfStartWorking');
      date = validStaffDate(parsed);
      if (date != null) break;
    }
    setState(() {
      if (date == null) {
        _error = 'لم يتم التعرف على تاريخ صحيح. أعد المحاولة أو اكتب التاريخ.';
      } else {
        _controller.text = date;
        _error = null;
      }
      _listening = false;
    });
    final session = _session; _session = null;
    unawaited(GoogleSpeechService.cancelListeningForSession(session));
  }
  Future<void> _mic() async {
    if (_listening) {
      final session = _session; _session = null;
      await GoogleSpeechService.cancelListeningForSession(session);
      if (mounted) setState(() => _listening = false);
      return;
    }
    setState(() { _listening = true; _error = null; });
    try {
      if (!await ensureEmisMicrophonePermission()) throw StateError('لم يُمنح إذن الميكروفون');
      final info = await GoogleSpeechService.getInfo();
      if (!mounted) return;
      if (info['available'] != true) throw StateError('خدمة الصوت غير متاحة');
      final session = DateTime.now().microsecondsSinceEpoch % 2147483647;
      _session = session;
      final started = await GoogleSpeechService.startListening(sessionId: session, locale: 'ar-IQ',
        fieldKey: 'dateOfStartWorking', fieldType: 'date', autoRestart: false);
      if (!mounted) { await GoogleSpeechService.cancelListeningForSession(session); return; }
      if (!started) throw StateError('تعذر تشغيل الميكروفون');
    } catch (_) {
      if (mounted) setState(() { _listening = false; _session = null; _error = 'تعذر تشغيل الإدخال الصوتي.'; });
    }
  }
  Future<void> _calendar() async {
    final now = DateTime.now();
    final initial = DateTime.tryParse(validStaffDate(_controller.text) ?? '') ?? now;
    final date = await showDatePicker(context: context, initialDate: initial,
      firstDate: DateTime(1900), lastDate: DateTime(2100, 12, 31));
    if (mounted && date != null) setState(() { _controller.text = date.toIso8601String().split('T').first; _error = null; });
  }
  void _submit() {
    final parsed = validStaffDate(_controller.text) ??
        validStaffDate(VoiceResultProcessor.resolveSpokenDate(_controller.text, fieldKey: 'dateOfStartWorking'));
    if (parsed == null) { setState(() => _error = 'أدخل تاريخاً صالحاً بصيغة YYYY-MM-DD.'); return; }
    Navigator.pop(context, parsed);
  }
  @override
  Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
    title: Text(widget.label, style: const TextStyle(fontWeight: FontWeight.w900)),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(widget.name, style: const TextStyle(fontWeight: FontWeight.w800)),
      TextField(controller: _controller, textDirection: TextDirection.ltr,
        decoration: InputDecoration(labelText: 'YYYY-MM-DD', errorText: _error,
          suffixIcon: IconButton(tooltip: 'الإدخال الصوتي', icon: Icon(_listening ? Icons.stop_circle : Icons.mic), onPressed: _mic))),
      TextButton.icon(onPressed: _calendar, icon: const Icon(Icons.calendar_month), label: const Text('اختيار من التقويم')),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
      FilledButton(onPressed: _listening ? null : _submit, child: const Text('اعتماد التاريخ')),
    ],
  ));
}
