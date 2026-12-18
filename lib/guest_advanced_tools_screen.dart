import 'emis_page_design.dart';
import 'package:flutter/material.dart';
import 'app_core.dart';
import 'emis_student_scan.dart';

typedef GuestAdvancedSave = Future<void> Function();
typedef GuestAdvancedExport = Future<void> Function({required String title, required List<Map<String, String>> records, required List<String> columns, required List<String> Function(Map<String, String>) values, required String prefix});

class GuestAdvancedToolsScreen extends StatefulWidget {
  final List<Map<String, String>> students;
  final GuestAdvancedSave onSave;
  final GuestAdvancedExport onExportExcel;
  const GuestAdvancedToolsScreen({super.key, required this.students, required this.onSave, required this.onExportExcel});

  @override
  State<GuestAdvancedToolsScreen> createState() => _GuestAdvancedToolsScreenState();
}

class _GuestAdvancedToolsScreenState extends State<GuestAdvancedToolsScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 5, vsync: this);
  final Set<String> _selected = {};
  final Set<String> _issues = {};
  bool _checkId = true, _checkPhone = true, _checkAddress = true, _matchAll = false;
  bool _checkSurname = false;
  bool _geoScanned = false;
  String _geoStage = '', _geoRoom = '';
  List<String> get _geoRooms => widget.students.where((s) => s['stage'] == _geoStage)
      .map((s) => s['room'] ?? '').where((r) => r.isNotEmpty).toSet().toList()..sort();
  String get _geoScopeLabel => _geoStage.isEmpty ? 'جميع الصفوف والشعب' : '$_geoStage — ${_geoRoom.isEmpty ? 'جميع الشعب' : _geoRoom}';
  final Set<String> _geoSelected = {};
  final TextEditingController _auditSearch = TextEditingController();
  String? _auditStage, _auditRoom;
  String _stage = '', _room = 'الشعبة أ', _targetStage = '', _targetRoom = '';
  bool _busy = false;
  List<String> get _roomsForStage => widget.students.where((s) => (s['stage'] ?? '') == _stage).map((s) => (s['room'] ?? '').trim()).where((v) => v.isNotEmpty).toSet().toList()..sort();
  List<String> get _targetRooms => widget.students.where((s) => (s['stage'] ?? '') == _targetStage).map((s) => (s['room'] ?? '').trim()).where((v) => v.isNotEmpty).toSet().toList()..sort();

  String _name(Map<String, String> s) => [
    s['firstName'], s['fatherName'], s['grandFatherName'], s['fathersGrandFatherName']
  ].whereType<String>().map((v) => v.trim()).where((v) => v.isNotEmpty).join(' ').isNotEmpty
      ? [s['firstName'], s['fatherName'], s['grandFatherName'], s['fathersGrandFatherName']].whereType<String>().map((v) => v.trim()).where((v) => v.isNotEmpty).join(' ')
      : (s['name'] ?? 'طالب');

  List<String> get _stages => widget.students.map((s) => s['stage'] ?? '').where((s) => s.isNotEmpty).toSet().toList()..sort();
  List<String> get _auditRooms => widget.students.where((s) => _auditStage == null || s['stage'] == _auditStage).map((s) => s['room'] ?? '').where((s) => s.isNotEmpty).toSet().toList()..sort();

  @override
  void initState() {
    super.initState();
    if (_stages.isNotEmpty) { _stage = _stages.first; _targetStage = _stages.last; }
    if (_roomsForStage.isNotEmpty) _room = _roomsForStage.first;
    if (_targetRooms.isNotEmpty) _targetRoom = _targetRooms.first;
  }

  @override
  void dispose() { _auditSearch.dispose(); _tabs.dispose(); super.dispose(); }

  void _message(String value, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value), backgroundColor: error ? Colors.red.shade800 : Colors.green.shade800));
  }

  bool _missing(Map<String, String> s, String key) {
    final value = (s[key] ?? '').trim();
    if (value.isEmpty) return true;
    if (key == 'nationalId') return value.length != 12 || !RegExp(r'^\d{12}$').hasMatch(value);
    if (key == 'phone') return !RegExp(r'^07\d{9}$').hasMatch(value);
    return false;
  }

  List<Map<String, String>> get _auditResults {
    final query = _auditSearch.text.trim().toLowerCase();
    final active = widget.students.where((s) {
      if (_auditStage != null && s['stage'] != _auditStage) return false;
      if (_auditRoom != null && s['room'] != _auditRoom) return false;
      if (query.isNotEmpty && !(_name(s).toLowerCase().contains(query) ||
          (s['id'] ?? '').toLowerCase().contains(query))) return false;
      return true;
    });
    return active.where((s) {
      final tests = <bool>[
        if (_checkId) _missing(s, 'nationalId'),
        if (_checkPhone) _missing(s, 'phone'),
        if (_checkAddress) (s['address'] ?? '').trim().isEmpty,
        if (_checkSurname) missingStudentSurname(s['surName']),
      ];
      if (tests.isEmpty) return false;
      return _matchAll ? tests.every((v) => v) : tests.any((v) => v);
    }).toList();
  }

  Future<void> _editAuditRecord(Map<String, String> student) async {
    final fields = <String, String>{'nationalId':'رقم الهوية (12 رقماً)','phone':'رقم الهاتف','address':'العنوان','surName':'اللقب'};
    final controllers = {for (final e in fields.entries) e.key: TextEditingController(text: student[e.key] ?? '')};
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text('تعديل بيانات ${_name(student)}'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: fields.entries.map((e) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(controller: controllers[e.key], decoration: InputDecoration(labelText: e.value, border: const OutlineInputBorder())),
      )).toList())),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ'))],
    ));
    if (accepted == true) {
      for (final e in controllers.entries) { student[e.key] = e.value.text.trim(); e.value.dispose(); }
      await widget.onSave();
      if (mounted) setState(() {});
      _message('تم تحديث بيانات الطالب محلياً.');
    } else { for (final c in controllers.values) { c.dispose(); } }
  }

  Future<void> _scan() async {
    if (!_checkId && !_checkPhone && !_checkAddress && !_checkSurname) { _message('اختر شرطاً واحداً على الأقل.', error: true); return; }
    setState(() => _busy = true);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    if (!mounted) return;
    setState(() { _issues
      ..clear()
      ..addAll(_auditResults.map((s) => s['id'] ?? ''));
      _busy = false;
    });
    _message('اكتمل الفحص المحلي: ${_auditResults.length} سجل يحتاج إلى مراجعة.');
  }

  Future<void> _applyDistribution() async {
    final targets = widget.students.where((s) => _selected.contains(s['id']) && (s['stage'] ?? '') == _stage).toList();
    if (targets.isEmpty) { _message('حدد طلاباً من الصف المختار أولاً.', error: true); return; }
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('تأكيد توزيع الطلاب'),
      content: Text('سيتم نقل ${targets.length} طالب إلى $_room داخل $_stage. هذه العملية محلية في البيئة التجريبية فقط.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تنفيذ'))],
    ));
    if (ok != true) return;
    for (final s in targets) { s['room'] = _room; }
    await widget.onSave();
    if (mounted) setState(_selected.clear);
    _message('تم توزيع ${targets.length} طالب محلياً.');
  }

  Future<void> _applyStageTransfer() async {
    if (_targetStage.isEmpty || _targetStage == _stage) { _message('اختر مرحلة مختلفة عن المرحلة الحالية.', error: true); return; }
    final targets = widget.students.where((s) => _selected.contains(s['id']) && (s['stage'] ?? '') == _stage).toList();
    if (targets.isEmpty) { _message('حدد الطلاب المراد ترحيلهم.', error: true); return; }
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('تأكيد الترحيل بين المراحل'),
      content: Text('سيتم ترحيل ${targets.length} طالب من $_stage إلى $_targetStage محلياً.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('ترحيل'))],
    ));
    if (ok != true) return;
    final destinationRooms = _targetRooms;
    final destinationRoom = destinationRooms.contains(_targetRoom) ? _targetRoom : (destinationRooms.isNotEmpty ? destinationRooms.first : 'الشعبة أ');
    for (final s in targets) { s['stage'] = _targetStage; s['room'] = destinationRoom; }
    await widget.onSave();
    if (mounted) setState(_selected.clear);
    _message('تم ترحيل ${targets.length} طالب في البيانات التجريبية.');
  }

  Future<void> _removeAaPrefix() async {
    final targets = widget.students.where((s) => (s['nationalId'] ?? '').toUpperCase().startsWith('AA')).toList();
    if (targets.isEmpty) { _message('لا توجد أرقام هوية تبدأ بالبادئة AA.'); return; }
    final invalid = targets.where((s) => (s['nationalId'] ?? '').substring(2).replaceFirst(RegExp(r'^0+'), '').length != 12 ||
      !RegExp(r'^\d{12}$').hasMatch((s['nationalId'] ?? '').substring(2).replaceFirst(RegExp(r'^0+'), ''))).toList();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('معالجة بادئة AA'),
      content: Text('عُثر على ${targets.length} سجل. يمكن معالجة الأرقام الصحيحة فقط، وسيبقى ${invalid.length} سجل للمراجعة. التعديل محلي ولا يرسل أي بيانات.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('معالجة'))],
    ));
    if (ok != true) return;
    for (final s in targets.where((s) => !invalid.contains(s))) {
      s['nationalId'] = (s['nationalId'] ?? '').substring(2).replaceFirst(RegExp(r'^0+'), '');
    }
    await widget.onSave();
    if (mounted) setState(() {});
    _message('تمت معالجة ${targets.length - invalid.length} رقم هوية، وتُركت ${invalid.length} للمراجعة.');
  }

  Widget _selector(String label, String value, List<String> values, ValueChanged<String?> changed) => DropdownButtonFormField<String>(
    value: values.contains(value) ? value : null, isExpanded: true,
    decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
    items: values.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: changed,
  );

  Widget _peopleForStage() {
    final rows = widget.students.where((s) => (s['stage'] ?? '') == _stage).toList();
    return Column(children: [
      Row(children: [Expanded(child: Text('طلاب $_stage')), TextButton(onPressed: () => setState(() {
        final ids = rows.map((s) => s['id'] ?? '').toSet();
        if (ids.every(_selected.contains)) { _selected.removeAll(ids); } else { _selected.addAll(ids); }
      }), child: const Text('تحديد / إلغاء الكل'))]),
      ...rows.map((s) => CheckboxListTile(
        dense: true, value: _selected.contains(s['id']), title: Text(_name(s)),
        subtitle: Text('${s['room'] ?? ''} • ${s['id'] ?? ''}'),
        onChanged: (v) => setState(() { if (v == true) { _selected.add(s['id'] ?? ''); } else { _selected.remove(s['id']); } }),
      )),
    ]);
  }

  Widget _auditTab() => ListView(padding: const EdgeInsets.all(14), children: [
    const EmisSection(title: 'مدقق بيانات الطلاب', subtitle: 'يفحص السجلات المحلية بحثاً عن أرقام هوية أو هواتف أو عناوين ناقصة أو غير مطابقة.', icon: Icons.manage_search, children: []),
    TextField(controller: _auditSearch, onChanged: (_) => setState(() {}), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'بحث بالاسم أو الرقم التعريفي')),
    const SizedBox(height: 8),
    _selector('تصفية حسب الصف', _auditStage ?? '', ['', ..._stages], (v) => setState(() { _auditStage = (v == null || v.isEmpty) ? null : v; _auditRoom = null; })),
    const SizedBox(height: 8),
    _selector('تصفية حسب الشعبة', _auditRoom ?? '', ['', ..._auditRooms], (v) => setState(() => _auditRoom = (v == null || v.isEmpty) ? null : v)),
    CheckboxListTile(value: _checkId, onChanged: (v) => setState(() => _checkId = v ?? false), title: const Text('فحص رقم الهوية الوطنية (12 رقماً)')),
    CheckboxListTile(value: _checkPhone, onChanged: (v) => setState(() => _checkPhone = v ?? false), title: const Text('فحص رقم الهاتف (07XXXXXXXXX)')),
    CheckboxListTile(value: _checkAddress, onChanged: (v) => setState(() => _checkAddress = v ?? false), title: const Text('فحص العنوان')),
    CheckboxListTile(value: _checkSurname, onChanged: (v) => setState(() => _checkSurname = v ?? false), title: const Text('فحص اللقب غير الموجود')),
    SwitchListTile(value: _matchAll, onChanged: (v) => setState(() => _matchAll = v), title: const Text('اشتراط تحقق جميع الشروط بدلاً من أي شرط')),
    FilledButton.icon(onPressed: _busy ? null : _scan, icon: const Icon(Icons.manage_search), label: Text(_busy ? 'جارٍ الفحص...' : 'فحص السجلات')),
    const SizedBox(height: 8),
    Text('السجلات المطابقة: ${_auditResults.length}'),
    OutlinedButton.icon(
      onPressed: _auditResults.isEmpty ? null : () => widget.onExportExcel(
        title: 'تقرير تدقيق بيانات الطلاب',
        records: _auditResults.map((s) => <String, String>{
          'id': s['id'] ?? '', 'name': _name(s), 'stage': s['stage'] ?? '',
          'room': s['room'] ?? '', 'nationalId': s['nationalId'] ?? '',
          'phone': s['phone'] ?? '', 'address': s['address'] ?? '',
        }).toList(),
        columns: const ['الرقم التعريفي', 'اسم الطالب', 'الصف', 'الشعبة', 'رقم الهوية', 'الهاتف', 'العنوان'],
        values: (s) => [s['id']!, s['name']!, s['stage']!, s['room']!, s['nationalId']!, s['phone']!, s['address']!],
        prefix: 'guest_student_audit',
      ),
      icon: const Icon(Icons.table_view), label: const Text('تصدير نتائج التدقيق Excel'),
    ),
    ..._auditResults.map((s) => Card(child: ListTile(
      title: Text(_name(s)), subtitle: Text('هوية: ${s['nationalId'] ?? 'غير متوفرة'} • هاتف: ${s['phone'] ?? 'غير متوفر'}'),
      trailing: IconButton(onPressed: () => _editAuditRecord(s), icon: const Icon(Icons.edit)),
    ))),
  ]);

  Widget _distributionTab() => ListView(padding: const EdgeInsets.all(14), children: [
    const EmisSection(title: 'توزيع الطلاب على الشعب', icon: Icons.groups_outlined, children: []),
    _selector('الصف الدراسي', _stage, _stages, (v) => setState(() { _stage = v ?? ''; _selected.clear(); if (_roomsForStage.isNotEmpty) _room = _roomsForStage.first; })),
    _peopleForStage(),
    _selector('الشعبة المستهدفة', _room, _roomsForStage.isEmpty ? ['الشعبة أ', 'الشعبة ب', 'الشعبة ج', 'الشعبة د'] : _roomsForStage, (v) => setState(() => _room = v ?? _room)),
    FilledButton.icon(onPressed: _applyDistribution, icon: const Icon(Icons.groups), label: const Text('تنفيذ التوزيع محلياً')),
  ]);

  Widget _stageTab() => ListView(padding: const EdgeInsets.all(14), children: [
    const EmisSection(title: 'النقل بين المراحل الدراسية', icon: Icons.swap_horiz, children: []),
    _selector('المرحلة الحالية', _stage, _stages, (v) => setState(() { _stage = v ?? ''; _selected.clear(); })),
    _peopleForStage(),
    _selector('المرحلة المستهدفة', _targetStage, _stages, (v) => setState(() { _targetStage = v ?? ''; _targetRoom = _targetRooms.isNotEmpty ? _targetRooms.first : ''; })),
    _selector('الشعبة المستهدفة', _targetRoom, _targetRooms.isEmpty ? ['الشعبة أ', 'الشعبة ب', 'الشعبة ج', 'الشعبة د'] : _targetRooms, (v) => setState(() => _targetRoom = v ?? _targetRoom)),
    FilledButton.icon(onPressed: _applyStageTransfer, icon: const Icon(Icons.swap_horiz), label: const Text('ترحيل الطلاب محلياً')),
  ]);

  Widget _aaTab() {
    final rows = widget.students.where((s) => (s['nationalId'] ?? '').toUpperCase().startsWith('AA')).toList();
    return ListView(padding: const EdgeInsets.all(14), children: [
      const EmisSection(title: 'معالجة بادئة AA في أرقام الهوية', subtitle: 'تعرض الأرقام التي تبدأ بالبادئة AA، وتزيل البادئة والأصفار اللاحقة لها فقط عندما ينتج رقم من 12 خانة.', icon: Icons.auto_fix_high, children: []),
      Card(child: ListTile(title: const Text('السجلات التي تحتاج معالجة'), trailing: Text(rows.length.toString()))),
      ...rows.map((s) => ListTile(title: Text(_name(s)), subtitle: Text('${s['nationalId']} → ${(s['nationalId'] ?? '').replaceFirst(RegExp(r'^AA', caseSensitive: false), '')}'))),
      FilledButton.icon(onPressed: _removeAaPrefix, icon: const Icon(Icons.auto_fix_high), label: const Text('معالجة الأرقام الصحيحة محلياً')),
    ]);
  }

  List<String> get _geoDefaults => [AppCore.defaultCountry, AppCore.defaultGovernorate,
    AppCore.defaultDistrict, AppCore.defaultTown];
  static const _geoKeys = ['addressCountry', 'addressGovernorate', 'addressDistrict', 'addressTown'];
  String _guestLocation(Map<String, String> s) =>
      _geoKeys.map((key) => s[key] ?? '').where((v) => v.isNotEmpty).join(' / ');
  List<Map<String, String>> get _geoRows => !_geoScanned ? [] : widget.students.where((s) {
    if (_geoStage.isNotEmpty && s['stage'] != _geoStage) return false;
    if (_geoRoom.isNotEmpty && s['room'] != _geoRoom) return false;
    final defaults = _geoDefaults;
    for (var i = 0; i < _geoKeys.length; i++) {
      if ((s[_geoKeys[i]] ?? '').trim() != defaults[i].trim()) return true;
    }
    return false;
  }).toList();
  Future<void> _guestGeoScan() async {
    await AppCore.ensureLoaded();
    if (!mounted) return;
    if (_geoDefaults.take(3).any((v) => v.trim().isEmpty)) {
      _message('حدد الدولة والمحافظة والقضاء في الإعدادات أولاً.', error: true);
      return;
    }
    setState(() { _geoScanned = true; _geoSelected.clear(); });
  }
  Future<void> _guestGeoSave() async {
    final rows = _geoRows.where((s) => _geoSelected.contains(s['id'])).toList();
    if (rows.isEmpty) return;
    final yes = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('تأكيد تعديل الموقع محلياً'),
      content: Text('تطبيق الموقع الافتراضي على ${rows.length} سجل تجريبي ضمن $_geoScopeLabel؟'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ'))],
    ));
    if (yes != true || !mounted) return;
    for (final row in rows) {
      for (var i = 0; i < _geoKeys.length; i++) { row[_geoKeys[i]] = _geoDefaults[i]; }
    }
    await widget.onSave();
    if (mounted) setState(() => _geoSelected.clear());
  }
  Widget _geoTab() => ListView(padding: const EdgeInsets.all(14), children: [
    const EmisSection(title: 'التعديل السريع للعنوان', subtitle: 'فحص المواقع الجغرافية للسجلات التجريبية محلياً، دون الاتصال بنظام EMIS.', icon: Icons.location_on_outlined, children: []),
    EmisSection(title: 'نطاق الفحص والتعديل', subtitle: 'اختر الصف والشعبة',
      icon: Icons.groups_rounded, children: [
      DropdownButtonFormField<String>(
        key: ValueKey('guest-geo-stage-$_geoStage'), value: _geoStage,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'الصف الدراسي', prefixIcon: Icon(Icons.school_outlined)),
        items: [const DropdownMenuItem(value: '', child: Text('جميع الصفوف')),
          for (final stage in _stages) DropdownMenuItem(value: stage, child: Text(stage, overflow: TextOverflow.ellipsis))],
        onChanged: (v) => setState(() {
          _geoStage = v ?? ''; _geoRoom = ''; _geoScanned = false; _geoSelected.clear();
        }),
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        key: ValueKey('guest-geo-room-$_geoStage-$_geoRoom'), value: _geoRoom,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'الشعبة', prefixIcon: Icon(Icons.meeting_room_outlined)),
        items: [const DropdownMenuItem(value: '', child: Text('جميع الشعب')),
          for (final room in _geoRooms) DropdownMenuItem(value: room, child: Text(room, overflow: TextOverflow.ellipsis))],
        onChanged: _geoStage.isEmpty || _geoRooms.isEmpty ? null : (v) => setState(() {
          _geoRoom = v ?? ''; _geoScanned = false; _geoSelected.clear();
        }),
      ),
      const SizedBox(height: 12),
      Text(_geoScopeLabel, style: Theme.of(context).textTheme.titleSmall),
    ]),
    FilledButton.icon(onPressed: _guestGeoScan, icon: const Icon(Icons.manage_search),
      label: Text(_geoStage.isEmpty ? 'فحص جميع الطلاب' : _geoRoom.isEmpty ? 'فحص طلاب الصف المحدد' : 'فحص طلاب الشعبة المحددة')),
    if (_geoScanned) ...[
      Text('الموقع الافتراضي: ${_geoDefaults.where((v) => v.isNotEmpty).join(' / ')}'),
      Text('السجلات المختلفة: ${_geoRows.length}'),
      if (_geoRows.isNotEmpty) CheckboxListTile(
        value: _geoSelected.length == _geoRows.length,
        onChanged: (v) => setState(() { _geoSelected.clear(); if (v == true) _geoSelected.addAll(_geoRows.map((s) => s['id'] ?? '')); }),
        title: const Text('تحديد الجميع'),
      ),
      ..._geoRows.map((s) => CheckboxListTile(
        value: _geoSelected.contains(s['id']),
        onChanged: (v) => setState(() { final id = s['id'] ?? ''; if (v == true) { _geoSelected.add(id); } else { _geoSelected.remove(id); } }),
        title: Text(_name(s)),
        subtitle: Text('الموقع الحالي: ${_guestLocation(s).isEmpty ? 'غير محدد' : _guestLocation(s)}'),
      )),
      FilledButton.icon(onPressed: _geoSelected.isEmpty ? null : _guestGeoSave,
        icon: const Icon(Icons.save), label: const Text('حفظ الموقع الافتراضي للمحددين')),
    ],
  ]);

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: EmisPageScaffold(
      appBar: EmisPageAppBar(icon: Icons.auto_awesome_rounded, title: const Text('الأدوات الذكية للطلاب')),
      body: Column(children: [
        TabBar(controller: _tabs, isScrollable: true, tabs: const [
          Tab(text: 'تدقيق البيانات'), Tab(text: 'التعديل السريع للعنوان'), Tab(text: 'توزيع الشعب'), Tab(text: 'النقل بين المراحل'), Tab(text: 'معالجة الهوية'),
        ]),
        Expanded(child: TabBarView(controller: _tabs, children: [_auditTab(), _geoTab(), _distributionTab(), _stageTab(), _aaTab()])),
      ]),
    ),
  );
}
