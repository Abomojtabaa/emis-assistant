import 'emis_page_design.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'coordinator_attendance_api.dart';

class CoordinatorAttendanceScreen extends StatefulWidget {
  final String token, schoolId;
  final List<Map<String, dynamic>> stages;
  const CoordinatorAttendanceScreen({super.key, required this.token,
    required this.schoolId, required this.stages});
  @override
  State<CoordinatorAttendanceScreen> createState() => _CoordinatorAttendanceScreenState();
}
class _CoordinatorAttendanceScreenState extends State<CoordinatorAttendanceScreen> {
  late final CoordinatorAttendanceApi api;
  bool employees = false, loading = false, saving = false, onlyAbsent = false;
  bool leaveMode = false;
  bool taken = false, originalTaken = false;
  String? stage, room, error;
  int? year;
  int record = 0;
  DateTime date = DateUtils.dateOnly(DateTime.now());
  List<AttendanceRow> rooms = [], roster = [];
  final original = <int, AttendanceRow>{};
  final changes = <int, AttendanceRow>{};
  final search = TextEditingController();
  bool get busy => loading || saving;
  bool get dirty => changes.isNotEmpty || taken != originalTaken;
  bool get ready => employees || (stage != null && room != null && year != null);
  bool get locked => busy || dirty;

