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

String _cleanName(String text) => text.trim().replaceAll(RegExp(r'\s+'), ' ');

String _nameKey(String text) => _cleanName(text)
    .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '')
    .replaceAll(RegExp('[أإآٱ]'), 'ا').replaceAll('ى', 'ي');

const _definiteOralCompounds = {
    'ذو الفقار', 'ذي الفقار', 'زين العابدين', 'فاطمة الزهراء',
    'علي اكبر', 'علي الاكبر', 'محمد الامين', 'محمد الجواد',
    'نور الدين', 'صلاح الدين', 'سيف الدين', 'ضياء الدين',
    'علاء الدين', 'تقي الدين', 'شمس الدين', 'فخر الدين',
};

bool _definitePair(String first,String second) =>
    _definiteOralCompounds.contains(_nameKey(first+' '+second)) ||
    (first=='عبد' && _nameKey(second).startsWith('ال'));

/// With no structured fields, recognize common compounds in the display name.
/// These guesses must not override known independent family-name fields.
List<String> oralDisplayNameParts(String text) {
  final words=_cleanName(text).split(' ').where((s)=>s.isNotEmpty).toList();
  const ambiguous = {'محمد جواد','محمد باقر','محمد مهدي','محمد حسين',
    'محمد رضا','محمد علي','احمد رضا','عبد الله','عبد الرحمن','عبد الرحيم',
    'عبد العزيز','عبد الكريم','عبد الملك','عبد القادر','عبد الوهاب',
    'عبد الرزاق','عبد السلام','عبد الغني','عبد الفتاح','عبد الباسط','عبد الحميد'};
  final result=<String>[];
  for(var i=0;i<words.length;i++){
    if(i+1<words.length && (_definitePair(words[i],words[i+1]) ||
        ambiguous.contains(_nameKey(words[i]+' '+words[i+1])))){
      result.add(words[i]+' '+words[++i]);
    } else {
      result.add(words[i]);
    }
  }
  return result;
}

String oralDisplayName(String text) => oralDisplayNameParts(text).take(3).join(' ');

/// Explicit name fields represent individual family generations. Do not
/// combine ambiguous adjacent given names such as محمد + علي or محمد + حسين.
/// Only rejoin unmistakable split compounds, then use the fourth stored field
/// if necessary to complete the three generations.
List<String> oralStructuredNameParts(Map row) {
  final raw = [
    oralFirst(row, ['name', 'firstName', 'givenName', 'studentFirstName']),
    oralFirst(row, ['fatherName', 'fatherFirstName', 'studentFatherName', 'fatherFullName']),
    oralFirst(row, ['grandFatherName', 'grandfatherName', 'grandFatherFirstName', 'studentGrandfatherName']),
    oralFirst(row, ['fathersGrandFatherName', 'greatGrandFatherName', 'greatGrandfatherName']),
  ].map(_cleanName).toList();
  if (raw.take(3).any((v) => v.isEmpty)) return const [];
  final parts = <String>[];
  for (var i = 0; i < raw.length && parts.length < 3; i++) {
    final part = raw[i];
    if (part.isEmpty) break;
    if (i + 1 < raw.length && raw[i + 1].isNotEmpty &&
        !part.contains(' ') && !raw[i + 1].contains(' ')) {
      if (_definitePair(part,raw[i+1])) {
        parts.add(part + ' ' + raw[++i]);
        continue;
      }
    }
    parts.add(part);
  }
  return parts;
}

String oralStudentName(Map row) {
  final structured = oralStructuredNameParts(row);
  if (structured.length == 3) return structured.join(' ');
  final full = oralFirst(row, ['fullName', 'studentName', 'displayName', 'name']);
  if (full.isNotEmpty && (structured.isEmpty ||
      full.split(RegExp(r'\s+')).length > structured.join(' ').split(RegExp(r'\s+')).length)) {
    final fallback = oralDisplayNameParts(full);
    if (fallback.length >= 3) return fallback.take(3).join(' ');
  }
  if (structured.isNotEmpty) return structured.join(' ');
  if(full.isNotEmpty && oralDisplayNameParts(full).length>=3) return oralDisplayName(full);
  final partial = [
    oralFirst(row, ['firstName','givenName','name']),
    oralFirst(row, ['fatherName','fatherFirstName']),
    oralFirst(row, ['grandFatherName','grandfatherName']),
  ].where((s)=>s.isNotEmpty).toList();
  return partial.isEmpty ? full : partial.join(' ');
}

String oralPrincipalName(Map school) {
  final nested = school['principal'] ?? school['manager'] ?? school['director'] ?? school['schoolManager'];
  final person = nested is Map ? nested : <String,dynamic>{};
  String pick(List<String> outer, List<String> inner) {
    final v = oralFirst(school, outer);
    return v.isNotEmpty ? v : oralFirst(person, inner);
  }
  final parts = <String,dynamic>{
    'name': pick(['principalFirstName','schoolPrincipalFirstName','directorFirstName','managerFirstName'], ['firstName','givenName']),
    'fatherName': pick(['principalFatherName','schoolPrincipalFatherName','directorFatherName','managerFatherName'], ['fatherName','fatherFirstName']),
    'grandFatherName': pick(['principalGrandfatherName','principalGrandFatherName','schoolPrincipalGrandfatherName','directorGrandfatherName','managerGrandfatherName'], ['grandfatherName','grandFatherName','grandFatherFirstName']),
    'fullName': pick(['principalName','schoolPrincipalName','schoolDirectorName','directorName','managerName','schoolManagerName','headmasterName','responsibleName','directorFullName','principalFullName','schoolManagerFullName','schoolHeadName'], ['fullName','name','employeeName','displayName']),
  };
  final full = oralFirst(parts,['fullName']);
  if(full.isEmpty && nested is String) parts['fullName'] = nested;
  return oralStudentName(parts);
}

int? oralProfileFor(String stage) {
  final s = _nameKey(stage).replaceAll(RegExp(r'[^ء-ي0-9٠-٩ ]'), ' ');
  const orders = ['اول', 'ثاني', 'ثالث', 'رابع', 'خامس', 'سادس'];
  final words = s.split(RegExp(r'\s+'));
  var index = orders.indexWhere((o)=>words.contains(o)||words.contains('ال'+o));
  if (index < 0) {
    final number = RegExp(r'(?:^|\s)([1-6١-٦])(?:\s|$)').firstMatch(s)?.group(1);
    if (number != null) index = '123456'.contains(number)
        ? '123456'.indexOf(number) : '١٢٣٤٥٦'.indexOf(number);
  }
  if (index < 0) return null;
  if (s.contains('ابتدائ')) return index;
  if (s.contains('متوسط') && index < 3) return index + 6;
  if ((s.contains('اعداد') || s.contains('علمي') || s.contains('ادبي') ||
      s.contains('احيائي') || s.contains('تطبيقي')) && index >= 3) return index + 6;
  return null;
}

/// Normalize year order independently of the PDF bidi engine.
String oralAcademicYear(String text) {
  var value=text.trim();
  for(var i=0;i<10;i++) {
    value=value.replaceAll('٠١٢٣٤٥٦٧٨٩'[i], '$i')
        .replaceAll('۰۱۲۳۴۵۶۷۸۹'[i], '$i');
  }
  final years=RegExp(r'(?:19|20)\d{2}').allMatches(value)
      .map((m)=>int.parse(m.group(0)!)).toList();
  if(years.length==2 && (years[0]-years[1]).abs()==1) {
    years.sort();
    return years.join('–');
  }
  return value;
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
