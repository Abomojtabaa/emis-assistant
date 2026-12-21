/// Read-only local index. No record is deleted or merged automatically.
class SchoolIndexEntry {
  final String kind, id, name, stage, room, birthday, identity;
  const SchoolIndexEntry(this.kind, this.id, this.name, this.stage, this.room,
    this.birthday, this.identity);
  static String _first(Map row, List<String> keys) {
    for (final key in keys) {
      final value = row[key]?.toString().trim() ?? '';
      if (value.isNotEmpty && !const {'null','-','0'}.contains(value.toLowerCase())) return value;
    }
    return '';
  }
  factory SchoolIndexEntry.fromRow(String kind, Map row) {
    final names = [
      _first(row, ['firstName', 'studentFirstName']),
      _first(row, ['fatherName', 'secondName']),
      _first(row, ['grandFatherName', 'grandfatherName', 'thirdName']),
      _first(row, ['fathersGrandFatherName', 'fourthName']),
      _first(row, ['surname', 'lastName', 'familyName']),
    ].where((v) => v.isNotEmpty).join(' ');
    final fullName = _first(row, ['fullName','studentName','employeeName','name']);
    final doc = row['identification'] ?? row['Identification'];
    final identity = _first(row, ['nationalId','nationalNumber','identificationNumber']);
    return SchoolIndexEntry(kind, _first(row, ['id','studentId','employeeId']),
      fullName.isNotEmpty ? fullName : names,
      _first(row, ['studentStage','stageName','stage']),
      _first(row, ['classRoomName','classRoom','room']),
      _first(row, ['birthDate','dateOfBirth','birthday']),
      identity.isNotEmpty ? identity : (doc is Map
          ? _first(doc, ['nationalNumber','nationalId','identificationNumber','number']) : ''));
  }
}

String normalizeSchoolSearch(String value) => value.trim().toLowerCase()
    .replaceAll(RegExp(r'[\u064B-\u065F\u0640]'), '')
    .replaceAll(RegExp(r'[أإآٱ]'), 'ا')
    .replaceAll('ى', 'ي')
    .replaceAll(RegExp(r'\s+'), ' ');

class SchoolIndex {
  final List<SchoolIndexEntry> entries;
  SchoolIndex({required Iterable<dynamic> students, required Iterable<dynamic> teachers,
      required Iterable<dynamic> employees}) : entries = [
    for (final row in students.whereType<Map>()) SchoolIndexEntry.fromRow('طالب', row),
    for (final row in teachers.whereType<Map>()) SchoolIndexEntry.fromRow('معلم', row),
    for (final row in employees.whereType<Map>()) SchoolIndexEntry.fromRow('موظف', row),
  ];
  Set<int> possibleDuplicates() {
    final groups = <String, List<int>>{};
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      if (e.id.isEmpty) continue;
      final name = normalizeSchoolSearch(e.name);
      final date = e.birthday.split('T').first.split(' ').first;
      // Do not classify a matching name alone as duplicate.
      if (name.split(' ').length >= 3 && date.isNotEmpty) {
        (groups['${e.kind}:name:$name:$date'] ??= []).add(i);
      }
      // Identity is used only for matching and never rendered or exported.
      final identity = e.identity.replaceAll(RegExp(r'\s+'), '');
      if (RegExp(r'^\d{12}$').hasMatch(identity)) {
        (groups['${e.kind}:identity:$identity'] ??= []).add(i);
      }
    }
    return {for (final group in groups.values)
      if (group.map((i) => entries[i].id).toSet().length > 1) ...group};
  }

  List<int> search(String query, String kind, {bool duplicatesOnly = false}) {
    final words = normalizeSchoolSearch(query).split(' ').where((v) => v.isNotEmpty);
    final duplicates = duplicatesOnly ? possibleDuplicates() : const <int>{};
    return [
      for (var i = 0; i < entries.length; i++)
        if ((kind.isEmpty || entries[i].kind == kind) &&
            (!duplicatesOnly || duplicates.contains(i)) &&
            words.every((word) => normalizeSchoolSearch(
              '${entries[i].name} ${entries[i].stage} ${entries[i].room}').contains(word))) i,
    ];
  }
}
