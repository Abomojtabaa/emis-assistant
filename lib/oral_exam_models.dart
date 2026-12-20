import 'student_name_formatter.dart';

class OralField {
  final String label;
  final int max;
  const OralField(this.label, this.max);
}

const oralSubjects = [
  'التربية الإسلامية', 'اللغة العربية', 'اللغة الإنكليزية',
  'الرياضيات', 'العلوم', 'الاجتماعيات',
  'اللغة الفرنسية', 'اللغة الكردية',
];

const oralProfiles = [
  'الأول الابتدائي', 'الثاني الابتدائي', 'الثالث الابتدائي',
  'الرابع الابتدائي', 'الخامس الابتدائي', 'السادس الابتدائي',
  'الأول المتوسط', 'الثاني المتوسط', 'الثالث المتوسط',
  'الرابع الإعدادي', 'الخامس الإعدادي', 'السادس الإعدادي',
];

/// Suggested local templates, not a binding ministry grading regulation.
List<OralField> oralPreset(int profile, String subject) {
  final primary = profile < 6;
  if (subject == oralSubjects[0]) {
    if (profile < 4) return const [
      OralField('القرآن', 2), OralField('الحديث', 2),
      OralField('العقيدة والعبادات', 2), OralField('السيرة', 2),
      OralField('الآداب', 2),
    ];
    return const [OralField('الحفظ', 3), OralField('التلاوة', 3),
      OralField('المعاني', 2), OralField('التفسير', 2)];
  }
  if (subject == oralSubjects[1]) {
    if (profile < 4) return const [OralField('القراءة', 4),
      OralField('المحفوظات', 3), OralField('المحادثة', 3)];
    if (primary) return const [OralField('القراءة', 10),
      OralField('المحادثة', 5), OralField('المحفوظات', 10),
      OralField('أسئلة عامة', 5)];
    if (profile == 6 || profile == 7) return const [
      OralField('المطالعة', 15), OralField('النصوص', 10), OralField('الخطابة', 5)];
    return const [OralField('القراءة', 10), OralField('القواعد', 5), OralField('المعاني', 5)];
  }
  if (subject == oralSubjects[2]) {
    if (profile < 3) return const [OralField('الاستماع', 2), OralField('التحدث', 2),
      OralField('القراءة', 2), OralField('النطق', 2), OralField('التفاعل', 2)];
    if (profile == 3) return const [OralField('المحادثة', 5), OralField('القراءة', 5)];
    if (primary) return const [OralField('الاستماع', 10), OralField('المحادثة', 20), OralField('القراءة', 10)];
    if (profile == 11) return const [OralField('الاستماع', 10), OralField('المحادثة', 5), OralField('القراءة', 5)];
    return const [OralField('الاستماع', 10), OralField('المحادثة', 10), OralField('القراءة', 10)];
  }
  if (subject == oralSubjects[3]) return const [OralField('الأعداد', 3),
    OralField('العمليات', 3), OralField('المسائل', 2), OralField('المفاهيم', 2)];
  if (subject == oralSubjects[4]) return const [OralField('المفاهيم', 4),
    OralField('الصور والمقارنة', 3), OralField('التعليل', 3)];
  if (subject == oralSubjects[5]) return const [OralField('المعلومات', 4),
    OralField('المفاهيم', 3), OralField('الخرائط', 3)];
  if (subject == oralSubjects[6] || subject == oralSubjects[7]) return const [
    OralField('الاستماع', 3), OralField('المحادثة', 3),
    OralField('القراءة', 2), OralField('النطق', 2)];
  return const [OralField('الشفوي', 10)];
}

String oralText(dynamic value) {
  if (value is Map || value is List || value == null) return '';
  final s = value.toString().trim();
  return s == '-' || s == '0' || s.toLowerCase() == 'null' ? '' : s;
}

String oralFirst(Map row, List<String> keys) {
  for (final k in keys) {
    final s = oralText(row[k]);
    if (s.isNotEmpty) return s;
  }
  return '';
}

String oralStudentName(Map row) {
  final given = oralFirst(row, ['firstName', 'givenName', 'studentFirstName', 'name']);
  final father = oralFirst(row, ['fatherName', 'fatherFirstName', 'studentFatherName']);
  final grand = oralFirst(row, ['grandFatherName', 'grandfatherName', 'grandFatherFirstName']);
  final full = oralFirst(row, ['fullName', 'studentName', 'displayName', 'name']);
  return composeThreePartStudentName(givenName: given, fatherName: father,
    grandfatherName: grand, fullName: full);
}

int? oralProfileFor(String stage) {
  final s = stage.replaceAll(RegExp('[أإآٱ]'), 'ا').replaceAll('ى', 'ي');
  const orders = ['الاول', 'الثاني', 'الثالث', 'الرابع', 'الخامس', 'السادس'];
  var index = orders.indexWhere(s.contains);
  if (index < 0 && s.contains('اول')) index = 0;
  if (index < 0) return null;
  if (s.contains('ابتدائ')) return index;
  if (s.contains('متوسط') && index < 3) return index + 6;
  if ((s.contains('اعداد') || s.contains('علمي') || s.contains('ادبي') ||
      s.contains('احيائي') || s.contains('تطبيقي')) && index >= 3) return index + 6;
  return null;
}

bool oralMinisterial(int profile) => profile == 5 || profile == 8 || profile == 11;

String oralNumberWords(int n) {
  const small = ['صفر','واحد','اثنان','ثلاثة','أربعة','خمسة','ستة','سبعة','ثمانية','تسعة',
    'عشرة','أحد عشر','اثنا عشر','ثلاثة عشر','أربعة عشر','خمسة عشر','ستة عشر',
    'سبعة عشر','ثمانية عشر','تسعة عشر'];
  const tens = ['', '', 'عشرون','ثلاثون','أربعون','خمسون','ستون','سبعون','ثمانون','تسعون'];
  if (n < 0 || n > 100) return '$n';
  if (n == 100) return 'مئة';
  if (n < 20) return small[n];
  return n % 10 == 0 ? tens[n ~/ 10] : small[n % 10] + ' و' + tens[n ~/ 10];
}

class OralStudent {
  final String id, name, stage, room;
  const OralStudent(this.id, this.name, this.stage, this.room);
}

class OralReportRow {
  final String name;
  final List<int?> marks;
  final String notes;
  const OralReportRow(this.name, this.marks, this.notes);
  int? get total => marks.any((v) => v == null) ? null :
      marks.fold<int>(0, (sum, v) => sum + v!);
}

class OralReport {
  final String stage, room, subject;
  final List<OralField> fields;
  final List<OralReportRow> rows;
  final bool summary;
  const OralReport(this.stage, this.room, this.subject, this.fields, this.rows,
    {this.summary = false});
}
