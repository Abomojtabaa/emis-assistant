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

/// A zero maximum means "not specified by the available source", not a
/// zero-mark field. Blank forms may omit it; scored forms require confirmation
/// of positive maxima supplied by the school.
int? oralMaximum(List<OralField> fields) =>
    fields.any((f)=>f.max<=0)?null:fields.fold<int>(0,(sum,f)=>sum+f.max);

String oralFieldHeading(OralField field) =>
    field.max>0?'${field.label}\n(${field.max})':field.label;

String oralPresetSource(int profile,String subject) {
  if(subject==oralSubjects[1]){
    if(profile==5) return 'نموذج مدرسة الوسام الابتدائية المرفق: خمسة حقول دون درجات قصوى. ليس تعميماً وزارياً.';
    if(profile>=6) return 'جدول تقسيم العربية المتداول لعام 2025 (نسخة غير موثقة مباشرة من الوزارة)، 20 درجة؛ يحتاج اعتماد المدرسة.';
    return 'حقول استرشادية للمرحلة الابتدائية؛ لا يتوفر سلم شفوي حديث موثق لكل حقل.';
  }
  if(subject==oralSubjects[2]){
    if(profile>=6) return 'خارطة درجات الإنجليزية المتداولة 2024–2025؛ يجب التأكد من تحديثات المنهج والتعليمات الحالية.';
    if(profile>=4) return 'دليل إداري متداول: 40 درجة؛ تعليمات إشراف الكرخ الثانية 2024–2025 تؤكد إضافة الإصغاء للخامس والسادس. راجع أحدث سلم.';
    return 'قالب مدرسي استرشادي؛ لم يُتحقق من الدرجات القصوى الحالية.';
  }
  if(subject==oralSubjects[0]&&profile>=6) return 'نموذج مدرسي متداول 2022–2023: حفظ وتلاوة ومعانٍ وتفسير. ليس تعميماً وزارياً.';
  if(profile<4) return 'تعليمات امتحانات 1988 تنص على الشفوي للصفوف الأربع الأولى؛ التفاصيل أدناه استرشادية بلا سلم حديث موثق.';
  return 'مادة إضافية عند اعتمادها من المدرسة؛ لا يوجد سلم شفوي حديث موثق هنا.';
}

/// Core suggested materials. Other subjects remain available explicitly.
/// The 1988 regulation is not used to assert current detailed marks.
List<String> oralDefaultSubjects(int profile) => oralSubjects.take(3).toList();

List<OralField> oralPreset(int profile, String subject) {
  if (subject == oralSubjects[0]) {
    if (profile < 6) return const [
      OralField('القرآن', 0), OralField('الحديث', 0),
      OralField('العقيدة والعبادات', 0), OralField('السيرة', 0),
      OralField('الآداب', 0),
    ];
    return const [OralField('الحفظ', 3), OralField('التلاوة', 3),
      OralField('المعاني', 2), OralField('التفسير', 2)];
  }
  if (subject == oralSubjects[1]) {
    if (profile == 5) return const [
      OralField('القواعد', 0), OralField('القراءة', 0),
      OralField('الإنشاء', 0), OralField('المحادثة', 0),
      OralField('الإملاء', 0),
    ];
    if (profile < 4) return const [OralField('القراءة', 0),
      OralField('المحفوظات', 0), OralField('المحادثة', 0)];
    if (profile == 4) return const [OralField('القراءة', 0),
      OralField('المحفوظات', 0), OralField('المحادثة', 0)];
    if (profile == 6 || profile == 7) return const [
      OralField('القراءة', 5), OralField('القواعد', 5),
      OralField('المعاني', 5), OralField('المحفوظات', 5)];
    return const [OralField('القراءة', 10), OralField('القواعد', 5), OralField('المعاني', 5)];
  }
  if (subject == oralSubjects[2]) {
    if (profile < 3) return const [OralField('الإصغاء', 0),
      OralField('التحدث', 0), OralField('القراءة', 0),
      OralField('المشاركة', 0)];
    if (profile == 3) return const [
      OralField('التحدث والتلفظ', 0), OralField('القراءة الجهرية', 0)];
    if (profile < 6) return const [OralField('الإصغاء والفهم', 10),
      OralField('التحدث والتواصل', 20), OralField('القراءة الجهرية', 10)];
    if (profile == 11) return const [OralField('فهم الاستماع', 10),
      OralField('القراءة', 5), OralField('التحدث', 5)];
    return const [OralField('فهم الاستماع', 10), OralField('القراءة', 10),
      OralField('المشروع والتحدث', 10)];
  }
  if (subject == oralSubjects[3]) return const [OralField('الأعداد', 0),
    OralField('العمليات', 0), OralField('المسائل', 0), OralField('المفاهيم', 0)];
  if (subject == oralSubjects[4]) return const [OralField('المفاهيم', 0),
    OralField('الصور والمقارنة', 0), OralField('التعليل', 0)];
  if (subject == oralSubjects[5]) return const [OralField('المعلومات', 0),
    OralField('المفاهيم', 0), OralField('الخرائط', 0)];
  if (subject == oralSubjects[6] || subject == oralSubjects[7]) return const [
    OralField('الاستماع', 0), OralField('المحادثة', 0),
    OralField('القراءة', 0), OralField('النطق', 0)];
  return const [OralField('الشفوي', 0)];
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
