import 'emis_page_design.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'emis_http.dart' as http;
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:excel_community/excel_community.dart' as xls;
import 'emis_appointment_date.dart';
import 'package:pdf/widgets.dart' as pw;

import 'app_core.dart';
import 'emis_options.dart';
import 'emis_file_storage.dart';
import 'excel_a4_layout.dart';

enum EmisArchiveType { students, teachers, employees }
enum _StudentArchiveScope { section, stage, school }

class EmisArchiveScreen extends StatefulWidget {
  final String token;
  final String schoolId;
  final String schoolName;
  final EmisArchiveType type;
  final List<dynamic> records;

  const EmisArchiveScreen({
    super.key,
    required this.token,
    required this.schoolId,
    required this.type,
    required this.records,
    this.schoolName = '',
  });

  @override
  State<EmisArchiveScreen> createState() => _EmisArchiveScreenState();
}

class _ArchiveField {
  final String label;
  final String value;
  const _ArchiveField(this.label, this.value);
}

class _EmisArchiveScreenState extends State<EmisArchiveScreen> {
  static const _blue = Color(0xFF168FC2);
  static const _purple = Color(0xFF6750A4);

  late List<Map<String, dynamic>> _records;
  _StudentArchiveScope _scope = _StudentArchiveScope.section;
  String? _stage;
  String? _room;
  bool _working = false;
  String _loadedSchoolName = '';
  Future<void>? _schoolInfoFuture;
  double _progress = 0;
  String _status = '';

  bool get _isStudent => widget.type == EmisArchiveType.students;
  bool get _isTeacher => widget.type == EmisArchiveType.teachers;
  String get _entityLabel => _isStudent ? 'الطلاب والتلاميذ' : (_isTeacher ? 'المعلمين' : 'الموظفين');

  Map<String, String> get _headers => {
    'Authorization': widget.token.toLowerCase().startsWith('bearer ')
        ? widget.token : 'Bearer ${widget.token}',
    'Accept': 'application/json, text/plain, */*',
  };