  Future<void> selectMode(bool leaves) async {
    if (busy || leaveMode == leaves) return;
    if (dirty && !await confirm('توجد غيابات غير محفوظة. هل تريد تجاهلها والانتقال إلى الإجازات؟')) return;
    if (!mounted || busy) return;
    final reload = dirty;
    setState(() {
      leaveMode = leaves;
      onlyAbsent = false;
      search.clear();
    });
    if (reload && ready) await load();
  }
  @override
  void initState() {
    super.initState();
    api = CoordinatorAttendanceApi(widget.token, widget.schoolId);
  }
  @override
  void dispose() {
    search.dispose();
    api.client.close();
    super.dispose();
  }
  String optionId(AttendanceRow row) =>
      '${row['value'] ?? row['id'] ?? row['stageId'] ?? row['classroomId'] ?? ''}';
  String optionName(AttendanceRow row) =>
      '${row['displayName'] ?? row['label'] ?? row['name'] ?? row['stageName'] ?? optionId(row)}';
  String name(AttendanceRow row) => '${row[employees ? 'employeeFullName' : 'name'] ?? ''}';
  int id(AttendanceRow row) => attendanceId(row[employees ? 'employeeId' : 'studentId']);
  void message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }
  void clearRoster() {
    roster = [];
    original.clear();
    changes.clear();
    taken = originalTaken = false;
    record = 0;
    error = null;
  }
  Future<void> loadRooms(String value) async {
    if (locked) return;
    setState(() {
      stage = value; room = null; rooms = []; year = null;
      clearRoster(); loading = true;
    });
    try {
      final result = await api.rooms(value);
      final active = await api.activeYear();
      if (!mounted) return;
      setState(() {
        rooms = result; year = active;
        if (rooms.length == 1) room = optionId(rooms.single);
      });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
    if (mounted && ready) await load();
  }
  Future<void> load() async {
    if (!ready || busy) return;
    setState(() { clearRoster(); loading = true; });
    try {
      final result = await api.roster(employees: employees,
          date: attendanceDate(date), stage: stage, room: room);
      if (!mounted) return;
      setState(() {
        roster = result.rows;
        roster.sort((a, b) => name(a).compareTo(name(b)));
        record = result.recordId;
        taken = originalTaken = result.taken;
        for (final row in roster) { original[id(row)] = Map.of(row); }
      });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }
  Future<void> selectDate() async {
    if (locked) return;
    final picked = await showDatePicker(context: context, initialDate: date,
      firstDate: DateTime(2020), lastDate: DateUtils.dateOnly(DateTime.now()));
    if (picked == null || !mounted || locked) return;
    setState(() { date = picked; clearRoster(); });
    if (ready) await load();
  }
  void toggle(AttendanceRow row, bool absent) {
    if (busy || attendanceBool(row['hasLeave'])) return;
    setState(() {
      row['isAbsent'] = absent;
      final previous = original[id(row)]!;
      if (attendanceBool(previous['isAbsent']) == absent) {
        row['absenceType'] = previous['absenceType'];
        changes.remove(id(row));
      } else {
        row['absenceType'] = absent ? (employees ? 2 : 'غائب بدون عذر') : null;
        changes[id(row)] = row;
      }
    });
  }
  Future<bool> confirm(String text) async =>
      await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('تأكيد العملية'), content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تأكيد')),
        ],
      )) == true;
  Future<void> save() async {
    if (busy || !ready || roster.isEmpty || !dirty || (employees && !taken)) return;
    final day = attendanceDate(date);
    if (!await confirm('حفظ غيابات يوم $day في EMIS؟') || !mounted || busy) return;
    setState(() { saving = true; error = null; });
    var saved = false;
    try {
      if (employees) {
        await api.saveEmployees(employeeAttendancePayload(schoolId: api.schoolId,
          date: day, attendanceTaken: taken, changed: changes.values.toList()));
      } else {
        await api.saveStudents(studentAttendancePayload(schoolId: api.schoolId,
          stageId: attendanceId(stage), classroomId: attendanceId(room),
          academicYearId: year!, date: day, recordId: record,
          absenceTaken: taken, rows: roster));
      }
      saved = true;
      message('تم إرسال الحفظ إلى EMIS. يجري تحديث السجل.');
    } catch (e) {
      if (mounted) setState(() => error = '$e — تحقق من السجل قبل إعادة المحاولة.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
    if (mounted && saved) await load();
  }
  Future<void> grantLeave(AttendanceRow row) async {
    if (locked) return;
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _LeaveForm(
        api: api, employee: employees, person: id(row),
        personName: name(row), initialDate: leaveMode ? DateTime.now() : date,
      ),
    );
    if (!mounted || changed != true) return;
    message('تم إرسال الإجازة إلى EMIS');
    await load();
  }

  Future<void> openLeaves(AttendanceRow row) async {
    if (locked) return;
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) =>
      _LeaveScreen(api: api, employee: employees, person: id(row), name: name(row))));
    if (mounted) await load();
  }
  Widget selector(String label, String? value, List<AttendanceRow> options,
      void Function(String) onChanged) {
    final items = <String, String>{};
    for (final row in options) {
      if (optionId(row).isNotEmpty) items[optionId(row)] = optionName(row);
    }
    return DropdownButtonFormField<String>(
      isExpanded: true, value: items.containsKey(value) ? value : null,
      decoration: InputDecoration(labelText: label),
      items: items.entries.map((entry) => DropdownMenuItem(
        value: entry.key, child: Text(entry.value, overflow: TextOverflow.ellipsis))).toList(),
      onChanged: locked || items.isEmpty ? null : (v) { if (v != null) onChanged(v); },
    );
  }
  String status(AttendanceRow row) {
    if (attendanceBool(row['hasLeave'])) return 'لديه إجازة';
    if (!attendanceBool(row['isAbsent'])) return 'حاضر';
    if (employees) return '${row['absenceType']}' == '1' ? 'غائب بعذر' : 'غائب بدون عذر';
    return '${row['absenceType'] ?? 'غائب بدون عذر'}';
  }
  @override
  Widget build(BuildContext context) {
    final visible = roster.where((row) =>
      (leaveMode || !onlyAbsent || attendanceBool(row['isAbsent'])) &&
      name(row).contains(search.text.trim())).toList();
    return Directionality(textDirection: TextDirection.rtl, child: EmisPageScaffold(
      appBar: EmisPageAppBar(icon: Icons.fact_check_rounded, title: const Text('تسجيل الغيابات والإجازات'),
        actions: [IconButton(tooltip: 'تحديث', icon: const Icon(Icons.refresh),
          onPressed: locked ? null : () {
            if (!employees && stage != null && year == null) { loadRooms(stage!); }
            else if (ready) { load(); }
          })]),
      body: ListView(padding: const EdgeInsets.all(14), children: [
        EmisSection(title: 'نوع العملية والفئة', icon: Icons.fact_check_rounded, children: [
        Row(children: [
          Expanded(child: ChoiceChip(
            avatar: const Icon(Icons.fact_check_outlined),
            label: const Text('تسجيل الغياب'), selected: !leaveMode,
            onSelected: busy ? null : (_) => selectMode(false),
          )),
          const SizedBox(width: 8),
          Expanded(child: ChoiceChip(
            avatar: const Icon(Icons.event_available),
            label: const Text('الإجازات'), selected: leaveMode,
            onSelected: busy ? null : (_) => selectMode(true),
          )),
        ]),
        if (leaveMode)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Text('اختر الطالب أو المعلم ثم اضغط منح إجازة لتحديد المدة والسبب وإرفاق الوثيقة، دون تسجيل غياب أولاً.'),
          ),
        Wrap(spacing: 8, children: [
          ChoiceChip(label: const Text('الطلاب'), selected: !employees,
            onSelected: locked ? null : (v) {
              if (!employees) return;
              setState(() { employees = false; clearRoster(); });
              if (ready) load();
            }),
          ChoiceChip(label: const Text('المعلمون والموظفون'), selected: employees,
            onSelected: locked ? null : (v) {
              if (employees) return;
              setState(() { employees = true; clearRoster(); });
              load();
            }),
        ]),
        if (!leaveMode)
          TextButton.icon(onPressed: locked ? null : selectDate,
            icon: const Icon(Icons.calendar_month), label: Text(attendanceDate(date))),
        if (!employees) ...[
          selector('الصف', stage, widget.stages, loadRooms),
          selector('الشعبة', room, rooms, (v) {
            setState(() { room = v; clearRoster(); }); load();
          }),
        ],
        ]),
        if (busy) const LinearProgressIndicator(),
        if (error != null) Padding(padding: const EdgeInsets.all(8),
          child: Text(error!, style: TextStyle(fontFamily: 'Cairo', color: Theme.of(context).colorScheme.error))),
        if (roster.isNotEmpty) EmisSection(title: 'قائمة السجلات', icon: Icons.groups_rounded, children: [
          if (!leaveMode)
            CheckboxListTile(dense: true, contentPadding: EdgeInsets.zero,
            title: Text(employees ? 'تم جمع الحضور (مطلوب للحفظ)' : 'تم تسجيل الغيابات'),
            value: taken, onChanged: busy ? null : (v) => setState(() => taken = v ?? false)),
          Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('العدد: ${roster.length} — الغائبون: ${roster.where((r) => attendanceBool(r['isAbsent'])).length}'),
            if (!leaveMode)
              FilterChip(label: const Text('الغائبون فقط'), selected: onlyAbsent,
              onSelected: (v) => setState(() => onlyAbsent = v)),
          ]),
          TextField(controller: search, onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'بحث بالاسم')),
        ]),
        if (visible.isEmpty && !busy) Padding(padding: const EdgeInsets.all(24),
          child: Center(child: Text(ready ? 'لا توجد نتائج' : 'اختر الصف والشعبة أو المعلمين والموظفين'))),
        for (final row in visible) Card(child: Column(children: [
          ListTile(
          leading: leaveMode ? const Icon(Icons.person_outline) : Checkbox(value: attendanceBool(row['isAbsent']),
            onChanged: busy || attendanceBool(row['hasLeave']) ? null : (v) => toggle(row, v ?? false)),
          title: Text(name(row)),
          subtitle: Text('${employees ? (attendanceBool(row['isTeacher']) ? 'معلم — ' : 'موظف — ') : ''}${status(row)}'),
          ),
          Padding(padding: const EdgeInsets.fromLTRB(10, 0, 10, 8), child: Wrap(
            spacing: 8, runSpacing: 4, alignment: WrapAlignment.center, children: [
              FilledButton.tonalIcon(icon: const Icon(Icons.event_available),
                label: const Text('منح إجازة'), onPressed: locked ? null : () => grantLeave(row)),
              OutlinedButton.icon(icon: const Icon(Icons.history),
                label: const Text('سجل الإجازات'), onPressed: locked ? null : () => openLeaves(row)),
            ],
          )),
        ])),
      ]),
      bottomNavigationBar: leaveMode ? null : SafeArea(child: Padding(padding: const EdgeInsets.all(12),
        child: Row(children: [
          Expanded(child: FilledButton.icon(icon: const Icon(Icons.save), label: const Text('حفظ'),
            onPressed: busy || !dirty || roster.isEmpty || (employees && !taken) ? null : save)),
          if (dirty) ...[
            const SizedBox(width: 8),
            OutlinedButton(onPressed: busy ? null : () async {
              if (await confirm('إلغاء التعديلات غير المحفوظة؟') && mounted) await load();
            }, child: const Text('تجاهل التعديلات')),
          ],
        ]),
      )),
    ));
  }
}
class _LeaveScreen extends StatefulWidget {
  final CoordinatorAttendanceApi api;
  final bool employee;
  final int person;
  final String name;
  const _LeaveScreen({required this.api, required this.employee,
    required this.person, required this.name});
  @override
  State<_LeaveScreen> createState() => _LeaveScreenState();
}
class _LeaveScreenState extends State<_LeaveScreen> {
  List<AttendanceRow> rows = [];
  bool busy = false;
  String? error;
  @override
  void initState() { super.initState(); load(); }
  Future<void> load() async {
    setState(() { busy = true; error = null; });
    try {
      final result = await widget.api.leaves(widget.employee, widget.person);
      if (mounted) setState(() => rows = result);
    } catch (e) {
      if (mounted) setState(() { error = '$e'; rows = []; });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
  Future<void> edit([AttendanceRow? existing]) async {
    final changed = await showDialog<bool>(context: context, barrierDismissible: false,
      builder: (_) => _LeaveForm(api: widget.api, employee: widget.employee,
        person: widget.person, personName: widget.name, existing: existing));
    if (mounted && changed == true) await load();
  }
  Future<void> remove(AttendanceRow row) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('حذف الإجازة'), content: const Text('هل تريد حذف هذه الإجازة من EMIS؟'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
      ],
    ));
    if (ok != true || !mounted || busy) return;
    setState(() { busy = true; error = null; });
    try {
      await widget.api.removeLeave(widget.employee, attendanceId(row['id']));
      if (mounted) await load();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
  @override
  Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl,
    child: EmisPageScaffold(
      appBar: EmisPageAppBar(icon: Icons.fact_check_rounded, title: Text('إجازات ${widget.name}'), actions: [
        IconButton(onPressed: busy ? null : load, icon: const Icon(Icons.refresh)),
      ]),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        FilledButton.icon(onPressed: busy || error != null ? null : () => edit(),
          icon: const Icon(Icons.add), label: const Text('منح إجازة جديدة')),
        if (busy) const LinearProgressIndicator(),
        if (error != null) Text(error!),
        if (rows.isEmpty && !busy) const Text('لا توجد إجازات'),
        for (final row in rows) Card(child: ListTile(
          title: Text('${row['from']} — ${row['to']}'),
          subtitle: Text('${row['reason'] ?? ''}${row['attachmentURL'] == null || row['attachmentURL'] == '' ? '' : '\nيوجد مرفق'}'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(tooltip: 'تعديل', onPressed: busy || error != null ? null : () => edit(row), icon: const Icon(Icons.edit)),
            IconButton(tooltip: 'حذف', onPressed: busy || error != null ? null : () => remove(row), icon: const Icon(Icons.delete_outline)),
          ]),
        )),
      ]),
    ));
}
class _LeaveForm extends StatefulWidget {
  final CoordinatorAttendanceApi api;
  final bool employee;
  final int person;
  final AttendanceRow? existing;
  final String personName;
  final DateTime? initialDate;
  const _LeaveForm({required this.api, required this.employee,
    required this.person, required this.personName, this.existing, this.initialDate});
  @override
  State<_LeaveForm> createState() => _LeaveFormState();
}
class _LeaveFormState extends State<_LeaveForm> {
  late DateTime from, to;
  late final TextEditingController reason;
  PlatformFile? file;
  bool busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    final today = DateUtils.dateOnly(widget.initialDate ?? DateTime.now());
    from = DateTime.tryParse('${widget.existing?['from']}') ?? today;
    to = DateTime.tryParse('${widget.existing?['to']}') ?? from;
    reason = TextEditingController(text: '${widget.existing?['reason'] ?? ''}');
  }
  @override
  void dispose() { reason.dispose(); super.dispose(); }
  Future<void> pickDate(bool start) async {
    final value = await showDatePicker(context: context, initialDate: start ? from : to,
      firstDate: DateTime(1900), lastDate: DateTime(2100));
    if (value != null && mounted) setState(() {
      if (start) {
        from = value;
        if (to.isBefore(from)) to = from;
      } else { to = value; }
    });
  }
  Future<void> pickFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'], withData: true);
      if (!mounted || result == null) return;
      if (result.files.single.size > 5242880) {
        setState(() => error = 'الحد الأقصى للمرفق 5 MB'); return;
      }
      setState(() { file = result.files.single; error = null; });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }
  Future<void> save() async {
    if (busy) return;
    if (attendanceDate(from).compareTo(attendanceDate(to)) > 0) {
      setState(() => error = 'تاريخ النهاية قبل البداية'); return;
    }
    setState(() { busy = true; error = null; });
    try {
      await widget.api.saveLeave(employee: widget.employee, person: widget.person,
        from: attendanceDate(from), to: attendanceDate(to), reason: reason.text.trim(),
        existing: widget.existing, attachment: file);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { error = '$e'; busy = false; });
    }
  }
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.existing == null ? 'منح إجازة' : 'تعديل الإجازة'),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(widget.personName, style: Theme.of(context).textTheme.titleMedium),
      ListTile(title: const Text('تاريخ بداية الإجازة'), subtitle: Text(attendanceDate(from)),
        onTap: busy ? null : () => pickDate(true)),
      ListTile(title: const Text('تاريخ نهاية الإجازة'), subtitle: Text(attendanceDate(to)),
        onTap: busy ? null : () => pickDate(false)),
      if (!to.isBefore(from)) Text('عدد الأيام: ${DateTime.utc(to.year, to.month, to.day).difference(DateTime.utc(from.year, from.month, from.day)).inDays + 1}'),
      TextField(controller: reason, enabled: !busy, maxLines: 3,
        decoration: const InputDecoration(labelText: 'سبب الإجازة')),
      TextButton.icon(onPressed: busy ? null : pickFile, icon: const Icon(Icons.attach_file),
        label: Text(file?.name ?? 'إرفاق وثيقة الإجازة')),
      const Text('PDF أو JPG أو PNG — الحد الأقصى 5 ميغابايت'),
      if (file != null) TextButton(onPressed: busy ? null : () => setState(() => file = null), child: const Text('إزالة المرفق المحدد')),
      if (widget.existing?['attachmentURL'] != null && file == null)
        const Text('يوجد مرفق سابق'),
      if (busy) const LinearProgressIndicator(),
      if (error != null) Text(error!),
    ])),
    actions: [
      TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: const Text('إلغاء')),
      FilledButton(onPressed: busy ? null : save, child: const Text('حفظ الإجازة')),
    ],
  );
}
