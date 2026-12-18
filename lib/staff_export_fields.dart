import 'emis_appointment_date.dart';
import 'emis_options.dart';
import 'student_export_fields.dart';

/// All visible fields in both edit_teacher_screen and edit_employee_screen,
/// including conditional identity, status, education and address fields.
/// Keep export read-only: never fill missing data from editing defaults.
const staffExportGroups = <String, List<StudentExportField>>{
  'الاسم الكامل': [
    StudentExportField('name', 'الإسم'),
    StudentExportField('fatherName', 'إسم الأب'),
    StudentExportField('grandFatherName', 'اسم والد الأب'),
    StudentExportField('fathersGrandFatherName', 'اسم جد الأب'),
    StudentExportField('surName', 'اللقب'),
    StudentExportField('motherName', 'إسم الأم'),
    StudentExportField('mothersFatherName', 'اسم والد الأم'),
    StudentExportField('mothersGrandFatherName', 'اسم جد الأم'),
  ],
  'البيانات الشخصية': [
    StudentExportField('dateOfBirth', 'تاريخ التولّد'),
    StudentExportField('countryOfBirth', 'محل الولادة', 'countryOfBirth'),
    StudentExportField('gender', 'الجنس', 'gender'),
    StudentExportField('nationality', 'الجنسية', 'nationality'),
    StudentExportField('homeTown', 'مسقط الرأس'),
    StudentExportField('motherTongue', 'اللغة الأم', 'motherTongue'),
    StudentExportField('maritalStatus', 'الحالة الاجتماعية', 'maritalStatus'),
    StudentExportField('bloodGroup', 'فئة الدم', 'bloodGroup'),
    StudentExportField('religion', 'الديانة', 'religion'),
    StudentExportField('address.mobilePhoneNumber', 'رقم الهاتف المحمول'),
    StudentExportField('notes', 'ملاحظات'),
    StudentExportField('imageUrl', 'الصورة الشخصية'),
  ],
  'وثيقة التعريف والرقم الوظيفي': [
    StudentExportField('identification.idType', 'نوع الهوية', 'idType'),
    StudentExportField('identification.issuingCountry', 'بلد الإصدار', 'issuingCountry'),
    StudentExportField('identification.idNumber', 'رقم الوثيقة / البطاقة الوطنية'),
    StudentExportField('identification.recordNumber', 'رقم السجل'),
    StudentExportField('identification.pageNumber', 'رقم الصحيفة'),
    StudentExportField('identification.issuer', 'جهة الإصدار'),
    StudentExportField('identification.issuingDate', 'تاريخ الإصدار'),
    StudentExportField('identification.nameOfDocument', 'نوع الوثيقة'),
    StudentExportField('employeeIdNumber', 'الرقم الوظيفي'),
    StudentExportField('familyNumber', 'الرقم العائلي'),
  ],
  'البيانات الوظيفية': [
    StudentExportField('employmentType', 'نوع التوظيف', 'employmentType'),
    StudentExportField('employeeCategory', 'نوع الموظف', 'employeeCategory'),
    StudentExportField('classification', 'التصنيف', 'classification'),
    StudentExportField('positionType', 'العنوان الوظيفي', 'positionType'),
    StudentExportField('currentPosition', 'المنصب الحالي', 'currentPosition'),
    StudentExportField('jobDesignation', 'المسمى الوظيفي', 'jobDesignation'),
    StudentExportField('employmentGrade', 'الدرجة الوظيفية', 'employmentGrade'),
    StudentExportField('weeklyTeachingQuota', 'النصاب الأسبوعي للحصص'),
    StudentExportField('dateOfStartWorking', 'تاريخ أول تعيين للموظف'),
  ],
  'الحالة الوظيفية': [
    StudentExportField('employmentStatus', 'الحالة الوظيفية', 'employmentStatus'),
    StudentExportField('employmentStatusReason', 'سبب الحالة الوظيفية'),
    StudentExportField('assignedEntityName', 'الجهة المنسب أو المكلف إليها'),
    StudentExportField('status', 'حالة السجل', 'status'),
  ],
  'التحصيل الدراسي والاختصاص': [
    StudentExportField('educationLevel', 'التحصيل الدراسي', 'educationLevel'),
    StudentExportField('universityName', 'إسم الكلية / المعهد'),
    StudentExportField('graduationYear', 'سنة التخرج'),
    StudentExportField('specialization', 'الإختصاص', 'specialization'),
  ],
  'ذوو الاحتياجات الخاصة والاتصال الطارئ': [
    StudentExportField('specialNeedsInformation', 'معلومات ذوي الاحتياجات الخاصة إن وجدت'),
    StudentExportField('emergencyContactName', 'اسم جهة الاتصال في الحالات الطارئة'),
    StudentExportField('emergencyContactRelationship', 'صلة جهة الاتصال'),
    StudentExportField('emergencyContactPhoneNumber', 'رقم هاتف جهة الاتصال في الحالات الطارئة'),
  ],
  'العنوان ومعلومات الاتصال': [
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
    StudentExportField('address.email', 'البريد الإلكتروني'),
    StudentExportField('address.homePhoneNumber', 'رقم الهاتف الأرضي'),
  ],
};

