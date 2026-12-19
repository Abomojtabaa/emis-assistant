import 'package:excel_community/excel_community.dart' as xls;

import 'app_core.dart';
import 'emis_file_storage.dart';

/// One student is keyed by the EMIS ID, never by the display name.
class GradeReportStudent {
  GradeReportStudent(this.id, this.name);

  final String id;
  final String name;
  final Map<String, Map<String, String>> gradesBySubject = {};
  // Includes annual grades for subjects not selected for display.
  final Map<String, String> annualGrades = {};
}

/// One workbook sheet for each unique (stage ID, classroom ID) pair.
class GradeReportClassroom {
  GradeReportClassroom({
    required this.stage,
    required this.room,
    required this.subjects,
    Set<String>? annualSubjectIds,
  }) : annualSubjectIds = annualSubjectIds ?? subjects.keys.toSet();

  final String stage;
  final String room;
  final Map<String, String> subjects;
  final Set<String> annualSubjectIds;
  final Map<String, GradeReportStudent> students = {};
}

/// Read-only grade export; no requests that change EMIS records.
class GradeReportExport {
  static String _normalizeLabel(String value) => AppCore.normalizeDigitsOnly(value)
      .toLowerCase()
      .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '')
      .replaceAll(RegExp('[أإآٱ]'), 'ا')
      .replaceAll('ى', 'ي')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static bool isAnnualTerm(String label) {
    final value = _normalizeLabel(label).replaceAll(' ', '');
    return value == 'معدلالسعيالسنوي' ||
        value == 'السعيالسنوي' ||
        value == 'درجةالسعيالسنوي' ||
        value == 'annualcourseworkaverage';
  }

  static bool isFirstRound(String label) {
    final value = _normalizeLabel(label).replaceAll(' ', '');
    return value == 'امتحانالدورالاول' ||
        value == 'الدورالاول' ||
        value == 'firstroundexam';
  }

  static bool isMinisterialStage(String label) {
    final value = _normalizeLabel(label);
    final parts = value.split(RegExp(r'[^a-z0-9\u0621-\u064A]+'));
    return parts.any((part) => const {
      'الثالث', 'ثالث', 'الثالثة', 'ثالثة',
      'السادس', 'سادس', 'السادسة', 'سادسة',
      '3', '6', 'third', 'sixth', '3rd', '6th',
    }.contains(part)) ||
        RegExp(r'\b(?:grade|stage)\s*[36]\b').hasMatch(value);
  }

  static num? _validAnnual(String? value) {
    final n = value == null ? null : _number(value);
    return n != null && n.isFinite && n >= 0 && n <= 100 ? n : null;
  }

  static bool generalExemption(
    GradeReportStudent student,
    Iterable<String> requiredSubjects,
  ) {
    final ids = requiredSubjects.toSet();
    if (ids.isEmpty) return false;
    num total = 0;
    for (final id in ids) {
      final n = _validAnnual(student.annualGrades[id]);
      if (n == null || n < 75) return false;
      total += n;
    }
    // Use the actual mean, without rounding it up to the threshold.
    return total >= 85 * ids.length;
  }

  static bool individualExemption(GradeReportStudent student, String subjectId) {
    final n = _validAnnual(student.annualGrades[subjectId]);
    return n != null && n >= 90;
  }


  static String studentName(Map<String, dynamic> student) {
    for (final key in ['name', 'studentName', 'fullName', 'displayName']) {
      final value = student[key]?.toString().trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    return [student['firstName'], student['fatherName'], student['grandFatherName'],
      student['fathersGrandFatherName']].whereType<String>()
        .map((s) => s.trim()).where((s) => s.isNotEmpty).join(' ');
  }

  static Set<String> _examIds(Map<dynamic, dynamic> exam) => {
    for (final key in ['id', 'examId', 'exam_id', 'value'])
      if (exam[key] != null && exam[key].toString().trim().isNotEmpty)
        exam[key].toString().trim(),
  };

  static Map<dynamic, dynamic>? _findGrade(
      Map<String, dynamic> student, Set<String> ids) {
    final grades = student['grades'] ?? student['examScores'] ??
        student['examGrades'] ?? student['scores'] ?? student['marks'];
    if (grades is List) {
      for (final grade in grades) {
        if (grade is! Map) continue;
        final id = grade['examId'] ?? grade['exam_id'] ?? grade['examID'] ??
            grade['exam'] ?? grade['markId'] ?? grade['id'];
        if (id != null && ids.contains(id.toString().trim())) return grade;
      }
    } else if (grades is Map) {
      for (final entry in grades.entries) {
        if (ids.contains(entry.key.toString().trim())) {
          return entry.value is Map
              ? Map<dynamic, dynamic>.from(entry.value as Map)
              : {'grade': entry.value};
        }
      }
    }
    return null;
  }

  static num? _number(String s) => num.tryParse(AppCore.normalizeDigitsOnly(s)
      .replaceAll(' ', '').replaceAll('،', '.').replaceAll(',', '.')
      .replaceAll('٫', '.'));

  static String gradeValue(Map<String, dynamic> student,
      Map<String, dynamic> exam, List<Map<String, dynamic>> exams,
      [Set<String>? visited]) {
    final ids = _examIds(exam);
    if (ids.isEmpty) return '';
    final seen = visited ?? <String>{};
    if (ids.any(seen.contains)) return '';
    final next = {...seen, ...ids};
    final grade = _findGrade(student, ids);
    final raw = grade?['grade'] ?? grade?['score'] ?? grade?['mark'] ??
        grade?['markScore'] ?? grade?['scoreValue'] ?? grade?['value'];
    if (raw != null && raw.toString().trim().isNotEmpty) {
      return raw.toString().trim();
    }
    final type = exam['type'];
    if (type is! Map || type['dependsOn'] is! List) return '';
    final dependencies = type['dependsOn'] as List;
    if (dependencies.isEmpty) return '';
    final numbers = <num>[];
    for (final dependency in dependencies) {
      for (final candidate in exams) {
        if (_examIds(candidate).contains(dependency.toString().trim())) {
          final n = _number(gradeValue(student, candidate, exams, next));
          if (n != null && n.isFinite) numbers.add(n);
          break;
        }
      }
    }
    final operation = type['operation']?.toString().trim().toUpperCase();
    if (operation == 'AVERAGE' && numbers.length == dependencies.length) {
      return (numbers.fold<num>(0, (a, b) => a + b) / numbers.length).round().toString();
    }
    if (operation == 'MAX' && numbers.isNotEmpty) {
      return numbers.reduce((a, b) => a > b ? a : b).toString();
    }
    return '';
  }

  static String _sheetName(String title, Set<String> used) {
    var base = title.replaceAll(RegExp(r'[\x00-\x1F:\\/?*\[\]]'), ' ')
        .replaceAll(RegExp(r"^'+|'+$"), '').trim();
    if (base.isEmpty) base = 'الشعبة';
    String shorten(String value, int limit) =>
        value.length > limit ? value.substring(0, limit) : value;
    var candidate = shorten(base, 31);
    var i = 2;
    while (!used.add(candidate.toLowerCase())) {
      final suffix = ' ($i)';
      candidate = '${shorten(base, 31 - suffix.length)}$suffix';
      i++;
    }
    return candidate;
  }

  static List<int> workbook(
    List<GradeReportClassroom> classrooms,
    List<String> terms, {
    bool exemptionsEnabled = false,
  }) {
    if (classrooms.isEmpty || terms.isEmpty) {
      throw StateError('لا توجد بيانات لإنشاء كشف الدرجات.');
    }
    final book = xls.Excel.createExcel();
    final used = <String>{};
    final headers = ['اسم الطالب', 'المادة الدراسية', ...terms];
    final firstRoundColumns = [
      for (var t = 0; t < terms.length; t++)
        if (isFirstRound(terms[t])) t + 2,
    ];
    final title = xls.CellStyle(
      bold: true, fontSize: 16,
      backgroundColorHex: xls.ExcelColor.fromHexString('FF312E81'),
      fontColorHex: xls.ExcelColor.fromHexString('FFFFFFFF'),
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
    );
    final info = xls.CellStyle(
      bold: true, fontSize: 12,
      backgroundColorHex: xls.ExcelColor.fromHexString('FFEEF2FF'),
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
    );
    final heading = xls.CellStyle(
      bold: true, fontSize: 10,
      backgroundColorHex: xls.ExcelColor.fromHexString('FF4F46E5'),
      fontColorHex: xls.ExcelColor.fromHexString('FFFFFFFF'),
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
    );
    xls.CellStyle bodyStyle(bool alternate, {bool name = false}) {
      final border = xls.Border(
        borderStyle: xls.BorderStyle.Thin,
        borderColorHex: xls.ExcelColor.fromHexString('FFCBD5E1'),
      );
      return xls.CellStyle(
        bold: name, fontSize: 10,
        fontColorHex: xls.ExcelColor.fromHexString('FF1E293B'),
        backgroundColorHex: xls.ExcelColor.fromHexString(
          alternate ? 'FFF1F5F9' : 'FFFFFFFF'),
        horizontalAlign: xls.HorizontalAlign.Center,
        verticalAlign: xls.VerticalAlign.Center,
        textWrapping: xls.TextWrapping.WrapText,
        leftBorder: border, rightBorder: border,
        topBorder: border, bottomBorder: border,
      );
    }
    final normal = bodyStyle(false), alternate = bodyStyle(true);
    final nameNormal = bodyStyle(false, name: true);
    final nameAlternate = bodyStyle(true, name: true);
    for (var index = 0; index < classrooms.length; index++) {
      final group = classrooms[index];
      final sheetName = _sheetName('${group.stage} - ${group.room}', used);
      if (index == 0 && sheetName != 'Sheet1') {
        book.rename('Sheet1', sheetName);
      }
      final sheet = book[sheetName];
      sheet.isRTL = true;
      sheet.pageSetup = xls.PageSetup(
        orientation: terms.length > 4
            ? xls.PageOrientation.landscape
            : xls.PageOrientation.portrait,
        paperSize: xls.PaperSize.a4,
        fitToPage: true, fitToWidth: 1, fitToHeight: 0,
      );
      sheet.pageMargins = xls.PageMargins(
        left: 0.25, right: 0.25, top: 0.45, bottom: 0.45,
        header: 0.2, footer: 0.2,
      );
      xls.CellIndex at(int row, int col) =>
          xls.CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row);
      void put(int row, int col, String value, xls.CellStyle style,
          {bool numeric = false}) {
        final cell = sheet.cell(at(row, col));
        final number = numeric ? _number(value) : null;
        if (number != null && number.isFinite) {
          cell.value = number is int
              ? xls.IntCellValue(number)
              : xls.DoubleCellValue(number.toDouble());
        } else if (value.isNotEmpty) {
          cell.value = xls.TextCellValue(value);
        }
        cell.cellStyle = style;
      }
      sheet.merge(at(0, 0), at(0, headers.length - 1));
      put(0, 0, 'كشف درجات الطلاب', title);
      sheet.setRowHeight(0, 32);
      sheet.merge(at(1, 0), at(1, headers.length - 1));
      put(1, 0, 'الصف: ${group.stage}    |    الشعبة: ${group.room}', info);
      sheet.setRowHeight(1, 27);
      sheet.merge(at(2, 0), at(2, headers.length - 1));
      put(2, 0, 'عدد الطلاب: ${group.students.length}', info);
      sheet.setRowHeight(2, 22);
      for (var c = 0; c < headers.length; c++) {
        put(3, c, headers[c], heading);
        sheet.setColumnWidth(c, c == 0 ? 34 : c == 1 ? 24 : 17);
      }
      sheet.setRowHeight(3, 36);
      sheet.frozenRows = 4;
      final students = group.students.values.toList()
        ..sort((a, b) {
          final byName = a.name.compareTo(b.name);
          return byName != 0 ? byName : a.id.compareTo(b.id);
        });
      final applyExemptions = exemptionsEnabled &&
          !isMinisterialStage(group.stage) && firstRoundColumns.isNotEmpty;
      var row = 4;
      for (var i = 0; i < students.length; i++) {
        final student = students[i];
        final firstRow = row;
        final style = i.isOdd ? alternate : normal;
        final nameStyle = i.isOdd ? nameAlternate : nameNormal;
        final general = applyExemptions &&
            generalExemption(student, group.annualSubjectIds);
        for (final subject in group.subjects.entries) {
          sheet.setRowHeight(row, 24);
          put(row, 0, '', nameStyle);
          put(row, 1, subject.value, style);
          final values = student.gradesBySubject[subject.key];
          for (var t = 0; t < terms.length; t++) {
            final exemptionColumn = applyExemptions && isFirstRound(terms[t]);
            final value = exemptionColumn && general
                ? ''
                : exemptionColumn && individualExemption(student, subject.key)
                    ? 'اعفاء'
                    : values?[terms[t]] ?? '';
            put(row, t + 2, value, style, numeric: true);
          }
          row++;
        }
        if (row == firstRow) continue;
        if (row - firstRow > 1) {
          sheet.merge(at(firstRow, 0), at(row - 1, 0));
        }
        put(firstRow, 0, student.name, nameStyle);
        if (general) {
          for (final col in firstRoundColumns) {
            if (row - firstRow > 1) {
              sheet.merge(at(firstRow, col), at(row - 1, col));
            }
            put(firstRow, col, 'اعفاء عام', nameStyle);
          }
        }
      }
    }
    final bytes = book.encode();
    if (bytes == null || bytes.isEmpty) throw StateError('Excel encoding failed');
    return bytes;
  }

  static Future<bool> save(
    List<GradeReportClassroom> classrooms,
    List<String> terms, {
    bool exemptionsEnabled = false,
  }) async {
    final bytes = workbook(classrooms, terms, exemptionsEnabled: exemptionsEnabled);
    final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[^0-9]'), '');
    final path = await EmisFileStorage.saveBytes(
      dialogTitle: 'حفظ كشف الدرجات Excel',
      fileName: 'EMIS-grades-$stamp.xlsx',
      bytes: bytes,
    );
    return path != null;
  }
}
