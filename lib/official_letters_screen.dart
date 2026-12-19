import 'emis_page_design.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_core.dart';
import 'emis_options.dart';
import 'emis_file_storage.dart';
import 'student_name_formatter.dart';

enum _OfficialLetterType { parentSummons, medicalReferral, medicalReferralTeacher, medicalReferralEmployee, studentContinuity, teacherContinuity, employeeContinuity }

class _LetterPerson {
  final String id, name, grade, section, father, grandfather, greatGrandfather;
  final bool isFemale;
  final bool isContract;
  const _LetterPerson({required this.id, required this.name, this.grade = '', this.section = '', this.father = '', this.grandfather = '', this.greatGrandfather = '', this.isFemale = false, this.isContract = false});
}

class OfficialLettersScreen extends StatefulWidget {
  final String token, schoolId, schoolName;
  final List<dynamic> allStudents;
  const OfficialLettersScreen({super.key, required this.token, required this.schoolId, required this.schoolName, required this.allStudents});
  @override
  State<OfficialLettersScreen> createState() => _OfficialLettersScreenState();
}

class _OfficialLettersScreenState extends State<OfficialLettersScreen> {
  final _recipient = TextEditingController();
  final _guardian = TextEditingController();
  final _academicYear = TextEditingController();
  final _specialty = TextEditingController();
  final _letterNumber = TextEditingController();
  final _busy = ValueNotifier<bool>(false);
  _OfficialLetterType _type = _OfficialLetterType.parentSummons;
  List<_LetterPerson> _students = [], _employees = [];
  // Keep the full-record gender verification separate from the lightweight
  // student list so PDF generation always uses the verified student object.
  _LetterPerson? _verifiedStudent;
  String? _studentId, _employeeId, _grade, _section, _logoPath;
  String _schoolName = '', _principalName = '', _noun = 'تلميذ';
  List<String> _destinations = [];
  DateTime _summonsDate = DateTime.now();
  DateTime _letterDate = DateTime.now();
  TimeOfDay _summonsTime = const TimeOfDay(hour: 9, minute: 0);
  bool _loading = true, _loadingEmployees = false;
  int _frameStyle = 0;

