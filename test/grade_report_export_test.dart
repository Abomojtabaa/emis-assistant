import 'package:flutter_test/flutter_test.dart';
import 'package:iraq_emis/grade_report_export.dart';

void main() {
  final exams = <Map<String, dynamic>>[
    {'id': 1}, {'id': 2},
    {'id': 3, 'type': {'operation': 'AVERAGE', 'dependsOn': [1, 2]}},
  ];
  test('direct grades retain zero, special marks and empty values', () {
    final student = <String, dynamic>{'grades': [
      {'examId': 1, 'grade': 0}, {'examId': 2, 'grade': 'غ'},
    ]};
    expect(GradeReportExport.gradeValue(student, exams[0], exams), '0');
    expect(GradeReportExport.gradeValue(student, exams[1], exams), 'غ');
    expect(GradeReportExport.gradeValue(student, exams[2], exams), '');
  });
  test('calculated grade matches entry screen average', () {
    final student = <String, dynamic>{'grades': {'1': 80, '2': 91}};
    expect(GradeReportExport.gradeValue(student, exams[2], exams), '86');
  });
}
