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
  test('exemption thresholds use every subject and exact mean', () {
    final s = GradeReportStudent('1', 'طالب');
    s.annualGrades.addAll({'a': '75', 'b': '95'});
    expect(GradeReportExport.generalExemption(s, ['a', 'b']), isTrue);
    expect(GradeReportExport.generalExemption(s, ['a', 'b', 'c']), isFalse);
    s.annualGrades['a'] = '74';
    expect(GradeReportExport.generalExemption(s, ['a', 'b']), isFalse);
    s.annualGrades['a'] = '75';
    s.annualGrades['b'] = '94.9';
    expect(GradeReportExport.generalExemption(s, ['a', 'b']), isFalse);
    expect(GradeReportExport.individualExemption(s, 'b'), isTrue);
    s.annualGrades['b'] = '90';
    expect(GradeReportExport.individualExemption(s, 'b'), isTrue);
    s.annualGrades['b'] = '89.9';
    expect(GradeReportExport.individualExemption(s, 'b'), isFalse);
    s.annualGrades['b'] = 'غ';
    expect(GradeReportExport.generalExemption(s, ['a', 'b']), isFalse);
  });

  test('recognizes ministry stages and annual and first round labels', () {
    expect(GradeReportExport.isMinisterialStage('الصف الثالث المتوسط'), isTrue);
    expect(GradeReportExport.isMinisterialStage('السادس الإعدادي'), isTrue);
    expect(GradeReportExport.isMinisterialStage('الصف ٣'), isTrue);
    expect(GradeReportExport.isMinisterialStage('الرابع العلمي'), isFalse);
    expect(GradeReportExport.isAnnualTerm('معدل السعي السنوي'), isTrue);
    expect(GradeReportExport.isFirstRound('امتحان الدور الأول'), isTrue);
    expect(GradeReportExport.isFirstRound('امتحان الدور الثاني'), isFalse);
  });

  test('workbook only replaces first round when enabled and respects ministry', () {
    const annual = 'معدل السعي السنوي';
    const firstRound = 'امتحان الدور الأول';
    const secondRound = 'امتحان الدور الثاني';
    GradeReportClassroom group(String stage) {
      final g = GradeReportClassroom(
        stage: stage, room: 'أ', subjects: {'a': 'العربية', 'b': 'العلوم'},
        annualSubjectIds: {'a', 'b', 'c'},
      );
      final general = GradeReportStudent('1', 'أحمد');
      general.annualGrades.addAll({'a': '75', 'b': '95', 'c': '85'});
      final individual = GradeReportStudent('2', 'باسم');
      individual.annualGrades.addAll({'a': '90', 'b': '91', 'c': '60'});
      for (final s in [general, individual]) {
        for (final id in ['a', 'b']) {
          s.gradesBySubject[id] = {
            annual: s.annualGrades[id]!, firstRound: '70', secondRound: '80',
          };
        }
        g.students[s.id] = s;
      }
      return g;
    }

    dynamic value(xls.Excel book, String stage, int r, int c) =>
        book['$stage - أ'].cell(xls.CellIndex.indexByColumnRow(
          columnIndex: c, rowIndex: r,
        )).value;

    const stage = 'الرابع العلمي';
    final g = group(stage);
    final book = xls.Excel.decodeBytes(
      GradeReportExport.workbook([g], [annual, firstRound, secondRound], exemptionsEnabled: true),
    );
    expect(value(book, stage, 4, 3).toString(), 'اعفاء عام');
    expect(value(book, stage, 5, 3), isNull);
    expect(value(book, stage, 4, 2), isA<xls.IntCellValue>());
    expect(value(book, stage, 4, 4), isA<xls.IntCellValue>());
    expect(value(book, stage, 6, 3).toString(), 'اعفاء');
    expect(value(book, stage, 7, 3).toString(), 'اعفاء');
    final disabled = xls.Excel.decodeBytes(
      GradeReportExport.workbook([g], [firstRound], exemptionsEnabled: false),
    );
    expect(value(disabled, stage, 4, 2), isA<xls.IntCellValue>());
    expect(value(disabled, stage, 7, 2), isA<xls.IntCellValue>());
    final defaultBook = xls.Excel.decodeBytes(
      GradeReportExport.workbook([g], [firstRound]),
    );
    expect(value(defaultBook, stage, 4, 2), isA<xls.IntCellValue>());
    expect(value(defaultBook, stage, 7, 2), isA<xls.IntCellValue>());
    for (final name in ['الثالث المتوسط', 'السادس الإعدادي']) {
      final excluded = xls.Excel.decodeBytes(
        GradeReportExport.workbook([group(name)], [firstRound], exemptionsEnabled: true),
      );
      expect(value(excluded, name, 4, 2), isA<xls.IntCellValue>());
      expect(value(excluded, name, 7, 2), isA<xls.IntCellValue>());
    }
  });

}
