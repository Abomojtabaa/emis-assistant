import 'emis_page_design.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

/// Reviewed import in memory. No access keys or raw data groups.
class NationalIdFormImport {
  NationalIdFormImport(Map<String, String> values, Uint8List? image)
      : fields = Map.unmodifiable(values),
        portrait = image == null ? null : Uint8List.fromList(image);
  final Map<String, String> fields;
  final Uint8List? portrait;

  static const identityKeys = <String>{
    'name', 'fatherName', 'grandFatherName', 'fathersGrandFatherName',
    'surName', 'motherName', 'mothersFatherName', 'mothersGrandFatherName',
    'nationalId', 'idNumber', 'gender', 'dateOfBirth', 'nationality',
    'countryOfBirth', 'issuingCountry', 'homeTown', 'issuingDate',
    'issuer', 'recordNumber', 'pageNumber', 'nameOfDocument',
    'birthCertificateNumber', 'otherIdNumber', 'jinsiyaIdNumber', 'imageUrl',
    'fatherNationalId', 'fatherIdNumber', 'fatherIdType', 'fatherIssuingCountry',
    'fatherRecordNumber', 'fatherPageNumber', 'fatherIssuer',
    'fatherBirthCertificateNumber', 'fatherIssuingDate',
    'fatherNameOfDocument', 'fatherOtherIdNumber',
  };
  static const labels = <String, String>{
    'name': 'الاسم الأول',
    'fatherName': 'اسم الأب',
    'grandFatherName': 'اسم والد الأب',
    'fathersGrandFatherName': 'اسم جد الأب (إن كان معروفاً)',
    'surName': 'اللقب',
    'motherName': 'اسم الأم',
    'mothersFatherName': 'اسم والد الأم',
    'mothersGrandFatherName': 'اسم جد الأم (إن كان معروفاً)',
    'dateOfBirth': 'تاريخ الولادة YYYY-MM-DD',
    'homeTown': 'مسقط الرأس',
  };
  static bool eligible(Map<String, String> data) =>
      ['BAC', 'PACE', 'PACE_CAN'].contains(data['authentication']) &&
      data['dg1'] == 'OK' && data['dg11'] == 'OK' && data['issuer'] == 'IRQ' &&
      data['nationalNumberStatus'] == 'OK' &&
      RegExp(r'^[0-9]{12}$').hasMatch(data['nationalNumber'] ?? '') &&
      (data['fullName'] ?? '').trim().isNotEmpty;

