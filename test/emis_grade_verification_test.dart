import 'package:flutter_test/flutter_test.dart';
import '../lib/emis_grade_verification.dart';

void main() {
  const ids = {'5'};
  test('checks only selected exam and supports numeric or special grades', () {
    final row = {'grades': [{'examId': 5, 'grade': 80}, {'examId': 6, 'grade': 90}]};
    expect(emisGradeMatches(row, ids, 80), true);
    expect(emisGradeMatches(row, ids, 90), false);
    expect(emisGradeMatches({'grades': {'5': 'غ'}}, ids, 'غ'), true);
    expect(emisDirectGrade({'grades': {'5': 'م'}}, ids), 'م');
  });
  test('clear requires a recognized collection and unambiguous data', () {
    expect(emisGradeMatches({}, ids, null), false);
    expect(emisGradeMatches({'grades': []}, ids, null), true);
    expect(emisGradeMatches({'grades': {'5': null}}, ids, null), true);
    expect(emisGradeMatches({'grades': [{'examId': 5}]}, ids, null), false);
    expect(emisGradeMatches({'grades': [{'examId': 5, 'grade': 1}, {'examId': 5, 'grade': 1}]}, ids, 1), false);
  });
}
