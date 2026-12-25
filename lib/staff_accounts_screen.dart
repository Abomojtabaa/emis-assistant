import 'package:flutter/material.dart';
import 'app_core.dart';
import 'emis_page_design.dart';
import 'emis_staff_accounts.dart';

class StaffAccountsScreen extends StatefulWidget {
  const StaffAccountsScreen({super.key, required this.token,
    required this.schoolId, required this.isTeacher});
  final String token, schoolId;
  final bool isTeacher;
  @override
  State<StaffAccountsScreen> createState() => _StaffAccountsScreenState();
}

class _StaffAccountsScreenState extends State<StaffAccountsScreen> {
  late final _service = EmisStaffAccounts(token: widget.token,
    schoolId: widget.schoolId, isTeacher: widget.isTeacher);
  List<Map<String,dynamic>> _rows = [];
  final Map<int, StaffAccountProfile> _profiles = {};
  bool _busy = false;
  String _query = '', _status = 'جاري استيراد القائمة...';
  String _name(Map row) => (row['employeeFullName'] ?? '').toString();
  int _id(Map row) => int.parse(row['id'].toString());

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() { _busy = true; _rows = []; _profiles.clear();
      _status = 'جاري استيراد القائمة من EMIS...'; });
    try {
      final rows = await _service.roster(cancelled: () => !mounted);
      if (mounted) setState(() { _rows = rows; _status = 'عدد السجلات: ' + rows.length.toString(); });
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر استيراد القائمة؛ أعد المحاولة.');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  String _label(StaffAccountProfile? profile) {
    switch (profile?.state) {
      case StaffAccountState.linked: return 'حساب مرتبط';
      case StaffAccountState.unlinked: return 'لا يوجد حساب';
      case StaffAccountState.unknown: return 'حالة غير مؤكدة';
      case null: return 'اضغط لفحص الحساب';
    }
  }

  Future<void> _open(Map<String,dynamic> row) async {
    if (_busy) return;
    final id = _id(row);
    setState(() { _busy = true; _status = 'جاري التحقق من الحساب...'; });
    try {
      final profile = await _service.read(id);
      if (!mounted) return;
      setState(() => _profiles[id] = profile);
      if (profile.state != StaffAccountState.unlinked) {
        await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
          title: Text(_label(profile)),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_name(row)),
            if (profile.userName != null) Text('اسم المستخدم: ' + profile.userName!),
            if (profile.email != null) Text('البريد الإلكتروني: ' + profile.email!),
            if (profile.disabled != null) Text(profile.disabled! ? 'الحساب معطل' : 'الحساب فعال'),
            const SizedBox(height: 12),
            Text(profile.state == StaffAccountState.linked
              ? 'لا يمكن تعديل حساب مرتبط حتى يتم اعتماد طلب التعديل الرسمي من EMIS.'
              : 'تعذر التأكد من حالة الحساب. لن يتم إنشاء حساب آخر.'),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
        ));
        if (mounted) setState(() => _status = _label(profile));
        return;
      }
      final confirmed = await showDialog<bool>(context: context,
        barrierDismissible: false, builder: (_) => _CreateStaffAccountDialog(
          name: _name(row), save: (name, email, password, disabled) =>
            _service.create(id, userName: name, email: email,
              password: password, disabled: disabled)));
      if (!mounted) return;
      final after = await _service.read(id);
      if (mounted) setState(() {
        _profiles[id] = after;
        _status = confirmed == true && after.state == StaffAccountState.linked
          ? 'تم تأكيد إنشاء الحساب لـ ' + _name(row) : _label(after);
      });
    } on StaffAccountFailure catch (e) {
      if (mounted) setState(() { _profiles.remove(id); _status = e.message; });
    } catch (_) {
      if (mounted) setState(() { _profiles.remove(id); _status = 'تعذر تأكيد حالة الحساب؛ أعد فتح السجل.'; });
    } finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _rows.where((row) => _name(row).contains(_query) ||
      (row['employeeIdNumber'] ?? '').toString().contains(_query)).toList();
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppCore.themeNotifier,
      builder: (context, mode, _) {
        final brightness = mode == ThemeMode.system
          ? MediaQuery.platformBrightnessOf(context)
          : mode == ThemeMode.dark ? Brightness.dark : Brightness.light;
        return Theme(data: EmisDesign.theme(brightness), child: Directionality(
          textDirection: TextDirection.rtl, child: EmisPageScaffold(
            appBar: AppBar(title: Text(widget.isTeacher ? 'إدارة حسابات المعلمين' : 'إدارة حسابات الموظفين',
              style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900, fontSize: 17))),
            body: SafeArea(child: Column(children: [
              Padding(padding: const EdgeInsets.fromLTRB(12, 12, 12, 0), child:
                EmisSection(title: 'حسابات الدخول إلى EMIS', icon: Icons.manage_accounts_rounded,
                  subtitle: _status, children: [
                    if (_busy) const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    TextField(onChanged: (v) => setState(() => _query = v.trim()),
                      decoration: const InputDecoration(labelText: 'البحث بالاسم أو الرقم الوظيفي',
                        prefixIcon: Icon(Icons.search))),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(onPressed: _busy ? null : _load,
                      icon: const Icon(Icons.refresh), label: const Text('تحديث القائمة')),
                  ])),
              Expanded(child: filtered.isEmpty && !_busy
                ? const Center(child: Text('لا توجد سجلات مطابقة'))
                : ListView.builder(padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
                  itemCount: filtered.length, itemBuilder: (_, i) {
                    final row = filtered[i];
                    final profile = _profiles[_id(row)];
                    return EmisSection(title: _name(row), icon: Icons.person_outline,
                      accent: profile?.state == StaffAccountState.linked
                        ? EmisDesign.emerald : EmisDesign.purple,
                      subtitle: _label(profile), children: [
                        OutlinedButton.icon(onPressed: _busy ? null : () => _open(row),
                          icon: Icon(profile?.state == StaffAccountState.unlinked
                            ? Icons.person_add_alt_1 : Icons.manage_accounts),
                          label: Text(profile?.state == StaffAccountState.unlinked
                            ? 'إنشاء حساب' : 'فتح الحساب')),
                      ]);
                  })),
            ])),
          )));
      });
  }
}

