import 'dart:convert';

import 'package:flutter/foundation.dart';

/// أدوات موحّدة لقراءة قوائم EMIS (REST + جسر WebView) مع الحفاظ على
/// **القيمة الحقيقية** للخيار (value) منفصلة عن **النص المعروض** (displayName).
///
/// القواعد المعتمدة:
/// 1) استجابة REST من EMIS هي المرجع الأول للقيمة الحقيقية.
/// 2) الخيار الملتقط من مكوّن Vue (`_src == 'vue'`) قيمته حقيقية فيستبدل أي قيمة قديمة.
/// 3) نص DOM العام (`_src == 'dom'`) غير موثوق ولا يستبدل قيمة حقيقية.
///    استثناءً، تقبل الحقول النصية المؤكدة `_src == 'text'` عندما تأتي من صف خيار فعلي.
/// 4) القائمة الملتقطة "كاملة" (`_complete == true`) تحدّد العضوية (حذف ما زال من EMIS)
///    مع الإبقاء على القيم الحقيقية للعناصر المتطابقة.
class EmisOptions {
  EmisOptions._();

  /// مفاتيح القيم والتسميات التي قد ترد من واجهة EMIS أو REST.
  /// لا تُعرّف هذه الفئة أي قوائم خيارات ثابتة؛ الخيارات تأتي من المصدر الحي.
  /// Official teacher/employee catalogs copied from the EMIS web bundle
  /// index-DJdQRVYR.js (release referenced by TeacherFormPage-tPZYs2ka.js).
  /// Employment type additionally includes the current visible EMIS labels.
  /// The six new text candidates are screenshot-backed, not verified payloads.
  /// Live values take precedence over these candidates.
  static const Map<String, List<Map<String, dynamic>>> officialTeacherOptions = {
    'employmentType': [
      {'value': 'ملاك', 'displayName': 'ملاك', 'key': 'Permanent'},
      {'value': 'عقد', 'displayName': 'عقد', 'key': 'Contract'},
      {'value': 'محاضر مجاني', 'displayName': 'محاضر مجاني', 'key': 'FreeLecturer'},
      {'value': 'محاضر بآجر', 'displayName': 'محاضر بآجر', 'key': 'PaidLecturer'},
      {'value': 'مكلف من خارج وزارة التربية (عقد)', 'displayName': 'مكلف من خارج وزارة التربية (عقد)', '_src': 'observedLabel'},
      {'value': 'منسب من خارج وزارة التربية (عقد)', 'displayName': 'منسب من خارج وزارة التربية (عقد)', '_src': 'observedLabel'},
      {'value': 'مكلف من خارج وزارة التربية (ملاك)', 'displayName': 'مكلف من خارج وزارة التربية (ملاك)', '_src': 'observedLabel'},
      {'value': 'منسب من خارج وزارة التربية (ملاك)', 'displayName': 'منسب من خارج وزارة التربية (ملاك)', '_src': 'observedLabel'},
      {'value': 'منسب إلى الكلية التربوية المفتوحة', 'displayName': 'منسب إلى الكلية التربوية المفتوحة', '_src': 'observedLabel'},
      {'value': 'مكلف إلى الكلية التربوية المفتوحة', 'displayName': 'مكلف إلى الكلية التربوية المفتوحة', '_src': 'observedLabel'},
    ],
    'employeeCategory': [
      {'value': 'تدريسي', 'displayName': 'تدريسي', 'key': 'Teaching'},
      {'value': 'مرشد تربوي', 'displayName': 'مرشد تربوي', 'key': 'Counselor'},
      {'value': 'إداري', 'displayName': 'إداري', 'key': 'Administrative'},
      {'value': 'فني', 'displayName': 'فني', 'key': 'Technical'},
      {'value': 'خدمي', 'displayName': 'خدمي', 'key': 'Service'},
    ],
    'employmentGrade': [
      {'value': 'الدرجة العاشرة', 'displayName': 'الدرجة العاشرة', 'key': 'Grade10'},
      {'value': 'الدرجة التاسعة', 'displayName': 'الدرجة التاسعة', 'key': 'Grade9'},
      {'value': 'الدرجة الثامنة', 'displayName': 'الدرجة الثامنة', 'key': 'Grade8'},
      {'value': 'الدرجة السابعة', 'displayName': 'الدرجة السابعة', 'key': 'Grade7'},
      {'value': 'الدرجة السادسة', 'displayName': 'الدرجة السادسة', 'key': 'Grade6'},
      {'value': 'الدرجة الخامسة', 'displayName': 'الدرجة الخامسة', 'key': 'Grade5'},
      {'value': 'الدرجة الرابعة', 'displayName': 'الدرجة الرابعة', 'key': 'Grade4'},
      {'value': 'الدرجة الثالثة', 'displayName': 'الدرجة الثالثة', 'key': 'Grade3'},
      {'value': 'الدرجة الثانية', 'displayName': 'الدرجة الثانية', 'key': 'Grade2'},
      {'value': 'الدرجة الأولى', 'displayName': 'الدرجة الأولى', 'key': 'Grade1'},
    ],
    'currentPosition': [
      {'value': 'مدير مدرسة', 'displayName': 'مدير مدرسة', 'key': 'SchoolPrincipal'},
      {'value': 'معاون', 'displayName': 'معاون', 'key': 'Assistant'},
      {'value': 'معلم', 'displayName': 'معلم', 'key': 'Teacher'},
      {'value': 'مدرس', 'displayName': 'مدرس', 'key': 'Instructor'},
      {'value': 'إداري', 'displayName': 'إداري', 'key': 'Administrator'},
      {'value': 'مشرف', 'displayName': 'مشرف', 'key': 'Supervisor'},
      {'value': 'مرشد', 'displayName': 'مرشد', 'key': 'Counselor'},
      {'value': 'معاون مصحح', 'displayName': 'معاون مصحح', 'key': 'AssistantEditor'},
      {'value': 'غير ذلك', 'displayName': 'غير ذلك', 'key': 'Other'},
    ],
    'classificationPermanent': [
      {'value': 'موظف', 'displayName': 'موظف', 'key': 'Employee'},
      {'value': 'معلم', 'displayName': 'معلم', 'key': 'Teacher'},
    ],
    'classificationContract': [
      {'value': 'موظف بعقد', 'displayName': 'موظف بعقد', 'key': 'ContractEmployee'},
      {'value': 'محاضر بعقد', 'displayName': 'محاضر بعقد', 'key': 'ContractLecturer'},
    ],
  };