  @override
  void initState() {
    super.initState();
    _records = widget.records.whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e)).toList();
    if (_isStudent && _records.isNotEmpty) {
      if (_stages.isEmpty) {
        _scope = _StudentArchiveScope.school;
      } else {
        _stage = _stages.first;
        _room = _rooms.isEmpty ? null : _rooms.first;
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _schoolInfoFuture = _loadSchoolInformation();
      if (_records.isEmpty) _loadRecordsFromEmis();
    });
  }

  Future<void> _loadSchoolInformation() async {
    try {
      final response = await http.get(
        Uri.parse('https://emis.moedu.gov.iq/api/school/getschoolinformation/${Uri.encodeQueryComponent(widget.schoolId)}'),
        headers: _headers,
      ).timeout(const Duration(seconds: 18));
      if (response.statusCode < 200 || response.statusCode >= 300) return;
      final data = _unwrap(jsonDecode(utf8.decode(response.bodyBytes)));
      if (data is! Map) return;
      final name = _first(Map<String, dynamic>.from(data), ['schoolName', 'name', 'entityName', 'title']);
      if (name.isNotEmpty && mounted) setState(() => _loadedSchoolName = name);
    } catch (_) {}
  }

  Future<void> _loadRecordsFromEmis() async {
    if (!mounted || _working) return;
    setState(() { _working = true; _status = 'جاري تحميل السجلات من EMIS...'; });
    try {
      final uri = _isStudent
          ? Uri.parse('https://emis.moedu.gov.iq/api/student/getstudents?page=1&rowsPerPage=5000&sortBy=id&sortOrder=desc&entityId=${Uri.encodeQueryComponent(widget.schoolId)}')
          : Uri.parse('https://emis.moedu.gov.iq/api/employee/getemployeesbyentities?page=1&rowsPerPage=2000&sortBy=id&sortOrder=desc&entityId=${Uri.encodeQueryComponent(widget.schoolId)}&isTeacher=${_isTeacher ? 'true' : 'false'}');
      final response = await http.get(uri, headers: _headers)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('HTTP ${response.statusCode}');
      }
      final data = _unwrap(jsonDecode(utf8.decode(response.bodyBytes)));
      final list = data is List ? data : (data is Map && data['items'] is List ? data['items'] : const []);
      if (mounted) setState(() {
        _records = list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        if (_isStudent) {
          if (_stages.isEmpty) {
            _scope = _StudentArchiveScope.school;
            _stage = null;
            _room = null;
          } else {
            _stage = _stages.first;
            _room = _rooms.isEmpty ? null : _rooms.first;
          }
        }
      });
      if (_records.isEmpty) _toast('لم يعثر EMIS على سجلات ضمن هذه المدرسة.', true);
    } catch (e) {
      _toast('تعذر تحميل السجلات من EMIS: $e', true);
    } finally {
      if (mounted) setState(() { _working = false; _status = ''; });
    }
  }

  String _v(dynamic value) {
    if (value == null || value is Map || value is List) return '';
    final s = value.toString().trim();
    return s.isEmpty || s.toLowerCase() == 'null' || s == '-' ? '' : s;
  }

  String _first(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = _v(map[key]);
      if (value.isNotEmpty && value != '0') return value;
    }
    return '';
  }

  Map<String, dynamic> _nested(Map<String, dynamic> map, String key) =>
      map[key] is Map ? Map<String, dynamic>.from(map[key] as Map) : <String, dynamic>{};

  String _stageOf(Map<String, dynamic> s) =>
      _first(s, ['_stageName', 'studentStage', 'stageName', 'stage', 'stageDisplayName']);
  String _roomOf(Map<String, dynamic> s) =>
      _first(s, ['_classRoomName', 'classRoomName', 'classRoom', 'classroom', 'classRoomDisplayName']);

  String _sortKey(String value) => value
      .replaceAll(RegExp('[أإآٱ]'), 'ا').replaceAll('ى', 'ي')
      .replaceAll('ة', 'ه').toLowerCase();

  List<String> get _stages => (_records.map(_stageOf).where((e) => e.isNotEmpty).toSet().toList()
    ..sort((a, b) => _sortKey(a).compareTo(_sortKey(b))));
  List<String> get _rooms => (_records.where((e) => _stage == null || _stageOf(e) == _stage)
    .map(_roomOf).where((e) => e.isNotEmpty).toSet().toList()
    ..sort((a, b) => _sortKey(a).compareTo(_sortKey(b))));

  List<Map<String, dynamic>> get _selectedRecords {
    if (!_isStudent || _scope == _StudentArchiveScope.school) return _records;
    return _records.where((s) {
      if (_stage == null || _stageOf(s) != _stage) return false;
      return _scope == _StudentArchiveScope.stage || (_room != null && _roomOf(s) == _room);
    }).toList();
  }

  String get _schoolName {
    if (widget.schoolName.trim().isNotEmpty) return widget.schoolName.trim();
    if (_loadedSchoolName.trim().isNotEmpty) return _loadedSchoolName.trim();
    for (final record in _records) {
      final name = _first(record, ['schoolName', 'assignedEntityName', 'entityName', 'entityFullName', 'school']);
      if (name.isNotEmpty) return name;
    }
    return 'المدرسة رقم ${widget.schoolId}';
  }

  dynamic _unwrap(dynamic value) {
    var current = value;
    for (var i = 0; i < 6; i++) {
      if (current is! Map) break;
      if (current['data'] != null) { current = current['data']; continue; }
      if (current['result'] != null) { current = current['result']; continue; }
      break;
    }
    return current;
  }

  Future<Map<String, dynamic>> _loadDetails(Map<String, dynamic> record, {bool strict = false}) async {
    final id = _v(record['id']);
    if (id.isEmpty) {
      if (strict) throw Exception('أحد السجلات لا يحتوي على معرف صالح');
      return record;
    }
    final endpoint = _isStudent
        ? 'https://emis.moedu.gov.iq/api/student/getstudent/$id'
        : 'https://emis.moedu.gov.iq/api/employee/getemployee/$id';
    try {
      final response = await http.get(Uri.parse(endpoint), headers: _headers)
          .timeout(const Duration(seconds: 18));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (strict) throw Exception('تعذر تحميل تفاصيل أحد السجلات');
        return record;
      }
      final decoded = _unwrap(jsonDecode(utf8.decode(response.bodyBytes)));
      if (decoded is! Map) {
        if (strict) throw Exception('استجابة تفاصيل غير صالحة');
        return record;
      }
      final detail = Map<String, dynamic>.from(decoded);
      return {...record, ...detail};
    } catch (_) {
      if (strict) rethrow;
      return record;
    }
  }

  Future<List<Map<String, dynamic>>> _loadAllDetails(List<Map<String, dynamic>> source, {bool strict = false}) async {
    final result = List<Map<String, dynamic>?>.filled(source.length, null);
    var next = 0;
    var done = 0;
    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= source.length) return;
        result[index] = await _loadDetails(source[index], strict: strict);
        done++;
        if (mounted) setState(() {
          _progress = 0.08 + (done / math.max(1, source.length)) * 0.42;
          _status = 'جاري استيراد التفاصيل: $done / ${source.length}';
        });
      }
    }
    await Future.wait(List.generate(math.min(4, source.length), (_) => worker()));
    return result.whereType<Map<String, dynamic>>().toList();
  }

  String _date(dynamic value) {
    final raw = _v(value);
    if (raw.isEmpty) return '';
    final match = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})').firstMatch(raw);
    if (match != null) {
      return '${match.group(1)}-${match.group(2)!.padLeft(2, '0')}-${match.group(3)!.padLeft(2, '0')}';
    }
    return raw.split('T').first;
  }

  String _selectedValue(dynamic value) {
    final raw = _v(value);
    if (raw.isEmpty) return '';
    if (value is bool || raw == '0' || raw == '1' || raw.toLowerCase() == 'true' || raw.toLowerCase() == 'false') {
      final yes = value == true || raw == '1' || raw.toLowerCase() == 'true';
      return yes ? 'نعم' : 'لا';
    }
    return raw;
  }

  /// Resolve an EMIS option ID to its visible label using the school's imported catalogs.
  String _dropdownText(String fieldKey, dynamic value, {List<String> extraKeys = const []}) {
    if (value is Map) {
      final direct = _first(Map<String, dynamic>.from(value), [
        'displayName', 'displayNameAr', 'label', 'name', 'nameAr',
        'arabicName', 'text', 'title', 'description', 'optionName',
      ]);
      if (direct.isNotEmpty) return direct;
      value = value['value'] ?? value['id'] ?? value['code'] ??
          value['optionId'] ?? value['optionValue'];
    }
    final raw = _v(value);
    if (raw.isEmpty) return '';
    for (final key in <String>[fieldKey, ...extraKeys]) {
      for (final option in AppCore.getDropdownOptions(key)) {
        final optionValue = _first(option, [
          'value', 'id', 'code', 'optionId', 'optionValue', 'itemId',
          'itemValue', 'valueId', 'genderId', 'typeId', 'lookupId',
        ]);
        if (optionValue != raw) continue;
        final label = _first(option, [
          'displayName', 'displayNameAr', 'label', 'name', 'nameAr',
          'arabicName', 'text', 'title', 'description', 'optionName',
          'itemName', 'valueName',
        ]);
        if (label.isNotEmpty) return label;
      }
    }
    return raw;
  }

  String _listValue(dynamic value) {
    if (value is List) return value.map(_v).where((e) => e.isNotEmpty).join('، ');
    return _v(value);
  }

  List<_ArchiveField> _studentFields(Map<String, dynamic> s) {
    final ident = _nested(s, 'identification');
    final address = _nested(s, 'address');
    final needs = <String>[
      if (s['physicalDisability'] == true) 'العوق الفيزيائي',
      if (s['visualDisability'] == true) 'العوق البصري',
      if (s['hearingDisability'] == true) 'العوق السمعي',
      if (s['mentalDisability'] == true) 'العوق الذهني',
      if (s['psychologicalDisability'] == true) 'العوق النفسي',
      if (s['autism'] == true) 'التوحد',
      if (s['learningDifficulty'] == true) 'بطء التعلم',
    ];
    final specialNeeds = _listValue(s['specialNeeds']);
    if (specialNeeds.isNotEmpty) needs.add(specialNeeds);
    return [
      _ArchiveField('الاسم *', _first(s, ['name', 'firstName', 'fullName', 'studentName'])),
      _ArchiveField('اسم الأب *', _v(s['fatherName'])),
      _ArchiveField('اسم والد الأب *', _v(s['grandFatherName'])),
      _ArchiveField('اسم جد الأب *', _v(s['fathersGrandFatherName'])),
      _ArchiveField('اللقب', _v(s['surName'])),
      _ArchiveField('اسم الأم', _v(s['motherName'])),
      _ArchiveField('اسم والد الأم', _v(s['mothersFatherName'])),
      _ArchiveField('اسم جد الأم', _v(s['mothersGrandFatherName'])),
      _ArchiveField('تاريخ الولادة *', _date(s['dateOfBirth'])),
      _ArchiveField('نوع الهوية', _dropdownText('idType', _first(ident, ['nameOfDocument', 'idType', 'identificationType', 'type']).isEmpty ? _first(s, ['nameOfDocument', 'idType', 'identificationType']) : _first(ident, ['nameOfDocument', 'idType', 'identificationType', 'type']), extraKeys: ['identificationType'])),
      _ArchiveField('رقم الموحدة / الجنسية', _first(ident, ['idNumber', 'nationalId', 'nationalIdNumber', 'jinsiyaIdNumber', 'birthCertificateNumber', 'otherIdNumber']).isEmpty ? _first(s, ['idNumber', 'nationalId', 'nationalIdNumber']) : _first(ident, ['idNumber', 'nationalId', 'nationalIdNumber', 'jinsiyaIdNumber', 'birthCertificateNumber', 'otherIdNumber'])),
      _ArchiveField('بلد الإصدار', _dropdownText('issuingCountry', _first(ident, ['issuingCountry', 'countryOfIssue']).isEmpty ? s['issuingCountry'] : _first(ident, ['issuingCountry', 'countryOfIssue']))),
      _ArchiveField('السجل', _first(ident, ['record', 'recordNumber']).isEmpty ? _v(s['recordNumber']) : _first(ident, ['record', 'recordNumber'])),
      _ArchiveField('الصحيفة', _first(ident, ['page', 'pageNumber']).isEmpty ? _v(s['pageNumber']) : _first(ident, ['page', 'pageNumber'])),
      _ArchiveField('الرقم الإحصائي', _first(ident, ['statisticalNumber', 'statisticsNumber']).isEmpty ? _v(s['censusNumber']) : _first(ident, ['statisticalNumber', 'statisticsNumber'])),
      _ArchiveField('الجنس *', _dropdownText('gender', _first(s, ['genderName', 'genderText', 'gender']))),
      _ArchiveField('الجنسية', _dropdownText('nationality', s['nationality'])),
      _ArchiveField('دولة التولد', _dropdownText('countryOfBirth', s['countryOfBirth'])),
      _ArchiveField('مسقط الرأس', _first(s, ['homeTown', 'birthPlace', 'birthplace'])),
      _ArchiveField('اللغة الأم', _dropdownText('motherTongue', s['motherTongue'])),
      _ArchiveField('فئة الدم', _dropdownText('bloodGroup', s['bloodGroup'])),
      _ArchiveField('الديانة', _dropdownText('religion', s['religion'])),
      _ArchiveField('رقم الهاتف', _first(address, ['mobilePhoneNumber', 'homePhoneNumber', 'phoneNumber']).isEmpty ? _first(s, ['homePhoneNumber', 'mobilePhoneNumber', 'phoneNumber', 'phone']) : _first(address, ['mobilePhoneNumber', 'homePhoneNumber', 'phoneNumber'])),
      _ArchiveField('لغة الدرس', _dropdownText('studyLanguage', s['studyLanguage'], extraKeys: ['motherTongue'])),
      _ArchiveField('الاحتياجات الخاصة', needs.join('، ')),
      _ArchiveField('المستوى المعيشي', _dropdownText('economicLevel', s['economicLevel'])),
      _ArchiveField('مشمول بمنحة الرعاية الاجتماعية', _selectedValue(s['isCoveredBySocialWelfare'])),
      _ArchiveField('الصف الدراسي', _stageOf(s)),
      _ArchiveField('الشعبة', _roomOf(s)),
      _ArchiveField('المدينة / القرية', _first(address, ['town', 'city', 'village'])),
      _ArchiveField('الحي', _first(address, ['area', 'neighborhood'])),
      _ArchiveField('المحلة', _first(address, ['quarter', 'locality'])),
      _ArchiveField('الزقاق', _first(address, ['street', 'alley'])),
      _ArchiveField('عنوان ١', _first(address, ['address1'])),
      _ArchiveField('عنوان ٢', _first(address, ['address2'])),
      _ArchiveField('أقرب نقطة دالة', _first(address, ['closestLocation', 'landmark'])),
      _ArchiveField('البريد الإلكتروني', _first(address, ['email']).isEmpty ? _v(s['email']) : _first(address, ['email'])),
    ];
  }

  List<_ArchiveField> _employeeFields(Map<String, dynamic> s) {
    final ident = _nested(s, 'identification');
    final address = _nested(s, 'address');
    final emergency = _nested(s, 'emergencyContact');
    return [
      _ArchiveField('الاسم *', _first(s, ['firstName', 'name', 'employeeFullName', 'fullName'])),
      _ArchiveField('اسم الأب', _v(s['fatherName'])),
      _ArchiveField('اسم والد الأب', _v(s['grandFatherName'])),
      _ArchiveField('اسم جد الأب', _v(s['fathersGrandFatherName'])),
      _ArchiveField('اللقب', _v(s['surName'])),
      _ArchiveField('اسم الأم', _v(s['motherName'])),
      _ArchiveField('اسم والد الأم', _v(s['mothersFatherName'])),
      _ArchiveField('اسم جد الأم', _v(s['mothersGrandFatherName'])),
      _ArchiveField('تاريخ الولادة', _date(s['dateOfBirth'])),
      _ArchiveField('نوع الهوية', _dropdownText('idType', _first(ident, ['nameOfDocument', 'idType', 'identificationType', 'type']).isEmpty ? s['idType'] : _first(ident, ['nameOfDocument', 'idType', 'identificationType', 'type']), extraKeys: ['identificationType'])),
      _ArchiveField('بلد الإصدار', _first(ident, ['issuingCountry', 'countryOfIssue']).isEmpty ? _v(s['issuingCountry']) : _first(ident, ['issuingCountry', 'countryOfIssue'])),
      _ArchiveField('رقم الموحدة / الجنسية', _first(ident, ['idNumber', 'nationalId', 'nationalIdNumber']).isEmpty ? _first(s, ['nationalId', 'nationalIdNumber', 'employeeIdNumber']) : _first(ident, ['idNumber', 'nationalId', 'nationalIdNumber'])),
      _ArchiveField('السجل', _first(ident, ['record', 'recordNumber']).isEmpty ? _v(s['recordNumber']) : _first(ident, ['record', 'recordNumber'])),
      _ArchiveField('الصحيفة', _first(ident, ['page', 'pageNumber']).isEmpty ? _v(s['pageNumber']) : _first(ident, ['page', 'pageNumber'])),
      _ArchiveField('الرقم العائلي', _first(ident, ['familyNumber', 'familyBookNumber']).isEmpty ? _v(s['familyNumber']) : _first(ident, ['familyNumber', 'familyBookNumber'])),
      _ArchiveField('الرقم الوظيفي', _first(s, ['employeeIdNumber', 'employeeNumber', 'employeeCode'])),
      _ArchiveField('الجنس', _dropdownText('gender', s['gender'])),
      _ArchiveField('الجنسية', _v(s['nationality'])),
      _ArchiveField('دولة التولد', _v(s['countryOfBirth'])),
      _ArchiveField('مسقط الرأس', _first(s, ['homeTown', 'birthPlace'])),
      _ArchiveField('اللغة الأم', _v(s['motherTongue'])),
      _ArchiveField('الحالة الاجتماعية', _dropdownText('maritalStatus', s['maritalStatus'])),
      _ArchiveField('فئة الدم', _v(s['bloodGroup'])),
      _ArchiveField('الديانة', _v(s['religion'])),
      _ArchiveField('نوع التوظيف', _dropdownText('employmentType', s['employmentType'])),
      _ArchiveField('نوع الموظف', _dropdownText('employeeCategory', s['employeeCategory'] ?? s['employeeType'])),
      _ArchiveField('الحالة الوظيفية', _dropdownText('employmentStatus', _first(s, ['currentEmploymentStatus', 'status']), extraKeys: ['status'])),
      _ArchiveField('المسمى الوظيفي', _first(s, ['jobDesignation', 'jobTitle', 'positionTitle'])),
      _ArchiveField('الدرجة الوظيفية', _dropdownText('employmentGrade', s['employmentGrade'] ?? s['grade'])),
      _ArchiveField('التصنيف', _dropdownText('classification', s['classification'])),
      _ArchiveField('العنوان الوظيفي', _dropdownText('positionType', _first(s, ['positionType', 'currentEmploymentPosition', 'jobTitle', 'employmentTitle']))),
      _ArchiveField('المنصب الحالي', _dropdownText('currentPosition', _first(s, ['currentPosition', 'position']))),
      _ArchiveField('اسم المدرسة', _schoolName),
      _ArchiveField('تاريخ أول تعيين', emisAppointmentDate(s) ?? ''),
      _ArchiveField('التحصيل الدراسي', _dropdownText('educationLevel', s['educationLevel'] ?? s['academicAchievement'])),
      _ArchiveField('اسم الكلية / المعهد', _first(s, ['universityName', 'collegeName', 'instituteName', 'college'])),
      _ArchiveField('سنة التخرج', _v(s['graduationYear'])),
      _ArchiveField('الاختصاص', _dropdownText('specialization', s['specialization'] ?? s['specialty'])),
      _ArchiveField('ذوي الاحتياجات الخاصة', _v(s['specialNeedsInformation']).isEmpty ? 'لا يوجد' : 'يوجد'),
      _ArchiveField('التفاصيل', _first(s, ['specialNeedsInformation', 'specialNeedsDetails', 'disabilityDetails'])),
      _ArchiveField('جهة الاتصال الطوارئ', _first(emergency, ['name', 'contactName']).isEmpty ? _v(s['emergencyContactName']) : _first(emergency, ['name', 'contactName'])),
      _ArchiveField('صلة جهة الطوارئ', _first(emergency, ['relationship', 'relation']).isEmpty ? _v(s['emergencyContactRelationship']) : _first(emergency, ['relationship', 'relation'])),
      _ArchiveField('رقم هاتف الطوارئ', _first(emergency, ['phone', 'phoneNumber']).isEmpty ? _first(s, ['emergencyContactPhoneNumber', 'emergencyContactPhone']) : _first(emergency, ['phone', 'phoneNumber'])),
      _ArchiveField('المدينة / القرية', _first(address, ['town', 'city', 'village'])),
      _ArchiveField('الحي', _first(address, ['area', 'neighborhood'])),
      _ArchiveField('المحلة', _first(address, ['quarter', 'locality'])),
      _ArchiveField('الزقاق', _first(address, ['street', 'alley'])),
      _ArchiveField('عنوان حالي', _first(address, ['address1', 'address2'])),
      _ArchiveField('أقرب نقطة دالة', _first(address, ['closestLocation', 'landmark'])),
      _ArchiveField('رقم هاتف', _first(address, ['mobilePhoneNumber', 'homePhoneNumber', 'phoneNumber']).isEmpty ? _first(s, ['mobilePhoneNumber', 'phone', 'phoneNumber']) : _first(address, ['mobilePhoneNumber', 'homePhoneNumber', 'phoneNumber'])),
      _ArchiveField('البريد الإلكتروني', _first(address, ['email']).isEmpty ? _v(s['email']) : _first(address, ['email'])),
    ];
  }

  List<List<_ArchiveField>> _sections(Map<String, dynamic> record) {
    if (_isStudent) {
      final fields = _studentFields(record);
      return [
        fields.sublist(0, 9),
        fields.sublist(9, 23),
        fields.sublist(23, 29),
        fields.sublist(29),
      ];
    }
    final fields = _employeeFields(record);
    return [
      fields.sublist(0, 9),
      fields.sublist(9, 24),
      fields.sublist(24, 39),
      fields.sublist(39),
    ];
  }

  List<String> get _sectionTitles => _isStudent
      ? ['أولاً: معلومات الاسم والنسب', 'ثانياً: وثيقة التعريف والبيانات الشخصية', 'ثالثاً: الحالة الاجتماعية والتعليمية والدراسية / الاحتياجات الخاصة (إن وجد)', 'رابعاً: معلومات السكن والعمل']
      : ['أولاً: معلومات الاسم والنسب', 'ثانياً: وثيقة التعريف والبيانات الشخصية', 'ثالثاً: المعلومات الوظيفية والتحصيل الدراسي', 'رابعاً: ذوي الاحتياجات الخاصة والطوارئ والسكن والاتصال'];

  Future<pw.Font> _loadArabicFont() async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/NotoNaskhArabic-EMIS.ttf');
    if (!await file.exists()) {
      final response = await http.get(Uri.parse(
        'https://raw.githubusercontent.com/google/fonts/main/ofl/notonaskharabic/NotoNaskhArabic%5Bwght%5D.ttf',
      )).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) throw Exception('تعذر تحميل خط الاستمارة.');
      await file.writeAsBytes(response.bodyBytes, flush: true);
    }
    final bytes = await file.readAsBytes();
    return pw.Font.ttf(ByteData.sublistView(bytes));
  }

  Future<Uint8List?> _loadPhoto(Map<String, dynamic> record) async {
    final raw = _first(record, ['imageUrl', 'avatarUrl', 'photoUrl', 'image', 'photo']);
    if (raw.isEmpty) return null;
    final url = raw.startsWith('http') ? raw : 'https://emis.moedu.gov.iq${raw.startsWith('/') ? '' : '/'}$raw';
    try {
      final response = await http.get(Uri.parse(url), headers: _headers)
          .timeout(const Duration(seconds: 12));
      if (response.statusCode == 200 && response.bodyBytes.length > 200) return response.bodyBytes;
    } catch (_) {}
    return null;
  }

  pw.Widget _fieldTable(List<_ArchiveField> fields, pw.Font font) {
    final rows = <pw.TableRow>[];
    for (var i = 0; i < fields.length; i += 3) {
      final rowFields = <_ArchiveField>[
        fields[i],
        if (i + 1 < fields.length) fields[i + 1] else const _ArchiveField('', ''),
        if (i + 2 < fields.length) fields[i + 2] else const _ArchiveField('', ''),
      ];
      // PDF Table lays columns from left to right; reverse each row so the
      // first field in the source data is printed in the rightmost column.
      final rtlFields = rowFields.reversed.toList();
      pw.Widget cell(_ArchiveField field) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 4),
        child: pw.Container(
          constraints: const pw.BoxConstraints(minHeight: 17),
          decoration: const pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: pdf.PdfColor(.52, .58, .64), width: .55)),
          ),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Text(field.label, textAlign: pw.TextAlign.right,
                style: pw.TextStyle(font: font, fontSize: 7.2, color: const pdf.PdfColor(.16, .20, .25))),
              pw.SizedBox(width: 3),
              pw.Expanded(child: pw.Text(field.value.isEmpty ? ' ' : field.value,
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(font: font, fontSize: 8.2, fontWeight: pw.FontWeight.bold,
                  color: const pdf.PdfColor(.02, .20, .78)))),
            ],
          ),
        ),
      );
      rows.add(pw.TableRow(children: rtlFields.map(cell).toList()));
    }
    return pw.Table(
      columnWidths: const {
        0: pw.FlexColumnWidth(1),
        1: pw.FlexColumnWidth(1),
        2: pw.FlexColumnWidth(1),
      },
      children: rows,
    );
  }

  pw.Widget _section(String title, List<_ArchiveField> fields, pw.Font font) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      pw.Container(
        padding: const pw.EdgeInsets.symmetric(vertical: 5, horizontal: 8),
        margin: const pw.EdgeInsets.only(top: 7, bottom: 4),
        decoration: const pw.BoxDecoration(color: pdf.PdfColor(.20, .68, .91)),
        child: pw.Text(title, textAlign: pw.TextAlign.center,
          style: pw.TextStyle(font: font, fontSize: 10, fontWeight: pw.FontWeight.bold, color: pdf.PdfColors.white)),
      ),
      _fieldTable(fields, font),
    ],
  );

  pw.Widget _page(Map<String, dynamic> record, pw.Font font, Uint8List? photo,
      Uint8List ministryLogo, Uint8List emisLogo, int index) {
    final title = _isStudent ? 'استمارة معلومات الطالب والتلميذ لنظام EMIS'
        : 'استمارة معلومات الموظفين والمعلمين لنظام EMIS';
    final sections = _sections(record);
    return pw.Directionality(
      textDirection: pw.TextDirection.rtl,
      child: pw.Container(
        decoration: pw.BoxDecoration(border: pw.Border.all(color: pdf.PdfColors.black, width: 1.4)),
        padding: const pw.EdgeInsets.all(7),
        child: pw.Container(
          decoration: pw.BoxDecoration(border: pw.Border.all(color: pdf.PdfColors.grey, width: .55)),
          padding: const pw.EdgeInsets.all(7),
          child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Image(pw.MemoryImage(ministryLogo), width: 48, height: 53, fit: pw.BoxFit.contain),
                pw.SizedBox(width: 5),
                pw.Image(pw.MemoryImage(emisLogo), width: 43, height: 53, fit: pw.BoxFit.contain),
                pw.SizedBox(width: 5),
                pw.Expanded(child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    pw.Text('جمهورية العراق – وزارة التربية',
                      style: pw.TextStyle(font: font, fontSize: 12, fontWeight: pw.FontWeight.bold, color: const pdf.PdfColor(.12, .58, .78))),
                    pw.SizedBox(height: 3),
                    pw.Text(title, textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(font: font, fontSize: 13, fontWeight: pw.FontWeight.bold, color: const pdf.PdfColor(.12, .58, .78))),
                    if (_isStudent) pw.Text('العام الدراسي (٢٠٢٦ - ٢٠٢٧)', style: pw.TextStyle(font: font, fontSize: 9)),
                    pw.Container(width: 180, margin: const pw.EdgeInsets.only(top: 5),
                      child: pw.Divider(color: const pdf.PdfColor(.42, .65, .25), thickness: 2)),
                  ],
                )),
                pw.Container(
                  width: 68, height: 86,
                  decoration: pw.BoxDecoration(border: pw.Border.all(color: pdf.PdfColors.black, width: .8)),
                  child: photo == null
                    ? pw.Center(child: pw.Text('الصورة الشخصية', textAlign: pw.TextAlign.center, style: pw.TextStyle(font: font, fontSize: 8)))
                    : pw.Image(pw.MemoryImage(photo), fit: pw.BoxFit.cover),
                ),
              ],
            ),
            pw.SizedBox(height: 4),
            pw.Row(children: [
              pw.Text('إدارة المدرسة: ', style: pw.TextStyle(font: font, fontSize: 9, fontWeight: pw.FontWeight.bold)),
              pw.Expanded(child: pw.Text(_schoolName, textAlign: pw.TextAlign.right, style: pw.TextStyle(font: font, fontSize: 9, fontWeight: pw.FontWeight.bold))),
            ]),
            for (var i = 0; i < sections.length; i++) _section(_sectionTitles[i], sections[i], font),
            pw.Spacer(),
            pw.Row(children: [
              pw.Expanded(child: pw.Text('ملاحظة: الحقول المصحوبة بنجمة (*) إجبارية لإدخال البيانات في نظام (EMIS)',
                style: pw.TextStyle(font: font, fontSize: 7.5, color: const pdf.PdfColor(.75, .18, .12)))),
              pw.Text('□ تم تسجيله', textDirection: pw.TextDirection.rtl, style: pw.TextStyle(font: font, fontSize: 8)),
            ]),
            if (_isStudent) pw.Container(
              margin: const pw.EdgeInsets.only(top: 5),
              padding: const pw.EdgeInsets.all(5),
              decoration: pw.BoxDecoration(border: pw.Border.all(color: const pdf.PdfColor(.42, .65, .25))),
              child: pw.Text('أتعهد بصحة المعلومات المدونة أعلاه وأتحمل كافة التبعات القانونية.   اسم ولي الأمر والتوقيع: __________________',
                style: pw.TextStyle(font: font, fontSize: 8)),
            ),
            pw.SizedBox(height: 2),
            pw.Text('تسلسل الاستمارة: $index', textAlign: pw.TextAlign.left,
              style: pw.TextStyle(font: font, fontSize: 7, color: pdf.PdfColors.grey)),
          ],
        ),
        ),
      ),
    );
  }

  Future<void> _createArchive() async {
    if (_working || !mounted) return;
    final selected = _selectedRecords;
    if (selected.isEmpty) {
      _toast('لا توجد سجلات ضمن النطاق المحدد.', true);
      return;
    }
    if (_isStudent && _scope != _StudentArchiveScope.school && _stage == null) {
      _toast('اختر الصف الدراسي أولاً.', true);
      return;
    }
    if (_isStudent && _scope == _StudentArchiveScope.section && _room == null) {
      _toast('اختر الشعبة أولاً.', true);
      return;
    }
    setState(() { _working = true; _progress = .02; _status = 'تهيئة الاستمارات...'; });
    try {
      final schoolInfoFuture = _schoolInfoFuture;
      if (schoolInfoFuture != null) await schoolInfoFuture;
      await AppCore.ensureLoaded();
      await AppCore.loadTeacherDropdownOptions(widget.schoolId);
      if (!mounted) return;
      final font = await _loadArabicFont();
      final ministryLogo = (await rootBundle.load('assets/archive/ministry_logo.png')).buffer.asUint8List();
      final emisLogo = (await rootBundle.load('assets/archive/emis_logo.png')).buffer.asUint8List();
      if (!mounted) return;
      setState(() { _progress = .07; _status = 'تحميل بيانات السجلات من EMIS...'; });
      final detailed = await _loadAllDetails(selected);
      if (!mounted) return;
      final document = pw.Document();
      for (var i = 0; i < detailed.length; i++) {
        final record = detailed[i];
        final photo = await _loadPhoto(record);
        document.addPage(pw.Page(
          pageFormat: pdf.PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(8 * pdf.PdfPageFormat.mm),
          build: (_) => _page(record, font, photo, ministryLogo, emisLogo, i + 1),
        ));
        if (mounted) setState(() {
          _progress = .52 + ((i + 1) / detailed.length) * .43;
          _status = 'جاري إنشاء الاستمارات: ${i + 1} / ${detailed.length}';
        });
      }
      final bytes = await document.save();
      final safeName = _entityLabel.replaceAll(RegExp(r'[^\u0600-\u06FF\w-]'), '_');
      final fileName = 'EMIS_Archive_${safeName}_${DateTime.now().millisecondsSinceEpoch}.pdf';
      final savedPath = await EmisFileStorage.saveBytes(
        dialogTitle: 'اختر مكان حفظ ملف الأرشفة PDF',
        fileName: fileName,
        bytes: bytes,
      );
      if (savedPath == null || savedPath.trim().isEmpty) {
        _toast('تم إلغاء حفظ ملف الأرشفة.', false);
        return;
      }
      if (!mounted) return;
      setState(() { _progress = 1; _status = 'اكتملت أرشفة ${detailed.length} سجل.'; });
      if (mounted) {
        _toast('تم حفظ ملف PDF الذي يضم ${detailed.length} استمارة بنجاح: $savedPath', false);
      }
    } catch (e) {
      _toast('تعذرت عملية الأرشفة: $e', true);
    } finally {
      if (mounted) setState(() { _working = false; _progress = 0; _status = ''; });
    }
  }

  List<String> _archiveLocationPath(dynamic id) {
    final target = _v(id);
    if (target.isEmpty) return const [];
    List<String>? find(List<Map<String, dynamic>> nodes, List<String> path) {
      for (final node in nodes) {
        final label = _first(node, ['displayName', 'name', 'label', 'text', 'value']);
        final next = [...path, label];
        if (_first(node, ['value', 'id', 'code', 'shortName']) == target) return next;
        final children = node['children'] ?? node['items'] ?? node['subItems'] ?? node['childs'];
        if (children is List) {
          final result = find(children.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList(), next);
          if (result != null) return result;
        }
      }
      return null;
    }
    return find(AppCore.getTeacherDropdownOptions('countryStructure'), []) ?? const [];
  }

  List<_ArchiveField> _employeeExcelFields(Map<String, dynamic> record) {
    final address = _nested(record, 'address');
    final ident = _nested(record, 'identification');
    final employment = _nested(record, 'employmentRecord');
    final location = _archiveLocationPath(address['countryStructureId']);
    String locationPart(int i) => i < location.length ? location[i] : '';
    final rawStatuses = record['employmentStatuses'] ?? record['EmploymentStatuses'] ??
        employment['employmentStatuses'] ?? employment['EmploymentStatuses'];
    final status = rawStatuses is List && rawStatuses.isNotEmpty && rawStatuses.first is Map
        ? Map<String, dynamic>.from(rawStatuses.first as Map) : <String, dynamic>{};
    final rawPositions = record['employmentPositions'] ?? record['EmploymentPositions'] ??
        employment['employmentPositions'] ?? employment['EmploymentPositions'];
    final position = rawPositions is List && rawPositions.isNotEmpty && rawPositions.first is Map
        ? Map<String, dynamic>.from(rawPositions.first as Map) : <String, dynamic>{};
    final normalized = <String, dynamic>{
      ...record,
      'employmentStatus': _first(status, ['statusType', 'StatusType']).isNotEmpty
          ? _first(status, ['statusType', 'StatusType']) : record['employmentStatus'],
      'currentPosition': record['currentPosition'] ?? record['CurrentPosition'] ??
          position['position'] ?? position['Position'],
      'positionType': record['currentEmploymentPosition'] ?? record['CurrentEmploymentPosition'] ??
          employment['currentEmploymentPosition'] ?? record['positionType'],
    };
    return [
      ..._employeeFields(normalized),
      _ArchiveField('تاريخ إصدار الهوية', _date(ident['issuingDate'])),
      _ArchiveField('جهة الإصدار', _first(ident, ['issuer'])),
      _ArchiveField('اسم الوثيقة', _first(ident, ['nameOfDocument'])),
      _ArchiveField('النصاب الأسبوعي للحصص', _v(record['weeklyTeachingQuota'])),
      _ArchiveField('الحالة الوظيفية (سجل التوظيف)', _dropdownText('employmentStatus', normalized['employmentStatus'], extraKeys: ['status'])),
      _ArchiveField('سبب الحالة الوظيفية', _first(status, ['reason', 'Reason']).isNotEmpty
          ? _first(status, ['reason', 'Reason']) : _v(record['employmentStatusReason'])),
      _ArchiveField('الجهة المنسب إليها', _first(status, ['assignedEntityName', 'AssignedEntityName']).isNotEmpty
          ? _first(status, ['assignedEntityName', 'AssignedEntityName']) : _v(record['assignedEntityName'])),
      _ArchiveField('الحالة', _dropdownText('status', record['status'])),
      _ArchiveField('ملاحظات', _v(record['notes'])),
      _ArchiveField('عنوان ١', _first(address, ['branch', 'address1'])),
      _ArchiveField('عنوان ٢', _v(address['address2'])),
      _ArchiveField('الدولة', locationPart(0)),
      _ArchiveField('المحافظة', locationPart(1)),
      _ArchiveField('القضاء', locationPart(2)),
      _ArchiveField('الناحية', locationPart(3)),
      _ArchiveField('رمز الموقع الإداري', _v(address['countryStructureId'])),
      _ArchiveField('رابط الصورة', _first(record, ['imageUrl', 'avatarUrl', 'photoUrl'])),
    ];
  }

  Future<void> _createExcelArchive() async {
    if (_working || _isStudent || !mounted) return;
    final selected = _selectedRecords;
    if (selected.isEmpty) return;
    setState(() { _working = true; _progress = .02; _status = 'تحميل البيانات الكاملة من EMIS...'; });
    try {
      await _schoolInfoFuture;
      await AppCore.ensureLoaded();
      await AppCore.loadTeacherDropdownOptions(widget.schoolId);
      final detailed = await _loadAllDetails(selected, strict: true);
      if (!mounted) return;
      final book = xls.Excel.createExcel();
      final fields = detailed.map(_employeeExcelFields).toList();
      if(fields.isEmpty) throw StateError('لا توجد بيانات للتصدير');
      // Add repeatable identity columns without dropping any archive field.
      final labels = ['ت','الاسم الكامل',...fields.first.map((f)=>f.label)];
      final weights = [for(var i=0;i<labels.length;i++) ExcelA4Layout.weightFor(labels[i],i)];
      const landscape = true;
      final panels = ExcelA4Layout.panels(weights,landscape);
      final style = xls.CellStyle(bold:true,fontFamily:'Arial',fontSize:12,
        fontColorHex:xls.ExcelColor.fromHexString('FFFFFFFF'),
        backgroundColorHex:xls.ExcelColor.fromHexString('FF168FC2'),
        horizontalAlign:xls.HorizontalAlign.Center,verticalAlign:xls.VerticalAlign.Center,
        textWrapping:xls.TextWrapping.WrapText);
      final body = xls.CellStyle(bold:true,fontFamily:'Arial',fontSize:12,
        horizontalAlign:xls.HorizontalAlign.Center,verticalAlign:xls.VerticalAlign.Center,
        textWrapping:xls.TextWrapping.WrapText);
      for(var p=0;p<panels.length;p++) {
        final selected=panels[p];
        final cols=[for(final c in selected) labels[c]];
        final widths=ExcelA4Layout.fit([for(final c in selected) weights[c]],landscape);
        final sheetName=panels.length==1?_entityLabel:'$_entityLabel ${p+1}';
        if(p==0) book.rename('Sheet1',sheetName);
        final sheet=book[sheetName];
        ExcelA4Layout.apply(sheet,widths,landscape);
        void put(int row,int col,String value,xls.CellStyle cellStyle) {
          final cell=sheet.cell(xls.CellIndex.indexByColumnRow(columnIndex:col,rowIndex:row));
          cell.value=xls.TextCellValue(value);
          cell.cellStyle=cellStyle;
        }
        for(var c=0;c<cols.length;c++) {put(0,c,cols[c],style);}
        sheet.setRowHeight(0,ExcelA4Layout.rowHeight(cols,widths,minimum:42));
        sheet.frozenRows=1;
        for(var row=0;row<fields.length;row++) {
          final fullName=[for(final i in [0,1,2,3,4]) fields[row][i].value]
            .where((v)=>v.trim().isNotEmpty).join(' ');
          final allValues=['${row+1}',fullName,...fields[row].map((f)=>f.value)];
          final values=[for(final c in selected) allValues[c]];
          for(var c=0;c<values.length;c++) {put(row+1,c,values[c],body);}
          sheet.setRowHeight(row+1,ExcelA4Layout.rowHeight(values,widths));
          if(mounted) setState(() {
            _progress=.5+.45*(p+(row+1)/fields.length)/panels.length;
            _status='إنشاء الجزء ${p+1} / ${panels.length}: ${row+1} / ${fields.length}';
          });
        }
      }
      final bytes = book.encode();
      if (bytes == null) throw Exception('تعذر إنشاء ملف Excel');
      final saved = await EmisFileStorage.saveBytes(
        dialogTitle: 'اختر مكان حفظ ملف Excel',
        fileName: 'EMIS_Archive_${_entityLabel}_${DateTime.now().millisecondsSinceEpoch}.xlsx',
        bytes: EmisFileStorage.ensureRtlWorkbook(bytes),
      );
      if (saved == null || saved.trim().isEmpty) {
        _toast('تم إلغاء حفظ ملف Excel.', false);
      } else {
        _toast('تم حفظ بيانات ${detailed.length} سجل في ملف Excel بنجاح: $saved', false);
      }
    } catch (e) {
      _toast('تعذر تصدير البيانات الكاملة: $e', true);
    } finally {
      if (mounted) setState(() { _working = false; _progress = 0; _status = ''; });
    }
  }

  void _toast(String message, bool error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message, textDirection: TextDirection.rtl),
      backgroundColor: error ? const Color(0xFFB91C1C) : const Color(0xFF0F9D91),
      behavior: SnackBarBehavior.floating,
    ));
  }

  Widget _scopeTile(String title, String subtitle, _StudentArchiveScope value, bool dark) {
    final selected = _scope == value;
    return InkWell(
      onTap: _working ? null : () => setState(() {
        _scope = value;
        if (value == _StudentArchiveScope.school) { _stage = null; _room = null; }
        if (value == _StudentArchiveScope.stage) _room = null;
      }),
      borderRadius: BorderRadius.circular(13),
      child: Container(
        margin: const EdgeInsets.only(bottom: 7),
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: selected ? _blue.withOpacity(.09) : (dark ? const Color(0xFF101827) : const Color(0xFFF8FAFC)),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: selected ? _blue : (dark ? EmisDesign.purple.withOpacity(.42) : const Color(0xFFE2E8F0))),
        ),
        child: Row(children: [
          Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off, color: selected ? _blue : Colors.grey),
          const SizedBox(width: 9),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(fontWeight: FontWeight.w800, color: dark ? Colors.white : const Color(0xFF172033))),
            Text(subtitle, style: TextStyle(fontSize: 12, color: dark ? Color(0xFFD9DFEF) : const Color(0xFF475569))),
          ])),
        ]),
      ),
    );
  }

  Widget _panel(bool dark, String title, IconData icon, List<Widget> children) =>
      EmisSection(title: title, icon: icon, children: children);

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Directionality(
        textDirection: TextDirection.rtl,
        child: EmisPageScaffold(
          backgroundColor: dark ? const Color(0xFF070913) : const Color(0xFFF2F5FA),
          appBar: EmisPageAppBar(icon: Icons.archive_rounded, 
            title: Text('أرشفة نظام EMIS - $_entityLabel'),
            centerTitle: true,
            backgroundColor: dark ? const Color(0xFF111827) : Colors.white,
            foregroundColor: dark ? Colors.white : const Color(0xFF172033),
            elevation: 0,
          ),
          body: ListView(padding: const EdgeInsets.all(14), children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: const BoxDecoration(
                gradient: LinearGradient(colors: [Color(0xFF0B86C8), Color(0xFF42B6D8), Color(0xFF6AAA3A)]),
                borderRadius: BorderRadius.all(Radius.circular(21)),
              ),
              child: Row(children: [
                const Icon(Icons.archive_rounded, color: Colors.white, size: 38),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('أرشفة استمارات EMIS', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15)),
                  const SizedBox(height: 4),
                  Text('$_schoolName • ${_selectedRecords.length} سجل', style: const TextStyle(color: Color(0xFFD9DFEF), fontSize: 12)),
                ])),
              ]),
            ),
            const SizedBox(height: 13),
            if (_isStudent) _panel(dark, 'نطاق أرشفة الطلاب', Icons.account_tree_rounded, [
              _scopeTile('شعبة واحدة', 'أرشفة طلاب الشعبة المحددة فقط', _StudentArchiveScope.section, dark),
              _scopeTile('صف دراسي كامل', 'أرشفة جميع شعب الصف المختار', _StudentArchiveScope.stage, dark),
              _scopeTile('المدرسة بالكامل', 'أرشفة جميع الطلاب في المدرسة', _StudentArchiveScope.school, dark),
              if (_scope != _StudentArchiveScope.school)
                DropdownButtonFormField<String>(
                  value: _stage, isExpanded: true,
                  decoration: const InputDecoration(labelText: 'الصف الدراسي', border: OutlineInputBorder(), prefixIcon: Icon(Icons.school_outlined)),
                  items: _stages.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
                  onChanged: _working ? null : (v) => setState(() { _stage = v; _room = null; }),
                ),
              if (_scope == _StudentArchiveScope.section) ...[
                const SizedBox(height: 9),
                DropdownButtonFormField<String>(
                  value: _room, isExpanded: true,
                  decoration: const InputDecoration(labelText: 'الشعبة', border: OutlineInputBorder(), prefixIcon: Icon(Icons.groups_outlined)),
                  items: _rooms.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
                  onChanged: _working ? null : (v) => setState(() => _room = v),
                ),
              ],
            ]) else _panel(dark, 'نطاق الأرشفة', Icons.people_alt_outlined, [
              Text('سيتم استيراد التفاصيل الكاملة وإنشاء استمارة مستقلة لكل سجل من سجلات $_entityLabel المحملة للمدرسة.',
                style: TextStyle(color: dark ? Color(0xFFD9DFEF) : const Color(0xFF475569), fontSize: 12)),
            ]),
            _panel(dark, 'ملخص الأرشفة', Icons.fact_check_outlined, [
              Text('المدرسة: $_schoolName', style: TextStyle(color: dark ? Colors.white : const Color(0xFF172033), fontWeight: FontWeight.w700)),
              const SizedBox(height: 5),
              Text('عدد الاستمارات: ${_selectedRecords.length}', style: TextStyle(color: dark ? Color(0xFFD9DFEF) : const Color(0xFF475569))),
              const SizedBox(height: 5),
              Text('المخرجات: ملف PDF واحد متعدد الصفحات، استمارة مستقلة لكل شخص، بحجم A4 واتجاه عربي.',
                style: TextStyle(color: dark ? Color(0xFFD9DFEF) : const Color(0xFF475569), fontSize: 12)),
            ]),
            if (_working) ...[
              LinearProgressIndicator(value: _progress, minHeight: 7, borderRadius: BorderRadius.circular(10)),
              const SizedBox(height: 8),
              Text(_status, textAlign: TextAlign.center, style: TextStyle(color: dark ? Color(0xFFD9DFEF) : const Color(0xFF475569), fontSize: 12, fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
            ],
            SizedBox(
              height: 52,
              child: FilledButton.icon(
                onPressed: _working || _selectedRecords.isEmpty ? null : _createArchive,
                style: FilledButton.styleFrom(backgroundColor: _purple, foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15))),
                icon: _working
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.picture_as_pdf_rounded),
                label: Text(_working ? 'جارٍ إنشاء الأرشيف...' : 'حفظ استمارات الأرشفة PDF على الجهاز'),
              ),
            ),
            if (!_isStudent) ...[
              const SizedBox(height: 10),
              SizedBox(height: 52, child: FilledButton.icon(
                onPressed: _working || _selectedRecords.isEmpty ? null : _createExcelArchive,
                icon: const Icon(Icons.table_chart_outlined),
                label: const Text('حفظ البيانات الكاملة Excel على الجهاز'),
              )),
            ],
          ]),
        ),
    );
  }
}
