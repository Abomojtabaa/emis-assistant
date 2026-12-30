import 'exam_card_screen.dart';
import 'emis_page_design.dart';
import 'oral_exam_screen.dart';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef GuestAdminExport = Future<void> Function({
  required String title,
  required List<Map<String, String>> records,
  required List<String> columns,
  required List<String> Function(Map<String, String>) values,
  required String prefix,
});

class GuestAdministrationScreen extends StatefulWidget {
  final List<Map<String, String>> students;
  final List<Map<String, String>> teachers;
  final List<Map<String, String>> employees;
  final GuestAdminExport onExportExcel;
  final GuestAdminExport onExportPdf;
  const GuestAdministrationScreen({
    super.key,
    required this.students,
    required this.teachers,
    required this.employees,
    required this.onExportExcel,
    required this.onExportPdf,
  });

  @override
  State<GuestAdministrationScreen> createState() => _GuestAdministrationScreenState();
}

class _GuestAdministrationScreenState extends State<GuestAdministrationScreen>
    with SingleTickerProviderStateMixin {
  static const _key = 'guest_demo_administration_v1';
  static const _subjects = <String>[
    'التربية الفنية', 'التربية الرياضية', 'الحاسوب', 'اللغة الفرنسية',
    'اللغة الكردية', 'التربية الموسيقية', 'المهارات الحياتية', 'النشاط المدرسي',
  ];
  static const _letterTypes = <String>[
    'استدعاء ولي أمر', 'إحالة طبية لطالب', 'إحالة طبية لمعلم',
    'إحالة طبية لموظف', 'تأييد استمرارية طالب',
    'تأييد استمرارية معلم', 'تأييد استمرارية موظف',
  ];
  static const _cardFieldLabels = <String, String>{
    'id': 'الرقم التعريفي', 'gender': 'الجنس', 'stage': 'الصف',
    'room': 'الشعبة', 'guardian': 'ولي الأمر', 'birth': 'تاريخ الميلاد',
  };
  late final TabController _tabs;
  final _recipient = TextEditingController();
  final _letterText = TextEditingController();
  final _letterNumber = TextEditingController(text: '1');
  final _reason = TextEditingController(text: 'لتميزه وتفوقه');
  final _principal = TextEditingController(text: 'مدير المدرسة');
  final _destination = TextEditingController();
  String _transferGovernorate = 'بغداد';
  String _transferDirectorate = 'الرصافة';
  String _transferSchool = 'مدرسة الرافدين التجريبية';
  static const Map<String, List<String>> _directorates = {
    'بغداد': ['الرصافة', 'الكرخ'], 'الأنبار': ['الأنبار الأولى', 'الأنبار الثانية'], 'نينوى': ['الموصل', 'تلعفر'],
  };
  static const Map<String, List<String>> _schools = {
    'الرصافة': ['مدرسة الرافدين التجريبية', 'مدرسة دجلة التجريبية'],
    'الكرخ': ['مدرسة الفرات التجريبية', 'مدرسة اليرموك التجريبية'],
    'الأنبار الأولى': ['مدرسة الرمادي التجريبية'], 'الأنبار الثانية': ['مدرسة الفلوجة التجريبية'],
    'الموصل': ['مدرسة نينوى التجريبية'], 'تلعفر': ['مدرسة تلعفر التجريبية'],
  };
  final _transferReason = TextEditingController();
  final _search = TextEditingController();
  final _academicYear = TextEditingController(text: '2026-2027');
  final _specialty = TextEditingController();
  final _transferEndDate = TextEditingController();

  String _letterType = _letterTypes.first;
  String _letterPerson = '';
  String _cardPerson = '';
  String _awardPerson = '';
  String _transferKind = 'student';
  String _transferDirection = 'صادر';
  String _transferPerson = '';
  String _stage = '';
  String _staffKind = 'teacher';
  String _transferType = 'نقل دائم';
  String _transferStage = '';
  DateTime _letterDate = DateTime.now();
  DateTime _summonsDate = DateTime.now();
  TimeOfDay _summonsTime = const TimeOfDay(hour: 9, minute: 0);
  DateTime _transferDate = DateTime.now();
  DateTime? _transferEndDateValue;
  final Set<String> _transferSelectedPeople = <String>{};
  final List<String> _transferAttachmentPaths = <String>[];
  final Set<String> _selectedCardIds = <String>{};
  final Map<String, bool> _cardFields = {for (final key in _cardFieldLabels.keys) key: true};
  final Set<String> _customSubjects = <String>{};
  bool _showDisabledSubjects = false;
  String _cardTemplate = 'عصري';
  String _cardPalette = 'كحلي';
  Color get _cardAccent => _cardPalette == 'أخضر' ? const Color(0xFF087C68) : _cardPalette == 'ذهبي' ? const Color(0xFF9A7425) : const Color(0xFF123A70);
  Color get _cardSurface => _cardTemplate == 'رسمي' ? const Color(0xFFF4F5F7) : _cardTemplate == 'بسيط' ? Colors.white : const Color(0xFFEAF1F7);
  bool _loading = true;
  bool _busy = false;
  List<Map<String, String>> _letters = [];
  List<Map<String, String>> _transfers = [];
  Map<String, Set<String>> _optional = {};
  Map<String, String> _attendance = {};

  List<String> get _stages => widget.students
      .map((s) => (s['stage'] ?? '').trim())
      .where((s) => s.isNotEmpty).toSet().toList()..sort();

  List<String> get _allSubjects => [..._subjects, ..._customSubjects].toSet().toList()..sort();

  String _date(DateTime d) => d.year.toString().padLeft(4, '0') + '/' +
      d.month.toString().padLeft(2, '0') + '/' + d.day.toString().padLeft(2, '0');

  String _name(Map<String, String> p) =>
      (p['name'] ?? '').trim().isEmpty ? (p['id'] ?? '') : p['name']!.trim();

  Map<String, String>? _find(List<Map<String, String>> list, String id) {
    for (final item in list) {
      if (item['id'] == id) return item;
    }
    return null;
  }

  List<Map<String, String>> get _letterPeople =>
      _letterType.endsWith('معلم') ? widget.teachers :
      _letterType.endsWith('موظف') ? widget.employees : widget.students;

  List<Map<String, String>> get _transferPeople =>
      _transferKind == 'teacher' ? widget.teachers :
      _transferKind == 'employee' ? widget.employees : widget.students;

  String get _transferLabel =>
      _transferKind == 'teacher' ? 'معلم' :
      _transferKind == 'employee' ? 'موظف' : 'طالب';

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 6, vsync: this);
    _letterPerson = widget.students.isEmpty ? '' : widget.students.first['id'] ?? '';
    _cardPerson = _letterPerson;
    _awardPerson = _letterPerson;
    _transferPerson = _letterPerson;
    _stage = _stages.isEmpty ? '' : _stages.first;
    _transferStage = _stage;
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        List<Map<String, String>> readList(String key) =>
            (data[key] as List? ?? []).whereType<Map>().map((e) =>
              Map<String, String>.from(e.map((k, v) =>
                MapEntry(k.toString(), v?.toString() ?? '')))).toList();
        _letters = readList('letters');
        _transfers = readList('transfers');
        final rawOptional = data['optional'] as Map? ?? {};
        _optional = rawOptional.map((k, v) =>
          MapEntry(k.toString(), (v as List? ?? []).map((x) => x.toString()).toSet()));
        final rawAttendance = data['attendance'] as Map? ?? {};
        _attendance = rawAttendance.map((k, v) => MapEntry(k.toString(), v.toString()));
        _customSubjects.addAll((data['customSubjects'] as List? ?? []).map((x) => x.toString()).where((x) => x.trim().isNotEmpty));
      }
    } catch (_) {
      _letters = [];
      _transfers = [];
      _optional = {};
      _attendance = {};
    }
    if (mounted) setState(() {
      if (_stage.isEmpty && _stages.isNotEmpty) _stage = _stages.first;
      _loading = false;
    });
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode({
      'letters': _letters,
      'transfers': _transfers,
      'optional': _optional.map((k, v) => MapEntry(k, v.toList())),
      'attendance': _attendance,
      'customSubjects': _customSubjects.toList(),
    }));
  }

  void _message(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        backgroundColor: error ? Colors.red.shade800 : Colors.green.shade800,
      ));
  }

  Future<DateTime?> _chooseDate(DateTime current) => showDatePicker(
    context: context, initialDate: current,
    firstDate: DateTime(2000), lastDate: DateTime(2100),
  );

  Future<void> _saveLetter() async {
    final person = _find(_letterPeople, _letterPerson);
    if (person == null || (_letterType != 'استدعاء ولي أمر' && _recipient.text.trim().isEmpty)) {
      _message('اختر الشخص واكتب الجهة المعنون إليها الكتاب.', error: true);
      return;
    }
    final item = <String, String>{
      'id': DateTime.now().microsecondsSinceEpoch.toString(),
      'type': _letterType, 'personName': _name(person),
      'recipient': _recipient.text.trim().isEmpty ? 'ولي أمر ' + _name(person) : _recipient.text.trim(), 'number': _letterNumber.text.trim(),
      'date': _date(_letterDate), 'body': _letterText.text.trim(),
      'summonsDate': _date(_summonsDate),
      'summonsTime': _summonsTime.format(context),
      'academicYear': _academicYear.text.trim(),
      'specialty': _specialty.text.trim(),
    };
    setState(() => _busy = true);
    try {
      _letters.insert(0, item);
      await _save();
      if (!mounted) return;
      setState(() {
        _letterNumber.text = ((int.tryParse(_letterNumber.text) ?? 0) + 1).toString();
        _letterText.clear();
        _busy = false;
      });
      _message('تم حفظ الكتاب في السجل التجريبي.');
    } catch (e) {
      _letters.removeWhere((x) => x['id'] == item['id']);
      if (mounted) setState(() => _busy = false);
      _message('تعذر حفظ الكتاب: ' + e.toString(), error: true);
    }
  }

  void _insertLetterTemplate() {
    final person = _find(_letterPeople, _letterPerson);
    if (person == null) {
      _message('اختر الشخص أولاً.', error: true);
      return;
    }
    final name = _name(person);
    final date = _date(_letterDate);
    final gender = (person['gender'] ?? '').trim();
    final female = gender == 'أنثى' || gender.toLowerCase() == 'female' || gender == '2';
    final personTitle = female ? 'السيدة' : 'السيد';
    final studentWord = female ? 'الطالبة' : 'الطالب';
    final staffWord = _letterType.endsWith('معلم') ? (female ? 'المعلمة' : 'المعلم') : (female ? 'الموظفة' : 'الموظف');
    String body;
    switch (_letterType) {
      case 'استدعاء ولي أمر':
        body = 'إلى ولي أمر ' + studentWord + ': ' + name +
            '\nيرجى الحضور إلى إدارة المدرسة يوم ' + _date(_summonsDate) + ' في تمام الساعة ' + _summonsTime.format(context) + ' لمناقشة الأمور المتعلقة بـ' + studentWord + '.\nمع التقدير.';
        break;
      case 'إحالة طبية لطالب':
        body = 'إلى الجهة الطبية المختصة\nنرجو التفضل بفحص ' + studentWord + ': ' + name +
            ' وبيان الحالة الصحية والتوصيات اللازمة.\nتاريخ الإحالة: ' + date;
        break;
      case 'إحالة طبية لمعلم':
        body = 'إلى الجهة الطبية المختصة\nنرجو التفضل بفحص ' + staffWord + ' ' + personTitle + ' (' + name + ') وإجراء الفحوصات الطبية اللازمة وتزويد إدارة المدرسة بالنتيجة والتوصيات.\nتاريخ الإحالة: ' + date;
        break;
      case 'إحالة طبية لموظف':
        body = 'إلى الجهة الطبية المختصة\nنرجو التفضل بفحص ' + staffWord + ' ' + personTitle + ' (' + name + ') وإجراء الفحوصات الطبية اللازمة وتزويد إدارة المدرسة بالنتيجة والتوصيات.\nتاريخ الإحالة: ' + date;
        break;
      case 'تأييد استمرارية طالب':
        body = 'نؤيد بأن ' + studentWord + ': ' + name +
            ' من طلبة المدرسة للعام الدراسي ' + _academicYear.text.trim() + '، وقد أعطي هذا التأييد بناءً على طلب ' + (female ? 'ولي أمرها' : 'ولي أمره') + '.';
        break;
      case 'تأييد استمرارية معلم':
        body = 'نؤيد بأن ' + personTitle + ': ' + name +
            ' من الكادر التعليمي في المدرسة، اختصاص ' + _specialty.text.trim() + '، للعام الدراسي ' + _academicYear.text.trim() + '، وقد أعطي هذا التأييد بناءً على ' + (female ? 'طلبها' : 'طلبه') + '.';
        break;
      default:
        body = 'نؤيد بأن ' + personTitle + ': ' + name +
            ' من ملاك الموظفين في المدرسة للعام الدراسي ' + _academicYear.text.trim() + '، وقد أعطي هذا التأييد بناءً على ' + (female ? 'طلبها' : 'طلبه') + '.';
    }
    setState(() => _letterText.text = body);
  }

  Future<void> _deleteLetter(Map<String, String> item) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('حذف الكتاب'), content: const Text('هل تريد حذف هذا الكتاب من السجل التجريبي؟'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف'))],
    ));
    if (ok != true) return;
    _letters.remove(item);
    try { await _save(); if (mounted) setState(() {}); }
    catch (e) { _letters.insert(0, item); if (mounted) setState(() {}); _message('تعذر حذف الكتاب: $e', error: true); }
  }

  Future<void> _exportLetter(Map<String, String> item, bool pdf) async {
    final callback = pdf ? widget.onExportPdf : widget.onExportExcel;
    await callback(
      title: item['type'] ?? 'كتاب تجريبي',
      records: [item],
      columns: const ['نوع الكتاب', 'العدد', 'التاريخ', 'الجهة', 'الاسم', 'موعد الاستدعاء', 'وقت الاستدعاء', 'العام الدراسي', 'الاختصاص', 'النص'],
      values: (x) => [x['type'] ?? '', x['number'] ?? '', x['date'] ?? '',
        x['recipient'] ?? '', x['personName'] ?? '', x['summonsDate'] ?? '', x['summonsTime'] ?? '',
        x['academicYear'] ?? '', x['specialty'] ?? '', x['body'] ?? ''],
      prefix: 'guest_letter',
    );
  }

  Future<void> _pickTransferAttachments() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true, withData: true,
      type: FileType.custom, allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
    );
    if (result == null || !mounted) return;
    try {
      final root = await getApplicationDocumentsDirectory();
      final folder = Directory('${root.path}${Platform.pathSeparator}guest_transfer_attachments');
      await folder.create(recursive: true);
      for (final picked in result.files) {
        final bytes = picked.bytes;
        if (bytes == null) continue;
        final safeName = picked.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
        final target = File('${folder.path}${Platform.pathSeparator}${DateTime.now().microsecondsSinceEpoch}_$safeName');
        await target.writeAsBytes(bytes, flush: true);
        _transferAttachmentPaths.add(target.path);
      }
      setState(() {});
      _message('تم إرفاق ${result.files.length} ملف محلياً.');
    } catch (e) {
      _message('تعذر حفظ المرفقات: $e', error: true);
    }
  }

  Future<void> _addTransfer() async {
    final selected = _transferKind == 'student'
        ? _transferPeople.where((p) => _transferSelectedPeople.contains(p['id'])).toList()
        : _transferPeople.where((p) => p['id'] == _transferPerson).toList();
    final destination = _destination.text.trim().isNotEmpty ? _destination.text.trim() : _transferSchool;
    if (selected.isEmpty || destination.trim().isEmpty) {
      _message('اختر شخصاً واحداً على الأقل واكتب المدرسة أو الجهة المقترحة.', error: true);
      return;
    }
    if (_transferKind != 'student' && _transferEndDateValue == null) {
      _message('حدد تاريخ انتهاء أو مباشرة النقل.', error: true);
      return;
    }
    final created = selected.map((person) => <String, String>{
      'id': DateTime.now().microsecondsSinceEpoch.toString() + '_' + (person['id'] ?? ''),
      'kind': _transferLabel, 'personId': person['id'] ?? '', 'personName': _name(person),
      'stage': _transferKind == 'student' ? (person['stage'] ?? '') : '',
      'destination': destination, 'governorate': _transferGovernorate,
      'directorate': _transferDirectorate, 'destinationSchool': _transferSchool,
      'reason': _transferReason.text.trim(),
      'date': _date(_transferDate), 'status': 'مسودة', 'direction': _transferDirection,
      'transferType': _transferType, 'endDate': _transferEndDateValue == null ? '' : _date(_transferEndDateValue!),
      'attachments': _transferAttachmentPaths.join('|'),
    }).toList();
    setState(() => _busy = true);
    try {
      _transfers.insertAll(0, created);
      await _save();
      if (!mounted) return;
      setState(() {
        _destination.clear(); _transferReason.clear(); _transferSelectedPeople.clear();
        _transferAttachmentPaths.clear(); _transferEndDateValue = null; _busy = false;
      });
      _message('تم حفظ ${created.length} طلب انتقال محلياً.');
    } catch (e) {
      final ids = created.map((x) => x['id']).toSet();
      _transfers.removeWhere((x) => ids.contains(x['id']));
      if (mounted) setState(() => _busy = false);
      _message('تعذر حفظ الطلب: ' + e.toString(), error: true);
    }
  }

  Future<void> _setTransferStatus(Map<String, String> item, String status) async {
    final old = item['status'];
    setState(() => item['status'] = status);
    try {
      await _save();
    } catch (e) {
      item['status'] = old ?? 'مسودة';
      if (mounted) setState(() {});
      _message('تعذر تحديث الحالة: ' + e.toString(), error: true);
    }
  }

  Future<void> _deleteTransfer(Map<String, String> item) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('حذف طلب الانتقال'),
      content: Text('هل تريد حذف طلب ' + (item['personName'] ?? '') + '؟'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
      ],
    ));
    if (ok != true) return;
    final index = _transfers.indexOf(item);
    setState(() => _transfers.remove(item));
    try {
      await _save();
    } catch (e) {
      if (index >= 0) _transfers.insert(index, item);
      if (mounted) setState(() {});
      _message('تعذر حذف الطلب: ' + e.toString(), error: true);
    }
  }

  Future<void> _toggleSubject(String subject, bool enabled) async {
    final set = _optional.putIfAbsent(_stage, () => {'التربية الفنية', 'التربية الرياضية'});
    if (enabled) { set.add(subject); } else { set.remove(subject); }
    setState(() {});
    try { await _save(); }
    catch (e) {
      if (enabled) { set.remove(subject); } else { set.add(subject); }
      if (mounted) setState(() {});
      _message('تعذر حفظ المواد: ' + e.toString(), error: true);
    }
  }

  Future<void> _addOptionalSubject() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('إضافة مادة اختيارية'),
      content: TextField(controller: controller, autofocus: true, decoration: const InputDecoration(labelText: 'اسم المادة', border: OutlineInputBorder())),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('إضافة'))],
    ));
    controller.dispose();
    if (value == null || value.trim().isEmpty) return;
    if (_allSubjects.any((x) => x.toLowerCase() == value.toLowerCase())) {
      _message('هذه المادة موجودة مسبقاً.', error: true); return;
    }
    setState(() { _customSubjects.add(value); _optional.putIfAbsent(_stage, () => {'التربية الفنية', 'التربية الرياضية'}).add(value); });
    try { await _save(); _message('تمت إضافة المادة وتفعيلها لهذا الصف.'); }
    catch (e) { setState(() { _customSubjects.remove(value); _optional[_stage]?.remove(value); }); _message('تعذر حفظ المادة: $e', error: true); }
  }

  Future<void> _toggleAttendance(String id, bool present) async {
    final key = _date(DateTime.now()) + '|' + _staffKind + '|' + id;
    final old = _attendance[key];
    setState(() => _attendance[key] = present ? 'حاضر' : 'غائب');
    try {
      await _save();
    } catch (e) {
      if (old == null) { _attendance.remove(key); } else { _attendance[key] = old; }
      if (mounted) setState(() {});
      _message('تعذر حفظ الحضور: ' + e.toString(), error: true);
    }
  }

  Widget _personPicker({
    required List<Map<String, String>> people,
    required String value,
    required String label,
    required ValueChanged<String?> onChanged,
  }) {
    final valid = people.any((p) => p['id'] == value);
    return DropdownButtonFormField<String>(
      value: valid ? value : null,
      isExpanded: true,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      items: people.map((p) => DropdownMenuItem(
        value: p['id'] ?? '', child: Text(_name(p), overflow: TextOverflow.ellipsis),
      )).toList(),
      onChanged: onChanged,
    );
  }

  Widget _lettersTab() {
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Text('المخاطبات والكتب', style: TextStyle(fontFamily: 'Cairo', fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        value: _letterType,
        decoration: const InputDecoration(labelText: 'نوع الكتاب', border: OutlineInputBorder()),
        items: _letterTypes.map((x) => DropdownMenuItem(value: x, child: Text(x))).toList(),
        onChanged: (v) => setState(() {
          _letterType = v ?? _letterTypes.first;
          _letterPerson = _letterPeople.isEmpty ? '' : _letterPeople.first['id'] ?? '';
        }),
      ),
      const SizedBox(height: 8),
      _personPicker(people: _letterPeople, value: _letterPerson,
        label: 'الشخص المرتبط بالكتاب',
        onChanged: (v) => setState(() => _letterPerson = v ?? '')),
      const SizedBox(height: 8),
      TextField(controller: _recipient, decoration: const InputDecoration(labelText: 'الجهة المعنون إليها', border: OutlineInputBorder())),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: TextField(controller: _letterNumber, keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'رقم الكتاب', border: OutlineInputBorder()))),
        const SizedBox(width: 8),
        Expanded(child: OutlinedButton.icon(
          onPressed: () async { final d = await _chooseDate(_letterDate); if (d != null && mounted) setState(() => _letterDate = d); },
          icon: const Icon(Icons.calendar_month), label: Text(_date(_letterDate)),
        )),
      ]),
      if (_letterType == 'استدعاء ولي أمر') ...[
        OutlinedButton.icon(onPressed: () async { final d = await _chooseDate(_summonsDate); if (d != null && mounted) setState(() => _summonsDate = d); }, icon: const Icon(Icons.event), label: Text('موعد الحضور: ${_date(_summonsDate)}')),
        OutlinedButton.icon(onPressed: () async { final t = await showTimePicker(context: context, initialTime: _summonsTime); if (t != null && mounted) setState(() => _summonsTime = t); }, icon: const Icon(Icons.access_time), label: Text('وقت الحضور: ${_summonsTime.format(context)}')),
      ],
      if (_letterType == 'تأييد استمرارية طالب' || _letterType == 'تأييد استمرارية معلم' || _letterType == 'تأييد استمرارية موظف')
        TextField(controller: _academicYear, decoration: const InputDecoration(labelText: 'العام الدراسي', border: OutlineInputBorder())),
      if (_letterType == 'تأييد استمرارية معلم')
        TextField(controller: _specialty, decoration: const InputDecoration(labelText: 'اختصاص المعلم', border: OutlineInputBorder())),
      const SizedBox(height: 8),
      TextField(controller: _letterText, minLines: 4, maxLines: 7,
        decoration: const InputDecoration(labelText: 'نص الكتاب أو الملاحظات', border: OutlineInputBorder())),
      const SizedBox(height: 8),
      OutlinedButton.icon(onPressed: _insertLetterTemplate, icon: const Icon(Icons.auto_awesome), label: const Text('إدراج صيغة مقترحة للكتاب')),
      const SizedBox(height: 8),
      FilledButton.icon(onPressed: _busy ? null : _saveLetter,
        icon: const Icon(Icons.save), label: const Text('حفظ الكتاب محلياً')),
      const Divider(height: 28),
      const Text('سجل الكتب المحفوظة', style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold)),
      if (_letters.isEmpty) const Padding(padding: EdgeInsets.all(14), child: Text('لا توجد كتب محفوظة بعد.')),
      ..._letters.map((item) => Card(child: ListTile(
        title: Text(item['type'] ?? 'كتاب'),
        subtitle: Text((item['personName'] ?? '') + ' • ' + (item['recipient'] ?? '') + ' • ' + (item['date'] ?? '')),
        trailing: PopupMenuButton<String>(
          onSelected: (v) {
            if (v == 'pdf') _exportLetter(item, true);
            if (v == 'excel') _exportLetter(item, false);
            if (v == 'delete') _deleteLetter(item);
            if (v == 'view') showDialog<void>(context: context, builder: (ctx) => AlertDialog(
              title: Text(item['type'] ?? 'كتاب'),
              content: SingleChildScrollView(child: Text(
                'العدد: ' + (item['number'] ?? '') + '\nالتاريخ: ' + (item['date'] ?? '') +
                '\nإلى: ' + (item['recipient'] ?? '') + '\nالاسم: ' + (item['personName'] ?? '') +
                '\n\n' + (item['body'] ?? ''),
              )),
            ));
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'view', child: Text('معاينة')),
            PopupMenuItem(value: 'pdf', child: Text('تصدير PDF')),
            PopupMenuItem(value: 'excel', child: Text('تصدير Excel')),
            PopupMenuItem(value: 'delete', child: Text('حذف الكتاب')),
          ],
        ),
      ))),
    ]);
  }

  Future<void> _previewStudent(Map<String, String> student, bool certificate) async {
    final photoPath = student['photoPath'] ?? '';
    final hasPhoto = photoPath.isNotEmpty && File(photoPath).existsSync();
    await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: certificate ? const Color(0xFF172554) : _cardSurface,
      title: Text(certificate ? 'شهادة شكر وتقدير تجريبية' : 'بطاقة معلومات طالب تجريبية', style: TextStyle(fontFamily: 'Cairo', color: certificate ? Colors.white : _cardAccent, fontWeight: FontWeight.bold)),
      content: SingleChildScrollView(child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: certificate ? const Color(0xFF172554) : _cardSurface, border: Border.all(color: certificate ? const Color(0xFFD6B968) : _cardAccent, width: _cardTemplate == 'رسمي' ? 2 : 1), borderRadius: BorderRadius.circular(14)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (hasPhoto) CircleAvatar(radius: 38, backgroundImage: FileImage(File(photoPath)))
        else const CircleAvatar(radius: 38, child: Icon(Icons.person, size: 38)),
        const SizedBox(height: 10),
        Text(_name(student), style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold, fontSize: 18)),
        if (certificate) ...[
          const SizedBox(height: 12), Text(_reason.text),
          const SizedBox(height: 8), Text(_principal.text),
        ] else ...[
          const SizedBox(height: 12),
          _detail('الرقم التعريفي', student['id']),
          _detail('الجنس', student['gender']),
          _detail('الصف', student['stage']),
          _detail('الشعبة', student['room']),
          _detail('ولي الأمر', student['guardian']),
          _detail('تاريخ الميلاد', student['birth']),
        ],
        const SizedBox(height: 12),
        Text('القالب: $_cardTemplate • اللون: $_cardPalette', style: TextStyle(fontFamily: 'Cairo', color: _cardAccent, fontSize: 11, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        const Text('معاينة لبيانات تجريبية محلية.', style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700, fontSize: 11)),
      ]))),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
    ));
  }

  Widget _detail(String label, String? value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(children: [
      SizedBox(width: 105, child: Text(label, style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700))),
      Expanded(child: Text((value ?? '').isEmpty ? '—' : value!)),
    ]),
  );

  Future<void> _exportStudent(Map<String, String> student, bool certificate) async {
    final row = <String, String>{
      'name': _name(student), 'id': student['id'] ?? '',
      'gender': student['gender'] ?? '', 'stage': student['stage'] ?? '',
      'room': student['room'] ?? '', 'guardian': student['guardian'] ?? '',
      'birth': student['birth'] ?? '', 'reason': _reason.text,
      'principal': _principal.text,
    };
    await widget.onExportPdf(
      title: certificate ? 'شهادة شكر وتقدير تجريبية' : 'بطاقة معلومات طالب تجريبية - $_cardTemplate - $_cardPalette',
      records: [row],
      columns: certificate ? const ['اسم الطالب', 'سبب الشكر', 'اسم المدير'] :
        const ['اسم الطالب', 'الرقم التعريفي', 'الجنس', 'الصف', 'الشعبة', 'ولي الأمر', 'تاريخ الميلاد'],
      values: (x) => certificate ?
        [x['name']!, x['reason']!, x['principal']!] :
        [x['name']!, x['id']!, x['gender']!, x['stage']!, x['room']!, x['guardian']!, x['birth']!],
      prefix: certificate ? 'guest_appreciation' : 'guest_student_card',
    );
  }

  String _cardValue(Map<String, String> student, String key) =>
      key == 'name' ? _name(student) : (student[key] ?? '');

  Future<void> _exportSelectedCards() async {
    final selected = widget.students.where((s) => _selectedCardIds.contains(s['id'])).toList();
    if (selected.isEmpty) { _message('حدد طالباً واحداً على الأقل.', error: true); return; }
    final fields = <String>['name', ..._cardFieldLabels.keys.where((key) => _cardFields[key] == true)];
    final labels = <String, String>{'name': 'اسم الطالب', ..._cardFieldLabels};
    await widget.onExportPdf(title: 'بطاقات الطلاب التجريبية - $_cardTemplate - $_cardPalette', records: selected,
      columns: fields.map((key) => labels[key]!).toList(),
      values: (s) => fields.map((key) => _cardValue(s, key)).toList(),
      prefix: 'guest_student_cards_batch');
  }

  Widget _cardsTab() {
    final card = _find(widget.students, _cardPerson);
    final award = _find(widget.students, _awardPerson);
    return ListView(padding: const EdgeInsets.all(16), children: [
      FilledButton.icon(
        icon: const Icon(Icons.assignment_outlined),
        label: const Text('البطاقات الامتحانية'),
        onPressed: () => Navigator.push(context, MaterialPageRoute(
          builder: (_) => ExamCardScreen(
            token: '', schoolId: 'guest', schoolName: 'مدرسة الرافدين التجريبية',
            allStudents: widget.students, guest: true,
          ),
        )),
      ),
      const SizedBox(height: 16),
      const Text('بطاقات معلومات الطلاب', style: TextStyle(fontFamily: 'Cairo', fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      const Text('يمكن اختيار طالب واحد أو مجموعة طلاب، وتحديد الحقول المطلوبة والقالب واللون قبل المعاينة والتصدير.'),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(value: _cardTemplate, decoration: const InputDecoration(labelText: 'قالب البطاقة', border: OutlineInputBorder()), items: const ['رسمي', 'عصري', 'بسيط'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => setState(() => _cardTemplate = v ?? 'عصري')),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(value: _cardPalette, decoration: const InputDecoration(labelText: 'لون البطاقة', border: OutlineInputBorder()), items: const ['كحلي', 'أخضر', 'ذهبي'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => setState(() => _cardPalette = v ?? 'كحلي')),
      Wrap(spacing: 6, runSpacing: 4, children: _cardFieldLabels.entries.map((entry) => FilterChip(
        label: Text(entry.value), selected: _cardFields[entry.key] == true,
        onSelected: (value) => setState(() => _cardFields[entry.key] = value),
      )).toList()),
      Card(child: Column(children: [
        for (final student in widget.students) CheckboxListTile(
          dense: true, value: _selectedCardIds.contains(student['id']), title: Text(_name(student)),
          subtitle: Text('${student['stage'] ?? ''} • ${student['room'] ?? ''}'),
          onChanged: (v) => setState(() { if (v == true) { _selectedCardIds.add(student['id'] ?? ''); } else { _selectedCardIds.remove(student['id']); } }),
        ),
      ])),
      Wrap(spacing: 8, children: [
        OutlinedButton.icon(onPressed: () => setState(() => _selectedCardIds.addAll(widget.students.map((s) => s['id'] ?? ''))), icon: const Icon(Icons.select_all), label: const Text('تحديد الكل')),
        OutlinedButton.icon(onPressed: () => setState(_selectedCardIds.clear), icon: const Icon(Icons.deselect), label: const Text('إلغاء التحديد')),
        FilledButton.icon(onPressed: _exportSelectedCards, icon: const Icon(Icons.picture_as_pdf), label: Text('تصدير بطاقات (${_selectedCardIds.length})')),
      ]),
      const Divider(height: 26),
      _personPicker(people: widget.students, value: _cardPerson, label: 'اختر الطالب',
        onChanged: (v) => setState(() => _cardPerson = v ?? '')),
      if (card != null) ...[
        Card(child: ListTile(leading: const Icon(Icons.badge), title: Text(_name(card)),
          subtitle: Text((card['stage'] ?? '') + ' • ' + (card['room'] ?? '')))),
        Wrap(spacing: 8, children: [
          OutlinedButton.icon(onPressed: () => _previewStudent(card, false),
            icon: const Icon(Icons.preview), label: const Text('معاينة البطاقة')),
          FilledButton.icon(onPressed: () => _exportStudent(card, false),
            icon: const Icon(Icons.picture_as_pdf), label: const Text('تصدير PDF')),
        ]),
      ],
      const Divider(height: 30),
      const Text('شهادة الشكر والتقدير', style: TextStyle(fontFamily: 'Cairo', fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      _personPicker(people: widget.students, value: _awardPerson, label: 'اختر الطالب للشهادة',
        onChanged: (v) => setState(() => _awardPerson = v ?? '')),
      const SizedBox(height: 8),
      TextField(controller: _reason, decoration: const InputDecoration(labelText: 'سبب الشكر والتقدير', border: OutlineInputBorder())),
      const SizedBox(height: 8),
      TextField(controller: _principal, decoration: const InputDecoration(labelText: 'اسم مدير المدرسة', border: OutlineInputBorder())),
      if (award != null) Wrap(spacing: 8, children: [
        OutlinedButton.icon(onPressed: () => _previewStudent(award, true),
          icon: const Icon(Icons.workspace_premium), label: const Text('معاينة الشهادة')),
        FilledButton.icon(onPressed: () => _exportStudent(award, true),
          icon: const Icon(Icons.picture_as_pdf), label: const Text('تصدير الشهادة PDF')),
      ]),
    ]);
  }

  Widget _transfersTab() {
    final studentStages = _stages;
    final stageStudents = _transferPeople.where((p) => (p['stage'] ?? '') == _transferStage).toList();
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Text('الانتقالات التجريبية', style: TextStyle(fontFamily: 'Cairo', fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        value: _transferKind,
        decoration: const InputDecoration(labelText: 'فئة السجل', border: OutlineInputBorder()),
        items: const [
          DropdownMenuItem(value: 'student', child: Text('الطلاب')),
          DropdownMenuItem(value: 'teacher', child: Text('المعلمون')),
          DropdownMenuItem(value: 'employee', child: Text('الموظفون')),
        ],
        onChanged: (v) => setState(() {
          _transferKind = v ?? 'student';
          _transferPerson = _transferPeople.isEmpty ? '' : _transferPeople.first['id'] ?? '';
          _transferSelectedPeople.clear();
          _transferStage = _stages.isEmpty ? '' : _stages.first;
        }),
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        value: _transferDirection,
        decoration: const InputDecoration(labelText: 'اتجاه الطلب', border: OutlineInputBorder()),
        items: const [DropdownMenuItem(value: 'صادر', child: Text('صادر')), DropdownMenuItem(value: 'وارد', child: Text('وارد'))],
        onChanged: (v) => setState(() => _transferDirection = v ?? 'صادر'),
      ),
      const SizedBox(height: 8),
      if (_transferKind == 'student') ...[
        if (studentStages.isNotEmpty) DropdownButtonFormField<String>(
          value: studentStages.contains(_transferStage) ? _transferStage : studentStages.first,
          decoration: const InputDecoration(labelText: 'الصف الدراسي', border: OutlineInputBorder()),
          items: studentStages.map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
          onChanged: (v) => setState(() { _transferStage = v ?? studentStages.first; _transferSelectedPeople.clear(); }),
        ),
        const SizedBox(height: 6),
        Text('اختر طالباً أو عدة طلاب (${_transferSelectedPeople.length} محدد)', style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold)),
        Card(child: Column(children: stageStudents.map((p) => CheckboxListTile(
          dense: true, value: _transferSelectedPeople.contains(p['id']), title: Text(_name(p)),
          onChanged: (v) => setState(() { if (v == true) { _transferSelectedPeople.add(p['id'] ?? ''); } else { _transferSelectedPeople.remove(p['id']); } }),
        )).toList())),
        TextButton(onPressed: () => setState(() { final ids = stageStudents.map((p) => p['id'] ?? '').toSet(); if (ids.every(_transferSelectedPeople.contains)) { _transferSelectedPeople.removeAll(ids); } else { _transferSelectedPeople.addAll(ids); } }), child: const Text('تحديد / إلغاء طلاب الصف')),
      ] else _personPicker(people: _transferPeople, value: _transferPerson,
        label: 'المعلم أو الموظف المطلوب نقله', onChanged: (v) => setState(() => _transferPerson = v ?? '')),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(value: _transferType, decoration: const InputDecoration(labelText: 'نوع النقل', border: OutlineInputBorder()),
        items: const ['نقل دائم', 'نقل مؤقت', 'نقل خدمات', 'تغيير مدرسة'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
        onChanged: (v) => setState(() => _transferType = v ?? 'نقل دائم')),
      if (_transferKind != 'student') OutlinedButton.icon(onPressed: () async { final d = await _chooseDate(_transferEndDateValue ?? DateTime.now()); if (d != null && mounted) setState(() { _transferEndDateValue = d; _transferEndDate.text = _date(d); }); }, icon: const Icon(Icons.event_available), label: Text(_transferEndDateValue == null ? 'تحديد تاريخ المباشرة / الانتهاء' : 'تاريخ المباشرة / الانتهاء: ${_date(_transferEndDateValue!)}')),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        value: _transferGovernorate,
        decoration: const InputDecoration(labelText: 'المحافظة', border: OutlineInputBorder()),
        items: _directorates.keys.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
        onChanged: (v) => setState(() {
          _transferGovernorate = v ?? 'بغداد';
          _transferDirectorate = _directorates[_transferGovernorate]!.first;
          _transferSchool = _schools[_transferDirectorate]!.first;
        }),
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        value: (_directorates[_transferGovernorate] ?? const <String>[]).contains(_transferDirectorate) ? _transferDirectorate : _directorates[_transferGovernorate]!.first,
        decoration: const InputDecoration(labelText: 'المديرية / القطاع', border: OutlineInputBorder()),
        items: (_directorates[_transferGovernorate] ?? const <String>[]).map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
        onChanged: (v) => setState(() {
          _transferDirectorate = v ?? _directorates[_transferGovernorate]!.first;
          _transferSchool = _schools[_transferDirectorate]!.first;
        }),
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        value: (_schools[_transferDirectorate] ?? const <String>[]).contains(_transferSchool) ? _transferSchool : _schools[_transferDirectorate]!.first,
        decoration: const InputDecoration(labelText: 'المدرسة المستهدفة', border: OutlineInputBorder()),
        items: (_schools[_transferDirectorate] ?? const <String>[]).map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
        onChanged: (v) => setState(() => _transferSchool = v ?? _schools[_transferDirectorate]!.first),
      ),
      const SizedBox(height: 8),
      TextField(controller: _destination, decoration: const InputDecoration(labelText: 'جهة أو مدرسة أخرى (اختياري)', border: OutlineInputBorder())),
      const SizedBox(height: 8),
      TextField(controller: _transferReason, decoration: const InputDecoration(labelText: 'سبب الانتقال', border: OutlineInputBorder())),
      const SizedBox(height: 8),
      OutlinedButton.icon(onPressed: _pickTransferAttachments, icon: const Icon(Icons.attach_file), label: Text('إرفاق ملفات PDF أو صور (${_transferAttachmentPaths.length})')),
      if (_transferAttachmentPaths.isNotEmpty) Wrap(spacing: 6, children: _transferAttachmentPaths.map((path) => Chip(label: Text(path.split(Platform.pathSeparator).last, overflow: TextOverflow.ellipsis), onDeleted: () => setState(() => _transferAttachmentPaths.remove(path)))).toList()),
      OutlinedButton.icon(
        onPressed: () async { final d = await _chooseDate(_transferDate); if (d != null && mounted) setState(() => _transferDate = d); },
        icon: const Icon(Icons.calendar_month), label: Text(_date(_transferDate)),
      ),
      FilledButton.icon(onPressed: _busy ? null : _addTransfer,
        icon: const Icon(Icons.add), label: const Text('إضافة طلب انتقال')),
      const Divider(height: 28),
      const Text('الطلبات المسجلة', style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold)),
      if (_transfers.isEmpty) const Padding(padding: EdgeInsets.all(14), child: Text('لا توجد طلبات محفوظة.')),
      ..._transfers.map((item) => Card(child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text((item['personName'] ?? '') + ' • ' + (item['kind'] ?? '') + ' • ' + (item['direction'] ?? 'صادر'), style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold)),
          Text('إلى: ' + (item['destination'] ?? '') + ' • ' + (item['date'] ?? '')),
          if ((item['governorate'] ?? '').isNotEmpty) Text('التسلسل الإداري: ${item['governorate']} / ${item['directorate'] ?? ''} / ${item['destinationSchool'] ?? ''}'),
          if ((item['reason'] ?? '').isNotEmpty) Text('السبب: ' + item['reason']!),
          if ((item['stage'] ?? '').isNotEmpty) Text('الصف: ' + item['stage']!),
          if ((item['transferType'] ?? '').isNotEmpty) Text('نوع النقل: ' + item['transferType']!),
          if ((item['endDate'] ?? '').isNotEmpty) Text('تاريخ المباشرة / الانتهاء: ' + item['endDate']!),
          if ((item['attachments'] ?? '').isNotEmpty) Text('المرفقات المحلية: ' + (item['attachments']!.split('|').length).toString() + ' ملف'),
          Row(children: [
            const Text('الحالة: '),
            Expanded(child: DropdownButton<String>(
              value: item['status'] ?? 'مسودة', isExpanded: true,
              items: const [
                DropdownMenuItem(value: 'مسودة', child: Text('مسودة')),
                DropdownMenuItem(value: 'قيد المتابعة', child: Text('قيد المتابعة')),
                DropdownMenuItem(value: 'مكتمل', child: Text('مكتمل')),
                DropdownMenuItem(value: 'مرفوض', child: Text('مرفوض')),
              ],
              onChanged: (v) { if (v != null) _setTransferStatus(item, v); },
            )),
            IconButton(onPressed: () => _deleteTransfer(item),
              icon: const Icon(Icons.delete_outline, color: Colors.red)),
          ]),
        ]),
      ))),
      if (_transfers.isNotEmpty) OutlinedButton.icon(
        onPressed: () => widget.onExportExcel(
          title: 'طلبات الانتقال التجريبية', records: _transfers,
          columns: const ['الاتجاه', 'الفئة', 'الاسم', 'الصف', 'نوع النقل', 'المحافظة', 'المديرية', 'المدرسة', 'الوجهة', 'السبب', 'التاريخ', 'تاريخ الانتهاء', 'المرفقات', 'الحالة'], 
          values: (x) => [x['direction'] ?? 'صادر', x['kind'] ?? '', x['personName'] ?? '', x['stage'] ?? '', x['transferType'] ?? '', x['governorate'] ?? '', x['directorate'] ?? '', x['destinationSchool'] ?? '', x['destination'] ?? '', x['reason'] ?? '', x['date'] ?? '', x['endDate'] ?? '', x['attachments'] ?? '', x['status'] ?? ''], 
          prefix: 'guest_transfers',
        ),
        icon: const Icon(Icons.table_view), label: const Text('تصدير الطلبات Excel'),
      ),
    ]);
  }

  Widget _optionalTab() {
    final stages = _stages;
    final selected = _optional.putIfAbsent(_stage, () => {'التربية الفنية', 'التربية الرياضية'});
    final visibleSubjects = _allSubjects.where((subject) => _showDisabledSubjects ? !selected.contains(subject) : selected.contains(subject)).toList();
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Text('المواد الاختيارية', style: TextStyle(fontFamily: 'Cairo', fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 6),
      const Text('فعّل المواد أو أوقفها لكل صف. المواد غير المفعّلة تبقى ظاهرة في تبويب مستقل ويمكن إعادة تفعيلها، كما يمكنك إضافة مواد جديدة.'),
      const SizedBox(height: 10),
      if (stages.isNotEmpty) DropdownButtonFormField<String>(
        value: stages.contains(_stage) ? _stage : stages.first,
        decoration: const InputDecoration(labelText: 'الصف الدراسي', border: OutlineInputBorder()),
        items: stages.map((x) => DropdownMenuItem(value: x, child: Text(x))).toList(),
        onChanged: (v) => setState(() => _stage = v ?? stages.first),
      ) else const Text('أضف صفاً دراسياً إلى سجلات الطلاب أولاً.'),
      const SizedBox(height: 8),
      SegmentedButton<bool>(segments: const [ButtonSegment(value: false, label: Text('المفعّلة')), ButtonSegment(value: true, label: Text('غير المفعّلة'))], selected: {_showDisabledSubjects}, onSelectionChanged: (v) => setState(() => _showDisabledSubjects = v.first)),
      const SizedBox(height: 8),
      OutlinedButton.icon(onPressed: _addOptionalSubject, icon: const Icon(Icons.add), label: const Text('إضافة مادة اختيارية')),
      Card(child: Column(children: visibleSubjects.map((subject) => SwitchListTile(
        value: selected.contains(subject), title: Text(subject),
        subtitle: Text(selected.contains(subject) ? 'مفعّلة' : 'غير مفعّلة'),
        onChanged: stages.isEmpty ? null : (v) => _toggleSubject(subject, v),
      )).toList())),
      OutlinedButton.icon(
        onPressed: () => widget.onExportExcel(
          title: 'المواد الاختيارية - ' + _stage,
          records: _allSubjects.map((x) => <String, String>{
            'stage': _stage, 'subject': x, 'status': selected.contains(x) ? 'مفعّلة' : 'غير مفعّلة',
          }).toList(),
          columns: const ['الصف', 'المادة', 'الحالة'],
          values: (x) => [x['stage'] ?? '', x['subject'] ?? '', x['status'] ?? ''],
          prefix: 'guest_optional_subjects',
        ),
        icon: const Icon(Icons.download), label: const Text('تصدير المواد Excel'),
      ),
    ]);
  }

  Widget _staffTab() {
    final people = _staffKind == 'teacher' ? widget.teachers : widget.employees;
    final query = _search.text.trim().toLowerCase();
    final filtered = people.where((p) =>
      (p['name'] ?? '').toLowerCase().contains(query) ||
      (p['id'] ?? '').toLowerCase().contains(query)).toList();
    final today = _date(DateTime.now());
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Text('أدوات المعلمين والموظفين', style: TextStyle(fontFamily: 'Cairo', fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'teacher', label: Text('المعلمون'), icon: Icon(Icons.co_present)),
          ButtonSegment(value: 'employee', label: Text('الموظفون'), icon: Icon(Icons.badge)),
        ],
        selected: {_staffKind},
        onSelectionChanged: (v) => setState(() => _staffKind = v.first),
      ),
      const SizedBox(height: 8),
      TextField(controller: _search, onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'بحث بالاسم أو الرقم', border: OutlineInputBorder())),
      const SizedBox(height: 10),
      Text('الحضور اليومي • ' + today, style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold)),
      ...filtered.map((person) {
        final id = person['id'] ?? '';
        final key = today + '|' + _staffKind + '|' + id;
        final status = _attendance[key] ?? 'غير محدد';
        final subtitle = _staffKind == 'teacher'
          ? (person['specialty'] ?? '') + ' • ' + status
          : (person['position'] ?? '') + ' • ' + (person['department'] ?? '') + ' • ' + status;
        return Card(child: SwitchListTile(
          value: status == 'حاضر', title: Text(_name(person)), subtitle: Text(subtitle),
          onChanged: (v) => _toggleAttendance(id, v),
        ));
      }),
      if (filtered.isNotEmpty) OutlinedButton.icon(
        onPressed: () => widget.onExportPdf(
          title: _staffKind == 'teacher' ? 'سجل حضور المعلمين' : 'سجل حضور الموظفين',
          records: filtered,
          columns: const ['الاسم', 'الرقم', 'الاختصاص أو العنوان', 'الحالة'],
          values: (p) {
            final key = today + '|' + _staffKind + '|' + (p['id'] ?? '');
            return [_name(p), p['id'] ?? '',
              _staffKind == 'teacher' ? p['specialty'] ?? '' : p['position'] ?? '',
              _attendance[key] ?? 'غير محدد'];
          },
          prefix: _staffKind == 'teacher' ? 'guest_teacher_attendance' : 'guest_employee_attendance',
        ),
        icon: const Icon(Icons.picture_as_pdf), label: const Text('تصدير سجل الحضور PDF'),
      ),
      OutlinedButton.icon(
        onPressed: () => widget.onExportExcel(
          title: _staffKind == 'teacher' ? 'بيانات المعلمين' : 'بيانات الموظفين',
          records: people,
          columns: _staffKind == 'teacher'
            ? const ['الاسم', 'الرقم', 'الاختصاص', 'الهاتف']
            : const ['الاسم', 'الرقم', 'العنوان الوظيفي', 'القسم', 'الهاتف'],
          values: (p) => _staffKind == 'teacher'
            ? [_name(p), p['id'] ?? '', p['specialty'] ?? '', p['phone'] ?? '']
            : [_name(p), p['id'] ?? '', p['position'] ?? '', p['department'] ?? '', p['phone'] ?? ''],
          prefix: _staffKind == 'teacher' ? 'guest_teachers_admin' : 'guest_employees_admin',
        ),
        icon: const Icon(Icons.table_view), label: const Text('تصدير بيانات الفئة Excel'),
      ),
    ]);
  }

  @override
  void dispose() {
    _tabs.dispose();
    _recipient.dispose();
    _letterText.dispose();
    _letterNumber.dispose();
    _reason.dispose();
    _principal.dispose();
    _destination.dispose();
    _transferReason.dispose();
    _search.dispose();
    _academicYear.dispose();
    _specialty.dispose();
    _transferEndDate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Directionality(
      textDirection: TextDirection.rtl,
      child: EmisPageScaffold(
        appBar: EmisPageAppBar(icon: Icons.admin_panel_settings_rounded, 
          title: const Text('الأدوات الإدارية التجريبية'),
          bottom: TabBar(controller: _tabs, isScrollable: true, tabs: const [
            Tab(text: 'الكتب'), Tab(text: 'البطاقات'), Tab(text: 'الانتقالات'),
            Tab(text: 'المواد'), Tab(text: 'المعلمون والموظفون'),
            Tab(text: 'الامتحانات الشفوية'),
          ]),
        ),
        body: TabBarView(controller: _tabs, children: [
          _lettersTab(), _cardsTab(), _transfersTab(), _optionalTab(), _staffTab(),
          Center(child: FilledButton.icon(
            icon: const Icon(Icons.record_voice_over),
            label: const Text('كشوف الامتحانات الشفوية'),
            onPressed: () => Navigator.push(context, MaterialPageRoute(
              builder: (_) => OralExamScreen(
                token: '', schoolId: 'guest', schoolName: 'مدرسة الرافدين التجريبية',
                allStudents: widget.students, guest: true,
              ),
            )),
          )),
        ]),
      ),
    );
  }
}
