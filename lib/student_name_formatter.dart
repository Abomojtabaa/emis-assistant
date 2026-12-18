/// Builds a three-part Arabic personal name while treating known compound names
/// as one logical component. Explicit EMIS name fields take priority over a
/// whitespace-split display name, so a compound name split across adjacent
/// API fields (for example: "علي" + "الأكبر") is rejoined before counting.
String composeThreePartStudentName({
  String givenName = '',
  String fatherName = '',
  String grandfatherName = '',
  String fullName = '',
  List<String> additionalNames = const [],
}) {
  String clean(String value) => value
      .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');

  String normalize(String value) => clean(value)
      .replaceAll(RegExp(r'[أإآٱ]'), 'ا')
      .replaceAll('ى', 'ي');

  const compoundNames = <String>{
    'عبد الله', 'عبدالـله', 'عبد الرحمن', 'عبدالرحمن',
    'عبد الرحيم', 'عبدالرحيم', 'عبد العزيز', 'عبدالعزيز',
    'عبد الكريم', 'عبدالكريم', 'عبد الملك', 'عبدالملك',
    'عبد القادر', 'عبدالقادر', 'عبد الوهاب', 'عبدالوهاب',
    'عبد الرزاق', 'عبدالرزاق', 'عبد السلام', 'عبدالسلام',
    'عبد الغني', 'عبدالغني', 'عبد الفتاح', 'عبدالفتاح',
    'عبد الباسط', 'عبدالباسط', 'عبد الحميد', 'عبدالحميد',
    'نور الدين', 'صلاح الدين', 'سيف الدين', 'ضياء الدين',
    'علاء الدين', 'تقي الدين', 'شمس الدين', 'فخر الدين',
    'علي الاكبر', 'علي الأكبر', 'محمد جواد', 'محمد باقر',
    'محمد مهدي', 'محمد حسين', 'محمد رضا', 'محمد علي',
    'احمد رضا', 'أحمد رضا', 'فاطمة الزهراء', 'زين العابدين',
  };

  bool isCompound(String value) => compoundNames.contains(normalize(value));

  List<String> logicalComponents(String value) {
    final words = clean(value).split(' ').where((part) => part.isNotEmpty).toList();
    final components = <String>[];
    var i = 0;
    while (i < words.length) {
      if (i + 1 < words.length) {
        final pair = '${words[i]} ${words[i + 1]}';
        if (isCompound(pair)) {
          components.add(pair);
          i += 2;
          continue;
        }
      }
      components.add(words[i]);
      i++;
    }
    return components;
  }

  final structured = <String>[
    givenName,
    fatherName,
    grandfatherName,
  ].map(clean).where((part) => part.isNotEmpty).toList();

  if (structured.isNotEmpty) {
    final components = <String>[];
    var i = 0;
    while (i < structured.length) {
      if (i + 1 < structured.length &&
          isCompound('${structured[i]} ${structured[i + 1]}')) {
        components.add('${structured[i]} ${structured[i + 1]}');
        i += 2;
      } else {
        components.addAll(logicalComponents(structured[i]));
        i++;
      }
    }

    // When one of the structured EMIS fields is absent, use the display name
    // only to fill missing parts; never replace correctly separated fields.
    for (final part in logicalComponents(fullName)) {
      if (components.length >= 3) break;
      final key = normalize(part);
      if (key.isNotEmpty && !components.any((item) => normalize(item) == key)) {
        components.add(part);
      }
    }
    return components.take(3).join(' ');
  }

  // Some EMIS responses expose only a complete display name. In that case,
  // preserve recognized compound Arabic names before taking the first 3 parts.
  final fallback = clean(fullName);
  if (fallback.isNotEmpty) {
    return logicalComponents(fallback).take(3).join(' ');
  }

  // Kept for compatibility with callers that supply additional name fields.
  final extras = additionalNames.map(clean).where((part) => part.isNotEmpty).toList();
  return extras.take(3).join(' ');
}