  static String clean(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ');

  // The observed double-space separator distinguishes the surname.
  // Proposals for compound names must be visually reviewed.
  static Map<String, String> propose(Map<String, String> data) {
    final values = <String, String>{for (final k in labels.keys) k: ''};
    final parts = (data['fullName'] ?? '').trim().split(RegExp(r'\s{2,}'));
    if (parts.length == 2) {
      values['surName'] = clean(parts.last);
      final words = clean(parts.first).split(' ');
      if (words.length >= 3) {
        values['name'] = words.take(words.length - 2).join(' ');
        values['fatherName'] = words[words.length - 2];
        values['grandFatherName'] = words.last;
      }
    }
    values['motherName'] = clean(data['motherName'] ?? '');
    values['mothersFatherName'] = clean(data['maternalGrandfatherName'] ?? '');
    final maternal = clean(data['motherAndFatherName'] ?? '');
    if (values['motherName']!.isEmpty && values['mothersFatherName']!.isEmpty &&
        maternal.isNotEmpty) {
      final words = maternal.split(' ');
      if (words.length == 2) {
        values['motherName'] = words.first;
        values['mothersFatherName'] = words.last;
      } else if (words.length == 3 && words[1] == 'عبد') {
        values['motherName'] = words.first;
        values['mothersFatherName'] = words.skip(1).join(' ');
      }
    }
    final id = data['nationalNumber'] ?? '';
    final birth = data['birth'] ?? '';
    // Suggest the year only if the observed ID prefix agrees with MRZ YY.
    if (RegExp(r'^[0-9]{12}$').hasMatch(id) &&
        RegExp(r'^[0-9]{6}$').hasMatch(birth) &&
        id.substring(2, 4) == birth.substring(0, 2)) {
      final date = '${id.substring(0, 4)}-${birth.substring(2, 4)}-${birth.substring(4, 6)}';
      if (validBirth(date)) values['dateOfBirth'] = date;
    }
    values['homeTown'] = clean(data['placeOfBirth'] ?? '');
    return values;
  }

  /// Automatic local import; the editable registration form is the review.
  static NationalIdFormImport? fromCard(Map<String, String> data, Uint8List? portrait) {
    if (!eligible(data)) return null;
    final fields = propose(data);
    // Without a review dialog, never invent boundaries of compound paternal names.
    final parts = (data['fullName'] ?? '').trim().split(RegExp(r'\s{2,}'));
    if (parts.length == 2) {
      final words = clean(parts.first).split(' ');
      if (words.length > 3) {
        final givenCount = clean(data['firstName'] ?? '').split(' ').where((w) => w.isNotEmpty).length;
        if (givenCount == words.length - 2) {
          fields['name'] = words.take(givenCount).join(' ');
          fields['fatherName'] = words[givenCount];
          fields['grandFatherName'] = words.last;
        } else {
          fields['name'] = '';
          fields['fatherName'] = '';
          fields['grandFatherName'] = '';
        }
      }
    }
    fields['nationalId'] = data['nationalNumber']!;
    fields['gender'] = data['gender'] ?? '';
    fields['nationality'] = data['nationality'] ?? '';
    return NationalIdFormImport(fields, portrait);
  }

  // EMIS uses integer gender codes 1 (male) and 2 (female).
  // If a lookup is missing, use the same canonical values as the official
  // student school-gender checks; never overwrite a populated catalog.
  static List<dynamic> genderCatalog(List<dynamic>? source) {
    if (source != null && source.any((item) => item is Map &&
        '${item['value'] ?? item['id'] ?? item['code'] ?? ''}'.trim().isNotEmpty)) {
      return List<dynamic>.of(source);
    }
    return <dynamic>[
      {'value': '1', 'displayName': 'ذكر'},
      {'value': '2', 'displayName': 'أنثى'},
    ];
  }

  static bool validBirth(String value) {
    if (!RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$').hasMatch(value)) return false;
    final d = DateTime.tryParse(value);
    return d != null && d.toIso8601String().substring(0, 10) == value &&
        d.year >= 1900 && !d.isAfter(DateTime.now());
  }

  /// Use actual values from the form's EMIS catalogs, not invented codes.
  static Map<String, String> resolve(
    Map<String, String> fields, Map<String, List<dynamic>> options,
  ) {
    String norm(String s) => s.trim().toLowerCase()
        .replaceAll(RegExp(r'[أإآٱ]'), 'ا').replaceAll('ى', 'ي')
        .replaceAll(RegExp(r'[\s\u064b-\u065f\u0640]'), '');
    String match(String key, List<String> aliases, {String? exactValue}) {
      final accepted = aliases.map(norm).toSet();
      final matches = <String>{};
      for (final item in options[key] ?? const []) {
        if (item is! Map) continue;
        final value = '${item['value'] ?? item['id'] ?? item['code'] ?? ''}'.trim();
        final label = '${item['displayName'] ?? item['label'] ?? item['name'] ?? item['text'] ?? value}';
        if (value.isNotEmpty && (value == exactValue ||
            accepted.contains(norm(label)) || accepted.contains(norm(value)))) {
          matches.add(value);
        }
      }
      return matches.length == 1 ? matches.single : '';
    }
    final output = <String, String>{...fields};
    output['idType'] = match('idType', [
      'البطاقة الوطنية الموحدة', 'البطاقة الوطنية', 'بطاقة وطنية موحدة',
      'بطاقة وطنية', 'الهوية الوطنية الموحدة', 'البطاقة الموحدة',
    ], exactValue: '12');
    final gender = (fields['gender'] ?? '').trim().toUpperCase();
    final male = ['MALE', 'M'].contains(gender);
    final female = ['FEMALE', 'F'].contains(gender);
    output['gender'] = '';
    if (male || female) {
      final code = male ? '1' : '2';
      final aliases = male
          ? ['ذكر', 'الذكر', 'مذكر', 'male', 'm']
          : ['أنثى', 'الأنثى', 'مؤنث', 'female', 'f'];
      final opposite = male
          ? ['أنثى', 'الأنثى', 'مؤنث', 'female', 'f']
          : ['ذكر', 'الذكر', 'مذكر', 'male', 'm'];
      final accepted = aliases.map(norm).toSet();
      final rejected = opposite.map(norm).toSet();
      final candidates = <String>{};
      var canonicalPresent = false;
      for (final item in genderCatalog(options['gender'])) {
        if (item is! Map) continue;
        final value = '${item['value'] ?? item['id'] ?? item['code'] ?? ''}'.trim();
        final label = norm('${item['displayName'] ?? item['label'] ?? item['name'] ?? item['text'] ?? value}');
        if (value.isEmpty || rejected.contains(label)) continue;
        if (value == code) canonicalPresent = true;
        if (accepted.contains(label) || accepted.contains(norm(value))) candidates.add(value);
      }
      output['gender'] = canonicalPresent ? code : candidates.length == 1 ? candidates.single : '';
    }
    output['nationality'] = fields['nationality'] == 'IRQ'
        ? match('nationality', ['عراقي', 'عراقية', 'العراقي', 'العراقية', 'العراق', 'Iraqi', 'Iraq', 'IRQ']) : '';
    output['issuingCountry'] = match('issuingCountry', ['العراق', 'عراق', 'Iraq', 'IRQ']);
    return output;
  }

  static String? validateIdentity(String original, Map<String, String> fields) {
    if (fields['nationalId']?.trim() != original || fields['idType']?.trim() != '12') {
      return 'تغيّر رقم البطاقة أو نوعها بعد الاستيراد. أعد قراءة البطاقة قبل الحفظ.';
    }
    if (['gender', 'nationality', 'issuingCountry'].any((key) => (fields[key] ?? '').trim().isEmpty)) {
      return 'أكمل الجنس والجنسية وبلد الإصدار من قوائم EMIS قبل الحفظ.';
    }
    if (!validBirth(fields['dateOfBirth']?.trim() ?? '')) {
      return 'راجع تاريخ الولادة قبل الحفظ.';
    }
    return null;
  }

  // Do not pass the identifier through dropdown diagnostic logging.
  static Future<void> checkUnique({
    required String number, required String token, required bool student,
  }) async {
    final path = student ? 'student' : 'employee';
    final uri = Uri.https('emis.moedu.gov.iq', '/api/$path/checknationalidnumber', {'value': number});
    try {
      final response = await http.get(uri, headers: {
        'Authorization': token,
        'Accept': 'application/json',
      }).timeout(const Duration(seconds: 25));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('تعذر التحقق من الرقم الوطني.');
      }
      final decoded = jsonDecode(response.body);
      if (decoded is Map && decoded['isUnique'] == false) {
        throw const _DuplicateNationalId();
      }
      if (decoded is! Map || decoded['isUnique'] != true) {
        throw Exception('لم يؤكد الخادم صلاحية الرقم الوطني للتسجيل.');
      }
    } on _DuplicateNationalId {
      throw Exception('رقم البطاقة الوطنية مسجل مسبقاً في EMIS.');
    } catch (_) {
      throw Exception('تعذر التحقق من عدم تكرار الرقم الوطني في EMIS. أعد المحاولة.');
    }
  }

  static Future<String> uploadPortrait({
    required Uint8List bytes, required String token, required bool student,
  }) async {
    final path = student ? 'student' : 'employee';
    final request = http.MultipartRequest(
      'POST', Uri.parse('https://emis.moedu.gov.iq/api/$path/uploadimage'),
    );
    request.headers['Authorization'] = token;
    request.headers['Accept'] = 'application/json';
    request.files.add(http.MultipartFile.fromBytes('image', bytes, filename: 'identity.jpg'));
    final streamed = await request.send().timeout(const Duration(seconds: 45));
    final body = await streamed.stream.bytesToString().timeout(const Duration(seconds: 45));
    if (streamed.statusCode != 200) throw Exception('تعذر رفع صورة البطاقة إلى EMIS.');
    final decoded = jsonDecode(body);
    final url = decoded is Map ? '${decoded['imageUrl'] ?? ''}'.trim() : '';
    if (url.isEmpty) throw Exception('لم يعُد EMIS برابط للصورة.');
    return url;
  }
}

class _DuplicateNationalId implements Exception {
  const _DuplicateNationalId();
}

class NationalIdImportReview extends StatefulWidget {
  const NationalIdImportReview({super.key, required this.data, this.portrait});
  final Map<String, String> data;
  final Uint8List? portrait;
  @override
  State<NationalIdImportReview> createState() => _NationalIdImportReviewState();
}
class _NationalIdImportReviewState extends State<NationalIdImportReview> {
  late final Map<String, TextEditingController> _c;
  bool _confirmed = false;
  bool _usePhoto = true;
  final _form = GlobalKey<FormState>();
  @override
  void initState() {
    super.initState();
    _c = NationalIdFormImport.propose(widget.data).map(
      (key, value) => MapEntry(key, TextEditingController(text: value)),
    );
  }
  @override
  void dispose() {
    for (final c in _c.values) { c.dispose(); }
    super.dispose();
  }
  void _accept() {
    if (!_confirmed || !(_form.currentState?.validate() ?? false)) return;
    final fields = <String, String>{
      for (final entry in _c.entries) entry.key: entry.value.text.trim(),
      'nationalId': widget.data['nationalNumber']!,
      'gender': widget.data['gender'] ?? '',
      'nationality': widget.data['nationality'] ?? '',
    };
    Navigator.of(context).pop(NationalIdFormImport(fields, _usePhoto ? widget.portrait : null));
  }
  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final maternal = data['motherAndFatherName'] ?? '';
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('مراجعة بيانات البطاقة قبل التعبئة'),
        content: SizedBox(
          width: 480,
          child: Form(
            key: _form,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('طابق جميع الحقول مع البطاقة. ستُستبدل بيانات الهوية الحالية فقط. لن تُرفع الصورة أو تُحفظ الاستمارة في EMIS قبل الضغط على الحفظ. القراءة لا تثبت الأصالة.'),
                  const SizedBox(height: 12),
                  EmisSection(title: 'البيانات المقروءة', icon: Icons.badge_outlined, children: [
                  SelectableText('الاسم كما ورد: ${data['fullName']}'),
                  if (maternal.isNotEmpty) SelectableText('حقل الأم ووالدها: $maternal'),
                  SelectableText('الرقم الوطني: ${data['nationalNumber']}'),
                  Text('الجنس: ${data['gender'] == 'MALE' ? 'ذكر' : data['gender'] == 'FEMALE' ? 'أنثى' : 'غير محدد'}'),
                  ]),
                  const Text('تقسيم الاسم والسنة الميلادية اقتراحات قابلة للتصحيح. الحقول غير المقروءة لا تُستنتج.'),
                  const SizedBox(height: 10),
                  for (final field in NationalIdFormImport.labels.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: TextFormField(
                        controller: _c[field.key],
                        decoration: InputDecoration(labelText: field.value, border: const OutlineInputBorder()),
                        onChanged: (_) { if (_confirmed) setState(() => _confirmed = false); },
                        validator: (v) {
                          final value = v?.trim() ?? '';
                          if (['name', 'fatherName', 'grandFatherName'].contains(field.key) && value.isEmpty) {
                            return 'راجع الاسم وأكمل هذا الحقل.';
                          }
                          if (field.key == 'dateOfBirth' && !NationalIdFormImport.validBirth(value)) {
                            return 'أدخل تاريخ الولادة الصحيح بصيغة YYYY-MM-DD.';
                          }
                          return null;
                        },
                      ),
                    ),
                  if (widget.portrait != null) ...[
                    Center(child: Image.memory(widget.portrait!, height: 150, fit: BoxFit.contain)),
                    CheckboxListTile(
                      value: _usePhoto,
                      title: const Text('استخدام صورة البطاقة عند حفظ الاستمارة'),
                      onChanged: (v) => setState(() { _usePhoto = v == true; _confirmed = false; }),
                    ),
                  ],
                  CheckboxListTile(
                    value: _confirmed,
                    onChanged: (v) => setState(() => _confirmed = v == true),
                    title: const Text('راجعت الهوية والأسماء والتاريخ والصورة وأوافق على تعبئة الاستمارة.'),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          FilledButton(onPressed: _confirmed ? _accept : null, child: const Text('تعبئة الاستمارة')),
        ],
      ),
    );
  }
}