  bool get _employee => _type == _OfficialLetterType.teacherContinuity || _type == _OfficialLetterType.employeeContinuity || _type == _OfficialLetterType.medicalReferralTeacher || _type == _OfficialLetterType.medicalReferralEmployee;
  bool get _teacher => _type == _OfficialLetterType.teacherContinuity || _type == _OfficialLetterType.medicalReferralTeacher;
  Map<String, String> get _headers => {'Authorization': widget.token.toLowerCase().startsWith('bearer ') ? widget.token : 'Bearer ' + widget.token, 'Accept': 'application/json, text/plain, */*'};

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _academicYear.text = now.year.toString() + '-' + (now.year + 1).toString();
    _letterNumber.text = '1';
    _schoolName = widget.schoolName;
    // Academic dropdowns are initialized only after the EMIS catalogs load.
    // Do not derive the available grades/sections from the first student record:
    // that couples the dropdowns to name/guardian parsing and can leave them empty.
    _guardian.clear();
    _students = widget.allStudents
        .whereType<Map>()
        .map((e) => _person(Map<String, dynamic>.from(e), true))
        .whereType<_LetterPerson>()
        .toList();
    _loadPrefs();
    _loadSchool();
    _refreshStudents();
  }

  @override
  void dispose() {
    _recipient.dispose(); _guardian.dispose(); _academicYear.dispose(); _specialty.dispose(); _letterNumber.dispose(); _busy.dispose(); super.dispose();
  }

  String _v(dynamic v) {
    if (v == null || v is Map || v is List) return '';
    final s = v.toString().trim();
    return s == 'null' || s == '-' || s == '0' ? '' : s;
  }

  String _first(Map m, List<String> keys) {
    for (final k in keys) { final s = _v(m[k]); if (s.isNotEmpty) return s; }
    return '';
  }

  // EMIS uses 1 for male and 2 for female (same mapping as the student
  // information screen). Textual Arabic/English values are accepted too.
  String _genderText(Map<String, dynamic> row) {
    // EMIS returns the employee field as "Gender" (capital G) in some
    // endpoints, while student endpoints commonly use "gender".
    // Normalize property names so both response shapes are handled.
    final values = <String, dynamic>{};
    for (final entry in row.entries) {
      final key = entry.key.toString().toLowerCase().replaceAll('_', '');
      values[key] = entry.value;
    }
    for (final key in [
      'gendername', 'gendertext', 'genderdisplayname', 'studentgender',
      'employeegender', 'gender', 'sex', 'genderid', 'sexid',
    ]) {
      final candidate = values[key];
      if (candidate == null) continue;
      dynamic value = candidate;
      if (candidate is Map) {
        final nested = <String, dynamic>{};
        for (final entry in candidate.entries) {
          nested[entry.key.toString().toLowerCase()] = entry.value;
        }
        value = nested['displayname'] ?? nested['name'] ??
            nested['text'] ?? nested['value'] ?? nested['number'] ??
            nested['id'];
      }
      final result = _v(value).trim().toLowerCase();
      if (result.isNotEmpty) return result;
    }
    return '';
  }

  bool _isFemale(Map<String, dynamic> row) => const <String>{
    '2', 'أنثى', 'انثى', 'female', 'f', 'بنات', 'امرأة', 'امرأه',
  }.contains(_genderText(row));

  bool _isContract(Map<String, dynamic> row) {
    final nested = row['employmentRecord'] ?? row['EmploymentRecord'];
    final record = nested is Map
        ? Map<String, dynamic>.from(nested)
        : <String, dynamic>{};
    final raw = row['employmentType'] ?? row['EmploymentType'] ??
        record['employmentType'] ?? record['EmploymentType'];
    dynamic value = raw;
    if (raw is Map) {
      value = raw['value'] ?? raw['displayName'] ?? raw['name'] ??
          raw['text'] ?? raw['key'] ?? raw['id'];
    }
    final type = _v(value).trim().toLowerCase();
    return type == 'عقد' || type == 'contract';
  }

  // EMIS may expose parent names under different casing, separators, or nested objects.
  String _relatedName(Map m, List<String> aliases) {
    String normalize(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final wanted = aliases.map(normalize).toSet();
    for (final entry in m.entries) {
      if (!wanted.contains(normalize(entry.key.toString()))) continue;
      final value = entry.value;
      if (value is Map) {
        final nested = Map<String, dynamic>.from(value);
        final direct = _first(nested, ['fullName', 'name', 'displayName', 'arabicName', 'value', 'text', 'arabic_name']);
        if (direct.isNotEmpty) return direct;
        final composed = composeThreePartStudentName(
          givenName: _first(nested, ['firstName', 'givenName', 'first_name']),
          fatherName: _first(nested, ['fatherName', 'fatherFirstName', 'father_name']),
          grandfatherName: _first(nested, ['grandfatherName', 'grandFatherName', 'grandfather_name']),
        );
        if (composed.isNotEmpty) return composed;
      } else {
        final name = _v(value);
        if (name.isNotEmpty) return name;
      }
    }
    return '';
  }

  dynamic _unwrap(dynamic v) {
    for (var i = 0; i < 6; i++) {
      if (v is Map && v['data'] != null) { v = v['data']; continue; }
      if (v is Map && v['result'] != null) { v = v['result']; continue; }
      break;
    }
    return v;
  }

  List<Map<String, dynamic>> _optionMaps(dynamic raw) {
    // EMIS list endpoints have returned several response shapes over time:
    // a bare List, data/items/results wrappers, and maps keyed by record ID.
    // Normalize wrapper names case-insensitively, then use the shared parser
    // which also converts keyed record maps into a List without losing fields.
    dynamic value = raw;
    const wrappers = <String>[
      'data', 'items', 'result', 'results', 'records', 'value',
      'stages', 'availableStages', 'schoolStages', 'classRooms',
      'classrooms', 'classRoomsList', 'rooms', 'students',
      'studentList', 'studentRecords', 'studentData', 'list',
      'payload', 'response',
    ];
    String keyOf(Object? key) => key
        .toString()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]'), '');
    for (var depth = 0; depth < 8; depth++) {
      if (value is String) {
        final text = value.trim();
        if (!(text.startsWith('{') || text.startsWith('['))) break;
        try {
          value = jsonDecode(text);
          continue;
        } catch (_) {
          break;
        }
      }
      if (value is! Map) break;
      final entries = <String, dynamic>{
        for (final entry in value.entries) keyOf(entry.key): entry.value,
      };
      dynamic next;
      for (final wrapper in wrappers) {
        final candidate = entries[keyOf(wrapper)];
        if (candidate is List || candidate is Map || candidate is String) {
          next = candidate;
          break;
        }
      }
      if (next == null || identical(next, value)) break;
      value = next;
    }
    return EmisOptions.parseList(
      value,
      valueKeys: <String>[
        ...EmisOptions.defaultValueKeys,
        'studentId', 'studentID', 'student_id', 'recordId',
      ],
      labelKeys: <String>[
        ...EmisOptions.defaultLabelKeys,
        'studentName', 'studentFullName', 'fullStudentName',
        'firstName', 'studentFirstName',
      ],
    );
  }

  String _studentRecordId(Map<String, dynamic> row) =>
      _first(row, ['id', 'studentId', 'studentID', 'student_id', 'value']);

  List<Map<String, dynamic>> _mergeStudentAcademicData(
    List<Map<String, dynamic>> fetched,
    List<dynamic> snapshot,
  ) {
    final cachedById = <String, Map<String, dynamic>>{};
    for (final raw in snapshot) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      final id = _studentRecordId(row);
      if (id.isNotEmpty) cachedById[id] = row;
    }

    const academicKeys = <String>[
      'stageId', 'stageID', 'studentStageId', 'studentStageID',
      'academicStageId', 'gradeId', 'stage_id', 'studentStage',
      'stage', 'academicStage', 'grade', 'stageName', 'stageDisplayName',
      'studentStageName', 'stage_name', '_stageName', 'stageInfo',
      'stageData', 'studentStageInfo',
      'genderName', 'genderText', 'genderDisplayName', 'studentGender',
      'employeeGender', 'gender', 'sex', 'genderId', 'genderID',
      'classRoomId', 'classroomId', 'classRoomID', 'classroomID',
      'studentClassRoomId', 'studentClassroomId', 'sectionId',
      'class_room_id', 'roomId', 'classRoom', 'classroom', 'section',
      'studentClassRoom', 'classRoomName', 'classroomName',
      'classRoomDisplayName', 'class_name', 'sectionName',
      '_classRoomName', 'classRoomInfo', 'classroomInfo', 'classRoomData',
    ];

    return fetched.map((source) {
      final row = Map<String, dynamic>.from(source);
      final id = _studentRecordId(row);
      final cached = cachedById[id];
      if (cached == null) return row;
      for (final key in academicKeys) {
        final current = row[key];
        final missing = current == null ||
            (current is String && current.trim().isEmpty);
        if (missing && cached[key] != null) row[key] = cached[key];
      }
      return row;
    }).toList();
  }

  // Mirrors the field extraction used by the appreciation-card student loader:
  // EMIS can return stage/classroom as text, nested objects, or separate IDs.
  String _studentAcademicText(Map<String, dynamic> row, List<String> keys) {
    String display(dynamic value) {
      if (value is Map) {
        final map = Map<String, dynamic>.from(value);
        return _first(map, [
          'name', 'title', 'displayName', 'label', 'arabicName',
          'stageName', 'classRoomName', 'fullName', 'text', 'value',
        ]);
      }
      return _v(value);
    }

    for (final key in keys) {
      final value = display(row[key]);
      if (value.isNotEmpty && int.tryParse(value) == null) return value;
    }
    return '';
  }

  String _studentAcademicId(Map<String, dynamic> row, List<String> keys) {
    for (final key in keys) {
      final value = row[key];
      if (value is Map) {
        final nested = _first(Map<String, dynamic>.from(value), [
          'id', 'value', 'stageId', 'studentStageId', 'classRoomId',
          'classroomId', 'sectionId',
        ]);
        if (nested.isNotEmpty) return nested;
      } else {
        final text = _v(value);
        if (text.isNotEmpty && int.tryParse(text) != null) return text;
      }
    }
    return '';
  }

  _LetterPerson? _person(Map<String, dynamic> m, bool student) {
    final id = _first(m, ['id', 'studentId', 'studentID', 'student_id', 'value', 'employeeId']);
    final first = _first(m, student ? ['firstName', 'studentFirstName', 'first_name', 'name'] : ['firstName', 'name', 'employeeFirstName']);
    final father = _relatedName(m, [
      'fatherName', 'fatherFullName', 'father', 'fatherFirstName',
      'studentFatherName', 'studentFatherFullName', 'parentName',
      'guardianName', 'guardianFullName', 'parentFullName', 'fatherArabicName',
      'fatherFirstNameArabic', 'father_name', 'father_name_ar', 'father_name_arabic',
      'fatherDetails', 'fatherInfo', 'parent', 'guardian',
    ]);
    final grandfather = _relatedName(m, [
      'grandFatherName', 'grandfatherName', 'grandFatherFullName',
      'grandfatherFullName', 'grandFather', 'grandfather',
      'fatherFatherName', 'fatherGrandfatherName', 'grand_father_name',
    ]);
    final great = _relatedName(m, [
      'fathersGrandFatherName', 'fathersGrandfatherName',
      'greatGrandFatherName', 'greatGrandfatherName',
      'greatGrandFather', 'greatGrandfather',
      'grandFatherFatherName', 'grandfatherFatherName',
      'great_grand_father_name', 'greatGrandfather',
      'greatGrandFatherFullName', 'fatherFatherFatherName',
      'paternalGreatGrandfatherName', 'greatGrandFatherNameArabic',
    ]);
    final fullStudentName = student
        ? _first(m, [
            'fullName', 'studentName', 'full_name', 'displayName',
            'studentFullName', 'fullStudentName',
          ])
        : '';
    final structuredStudentName = composeFourPartStudentName(
      givenName: first,
      fatherName: father,
      grandfatherName: grandfather,
      greatGrandfatherName: great,
      fullName: fullStudentName,
    );
    // Some EMIS student-list responses expose only studentName/fullName and
    // omit the split first/father/grandfather fields. Keep those records
    // selectable instead of silently discarding them in the parser.
    final name = student
        ? (structuredStudentName.isNotEmpty
            ? structuredStudentName
            : composeThreePartStudentName(fullName: fullStudentName))
        : composeThreePartStudentName(
            givenName: first,
            fatherName: father,
            grandfatherName: grandfather,
            fullName: _first(m, [
              'fullName', 'employeeFullName', 'displayName', 'full_name',
            ]),
          );
    if (id.isEmpty || name.isEmpty) return null;

    final stageId = _studentAcademicId(m, [
      'stageId', 'stageID', 'studentStageId', 'studentStageID',
      'academicStageId', 'gradeId', 'stage_id', 'studentStage',
      'stage', 'academicStage', 'grade', 'stageInfo', 'stageData',
      'studentStageInfo',
    ]);
    // The appreciation-card loader reads these same EMIS fields and nested
    // containers (stageInfo/stageData); keep those names as first-class inputs.
    final directGrade = _studentAcademicText(m, [
      '_stageName', 'studentStage', 'stageName', 'stageDisplayName',
      'studentStageName', 'stage_name', 'stage', 'academicStageName',
      'gradeName', 'stageInfo', 'stageData', 'studentStageInfo',
    ]);
    final nestedStageId = _studentAcademicId(m, [
      'studentStage', 'stage', 'academicStage', 'grade',
      'stageInfo', 'stageData', 'studentStageInfo',
    ]);
    final stageLookupId = stageId.isNotEmpty
        ? stageId
        : (nestedStageId.isNotEmpty ? nestedStageId : '');
    final catalogGrade = _catalogLabel(
      AppCore.cachedAvailableStages, stageLookupId,
    );
    final grade = catalogGrade.isNotEmpty ? catalogGrade : directGrade;

    final roomId = _studentAcademicId(m, [
      'classRoomId', 'classroomId', 'classRoomID', 'classroomID',
      'studentClassRoomId', 'studentClassroomId', 'sectionId',
      'class_room_id', 'roomId', 'classRoom', 'classroom',
      'section', 'studentClassRoom', 'classRoomInfo',
      'classroomInfo', 'classRoomData',
    ]);
    // These are the exact field and nested-container names used by the
    // appreciation-card loader for classroom labels.
    final directSection = _studentAcademicText(m, [
      '_classRoomName', 'classRoomName', 'classroomName', 'classRoom',
      'classroom', 'classRoomDisplayName', 'class_name', 'sectionName',
      'classRoomInfo', 'classroomInfo', 'classRoomData', 'section',
    ]);
    final nestedRoomId = _studentAcademicId(m, [
      'classRoom', 'classroom', 'section', 'studentClassRoom',
      'classRoomInfo', 'classroomInfo', 'classRoomData',
    ]);
    final roomLookupId = roomId.isNotEmpty ? roomId : nestedRoomId;
    final roomOptions = stageLookupId.isNotEmpty
        ? AppCore.cachedClassRoomsByStage[stageLookupId] ?? const <dynamic>[]
        : _roomsForStageLabel(grade);
    final catalogSection = _catalogLabel(roomOptions, roomLookupId);
    final section = catalogSection.isNotEmpty ? catalogSection : directSection;

    return _LetterPerson(
      id: id, name: name, father: father, grandfather: grandfather,
      greatGrandfather: great, grade: grade, section: section,
      isFemale: _isFemale(m),
      isContract: !student && _isContract(m),
    );
  }

  String _catalogValue(dynamic item) {
    if (item is! Map) return '';
    return _first(item, [
      'value', 'id', 'stageId', 'stageID', 'studentStageId',
      'classRoomId', 'classRoomID', 'classroomId', 'classroomID',
      'sectionId', 'roomId', 'subjectId', 'code', 'key',
    ]);
  }

  String _catalogText(dynamic item) {
    if (item is! Map) return '';
    return _first(item, [
      'displayName', 'displayname', 'label', 'name', 'text',
      'arabicName', 'arabic_name', 'nameAr', 'displayNameArabic',
      'stageName', 'stageDisplayName', 'stageNameAr', 'classRoomName',
      'classroomName', 'classRoomDisplayName', 'sectionName', 'title',
    ]);
  }

  String _catalogLabel(Iterable<dynamic> options, String id) {
    if (id.isEmpty) return '';
    for (final option in options) {
      if (_catalogValue(option) == id) return _catalogText(option);
    }
    return '';
  }

  List<dynamic> _roomsForStageLabel(String grade) {
    if (grade.isEmpty) return const <dynamic>[];
    for (final stage in AppCore.cachedAvailableStages) {
      if (_catalogText(stage) != grade) continue;
      final id = _catalogValue(stage);
      return AppCore.cachedClassRoomsByStage[id] ?? const <dynamic>[];
    }
    return const <dynamic>[];
  }

  String _sort(String s) => EmisOptions.norm(s);
  List<String> get _grades {
    final values = <String>{
      ...AppCore.cachedAvailableStages.map(_catalogText).where((v) => v.isNotEmpty),
      ...AppCore.sessionSchoolStages.map(_catalogText).where((v) => v.isNotEmpty),
      ..._students.map((s) => s.grade).where((v) => v.isNotEmpty),
    };
    final result = values.toList()
      ..sort((a, b) => _sort(a).compareTo(_sort(b)));
    return result;
  }

  String _stageIdForLabel(String? grade) {
    if (grade == null || grade.isEmpty) return '';
    for (final stage in AppCore.cachedAvailableStages) {
      if (_sort(_catalogText(stage)) == _sort(grade)) return _catalogValue(stage);
    }
    for (final stage in AppCore.sessionSchoolStages) {
      if (_sort(_catalogText(stage)) == _sort(grade)) return _catalogValue(stage);
    }
    return '';
  }

  List<String> _sections(String? grade) {
    final stageId = _stageIdForLabel(grade);
    final rooms = stageId.isEmpty
        ? const <dynamic>[]
        : (AppCore.cachedClassRoomsByStage[stageId] ?? const <dynamic>[]);
    final values = <String>{
      ...rooms.map(_catalogText).where((v) => v.isNotEmpty),
      ..._students
          .where((student) => grade == null || _sort(student.grade) == _sort(grade))
          .map((student) => student.section)
          .where((v) => v.isNotEmpty),
    };
    final result = values.toList()
      ..sort((a, b) => _sort(a).compareTo(_sort(b)));
    return result;
  }
  List<_LetterPerson> get _sectionStudents => _students
      .where((student) =>
          (_grade == null || _sort(student.grade) == _sort(_grade!)) &&
          (_section == null || _sort(student.section) == _sort(_section!)))
      .toList()
    ..sort((a, b) => _sort(a.name).compareTo(_sort(b.name)));
  _LetterPerson? get _student {
    if (_studentId == null) return null;
    final verified = _verifiedStudent;
    if (verified != null && verified.id == _studentId) return verified;
    for (final p in _sectionStudents) {
      if (p.id == _studentId) return p;
    }
    return null;
  }
  _LetterPerson? get _staff { for(final p in _employees){if(p.id==_employeeId)return p;} return null; }

  void _syncStudent() {
    if (!_sectionStudents.any((p)=>p.id==_studentId)) _studentId = _sectionStudents.isEmpty ? null : _sectionStudents.first.id;
    if (_verifiedStudent != null && _verifiedStudent!.id != _studentId) {
      _verifiedStudent = null;
    }
    final s = _student;
    _guardian.text = s == null ? '' : composeThreePartStudentName(givenName:s.father, fatherName:s.grandfather, grandfatherName:s.greatGrandfather);
  }

  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _noun = p.getString('official_letters_noun_' + widget.schoolId) ?? 'تلميذ';
      _destinations = p.getStringList('official_letters_destinations_' + widget.schoolId) ?? [];
      _letterNumber.text = (p.getInt('official_letters_serial_' + widget.schoolId) ?? 1).toString();
      _logoPath = p.getString('official_letters_logo_' + widget.schoolId);
      if (_logoPath != null && !File(_logoPath!).existsSync()) _logoPath = null;
    });
  }

  Future<void> _saveNoun(String v) async {
    final p=await SharedPreferences.getInstance(); await p.setString('official_letters_noun_'+widget.schoolId,v);
    if(mounted)setState(()=>_noun=v);
  }

  Future<void> _saveDestination() async {
    final v=_recipient.text.trim(); if(v.isEmpty){_toast('اكتب اسم الجهة أولاً.');return;}
    if(!_destinations.contains(v)) _destinations.add(v);
    final p=await SharedPreferences.getInstance(); await p.setStringList('official_letters_destinations_'+widget.schoolId,_destinations);
    if(mounted)setState((){}); _toast('تم حفظ الجهة.');
  }

  Future<void> _deleteDestination(String v) async {
    _destinations.remove(v); final p=await SharedPreferences.getInstance();
    await p.setStringList('official_letters_destinations_'+widget.schoolId,_destinations);
    if(mounted)setState((){});
  }

  Future<void> _chooseLogo() async {
    try {
      final result=await FilePicker.platform.pickFiles(type:FileType.image,withData:true);
      if(result==null || result.files.isEmpty)return;
      final f=result.files.first; final bytes=f.bytes ?? (f.path==null?null:await File(f.path!).readAsBytes());
      if(bytes==null || bytes.isEmpty)throw Exception('ملف الشعار فارغ.');
      final dir=await getApplicationSupportDirectory();
      final ext=f.extension?.toLowerCase() ?? 'png';
      final target=File(dir.path+'/emis_official_logo_'+widget.schoolId+'.'+ext);
      await target.writeAsBytes(bytes,flush:true);
      final p=await SharedPreferences.getInstance(); await p.setString('official_letters_logo_'+widget.schoolId,target.path);
      if(mounted)setState(()=>_logoPath=target.path); _toast('تم حفظ شعار المدرسة.');
    } catch(e){_toast('تعذر حفظ الشعار: '+e.toString(),true);}
  }

  Future<void> _removeLogo() async {
    final old=_logoPath; final p=await SharedPreferences.getInstance(); await p.remove('official_letters_logo_'+widget.schoolId);
    if(old!=null){try{final f=File(old);if(await f.exists())await f.delete();}catch(_){}}
    if(mounted)setState(()=>_logoPath=null);
  }

  Future<void> _loadSchool() async {
    try {
      final r=await http.get(Uri.parse('https://emis.moedu.gov.iq/api/school/getschoolinformation/'+Uri.encodeComponent(widget.schoolId)),headers:_headers).timeout(const Duration(seconds:20));
      if(r.statusCode>=200 && r.statusCode<300){
        final d=_unwrap(jsonDecode(utf8.decode(r.bodyBytes)));
        if(d is Map){
          final m=Map<String,dynamic>.from(d);
          final school=_first(m,['schoolName','name','entityName','title','schoolArabicName']);
          final principal=_first(m,['principalName','schoolPrincipalName','schoolDirectorName','directorName','managerName','schoolManagerName','headmasterName','responsibleName','directorFullName','principalFullName','schoolManagerFullName','schoolHeadName']);
          final nested=m['principal']??m['manager']??m['director']??m['schoolManager'];
          final pm=nested is Map?Map<String,dynamic>.from(nested):<String,dynamic>{};
          String pick(List<String>a,List<String>b){final x=_first(m,a);return x.isNotEmpty?x:_first(pm,b);}
          final manager=composeThreePartStudentName(
            givenName:pick(['principalFirstName','schoolPrincipalFirstName','directorFirstName','managerFirstName'],['firstName','givenName','principalFirstName']),
            fatherName:pick(['principalFatherName','schoolPrincipalFatherName','directorFatherName','managerFatherName'],['fatherName','fatherFirstName']),
            grandfatherName:pick(['principalGrandfatherName','principalGrandFatherName','schoolPrincipalGrandfatherName','directorGrandfatherName','managerGrandfatherName'],['grandfatherName','grandFatherName','grandFatherFirstName']),
            fullName:principal.isNotEmpty?principal:(nested is Map?_first(pm,['fullName','name','employeeName','displayName']):_v(nested)));
          if (mounted) setState(() { if (school.isNotEmpty) _schoolName = school; if (manager.isNotEmpty) _principalName = manager; _loading = false; });
        }
      }
    } catch(e){debugPrint('Official letter school profile: '+e.toString());}
    if(mounted)setState(()=>_loading=false);
  }

  Future<void> _refreshStudents() async {
    if (mounted) setState(() => _loading = true);
    try {
      await AppCore.ensureLoaded();
      await AppCore.loadTeacherDropdownOptions(widget.schoolId);

      Future<http.Response?> safeGet(String url, Duration timeout) async {
        try {
          final response = await http
              .get(Uri.parse(url), headers: _headers)
              .timeout(timeout);
          if (response.statusCode < 200 || response.statusCode >= 300) {
            debugPrint('Official letters EMIS request failed: HTTP ${response.statusCode}');
            return null;
          }
          return response;
        } catch (error) {
          debugPrint('Official letters EMIS request failed: $error');
          return null;
        }
      }

      dynamic decode(http.Response? response) {
        if (response == null || response.bodyBytes.isEmpty) return null;
        try {
          return jsonDecode(utf8.decode(response.bodyBytes));
        } catch (_) {
          return null;
        }
      }

      // Load catalogs independently from the student/guardian request. A
      // failure in one endpoint must not prevent the other catalogs loading.
      final stageResponses = await Future.wait<http.Response?>([
        safeGet(
          'https://emis.moedu.gov.iq/api/selectoption/getAvailableStagesForStudent?schoolId=${Uri.encodeQueryComponent(widget.schoolId)}',
          const Duration(seconds: 25),
        ),
        safeGet(
          'https://emis.moedu.gov.iq/api/selectoption/getschoolstages/${Uri.encodeComponent(widget.schoolId)}',
          const Duration(seconds: 25),
        ),
      ]);

      var stages = _optionMaps(decode(stageResponses[0]));
      if (stages.isEmpty) stages = _optionMaps(decode(stageResponses[1]));
      if (stages.isEmpty) {
        stages = AppCore.cachedAvailableStages
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList();
      }
      if (stages.isEmpty) {
        stages = AppCore.sessionSchoolStages
            .map((item) => Map<String, dynamic>.from(item))
            .toList();
      }

      final stageIds = stages
          .map(_catalogValue)
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      final roomResults = await Future.wait(stageIds.map((stageId) async {
        final response = await safeGet(
          'https://emis.moedu.gov.iq/api/selectoption/getClassRooms?schoolId=${Uri.encodeQueryComponent(widget.schoolId)}&stageId=${Uri.encodeQueryComponent(stageId)}',
          const Duration(seconds: 20),
        );
        final fetched = _optionMaps(decode(response));
        final previous = AppCore.cachedClassRoomsByStage[stageId] ??
            const <dynamic>[];
        return MapEntry<String, List<dynamic>>(
          stageId,
          fetched.isNotEmpty ? fetched : List<dynamic>.from(previous),
        );
      }));
      final roomsByStage = <String, List<dynamic>>{
        for (final entry in roomResults)
          if (entry.value.isNotEmpty) entry.key: entry.value,
      };

      if (stages.isNotEmpty) {
        AppCore.setAcademicStagesCache(
          stages: stages,
          roomsByStage: roomsByStage,
        );
        final catalogSnapshot = <String, List<Map<String, dynamic>>>{
          'stageId': stages,
          for (final entry in roomsByStage.entries)
            'classRoomId:${entry.key}': entry.value
                .whereType<Map>()
                .map((item) => Map<String, dynamic>.from(item))
                .toList(),
        };
        await AppCore.setTeacherDropdownOptions(
          catalogSnapshot,
          schoolId: widget.schoolId,
        );
      }

      // Request students after the catalog has been populated, so every
      // student's stage/room IDs can be resolved before the picker is built.
      final studentResponse = await safeGet(
        'https://emis.moedu.gov.iq/api/student/getstudents?page=1&rowsPerPage=5000&sortBy=id&sortOrder=desc&entityId=${Uri.encodeQueryComponent(widget.schoolId)}',
        const Duration(seconds: 35),
      );
      final studentData = _optionMaps(decode(studentResponse));
      // The list endpoint can omit classroom labels/IDs even though the
      // dashboard snapshot already has them. Merge those academic fields by
      // student ID before parsing; otherwise every student is discarded by
      // the selected grade/section filter despite the API returning records.
      final mergedStudentData = _mergeStudentAcademicData(
        studentData,
        widget.allStudents,
      );
      final loaded = mergedStudentData
          .map((row) => _person(row, true))
          .whereType<_LetterPerson>()
          .toList();

      // Re-parse the widget snapshot only now, after catalogs are available.
      final initialStudents = widget.allStudents
          .whereType<Map>()
          .map((row) => _person(Map<String, dynamic>.from(row), true))
          .whereType<_LetterPerson>()
          .toList();

      if (!mounted) return;
      setState(() {
        _students = loaded.isNotEmpty ? loaded : initialStudents;
        _grade = _grades.contains(_grade)
            ? _grade
            : (_grades.isEmpty ? null : _grades.first);
        final sections = _sections(_grade);
        _section = sections.contains(_section)
            ? _section
            : (sections.isEmpty ? null : sections.first);
        _studentId = null;
        _syncStudent();
        _loading = false;
      });
    } catch (error) {
      debugPrint('Official letters student/catalog refresh failed: $error');
      // Keep the screen usable from its supplied student snapshot even if
      // EMIS catalog endpoints are temporarily unavailable.
      if (mounted) {
        final fallback = widget.allStudents
            .whereType<Map>()
            .map((row) => _person(Map<String, dynamic>.from(row), true))
            .whereType<_LetterPerson>()
            .toList();
        setState(() {
          if (fallback.isNotEmpty) _students = fallback;
          _grade = _grades.contains(_grade)
              ? _grade
              : (_grades.isEmpty ? null : _grades.first);
          final sections = _sections(_grade);
          _section = sections.contains(_section)
              ? _section
              : (sections.isEmpty ? null : sections.first);
          _syncStudent();
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadEmployees() async {
    if(_loadingEmployees)return; setState(()=>_loadingEmployees=true);
    try{
      final u=Uri.parse('https://emis.moedu.gov.iq/api/employee/getemployeesbyentities?page=1&rowsPerPage=2000&sortBy=id&sortOrder=desc&entityId='+Uri.encodeQueryComponent(widget.schoolId)+'&isTeacher='+(_teacher?'true':'false'));
      final r=await http.get(u,headers:_headers).timeout(const Duration(seconds:30));
      if(r.statusCode<200||r.statusCode>=300)throw Exception('HTTP '+r.statusCode.toString());
      dynamic d=_unwrap(jsonDecode(utf8.decode(r.bodyBytes)));
      if(d is Map)d=d['items']??d['employees']??[];
      final loaded=(d is List?d:const []).whereType<Map>().map((e)=>_person(Map<String,dynamic>.from(e),false)).whereType<_LetterPerson>().toList()..sort((a,b)=>_sort(a.name).compareTo(_sort(b.name)));
      if (mounted) setState(() { _employees = loaded; _employeeId = loaded.isEmpty ? null : loaded.first.id; });
    }catch(e){_toast('تعذر تحميل السجلات من EMIS: '+e.toString(),true);}
    finally{if(mounted)setState(()=>_loadingEmployees=false);}
  }

  Future<void> _changeType(_OfficialLetterType? v) async {
    if(v==null)return;
    final wasTeacher=_teacher;
    setState(() { _type = v; _recipient.clear(); });
    if(_employee && (!_employees.isNotEmpty || wasTeacher!=_teacher))await _loadEmployees();
  }

  String _date(DateTime d)=>d.year.toString().padLeft(4,'0')+'/'+d.month.toString().padLeft(2,'0')+'/'+d.day.toString().padLeft(2,'0');
  String get _definiteNoun => _student?.isFemale == true
      ? (_noun == 'طالب' ? 'الطالبة' : 'التلميذة')
      : (_noun == 'طالب' ? 'الطالب' : 'التلميذ');
  String get _indefiniteNoun => _student?.isFemale == true
      ? (_noun == 'طالب' ? 'طالبة' : 'تلميذة')
      : (_noun == 'طالب' ? 'طالب' : 'تلميذ');
  String _weekday(DateTime d)=>['الاثنين','الثلاثاء','الأربعاء','الخميس','الجمعة','السبت','الأحد'][d.weekday-1];
  String _time(){
    final h=_summonsTime.hourOfPeriod==0?12:_summonsTime.hourOfPeriod;
    return h.toString().padLeft(2,'0')+':'+_summonsTime.minute.toString().padLeft(2,'0')+' '+(_summonsTime.period==DayPeriod.am?'صباحاً':'مساءً');
  }

  Future<void> _pickDate() async {
    final v=await showDatePicker(context:context,initialDate:_summonsDate,firstDate:DateTime(2020),lastDate:DateTime(2100),helpText:'اختر موعد حضور ولي الأمر',confirmText:'تأكيد',cancelText:'إلغاء');
    if(v!=null&&mounted)setState(()=>_summonsDate=v);
  }
  Future<void> _pickLetterDate() async {
    final v=await showDatePicker(context:context,initialDate:_letterDate,firstDate:DateTime(2020),lastDate:DateTime(2100),helpText:'اختر تاريخ الكتاب',confirmText:'تأكيد',cancelText:'إلغاء');
    if(v!=null&&mounted)setState(()=>_letterDate=v);
  }
  Future<void> _pickTime() async {
    final v=await showTimePicker(context:context,initialTime:_summonsTime,helpText:'اختر وقت الحضور',confirmText:'تأكيد',cancelText:'إلغاء');
    if(v!=null&&mounted)setState(()=>_summonsTime=v);
  }

  Future<pw.Font> _font() async {
    final dir=await getTemporaryDirectory(); final f=File(dir.path+'/NotoNaskhArabic-EMIS.ttf');
    if(await f.exists()&&await f.length()>10000){final b=await f.readAsBytes();return pw.Font.ttf(ByteData.sublistView(b));}
    final r=await http.get(Uri.parse('https://raw.githubusercontent.com/google/fonts/main/ofl/notonaskharabic/NotoNaskhArabic%5Bwght%5D.ttf')).timeout(const Duration(seconds:30));
    if(r.statusCode!=200||r.bodyBytes.length<10000)throw Exception('تعذر تحميل خط العربية.');
    await f.writeAsBytes(r.bodyBytes,flush:true); return pw.Font.ttf(ByteData.sublistView(r.bodyBytes));
  }

  String get _title {
    switch(_type){
      case _OfficialLetterType.parentSummons:return 'استدعاء ولي أمر';
      case _OfficialLetterType.medicalReferral:
      case _OfficialLetterType.medicalReferralTeacher:
      case _OfficialLetterType.medicalReferralEmployee:return 'فحص ومعالجة';
      case _OfficialLetterType.studentContinuity:
        return 'تأييد استمرارية ' +
            (_student?.isFemale == true
                ? (_noun == 'طالب' ? 'طالبة' : 'تلميذة')
                : (_noun == 'طالب' ? 'طالب' : 'تلميذ'));
      case _OfficialLetterType.teacherContinuity:
        return 'تأييد استمرارية ' + (_staff?.isFemale == true ? 'معلمة' : 'معلم');
      case _OfficialLetterType.employeeContinuity:
        return 'تأييد استمرارية ' + (_staff?.isFemale == true ? 'موظفة' : 'موظف');
    }
  }

  List<String> _body(){
    if (_type == _OfficialLetterType.teacherContinuity) {
      final p = _staff!;
      final title = p.isFemale ? 'السيدة' : 'السيد';
      final role = p.isFemale ? 'معلمة' : 'معلم';
      final ongoing = p.isFemale ? 'مستمرة' : 'مستمر';
      final request = p.isFemale ? 'طلبها' : 'طلبه';
      final supplied = p.isFemale ? 'زُوِّدت' : 'زُوِّد';
      return [
        'م / تأييد استمرارية ' + role,
        'نؤيد لكم بأن ' + title + ' (' + p.name + ')، اختصاص (' + _specialty.text.trim() + ')، على ملاك مدرستنا' + (p.isContract ? ' (بصفة عقد)' : '') + ' و' + ongoing + ' بالدوام الرسمي خلال العام الدراسي (' + _academicYear.text.trim() + ').',
        'وبناءً على ' + request + '، ' + supplied + ' بهذا التأييد. مع التقدير.',
      ];
    }
    if (_type == _OfficialLetterType.employeeContinuity) {
      final p = _staff!;
      final title = p.isFemale ? 'السيدة' : 'السيد';
      final role = p.isFemale ? 'موظفة' : 'موظف';
      final ongoing = p.isFemale ? 'مستمرة' : 'مستمر';
      final request = p.isFemale ? 'طلبها' : 'طلبه';
      final supplied = p.isFemale ? 'زُوِّدت' : 'زُوِّد';
      return [
        'م / تأييد استمرارية',
        'نؤيد لكم بأن ' + title + ' (' + p.name + ') ' + role + ' على ملاك مدرستنا' + (p.isContract ? ' (بصفة عقد)' : '') + ' و' + ongoing + ' بالدوام الرسمي خلال العام الدراسي (' + _academicYear.text.trim() + ').',
        'وبناءً على ' + request + '، ' + supplied + ' بهذا التأييد. مع التقدير.',
      ];
    }
    if (_type == _OfficialLetterType.medicalReferralTeacher || _type == _OfficialLetterType.medicalReferralEmployee) {
      final p = _staff!;
      final isTeacher = _type == _OfficialLetterType.medicalReferralTeacher;
      final role = isTeacher
          ? (p.isFemale ? 'المعلمة' : 'المعلم')
          : (p.isFemale ? 'الموظفة' : 'الموظف');
      final title = p.isFemale ? 'السيدة' : 'السيد';
      return [
        'م / فحص ومعالجة',
        'نحيل إليكم ' + role + ' ' + title + ' (' + p.name + ') لغرض إجراء الفحص الطبي اللازم وتقديم المعالجة المناسبة، وتزويدنا بنتيجة الفحص والتوصيات الطبية إن وجدت. مع التقدير.',
      ];
    }
    if (_type == _OfficialLetterType.parentSummons) {
      final p = _student!;
      final child = p.isFemale ? 'ابنتكم' : 'ابنكم';
      return [
        'م / استدعاء',
        'نودّ دعوتكم إلى مراجعة إدارة المدرسة يوم (' + _weekday(_summonsDate) + ')، الموافق (' + _date(_summonsDate) + ')، في تمام الساعة (' + _time() + ')، وذلك لمناقشة أمور تربوية تتعلق بـ' + child + ' (' + p.name + ').',
        'راجين حضوركم في الموعد المحدد، مع التقدير.',
      ];
    }
    final p = _student!;
    switch (_type) {
      case _OfficialLetterType.parentSummons:
        return [];
      case _OfficialLetterType.medicalReferral:
        return [
          'م / فحص ومعالجة',
          'نحيل إليكم ' + _definiteNoun + ' (' + p.name + ')، من الصف (' + p.grade + ') الشعبة (' + p.section + ')، لغرض إجراء الفحص الطبي اللازم وتقديم المعالجة المناسبة، وتزويدنا بنتيجة الفحص والتوصيات الطبية إن وجدت. مع التقدير.',
        ];
      case _OfficialLetterType.studentContinuity:
        final role = _indefiniteNoun;
        final definite = _definiteNoun;
        final pronoun = p.isFemale ? 'هي إحدى' : 'هو أحد';
        final plural = p.isFemale
            ? (_noun == 'طالب' ? 'طالبات' : 'تلميذات')
            : (_noun == 'طالب' ? 'طلاب' : 'تلاميذ');
        final ongoing = p.isFemale ? 'مستمرة' : 'مستمر';
        final guardian = p.isFemale ? 'ولي أمرها' : 'ولي أمره';
        final supplied = p.isFemale ? 'زُوِّدت' : 'زُوِّد';
        return [
          'م / تأييد استمرارية (' + role + ')',
          'نؤيد لكم بأن ' + definite + ' (' + p.name + ')، ' + pronoun + ' ' + plural + ' مدرستنا للعام الدراسي ' + _academicYear.text.trim() + '، و' + ongoing + ' بالدوام في الصف (' + p.grade + ') الشعبة (' + p.section + ').',
          'وبناءً على طلب ' + guardian + '، ' + supplied + ' بهذا التأييد. مع التقدير.',
        ];
      case _OfficialLetterType.medicalReferralTeacher:
      case _OfficialLetterType.medicalReferralEmployee:
      case _OfficialLetterType.teacherContinuity:
      case _OfficialLetterType.employeeContinuity:
        return [];
    }
  }


  pw.Widget _frame(int style, pw.Widget child) {
    if (style == 0) return child;
    final colors = [0xff37474f, 0xff5d4037, 0xff283593, 0xff00695c, 0xffbf360c, 0xff6a1b9a, 0xff2e7d32, 0xff1565c0, 0xff424242, 0xff212121].map((v) => pdf.PdfColor.fromInt(v)).toList();
    final color = colors[(style - 1) % colors.length];
    final radius = style == 3 || style == 7 ? 12.0 : 0.0;
    final inner = pw.Container(
      decoration: pw.BoxDecoration(border: pw.Border.all(color: color, width: style == 2 || style == 5 || style == 8 ? 2.0 : 1.0), borderRadius: pw.BorderRadius.circular(radius)),
      padding: const pw.EdgeInsets.all(9),
      child: child,
    );
    if (style == 2 || style == 5 || style == 8) {
      return pw.Container(decoration: pw.BoxDecoration(border: pw.Border.all(color: color, width: 1)), padding: const pw.EdgeInsets.all(4), child: inner);
    }
    return inner;
  }

  // The EMIS list endpoints used by the pickers omit gender. Fetch the
  // selected person's full record immediately before generating a letter.
  // This keeps the list lightweight and prevents silently issuing a letter
  // with masculine wording when the list DTO has no gender field.
  Future<void> _refreshSelectedPersonGender() async {
    final selected = _employee ? _staff : _student;
    if (selected == null) {
      throw Exception(_employee
          ? 'يرجى اختيار المعلم أو الموظف.'
          : 'يرجى اختيار الصف والشعبة والطالب.');
    }

    final endpoint = _employee ? 'employee/getemployee/' : 'student/getstudent/';
    final uri = Uri.parse(
      'https://emis.moedu.gov.iq/api/' + endpoint +
          Uri.encodeComponent(selected.id),
    );
    final response = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 25));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('تعذر جلب بيانات الجنس من EMIS (HTTP ${response.statusCode}).');
    }

    final decoded = _unwrap(jsonDecode(utf8.decode(response.bodyBytes)));
    if (decoded is! Map) {
      throw Exception('استجابة بيانات الشخص الكاملة من EMIS غير صالحة.');
    }
    final details = Map<String, dynamic>.from(decoded);
    final gender = _genderText(details);
    const femaleValues = <String>{
      '2', 'أنثى', 'انثى', 'female', 'f', 'بنات', 'امرأة', 'امرأه',
    };
    const maleValues = <String>{'1', 'ذكر', 'male', 'm', 'بنين'};
    if (!femaleValues.contains(gender) && !maleValues.contains(gender)) {
      throw Exception(
        'لم يُرجع EMIS قيمة جنس واضحة للشخص المختار؛ أُوقف إنشاء الكتاب لتجنب صياغة مخاطبة خاطئة.',
      );
    }

    final updated = _LetterPerson(
      id: selected.id,
      name: selected.name,
      grade: selected.grade,
      section: selected.section,
      father: selected.father,
      grandfather: selected.grandfather,
      greatGrandfather: selected.greatGrandfather,
      isFemale: femaleValues.contains(gender),
      isContract: _employee ? _isContract(details) || selected.isContract : false,
    );

    if (!mounted) return;
    // Store the verified student directly before updating the list. The
    // selected-person getter prioritizes this object during PDF composition.
    if (!_employee) _verifiedStudent = updated;
    setState(() {
      if (_employee) {
        _employees = _employees
            .map((person) => person.id == updated.id ? updated : person)
            .toList();
      } else {
        _students = _students
            .map((person) => person.id == updated.id ? updated : person)
            .toList();
      }
    });
  }

  Future<Uint8List> _generatePdfBytes() async {
    await _refreshSelectedPersonGender();
    final person = _employee ? _staff : _student;
    if (person == null) {
      throw Exception(_employee ? 'يرجى اختيار المعلم أو الموظف.' : 'يرجى اختيار الصف والشعبة والطالب.');
    }
    
    if(_type!=_OfficialLetterType.parentSummons&&_recipient.text.trim().isEmpty)throw Exception('يرجى إدخال الجهة المعنون إليها الكتاب.');
    if (_type == _OfficialLetterType.teacherContinuity && _specialty.text.trim().isEmpty) throw Exception('يرجى إدخال اختصاص المعلم.');
    if(_principalName.isEmpty)throw Exception('لم يتم العثور على اسم المدير في بيانات المدرسة في EMIS.');
      final font=await _font(); final doc=pw.Document();
      final regular=pw.TextStyle(font:font,fontSize:15,lineSpacing:5);
      final bold=pw.TextStyle(font:font,fontSize:16,fontWeight:pw.FontWeight.bold);
      final small=pw.TextStyle(font:font,fontSize:13,fontWeight:pw.FontWeight.bold);
      pw.MemoryImage? logo;
      if(_logoPath!=null&&await File(_logoPath!).exists())logo=pw.MemoryImage(await File(_logoPath!).readAsBytes());
      if(_type!=_OfficialLetterType.parentSummons){final serial=int.tryParse(_letterNumber.text.trim())??-1;if(serial<0)throw Exception('يرجى إدخال عدد صحيح غير سالب.');}
      final body=_body();
      doc.addPage(pw.Page(
        pageFormat:pdf.PdfPageFormat.a4,
        margin:const pw.EdgeInsets.fromLTRB(48,42,48,48),
        theme:pw.ThemeData.withFont(base:font,bold:font),
        build:(context)=>pw.Directionality(
          textDirection:pw.TextDirection.rtl,
          child:_frame(_frameStyle,pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
            pw.SizedBox(height:76,child:pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.center,children:[
              pw.Expanded(child:pw.Align(alignment:pw.Alignment.centerRight,child:pw.Text(_schoolName.isEmpty?'إدارة المدرسة':_schoolName,style:bold,textAlign:pw.TextAlign.right))),
              pw.SizedBox(width:10),
              if(logo!=null)pw.Container(width:58,height:58,alignment:pw.Alignment.center,child:pw.Image(logo,fit:pw.BoxFit.contain)) else pw.SizedBox(width:58),
            ])),
            pw.SizedBox(height:18),
            if(_type!=_OfficialLetterType.parentSummons)...[
              pw.Align(alignment:pw.Alignment.centerLeft,child:pw.Directionality(textDirection:pw.TextDirection.rtl,child:pw.Text('العدد: '+_letterNumber.text.trim(),style:regular))),
              pw.SizedBox(height:6),
              pw.Align(alignment:pw.Alignment.centerLeft,child:pw.Directionality(textDirection:pw.TextDirection.rtl,child:pw.Text('التاريخ: '+_date(_letterDate),style:regular))),
            ],
            pw.SizedBox(height:20),
            pw.Center(child:pw.Text(_type==_OfficialLetterType.parentSummons?'إلى / ولي أمر '+_definiteNoun+' ('+_student!.name+')':'إلى / '+_recipient.text.trim(),style:bold,textAlign:pw.TextAlign.center)),
            pw.SizedBox(height:24),
            ...body.map((line)=>pw.Padding(padding:const pw.EdgeInsets.only(bottom:16),child:pw.Text(line,style:line.startsWith('م /')?bold:regular,textAlign:(line.startsWith('م /')||line.startsWith('مع التقدير'))?pw.TextAlign.center:pw.TextAlign.right))),
            pw.Spacer(),
            pw.Align(alignment:pw.Alignment.bottomLeft,child:pw.Padding(padding:const pw.EdgeInsets.only(left:42.5,bottom:36),child:pw.Directionality(textDirection:pw.TextDirection.rtl,child:pw.Column(mainAxisSize:pw.MainAxisSize.min,children:[pw.Text('مدير المدرسة',style:small),pw.SizedBox(height:4),pw.Text(_principalName,style:small,textAlign:pw.TextAlign.center)])))), 
          ])),
        ),
      ));
      final bytes=Uint8List.fromList(await doc.save()); if(bytes.isEmpty)throw StateError('ملف PDF فارغ.');
      return bytes;
  }

  Future<void> _advanceLetterNumber() async {
    if (_type == _OfficialLetterType.parentSummons) return;
    final serial = int.tryParse(_letterNumber.text.trim()) ?? 0;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('official_letters_serial_' + widget.schoolId, serial + 1);
    if (mounted) setState(() => _letterNumber.text = (serial + 1).toString());
  }

  Future<void> _sharePdf(Uint8List bytes, String filename) async {
    final dir = await getTemporaryDirectory();
    final file = File(dir.path + '/' + filename);
    await file.writeAsBytes(bytes, flush: true);
    await Share.shareXFiles([XFile(file.path, mimeType: 'application/pdf')], text: _title);
    await _advanceLetterNumber();
  }

  Future<void> _openPdfPreview(Uint8List bytes, String filename) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (previewContext) => EmisPageScaffold(
        appBar: EmisPageAppBar(icon: Icons.description_rounded, 
          title: const Text('معاينة الكتاب الرسمي'),
          actions: [
            IconButton(
              tooltip: 'مشاركة PDF',
              icon: const Icon(Icons.share_outlined),
              onPressed: () async {
                try {
                  await _sharePdf(bytes, filename);
                  if (previewContext.mounted) Navigator.of(previewContext).pop();
                } catch (e) {
                  if (mounted) _toast('تعذرت مشاركة الملف: ' + e.toString(), true);
                }
              },
            ),
            IconButton(
              tooltip: 'طباعة PDF',
              icon: const Icon(Icons.print_outlined),
              onPressed: () async {
                try {
                  final printed = await Printing.layoutPdf(onLayout: (_) async => bytes, name: filename);
                  if (printed) {
                    await _advanceLetterNumber();
                    if (previewContext.mounted) Navigator.of(previewContext).pop();
                  }
                } catch (e) {
                  if (mounted) _toast('تعذرت طباعة الملف: ' + e.toString(), true);
                }
              },
            ),
          ],
        ),
        body: PdfPreview(
          build: (_) async => bytes,
          canChangePageFormat: false,
          canChangeOrientation: false,
          allowPrinting: false,
          allowSharing: false,
        ),
      ),
    ));
  }

  Future<void> _runPdfAction(String action) async {
    if (_busy.value) return;
    _busy.value = true;
    try {
      final bytes = await _generatePdfBytes();
      final person = _type == _OfficialLetterType.parentSummons ? null : (_employee ? _staff : _student);
      final safeTitle = _title.replaceAll(RegExp(r'[^\u0600-\u06FF0-9_-]'), '_');
      final safeName = person?.name.replaceAll(RegExp(r'\s+'), '_') ?? 'ولي_أمر';
      final filename = safeTitle + '_' + safeName + '.pdf';
      if (action == 'save') {
        final path = await EmisFileStorage.saveBytes(dialogTitle: 'اختر مكان حفظ كتاب PDF', fileName: filename, bytes: bytes);
        if (path == null || path.trim().isEmpty) { _toast('تم إلغاء حفظ ملف PDF.'); return; }
        _toast('تم حفظ كتاب PDF بنجاح في: ' + path);
        await _advanceLetterNumber();
      } else if (action == 'preview') {
        await _openPdfPreview(bytes, filename);
      }
    } catch (e, st) {
      debugPrint('Official PDF action failed: ' + e.toString());
      debugPrintStack(stackTrace: st);
      _toast('تعذر تنفيذ العملية: ' + e.toString(), true);
    } finally { _busy.value = false; }
  }

  void _toast(String s,[bool error=false]){
    if(!mounted)return;ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s,textDirection:TextDirection.rtl),backgroundColor:error?Colors.red.shade700:null,duration:const Duration(seconds:5)));
  }

  Widget _card(String title, List<Widget> children) =>
      EmisSection(title: title, icon: Icons.description_outlined, children: children);
  Widget _destination() => Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    DropdownButtonFormField<String>(value:_destinations.contains(_recipient.text.trim())?_recipient.text.trim():null,isExpanded:true,decoration:const InputDecoration(labelText:'اختر جهة محفوظة (إن وجدت)',border:OutlineInputBorder(),prefixIcon:Icon(Icons.list_alt_outlined)),items:_destinations.map((v)=>DropdownMenuItem(value:v,child:Text(v,overflow:TextOverflow.ellipsis))).toList(),onChanged:(v){if(v!=null)setState(()=>_recipient.text=v);}),
    const SizedBox(height:10),
    TextField(controller:_recipient,decoration:const InputDecoration(labelText:'الجهة المعنون إليها الكتاب / إضافة جهة جديدة',border:OutlineInputBorder(),prefixIcon:Icon(Icons.account_balance_outlined)),onChanged:(_)=>setState((){})),
    Align(alignment:Alignment.centerLeft,child:Wrap(spacing:8,children:[
      TextButton.icon(onPressed:_saveDestination,icon:const Icon(Icons.bookmark_add_outlined),label:const Text('حفظ الجهة')),
      if(_destinations.isNotEmpty)PopupMenuButton<String>(tooltip:'حذف جهة محفوظة',onSelected:_deleteDestination,itemBuilder:(c)=>_destinations.map((v)=>PopupMenuItem(value:v,child:Text('حذف: '+v))).toList(),child:const Padding(padding:EdgeInsets.all(8),child:Text('إدارة الجهات المحفوظة'))),
    ])),
  ]);

  Widget _studentPicker(){
    final sections=_sections(_grade);
    return _card('بيانات الطالب',[
      if(_loading)const LinearProgressIndicator(),
      DropdownButtonFormField<String>(value:_grades.contains(_grade)?_grade:null,isExpanded:true,decoration:const InputDecoration(labelText:'الصف الدراسي',border:OutlineInputBorder(),prefixIcon:Icon(Icons.school_outlined)),items:_grades.map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v)=>setState(() { _grade=v; final opts=_sections(v); _section=opts.isEmpty?null:opts.first; _syncStudent(); })),
      const SizedBox(height:10),
      DropdownButtonFormField<String>(value:sections.contains(_section)?_section:null,isExpanded:true,decoration:const InputDecoration(labelText:'الشعبة',border:OutlineInputBorder(),prefixIcon:Icon(Icons.groups_outlined)),items:sections.map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v)=>setState(() { _section=v; _syncStudent(); })),
      const SizedBox(height:10),
      DropdownButtonFormField<String>(value:_sectionStudents.any((p)=>p.id==_studentId)?_studentId:null,isExpanded:true,decoration:const InputDecoration(labelText:'اسم الطالب',border:OutlineInputBorder(),prefixIcon:Icon(Icons.person_outline)),items:_sectionStudents.map((p)=>DropdownMenuItem(value:p.id,child:Text(p.name,overflow:TextOverflow.ellipsis))).toList(),onChanged:(v)=>setState(() { _studentId=v; _syncStudent(); })),
      if(_student!=null)Text('الاسم الرباعي من EMIS: '+_student!.name,style:const TextStyle(fontWeight:FontWeight.w700)),
    ]);
  }

  Widget _employeePicker()=>_card(_teacher?'اختيار المعلم':'اختيار الموظف',[
    if(_loadingEmployees)const LinearProgressIndicator(),
    DropdownButtonFormField<String>(value:_employees.any((p)=>p.id==_employeeId)?_employeeId:null,isExpanded:true,decoration:InputDecoration(labelText:_teacher?'اسم المعلم':'اسم الموظف',border:const OutlineInputBorder(),prefixIcon:const Icon(Icons.badge_outlined)),items:_employees.map((p)=>DropdownMenuItem(value:p.id,child:Text(p.name,overflow:TextOverflow.ellipsis))).toList(),onChanged:(v)=>setState(()=>_employeeId=v)),
    TextButton.icon(onPressed:_loadingEmployees?null:_loadEmployees,icon:const Icon(Icons.refresh),label:const Text('إعادة تحميل الأسماء من EMIS')),
    if(_staff!=null)Text('الاسم الثلاثي من EMIS: '+_staff!.name,style:const TextStyle(fontWeight:FontWeight.w700)),
  ]);

  @override
  Widget build(BuildContext context)=>Directionality(textDirection:TextDirection.rtl,child:EmisPageScaffold(
    appBar:EmisPageAppBar(icon: Icons.description_rounded, title:const Text('المخاطبات والكتب الرسمية'),centerTitle:true),
    body:ListView(padding:const EdgeInsets.all(16),children:[
      _card('نوع الكتاب الرسمي',[
        DropdownButtonFormField<_OfficialLetterType>(value:_type,isExpanded:true,decoration:const InputDecoration(border:OutlineInputBorder(),prefixIcon:Icon(Icons.description_outlined)),items:const [
          DropdownMenuItem(value:_OfficialLetterType.parentSummons,child:Text('استدعاء ولي أمر')),
          DropdownMenuItem(value:_OfficialLetterType.medicalReferral,child:Text('فحص ومعالجة تلميذ/طالب')),
          DropdownMenuItem(value:_OfficialLetterType.medicalReferralTeacher,child:Text('فحص ومعالجة معلم')),
          DropdownMenuItem(value:_OfficialLetterType.medicalReferralEmployee,child:Text('فحص ومعالجة موظف')),
          DropdownMenuItem(value:_OfficialLetterType.studentContinuity,child:Text('تأييد استمرارية')),
          DropdownMenuItem(value:_OfficialLetterType.teacherContinuity,child:Text('تأييد استمرارية معلم')),
          DropdownMenuItem(value:_OfficialLetterType.employeeContinuity,child:Text('تأييد استمرارية موظف')),
        ],onChanged:_changeType),
        if(!_employee)...[
          const SizedBox(height:10),
          DropdownButtonFormField<String>(value:_noun,decoration:const InputDecoration(labelText:'المصطلح المستخدم',border:OutlineInputBorder()),items:const [DropdownMenuItem(value:'تلميذ',child:Text('تلميذ')),DropdownMenuItem(value:'طالب',child:Text('طالب'))],onChanged:(v){if(v!=null)_saveNoun(v);}),
        ],
      ]),
      if (_employee) _employeePicker() else _studentPicker(),
      _card('تفاصيل الكتاب',[
        if(_type==_OfficialLetterType.parentSummons)...[
          OutlinedButton.icon(onPressed:_pickDate,icon:const Icon(Icons.calendar_month),label:Text('موعد الحضور: '+_date(_summonsDate))),
          OutlinedButton.icon(onPressed:_pickTime,icon:const Icon(Icons.access_time),label:Text('وقت الحضور: '+_time())),
        ] else ...[
          _destination(),
          if (_type == _OfficialLetterType.teacherContinuity) ...[
            const SizedBox(height:10),
            TextField(controller: _specialty, decoration: const InputDecoration(labelText: 'الاختصاص', hintText: 'مثال: اللغة العربية', border: OutlineInputBorder(), prefixIcon: Icon(Icons.menu_book_outlined))),
          ],
          if (_type != _OfficialLetterType.medicalReferral && _type != _OfficialLetterType.medicalReferralEmployee) ...[
            const SizedBox(height:10),
            TextField(controller:_academicYear,decoration:const InputDecoration(labelText:'العام الدراسي',hintText:'2026-2027',border:OutlineInputBorder(),prefixIcon:Icon(Icons.school_outlined))),
          ],
        ],
      ]),
      if(_type!=_OfficialLetterType.parentSummons)_card('عدد الكتاب وتاريخه',[
        TextField(controller:_letterNumber,keyboardType:TextInputType.number,inputFormatters:[FilteringTextInputFormatter.digitsOnly],decoration:const InputDecoration(labelText:'العدد (قيمة رقمية قابلة للتعديل)',border:OutlineInputBorder(),prefixIcon:Icon(Icons.numbers))),
        const SizedBox(height:10),
        OutlinedButton.icon(onPressed:_pickLetterDate,icon:const Icon(Icons.calendar_month),label:Text('تاريخ الكتاب: '+_date(_letterDate))),
      ]),

      _card('إطار صفحة الكتاب',[
        DropdownButtonFormField<int>(value:_frameStyle,isExpanded:true,decoration:const InputDecoration(labelText:'اختر إطاراً للصفحة',border:OutlineInputBorder(),prefixIcon:Icon(Icons.border_outer)),items:const [
          DropdownMenuItem(value:0,child:Text('بدون إطار')),
          DropdownMenuItem(value:1,child:Text('إطار كلاسيكي رفيع')),
          DropdownMenuItem(value:2,child:Text('إطار مزدوج رسمي')),
          DropdownMenuItem(value:3,child:Text('إطار بزوايا دائرية')),
          DropdownMenuItem(value:4,child:Text('إطار أنيق بلون بني')),
          DropdownMenuItem(value:5,child:Text('إطار مزدوج عريض')),
          DropdownMenuItem(value:6,child:Text('إطار تركوازي')),
          DropdownMenuItem(value:7,child:Text('إطار ناعم بزوايا دائرية')),
          DropdownMenuItem(value:8,child:Text('إطار رسمي مزدوج')),
        ],onChanged:(v){if(v!=null)setState(()=>_frameStyle=v);}),
        const SizedBox(height:6),
        const Text('يظهر الإطار داخل حدود آمنة بعيداً عن الشعار ومحتوى الكتاب.',style:TextStyle(fontSize:12,fontWeight:FontWeight.w700)),
      ]),
      _card('شعار المدرسة',[
        Row(children:[
          if(_logoPath!=null&&File(_logoPath!).existsSync())Container(width:58,height:58,margin:const EdgeInsets.only(left:8),child:Image.file(File(_logoPath!),fit:BoxFit.contain)) else const Icon(Icons.image_outlined,size:38),
          const Expanded(child:Text('يمكن إضافة شعار المدرسة ليظهر أعلى يسار صفحة PDF.')),
          OutlinedButton.icon(onPressed:_chooseLogo,icon:const Icon(Icons.upload_file),label:const Text('اختيار')),
          if(_logoPath!=null)IconButton(onPressed:_removeLogo,icon:const Icon(Icons.delete_outline)),
        ]),
      ]),
      _card('البيانات الرسمية من EMIS',[
        ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.school_outlined),title:const Text('اسم المدرسة — يمين PDF'),subtitle:Text(_schoolName.isEmpty?'غير متوفر':_schoolName)),
        ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.person_pin_outlined),title:const Text('اسم المدير — أسفل يسار PDF'),subtitle:Text(_principalName.isEmpty?'جارٍ التحميل أو غير متوفر':_principalName)),
        if(!_loading&&_principalName.isEmpty)Text('لن يمكن إنشاء الكتاب حتى تتوفر بيانات المدير في EMIS.',style:TextStyle(color:Colors.red.shade700,fontSize:11)),
      ]),
      const SizedBox(height:8),

      ValueListenableBuilder<bool>(valueListenable:_busy,builder:(context,busy,_)=>Column(children:[
        SizedBox(height:50,width:double.infinity,child:FilledButton.icon(onPressed:busy||_loading||(_employee&&_loadingEmployees)?null:()=>_runPdfAction('save'),icon:const Icon(Icons.save_alt),label:const Text('حفظ ملف PDF'))),
        const SizedBox(height:8),
        SizedBox(height:48,width:double.infinity,child:OutlinedButton.icon(onPressed:busy||_loading?null:()=>_runPdfAction('preview'),icon:const Icon(Icons.preview_outlined),label:const Text('معاينة الكتاب'))),
        if(busy)const Padding(padding:EdgeInsets.only(top:8),child:LinearProgressIndicator()),
      ])),

      const SizedBox(height:12),
    ]),
  ));
}
