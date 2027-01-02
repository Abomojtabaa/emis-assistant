import 'emis_page_design.dart';
import 'student_export_fields.dart';
import 'staff_excel_export_screen.dart';
import 'dart:async';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'guest_nfc_import.dart';
import 'classroom_management_screen.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:excel_community/excel_community.dart' as xls;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app_core.dart';
import 'google_speech_service.dart';
import 'platform_permissions.dart';
import 'voice_result_processor.dart';
import 'emis_file_storage.dart';
import 'excel_a4_layout.dart';
import 'guest_grades_screen.dart';
import 'guest_school_tools_screen.dart';
import 'guest_group_photos_screen.dart';
import 'guest_administration_screen.dart';
import 'guest_advanced_tools_screen.dart';

class GuestDemoScreen extends StatefulWidget {
  const GuestDemoScreen({super.key});
  @override
  State<GuestDemoScreen> createState() => _GuestDemoScreenState();
}

class _GuestDemoScreenState extends State<GuestDemoScreen> {
  static const _archiveKey = 'guest_demo_archived_student_ids_v1';
  static const _attendanceKey = 'guest_demo_attendance_v1';
  static const _studentsKey = 'guest_demo_students_v1';
  static const _teachersKey = 'guest_demo_teachers_v1';
  static const _employeesKey = 'guest_demo_employees_v1';
  static const _teacherArchiveKey = 'guest_demo_archived_teacher_ids_v1';
  static const _employeeArchiveKey = 'guest_demo_archived_employee_ids_v1';
  static const List<Map<String, String>> _initialStudents = [
    {'id':'1001','name':'أحمد علي حسن محمود','gender':'ذكر','stage':'الصف السادس الابتدائي','room':'الشعبة أ','guardian':'علي حسن محمود','birth':'2013/04/12','nationalId':'AA123456789012','phone':'07710001001','address':'بغداد - الكرخ'},
    {'id':'1002','name':'زينب محمد كريم عباس','gender':'أنثى','stage':'الصف السادس الابتدائي','room':'الشعبة ب','guardian':'محمد كريم عباس','birth':'2013/09/21','nationalId':'123456789013','phone':'07710001002','address':'بغداد - الرصافة'},
    {'id':'1003','name':'مصطفى قاسم جبار حميد','gender':'ذكر','stage':'الصف الخامس الابتدائي','room':'الشعبة أ','guardian':'قاسم جبار حميد','birth':'2014/02/03','nationalId':'123456789014','phone':'','address':'بغداد - الكرخ'},
    {'id':'1004','name':'نور حسين فاضل سلمان','gender':'أنثى','stage':'الصف الرابع الابتدائي','room':'الشعبة ج','guardian':'حسين فاضل سلمان','birth':'2015/07/18','nationalId':'123456789015','phone':'07710001004','address':''},
    {'id':'1005','name':'حيدر صباح ناصر خليل','gender':'ذكر','stage':'الصف الثالث الابتدائي','room':'الشعبة أ','guardian':'صباح ناصر خليل','birth':'2016/01/29','nationalId':'123456789016','phone':'07710001005','address':'بغداد - الكرخ'},
    {'id':'1006','name':'مريم عبد الله فؤاد جاسم','gender':'أنثى','stage':'الصف الثاني الابتدائي','room':'الشعبة ب','guardian':'عبد الله فؤاد جاسم','birth':'2017/11/05','nationalId':'123456789017','phone':'07710001006','address':'بغداد - الرصافة'},
  ];
  static const List<Map<String, String>> _initialTeachers = [
    {'id':'T001','name':'سارة ناظم عبد الكريم','specialty':'اللغة العربية'},
    {'id':'T002','name':'عمر فاضل عبد الحسين','specialty':'الرياضيات'},
    {'id':'T003','name':'هدى كريم جاسم','specialty':'العلوم'},
    {'id':'T004','name':'حسن طالب محمود','specialty':'اللغة الإنكليزية'},
  ];


  static const List<Map<String, String>> _initialEmployees = [
    {'id':'E001','name':'قحطان عبد الرزاق جاسم','position':'كاتب','department':'الإدارة','phone':'07700000001'},
    {'id':'E002','name':'ميساء فاضل حسن','position':'أمينة مكتبة','department':'المكتبة','phone':'07700000002'},
    {'id':'E003','name':'سعدون كريم عباس','position':'مسؤول مختبر','department':'المختبر','phone':'07700000003'},
  ];
  late List<Map<String, String>> _students;
  late List<Map<String, String>> _teachers;
  late List<Map<String, String>> _employees;
  Set<String> _archivedTeachers = {};
  Set<String> _archivedEmployees = {};

  int _section = 0;
  String _search = '';
  bool _loading = true;
  bool _exporting = false;
  StreamSubscription<Map<String, dynamic>>? _guestVoiceSubscription;
  int? _guestVoiceSessionId;
  String? _guestVoiceField;
  String _guestVoiceAccumulated = '';
  TextEditingController? _guestVoiceController;
  StateSetter? _guestDialogSetState;
  bool _guestVoiceListening = false;
  Set<String> _archived = {};
  Map<String, bool> _attendance = {};

  List<Map<String,String>> get _active => _students.where((s)=>!_archived.contains(s['id'])).toList();
  List<Map<String,String>> get _activeTeachers => _teachers.where((s)=>!_archivedTeachers.contains(s['id'])).toList();
  List<Map<String,String>> get _activeEmployees => _employees.where((s)=>!_archivedEmployees.contains(s['id'])).toList();
  List<Map<String,String>> get _archive => _students.where((s)=>_archived.contains(s['id'])).toList();
  List<Map<String,String>> get _filtered {
    final q=_search.trim();
    if(q.isEmpty) return _active;
    return _active.where((s)=>_studentDisplayName(s).contains(q)||s['id']!.contains(q)).toList();
  }

  @override
  void initState() { super.initState(); _loadLocal(); }

  Future<void> _loadLocal() async {
    try {
      final p=await SharedPreferences.getInstance();
      final a=p.getStringList(_archiveKey)??<String>[];
      final ta=p.getStringList(_teacherArchiveKey)??<String>[];
      final ea=p.getStringList(_employeeArchiveKey)??<String>[];
      List<Map<String,String>> readRecords(String key,List<Map<String,String>> fallback) {
        final value=p.getString(key);
        if(value==null||value.isEmpty) return fallback.map((e)=>Map<String,String>.from(e)).toList();
        final decoded=jsonDecode(value);
        if(decoded is! List) return fallback.map((e)=>Map<String,String>.from(e)).toList();
        return decoded.whereType<Map>().map((e)=>Map<String,String>.from(e.map((k,v)=>MapEntry(k.toString(),v?.toString()??'')))).toList();
      }
      final loadedStudents=readRecords(_studentsKey,_initialStudents);
      final loadedTeachers=readRecords(_teachersKey,_initialTeachers);
      final loadedEmployees=readRecords(_employeesKey,_initialEmployees);
      final raw=p.getString(_attendanceKey);
      final decoded=raw==null? <String,dynamic>{}:jsonDecode(raw) as Map<String,dynamic>;
      if(!mounted)return;
      setState(() {
        _students=loadedStudents;
        _teachers=loadedTeachers;
        _employees=loadedEmployees;
        _archived=a.toSet();
        _archivedTeachers=ta.toSet();
        _archivedEmployees=ea.toSet();
        _attendance=decoded.map((k,v)=>MapEntry(k,v==true));
        _loading=false;
      });
    } catch (_) { if(mounted)setState(() { _students=_initialStudents.map((e)=>Map<String,String>.from(e)).toList(); _teachers=_initialTeachers.map((e)=>Map<String,String>.from(e)).toList(); _employees=_initialEmployees.map((e)=>Map<String,String>.from(e)).toList(); _loading=false; }); }
  }

  Future<void> _saveArchive() async {
    final p=await SharedPreferences.getInstance();
    await p.setStringList(_archiveKey,_archived.toList());
  }
  Future<void> _saveAttendance() async {
    final p=await SharedPreferences.getInstance();
    await p.setString(_attendanceKey,jsonEncode(_attendance));
  }