/// Only these two fields leave the reader in father-identity mode.
class FatherNationalIdImport {
  const FatherNationalIdImport(this.number, this.grandfatherName);
  final String number;
  final String grandfatherName;

  static String proposeGrandfather(String fullName, {String fatherName = '', String grandfatherName = ''}) {
    // In the observed Iraqi DG11 layout the double space separates the surname.
    // Do not guess boundaries of compound names.
    final parts = fullName.trim().split(RegExp(r'\s{2,}'));
    if (parts.length != 2) return '';
    final personal = NationalIdFormImport.clean(parts.first);
    final father = NationalIdFormImport.clean(fatherName);
    final grandfather = NationalIdFormImport.clean(grandfatherName);
    // The student's existing father and grandfather fields can establish
    // the prefix, including compound names. Preserve the remaining name.
    if (father.isNotEmpty && grandfather.isNotEmpty) {
      final prefix = '$father $grandfather ';
      return personal.startsWith(prefix) ? personal.substring(prefix.length).trim() : '';
    }
    final names = personal.split(' ');
    return names.length == 3 ? names.last : '';
  }

  static FatherNationalIdImport? fromCard(Map<String, String> data, {String fatherName = '', String grandfatherName = ''}) {
    if (!NationalIdFormImport.eligible(data)) return null;
    return FatherNationalIdImport(data['nationalNumber']!, proposeGrandfather(data['fullName']!,
      fatherName: fatherName, grandfatherName: grandfatherName));
  }

