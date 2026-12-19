import 'dart:typed_data';

import 'package:excel_community/excel_community.dart' as xls;
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

import 'app_core.dart';
import 'emis_file_storage.dart';

/// Print-ready workbook styles. All use the same grade and exemption rules.
enum GradeReportDesign {
  classic('الرسمي الكلاسيكي', 0xFF174A83, 'FFEAF1FA', 'FFB0C4DD', 'FF17385A'),
  modern('الحديث الأنيق', 0xFF6D3AA0, 'FFF3EAF9', 'FFCDB4E2', 'FF482069'),
  colorful('الملخص الملون', 0xFF246B38, 'FFEAF5E9', 'FFB0D1B4', 'FF194F2A'),
  print('البسيط والطباعة', 0xFF333333, 'FFF2F2F2', 'FF777777', 'FF222222'),
  cards('البطاقات الملونة', 0xFF087E91, 'FFE6F6FA', 'FF9ACCD6', 'FF075766'),
  statistics('الإحصائي المتكامل', 0xFF956A13, 'FFFFF5D9', 'FFDAC58D', 'FF63470D');

  const GradeReportDesign(this.label, this.accent, this.tint, this.border, this.ink);
  final String label;
  final int accent;
  final String tint, border, ink;
  String get accentHex => accent.toRadixString(16).padLeft(8, '0').toUpperCase();
  bool get showsAverage => this == statistics;
  bool get monochrome => this == print;
  String get description {
    switch (this) {
      case classic: return 'ترويسة زرقاء رسمية وحدود واضحة';
      case modern: return 'بنفسجي هادئ وتنسيق أنيق';
      case colorful: return 'أخضر مع إبراز الإعفاءات';
      case print: return 'رمادي وأبيض لتقليل استهلاك الحبر';
      case cards: return 'تركوازي وكتل مميزة لكل طالب';
      case statistics: return 'ذهبي مع معدل السعي السنوي لكل طالب';
    }
  }
}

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

  /// Null for missing or invalid annual marks; never average only the available subjects.
  static double? annualAverage(GradeReportStudent student, Iterable<String> subjectIds) {
    final ids = subjectIds.toSet();
    if (ids.isEmpty) return null;
    num total = 0;
    for (final id in ids) {
      final n = _validAnnual(student.annualGrades[id]);
      if (n == null) return null;
      total += n;
    }
    return total / ids.length;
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
    GradeReportDesign design = GradeReportDesign.classic,
    String schoolName = '',
    String academicYear = '',
    Uint8List? ministryLogo,
  }) {
    if (classrooms.isEmpty || terms.isEmpty) {
      throw StateError('لا توجد بيانات لإنشاء كشف الدرجات.');
    }
    final book = xls.Excel.createExcel();
    final used = <String>{};
    final headers = [
      'اسم الطالب', 'المادة الدراسية', ...terms,
      if (design.showsAverage) 'معدل السعي السنوي',
    ];
    final decodedLogo = ministryLogo == null ? null : img.decodeImage(ministryLogo);
    if (ministryLogo != null && decodedLogo == null) {
      throw StateError('تعذر قراءة شعار وزارة التربية.');
    }
    final firstRoundColumns = [
      for (var t = 0; t < terms.length; t++)
        if (isFirstRound(terms[t])) t + 2,
    ];
    final title = xls.CellStyle(
      bold: true, fontSize: 16,
      backgroundColorHex: xls.ExcelColor.fromHexString(design.monochrome ? 'FFFFFFFF' : design.accentHex),
      fontColorHex: xls.ExcelColor.fromHexString(design.monochrome ? 'FF111111' : 'FFFFFFFF'),
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
    );
    final info = xls.CellStyle(
      bold: true, fontSize: 12,
      backgroundColorHex: xls.ExcelColor.fromHexString(design.tint),
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
    );
    final heading = xls.CellStyle(
      bold: true, fontSize: 10,
      backgroundColorHex: xls.ExcelColor.fromHexString(design.monochrome ? 'FFE5E5E5' : design.accentHex),
      fontColorHex: xls.ExcelColor.fromHexString(design.monochrome ? 'FF111111' : 'FFFFFFFF'),
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
    );
    xls.CellStyle bodyStyle(bool alternate, {bool name = false}) {
      final border = xls.Border(
        borderStyle: xls.BorderStyle.Thin,
        borderColorHex: xls.ExcelColor.fromHexString(design.border),
      );
      return xls.CellStyle(
        bold: name, fontSize: 10,
        fontColorHex: xls.ExcelColor.fromHexString(design.ink),
        backgroundColorHex: xls.ExcelColor.fromHexString(
          alternate || (name && design == GradeReportDesign.cards) ? design.tint : 'FFFFFFFF'),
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
    final exemptionStyle = xls.CellStyle(
      bold: true, fontSize: 11,
      fontColorHex: xls.ExcelColor.fromHexString(design.monochrome ? 'FF111111' : 'FF176534'),
      backgroundColorHex: xls.ExcelColor.fromHexString(design.monochrome ? 'FFE5E5E5' : 'FFDDF4E1'),
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
      leftBorder: xls.Border(borderStyle: xls.BorderStyle.Thin, borderColorHex: xls.ExcelColor.fromHexString(design.border)),
      rightBorder: xls.Border(borderStyle: xls.BorderStyle.Thin, borderColorHex: xls.ExcelColor.fromHexString(design.border)),
      topBorder: xls.Border(borderStyle: xls.BorderStyle.Thin, borderColorHex: xls.ExcelColor.fromHexString(design.border)),
      bottomBorder: xls.Border(borderStyle: xls.BorderStyle.Thin, borderColorHex: xls.ExcelColor.fromHexString(design.border)),
    );
    for (var index = 0; index < classrooms.length; index++) {
      final group = classrooms[index];
      final sheetName = _sheetName('${group.stage} - ${group.room}', used);
      if (index == 0 && sheetName != 'Sheet1') {
        book.rename('Sheet1', sheetName);
      }
      final sheet = book[sheetName];
      sheet.isRTL = true;
      sheet.pageSetup = xls.PageSetup(
        orientation: headers.length > 6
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
      // Logo uses the original bundled ministry PNG, not a generated emblem.
      // Keep its aspect ratio and reserve a dedicated header cell.
      final headerStart = decodedLogo == null ? 0 : 1;
      sheet.merge(at(0, headerStart), at(0, headers.length - 1));
      final institution = [
        'جمهورية العراق - وزارة التربية',
        if (schoolName.trim().isNotEmpty) schoolName.trim(),
        if (academicYear.trim().isNotEmpty) 'العام الدراسي: ${academicYear.trim()}',
      ].join('\n');
      put(0, headerStart, institution, info);
      sheet.setRowHeight(0, 64);
      if (decodedLogo != null && ministryLogo != null) {
        final ratio = decodedLogo.width / decodedLogo.height;
        final width = ratio >= 1 ? 76 : (76 * ratio).round().clamp(1, 76).toInt();
        final height = ratio <= 1 ? 76 : (76 / ratio).round().clamp(1, 76).toInt();
        sheet.addImage(xls.ExcelImage(
          imageBytes: ministryLogo,
          imageType: xls.ExcelImageType.png,
          anchor: xls.ImageAnchor.fromPixels(
            column: 0, row: 0, widthPixels: width, heightPixels: height,
          ),
        ));
      }
      sheet.merge(at(1, 0), at(1, headers.length - 1));
      put(1, 0, design.showsAverage ? 'كشف الدرجات مع المعدلات' : 'كشف درجات الطلاب', title);
      sheet.setRowHeight(1, design == GradeReportDesign.modern ? 36 : 30);
      sheet.merge(at(2, 0), at(2, headers.length - 1));
      put(2, 0, 'الصف: ${group.stage}    |    الشعبة: ${group.room}', info);
      sheet.setRowHeight(2, 27);
      sheet.merge(at(3, 0), at(3, headers.length - 1));
      put(3, 0, 'عدد الطلاب: ${group.students.length}', info);
      sheet.setRowHeight(3, 22);
      for (var c = 0; c < headers.length; c++) {
        put(4, c, headers[c], heading);
        sheet.setColumnWidth(c, c == 0 ? 34 : c == 1 ? 24 : 17);
      }
      sheet.setRowHeight(4, 36);
      sheet.frozenRows = 5;
      final students = group.students.values.toList()
        ..sort((a, b) {
          final byName = a.name.compareTo(b.name);
          return byName != 0 ? byName : a.id.compareTo(b.id);
        });
      final applyExemptions = exemptionsEnabled &&
          !isMinisterialStage(group.stage) && firstRoundColumns.isNotEmpty;
      var row = 5;
      for (var i = 0; i < students.length; i++) {
        final student = students[i];
        final firstRow = row;
        final style = i.isOdd ? alternate : normal;
        final nameStyle = i.isOdd ? nameAlternate : nameNormal;
        final general = applyExemptions &&
            generalExemption(student, group.annualSubjectIds);
        for (final subject in group.subjects.entries) {
          sheet.setRowHeight(row, design == GradeReportDesign.print ? 20 : design == GradeReportDesign.cards ? 27 : 24);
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
            put(row, t + 2, value, value == 'اعفاء' ? exemptionStyle : style, numeric: true);
          }
          if (design.showsAverage) put(row, headers.length - 1, '', nameStyle);
          row++;
        }
        if (row == firstRow) continue;
        if (row - firstRow > 1) {
          sheet.merge(at(firstRow, 0), at(row - 1, 0));
        }
        put(firstRow, 0, student.name, nameStyle);
        if (design.showsAverage) {
          final col = headers.length - 1;
          if (row - firstRow > 1) sheet.merge(at(firstRow, col), at(row - 1, col));
          final mean = annualAverage(student, group.annualSubjectIds);
          put(firstRow, col, mean?.toStringAsFixed(1) ?? '', nameStyle, numeric: true);
        }
        if (general) {
          for (final col in firstRoundColumns) {
            if (row - firstRow > 1) {
              sheet.merge(at(firstRow, col), at(row - 1, col));
            }
            put(firstRow, col, 'اعفاء عام', exemptionStyle);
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
    GradeReportDesign design = GradeReportDesign.classic,
    String schoolName = '',
    String academicYear = '',
  }) async {
    final logoData = await rootBundle.load('assets/archive/ministry_logo.png');
    final logo = logoData.buffer.asUint8List(logoData.offsetInBytes, logoData.lengthInBytes);
    final bytes = workbook(classrooms, terms, exemptionsEnabled: exemptionsEnabled,
      design: design, schoolName: schoolName, academicYear: academicYear, ministryLogo: logo);
    final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[^0-9]'), '');
    final path = await EmisFileStorage.saveBytes(
      dialogTitle: 'حفظ كشف الدرجات Excel',
      fileName: 'EMIS-grades-${design.name}-$stamp.xlsx',
      bytes: bytes,
    );
    return path != null;
  }
}
