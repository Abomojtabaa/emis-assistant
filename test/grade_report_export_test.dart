import 'package:excel_community/excel_community.dart' as xls;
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
  test('workbook groups students by ID and repeats selected subjects', () {
    final first = GradeReportClassroom(
      stage: 'الأول', room: 'أ', subjects: {'1': 'الرياضيات', '2': 'العربية'},
    );
    final a = GradeReportStudent('11', 'أحمد');
    final b = GradeReportStudent('12', 'أحمد');
    a.gradesBySubject['1'] = {'الفصل الأول': '95', 'الفصل الثاني': 'غ'};
    b.gradesBySubject['2'] = {'الفصل الأول': '0'};
    first.students['11'] = a;
    first.students['12'] = b;
    final second = GradeReportClassroom(
      stage: 'الأول', room: 'ب', subjects: {'1': 'الرياضيات'},
    );
    second.students['13'] = GradeReportStudent('13', 'علي');
    final book = xls.Excel.decodeBytes(GradeReportExport.workbook(
      [first, second], ['الفصل الأول', 'الفصل الثاني'],
    ));
    expect(book.tables.keys.toSet(), {'الأول - أ', 'الأول - ب'});
    final sheet = book['الأول - أ'];
    dynamic value(int r, int c) => sheet.cell(
      xls.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r),
    ).value;
    expect(value(3, 0).toString(), 'اسم الطالب');
    expect(value(3, 2).toString(), 'الفصل الأول');
    expect(value(4, 0).toString(), 'أحمد');
    expect(value(5, 1).toString(), 'العربية');
    expect(value(4, 2), isA<xls.IntCellValue>());
    expect(value(4, 3).toString(), 'غ');
    expect(value(6, 0).toString(), 'أحمد');
    expect(value(7, 2), isA<xls.IntCellValue>());
  });
}