  static Future<FatherNationalIdImport?> review(
    BuildContext context, Map<String, String> data,
    {String fatherName = '', String grandfatherName = ''}
  ) async {
    if (!NationalIdFormImport.eligible(data)) return null;
    final number = data['nationalNumber']!;
    final fullName = data['fullName']!;
    final controller = TextEditingController(text: proposeGrandfather(fullName,
      fatherName: fatherName, grandfatherName: grandfatherName));
    final form = GlobalKey<FormState>();
    bool confirmed = false;
    try {
      return await showDialog<FatherNationalIdImport>(
        context: context,
        barrierDismissible: false,
        builder: (context) => StatefulBuilder(
          builder: (context, refresh) => AlertDialog(
            title: const Text('مراجعة هوية الأب'),
            content: Form(
              key: form,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('تأكد أن البطاقة تخص والد الطالب. سيتم نقل الرقم الوطني واسم والد والد الأب فقط، دون تغيير بقية البيانات أو صورة الطالب.'),
                    const SizedBox(height: 12),
                    Text('اسم صاحب البطاقة: $fullName'),
                    if (fatherName.trim().isNotEmpty || grandfatherName.trim().isNotEmpty)
                      Text('اسم الأب المسجل للطالب: $fatherName $grandfatherName'),
                    SelectableText('الرقم الوطني: $number'),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: controller,
                      decoration: const InputDecoration(
                        labelText: 'اسم جد صاحب البطاقة (جد الأب للطالب)',
                        border: OutlineInputBorder(),
                      ),
                      validator: (v) => (v ?? '').trim().isEmpty
                          ? 'حدد اسم الجد من الاسم المقروء بعد مطابقته مع البطاقة.'
                          : null,
                      onChanged: (_) => refresh(() => confirmed = false),
                    ),
                    const Text('إذا كان الاسم مركباً، صحح حدود الاسم يدوياً. لا يُستخدم اللقب بدلاً من الجد.'),
                    CheckboxListTile(
                      value: confirmed,
                      onChanged: (v) => refresh(() => confirmed = v == true),
                      title: const Text('أؤكد أن الهوية تخص والد الطالب وأن اسم الجد صحيح.'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
              FilledButton(
                onPressed: !confirmed ? null : () {
                  if (form.currentState?.validate() != true) return;
                  Navigator.pop(context, FatherNationalIdImport(number, controller.text.trim()));
                },
                child: const Text('تعبئة الحقلين'),
              ),
            ],
          ),
        ),
      );
    } finally {
      controller.dispose();
    }
  }
}
