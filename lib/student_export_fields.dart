import 'emis_student_scan.dart';

/// Export columns mirror the visible edit-student form, including its
/// conditional identity and exception fields. Never substitute defaults
/// from settings for missing student data.
class StudentExportField {
  const StudentExportField(this.key, this.label, [this.catalog]);
  final String key, label;
  final String? catalog;
}

const studentExportGroups = <String, List<StudentExportField>>{
  'الأسماء': [
    StudentExportField('name', 'الإسم'),
    StudentExportField('fatherName', 'إسم الأب'),
    StudentExportField('grandFatherName', 'اسم والد الأب'),
    StudentExportField('fathersGrandFatherName', 'اسم جد الأب'),
    StudentExportField('surName', 'اللقب'),
    StudentExportField('motherName', 'إسم الأم'),
    StudentExportField('mothersFatherName', 'اسم والد الأم'),
    StudentExportField('mothersGrandFatherName', 'اسم جد الأم'),
  ],
  'البيانات الشخصية والاجتماعية': [
    StudentExportField('gender', 'الجنس', 'gender'),
    StudentExportField('censusNumber', 'الرقم الإحصائي'),
    StudentExportField('nationality', 'الجنسية', 'nationality'),
    StudentExportField('countryOfBirth', 'محل الولادة', 'countryOfBirth'),
    StudentExportField('homeTown', 'مسقط الرأس'),
    StudentExportField('motherTongue', 'اللغة الأم', 'motherTongue'),
    StudentExportField('maritalStatus', 'الحالة الاجتماعية', 'maritalStatus'),
    StudentExportField('bloodGroup', 'فئة الدم', 'bloodGroup'),
    StudentExportField('religion', 'الديانة', 'religion'),
    StudentExportField('notes', 'ملاحظات'),
    StudentExportField('specialNeeds', 'الاحتياجات الخاصة، إن وجدت', 'specialNeeds'),
    StudentExportField('studyLanguage', 'لغة الدراسة', 'studyLanguage'),
    StudentExportField('isDroppedOutFromSchool', 'متسرّب من المدرسة؟'),
  ],
  'وثيقة تعريف الطالب': [
    StudentExportField('identification.idType', 'نوع الهوية', 'idType'),
    StudentExportField('identification.idNumber', 'رقم الهوية / الوثيقة'),
    StudentExportField('identification.issuingCountry', 'بلد الإصدار', 'issuingCountry'),
    StudentExportField('identification.jinsiyaIdNumber', 'رقم شهادة الجنسية'),
    StudentExportField('identification.issuer', 'جهة الإصدار'),
    StudentExportField('identification.recordNumber', 'رقم السجل'),
    StudentExportField('identification.pageNumber', 'رقم الصحيفة'),
    StudentExportField('identification.issuingDate', 'تاريخ الإصدار'),
    StudentExportField('identification.nameOfDocument', 'نوع الوثيقة'),
    StudentExportField('identification.birthCertificateNumber', 'رقم شهادة الولادة'),
    StudentExportField('identification.otherIdNumber', 'رقم الهوية الأخرى'),
  ],
  'هوية الأب': [
    StudentExportField('fatherIdentification.idType', 'نوع هوية الأب', 'idType'),
    StudentExportField('fatherIdentification.issuingCountry', 'بلد إصدار هوية الأب', 'issuingCountry'),
    StudentExportField('fatherIdentification.idNumber', 'رقم هوية الأب / الوثيقة'),
    StudentExportField('fatherIdentification.recordNumber', 'رقم السجل لهوية الأب'),
    StudentExportField('fatherIdentification.pageNumber', 'رقم الصحيفة لهوية الأب'),
    StudentExportField('fatherIdentification.issuer', 'جهة إصدار هوية الأب'),
    StudentExportField('fatherIdentification.issuingDate', 'تاريخ إصدار هوية الأب'),
    StudentExportField('fatherIdentification.nameOfDocument', 'نوع وثيقة الأب'),
  ],
  'البيانات الدراسية': [
    StudentExportField('academicYearId', 'العام الدراسي', 'academicYearId'),
    StudentExportField('stageId', 'الصف الدراسي', 'stageId'),
    StudentExportField('classRoomId', 'الشعبة', 'classRoomId'),
  ],
  'العنوان والموقع الجغرافي': [
    StudentExportField('geo.0', 'الدولة'),
    StudentExportField('geo.1', 'المحافظة'),
    StudentExportField('geo.2', 'القضاء'),
    StudentExportField('geo.3', 'الناحية'),
    StudentExportField('address.town', 'المدينة/القرية'),
    StudentExportField('address.area', 'الحي'),
    StudentExportField('address.quarter', 'المحلة'),
    StudentExportField('address.street', 'زقاق'),
    StudentExportField('address.address1', 'عنوان 1'),
    StudentExportField('address.address2', 'عنوان 2'),
    StudentExportField('address.closestLocation', 'أقرب نقطة دالة'),
  ],
  'الاستثناءات': [
    StudentExportField('ageExceptionReason', 'سبب استثناء العمر'),
    StudentExportField('genderExceptionReason', 'سبب تغيير الجنس'),
  ],
};

