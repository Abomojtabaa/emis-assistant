/// Direct, non-calculated values only. Missing or malformed grade collections
/// are never evidence that a clear operation was saved.
Object? _gradeCollection(Map row) => row['grades'] ?? row['examScores'] ??
    row['examGrades'] ?? row['scores'] ?? row['marks'];

List<dynamic>? _gradeMatches(Map row, Set<String> examIds) {
  final raw = _gradeCollection(row);
  if (raw is List) {
    if (raw.any((e) => e is! Map)) return null;
    final matching = <dynamic>[];
    for (final item in raw.cast<Map>()) {
      final id = item['examId'] ?? item['exam_id'] ?? item['examID'] ??
          item['exam'] ?? item['markId'] ?? item['id'];
      if (id == null) return null;
      if (examIds.contains('$id'.trim())) matching.add(item);
    }
    return matching;
  }
  if (raw is Map) {
    return [for (final entry in raw.entries)
      if (examIds.contains('${entry.key}'.trim()))
        entry.value is Map ? entry.value : {'grade': entry.value}];
  }
  return null;
}

const _keys = ['grade', 'score', 'mark', 'markScore', 'scoreValue', 'value'];

String? emisDirectGrade(Map row, Set<String> examIds) {
  final matching = _gradeMatches(row, examIds);
  if (matching == null || matching.length != 1) return null;
  final match = matching.single;
  if (match is! Map) return null;
  for (final key in _keys) {
    final val = match[key];
    if (val != null) return '$val'.trim();
  }
  return null;
}

bool emisGradeMatches(Map row, Set<String> examIds, dynamic expected) {
  final matching = _gradeMatches(row, examIds);
  if (matching == null || matching.length > 1) return false;
  if (matching.isEmpty) return expected == null;
  final match = matching.single;
  if (match is! Map || !_keys.any(match.containsKey)) return false;
  final actual = emisDirectGrade(row, examIds);
  if (expected == null) return actual == null || actual.isEmpty;
  if (actual == null) return false;
  if (expected is num) return num.tryParse(actual) == expected;
  return actual == '$expected'.trim();
}
