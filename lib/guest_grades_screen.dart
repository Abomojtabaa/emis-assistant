import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class GuestGradesScreen extends StatefulWidget {
  final List<Map<String, String>> students;

  const GuestGradesScreen({super.key, required this.students});

  @override
  State<GuestGradesScreen> createState() => _GuestGradesScreenState();
}

class _GuestGradesScreenState extends State<GuestGradesScreen> {
  static const String _storageKey = 'guest_demo_grades_v1';
  static const List<String> _subjects = [
    'اللغة العربية', 'اللغة الإنكليزية', 'الرياضيات', 'العلوم',
    'الاجتماعيات', 'التربية الإسلامية', 'التربية الفنية', 'التربية الرياضية',
  ];
  static const List<String> _terms = [
    'الفصل الدراسي الأول', 'الفصل الدراسي الثاني', 'الدور الثاني',
  ];

  List<Map<String, dynamic>> _records = [];
  Map<String, String> _gradeInputs = {};
  String? _stage;
  String? _room;
  String _subject = _subjects.first;
  String _term = _terms.first;
  bool _loading = true;
  bool _saving = false;

  List<String> get _stages => widget.students
      .map((student) => (student['stage'] ?? '').trim())
      .where((value) => value.isNotEmpty)
      .toSet()
      .toList()..sort();

  List<String> get _rooms => widget.students
      .where((student) => (student['stage'] ?? '').trim() == _stage)
      .map((student) => (student['room'] ?? '').trim())
      .where((value) => value.isNotEmpty)
      .toSet()
      .toList()..sort();

  List<Map<String, String>> get _visibleStudents => widget.students
      .where((student) =>
          (student['stage'] ?? '').trim() == _stage &&
          (student['room'] ?? '').trim() == _room)
      .toList()..sort((a, b) => _displayName(a).compareTo(_displayName(b)));

  String _displayName(Map<String, String> student) {
    final fullName = (student['name'] ?? '').trim();
    if (fullName.isNotEmpty) return fullName;
    return [
      student['firstName'], student['fatherName'],
      student['grandFatherName'], student['fathersGrandFatherName'],
    ].whereType<String>().map((part) => part.trim())
        .where((part) => part.isNotEmpty).join(' ');
  }

  String _recordKey(String studentId) =>
      (_stage ?? '') + '|' + (_room ?? '') + '|' + _subject + '|' + _term + '|' + studentId;

  @override
  void initState() {
    super.initState();
    _initialise();
  }

  String _studentsSignature(List<Map<String, String>> students) => students
      .map((student) => [student['id'], student['name'], student['stage'], student['room']].join('|'))
      .join('||');