/// These five fields are represented by the combined name column when
/// merging is enabled. Mother's name fields remain independent.
const studentExportNameKeys = <String>{
  'name', 'fatherName', 'grandFatherName', 'fathersGrandFatherName', 'surName',
};

List<StudentExportField> selectedStudentExportFields(
  Set<String> selected, {
  required bool mergeName,
}) => [
  for (final fields in studentExportGroups.values)
    for (final field in fields)
      if (selected.contains(field.key) &&
          (!mergeName || !studentExportNameKeys.contains(field.key))) field,
];

/// Use actual stored name parts; do not invent a surname or split compound
/// names when only a complete display name is available.
String mergedStudentExportName(Map<String, dynamic> student, {bool guest = false}) {
  final first = StudentExportValues.scalar(
    guest ? student['firstName'] : student['name'] ?? student['firstName'],
  );
  final parts = [
    first,
    StudentExportValues.scalar(student['fatherName']),
    StudentExportValues.scalar(student['grandFatherName']),
    StudentExportValues.scalar(student['fathersGrandFatherName']),
  ];
  final surname = StudentExportValues.scalar(student['surName']);
  if (parts.any((part) => part.isNotEmpty)) {
    return [...parts, surname].where((part) => part.isNotEmpty).join(' ');
  }
  final fallback = StudentExportValues.scalar(
    guest ? student['name'] : student['fullName'] ?? student['studentName'],
  );
  if (fallback.isEmpty) return surname;
  // Legacy guest records keep given names in name and surname separately.
  if (guest && surname.isNotEmpty && fallback != surname &&
      !fallback.endsWith(' $surname')) return '$fallback $surname';
  return fallback;
}

class StudentExportValues {
  const StudentExportValues({
    required this.catalogs,
    required this.geography,
    required this.roomsByStage,
  });
  final Map<String, List<Map<String, dynamic>>> catalogs;
  final List<dynamic> geography;
  final Map<String, List<dynamic>> roomsByStage;

  static String scalar(dynamic value) {
    if (value == null || value is Map || value is List) return '';
    if (value is bool) return value ? 'نعم' : 'لا';
    final s = value.toString().trim();
    return s == 'null' || s == '-' ? '' : s;
  }

  String lookup(String catalog, dynamic value, {List<dynamic>? options}) {
    final raw = scalar(value);
    if (raw.isEmpty) return '';
    for (final item in options ?? catalogs[catalog] ?? const []) {
      if (geoOptionId(item) == raw) {
        final label = geoOptionLabel(item);
        if (label.isNotEmpty) return label;
      }
    }
    return raw;
  }

  String read(StudentExportField field, Map<String, dynamic> student) {
    if (field.key.startsWith('geo.')) {
      final level = int.parse(field.key.split('.').last);
      final path = findStudentGeoPath(geography, studentGeoId(student));
      return level < path.length ? geoOptionLabel(path[level]) : '';
    }
    dynamic value = student;
    for (final key in field.key.split('.')) {
      if (value is! Map) return '';
      value = value[key];
    }
    if (field.key == 'stageId') {
      for (final key in ['studentStage', 'stageName', 'stage', '_stageName']) {
        final label = scalar(student[key]);
        if (label.isNotEmpty && int.tryParse(label) == null) return label;
      }
    }
    if (field.key == 'classRoomId') {
      for (final key in ['classRoomName', 'classRoom', 'classroom', '_classRoomName']) {
        final label = scalar(student[key]);
        if (label.isNotEmpty && int.tryParse(label) == null) return label;
      }
      return lookup('classRoomId', value, options: roomsByStage[scalar(student['stageId'])] ?? const []);
    }
    if (field.key == 'academicYearId') {
      final label = scalar(student['academicYearName']);
      if (label.isNotEmpty) return label;
    }
    if (field.key == 'isDroppedOutFromSchool') {
      final raw = scalar(value).toLowerCase();
      if (raw == '1' || raw == 'true') return 'نعم';
      if (raw == '0' || raw == 'false') return 'لا';
      return scalar(value);
    }
    if (field.key.endsWith('.issuingDate')) {
      final raw = scalar(value);
      return raw.split('T').first;
    }
    if (field.catalog != null) return lookup(field.catalog!, value);
    return scalar(value);
  }
}
