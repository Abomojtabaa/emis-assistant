import 'dart:convert';

/// A raw record and the initial form are distinct: formatting and absent
/// values must not silently become updates.
class EmisEditSnapshot {
  final Map<String, dynamic> original;
  final Map<String, dynamic> baseline;
  EmisEditSnapshot(Map<String, dynamic> raw, Map<String, dynamic> form)
      : original = copy(raw), baseline = copy(form);
  static Map<String, dynamic> copy(Map<String, dynamic> value) =>
      Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);
  static bool equal(dynamic a, dynamic b) {
    if (a is Map && b is Map) {
      return a.length == b.length && a.keys.every((key) => b.containsKey(key) && equal(a[key], b[key]));
    }
    if (a is List && b is List) {
      return a.length == b.length && Iterable<int>.generate(a.length).every((i) => equal(a[i], b[i]));
    }
    return a == b;
  }

  /// Keep changes made elsewhere to fields the user did not edit.
  /// Never rebase onto a different person, school or staff category.
  EmisEditSnapshot rebase(Map<String, dynamic> fresh) {
    final originalId = read(original, 'id')?.toString();
    if (originalId == null || originalId.isEmpty || read(fresh, 'id')?.toString() != originalId) {
      throw StateError('استجابة السجل غير مطابقة؛ لم يتم الحفظ');
    }
    for (final key in ['schoolId', 'currentBelongToEntityId', 'isTeacher']) {
      final old = read(original, key);
      final current = read(fresh, key);
      if (old != null && current != null && old.toString() != current.toString()) {
        throw StateError('تغير نطاق السجل؛ أعد فتح صفحة التعديل');
      }
    }
    return EmisEditSnapshot(fresh, baseline);
  }
  static String? matchingKey(Map map, String key) {
    for (final k in map.keys) {
      if (k.toString().toLowerCase() == key.toLowerCase()) return k.toString();
    }
    return null;
  }
  static dynamic read(Map map, String key) {
    final actual = matchingKey(map, key);
    return actual == null ? null : map[actual];
  }
  static void write(Map<String, dynamic> map, String key, dynamic value) {
    map[matchingKey(map, key) ?? key] = value;
  }
  static Map<String, dynamic> merge(
    Map<String, dynamic> raw, Map before, Map after, Map formatted,
  ) {
    final result = copy(raw);
    for (final key in {...before.keys, ...after.keys}) {
      final name = key.toString();
      final previous = before[key], next = after[key];
      if (equal(previous, next)) continue;
      final formatKey = matchingKey(formatted, name);
      final value = formatKey == null ? next : formatted[formatKey];
      if (previous is Map && next is Map && value is Map) {
        final old = read(result, name);
        write(result, name, merge(
          old is Map ? Map<String, dynamic>.from(old) : <String, dynamic>{},
          previous, next, value,
        ));
      } else {
        write(result, name, value);
      }
    }
    return result;
  }
  Map<String, dynamic> student(Map<String, dynamic> form, Map<String, dynamic> formatted) =>
      merge(original, baseline, form, formatted);
  Map<String, dynamic> staff(Map<String, dynamic> form, Map<String, dynamic> formatted) {
    final before = copy(baseline), after = copy(form);
    const virtual = ['employmentStatus', 'employmentStatusReason', 'assignedEntityName',
      'positionType', 'currentPosition'];
    for (final key in virtual) {
      before.remove(key);
      after.remove(key);
    }
    final result = merge(original, before, after, formatted);
    final rawEmployment = read(original, 'employmentRecord');
    final employment = rawEmployment is Map ? rawEmployment : const {};
    if (!equal(baseline['positionType'], form['positionType'])) {
      write(result, 'currentEmploymentPosition', form['positionType']);
    }
    if (!equal(baseline['currentPosition'], form['currentPosition'])) {
      write(result, 'currentPosition', form['currentPosition']);
      _updateHistory(result, employment, 'employmentPositions', {
        'position': form['currentPosition'],
      });
    }
    final changes = <String, dynamic>{};
    if (!equal(baseline['employmentStatus'], form['employmentStatus'])) {
      changes['statusType'] = form['employmentStatus'];
      write(result, 'isCurrentlyActive', form['employmentStatus'] == 'مستمر' ||
          form['employmentStatus'] == 'Active');
    }
    if (!equal(baseline['employmentStatusReason'], form['employmentStatusReason'])) {
      changes['reason'] = form['employmentStatusReason'];
    }
    if (!equal(baseline['assignedEntityName'], form['assignedEntityName'])) {
      changes['assignedEntityName'] = form['assignedEntityName'];
    }
    if (changes.isNotEmpty) {
      _updateHistory(result, employment, 'employmentStatuses', changes);
    }
    final address = read(result, 'address');
    final rawAddress = read(original, 'address');
    if (address is Map<String, dynamic> && rawAddress is Map) {
      final oldForm = baseline['address'];
      final newForm = form['address'];
      if (oldForm is Map && newForm is Map) {
        for (final entry in {'address1': 'branch', 'address2': 'neighborhood'}.entries) {
          if (!equal(oldForm[entry.key], newForm[entry.key]) &&
              matchingKey(rawAddress, entry.value) != null) {
            write(address, entry.value, newForm[entry.key]);
          }
        }
      }
    }
    for (final key in ['employmentStatuses', 'employmentPositions',
      'currentEmploymentPosition', 'currentPosition', 'currentBelongToEntityId',
      'initiateDate', 'isCurrentlyActive']) {
      if (matchingKey(result, key) == null && matchingKey(employment, key) != null) {
        write(result, key, read(employment, key));
      }
    }
    return result;
  }
  static void _updateHistory(Map<String, dynamic> result, Map employment,
      String key, Map<String, dynamic> changes) {
    final raw = read(result, key) ?? read(employment, key);
    final rows = raw is List ? List<dynamic>.from(raw) : <dynamic>[];
    if (rows.isEmpty || rows.first is! Map) {
      throw StateError('لا يوجد سجل وظيفي أصلي صالح لتحديث الحالة أو المنصب.');
    }
    final first = Map<String, dynamic>.from(rows.first as Map);
    changes.forEach((name, value) => write(first, name, value));
    rows[0] = first;
    write(result, key, rows);
  }
}
