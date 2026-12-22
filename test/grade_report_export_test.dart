import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:archive/archive.dart';
import 'package:excel_community/excel_community.dart' as xls;
import 'package:flutter_test/flutter_test.dart';
import 'package:iraq_emis/grade_report_export.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
    final archive = ZipDecoder().decodeBytes(GradeReportExport.workbook(
      [first, second], ['الفصل الأول', 'الفصل الثاني'],
    ));
    for (final file in archive.files.where((f) => f.name.startsWith('xl/worksheets/sheet') && f.name.endsWith('.xml'))) {
      expect(utf8.decode(file.content), contains('rightToLeft="1"'));
    }
    expect(book.tables.keys.toSet(), {'الأول - أ', 'الأول - ب'});
    final sheet = book['الأول - أ'];
    dynamic value(int r, int c) => sheet.cell(
      xls.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r),
    ).value;
    expect(value(3, 0).toString(), 'اسم الطالب');
    expect(value(4, 2).toString(), 'الفصل الأول');
    expect(value(5, 0).toString(), 'أحمد');
    expect(value(6, 1).toString(), 'العربية');
    expect(value(5, 2), isA<xls.IntCellValue>());
    expect(value(5, 3).toString(), 'غ');
    expect(value(7, 0).toString(), 'أحمد');
    expect(value(8, 2), isA<xls.IntCellValue>());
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
    expect(value(book, stage, 5, 3).toString(), 'اعفاء عام');
    expect(value(book, stage, 6, 3), isNull);
    expect(value(book, stage, 5, 2), isA<xls.IntCellValue>());
    expect(value(book, stage, 5, 4), isA<xls.IntCellValue>());
    expect(value(book, stage, 7, 3).toString(), 'اعفاء');
    expect(value(book, stage, 8, 3).toString(), 'اعفاء');
    final disabled = xls.Excel.decodeBytes(
      GradeReportExport.workbook([g], [firstRound], exemptionsEnabled: false),
    );
    expect(value(disabled, stage, 5, 2), isA<xls.IntCellValue>());
    expect(value(disabled, stage, 8, 2), isA<xls.IntCellValue>());
    final defaultBook = xls.Excel.decodeBytes(
      GradeReportExport.workbook([g], [firstRound]),
    );
    expect(value(defaultBook, stage, 5, 2), isA<xls.IntCellValue>());
    expect(value(defaultBook, stage, 8, 2), isA<xls.IntCellValue>());
    for (final name in ['الثالث المتوسط', 'السادس الإعدادي']) {
      final excluded = xls.Excel.decodeBytes(
        GradeReportExport.workbook([group(name)], [firstRound], exemptionsEnabled: true),
      );
      expect(value(excluded, name, 5, 2), isA<xls.IntCellValue>());
      expect(value(excluded, name, 8, 2), isA<xls.IntCellValue>());
    }
  });

  test('all six designs preserve data and add average only for statistics', () {
    final group = GradeReportClassroom(
      stage: 'الرابع العلمي', room: 'أ', subjects: {'a': 'العربية', 'b': 'العلوم'},
      annualSubjectIds: {'a', 'b', 'c'},
    );
    final student = GradeReportStudent('1', 'أحمد');
    student.annualGrades.addAll({'a': '90', 'b': '85', 'c': '95'});
    student.gradesBySubject['a'] = {'امتحان الدور الأول': '70'};
    student.gradesBySubject['b'] = {'امتحان الدور الأول': '80'};
    group.students[student.id] = student;
    expect(GradeReportDesign.values.length, 6);
    expect(GradeReportExport.annualAverage(student, group.annualSubjectIds), 90);
    for (final design in GradeReportDesign.values) {
      final book = xls.Excel.decodeBytes(GradeReportExport.workbook(
        [group], ['امتحان الدور الأول'], design: design,
        exemptionsEnabled: true, schoolName: 'مدرسة الاختبار',
      ));
      final sheet = book['الرابع العلمي - أ'];
      dynamic cell(int row, int col) => sheet.cell(
        xls.CellIndex.indexByColumnRow(rowIndex: row, columnIndex: col),
      ).value;
      expect(cell(0, 0).toString(), contains('وزارة التربية'));
      expect(cell(0, 2).toString(), contains('مدرسة الاختبار'));
      expect(cell(5, 2).toString(), 'اعفاء عام');
      if (design.showsAverage) {
        expect(cell(3, 3).toString(), 'معدل السعي لجميع المواد');
        // OOXML numeric cells can decode as IntCellValue when the exact
        // value is integral. Verify both numeric storage and the actual mean.
        final average = cell(5, 3);
        expect(average, anyOf(isA<xls.IntCellValue>(), isA<xls.DoubleCellValue>()));
        expect(num.tryParse(average.toString()), 90);
      } else {
        expect(cell(3, 3), isNull);
      }
    }
    student.annualGrades.remove('c');
    expect(GradeReportExport.annualAverage(student, group.annualSubjectIds), isNull);
  });

  test('grade report body and numbers use larger bold fonts', () {
    final group = GradeReportClassroom(stage: 'الأول المتوسط', room: 'أ',
      subjects: {'1': 'اللغة العربية'});
    final student = GradeReportStudent('1', 'طالب حسن محمد');
    student.gradesBySubject['1'] = {'معدل النصف الأول': '85'};
    group.students[student.id] = student;
    for (final design in GradeReportDesign.values) {
      final bytes = GradeReportExport.workbook([group], ['معدل النصف الأول'], design: design);
      final sheet = xls.Excel.decodeBytes(bytes)['الأول المتوسط - أ'];
      expect(sheet.cell(xls.CellIndex.indexByString('A6')).cellStyle!.fontSize, 14, reason: design.name);
      for (final cell in [sheet.cell(xls.CellIndex.indexByString('A6')),
                           sheet.cell(xls.CellIndex.indexByString('C6'))]) {
        final style = cell.cellStyle!;
        expect(style.isBold, isTrue, reason: design.name);
        expect(style.fontSize, greaterThanOrEqualTo(12), reason: design.name);
      }
    }
  });

  test('A4 width geometry uses stored OOXML widths without double padding', () {
    expect(GradeReportExport.columnPixels(10), 70);
    expect(GradeReportExport.columnPixels(20), 140);
    expect(GradeReportExport.columnPixels(5.5), 39);
  });

  test('bundled frames and selected emblem are embedded in every decorated design', () async {
    Future<Uint8List> load(String path) async {
      final data = await rootBundle.load(path);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
    final logo = await load(GradeReportExport.decorativeLogoAsset);
    expect(img.decodePng(logo), isNotNull);
    final group = GradeReportClassroom(
      stage: 'الرابع العلمي', room: 'أ',
      subjects: {'a': 'العربية', 'b': 'العلوم'},
    );
    final student = GradeReportStudent('1', 'أحمد');
    student.annualGrades.addAll({'a': '90', 'b': '90'});
    student.gradesBySubject['a'] = {'امتحان الدور الأول': '78'};
    student.gradesBySubject['b'] = {'امتحان الدور الأول': '79'};
    group.students[student.id] = student;
    for (final design in GradeReportDesign.values) {
      final frame = await load(design.frameAsset);
      final bytes = GradeReportExport.workbook(
        [group], ['امتحان الدور الأول'], design: design,
        exemptionsEnabled: true, schoolName: 'مدرسة الاختبار',
        ministryLogo: logo, frameArtwork: frame, principalName: 'علي حسن محمد',
      );
      final zip = ZipDecoder().decodeBytes(bytes);
      final media = zip.files.where((f) => f.isFile && f.name.startsWith('xl/media/')).toList();
      expect(media.length, 3, reason: design.name);
      for (final file in media.where((f) => f.name.endsWith('.png'))) {
        expect(img.decodePng(file.content), isNotNull);
      }
      final drawing = zip.files.where((f) => f.name.startsWith('xl/drawings/drawing') && f.name.endsWith('.xml'));
      expect(drawing, isNotEmpty);
      final book = xls.Excel.decodeBytes(bytes);
      final sheet = book['الرابع العلمي - أ'];
      dynamic cell(int row, int col) => sheet.cell(
        xls.CellIndex.indexByColumnRow(rowIndex: row, columnIndex: col),
      ).value;
      expect(cell(1, 0).toString(), contains('وزارة التربية'));
      expect(sheet.rows[1].any((c) => c?.value.toString().contains('مدرسة الاختبار') == true), isTrue);
      expect(cell(4, 0).toString(), 'اسم الطالب');
      expect(cell(6, 0).toString(), 'أحمد');
      expect(cell(6, 2).toString(), 'اعفاء عام');
      expect(sheet.rows.any((r) => r.any((cell) => cell?.value.toString() == 'مدير المدرسة: علي حسن محمد')), isTrue);
    }
  });

  test('principal name uses EMIS school-information fields without inventing values', () {
    expect(GradeReportExport.principalFromSchoolInformation({
      'schoolPrincipalName': 'علي حسن محمد',
    }), 'علي حسن محمد');
    expect(GradeReportExport.principalFromSchoolInformation({
      'director': {'firstName': 'علي', 'fatherName': 'حسن', 'grandFatherName': 'محمد'},
    }), 'علي حسن محمد');
    expect(GradeReportExport.principalFromSchoolInformation({'principal': 99}), '');
    expect(GradeReportExport.principalFromSchoolInformation({'name': 'مدرسة الاختبار'}), '');
  });

  test('long decorated sheet has manual page breaks and repeats principal and header', () async {
    Future<Uint8List> load(String path) async {
      final data = await rootBundle.load(path);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
    final group = GradeReportClassroom(
      stage: 'الرابع العلمي', room: 'أ',
      subjects: {for (var i = 0; i < 12; i++) '$i': 'مادة $i'},
    );
    for (var i = 0; i < 12; i++) {
      final student = GradeReportStudent('$i', 'طالب $i');
      student.gradesBySubject['0'] = {'امتحان الدور الأول': '78'};
      group.students[student.id] = student;
    }
    final bytes = GradeReportExport.workbook([group], ['امتحان الدور الأول'],
      ministryLogo: await load(GradeReportExport.decorativeLogoAsset),
      frameArtwork: await load(GradeReportDesign.classic.frameAsset),
      principalName: 'علي حسن محمد');
    final zip = ZipDecoder().decodeBytes(bytes);
    final sheetXml = utf8.decode(zip.files.firstWhere(
        (f) => f.name == 'xl/worksheets/sheet1.xml').content);
    expect(sheetXml, contains('<rowBreaks'));
    expect(sheetXml, contains('scale="'));
    final book = xls.Excel.decodeBytes(bytes);
    final rows = book['الرابع العلمي - أ'].rows;
    final names = rows.where((row) => row.any(
      (cell) => cell?.value.toString() == 'مدير المدرسة: علي حسن محمد')).length;
    final headers = rows.where((row) => row.any(
      (cell) => cell?.value.toString() == 'اسم الطالب')).length;
    expect(names, greaterThan(1));
    expect(headers, names);
    expect(names, lessThan(group.students.length));
    expect(zip.files.where((f) => f.isFile && f.name.startsWith('xl/media/')).length, 3);
  });

  test('separated term uses one row per student and horizontal subjects', () {
    const term = 'امتحان الدور الأول';
    final group = GradeReportClassroom(stage: 'الرابع العلمي', room: 'أ',
      subjects: {'a': 'العربية', 'b': 'العلوم'});
    final s = GradeReportStudent('1', 'أحمد');
    s.annualGrades.addAll({'a': '90', 'b': '60'});
    s.gradesBySubject['a'] = {term: '70'};
    s.gradesBySubject['b'] = {term: '80'};
    group.students[s.id] = s;
    final bytes = GradeReportExport.workbook([group], [term],
        horizontalSubjects: true, exemptionsEnabled: true);
    final sheet = xls.Excel.decodeBytes(bytes)['الرابع العلمي - أ'];
    dynamic value(int r, int c) => sheet.cell(xls.CellIndex.indexByColumnRow(
        rowIndex: r, columnIndex: c)).value;
    expect(value(3, 1).toString(), term);
    expect(value(4, 1).toString(), 'العربية');
    expect(value(4, 2).toString(), 'العلوم');
    expect(value(5, 0).toString(), 'أحمد');
    expect(value(5, 1).toString(), 'اعفاء');
    expect(value(5, 2).toString(), '80');
    s.annualGrades['b'] = '80';
    final general = xls.Excel.decodeBytes(GradeReportExport.workbook([group],
        [term], horizontalSubjects: true, exemptionsEnabled: true));
    expect(general['الرابع العلمي - أ'].cell(xls.CellIndex.indexByColumnRow(
        rowIndex: 5, columnIndex: 1)).value.toString(), 'اعفاء عام');
  });

  test('three-part student and principal names preserve compound names', () {
    expect(GradeReportExport.studentName({
      'name': 'عبد الرحمن أحمد حسن محمود التميمي',
    }), 'عبد الرحمن أحمد حسن');
    expect(GradeReportExport.studentName({
      'firstName': 'علي الأكبر', 'fatherName': 'حسن',
      'grandFatherName': 'عباس', 'name': 'علي الأكبر حسن عباس محمد',
    }), 'علي الأكبر حسن عباس');
    expect(GradeReportExport.principalFromSchoolInformation({
      'principalName': 'علاء عمران موسى حمادي الخفاجي',
    }), 'علاء عمران موسى');
    expect(GradeReportExport.principalFromSchoolInformation({
      'director': {'firstName': 'نور الدين', 'fatherName': 'أحمد',
        'grandFatherName': 'محمود', 'lastName': 'التميمي'},
    }), 'نور الدين أحمد محمود');
  });

  test('separate term is A4 portrait with rotated bold subject headings', () {
    final group = GradeReportClassroom(stage: 'الرابع العلمي', room: 'أ',
      subjects: {for (var i = 0; i < 13; i++) '$i': 'المادة الدراسية $i'});
    final student = GradeReportStudent('1', 'عبد الرحمن أحمد حسن');
    group.students[student.id] = student;
    final bytes = GradeReportExport.workbook([group], ['معدل النصف الأول'],
        horizontalSubjects: true, principalName: 'علاء عمران موسى حمادي الخفاجي');
    final zip = ZipDecoder().decodeBytes(bytes);
    String xml(String name) => utf8.decode(zip.files.firstWhere((f) => f.name == name).content);
    expect(xml('xl/worksheets/sheet1.xml'), contains('orientation="portrait"'));
    expect(xml('xl/styles.xml'), contains('textRotation="90"'));
    final sheet = xls.Excel.decodeBytes(bytes)['الرابع العلمي - أ'];
    expect(sheet.cell(xls.CellIndex.indexByString('A6')).value.toString(), 'عبد الرحمن أحمد حسن');
    expect(sheet.rows.any((r) => r.any((c) => c?.value.toString() ==
        'مدير المدرسة: علاء عمران موسى')), isTrue);
  });

  test('decorated grade export does not add disclaimer text below the title', () async {
    Future<Uint8List> load(String path) async {
      final data = await rootBundle.load(path);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
    final logo = await load(GradeReportExport.decorativeLogoAsset);
    final group = GradeReportClassroom(stage: 'الرابع العلمي', room: 'أ',
        subjects: {'a': 'العربية'});
    group.students['1'] = GradeReportStudent('1', 'أحمد حسن علي');
    final bytes = GradeReportExport.workbook([group], ['معدل النصف الأول'],
        ministryLogo: logo,
        frameArtwork: await load(GradeReportDesign.classic.frameAsset),
        titleArtwork: logo, principalName: 'علي حسن محمد');
    final sheet = xls.Excel.decodeBytes(bytes)['الرابع العلمي - أ'];
    final text = sheet.rows.expand((row) => row)
        .map((cell) => cell?.value?.toString() ?? '').join(' ');
    expect(text, isNot(contains('غير معتمد')));
    expect(text, isNot(contains('غير رسمي')));
    expect(text, isNot(contains('مساعد EMIS')));
    expect(text, contains('مدير المدرسة: علي حسن محمد'));
  });

  test('vertical report packs several students when actual row heights fit', () async {
    Future<Uint8List> load(String path) async {
      final data = await rootBundle.load(path);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
    final group = GradeReportClassroom(stage: 'الأول المتوسط', room: 'أ',
      subjects: {for (var i = 0; i < 13; i++) '$i': 'مادة $i'});
    for (var i = 0; i < 40; i++) {
      group.students['$i'] = GradeReportStudent('$i', 'طالب حسن $i');
    }
    final bytes = GradeReportExport.workbook([group], ['معدل النصف الأول'],
      ministryLogo: await load(GradeReportExport.decorativeLogoAsset),
      frameArtwork: await load(GradeReportDesign.classic.frameAsset),
      principalName: 'علي حسن محمد');
    final book = xls.Excel.decodeBytes(bytes);
    final rows = book['الأول المتوسط - أ'].rows;
    final footerCount = rows.where((r) => r.any((c) =>
      c?.value.toString() == 'مدير المدرسة: علي حسن محمد')).length;
    expect(footerCount, greaterThan(1));
    expect(footerCount, lessThan(40));
    expect(rows.where((r) => r.any((c) =>
      c?.value.toString().startsWith('طالب حسن ') == true)).length, 40);
  });

  test('A4 bounds include all 13 subjects with no tall filler rows', () async {
    Future<Uint8List> load(String path) async {
      final data = await rootBundle.load(path);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
    final group = GradeReportClassroom(stage: 'الأول المتوسط', room: 'أ',
      subjects: {
        '1': 'التربية الإسلامية', '2': 'اللغة العربية', '3': 'اللغة الانكليزية',
        '4': 'الرياضيات', '5': 'الكيمياء', '6': 'الفيزياء', '7': 'الأحياء',
        '8': 'الاجتماعيات', '9': 'التربية الأخلاقية', '10': 'التربية الفنية',
        '11': 'التربية الرياضية', '12': 'اللغة الفرنسية', '13': 'الحاسوب',
      });
    for (var i = 0; i < 40; i++) {
      group.students['$i'] = GradeReportStudent('$i', 'طالب حسن $i');
    }
    final logo = await load(GradeReportExport.decorativeLogoAsset);
    final frame = await load(GradeReportDesign.modern.frameAsset);
    for (final horizontal in [true, false]) {
      final bytes = GradeReportExport.workbook([group], ['معدل النصف الاول'],
        horizontalSubjects: horizontal, ministryLogo: logo, frameArtwork: frame,
        titleArtwork: logo, principalName: 'علي حسن محمد', design: GradeReportDesign.modern);
      final zip = ZipDecoder().decodeBytes(bytes);
      String xml(String name) => utf8.decode(zip.files.firstWhere((f) => f.name == name).content);
      final sheet = xml('xl/worksheets/sheet1.xml');
      final book = xml('xl/workbook.xml');
      expect(sheet, contains('paperSize="9"'));
      expect(sheet, contains('orientation="portrait"'));
      expect(sheet, contains('scale="100"'));
      expect(sheet, contains('fitToPage="0"'));
      expect(sheet, contains('horizontalCentered="1"'));
      expect(sheet, isNot(contains('<colBreaks')));
      expect(book, contains('name="_xlnm.Print_Area" localSheetId="0"'));
      expect(book, contains(horizontal ? r'$A$1:$N$' : r'$A$1:$C$'));
      double width = 0;
      for (final c in RegExp(r'<col\b[^>]*>').allMatches(sheet)) {
        final tag = c.group(0)!;
        double attr(String n) => double.parse(RegExp('$n="([^"]+)"').firstMatch(tag)!.group(1)!);
        width += GradeReportExport.columnPixels(attr('width')) * 0.75 * (attr('max') - attr('min') + 1);
      }
      expect(width, lessThanOrEqualTo(595.28 - 2 * 0.14 * 72));
      expect(sheet, contains('left="0.14" right="0.14"'));
      expect(sheet, contains('top="0.22" bottom="0.22"'));
      expect(sheet, contains('header="0.1" footer="0.1"'));
      expect(width, greaterThan(400));
      final breaks = RegExp(r'<brk\b[^>]*\bid="(\d+)"').allMatches(sheet)
          .map((m) => int.parse(m.group(1)!)).toSet();
      final cells = xls.Excel.decodeBytes(bytes)['الأول المتوسط - أ'].rows;
      var height = 0.0;
      var rotatedHeaderCount = 0;
      for (final r in RegExp(r'<row\b[^>]*>').allMatches(sheet)) {
        final tag = r.group(0)!;
        final index = int.parse(RegExp(r'\br="(\d+)"').firstMatch(tag)!.group(1)!);
        final ht = double.tryParse(RegExp(r'\bht="([^"]+)"').firstMatch(tag)?.group(1) ?? '') ?? 15;
        // The bold 11pt rotated subject labels need a content-sized header.
        // Only a row actually containing all subject headings may exceed the
        // old filler-row threshold; every other row keeps the original bound.
        final isRotatedHeader = horizontal && index <= cells.length &&
            group.subjects.values.every((label) => cells[index - 1].any(
              (cell) => cell?.value.toString() == label));
        if (isRotatedHeader) {
          rotatedHeaderCount++;
          expect(ht, inInclusiveRange(60.0, 400.0),
              reason: 'Content-sized rotated subject header at row $index');
        } else {
          expect(ht, lessThan(180),
              reason: 'Unexpected tall non-heading row $index');
        }
        height += ht;
        if (breaks.contains(index)) {
          expect(height, lessThanOrEqualTo(841.89 - 2 * 0.22 * 72));
          height = 0;
        }
      }
      expect(height, lessThanOrEqualTo(841.89 - 2 * 0.22 * 72));
      if (horizontal) expect(rotatedHeaderCount, breaks.length + 1);
      final footerCount = cells.where((row) => row.any((c) =>
          c?.value.toString() == 'مدير المدرسة: علي حسن محمد')).length;
      expect(footerCount, breaks.length + 1);
      expect(footerCount, lessThan(40),
          reason: horizontal ? 'horizontal subjects' : 'vertical subjects');
      expect(cells.where((row) => row.any((c) =>
          c?.value.toString().startsWith('طالب حسن ') == true)).length, 40);
      // Confirm that packing never drops any of the 13 full subject labels.
      for (final subject in group.subjects.values) {
        final occurrences = cells.expand((row) => row)
            .where((cell) => cell?.value.toString() == subject).length;
        expect(occurrences, horizontal ? footerCount : 40,
            reason: subject);
      }
    }
  });

}
