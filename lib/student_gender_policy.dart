/// Student sex and school admission policy are separate concepts.
/// The existing EMIS student contract documents 1=male and 2=female.
enum StudentSchoolGender { boys, girls, mixed, unknown }

class StudentGenderPolicy {
  StudentGenderPolicy._();

  static String _normalize(dynamic raw) {
    var value = (raw ?? '').toString().trim().toLowerCase();
    const arabic = '٠١٢٣٤٥٦٧٨٩';
    const persian = '۰۱۲۳۴۵۶۷۸۹';
    for (var i = 0; i < 10; i++) {
      value = value.replaceAll(arabic[i], '$i').replaceAll(persian[i], '$i');
    }
    return value.replaceAll(RegExp(r'[أإآ]'), 'ا')
        .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '')
        .replaceAll(RegExp(r'\s+'), ' ');
  }

  static int? studentCode(dynamic raw) {
    final value = _normalize(raw);
    if (const ['1', 'ذكر', 'الذكر', 'مذكر', 'male', 'm'].contains(value)) return 1;
    if (const ['2', 'انثى', 'الانثى', 'مؤنث', 'female', 'f'].contains(value)) return 2;
    return null;
  }

  static StudentSchoolGender schoolType(dynamic raw) {
    final value = _normalize(raw);
    if (const ['1', 'بنين', 'البنين', 'ذكور', 'ذكر', 'male', 'boys', 'male only'].contains(value)) {
      return StudentSchoolGender.boys;
    }
    if (const ['2', 'بنات', 'البنات', 'اناث', 'انثى', 'female', 'girls', 'female only'].contains(value)) {
      return StudentSchoolGender.girls;
    }
    if (const ['مختلط', 'مختلطة', 'مدرسة مختلطة', 'بنين وبنات', 'بنين و بنات', 'ذكور واناث', 'mixed', 'coed', 'co-ed', 'both'].contains(value)) {
      return StudentSchoolGender.mixed;
    }
    // The numeric code for mixed schools has not been verified. Do not guess.
    return StudentSchoolGender.unknown;
  }

  static StudentSchoolGender schoolTypeFromResponse(dynamic raw) {
    if (raw is Map) {
      final nested = raw['data'];
      if (nested != null) {
        final result = schoolTypeFromResponse(nested);
        if (result != StudentSchoolGender.unknown) return result;
      }
      final gender = raw['gender'] ?? raw['Gender'];
      // Only explicit gender fields or a gender option's own value are used.
      // A generic root id may be the school id and must never classify a school.
      for (final label in [raw['genderName'], raw['genderDisplayName']]) {
        final result = schoolType(label);
        if (result != StudentSchoolGender.unknown) return result;
      }
      if (gender is Map) {
        for (final value in [gender['displayName'], gender['name'], gender['label'], gender['value'], gender['id'], gender['code']]) {
          final result = schoolType(value);
          if (result != StudentSchoolGender.unknown) return result;
        }
      } else {
        final result = schoolType(gender);
        if (result != StudentSchoolGender.unknown) return result;
      }
      return StudentSchoolGender.unknown;
    }
    return schoolType(raw);
  }

  static bool requiresException(StudentSchoolGender school, int? student) {
    if (student != 1 && student != 2) return false;
    return (school == StudentSchoolGender.boys && student == 2) ||
        (school == StudentSchoolGender.girls && student == 1);
  }

  /// Keep the two documented student codes, never a school-only choice.
  /// Live labels are retained if they unambiguously match the student code.
  static List<Map<String, dynamic>> studentOptions(Iterable<dynamic>? source) {
    final labels = <int, String>{1: 'ذكر', 2: 'أنثى'};
    for (final item in source ?? const <dynamic>[]) {
      if (item is! Map) continue;
      final raw = item['value'] ?? item['id'] ?? item['code'];
      final label = (item['displayName'] ?? item['label'] ?? item['name'] ?? item['text'] ?? '').toString().trim();
      final code = studentCode(raw);
      if (code != null && studentCode(label) == code) labels[code] = label;
    }
    return [
      {'value': 1, 'displayName': labels[1]},
      {'value': 2, 'displayName': labels[2]},
    ];
  }

  /// Only display server messages in the active form; never persist response bodies.
  static String? serverMessage(dynamic decoded) {
    if (decoded is String && decoded.trim().isNotEmpty) return decoded.trim();
    if (decoded is! Map) return null;
    for (final key in ['message', 'error', 'title', 'detail']) {
      final value = decoded[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    final errors = decoded['errors'];
    if (errors is Map) {
      for (final value in errors.values) {
        if (value is String && value.trim().isNotEmpty) return value.trim();
        if (value is List && value.isNotEmpty && value.first is String) {
          return (value.first as String).trim();
        }
      }
    }
    return null;
  }
}