  static List<Map<String, dynamic>> officialOptionsForEmploymentType(String? type) {
    final normalized = norm(type);
    // EMIS may persist the canonical value ("ملاك") or return the
    // visible label ("ملاك دائم") when loading an existing employee record.
    // Both identify the same official permanent-employment catalog.
    final key = (normalized == norm('ملاك') ||
            normalized == norm('ملاك دائم'))
        ? 'classificationPermanent'
        : normalized == norm('عقد')
            ? 'classificationContract'
            : '';
    return <Map<String, dynamic>>[
      for (final item in officialTeacherOptions[key] ?? const <Map<String, dynamic>>[])
        Map<String, dynamic>.from(item),
    ];
  }

  static const List<String> defaultValueKeys = <String>[
    'value', 'id', 'code', 'shortName', 'key',
    'optionId', 'optionValue', 'itemId', 'itemValue', 'valueId',
    'genderId', 'countryId', 'statusId', 'employmentStatusId',
    'optionCode', 'itemCode', 'valueCode', 'idValue', 'lookupValue',
    'القيمة', 'المعرف', 'الرمز', 'كود',
    'typeId', 'lookupId', 'identifier',
  ];

  static const List<String> defaultLabelKeys = <String>[
    'displayName', 'displayNameAr', 'label', 'name', 'nameAr',
    'arabicName', 'text', 'title', 'description', 'descriptionAr',
    'optionName', 'itemName', 'valueName', 'statusName',
    'الاسم', 'اسم', 'النص', 'الوصف', 'التسمية',
  ];

