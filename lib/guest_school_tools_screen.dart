import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef GuestReportExporter = Future<void> Function({
  required String title,
  required List<Map<String, String>> records,
  required List<String> columns,
  required List<String> Function(Map<String, String>) values,
  required String prefix,
});

class GuestSchoolToolsScreen extends StatefulWidget {
  final List<Map<String, String>> students;
  final GuestReportExporter onExportExcel;
  final GuestReportExporter onExportPdf;

  const GuestSchoolToolsScreen({
    super.key,
    required this.students,
    required this.onExportExcel,
    required this.onExportPdf,
  });

  @override
  State<GuestSchoolToolsScreen> createState() => _GuestSchoolToolsScreenState();
}

class _GuestSchoolToolsScreenState extends State<GuestSchoolToolsScreen> {
  static const _attendanceKey = 'guest_demo_student_attendance_v1';
  static const _gradesKey = 'guest_demo_grades_v1';
  static const _subjects = [
    'اللغة العربية', 'اللغة الإنكليزية', 'الرياضيات', 'العلوم',
    'الاجتماعيات', 'التربية الإسلامية', 'التربية الفنية', 'التربية الرياضية',
  ];
  static const _terms = [
    'الفصل الدراسي الأول', 'الفصل الدراسي الثاني', 'الدور الثاني',
  ];

  int _tab = 0;
  DateTime _date = DateTime.now();
  String? _selectedStudentId;
  String _reportSubject = _subjects.first;
  String _reportTerm = _terms.first;
  Map<String, String> _attendance = {};
  List<Map<String, dynamic>> _grades = [];
  bool _loading = true;

  String _dateKey(DateTime date) =>
      date.year.toString().padLeft(4, '0') + '-' +
      date.month.toString().padLeft(2, '0') + '-' +
      date.day.toString().padLeft(2, '0');

  String _name(Map<String, String> student) {
    final parts = [
      student['firstName'], student['fatherName'],
      student['grandFatherName'], student['fathersGrandFatherName'],
    ].whereType<String>().map((part) => part.trim())
        .where((part) => part.isNotEmpty).toList();
    return parts.isNotEmpty ? parts.join(' ') : (student['name'] ?? '');
  }

  String get _selectedDateKey => _dateKey(_date);
  String _attendanceStorageKey(String id) => _selectedDateKey + '|' + id;