  @override
  void didUpdateWidget(covariant GuestGradesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_studentsSignature(oldWidget.students) != _studentsSignature(widget.students)) {
      final stages = _stages;
      if (!stages.contains(_stage)) _stage = stages.isEmpty ? null : stages.first;
      final rooms = _rooms;
      if (!rooms.contains(_room)) _room = rooms.isEmpty ? null : rooms.first;
      _refreshContextGrades();
    }
  }

  Future<void> _initialise() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _records = decoded.whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item)).toList();
        }
      }
    } catch (_) {
      _records = [];
    }
    final stages = _stages;
    _stage = stages.isEmpty ? null : stages.first;
    final rooms = _rooms;
    _room = rooms.isEmpty ? null : rooms.first;
    _refreshContextGrades();
    if (mounted) setState(() => _loading = false);
  }

  void _refreshContextGrades() {
    final values = <String, String>{};
    for (final student in _visibleStudents) {
      final id = student['id'] ?? '';
      for (final record in _records) {
        if ((record['studentId'] ?? '').toString() == id &&
            (record['stage'] ?? '').toString() == (_stage ?? '') &&
            (record['room'] ?? '').toString() == (_room ?? '') &&
            (record['subject'] ?? '').toString() == _subject &&
            (record['term'] ?? '').toString() == _term) {
          values[id] = (record['value'] ?? '').toString();
          break;
        }
      }
    }
    _gradeInputs = values;
    if (mounted) setState(() {});
  }

  void _changeContext({String? stage, String? room, String? subject, String? term}) {
    setState(() {
      if (stage != null) {
        _stage = stage;
        final rooms = _rooms;
        _room = rooms.isEmpty ? null : rooms.first;
      }
      if (room != null) _room = room;
      if (subject != null) _subject = subject;
      if (term != null) _term = term;
    });
    _refreshContextGrades();
  }

  String _normaliseDigits(String value) {
    const eastern = '٠١٢٣٤٥٦٧٨٩';
    const persian = '۰۱۲۳۴۵۶۷۸۹';
    var result = value.trim();
    for (var i = 0; i < 10; i++) {
      result = result.replaceAll(eastern[i], '$i').replaceAll(persian[i], '$i');
    }
    return result;
  }

  Future<void> _saveGrades() async {
    if (_saving) return;
    final students = _visibleStudents;
    if (students.isEmpty) {
      _message('لا توجد أسماء طلاب ضمن هذا الصف والشعبة.', error: true);
      return;
    }

    final updates = <Map<String, dynamic>>[];
    for (final student in students) {
      final id = student['id'] ?? '';
      final raw = (_gradeInputs[id] ?? '').trim();
      if (raw.isEmpty) continue;
      final value = _normaliseDigits(raw);
      if (value != 'غ' && value != 'م') {
        final number = int.tryParse(value);
        if (number == null || number < 0 || number > 100) {
          _message('تحقق من درجة ' + _displayName(student) +
              '؛ الدرجة يجب أن تكون من 0 إلى 100 أو غ أو م.', error: true);
          return;
        }
      }
      updates.add({
        'studentId': id,
        'studentName': _displayName(student),
        'stage': _stage ?? '',
        'room': _room ?? '',
        'subject': _subject,
        'term': _term,
        'value': value,
      });
    }

    if (updates.isEmpty) {
      _message('أدخل درجة طالب واحد على الأقل قبل الحفظ.', error: true);
      return;
    }

    setState(() => _saving = true);
    try {
      final updatedKeys = updates.map((record) => [
        record['stage'], record['room'], record['subject'],
        record['term'], record['studentId'],
      ].join('|')).toSet();
      _records.removeWhere((record) => updatedKeys.contains([
        record['stage'], record['room'], record['subject'],
        record['term'], record['studentId'],
      ].join('|')));
      _records.addAll(updates);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey, jsonEncode(_records));
      if (!mounted) return;
      _message('تم حفظ ' + updates.length.toString() +
          ' درجة محلياً في البيئة التجريبية.');
      _refreshContextGrades();
    } catch (error) {
      _message('تعذر حفظ الدرجات: ' + error.toString(), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _message(String value, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(value),
        backgroundColor: error ? Colors.red.shade800 : Colors.green.shade800,
      ));
  }

  Widget _selector({
    required String label,
    required String? value,
    required List<String> options,
    required ValueChanged<String?> onChanged,
  }) {
    return DropdownButtonFormField<String>(
      value: options.contains(value) ? value : null,
      isExpanded: true,
      dropdownColor: const Color(0xFF172033),
      style: const TextStyle(fontFamily: 'Cairo', color: Colors.white, fontSize: 13),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF)),
        filled: true,
        fillColor: const Color(0xFF111827),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Colors.white12),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF60A5FA)),
        ),
      ),
      items: options.map((item) => DropdownMenuItem(
        value: item,
        child: Text(item, overflow: TextOverflow.ellipsis),
      )).toList(),
      onChanged: options.isEmpty ? null : onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());

    final students = _visibleStudents;
    final entered = students.where((student) =>
        (_gradeInputs[student['id'] ?? ''] ?? '').trim().isNotEmpty).length;
    final numericValues = students
        .map((student) => int.tryParse(_normaliseDigits(
            _gradeInputs[student['id'] ?? ''] ?? '')))
        .whereType<int>().toList();
    final average = numericValues.isEmpty
        ? '—'
        : (numericValues.reduce((a, b) => a + b) / numericValues.length)
            .toStringAsFixed(1);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF172554),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Text(
              'سجّل درجات الطلاب حسب الصف والشعبة والمادة والفصل الدراسي. تُحفظ جميع الدرجات على هذا الجهاز فقط ولا تُرسل إلى نظام EMIS.',
              style: TextStyle(fontFamily: 'Cairo', color: Colors.white, height: 1.7, fontSize: 12),
            ),
          ),
          const SizedBox(height: 14),
          _selector(
            label: 'الصف الدراسي', value: _stage, options: _stages,
            onChanged: (value) => value == null ? null : _changeContext(stage: value),
          ),
          const SizedBox(height: 10),
          _selector(
            label: 'الشعبة', value: _room, options: _rooms,
            onChanged: (value) => value == null ? null : _changeContext(room: value),
          ),
          const SizedBox(height: 10),
          _selector(
            label: 'المادة الدراسية', value: _subject, options: _subjects,
            onChanged: (value) => value == null ? null : _changeContext(subject: value),
          ),
          const SizedBox(height: 10),
          _selector(
            label: 'الفصل الدراسي', value: _term, options: _terms,
            onChanged: (value) => value == null ? null : _changeContext(term: value),
          ),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: _summary('عدد الطلاب', students.length.toString())),
            const SizedBox(width: 8),
            Expanded(child: _summary('الدرجات المدخلة', entered.toString())),
            const SizedBox(width: 8),
            Expanded(child: _summary('المعدل', average)),
          ]),
          const SizedBox(height: 14),
          if (students.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'لا توجد سجلات طلاب لهذا الصف والشعبة. أضف طلاباً من قسم الطلاب أولاً.',
                textAlign: TextAlign.center,
                style: TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF), height: 1.6),
              ),
            )
          else ...[
            Row(children: [
              const Expanded(child: Text('درجات الطلاب',
                style: TextStyle(fontFamily: 'Cairo', color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold))),
              Text('الدرجة من 100',
                style: TextStyle(fontFamily: 'Cairo', color: Colors.white.withOpacity(0.6), fontSize: 12)),
            ]),
            const SizedBox(height: 8),
            ...students.map((student) {
              final id = student['id'] ?? '';
              return Card(
                color: const Color(0xFF111827),
                margin: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(children: [
                    Expanded(child: Text(_displayName(student),
                      style: const TextStyle(fontFamily: 'Cairo', color: Colors.white, fontWeight: FontWeight.w700))),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 92,
                      child: TextFormField(
                        key: ValueKey(_recordKey(id) + ':' + id),
                        initialValue: _gradeInputs[id] ?? '',
                        textAlign: TextAlign.center,
                        keyboardType: const TextInputType.numberWithOptions(decimal: false),
                        style: const TextStyle(fontFamily: 'Cairo', color: Colors.white, fontWeight: FontWeight.bold),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(RegExp(r'[0-9٠-٩۰-۹غمر]*')),
                        ],
                        decoration: InputDecoration(
                          hintText: '—',
                          hintStyle: const TextStyle(fontFamily: 'Cairo', color: Colors.white30),
                          suffixText: '/100',
                          suffixStyle: const TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF), fontSize: 12),
                          filled: true,
                          fillColor: const Color(0xFF070913),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        onChanged: (value) {
                          _gradeInputs[id] = value;
                          setState(() {});
                        },
                      ),
                    ),
                  ]),
                ),
              );
            }),
            const SizedBox(height: 8),
            const Text(
              'يمكن إدخال غ للغائب أو م للمجاز، أو ترك الحقل فارغاً دون تغيير الدرجة المحفوظة سابقاً.',
              style: TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF), fontSize: 12, height: 1.5),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _saving ? null : _saveGrades,
              icon: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.save_rounded),
              label: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ الدرجات محلياً'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _summary(String label, String value) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: const Color(0xFF111827),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Colors.white10),
    ),
    child: Column(children: [
      Text(value, style: const TextStyle(fontFamily: 'Cairo', color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 4),
      Text(label, textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF), fontSize: 12)),
    ]),
  );
}