  void _toast(String message,{bool error=false}) {
    if(!mounted)return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content:Text(message),
        backgroundColor:error?Colors.red.shade800:Colors.green.shade800));
  }

  Future<void> _archiveStudent(Map<String,String> s) async {
    final id=s['id']!;
    setState(()=>_archived.add(id));
    try { await _saveArchive(); _toast('تمت أرشفة السجل التجريبي محلياً.'); }
    catch(e) { if(mounted)setState(()=>_archived.remove(id)); _toast('تعذر حفظ الأرشيف: '+e.toString(),error:true); }
  }
  // Retain restoration handler for the optional archived-student action.
  // ignore: unused_element
  Future<void> _restoreStudent(Map<String,String> s) async {
    final id=s['id']!;
    setState(()=>_archived.remove(id));
    try { await _saveArchive(); _toast('تمت استعادة السجل إلى قائمة الطلاب.'); }
    catch(e) { if(mounted)setState(()=>_archived.add(id)); _toast('تعذرت الاستعادة: '+e.toString(),error:true); }
  }
  Future<void> _setAttendance(String id,bool value) async {
    setState(()=>_attendance[id]=value);
    try { await _saveAttendance(); }
    catch(e) { _toast('تعذر حفظ الحضور: '+e.toString(),error:true); }
  }


  Future<void> _saveRecords() async {
    final p=await SharedPreferences.getInstance();
    await p.setString(_studentsKey,jsonEncode(_students));
    await p.setString(_teachersKey,jsonEncode(_teachers));
    await p.setString(_employeesKey,jsonEncode(_employees));
    await p.setStringList(_archiveKey,_archived.toList());
    await p.setStringList(_teacherArchiveKey,_archivedTeachers.toList());
    await p.setStringList(_employeeArchiveKey,_archivedEmployees.toList());
  }

  List<String> _studentNameParts(Map<String,String> student) {
    final keys = ['firstName','fatherName','grandFatherName','fathersGrandFatherName'];
    final stored = keys.map((key)=>(student[key]??'').trim()).toList();
    if (stored.any((part)=>part.isNotEmpty)) return stored;
    final legacy = (student['name']??'').trim().split(RegExp(r'\s+'));
    return List<String>.generate(4,(index)=>index<legacy.length?legacy[index]:'');
  }

  String _studentDisplayName(Map<String,String> student) =>
      _studentNameParts(student).where((part)=>part.isNotEmpty).join(' ');

  String _studentGuardianName(Map<String,String> student) {
    final parts = _studentNameParts(student);
    final derived = parts.skip(1).where((part)=>part.isNotEmpty).join(' ');
    final saved = (student['guardian']??'').trim();
    return saved.isEmpty ? derived : saved;
  }

  void _handleGuestVoiceEvent(Map<String, dynamic> event) {
    final sessionId = int.tryParse('${event['sessionId'] ?? ''}');
    if (sessionId == null || sessionId != _guestVoiceSessionId) return;
    final type = '${event['type'] ?? ''}';
    if (type == 'partial' || type == 'result') {
      final full = <String>[
        '${event['text'] ?? ''}',
        if (event['alternates'] is List)
          ...((event['alternates'] as List).map((value) => '$value')),
      ].where((value) => value.trim().isNotEmpty).toList();
      final segments = <String>[
        '${event['segment'] ?? ''}',
        if (event['segmentAlternates'] is List)
          ...((event['segmentAlternates'] as List).map((value) => '$value')),
      ].where((value) => value.trim().isNotEmpty).toList();
      final key = _guestVoiceField ?? '';
      final isNumeric = key == 'phone';
      var recognized = isNumeric
          ? VoiceResultProcessor.resolveNumeric(
              segmentCandidates: segments,
              fullCandidates: full,
              accumulated: _guestVoiceAccumulated,
              fieldKey: 'phone',
            )
          : VoiceResultProcessor.resolveText(
              segmentCandidates: segments,
              fullCandidates: full,
              accumulated: _guestVoiceAccumulated,
            );
      if (isNumeric) {
        recognized = AppCore.normalizeDigitsOnly(recognized)
            .replaceAll(RegExp(r'[^0-9]'), '');
      } else if (key == 'birth') {
        final parsedDate = VoiceResultProcessor.resolveSpokenDate(
          recognized,
          fieldKey: 'dateOfBirth',
        );
        if (parsedDate != null) recognized = parsedDate.replaceAll('-', '/');
      }
      if (recognized.trim().isNotEmpty) {
        _guestVoiceAccumulated = recognized;
        final controller = _guestVoiceController;
        if (controller != null) {
          controller.value = TextEditingValue(
            text: recognized,
            selection: TextSelection.collapsed(offset: recognized.length),
          );
        }
      }
      if (type == 'result') {
        _guestVoiceListening = false;
        _guestVoiceSessionId = null;
        _guestVoiceField = null;
        _guestVoiceController = null;
        unawaited(GoogleSpeechService.stopListening());
      }
    }
    if (type == 'stopped' || type == 'error' || type == 'result') {
      if (mounted) setState(() => _guestVoiceListening = false);
      _guestDialogSetState?.call(() {});
      if (type == 'error') {
        final message = '${event['message'] ?? ''}'.trim();
        if (message.isNotEmpty) {
          _toast('تعذر التعرف على الكلام: $message', error: true);
        }
      }
      if (type == 'stopped' || type == 'error') {
        _guestVoiceSessionId = null;
        _guestVoiceField = null;
        _guestVoiceController = null;
      }
    }
  }

  Future<void> _toggleGuestVoice(
    String key,
    TextEditingController controller,
    StateSetter updateDialog,
  ) async {
    if (!AppCore.voiceInputEnabled) {
      _toast('الإدخال الصوتي مغلق من الإعدادات.', error: true);
      return;
    }
    if (_guestVoiceSessionId != null && _guestVoiceField == key) {
      await GoogleSpeechService.stopListening();
      return;
    }
    if (_guestVoiceSessionId != null) {
      await GoogleSpeechService.stopListening();
      _guestVoiceSessionId = null;
    }
    if (!await ensureEmisMicrophonePermission() || !mounted) return;
    try {
      final info = await GoogleSpeechService.getInfo();
      if (info['available'] != true) {
        _toast('خدمة التعرف الصوتي غير متاحة على هذا الجهاز.', error: true);
        return;
      }
      final sessionId = GoogleSpeechService.nextSessionId();
      _guestVoiceSessionId = sessionId;
      _guestVoiceField = key;
      _guestVoiceController = controller;
      _guestVoiceAccumulated = '';
      _guestDialogSetState = updateDialog;
      setState(() => _guestVoiceListening = true);
      updateDialog(() {});
      final started = await GoogleSpeechService.startListening(
        sessionId: sessionId,
        locale: 'ar-IQ',
        autoRestart: false,
      );
      if (!started && mounted && _guestVoiceSessionId == sessionId) {
        _guestVoiceSessionId = null;
        _guestVoiceField = null;
        _guestVoiceController = null;
        setState(() => _guestVoiceListening = false);
        updateDialog(() {});
        _toast('تعذر تشغيل الميكروفون.', error: true);
      }
    } catch (error) {
      _guestVoiceSessionId = null;
      _guestVoiceField = null;
      _guestVoiceController = null;
      if (mounted) {
        setState(() => _guestVoiceListening = false);
        updateDialog(() {});
        _toast('تعذر بدء الإدخال الصوتي: $error', error: true);
      }
    }
  }

  Future<void> _editRecord(String kind,{Map<String,String>? existing}) async {
    final isStudent = kind=='student';
    final studentParts = isStudent
        ? (existing==null ? <String>['','','',''] : _studentNameParts(existing))
        : <String>[];
    final fields = isStudent
        ? const [
            ['firstName','اسم الطالب'],
            ['fatherName','اسم الأب'],
            ['grandFatherName','اسم الجد'],
            ['fathersGrandFatherName','اسم جد الأب'],
            ['surName','اللقب'],
            ['motherName','اسم الأم'],
            ['mothersFatherName','اسم والد الأم'],
            ['gender','الجنس'],
            ['stage','الصف الدراسي'],
            ['room','الشعبة'],
            ['guardian','اسم ولي الأمر'],
            ['birth','تاريخ الميلاد'],
            ['nationality','الجنسية'],
            ['homeTown','مسقط الرأس'],
            ['nationalId','رقم الهوية الوطنية'],
            ['fatherIdType','نوع هوية الأب'],
            ['fatherNationalId','رقم البطاقة الوطنية للأب'],
            ['phone','رقم الهاتف'],
            ['address','العنوان'],
          ]
        : kind=='teacher'
            ? const [['name','اسم المعلم'],['gender','الجنس'],['birth','تاريخ الميلاد'],['nationality','الجنسية'],['homeTown','مسقط الرأس'],['nationalId','رقم الهوية الوطنية'],['motherName','اسم الأم'],['mothersFatherName','اسم والد الأم'],['specialty','الاختصاص'],['phone','رقم الهاتف']]
            : const [['name','اسم الموظف'],['gender','الجنس'],['birth','تاريخ الميلاد'],['nationality','الجنسية'],['homeTown','مسقط الرأس'],['nationalId','رقم الهوية الوطنية'],['motherName','اسم الأم'],['mothersFatherName','اسم والد الأم'],['position','العنوان الوظيفي'],['department','القسم'],['phone','رقم الهاتف']];
    final controllers=<String,TextEditingController>{};
    for (final field in fields) {
      var initial = existing?[field[0]]??'';
      if (isStudent) {
        if (field[0]=='firstName') initial=studentParts[0];
        if (field[0]=='fatherName') initial=studentParts[1];
        if (field[0]=='grandFatherName') initial=studentParts[2];
        if (field[0]=='fathersGrandFatherName') initial=studentParts[3];
        if (field[0]=='guardian') initial=existing==null
            ? ''
            : _studentGuardianName(existing);
      }
      controllers[field[0]]=TextEditingController(text:initial);
    }
    final initialGuardian = isStudent
        ? studentParts.skip(1).where((part)=>part.isNotEmpty).join(' ')
        : '';
    var guardianManuallyEdited = isStudent && existing!=null &&
        (existing['guardian']??'').trim().isNotEmpty &&
        (existing['guardian']??'').trim()!=initialGuardian;
    Uint8List? importedPortrait;
    String? importSource;
    String? fatherImportSource;
    bool readingNfc = false;
    bool dialogActive = true;
    Future<void> readNfc(BuildContext ctx, StateSetter refresh, {bool father = false}) async {
      if (readingNfc) return;
      refresh(() => readingNfc = true);
      try {
        if (_guestVoiceSessionId != null) {
          final session = _guestVoiceSessionId!;
          _guestVoiceSessionId = null;
          _guestVoiceField = null;
          _guestVoiceController = null;
          _guestVoiceListening = false;
          await GoogleSpeechService.cancelListeningForSession(session);
        }
        if (!ctx.mounted || !dialogActive) return;
        FocusScope.of(ctx).unfocus();
        final result = await openGuestNfc(ctx, kind: kind, father: father,
          fatherName: controllers['fatherName']?.text ?? '',
          grandfatherName: controllers['grandFatherName']?.text ?? '');
        if (!ctx.mounted || !dialogActive || result == null) return;
        if (father) {
          final value = result.father;
          if (value == null || controllers['fatherIdType']?.text != '12') return;
          if (value.number == controllers['nationalId']?.text.trim()) {
            _toast('رقم الأب يطابق رقم الطالب.', error: true);
            return;
          }
          refresh(() {
            controllers['fatherNationalId']!.text = value.number;
            controllers['fathersGrandFatherName']!.text = value.grandfatherName;
            if (!guardianManuallyEdited) {
              controllers['guardian']!.text = ['fatherName','grandFatherName','fathersGrandFatherName']
                .map((key) => controllers[key]!.text.trim()).where((v) => v.isNotEmpty).join(' ');
            }
            fatherImportSource = result.simulated ? 'simulation' : 'card';
          });
        } else {
          final value = result.identity;
          if (value == null) return;
          final f = value.fields;
          refresh(() {
            if (isStudent) {
              controllers['firstName']!.text = f['name'] ?? '';
              for (final k in ['fatherName','grandFatherName','surName']) {
                controllers[k]!.text = f[k] ?? '';
              }
              controllers['fathersGrandFatherName']!.text = '';
              controllers['fatherNationalId']!.clear();
              fatherImportSource = null;
              controllers['guardian']!.text = [f['fatherName'] ?? '', f['grandFatherName'] ?? '']
                .where((v) => v.isNotEmpty).join(' ');
              guardianManuallyEdited = false;
            } else {
              controllers['name']!.text = ['name','fatherName','grandFatherName','surName']
                .map((key) => f[key] ?? '').where((v) => v.isNotEmpty).join(' ');
            }
            for (final k in ['nationalId','motherName','mothersFatherName']) {
              controllers[k]!.text = f[k] ?? '';
            }
            controllers['gender']!.text = f['gender'] == 'MALE' ? 'ذكر'
              : f['gender'] == 'FEMALE' ? 'أنثى' : '';
            controllers['birth']!.text = (f['dateOfBirth'] ?? '').replaceAll('-', '/');
            controllers['nationality']!.text = f['nationality']=='IRQ'?'عراقي':(f['nationality']??'');
            controllers['homeTown']!.text = f['homeTown']??'';
            importedPortrait = value.portrait;
            importSource = result.simulated ? 'simulation' : 'card';
          });
        }
      } catch (_) {
        if (mounted) _toast('تعذر استيراد البطاقة التجريبية.', error: true);
      } finally {
        if (ctx.mounted && dialogActive) refresh(() => readingNfc = false);
      }
    }
    final accepted=await showDialog<bool>(context:context,barrierDismissible:false,builder:(dialogContext)=>StatefulBuilder(builder:(dialogContext,setDialogState)=>AlertDialog(
      backgroundColor:const Color(0xFF141829),
      title:Text(existing==null?'إضافة سجل تجريبي':'تعديل البيانات',style:const TextStyle(fontFamily: 'Cairo', color:Colors.white)),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('بيئة ضيف محلية — لا تُرسل السجلات إلى EMIS.',style:TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF))),
        FilledButton.icon(onPressed:readingNfc?null:()=>readNfc(dialogContext,setDialogState),
          icon:const Icon(Icons.nfc),label:const Text('إضافة البيانات بواسطة NFC')),
        if (importSource != null) Text(importSource=='simulation'?'الهوية: محاكاة افتراضية':'الهوية: قراءة فعلية',style:const TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF))),
        if (fatherImportSource != null) Text(fatherImportSource=='simulation'?'هوية الأب: محاكاة افتراضية':'هوية الأب: قراءة فعلية',style:const TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF))),
        if(importedPortrait != null) ...[
          Image.memory(importedPortrait!,height:100,fit:BoxFit.contain),
          TextButton(onPressed:readingNfc?null:()=>setDialogState(()=>importedPortrait=null),
            child:const Text('عدم استخدام الصورة')),
        ],
        ...fields.map((field){
          if(field[0]=='gender') {
            final c=controllers['gender']!;
            return Padding(padding:const EdgeInsets.only(bottom:10),child:DropdownButtonFormField<String>(
              value: ['ذكر','أنثى'].contains(c.text)?c.text:null,
              dropdownColor:const Color(0xFF141829),style:const TextStyle(fontFamily: 'Cairo', color:Colors.white),
              decoration:const InputDecoration(labelText:'الجنس',labelStyle:TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF))),
              items:const [DropdownMenuItem(value:'ذكر',child:Text('ذكر')),DropdownMenuItem(value:'أنثى',child:Text('أنثى'))],
              onChanged:readingNfc?null:(v)=>setDialogState(()=>c.text=v??''),
            ));
          }
          if(field[0]=='fatherIdType') {
            final c=controllers['fatherIdType']!;
            return Padding(padding:const EdgeInsets.only(bottom:10),child:DropdownButtonFormField<String>(
              value: c.text=='12'||c.text=='3'||c.text=='16'?c.text:null,
              dropdownColor:const Color(0xFF141829),
              style:const TextStyle(fontFamily: 'Cairo', color:Colors.white),
              decoration:const InputDecoration(labelText:'نوع هوية الأب',labelStyle:TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF))),
              items:const [
                DropdownMenuItem(value:'12',child:Text('البطاقة الوطنية الموحدة')),
                DropdownMenuItem(value:'3',child:Text('هوية الأحوال المدنية')),
                DropdownMenuItem(value:'16',child:Text('هوية أخرى')),
              ],
              onChanged:readingNfc?null:(v)=>setDialogState((){c.text=v??'';controllers['fatherNationalId']!.clear();fatherImportSource=null;}),
            ));
          }
          if(field[0]=='fatherNationalId' && controllers['fatherIdType']!.text!='12') return const SizedBox.shrink();
          return Column(mainAxisSize:MainAxisSize.min,children:[
            Padding(
        padding:const EdgeInsets.only(bottom:10),
        child:TextField(
          controller:controllers[field[0]],
          enabled:!readingNfc,
          style:const TextStyle(fontFamily: 'Cairo', color:Colors.white),
          onChanged: isStudent && ['firstName','fatherName','grandFatherName','fathersGrandFatherName'].contains(field[0])
              ? (_) {
                  if (!guardianManuallyEdited) {
                    final guardian = [
                      controllers['fatherName']!.text.trim(),
                      controllers['grandFatherName']!.text.trim(),
                      controllers['fathersGrandFatherName']!.text.trim(),
                    ].where((part)=>part.isNotEmpty).join(' ');
                    final controller = controllers['guardian']!;
                    controller.value=TextEditingValue(
                      text:guardian,
                      selection:TextSelection.collapsed(offset:guardian.length),
                    );
                  }
                }
              : field[0]=='guardian'
                  ? (_) { guardianManuallyEdited=true; }
                  : null,
          decoration:InputDecoration(
            labelText:field[1],
            labelStyle:const TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF)),
            enabledBorder:const OutlineInputBorder(borderSide:BorderSide(color:Colors.white24)),
            focusedBorder:const OutlineInputBorder(borderSide:BorderSide(color:Color(0xFF60A5FA))),
            suffixIcon:IconButton(
              tooltip:_guestVoiceListening && _guestVoiceField==field[0]
                  ? 'إيقاف الإدخال الصوتي'
                  : 'إدخال ${field[1]} بالصوت',
              onPressed:()=>_toggleGuestVoice(
                field[0],
                controllers[field[0]]!,
                setDialogState,
              ),
              icon:Icon(
                _guestVoiceListening && _guestVoiceField==field[0]
                    ? Icons.mic_rounded
                    : Icons.mic_none_rounded,
                color:_guestVoiceListening && _guestVoiceField==field[0]
                    ? const Color(0xFF34D399)
                    : Colors.white70,
              ),
            ),
          ),
        ),
            ),
            if(field[0]=='fatherNationalId') OutlinedButton.icon(
              onPressed:readingNfc?null:()=>readNfc(dialogContext,setDialogState,father:true),
              icon:const Icon(Icons.nfc),label:const Text('قراءة البطاقة الوطنية للأب NFC')),
          ]);
        }),
      ])),
      actions:[
        TextButton(onPressed:readingNfc?null:()=>Navigator.pop(dialogContext,false),child:const Text('إلغاء')),
        FilledButton(onPressed:readingNfc?null:(){
          final requiredName = controllers[isStudent?'firstName':'name']?.text.trim()??'';
          if(requiredName.isEmpty) return;
          Navigator.pop(dialogContext,true);
        },child:const Text('حفظ')),
      ],
    )));
    dialogActive=false;
    _guestDialogSetState=null;
    if (_guestVoiceSessionId != null) {
      await GoogleSpeechService.stopListening();
      _guestVoiceSessionId=null;
      _guestVoiceField=null;
      _guestVoiceController=null;
      if (mounted) setState(()=>_guestVoiceListening=false);
    }
    if(accepted==true && mounted) {
      final record=<String,String>{
        if (existing != null) ...existing,
        'id':existing?['id']??((kind=='student'?'S':kind=='teacher'?'T':'E')+DateTime.now().millisecondsSinceEpoch.toString()),
      };
      for (final field in fields) {
        if (isStudent && field[0]=='guardian') continue;
        record[field[0]]=controllers[field[0]]!.text.trim();
      }
      if (isStudent) {
        record['name']=[
          record['firstName']??'',
          record['fatherName']??'',
          record['grandFatherName']??'',
          record['fathersGrandFatherName']??'',
        ].where((part)=>part.isNotEmpty).join(' ');
        final guardian = controllers['guardian']!.text.trim();
        record['guardian']=guardian.isNotEmpty
            ? guardian
            : [record['fatherName']??'',record['grandFatherName']??'',record['fathersGrandFatherName']??'']
                .where((part)=>part.isNotEmpty).join(' ');
      } else {
        record['name']=controllers['name']!.text.trim();
      }
      File? newPhoto;
      final list=kind=='student'?_students:kind=='teacher'?_teachers:_employees;
      final index=list.indexWhere((e)=>e['id']==record['id']);
      final oldRecord=index<0?null:list[index];
      try {
        if(importSource!=null) {
          record['nfcSource']=importSource!;
          record.remove('photoPath');
          record.remove('photoUpdatedAt');
          record.remove('fatherNfcSource');
        }
        if(fatherImportSource!=null) record['fatherNfcSource']=fatherImportSource!;
        if(isStudent && (record['fatherNationalId']??'').isEmpty) record.remove('fatherNfcSource');
        if(importedPortrait!=null) {
          final docs=await getApplicationDocumentsDirectory();
          final directory=Directory('${docs.path}${Platform.pathSeparator}guest_person_photos');
          await directory.create(recursive:true);
          newPhoto=File('${directory.path}${Platform.pathSeparator}nfc_${DateTime.now().microsecondsSinceEpoch}.${importedPortrait![0]==137?'png':'jpg'}');
          await newPhoto.writeAsBytes(importedPortrait!,flush:true);
          record['photoPath']=newPhoto.path;
          record['photoUpdatedAt']=DateTime.now().toIso8601String();
        }
        if(!mounted) {if(newPhoto!=null) await newPhoto.delete();throw StateError('Guest form closed');}
        setState(() {if(index<0) list.add(record); else list[index]=record;});
        final prefs=await SharedPreferences.getInstance();
        final storageKey=kind=='student'?_studentsKey:kind=='teacher'?_teachersKey:_employeesKey;
        if(!await prefs.setString(storageKey,jsonEncode(list))) throw StateError('Guest save failed');
        _toast(existing==null?'تمت إضافة السجل التجريبي محلياً.':'تم تحديث السجل التجريبي محلياً.');
      } catch(e) {
        if(mounted) setState(() {if(index<0) list.remove(record);else if(oldRecord!=null) list[index]=oldRecord;});
        if(newPhoto!=null) {try {await newPhoto.delete();}catch(_){}}
        _toast('تعذر حفظ التغييرات محلياً.',error:true);
      }
    }
    for (final controller in controllers.values) { controller.dispose(); }
  }

  Future<void> _archiveStaff(String kind,Map<String,String> record) async {
    final target=kind=='teacher'?_archivedTeachers:_archivedEmployees;
    setState(()=>target.add(record['id']!));
    try { await _saveRecords(); _toast('تمت أرشفة السجل محلياً.'); }
    catch(e) { if(mounted)setState(()=>target.remove(record['id'])); _toast('تعذرت الأرشفة: '+e.toString(),error:true); }
  }

  Future<void> _restoreAny(String kind,Map<String,String> record) async {
    setState(() {
      if(kind=='student') _archived.remove(record['id']);
      if(kind=='teacher') _archivedTeachers.remove(record['id']);
      if(kind=='employee') _archivedEmployees.remove(record['id']);
    });
    try { await _saveRecords(); _toast('تمت استعادة السجل بنجاح.'); }
    catch(e) { _toast('تعذرت الاستعادة: '+e.toString(),error:true); }
  }

  void _showStaff(String kind,Map<String,String> record) {
    final teacher=kind=='teacher';
    showModalBottomSheet<void>(context:context,isScrollControlled:true,backgroundColor:const Color(0xFF141829),
      builder:(sheetContext)=>SafeArea(child:Padding(padding:const EdgeInsets.all(20),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text(record['name']??'',textAlign:TextAlign.center,style:const TextStyle(fontFamily: 'Cairo', color:Colors.white,fontSize:19,fontWeight:FontWeight.bold)),
        const SizedBox(height:14),_detail('الرقم التعريفي',record['id']??''),
        _detail(teacher?'الاختصاص':'العنوان الوظيفي',record[teacher?'specialty':'position']??''),
        if(!teacher) _detail('القسم',record['department']??''),
        _detail('رقم الهاتف',record['phone']??''),
        const SizedBox(height:12),
        OutlinedButton.icon(onPressed:(){Navigator.pop(sheetContext);_editRecord(kind,existing:record);},icon:const Icon(Icons.edit_outlined),label:const Text('تعديل البيانات')),
        TextButton.icon(onPressed:(){Navigator.pop(sheetContext);_archiveStaff(kind,record);},icon:const Icon(Icons.archive_outlined),label:const Text('أرشفة السجل')),
      ]))));
  }

  Future<void> _exportExcel({
    required String title,
    required List<Map<String,String>> records,
    required List<String> columns,
    required List<String> Function(Map<String,String>) values,
    required String prefix,
  }) async {
    if(_exporting)return;
    if(records.isEmpty){_toast('لا توجد سجلات لتصديرها.',error:true);return;}
    setState(()=>_exporting=true);
    try {
      final book=xls.Excel.createExcel();
      final weights=[for(var i=0;i<columns.length;i++) ExcelA4Layout.weightFor(columns[i],i)];
      final landscape=weights.fold<double>(0,(a,b)=>a+b)*7>ExcelA4Layout.availablePixels(false);
      final panels=ExcelA4Layout.panels(weights,landscape);
      final header=xls.CellStyle(bold:true,fontFamily: 'Cairo',fontSize:12,
        fontColorHex:xls.ExcelColor.fromHexString('FFFFFFFF'),
        backgroundColorHex:xls.ExcelColor.fromHexString('FF334155'),
        horizontalAlign:xls.HorizontalAlign.Center,
        verticalAlign:xls.VerticalAlign.Center,
        textWrapping:xls.TextWrapping.WrapText);
      final normal=xls.CellStyle(bold:true,fontFamily: 'Cairo',fontSize:12,
        horizontalAlign:xls.HorizontalAlign.Center,
        verticalAlign:xls.VerticalAlign.Center,
        textWrapping:xls.TextWrapping.WrapText);
      final studentNameStyle=xls.CellStyle(bold:true,fontFamily: 'Cairo',fontSize:ExcelA4Layout.studentNameFontSize,
        horizontalAlign:xls.HorizontalAlign.Center,
        verticalAlign:xls.VerticalAlign.Center,
        textWrapping:xls.TextWrapping.WrapText);
      final studentNameIndex=columns.indexWhere((label)=>label=='اسم الطالب'||label=='الاسم الرباعي واللقب');
      for(var p=0;p<panels.length;p++){
        final selected=panels[p];
        final labels=[for(final c in selected) columns[c]];
        final widths=ExcelA4Layout.fit([for(final c in selected) weights[c]],landscape);
        final name=panels.length==1?'البيانات':'البيانات ${p+1}';
        if(p==0)book.rename('Sheet1',name);
        final sheet=book[name];
        ExcelA4Layout.apply(sheet,widths,landscape);
        void put(int r,int c,String value,xls.CellStyle style){
          final cell=sheet.cell(xls.CellIndex.indexByColumnRow(columnIndex:c,rowIndex:r));
          cell.value=xls.TextCellValue(value);cell.cellStyle=style;
        }
        sheet.merge(xls.CellIndex.indexByColumnRow(columnIndex:0,rowIndex:0),
          xls.CellIndex.indexByColumnRow(columnIndex:labels.length-1,rowIndex:0));
        put(0,0,'$title | الجزء ${p+1} من ${panels.length}',header);
        sheet.setRowHeight(0,36);
        for(var c=0;c<labels.length;c++){put(1,c,labels[c],header);}
        sheet.setRowHeight(1,ExcelA4Layout.rowHeight(labels,widths,minimum:42));
        sheet.frozenRows=2;
        for(var r=0;r<records.length;r++){
          final all=values(records[r]);
          final row=[for(final c in selected) all[c]];
          for(var c=0;c<row.length;c++){put(r+2,c,row[c],selected[c]==studentNameIndex?studentNameStyle:normal);}
          sheet.setRowHeight(r+2,ExcelA4Layout.rowHeight(row,widths,studentNameColumns: {selected.indexOf(studentNameIndex)}));
        }
      }
      final bytes=book.encode();
      if(bytes==null||bytes.isEmpty)throw StateError('تعذر إنشاء ملف Excel.');
      final now=DateTime.now();
      final stamp=now.year.toString()+now.month.toString().padLeft(2,'0')+
        now.day.toString().padLeft(2,'0')+'_'
        +now.hour.toString().padLeft(2,'0')+now.minute.toString().padLeft(2,'0');
      final saved=await EmisFileStorage.saveBytes(
        dialogTitle:'اختر مكان حفظ ملف Excel التجريبي',
        fileName:prefix+'_'+stamp+'.xlsx',bytes:EmisFileStorage.ensureRtlWorkbook(bytes));
      if(saved==null||saved.trim().isEmpty){_toast('تم إلغاء عملية الحفظ.');}
      else {_toast('تم حفظ ملف Excel التجريبي بنجاح.');}
    } catch(e) { _toast('تعذر تصدير ملف Excel: '+e.toString(),error:true); }
    finally { if(mounted)setState(()=>_exporting=false); }
  }

  Future<void> _exportStudents() async {
    final fields = studentExportGroups.values.expand((f) => f).toList();
    const legacy = <String,String>{
      'id':'الرقم التعريفي', 'guardian':'اسم ولي الأمر',
      'nationalId':'رقم الهوية', 'phone':'رقم الهاتف', 'birth':'تاريخ الميلاد',
      'address':'العنوان', 'isCoveredBySocialWelfare':'الرعاية الاجتماعية',
      'economicLevel':'المستوى المعيشي',
    };
    final chosen = <String>{'id','guardian','gender','stageId','classRoomId','birth'};
    var mergeName = false;
    Set<String> available() => {...legacy.keys, ...fields.where((f) => !mergeName || !studentExportNameKeys.contains(f.key)).map((f) => f.key)};
    final yes = await showDialog<bool>(context:context,builder:(dialog)=>StatefulBuilder(
      builder:(context,refresh)=>AlertDialog(
        title:const Text('اختيار حقول كشف الطلاب'),
        content:SizedBox(width:480,child:SingleChildScrollView(child:Column(
          mainAxisSize:MainAxisSize.min,children:[
            const Text('البيانات تجريبية محلية. الحقول غير المسجلة تبقى فارغة.'),
            SwitchListTile(title: const Text('دمج الاسم الرباعي واللقب'),
              subtitle: const Text('عمود واحد دون تكرار أجزاء الاسم'),
              value: mergeName, onChanged: (v) => refresh(() {
                final all = available().every(chosen.contains);
                mergeName = v;
                if (all) chosen.addAll(available());
              })),
            FilledButton.icon(onPressed: () => refresh(() => chosen.addAll(available())),
              icon: const Icon(Icons.select_all), label: const Text('اختيار جميع الحقول')),
            OutlinedButton.icon(onPressed: () => refresh(chosen.clear),
              icon: const Icon(Icons.deselect), label: const Text('إلغاء تحديد جميع الحقول')),
            Text('${available().where(chosen.contains).length} / ${available().length} حقل محدد'),
            for(final e in legacy.entries) CheckboxListTile(title:Text(e.value),value:chosen.contains(e.key),
              onChanged:(v)=>refresh((){if(v==true){chosen.add(e.key);}else{chosen.remove(e.key);}})),
            for(final group in studentExportGroups.entries) ExpansionTile(title:Text(group.key),
              children:[for(final f in group.value.where((f) => available().contains(f.key))) CheckboxListTile(title:Text(f.label),value:chosen.contains(f.key),
                onChanged:(v)=>refresh((){if(v==true){chosen.add(f.key);}else{chosen.remove(f.key);}}))]),
          ],
        ))),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialog,false),child:const Text('إلغاء')),
          FilledButton(onPressed:()=>Navigator.pop(dialog,true),child:const Text('تصدير Excel'))],
      ),
    ));
    if(yes!=true||!mounted)return;
    final extras=selectedStudentExportFields(chosen, mergeName: mergeName);
    final selectedLegacy=legacy.entries.where((e)=>chosen.contains(e.key)).toList();
    String value(Map<String,String> s,String key) {
      const aliases=<String,String>{
        'name':'firstName','dateOfBirth':'birth','stageId':'stage','classRoomId':'room',
        'identification.idNumber':'nationalId','fatherIdentification.idNumber':'fatherNationalId',
        'fatherIdentification.idType':'fatherIdType',
        'geo.0':'addressCountry','geo.1':'addressGovernorate','geo.2':'addressDistrict','geo.3':'addressTown',
      };
      return s[aliases[key]??key]??'';
    }
    await _exportExcel(title:'كشف الطلاب - بيانات تجريبية',records:_active,
      columns:['ت',mergeName ? 'الاسم الرباعي واللقب' : 'اسم الطالب',...selectedLegacy.map((e)=>e.value),...extras.map((f)=>f.label)],
      values:(s)=>[(_active.indexOf(s)+1).toString(),mergeName ? mergedStudentExportName(s, guest:true) : _studentDisplayName(s),
        ...selectedLegacy.map((e)=>s[e.key]??''),...extras.map((f)=>value(s,f.key))],
      prefix:'guest_students');
  }
  Future<void> _exportStaff(bool isTeacher) async {
    if (!mounted || _exporting) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => StaffExcelExportScreen(
        isTeacher: isTeacher, schoolName: 'مدرسة تجريبية',
        guestRecords: isTeacher ? _activeTeachers : _activeEmployees,
      ),
    ));
  }

  Future<void> _exportTeachers() => _exportStaff(true);

  Future<void> _exportPdf({
    required String title,
    required List<Map<String,String>> records,
    required List<String> columns,
    required List<String> Function(Map<String,String>) values,
    required String prefix,
  }) async {
    if (_exporting) return;
    if (records.isEmpty) {
      _toast('لا توجد سجلات لتصديرها.', error: true);
      return;
    }
    setState(() => _exporting = true);
    try {
      // Render Arabic with Flutter's native text engine, then embed each
      // page as a high-resolution image. This keeps shaping correct and
      // avoids downloading fonts at runtime.
      const pageWidth = 595.0;
      const pageHeight = 842.0;
      const scale = 2.5;
      final designedDocument = prefix == 'guest_letter' || prefix.startsWith('guest_student_card') || prefix == 'guest_appreciation';
      final recordHeight = 58.0 + columns.length * 27.0;
      final perPage = designedDocument ? 1 : ((pageHeight - 150.0) / recordHeight).floor().clamp(1, 4);
      final document = pw.Document();

      void drawText(
        Canvas canvas,
        String text,
        double x,
        double y,
        double width, {
        double fontSize = 11,
        Color color = const Color(0xFF1F2937),
        FontWeight weight = FontWeight.normal,
        TextAlign align = TextAlign.right,
        int maxLines = 2,
      }) {
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: TextStyle(fontFamily: 'Cairo', fontSize: fontSize, color: color, fontWeight: weight),
          ),
          textDirection: TextDirection.rtl,
          textAlign: align,
          maxLines: maxLines,
          ellipsis: '…',
        );
        painter.layout(maxWidth: width);
        painter.paint(canvas, Offset(x, y));
      }

      final totalPages = (records.length / perPage).ceil();
      for (var pageIndex = 0; pageIndex < totalPages; pageIndex++) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.scale(scale);
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, pageWidth, pageHeight),
          Paint()..color = const Color(0xFFF8FAFC),
        );
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, pageWidth, 92),
          Paint()..color = const Color(0xFF1E3A8A),
        );
        drawText(canvas, title, 28, 22, pageWidth - 56,
            fontSize: 23, color: const Color(0xFFFFFFFF), weight: FontWeight.bold);
        drawText(canvas, 'بيانات تجريبية محلية', 28, 58, pageWidth - 56,
            fontSize: 12, color: const Color(0xFFDBEAFE));
        var y = 112.0;
        final start = pageIndex * perPage;
        final end = (start + perPage < records.length) ? start + perPage : records.length;
        for (var recordIndex = start; recordIndex < end; recordIndex++) {
          final record = records[recordIndex];
          final row = values(record);
          if (prefix == 'guest_letter') {
            final frame = RRect.fromRectAndRadius(
              const Rect.fromLTWH(20, 18, pageWidth - 40, pageHeight - 55),
              const Radius.circular(5),
            );
            canvas.drawRRect(frame, Paint()..color = const Color(0xFFFFFFFF));
            canvas.drawRRect(frame, Paint()..color = const Color(0xFF17365D)..style = PaintingStyle.stroke..strokeWidth = 2);
            drawText(canvas, 'إدارة المدرسة التجريبية', 45, 42, pageWidth - 90, fontSize: 19, color: const Color(0xFF17365D), weight: FontWeight.bold);
            drawText(canvas, 'كتاب رسمي تجريبي', 45, 76, pageWidth - 90, fontSize: 16, color: const Color(0xFF9A7425), weight: FontWeight.bold, align: TextAlign.center);
            canvas.drawLine(const Offset(45, 108), const Offset(pageWidth - 45, 108), Paint()..color = const Color(0xFF9A7425)..strokeWidth = 1.5);
            drawText(canvas, 'العدد: ${record['number'] ?? ''}', 45, 128, 220, fontSize: 12);
            drawText(canvas, 'التاريخ: ${record['date'] ?? ''}', pageWidth - 260, 128, 215, fontSize: 12);
            drawText(canvas, 'إلى / ${record['recipient'] ?? ''}', 45, 190, pageWidth - 90, fontSize: 16, weight: FontWeight.bold);
            drawText(canvas, 'الموضوع: ${record['type'] ?? 'كتاب رسمي'}', 45, 230, pageWidth - 90, fontSize: 14, weight: FontWeight.bold);
            drawText(canvas, record['body'] ?? '', 55, 285, pageWidth - 110, fontSize: 14, maxLines: 16);
            drawText(canvas, 'مع التقدير...', 55, 610, pageWidth - 110, fontSize: 14, weight: FontWeight.bold);
            drawText(canvas, 'مدير المدرسة', 65, 700, 210, fontSize: 13, weight: FontWeight.bold, align: TextAlign.center);
            drawText(canvas, 'التوقيع والختم', pageWidth - 275, 700, 210, fontSize: 12, align: TextAlign.center);
            drawText(canvas, 'نموذج تجريبي غير صادر عن جهة رسمية', 45, 770, pageWidth - 90, fontSize: 10, color: const Color(0xFF64748B), align: TextAlign.center);
          } else if (prefix.startsWith('guest_student_card')) {
            final official = title.contains('رسمي');
            final minimal = title.contains('بسيط');
            final accent = title.contains('أخضر') ? const Color(0xFF087C68) : title.contains('ذهبي') ? const Color(0xFF9A7425) : const Color(0xFF123A70);
            final ground = minimal ? const Color(0xFFFFFFFF) : official ? const Color(0xFFF4F5F7) : const Color(0xFFEAF1F7);
            final frame = RRect.fromRectAndRadius(const Rect.fromLTWH(24, 35, pageWidth - 48, pageHeight - 90), const Radius.circular(22));
            canvas.drawRRect(frame, Paint()..color = ground);
            canvas.drawRRect(frame, Paint()..color = accent..style = PaintingStyle.stroke..strokeWidth = official ? 3 : 1.5);
            canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(24, 35, pageWidth - 48, 150), const Radius.circular(22)), Paint()..color = accent);
            drawText(canvas, 'بطاقة معلومات الطالب', 45, 66, pageWidth - 90, fontSize: 21, color: const Color(0xFFFFFFFF), weight: FontWeight.bold, align: TextAlign.center);
            final nameIndex = columns.indexWhere((v) => v == 'اسم الطالب');
            final studentName = nameIndex >= 0 && nameIndex < row.length ? row[nameIndex] : (record['name'] ?? 'طالب');
            drawText(canvas, studentName, 50, 220, pageWidth - 100, fontSize: 22, color: accent, weight: FontWeight.bold, align: TextAlign.center);
            var cardY = 285.0;
            for (var i = 0; i < columns.length; i++) {
              if (i == nameIndex) continue;
              final value = i < row.length ? row[i] : '';
              final line = RRect.fromRectAndRadius(Rect.fromLTWH(55, cardY, pageWidth - 110, 48), const Radius.circular(10));
              canvas.drawRRect(line, Paint()..color = const Color(0xFFFFFFFF));
              canvas.drawRRect(line, Paint()..color = accent.withOpacity(.18)..style = PaintingStyle.stroke);
              drawText(canvas, columns[i] + ': ' + value, 70, cardY + 14, pageWidth - 140, fontSize: 12, color: const Color(0xFF1F2937));
              cardY += 58;
            }
            drawText(canvas, 'بيانات تجريبية محلية • غير صالحة كوثيقة رسمية', 45, 770, pageWidth - 90, fontSize: 10, color: const Color(0xFF64748B), align: TextAlign.center);
          } else if (prefix == 'guest_appreciation') {
            final frame = RRect.fromRectAndRadius(const Rect.fromLTWH(22, 25, pageWidth - 44, pageHeight - 70), const Radius.circular(18));
            canvas.drawRRect(frame, Paint()..color = const Color(0xFFFFFDF5));
            canvas.drawRRect(frame, Paint()..color = const Color(0xFFB68B32)..style = PaintingStyle.stroke..strokeWidth = 4);
            drawText(canvas, 'شهادة شكر وتقدير', 50, 100, pageWidth - 100, fontSize: 30, color: const Color(0xFF8A6723), weight: FontWeight.bold, align: TextAlign.center);
            drawText(canvas, 'تتقدم إدارة المدرسة التجريبية بالشكر والتقدير إلى', 50, 210, pageWidth - 100, fontSize: 17, align: TextAlign.center);
            drawText(canvas, record['name'] ?? '', 50, 285, pageWidth - 100, fontSize: 25, color: const Color(0xFF17365D), weight: FontWeight.bold, align: TextAlign.center);
            drawText(canvas, record['reason'] ?? 'تقديراً لجهوده وتميزه', 70, 390, pageWidth - 140, fontSize: 16, maxLines: 4, align: TextAlign.center);
            drawText(canvas, 'مدير المدرسة / ${record['principal'] ?? ''}', 60, 650, pageWidth - 120, fontSize: 14, weight: FontWeight.bold, align: TextAlign.center);
            drawText(canvas, 'شهادة تجريبية محلية', 50, 760, pageWidth - 100, fontSize: 11, color: const Color(0xFF64748B), align: TextAlign.center);
          } else {
            final cardHeight = recordHeight - 8;
            final rect = RRect.fromRectAndRadius(Rect.fromLTWH(24, y, pageWidth - 48, cardHeight), const Radius.circular(12));
            canvas.drawRRect(rect, Paint()..color = const Color(0xFFFFFFFF));
            canvas.drawRRect(rect, Paint()..color = const Color(0xFFE2E8F0)..style = PaintingStyle.stroke..strokeWidth = 1);
            final headingIndex = columns.indexWhere((c) => c == 'اسم الطالب' || c == 'اسم المعلم');
            final heading = headingIndex >= 0 && headingIndex < row.length ? row[headingIndex] : 'السجل ' + (recordIndex + 1).toString();
            drawText(canvas, heading, 38, y + 10, pageWidth - 76, fontSize: 15, color: const Color(0xFF1D4ED8), weight: FontWeight.bold);
            var lineY = y + 39;
            for (var columnIndex = 0; columnIndex < columns.length; columnIndex++) {
              if (columnIndex == headingIndex) continue;
              final value = columnIndex < row.length ? row[columnIndex] : '';
              drawText(canvas, columns[columnIndex] + ': ' + value, 38, lineY, pageWidth - 76, fontSize: 10);
              lineY += 25;
            }
            y += recordHeight;
          }
        }
        drawText(canvas,
            'صفحة ' + (pageIndex + 1).toString() + ' من ' + totalPages.toString(),
            24, pageHeight - 35, pageWidth - 48,
            fontSize: 10, color: const Color(0xFF64748B), align: TextAlign.center);
        final picture = recorder.endRecording();
        final rendered = await picture.toImage(
          (pageWidth * scale).round(),
          (pageHeight * scale).round(),
        );
        final png = await rendered.toByteData(format: ui.ImageByteFormat.png);
        rendered.dispose();
        if (png == null) throw StateError('تعذر تجهيز صفحة PDF.');
        final imageBytes = Uint8List.fromList(
          png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        );
        document.addPage(pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: pw.EdgeInsets.zero,
          build: (context) => pw.Center(
            child: pw.Image(pw.MemoryImage(imageBytes), fit: pw.BoxFit.contain),
          ),
        ));
      }

      final pdfBytes = await document.save();
      if (pdfBytes.isEmpty) throw StateError('تم إنشاء ملف PDF فارغ.');
      final now = DateTime.now();
      final stamp = now.year.toString() + now.month.toString().padLeft(2, '0') +
          now.day.toString().padLeft(2, '0') + '_' +
          now.hour.toString().padLeft(2, '0') + now.minute.toString().padLeft(2, '0');
      final saved = await EmisFileStorage.saveBytes(
        dialogTitle: 'اختر مكان حفظ ملف PDF التجريبي',
        fileName: prefix + '_' + stamp + '.pdf',
        bytes: pdfBytes,
      );
      if (saved == null || saved.trim().isEmpty) {
        _toast('تم إلغاء عملية الحفظ.');
      } else {
        _toast('تم حفظ ملف PDF التجريبي بنجاح.');
      }
    } catch (e) {
      _toast('تعذر تصدير ملف PDF: ' + e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _showStudent(Map<String,String> s) {
    showModalBottomSheet<void>(context:context,isScrollControlled:true,
      backgroundColor:const Color(0xFF141829),
      shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(24))),
      builder:(sheetContext)=>SafeArea(child:Padding(
        padding:const EdgeInsets.fromLTRB(22,18,22,28),
        child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Center(child:_guestAvatar(s,const Color(0xFF1E3A8A),radius:32)),
          const SizedBox(height:10),
          Text(_studentDisplayName(s),textAlign:TextAlign.center,style:const TextStyle(fontFamily: 'Cairo', color:Colors.white,fontSize:19,fontWeight:FontWeight.bold)),
          const SizedBox(height:18),
          _detail('الرقم التعريفي',s['id']!),_detail('الجنس',s['gender']!),
          _detail('الصف',s['stage']!),_detail('الشعبة',s['room']!),
          _detail('اسم ولي الأمر',_studentGuardianName(s)),_detail('تاريخ الميلاد',s['birth']!),
          const SizedBox(height:14),
          OutlinedButton.icon(onPressed:(){Navigator.pop(sheetContext);_editRecord('student',existing:s);},
            icon:const Icon(Icons.edit_outlined),label:const Text('تعديل بيانات الطالب')),
          OutlinedButton.icon(onPressed:(){Navigator.pop(sheetContext);_showAppreciation(s);},
            icon:const Icon(Icons.workspace_premium_rounded),label:const Text('معاينة بطاقة شكر وتقدير')),
          TextButton.icon(onPressed:(){Navigator.pop(sheetContext);_archiveStudent(s);},
            icon:const Icon(Icons.archive_outlined),label:const Text('أرشفة السجل التجريبي')),
        ]),
      )));
  }

  Widget _detail(String label,String value)=>Padding(
    padding:const EdgeInsets.symmetric(vertical:6),
    child:Row(children:[
      Expanded(child:Text(label,style:const TextStyle(fontFamily: 'Cairo', color:Colors.white60))),
      Expanded(child:Text(value,textAlign:TextAlign.left,style:const TextStyle(fontFamily: 'Cairo', color:Colors.white,fontWeight:FontWeight.w600))),
    ]));

  void _showAppreciation(Map<String,String> s) {
    showDialog<void>(context:context,builder:(context)=>AlertDialog(
      backgroundColor:const Color(0xFF172554),
      title:const Text('شهادة شكر وتقدير',textAlign:TextAlign.center,style:TextStyle(fontFamily: 'Cairo', color:Color(0xFFFDE68A))),
      content:Container(padding:const EdgeInsets.all(18),
        decoration:BoxDecoration(border:Border.all(color:const Color(0xFFFDE68A),width:1.4),borderRadius:BorderRadius.circular(12)),
        child:Column(mainAxisSize:MainAxisSize.min,children:[
          const Icon(Icons.stars_rounded,color:Color(0xFFFDE68A),size:42),
          const SizedBox(height:12),
          const Text('تتقدم إدارة المدرسة بالشكر والتقدير إلى',textAlign:TextAlign.center,style:TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF))),
          const SizedBox(height:12),
          Text(_studentDisplayName(s),textAlign:TextAlign.center,style:const TextStyle(fontFamily: 'Cairo', color:Colors.white,fontSize:18,fontWeight:FontWeight.bold)),
          const SizedBox(height:12),
          const Text('تقديراً للتميز والاجتهاد وحسن الأداء، مع تمنياتنا بدوام النجاح والتوفيق.',textAlign:TextAlign.center,style:TextStyle(fontFamily: 'Cairo', color:Colors.white,height:1.7)),
        ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إغلاق'))]));
  }

  Widget _stat(String title,String value,IconData icon,Color color)=>Expanded(child:Container(
    padding:const EdgeInsets.all(13),
    decoration:BoxDecoration(color:const Color(0xFF141829),borderRadius:BorderRadius.circular(15),border:Border.all(color:Color(0x668A55F7))),
    child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Icon(icon,color:color),const SizedBox(height:9),
      Text(value,style:const TextStyle(fontFamily: 'Cairo', color:Colors.white,fontSize:22,fontWeight:FontWeight.bold)),
      Text(title,style:const TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF),fontSize:12)),
    ])));

  Widget _feature(String title,String subtitle,IconData icon,Color color,VoidCallback action)=>Card(
    color:const Color(0xFF141829),
    child:ListTile(onTap:action,leading:Icon(icon,color:color,size:27),
      title:Text(title,style:const TextStyle(fontFamily: 'Cairo', color:Colors.white,fontWeight:FontWeight.bold)),
      subtitle:Text(subtitle,style:const TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF),fontSize:12)),
      trailing:const Icon(Icons.chevron_left_rounded,color:Color(0xFFD9DFEF))));

  Widget _overview()=>ListView(padding:const EdgeInsets.all(16),children:[
    Container(padding:const EdgeInsets.all(15),
      decoration:BoxDecoration(color:const Color(0xFF172554),borderRadius:BorderRadius.circular(15)),
      child:const Row(children:[
        Icon(Icons.science_rounded,color:Color(0xFF93C5FD),size:28),SizedBox(width:12),
        Expanded(child:Text('هذه بيئة تجريبية تعمل ببيانات افتراضية محلية. لا يتم الاتصال بنظام EMIS أو تعديل أي سجلات حقيقية.',
          style:TextStyle(fontFamily: 'Cairo', color:Colors.white,height:1.6,fontSize:12))),
      ])),
    const SizedBox(height:15),
    Row(children:[
      _stat('الطلاب',_active.length.toString(),Icons.groups_rounded,const Color(0xFF38BDF8)),
      const SizedBox(width:9),_stat('المعلمون',_activeTeachers.length.toString(),Icons.co_present_rounded,const Color(0xFFA78BFA)),
      const SizedBox(width:9),_stat('الموظفون',_activeEmployees.length.toString(),Icons.badge_rounded,const Color(0xFF34D399)),
    ]),
    const SizedBox(height:22),
    const Text('استعراض الوظائف',style:TextStyle(fontFamily: 'Cairo', color:Colors.white,fontSize:17,fontWeight:FontWeight.bold)),
    const SizedBox(height:9),
    _feature('بيانات الطلاب','استعراض وإضافة وتعديل وأرشفة الطلاب',Icons.school_rounded,const Color(0xFF38BDF8),()=>setState(()=>_section=1)),
    _feature('إدارة الشعب','إضافة الشعب وتعيين مرشد وتوزيع المعلمين على المواد تجريبياً',Icons.meeting_room_rounded,const Color(0xFF38BDF8),()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>ClassroomManagementScreen.guest(students:_active,teachers:_activeTeachers)))),
    _feature('بيانات المعلمين','إضافة وتعديل وأرشفة سجلات المعلمين',Icons.co_present_rounded,const Color(0xFFA78BFA),()=>setState(()=>_section=2)),
    _feature('بيانات الموظفين','إضافة وتعديل وأرشفة سجلات الموظفين',Icons.badge_rounded,const Color(0xFF34D399),()=>setState(()=>_section=3)),
    _feature('إدارة الدرجات','إدخال درجات الطلاب حسب الصف والمادة والفصل الدراسي',Icons.grade_rounded,const Color(0xFFFBBF24),()=>setState(()=>_section=6)),
    _feature('الغياب والبطاقات والتقارير','تسجيل غياب الطلاب ومعاينة البطاقة وإصدار التقارير',Icons.assessment_rounded,const Color(0xFF60A5FA),()=>setState(()=>_section=7)),
    _feature('بطاقة معلومات الطالب','معاينة بيانات طالب تجريبي',Icons.badge_rounded,const Color(0xFF34D399),()=>_active.isEmpty?_toast('لا توجد سجلات نشطة للمعاينة.'): _showStudent(_active.first)),
    _feature('الشكر والتقدير','معاينة شهادة باسم طالب تجريبي',Icons.workspace_premium_rounded,const Color(0xFFFBBF24),()=>_active.isEmpty?_toast('لا توجد سجلات نشطة للمعاينة.'): _showAppreciation(_active.first)),
    _feature('الأدوات الذكية للطلاب','تدقيق البيانات وتوزيع الطلاب والنقل بين المراحل ومعالجة أرقام الهوية',Icons.auto_awesome_rounded,const Color(0xFFA78BFA),()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>GuestAdvancedToolsScreen(students:_active,onSave:_saveRecords,onExportExcel:_exportExcel)))),
    _feature('إضافة الصور جماعياً','التقاط صور الطلاب والمعلمين والموظفين أو استيرادها دفعة واحدة',Icons.photo_library_rounded,const Color(0xFF38BDF8),()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>GuestGroupPhotosScreen(students:_active,teachers:_activeTeachers,employees:_activeEmployees,onSaveRecords:_saveRecords)))),
    _feature('الأرشيف التجريبي','أرشفة السجلات واستعادتها محلياً',Icons.inventory_2_rounded,const Color(0xFFFB923C),()=>setState(()=>_section=4)),
    _feature('الإداريات والأدوات','تصدير الكشوفات وتجربة سجل الحضور',Icons.admin_panel_settings_rounded,const Color(0xFF22D3EE),()=>setState(()=>_section=5)),
    _feature('المخاطبات والانتقالات والمواد','الكتب والبطاقات والشهادات والانتقالات والمواد الاختيارية وأدوات الموظفين',Icons.folder_special_rounded,const Color(0xFF38BDF8),()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>GuestAdministrationScreen(students:_active,teachers:_activeTeachers,employees:_activeEmployees,onExportExcel:_exportExcel,onExportPdf:_exportPdf)))),
  ]);

  Widget _guestAvatar(Map<String,String> record, Color color, {double radius=20}) {
    final path=record['photoPath']??'';
    final file=path.isEmpty?null:File(path);
    final present=file!=null&&file.existsSync();
    return CircleAvatar(radius:radius,backgroundColor:color,
      foregroundImage:present?FileImage(file):null,
      child:const Icon(Icons.person,color:Colors.white));
  }

  Widget _studentList()=>Column(children:[
    Padding(padding:const EdgeInsets.fromLTRB(14,12,14,0),child:Align(alignment:Alignment.centerRight,child:FilledButton.icon(onPressed:()=>_editRecord('student'),icon:const Icon(Icons.person_add_alt_1),label:const Text('إضافة طالب')))),
    Padding(padding:const EdgeInsets.all(14),child:TextField(
      onChanged:(v)=>setState(()=>_search=v),style:const TextStyle(fontFamily: 'Cairo', color:Colors.white),
      decoration:InputDecoration(hintText:'ابحث باسم الطالب أو رقمه',hintStyle:const TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF)),
        prefixIcon:const Icon(Icons.search_rounded,color:Color(0xFFD9DFEF)),filled:true,fillColor:const Color(0xFF141829),
        border:OutlineInputBorder(borderRadius:BorderRadius.circular(14),borderSide:BorderSide.none)))),
    Expanded(child:_filtered.isEmpty?const Center(child:Text('لا توجد نتائج مطابقة.',style:TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF)))):
      ListView.builder(itemCount:_filtered.length,itemBuilder:(context,i){
        final s=_filtered[i];
        return ListTile(leading:_guestAvatar(s,const Color(0xFF1E3A8A)),
          title:Text(_studentDisplayName(s),style:const TextStyle(fontFamily: 'Cairo', color:Colors.white,fontWeight:FontWeight.w700)),
          subtitle:Text(s['stage']!+' • '+s['room']!,style:const TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF),fontSize:12)),
          trailing:const Icon(Icons.chevron_left_rounded,color:Color(0xFFD9DFEF)),onTap:()=>_showStudent(s));
      })),
  ]);

  Widget _teacherList()=>Column(children:[
    Padding(padding:const EdgeInsets.all(12),child:Align(alignment:Alignment.centerRight,child:FilledButton.icon(onPressed:()=>_editRecord('teacher'),icon:const Icon(Icons.person_add_alt_1),label:const Text('إضافة معلم')))),
    Expanded(child:ListView(children:_activeTeachers.map((t)=>Card(color:const Color(0xFF141829),child:ListTile(
      leading:_guestAvatar(t,const Color(0xFF312E81)),
      title:Text(t['name']!,style:const TextStyle(fontFamily: 'Cairo', color:Colors.white,fontWeight:FontWeight.w700)),
      subtitle:Text(t['specialty']??'',style:const TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF))),
      trailing:const Icon(Icons.chevron_left,color:Color(0xFFD9DFEF)),onTap:()=>_showStaff('teacher',t)))).toList()))
  ]);

  Widget _employeeList()=>Column(children:[
    Padding(padding:const EdgeInsets.all(12),child:Align(alignment:Alignment.centerRight,child:FilledButton.icon(onPressed:()=>_editRecord('employee'),icon:const Icon(Icons.person_add_alt_1),label:const Text('إضافة موظف')))),
    Expanded(child:ListView(children:_activeEmployees.map((e)=>Card(color:const Color(0xFF141829),child:ListTile(
      leading:_guestAvatar(e,const Color(0xFF064E3B)),
      title:Text(e['name']!,style:const TextStyle(fontFamily: 'Cairo', color:Colors.white,fontWeight:FontWeight.w700)),
      subtitle:Text((e['position']??'')+' • '+(e['department']??''),style:const TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF))),
      trailing:const Icon(Icons.chevron_left,color:Color(0xFFD9DFEF)),onTap:()=>_showStaff('employee',e)))).toList()))
  ]);

  Widget _archiveList() {
    final records=<Map<String,dynamic>>[
      ..._archive.map((e)=>{'kind':'student','record':e}),
      ..._teachers.where((e)=>_archivedTeachers.contains(e['id'])).map((e)=>{'kind':'teacher','record':e}),
      ..._employees.where((e)=>_archivedEmployees.contains(e['id'])).map((e)=>{'kind':'employee','record':e}),
    ];
    if(records.isEmpty) return const Center(child:Text('لا توجد سجلات مؤرشفة حتى الآن.',style:TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF))));
    return ListView.builder(itemCount:records.length,itemBuilder:(context,i){
      final kind=records[i]['kind'] as String;
      final record=records[i]['record'] as Map<String,String>;
      final type=kind=='student'?'طالب':kind=='teacher'?'معلم':'موظف';
      final detail=kind=='student'?(record['stage']??'')+' • '+(record['room']??''):kind=='teacher'?(record['specialty']??''):(record['position']??'');
      return Card(color:const Color(0xFF141829),child:ListTile(
        leading:const Icon(Icons.archive_rounded,color:Color(0xFFFB923C)),
        title:Text((record['name']??'')+' • '+type,style:const TextStyle(fontFamily: 'Cairo', color:Colors.white)),
        subtitle:Text(detail,style:const TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF))),
        trailing:IconButton(tooltip:'استعادة السجل',icon:const Icon(Icons.unarchive_rounded,color:Color(0xFF34D399)),
          onPressed:()=>_restoreAny(kind,record))));
    });
  }

  Widget _administration()=>ListView(padding:const EdgeInsets.all(16),children:[
    _feature('فتح الأدوات الإدارية المتقدمة','المخاطبات والكتب والبطاقات والشهادات والانتقالات والمواد الاختيارية وأدوات المعلمين والموظفين',Icons.folder_special_rounded,const Color(0xFF38BDF8),()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>GuestAdministrationScreen(students:_active,teachers:_activeTeachers,employees:_activeEmployees,onExportExcel:_exportExcel,onExportPdf:_exportPdf)))),
    const Text('التصدير التجريبي',style:TextStyle(fontFamily: 'Cairo', color:Colors.white,fontSize:17,fontWeight:FontWeight.bold)),
    const SizedBox(height:10),
    _feature('تصدير كشف الطلاب إلى Excel','إنشاء ملف فعلي من السجلات التجريبية النشطة',Icons.table_view_rounded,const Color(0xFF34D399),_exportStudents),
    _feature('تصدير كشف الطلاب إلى PDF','حفظ كشف الطلاب بتنسيق عربي واضح',Icons.picture_as_pdf_rounded,const Color(0xFFFB7185),()=>_exportPdf(
      title:'كشف الطلاب', records:_active,
      columns:const ['ت','الرقم التعريفي','اسم الطالب','الجنس','الصف','الشعبة','اسم ولي الأمر','تاريخ الميلاد'],
      values:(s)=>[(_active.indexOf(s)+1).toString(),s['id']!,_studentDisplayName(s),s['gender']!,s['stage']!,s['room']!,_studentGuardianName(s),s['birth']!],
      prefix:'guest_students')),
    _feature('تصدير كشف المعلمين إلى Excel','إنشاء ملف فعلي من قائمة المعلمين التجريبية',Icons.file_download_rounded,const Color(0xFF38BDF8),_exportTeachers),
    _feature('تصدير كشف الموظفين إلى Excel','اختيار الحقول وتصدير السجلات التجريبية',Icons.file_download_rounded,const Color(0xFF34D399),()=>_exportStaff(false)),
    _feature('تصدير كشف الموظفين إلى PDF','حفظ كشف الموظفين بتنسيق عربي واضح',Icons.picture_as_pdf_rounded,const Color(0xFFFB7185),()=>_exportPdf(
      title:'كشف الموظفين',records:_activeEmployees,columns:const ['ت','الرقم التعريفي','اسم الموظف','العنوان الوظيفي','القسم','الهاتف'],
      values:(e)=>[(_activeEmployees.indexOf(e)+1).toString(),e['id']!,e['name']!,e['position']!,e['department']!,e['phone']!],prefix:'guest_employees')),
    _feature('تصدير كشف المعلمين إلى PDF','حفظ كشف المعلمين بتنسيق عربي واضح',Icons.picture_as_pdf_rounded,const Color(0xFFFB7185),()=>_exportPdf(
      title:'كشف المعلمين', records:_activeTeachers,
      columns:const ['ت','الرقم التعريفي','اسم المعلم','الاختصاص'],
      values:(s)=>[(_activeTeachers.indexOf(s)+1).toString(),s['id']!,s['name']!,s['specialty']!],
      prefix:'guest_teachers')),
    const SizedBox(height:18),
    const Text('الحضور اليومي التجريبي',style:TextStyle(fontFamily: 'Cairo', color:Colors.white,fontSize:17,fontWeight:FontWeight.bold)),
    const SizedBox(height:6),
    const Text('غيّر حالة الحضور واحفظها محلياً على هذا الجهاز.',style:TextStyle(fontFamily: 'Cairo', color:Color(0xFFD9DFEF),fontSize:12)),
    const SizedBox(height:8),
    ..._activeTeachers.map((t){
      final present=_attendance[t['id']]??false;
      return Card(color:const Color(0xFF141829),child:SwitchListTile(
        value:present,activeColor:const Color(0xFF34D399),
        title:Text(t['name']!,style:const TextStyle(fontFamily: 'Cairo', color:Colors.white)),
        subtitle:Text(present?'حاضر':'غير محدد',style:TextStyle(fontFamily: 'Cairo', color:present?const Color(0xFF34D399):Color(0xFFD9DFEF))),
        onChanged:(v)=>_setAttendance(t['id']!,v)));
    }),
    const SizedBox(height:10),
    OutlinedButton.icon(
      onPressed:_exporting?null:()=>_exportExcel(
        title:'سجل الحضور - بيانات تجريبية',records:_activeTeachers,
        columns:const ['ت','اسم المعلم','الاختصاص','الحالة'],
        values:(t)=>[(_activeTeachers.indexOf(t)+1).toString(),t['name']!,t['specialty']!,(_attendance[t['id']]??false)?'حاضر':'غير محدد'],
        prefix:'guest_attendance'),
      icon:const Icon(Icons.download_rounded),label:const Text('تصدير سجل الحضور إلى Excel')),
    const SizedBox(height:8),
    OutlinedButton.icon(
      onPressed:_exporting?null:()=>_exportPdf(
        title:'سجل الحضور', records:_activeTeachers,
        columns:const ['ت','اسم المعلم','الاختصاص','الحالة'],
        values:(t)=>[(_teachers.indexOf(t)+1).toString(),t['name']!,t['specialty']!,(_attendance[t['id']]??false)?'حاضر':'غير محدد'],
        prefix:'guest_attendance'),
      icon:const Icon(Icons.picture_as_pdf_rounded),
      label:const Text('تصدير سجل الحضور إلى PDF')),
    if(_exporting)const LinearProgressIndicator(),
  ]);

  @override
  void dispose() {
    _guestVoiceSubscription?.cancel();
    if (_guestVoiceSessionId != null) {
      unawaited(GoogleSpeechService.cancelListening());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _guestVoiceSubscription ??= GoogleSpeechService.events.listen(
      _handleGuestVoiceEvent,
      onError: (Object error) {
        if (mounted) _toast('تعذر تشغيل خدمة الإدخال الصوتي: $error', error: true);
      },
    );
    const titles=['نظرة عامة','الطلاب','المعلمون','الموظفون','الأرشيف','الإداريات','الدرجات','الغياب والبطاقات والتقارير'];
    return EmisPageScaffold(forceDark: true, 
      backgroundColor:const Color(0xFF070913),
      appBar:EmisPageAppBar(icon: Icons.science_rounded, forceDark: true, backgroundColor:const Color(0xFF141829),foregroundColor:Colors.white,
        title:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Text('البيئة التجريبية',style:TextStyle(fontFamily: 'Cairo', fontSize:16,fontWeight:FontWeight.bold)),
          Text(titles[_section],style:const TextStyle(fontFamily: 'Cairo', fontSize:12,color:Color(0xFFD9DFEF))),
        ])),
      body:_loading?const Center(child:CircularProgressIndicator()):
        IndexedStack(index:_section,children:[_overview(),_studentList(),_teacherList(),_employeeList(),_archiveList(),_administration(),GuestGradesScreen(students:_active),GuestSchoolToolsScreen(students:_active,onExportExcel:_exportExcel,onExportPdf:_exportPdf)]),
      bottomNavigationBar:NavigationBar(
        backgroundColor:const Color(0xFF141829),indicatorColor:const Color(0xFF7E22CE),
        selectedIndex:_section,onDestinationSelected:(i)=>setState(()=>_section=i),
        destinations:const [
          NavigationDestination(icon:Icon(Icons.dashboard_rounded),label:'الرئيسية'),
          NavigationDestination(icon:Icon(Icons.groups_rounded),label:'الطلاب'),
          NavigationDestination(icon:Icon(Icons.co_present_rounded),label:'المعلمون'),
          NavigationDestination(icon:Icon(Icons.badge_rounded),label:'الموظفون'),
          NavigationDestination(icon:Icon(Icons.archive_rounded),label:'الأرشيف'),
          NavigationDestination(icon:Icon(Icons.admin_panel_settings_rounded),label:'الإداريات'),
          NavigationDestination(icon:Icon(Icons.grade_rounded),label:'الدرجات'),
          NavigationDestination(icon:Icon(Icons.assessment_rounded),label:'أدوات الطلاب'),
        ]),
    );
  }
}