  /// مفاتيح getemployeesoptions → مفاتيح حقول التطبيق (أسماء مطابقة فقط، بلا تخمين).
  /// المفاتيح التي ظهرت فعلياً في استجابة /employee/getemployeesoptions.
  /// الخيارات الأخرى في نموذج الموظف تُلتقط من نموذج EMIS الحي، ولا تُنسب
  /// إلى هذا الكتالوج دون دليل من الاستجابة.
  static const Map<String, List<String>> catalogKeys = <String, List<String>>{
    'ministryEntity': <String>['ministryentity'],
    'classification': <String>['classification', 'classifications'],
    'employeeCategory': <String>['employeecategory', 'employeecategories'],
    'employmentType': <String>['employmenttype', 'employmenttypes'],
    'employmentGrade': <String>['employmentgrade', 'employmentgrades'],
    'currentPosition': <String>['currentposition', 'currentpositions'],
    'positionType': <String>[
      'positiontype',
      'positiontypes',
      'currentemploymentposition',
    ],
    'educationLevel': <String>['educationlevel', 'educationlevels'],
    'specialization': <String>['specialization', 'specializations'],
    'employmentStatus': <String>['currentemploymentstatus'],
  };

  /// Canonical dropdown keys shared by every add/edit library.
  static const Map<String, List<String>> dropdownFieldAliases = <String, List<String>>{
    'ministryEntity': ['ministryEntity', 'ministryentity', 'الجهات'],
    'gender': ['gender', 'Gender', 'الجنس'],
    'nationality': ['nationality', 'الجنسية'],
    'countryOfBirth': ['countryOfBirth', 'بلد الولادة', 'محل الولادة'],
    'issuingCountry': ['issuingCountry', 'بلد الإصدار'],
    'idType': ['idType', 'IdentificationType', 'نوع الهوية', 'نوع الوثيقة'],
    'motherTongue': ['motherTongue', 'لغة الأم', 'اللغة الأم', 'لغة'],
    'studyLanguage': ['studyLanguage', 'لغة الدراسة'],
    'specialNeeds': ['specialNeeds', 'ذوي الاحتياجات الخاصة', 'ذوي الإحتياجات الخاصة'],
    'maritalStatus': ['maritalStatus', 'الحالة الاجتماعية'],
    'bloodGroup': ['bloodGroup', 'فصيلة الدم', 'فئة الدم'],
    'religion': ['religion', 'الديانة'],
    'economicLevel': ['economicLevel', 'حالة الاقتصادية', 'المستوى الاقتصادي'],
    'academicYearId': ['academicYearId', 'getActiveAcademicYear', 'السنة الدراسية'],
    'employmentType': ['employmentType', 'نوع التوظيف', 'نوع التعيين', 'نوع الملاك'],
    'employmentGrade': ['employmentGrade', 'الدرجة الوظيفية'],
    'employeeCategory': ['employeeCategory', 'نوع الموظف', 'فئة الموظف'],
    'classification': ['classification', 'التصنيف'],
    'currentPosition': ['currentPosition', 'المنصب الحالي'],
    'positionType': ['positionType', 'نوع الوظيفة', 'العنوان الوظيفي'],
    'educationLevel': ['educationLevel', 'التحصيل الدراسي', 'تحصیل الدراسي'],
    'specialization': ['specialization', 'الإختصاص', 'الاختصاص'],
    'employmentStatus': ['employmentStatus', 'الحالة الوظيفية'],
    'status': ['status', 'حالة السجل'],
    'stageId': ['stageId', 'المرحلة', 'الصف الدراسي'],
    'classRoomId': ['classRoomId', 'الشعبة', 'الصف'],
    'countryStructure': ['countryStructure'],
    'countryStructureId': ['countryStructureId', 'الموقع الجغرافي'],
    'addressCountry': ['addressCountry', 'الدولة', 'country'],
    'addressGovernorate': ['addressGovernorate', 'المحافظة', 'governorate'],
    'addressDistrict': ['addressDistrict', 'القضاء', 'district'],
    'addressTown': ['addressTown', 'الناحية', 'town'],
    'isCoveredBySocialWelfare': ['isCoveredBySocialWelfare', 'مشمول بمنحة الرعاية الاجتماعية'],
    'vaccinations': ['vaccinations', 'Vaccination', 'اللقاحات', 'التلقيحات'],
  };