List<StudentExportField> staffExportFields({
  required bool mergeName, bool guest = false, bool isTeacher = true,
}) => [
  for (final group in staffExportGroups.values)
    for (final field in group)
      if (!mergeName || !studentExportNameKeys.contains(field.key)) field,
  if (guest) const StudentExportField('id', 'الرقم التعريفي'),
  if (guest && !isTeacher) const StudentExportField('department', 'القسم'),
];

dynamic _readKey(Map<dynamic, dynamic> record, String key) =>
    record[key] ?? record['${key[0].toUpperCase()}${key.substring(1)}'];

Map<String, dynamic> _map(dynamic raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};

String _text(dynamic raw) => StudentExportValues.scalar(raw);

dynamic _firstValue(Iterable<dynamic> items) {
  for (final item in items) {
    if (_text(item).isNotEmpty) return item;
  }
  return null;
}

Map<String, dynamic> _firstMap(dynamic raw) =>
    raw is List && raw.whereType<Map>().isNotEmpty
        ? _map(raw.whereType<Map>().first) : <String, dynamic>{};

/// Mirror the edit forms' aliases and current employment history without
/// introducing their default addresses, default status or placeholder values.
Map<String, dynamic> normalizeStaffForExport(Map<String, dynamic> source,
    {bool guest = false}) {
  final row = <String, dynamic>{...source};
  for (final field in staffExportGroups.values.expand((f) => f)) {
    if (!field.key.contains('.')) row[field.key] = _readKey(source, field.key);
  }
  final identification = _map(_readKey(source, 'identification'));
  final address = _map(_readKey(source, 'address'));
  final employment = _map(_readKey(source, 'employmentRecord'));
  for (final field in staffExportGroups.values.expand((f) => f)) {
    final parts = field.key.split('.');
    if (parts.length != 2) continue;
    final owner = parts.first == 'address' ? address :
        parts.first == 'identification' ? identification : null;
    if (owner != null) owner[parts.last] = _readKey(owner, parts.last);
  }
  address['countryStructureId'] = _readKey(address, 'countryStructureId');
  address['address1'] = _firstValue([_readKey(address, 'branch'), address['address1']]);
  address['address2'] = _firstValue([_readKey(address, 'neighborhood'), address['address2']]);
  final status = _firstMap(_readKey(source, 'employmentStatuses') ??
      _readKey(employment, 'employmentStatuses'));
  final position = _firstMap(_readKey(source, 'employmentPositions') ??
      _readKey(employment, 'employmentPositions'));
  final statusType = _firstValue([_readKey(status, 'statusType'),
      row['employmentStatus'], _readKey(source, 'currentEmploymentStatus')]);
  row['employmentStatus'] = statusType == 'Active' ? 'مستمر' : statusType;
  row['employmentStatusReason'] = _firstValue([
    _readKey(status, 'reason'), row['employmentStatusReason'],
  ]);
  row['assignedEntityName'] = _firstValue([
    _readKey(status, 'assignedEntityName'), row['assignedEntityName'],
  ]);
  row['positionType'] = _firstValue([
    _readKey(source, 'currentEmploymentPosition'),
    _readKey(employment, 'currentEmploymentPosition'), row['positionType'],
  ]);
  row['currentPosition'] = _firstValue([
    row['currentPosition'], _readKey(position, 'position'),
  ]);
  row['dateOfStartWorking'] = emisAppointmentDate(source);
  if (guest) {
    row['employeeFullName'] = source['name'];
    row['name'] = source['firstName']; // do not guess individual parts of legacy names
    row['dateOfBirth'] = source['birth'] ?? row['dateOfBirth'];
    row['specialization'] = source['specialty'] ?? row['specialization'];
    row['positionType'] = source['position'] ?? row['positionType'];
    identification['idNumber'] = source['nationalId'] ?? identification['idNumber'];
    address['mobilePhoneNumber'] = source['phone'] ?? address['mobilePhoneNumber'];
    row['imageUrl'] = source['photoPath'] ?? row['imageUrl'];
  }
  row['identification'] = identification;
  row['address'] = address;
  return row;
}

String staffExportName(Map<String, dynamic> row, {required bool mergeName}) {
  final parts = [
    _text(row['name']), _text(row['fatherName']), _text(row['grandFatherName']),
    if (mergeName) _text(row['fathersGrandFatherName']), _text(row['surName']),
  ].where((p) => p.isNotEmpty).toList();
  if (parts.isNotEmpty) return parts.join(' ');
  return _text(_firstValue([row['employeeFullName'], row['fullName'], row['displayName']]));
}

String staffExportValue(StudentExportField field, Map<String, dynamic> row,
    StudentExportValues values, {bool guest = false}) {
  if (guest && field.key.startsWith('geo.')) {
    const keys = ['addressCountry','addressGovernorate','addressDistrict','addressTown'];
    return _text(row[keys[int.parse(field.key.split('.').last)]]);
  }
  if (field.key == 'classification') {
    final options = EmisOptions.officialOptionsForEmploymentType(_text(row['employmentType']));
    if (options.isNotEmpty) return values.lookup('classification', row[field.key], options: options);
  }
  if (field.key == 'dateOfBirth' || field.key == 'dateOfStartWorking') {
    return _text(row[field.key]).split('T').first;
  }
  return values.read(field, row);
}