class _CreateStaffAccountDialog extends StatefulWidget {
  const _CreateStaffAccountDialog({required this.name, required this.save});
  final String name;
  final Future<void> Function(String, String, String, bool) save;
  @override
  State<_CreateStaffAccountDialog> createState() => _CreateStaffAccountDialogState();
}
class _CreateStaffAccountDialogState extends State<_CreateStaffAccountDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(), _email = TextEditingController();
  final _password = TextEditingController(), _confirm = TextEditingController();
  bool _disabled = true, _hide = true, _hideConfirm = true;
  bool _confirming = false, _saving = false, _uncertain = false;
  bool get _locked => _confirming || _saving;
  String? _error;
  @override
  void dispose() {
    _name.dispose(); _email.dispose(); _password.dispose(); _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_locked || _uncertain || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() { _confirming = true; _error = null; });
    bool? recorded;
    try {
      recorded = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            icon: const Icon(Icons.assignment_turned_in_outlined),
            title: const Text('تأكيد تدوين بيانات الحساب'),
            content: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(widget.name, style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900)),
                const SizedBox(height: 12),
                const Text('تأكد من تدوين اسم المستخدم وكلمة المرور والبريد الإلكتروني في مكان آمن قبل الحفظ. لن يعرض التطبيق كلمة المرور بعد إنشاء الحساب.'),
                const SizedBox(height: 12),
                const Text('هل قمت بتدوين بيانات الحساب؟',
                  style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900)),
              ],
            )),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false),
                child: const Text('رجوع لتدوين البيانات')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true),
                child: const Text('نعم، دوّنت البيانات')),
            ],
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
    if (!mounted || recorded != true) return;
    setState(() { _saving = true; _hide = true; _hideConfirm = true; });
    try {
      await widget.save(_name.text.trim(), _email.text.trim(), _password.text, _disabled);
      if (mounted) { _password.clear(); _confirm.clear(); Navigator.pop(context, true); }
    } on StaffAccountFailure catch (e) {
      if (mounted) setState(() { _error = e.message; _uncertain = true; });
    } catch (_) {
      if (mounted) setState(() { _uncertain = true;
        _error = 'لم يتم تأكيد الحفظ. أغلق النافذة وتحقق من حالة الحساب قبل إعادة المحاولة.'; });
    } finally { if (mounted) setState(() => _saving = false); }
  }

  @override
  Widget build(BuildContext context) => PopScope(canPop: !_locked, child: AlertDialog(
    title: const Text('إنشاء حساب دخول'),
    content: SizedBox(width: 440, child: SingleChildScrollView(child: Form(
      key: _form, child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(widget.name, style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900)),
        const SizedBox(height: 14),
        TextFormField(controller: _name, enabled: !_locked, autocorrect: false,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(labelText: 'اسم المستخدم', prefixIcon: Icon(Icons.person)),
          validator: (v) => (v ?? '').trim().isEmpty ? 'أدخل اسم المستخدم' : null),
        const SizedBox(height: 12),
        TextFormField(controller: _email, enabled: !_locked, autocorrect: false,
          keyboardType: TextInputType.emailAddress, textDirection: TextDirection.ltr,
          decoration: const InputDecoration(labelText: 'البريد الإلكتروني', prefixIcon: Icon(Icons.email)),
          validator: (v) => validStaffAccountEmail(v ?? '') ? null : 'أدخل بريداً إلكترونياً صحيحاً'),
        const SizedBox(height: 12),
        TextFormField(controller: _password, enabled: !_locked, obscureText: _hide,
          enableSuggestions: false, autocorrect: false, textDirection: TextDirection.ltr,
          decoration: InputDecoration(labelText: 'كلمة المرور', prefixIcon: const Icon(Icons.lock),
            suffixIcon: IconButton(tooltip: _hide ? 'إظهار كلمة المرور' : 'إخفاء كلمة المرور',
              onPressed: _locked ? null : () => setState(() => _hide = !_hide),
              icon: Icon(_hide ? Icons.visibility : Icons.visibility_off))),
          validator: (v) => validStaffAccountPassword(v ?? '') ? null : '٨ خانات على الأقل مع رقم وحرف كبير ورمز خاص'),
        const SizedBox(height: 12),
        TextFormField(controller: _confirm, enabled: !_locked, obscureText: _hideConfirm,
          enableSuggestions: false, autocorrect: false, textDirection: TextDirection.ltr,
          decoration: InputDecoration(labelText: 'تأكيد كلمة المرور', prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(
              tooltip: _hideConfirm ? 'إظهار تأكيد كلمة المرور' : 'إخفاء تأكيد كلمة المرور',
              onPressed: _locked ? null : () => setState(() => _hideConfirm = !_hideConfirm),
              icon: Icon(_hideConfirm ? Icons.visibility : Icons.visibility_off))),
          validator: (v) => v == _password.text && (v ?? '').isNotEmpty ? null : 'كلمتا المرور غير متطابقتين'),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('تفعيل الحساب'),
          value: !_disabled, onChanged: _locked ? null : (v) => setState(() => _disabled = !v)),
        if (_saving) const LinearProgressIndicator(),
        if (_error != null) Text(_error!, style: TextStyle(fontFamily: 'Cairo', color: Theme.of(context).colorScheme.error)),
      ]),
    ))),
    actions: [
      TextButton(onPressed: _locked ? null : () => Navigator.pop(context), child: const Text('إغلاق')),
      FilledButton(onPressed: _locked || _uncertain ? null : _submit, child: const Text('حفظ والتحقق')),
    ],
  ));
}