  static Set<String> get dropdownFieldKeys => dropdownFieldAliases.keys.toSet();

  static bool isDropdownField(String key) => dropdownFieldAliases.containsKey(key) ||
      dropdownFieldAliases.values.any((aliases) => aliases.any((v) => norm(v) == norm(key)));

  /// مفتاح مقارنة عربي موحّد: بلا تشكيل/تطويل، همزات، تاء مربوطة، ياء، مسافات.
  static String norm(Object? input) {
    var s = '${input ?? ''}';
    s = s
        .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '')
        .replaceAll(RegExp(r'[\u0623\u0625\u0622\u0671]'), '\u0627')
        .replaceAll('\u0629', '\u0647')
        .replaceAll(RegExp(r'[\u0649\u06CC\u06D0]'), '\u064A')
        .replaceAll('\u06A9', '\u0643')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .toLowerCase();
    return s;
  }

  static String _key(Object? k) =>
      norm(k).replaceAll(RegExp(r'[^a-z0-9\u0600-\u06FF]'), '');

  /// Resolves live Vue/DOM field keys to canonical Flutter field keys.
  /// Exact normalized aliases only: never guess between similar fields.
  static String? resolveFieldKey(
    Object? rawKey,
    Map<String, List<String>> aliases, {
    Iterable<String>? allowedKeys,
  }) {
    final raw = norm(rawKey);
    if (raw.isEmpty) return null;
    final allowed = allowedKeys?.toSet() ??
        <String>{...aliases.keys, ...dropdownFieldAliases.keys};
    for (final key in allowed) {
      if (norm(key) == raw) return key;
    }
    for (final key in allowed) {
      final candidates = <String>[
        ...(aliases[key] ?? const <String>[]),
        ...(dropdownFieldAliases[key] ?? const <String>[]),
      ];
      if (candidates.any((v) => norm(v) == raw)) return key;
    }
    return null;
  }

  static dynamic _pick(Map<dynamic, dynamic> m, List<String> keys) {
    final lower = <String, dynamic>{
      for (final e in m.entries) _key(e.key): e.value,
    };
    for (final k in keys) {
      final v = lower[_key(k)];
      if (v != null && '$v'.trim().isNotEmpty && '$v' != 'null') return v;
    }
    return null;
  }

  /// يفتح أغلفة data/items/results/options/values حتى يصل إلى القائمة.
  static dynamic unwrap(dynamic raw) {
    for (var i = 0; i < 8; i++) {
      if (raw is String) {
        final text = raw.trim();
        if (!(text.startsWith('{') || text.startsWith('['))) break;
        try {
          raw = jsonDecode(text);
          continue;
        } catch (_) {
          break;
        }
      }
      if (raw is! Map) break;
      final lower = <String, dynamic>{
        for (final e in raw.entries) _key(e.key): e.value,
      };
      dynamic next;
      for (final k in const [
        'data', 'items', 'results', 'result', 'options', 'values',
        'records', 'list', 'payload', 'response',
        'employees', 'teachers', 'students', 'schools', 'entities',
        'stages', 'classrooms', 'subjects', 'exams', 'people',
        'البيانات', 'النتائج', 'الخيارات', 'القيم', 'السجلات',
      ]) {
        final candidate = lower[k];
        if (candidate is List || candidate is Map || candidate is String) {
          next = candidate;
          break;
        }
      }
      if (next == null || identical(next, raw)) break;
      raw = next;
    }
    return raw;
  }

  /// يحوّل أي استجابة قائمة من EMIS إلى {value, displayName} مع الإبقاء على
  /// بقية حقول العنصر الأصلية. القيمة تحتفظ بنوعها الأصلي (رقم/نص).
  static List<Map<String, dynamic>> parseList(
    dynamic raw, {
    List<String> valueKeys = defaultValueKeys,
    List<String> labelKeys = defaultLabelKeys,
  }) {
    raw = unwrap(raw);
    if (raw is Map) {
      final normalizedKeys = raw.keys.map(_key).toSet();
      final isSingleOption = <String>{
        ...valueKeys.map(_key),
        ...labelKeys.map(_key),
      }.any(normalizedKeys.contains);
      if (isSingleOption) {
        raw = <dynamic>[raw];
      } else {
        final mapped = <dynamic>[];
        for (final entry in raw.entries) {
          final key = entry.key.toString().trim();
          final item = entry.value;
          if (key.isEmpty || item == null) continue;
          if (item is Map) {
            final option = <String, dynamic>{
              for (final e in item.entries) e.key.toString(): e.value,
            };
            final hasValue = _pick(option, valueKeys) != null;
            if (!hasValue) option['value'] = key;
            mapped.add(option);
          } else if (item is List) {
            for (final child in item) {
              if (child is Map) {
                final option = <String, dynamic>{
                  for (final e in child.entries) e.key.toString(): e.value,
                };
                option.putIfAbsent('value', () => key);
                mapped.add(option);
              }
            }
          } else {
            mapped.add(<String, dynamic>{'value': key, 'displayName': item});
          }
        }
        raw = mapped;
      }
    }
    if (raw is! List) return <Map<String, dynamic>>[];
    final out = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final item in raw) {
      dynamic value;
      dynamic label;
      Map<String, dynamic>? extra;
      if (item is Map) {
        value = _pick(item, valueKeys) ?? _pick(item, labelKeys);
        label = _pick(item, labelKeys) ?? value;
        extra = <String, dynamic>{
          for (final e in item.entries) '${e.key}': e.value,
        };
      } else if (item != null) {
        value = item;
        label = item;
      }
      final v = '${value ?? ''}'.trim();
      final l = '${label ?? ''}'.trim();
      if (v.isEmpty || l.isEmpty || v == 'null' || !seen.add(v)) continue;
      out.add(<String, dynamic>{...?extra, 'value': value, 'displayName': l});
    }
    return out;
  }

  /// Form readiness depends on selectable catalog entries, never on a
  /// configured default or on whether the current value is null.
  static bool hasUsableFormCatalog(String field, Iterable<dynamic>? items) {
    if (items == null) return false;
    if (field == 'countryStructure') {
      // The stored catalog is already normalized. Inspect its immediate
      // children rather than rebuilding a potentially large tree on every
      // form rebuild.
      return items.whereType<Map>().any((node) =>
          !isPlaceholderOption(node) &&
          const ['children', 'items', 'subItems', 'childs'].any((key) {
            final children = node[key];
            return children is List && children.whereType<Map>().any((child) =>
                !isPlaceholderOption(child));
          }));
    }
    return items.whereType<Map>().any((item) =>
        !isPlaceholderOption(item) &&
        (item['value'] ?? item['id'] ?? item['code'] ?? '').toString().trim().isNotEmpty);
  }

  static List<String> missingFormCatalogs(
    Iterable<String> fields, Map<String, List<dynamic>> catalogs,
  ) => fields.where((key) => !hasUsableFormCatalog(key, catalogs[key])).toList();

  /// Geography is hierarchical. Root/group values may be strings, zero,
  /// or repeated between different labels. Normalize each sibling separately
  /// so a generic flat-list ID deduplication cannot discard entire countries.
  static List<Map<String, dynamic>> parseGeographicTree(dynamic raw) {
    raw = unwrap(raw);
    final items = raw is List ? raw : parseList(raw);
    final result = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final item in items) {
      if (item is! Map) continue;
      final parsed = parseList([item]);
      if (parsed.isEmpty || isPlaceholderOption(parsed.first)) continue;
      final node = parsed.first;
      final key = jsonEncode([node['value'].toString(), norm(node['displayName'])]);
      if (!seen.add(key)) continue;
      List<dynamic>? children;
      for (final field in ['children', 'items', 'subItems', 'childs']) {
        final candidate = item[field];
        if (candidate is List && candidate.isNotEmpty) {
          children = candidate;
          break;
        }
      }
      if (children != null) node['children'] = parseGeographicTree(children);
      result.add(node);
    }
    return result;
  }

  /// True for EMIS sentinel rows that describe an empty result, not a selectable option.
  static bool isPlaceholderOption(Map<dynamic, dynamic> option) {
    const placeholders = <String>{
      'no options', 'no option', 'no data', 'no records',
      'no options available', 'no data available', 'message',
      'لا توجد خيارات', 'لا توجد بيانات', 'لا توجد عناصر',
      'لا تتوفر خيارات', 'لا توجد خيارات متاحة', 'لم يتم العثور على خيارات',
    };
    final candidates = <dynamic>[
      option['value'], option['id'], option['displayName'], option['label'],
      option['name'], option['text'], option['message'],
    ];
    return candidates.any((value) => placeholders.contains(norm(value)));
  }

  static bool isPlaceholderList(Iterable<dynamic> options) {
    final rows = options.whereType<Map>().toList(growable: false);
    return rows.isEmpty || rows.every(isPlaceholderOption);
  }

  /// A label copied into value by DOM fallback is not a verified EMIS ID.
  static bool isSelectableLiveOption(Map<dynamic, dynamic> option) {
    if (isPlaceholderOption(option)) return false;
    final value = '${option['value'] ?? option['id'] ?? ''}'.trim();
    final label = '${option['displayName'] ?? option['label'] ?? option['text'] ?? ''}'.trim();
    if (value.isEmpty || label.isEmpty) return false;
    final source = '${option['_src'] ?? ''}'.trim();
    if (source == 'vue' || source == 'attr') return true;
    if (source == 'network') return value != label || option['_id'] == true || option['_complete'] == true;
    if (source == 'group') return value != label;
    // Emitted only for actual selectable option rows on known text-valued fields.
    if (source == 'text') return true;
    return value != label;
  }

  static List<Map<String, dynamic>> filterSelectableLiveOptions(
    Iterable<dynamic> options,
  ) => <Map<String, dynamic>>[
        for (final option in options)
          if (option is Map && isSelectableLiveOption(option))
            <String, dynamic>{for (final entry in option.entries) '${entry.key}': entry.value},
      ];

  static List<Map<String, dynamic>> _copy(List<dynamic> list) =>
      <Map<String, dynamic>>[
        for (final e in list)
          if (e is Map)
            <String, dynamic>{for (final x in e.entries) '${x.key}': x.value},
      ];

  /// يجمع كتالوجات موثوقة متعددة من EMIS دون أن يستبدل المصدر الجزئي
  /// مصدراً آخر. تُقدّم القوائم الأسبق عند تعارض القيمة أو التسمية.
  static List<Map<String, dynamic>> mergeCatalogs(
    Iterable<Iterable<dynamic>> catalogs,
  ) {
    final output = <Map<String, dynamic>>[];
    final values = <String>{};
    for (final catalog in catalogs) {
      for (final raw in catalog) {
        if (raw is! Map || isPlaceholderOption(raw)) continue;
        final option = <String, dynamic>{
          for (final entry in raw.entries) '${entry.key}': entry.value,
        };
        final value =
            '${option['value'] ?? option['id'] ?? option['code'] ?? ''}'.trim();
        final label = '${option['displayName'] ?? option['label'] ??
                option['name'] ?? option['text'] ?? value}'
            .trim();
        if (value.isEmpty || label.isEmpty || value == 'null' ||
            label == 'null') {
          continue;
        }
        if (values.contains(value)) {
          continue;
        }
        option['value'] = option['value'] ?? option['id'] ?? option['code'] ?? value;
        option['displayName'] = label;
        output.add(option);
        values.add(value);
      }
    }
    return output;
  }

  /// Nationality is a country, not the local/foreign classification.
  static bool isNationalityClassification(Object? raw) {
    final value = norm(raw);
    return const [
      'محلي', 'محليه', 'المحلي', 'اجنبي', 'اجنبيه', 'الاجنبي',
      'local', 'foreign', 'domestic', 'foreigner',
    ].contains(value);
  }

  static List<Map<String, dynamic>> nationalityOptions(Iterable<dynamic> raw) {
    final result = <Map<String, dynamic>>[];
    final labels = <String>{};
    for (final option in mergeCatalogs([raw])) {
      final label = option['displayName'];
      final value = option['value'];
      if (isNationalityClassification(label) || isNationalityClassification(value)) continue;
      if (labels.add(norm(label))) result.add(option);
    }
    return result;
  }

  /// Prefer genuine nationality options from the official form. The live country
  /// catalog used by the older EMIS forms supplies the complete country list.
  /// Preserve each authoritative option value; never invent a country code.
  static List<Map<String, dynamic>> nationalityCatalog(
    Iterable<dynamic> nationality,
    Iterable<dynamic> countries,
  ) => nationalityOptions([
    ...nationalityOptions(nationality),
    ...nationalityOptions(countries),
  ]);

  /// The former combined external assignment option was replaced by distinct
  /// options in EMIS. Never synthesize numeric IDs or enum keys.
  static bool isLegacyEmploymentType(Object? raw) {
    final value = norm(raw);
    return const [
      'مكلف او منسبي من خارج الوزاراة', 'مكلف او منسب من خارج الوزارة',
      'مكلف او منسبي من خارج الوزارة', 'مكلف او منسب من خارج وزارة التربية',
      'sourcedfromoutsideministry',
    ].map(norm).contains(value);
  }

  static List<Map<String, dynamic>> employmentTypeCatalog(Iterable<dynamic> raw) {
    final options = <Map<String, dynamic>>[];
    for (final item in mergeCatalogs([raw])) {
      if (isLegacyEmploymentType(item['value']) || isLegacyEmploymentType(item['displayName'])) continue;
      if (norm(item['displayName']) == norm('ملاك دائم') && norm(item['value']) == norm('ملاك')) {
        item['displayName'] = 'ملاك';
      }
      options.add(item);
    }
    return options;
  }

  /// Complete older cached catalogs with the current observed text choices.
  /// The four legacy values are known text values. The six additional values
  /// are provisional text candidates (not invented IDs); an authoritative
  /// REST/Vue value with the same label always wins.
  static List<Map<String, dynamic>> employmentTypeWithFallback(Iterable<dynamic> raw) {
    final current = employmentTypeCatalog(raw);
    final bundled = employmentTypeCatalog(officialTeacherOptions['employmentType'] ?? const []);
    String labelKey(Map<String, dynamic> option) {
      final label = norm(option['displayName']);
      return label == norm('ملاك دائم') ? norm('ملاك') : label;
    }
    final result = <Map<String, dynamic>>[];
    final usedLabels = <String>{};
    final usedValues = <String>{};
    void add(Map<String, dynamic> option) {
      final label = labelKey(option);
      final value = option['value'].toString();
      if (usedLabels.contains(label) || usedValues.contains(value)) return;
      usedLabels.add(label);
      usedValues.add(value);
      result.add({...option, if (label == norm('ملاك')) 'displayName': 'ملاك'});
    }
    // Retain the official visual order, selecting a real value before a
    // provisional label candidate for every matching option.
    for (final item in bundled) {
      final matches = current.where((c) => labelKey(c) == labelKey(item)).toList();
      final verified = matches.where((c) => c['_src'] != 'observedLabel').toList();
      add(verified.isNotEmpty ? verified.first : matches.isNotEmpty ? matches.first : item);
    }
    for (final item in current) { add(item); }
    return result;
  }

  static List<Map<String, dynamic>> mergeFieldLive(
    String field, List<dynamic> existing, List<dynamic> incoming,
  ) {
    if (field == 'employmentType') {
      final current = employmentTypeCatalog(existing);
      final live = employmentTypeCatalog(filterSelectableLiveOptions(incoming));
      if (live.isEmpty) return current;
      // The visible official catalog contains ten entries. Never replace a
      // richer catalog with a shorter capture (filtered/virtualized popup).
      final complete = live.length >= 10 && live.length >= current.length;
      return employmentTypeCatalog(mergeLive(current, [
        for (final item in live) {...item, if (!complete) '_complete': false},
      ]));
    }
    if (field != 'nationality') return mergeLive(existing, incoming);
    final current = nationalityOptions(existing);
    final live = nationalityOptions(filterSelectableLiveOptions(incoming));
    if (live.isEmpty) return current;
    // A partial UI snapshot cannot shrink the full country catalog.
    final matched = mergeLive(current, [
      for (final option in live) {...option, '_complete': false},
    ]);
    return nationalityCatalog(matched, current);
  }

  /// يدمج خيارات التقطها جسر WebView من صفحة EMIS الحية مع القائمة الحالية
  /// دون إفساد القيم الحقيقية (انظر القواعد في أعلى الملف).
  static List<Map<String, dynamic>> mergeLive(
    List<dynamic> existing,
    List<dynamic> incoming,
  ) {
    final live = filterSelectableLiveOptions(incoming);
    final current = _copy(existing)
        .where((option) => !isPlaceholderOption(option))
        .toList(growable: false);
    if (live.isEmpty) return current;

    bool authoritative(Map<String, dynamic> option) {
      final source = '${option['_src'] ?? ''}'.trim();
      final value = '${option['value'] ?? ''}'.trim();
      final label = '${option['displayName'] ?? ''}'.trim();
      return source == 'vue' || source == 'attr' || source == 'text' ||
          (source == 'network' && (value != label || option['_id'] == true || option['_complete'] == true)) ||
          (source == 'group' && value != label);
    }

    final complete = live.every((option) =>
        option['_complete'] == true && authoritative(option));
    final out = <Map<String, dynamic>>[];
    final used = <int>{};
    for (final option in live) {
      final label = norm(option['displayName']);
      final value = '${option['value']}'.trim();
      var index = current.indexWhere((old) =>
          norm(old['displayName'] ?? old['label'] ?? old['name']) == label);
      if (index < 0) {
        index = current.indexWhere((old) =>
            '${old['value'] ?? old['id'] ?? ''}'.trim() == value);
      }
      if (index >= 0 && !used.contains(index)) {
        final base = Map<String, dynamic>.from(current[index]);
        if (authoritative(option)) base['value'] = option['value'];
        base['displayName'] = option['displayName'];
        if (authoritative(option)) {
          base['_src'] = option['_src'];
          base['_complete'] = option['_complete'] == true;
        }
        out.add(base);
        used.add(index);
      } else if (index < 0) {
        out.add(Map<String, dynamic>.from(option));
      }
    }
    if (!complete) {
      for (var index = 0; index < current.length; index++) {
        if (!used.contains(index)) out.add(current[index]);
      }
    }
    return out;
  }

  /// يستخرج كل قوائم getemployeesoptions المعروفة (وبقية المفاتيح تُطبع للتشخيص).
  static Map<String, List<Map<String, dynamic>>> extractCatalog(dynamic root) {
    root = unwrap(root);
    final out = <String, List<Map<String, dynamic>>>{};
    if (root is! Map) return out;
    final source = <String, dynamic>{
      for (final e in root.entries) _key(e.key): e.value,
    };
    debugPrint(
      'EMIS getemployeesoptions keys: ${root.keys.map((k) => '$k(${root[k] is List ? (root[k] as List).length : root[k].runtimeType})').join(', ')}',
    );
    catalogKeys.forEach((field, names) {
      for (final n in names) {
        if (!source.containsKey(n)) continue;
        final parsed = parseList(source[n])
            .where((option) => !isPlaceholderOption(option))
            .toList(growable: false);
        if (parsed.isNotEmpty) {
          out[field] = parsed;
          break;
        }
      }
    });
    for (final wrapper in const ['data', 'result', 'options', 'payload']) {
      final nested = source[wrapper];
      if (nested is Map) {
        extractCatalog(nested).forEach((k, v) => out.putIfAbsent(k, () => v));
      }
    }
    return out;
  }
}