  Map<String, String>? get _selectedStudent {
    for (final student in widget.students) {
      if (student['id'] == _selectedStudentId) return student;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    if (widget.students.isNotEmpty) _selectedStudentId = widget.students.first['id'];
    _load();
  }

  @override
  void didUpdateWidget(covariant GuestSchoolToolsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.students.length != widget.students.length ||
        oldWidget.students.map((s) => s['id']).join('|') !=
            widget.students.map((s) => s['id']).join('|')) {
      if (!widget.students.any((s) => s['id'] == _selectedStudentId)) {
        _selectedStudentId = widget.students.isEmpty ? null : widget.students.first['id'];
      }
    }
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawAttendance = prefs.getString(_attendanceKey);
      final rawGrades = prefs.getString(_gradesKey);
      if (rawAttendance != null) {
        final decoded = jsonDecode(rawAttendance);
        if (decoded is Map) {
          _attendance = decoded.map((key, value) =>
              MapEntry(key.toString(), value.toString()));
        }
      }
      if (rawGrades != null) {
        final decoded = jsonDecode(rawGrades);
        if (decoded is List) {
          _grades = decoded.whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item)).toList();
        }
      }
    } catch (_) {
      _attendance = {};
      _grades = [];
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _setAttendance(String id, String status) async {
    final key = _attendanceStorageKey(id);
    final previous = _attendance[key];
    setState(() => _attendance[key] = status);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_attendanceKey, jsonEncode(_attendance));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        if (previous == null) {
          _attendance.remove(key);
        } else {
          _attendance[key] = previous;
        }
      });
      _message('تعذر حفظ سجل الحضور: ' + error.toString(), error: true);
    }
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

  Future<void> _pickDate() async {
    final value = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (value != null && mounted) setState(() => _date = value);
  }

  List<Map<String, String>> get _attendanceRows => widget.students.map((student) {
    final status = _attendance[_attendanceStorageKey(student['id'] ?? '')] ?? 'غير محدد';
    return <String, String>{
      'id': student['id'] ?? '',
      'name': _name(student),
      'stage': student['stage'] ?? '',
      'room': student['room'] ?? '',
      'status': status,
    };
  }).toList();

  List<Map<String, String>> get _gradeReportRows => widget.students.map((student) {
    final id = student['id'] ?? '';
    final record = _grades.where((item) =>
      (item['studentId'] ?? '').toString() == id &&
      (item['subject'] ?? '').toString() == _reportSubject &&
      (item['term'] ?? '').toString() == _reportTerm).toList();
    final value = record.isEmpty ? '—' : (record.last['value'] ?? '—').toString();
    return <String, String>{
      'id': id, 'name': _name(student),
      'stage': student['stage'] ?? '', 'room': student['room'] ?? '',
      'subject': _reportSubject, 'term': _reportTerm, 'grade': value,
    };
  }).toList();

  Widget _tabButton(String label, int index, IconData icon) => Expanded(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: FilledButton.tonalIcon(
        onPressed: () => setState(() => _tab = index),
        icon: Icon(icon, size: 17),
        label: Text(label, style: const TextStyle(fontFamily: 'Cairo', fontSize: 12)),
        style: FilledButton.styleFrom(
          backgroundColor: _tab == index ? const Color(0xFF1D4ED8) : const Color(0xFF1F2937),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 5),
        ),
      ),
    ),
  );

  Widget _attendanceView() {
    final rows = _attendanceRows;
    final present = rows.where((row) => row['status'] == 'حاضر').length;
    final absent = rows.where((row) => row['status'] == 'غائب').length;
    final excused = rows.where((row) => row['status'] == 'مجاز').length;
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          color: const Color(0xFF172554),
          child: ListTile(
            leading: const Icon(Icons.calendar_month, color: Colors.white),
            title: const Text('تاريخ سجل الحضور', style: TextStyle(fontFamily: 'Cairo', color: Colors.white)),
            subtitle: Text(_selectedDateKey, style: const TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF))),
            trailing: TextButton(onPressed: _pickDate, child: const Text('تغيير')),
          ),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: _count('حاضر', present, const Color(0xFF34D399))),
          const SizedBox(width: 6),
          Expanded(child: _count('غائب', absent, const Color(0xFFF87171))),
          const SizedBox(width: 6),
          Expanded(child: _count('مجاز', excused, const Color(0xFFFBBF24))),
        ]),
        const SizedBox(height: 12),
        const Text('سجل حضور الطلاب', style: TextStyle(fontFamily: 'Cairo', color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        ...rows.map((row) {
          final id = row['id']!;
          final status = row['status']!;
          return Card(
            color: const Color(0xFF111827),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(children: [
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(row['name']!, style: const TextStyle(fontFamily: 'Cairo', color: Colors.white, fontWeight: FontWeight.w700)),
                    Text(row['stage']! + ' • ' + row['room']!,
                      style: const TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF), fontSize: 12)),
                  ],
                )),
                const SizedBox(width: 8),
                DropdownButton<String>(
                  value: status,
                  dropdownColor: const Color(0xFF172033),
                  style: const TextStyle(fontFamily: 'Cairo', color: Colors.white, fontSize: 12),
                  underline: const SizedBox(),
                  items: const ['غير محدد', 'حاضر', 'غائب', 'مجاز'].map((value) =>
                    DropdownMenuItem(value: value, child: Text(value))).toList(),
                  onChanged: (value) {
                    if (value != null) _setAttendance(id, value);
                  },
                ),
              ]),
            ),
          );
        }),
        const SizedBox(height: 10),
        _exportButtons(
          title: 'سجل حضور الطلاب - ' + _selectedDateKey,
          rows: rows,
          columns: const ['تاريخ السجل', 'الرقم التعريفي', 'اسم الطالب', 'الصف', 'الشعبة', 'الحالة'],
          values: (row) => [_selectedDateKey, row['id']!, row['name']!, row['stage']!, row['room']!, row['status']!],
          prefix: 'guest_student_attendance',
        ),
      ],
    );
  }

  Widget _cardView() {
    final student = _selectedStudent;
    if (student == null) {
      return const Center(child: Text('لا توجد سجلات طلاب نشطة لعرض البطاقة.', style: TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF))));
    }
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        DropdownButtonFormField<String>(
          value: _selectedStudentId,
          isExpanded: true,
          dropdownColor: const Color(0xFF172033),
          style: const TextStyle(fontFamily: 'Cairo', color: Colors.white),
          decoration: const InputDecoration(
            labelText: 'اختر الطالب',
            labelStyle: TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF)),
            filled: true,
            fillColor: Color(0xFF111827),
            border: OutlineInputBorder(),
          ),
          items: widget.students.map((item) => DropdownMenuItem(
            value: item['id'],
            child: Text(_name(item), overflow: TextOverflow.ellipsis),
          )).toList(),
          onChanged: (value) => setState(() => _selectedStudentId = value),
        ),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF1E3A8A), Color(0xFF0F766E)],
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
            ),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white24),
          ),
          child: Column(children: [
            const Icon(Icons.school_rounded, color: Colors.white, size: 34),
            const SizedBox(height: 8),
            const Text('البطاقة المدرسية', style: TextStyle(fontFamily: 'Cairo', color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
            const Text('بيانات تجريبية', style: TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF), fontSize: 12)),
            const Divider(color: Colors.white30, height: 28),
            Text(_name(student), textAlign: TextAlign.center,
              style: const TextStyle(fontFamily: 'Cairo', color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            _cardField('الرقم التعريفي', student['id'] ?? ''),
            _cardField('الجنس', student['gender'] ?? ''),
            _cardField('الصف الدراسي', student['stage'] ?? ''),
            _cardField('الشعبة', student['room'] ?? ''),
            _cardField('اسم ولي الأمر', student['guardian'] ?? ''),
            _cardField('تاريخ الميلاد', student['birth'] ?? ''),
          ]),
        ),
        const SizedBox(height: 12),
        const Text('هذه بطاقة معاينة داخل البيئة التجريبية، ولا تمثل وثيقة رسمية أو سجلاً محفوظاً في نظام EMIS.',
          textAlign: TextAlign.center, style: TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF), fontSize: 12, height: 1.6)),
      ],
    );
  }

  Widget _reportsView() {
    final rows = _gradeReportRows;
    final numeric = rows.map((row) => double.tryParse(row['grade'] ?? '')).whereType<double>().toList();
    final average = numeric.isEmpty ? '—' :
      (numeric.reduce((a, b) => a + b) / numeric.length).toStringAsFixed(1);
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        const Text('تقرير درجات الطلاب', style: TextStyle(fontFamily: 'Cairo', color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        _selector('المادة الدراسية', _reportSubject, _subjects,
          (value) => setState(() => _reportSubject = value ?? _reportSubject)),
        const SizedBox(height: 10),
        _selector('الفصل الدراسي', _reportTerm, _terms,
          (value) => setState(() => _reportTerm = value ?? _reportTerm)),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: _count('عدد الطلاب', rows.length, const Color(0xFF60A5FA))),
          const SizedBox(width: 8),
          Expanded(child: _count('درجات مسجلة', numeric.length, const Color(0xFF34D399))),
          const SizedBox(width: 8),
          Expanded(child: _count('المعدل', average, const Color(0xFFFBBF24))),
        ]),
        const SizedBox(height: 12),
        ...rows.map((row) => Card(
          color: const Color(0xFF111827),
          child: ListTile(
            title: Text(row['name']!, style: const TextStyle(fontFamily: 'Cairo', color: Colors.white)),
            subtitle: Text(row['stage']! + ' • ' + row['room']!, style: const TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF))),
            trailing: Text(row['grade']!, style: const TextStyle(fontFamily: 'Cairo', color: Colors.white, fontWeight: FontWeight.bold, fontSize: 17)),
          ),
        )),
        const SizedBox(height: 10),
        _exportButtons(
          title: 'تقرير درجات الطلاب - ' + _reportSubject + ' - ' + _reportTerm,
          rows: rows,
          columns: const ['الرقم التعريفي', 'اسم الطالب', 'الصف', 'الشعبة', 'المادة', 'الفصل الدراسي', 'الدرجة'],
          values: (row) => [row['id']!, row['name']!, row['stage']!, row['room']!, row['subject']!, row['term']!, row['grade']!],
          prefix: 'guest_grade_report',
        ),
      ],
    );
  }

  Widget _selector(String label, String value, List<String> options, ValueChanged<String?> onChanged) =>
    DropdownButtonFormField<String>(
      value: value,
      isExpanded: true,
      dropdownColor: const Color(0xFF172033),
      style: const TextStyle(fontFamily: 'Cairo', color: Colors.white),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF)),
        filled: true,
        fillColor: const Color(0xFF111827),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
      items: options.map((item) => DropdownMenuItem(value: item, child: Text(item))).toList(),
      onChanged: onChanged,
    );

  Widget _count(String label, dynamic value, Color color) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(color: const Color(0xFF111827), borderRadius: BorderRadius.circular(12)),
    child: Column(children: [
      Text(value.toString(), style: TextStyle(fontFamily: 'Cairo', color: color, fontWeight: FontWeight.bold, fontSize: 18)),
      const SizedBox(height: 3),
      Text(label, style: const TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF), fontSize: 12)),
    ]),
  );

  Widget _cardField(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(children: [
      Expanded(child: Text(label, style: const TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF)))),
      Flexible(child: Text(value.isEmpty ? '—' : value, textAlign: TextAlign.left,
        style: const TextStyle(fontFamily: 'Cairo', color: Colors.white, fontWeight: FontWeight.w700))),
    ]),
  );

  Widget _exportButtons({
    required String title,
    required List<Map<String, String>> rows,
    required List<String> columns,
    required List<String> Function(Map<String, String>) values,
    required String prefix,
  }) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      OutlinedButton.icon(
        onPressed: () => widget.onExportExcel(
          title: title, records: rows, columns: columns, values: values, prefix: prefix),
        icon: const Icon(Icons.table_view_rounded),
        label: const Text('تصدير Excel'),
      ),
      OutlinedButton.icon(
        onPressed: () => widget.onExportPdf(
          title: title, records: rows, columns: columns, values: values, prefix: prefix),
        icon: const Icon(Icons.picture_as_pdf_rounded),
        label: const Text('تصدير PDF'),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
          child: Row(children: [
            _tabButton('الغياب', 0, Icons.event_busy_rounded),
            _tabButton('البطاقة', 1, Icons.badge_rounded),
            _tabButton('التقارير', 2, Icons.assessment_rounded),
          ]),
        ),
        Expanded(child: IndexedStack(index: _tab, children: [
          _attendanceView(), _cardView(), _reportsView(),
        ])),
      ]),
    );
  }
}