/// Builds the first four Arabic name components (student, father, grandfather,
/// great-grandfather), excluding the family surname.
String composeFourPartStudentName({
  String givenName = '',
  String fatherName = '',
  String grandfatherName = '',
  String greatGrandfatherName = '',
  String fullName = '',
}) {
  String clean(String value) => value
      .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');
  String normalize(String value) => clean(value)
      .replaceAll(RegExp(r'[أإآٱ]'), 'ا')
      .replaceAll('ى', 'ي');
  const compounds = <String>{
    'عبد الله', 'عبدالـله', 'عبد الرحمن', 'عبدالرحمن',
    'عبد الرحيم', 'عبدالرحيم', 'عبد العزيز', 'عبدالعزيز',
    'عبد الكريم', 'عبدالكريم', 'عبد الملك', 'عبدالملك',
    'عبد القادر', 'عبدالقادر', 'عبد الوهاب', 'عبدالوهاب',
    'عبد الرزاق', 'عبدالرزاق', 'عبد السلام', 'عبدالسلام',
    'عبد الغني', 'عبدالغني', 'عبد الفتاح', 'عبدالفتاح',
    'عبد الباسط', 'عبدالباسط', 'عبد الحميد', 'عبدالحميد',
    'نور الدين', 'صلاح الدين', 'سيف الدين', 'ضياء الدين',
    'علاء الدين', 'تقي الدين', 'شمس الدين', 'فخر الدين',
    'علي الاكبر', 'علي الأكبر', 'محمد جواد', 'محمد باقر',
    'محمد مهدي', 'محمد حسين', 'محمد رضا', 'محمد علي',
    'احمد رضا', 'أحمد رضا', 'فاطمة الزهراء', 'زين العابدين',
  };
  final fields = [givenName, fatherName, grandfatherName, greatGrandfatherName]
      .map(clean).where((part) => part.isNotEmpty).toList();
  final parts = <String>[];
  for (var i = 0; i < fields.length; i++) {
    final current = fields[i];
    if (i + 1 < fields.length &&
        compounds.contains(normalize('$current ${fields[i + 1]}'))) {
      parts.add('$current ${fields[++i]}');
      continue;
    }
    final words = current.split(' ').where((word) => word.isNotEmpty).toList();
    var j = 0;
    while (j < words.length) {
      if (j + 1 < words.length &&
          compounds.contains(normalize('${words[j]} ${words[j + 1]}'))) {
        parts.add('${words[j]} ${words[j + 1]}');
        j += 2;
      } else {
        parts.add(words[j++]);
      }
    }
  }
  // If EMIS supplies only a complete display name (or omits one or more
  // split fields), use its remaining components to complete the four-part
  // name without duplicating components already extracted above.
  final normalizedParts = parts.map(normalize).toSet();
  final fallbackWords = clean(fullName).split(' ').where((word) => word.isNotEmpty).toList();
  var index = 0;
  while (parts.length < 4 && index < fallbackWords.length) {
    if (index + 1 < fallbackWords.length &&
        compounds.contains(normalize('${fallbackWords[index]} ${fallbackWords[index + 1]}'))) {
      final compound = '${fallbackWords[index]} ${fallbackWords[index + 1]}';
      if (!normalizedParts.contains(normalize(compound))) {
        parts.add(compound);
        normalizedParts.add(normalize(compound));
      }
      index += 2;
      continue;
    }
    final word = fallbackWords[index++];
    if (!normalizedParts.contains(normalize(word))) {
      parts.add(word);
      normalizedParts.add(normalize(word));
    }
  }
  return parts.take(4).join(' ');
}

/// Keeps the complete EMIS display name for other non-certificate screens.
String composeFullStudentName({
  String givenName = '',
  String fatherName = '',
  String grandfatherName = '',
  String fullName = '',
  List<String> additionalNames = const [],
}) {
  String clean(String value) => value.trim().replaceAll(RegExp(r'\s+'), ' ');
  var complete = clean(fullName);
  for (final part in [givenName, fatherName, grandfatherName, ...additionalNames]
      .map(clean).where((part) => part.isNotEmpty)) {
    if (complete.isEmpty) {
      complete = part;
    } else if (!(' ${complete.toLowerCase()} ').contains(' ${part.toLowerCase()} ')) {
      complete = '$complete $part';
    }
  }
  return complete;
}
