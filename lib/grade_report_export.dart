import 'dart:typed_data';
import 'dart:convert';
import 'package:archive/archive.dart';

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
  String get frameAsset => 'assets/grade_designs/${name}_frame.png';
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

/// Rendered header and footer bands, cropped from the original transparent frame.
class _GradeArtwork {
  const _GradeArtwork(this.header, this.footer, this.headerHeight, this.footerHeight);
  final Uint8List header, footer;
  final int headerHeight, footerHeight;
}

/// Read-only grade export; no requests that change EMIS records.
class GradeReportExport {
  static const decorativeLogoAsset = 'assets/grade_designs/ministry_logo_decorative.png';

  static Future<Uint8List> _assetBytes(String path) async {
    final data = await rootBundle.load(path);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  // Crop artwork into two print-safe bands. The original full-size PNGs stay
  // unchanged. The middle of the header is cleared for the selected emblem,
  // including the eagle that was part of the original classic frame.
  static _GradeArtwork _prepareArtwork(
    Uint8List frameBytes,
    img.Image logo,
    GradeReportDesign design,
    int displayWidth,
  ) {
    final decoded = img.decodePng(frameBytes);
    if (decoded == null || decoded.width < 10 || decoded.height < 10) {
      throw StateError('تعذر قراءة الإطار الزخرفي لكشف الدرجات.');
    }
    final frame = decoded.convert(numChannels: 4);
    final topFraction = switch (design) {
      GradeReportDesign.classic => 0.43,
      GradeReportDesign.modern => 0.48,
      GradeReportDesign.colorful => 0.43,
      GradeReportDesign.print => 0.36,
      GradeReportDesign.cards => 0.43,
      GradeReportDesign.statistics => 0.45,
    };
    final bottomFraction = design.monochrome ? 0.16 : 0.27;
    final topHeight = (frame.height * topFraction).round().clamp(1, frame.height).toInt();
    final bottomHeight = (frame.height * bottomFraction).round().clamp(1, frame.height).toInt();
    final header = img.copyCrop(frame, x: 0, y: 0, width: frame.width, height: topHeight);
    final footer = img.copyCrop(frame, x: 0, y: frame.height - bottomHeight,
        width: frame.width, height: bottomHeight);

    // Feather the inner edges of the left/right artwork to preserve the
    // geometry without a second emblem or empty title plaque in the middle.
    final center = (header.width - 1) / 2;
    final clearRadius = header.width * 0.14;
    final feather = header.width * 0.08;
    final first = (center - clearRadius - feather).floor().clamp(0, header.width - 1).toInt();
    final last = (center + clearRadius + feather).ceil().clamp(0, header.width - 1).toInt();
    for (var x = first; x <= last; x++) {
      final alpha = (((x - center).abs() - clearRadius) / feather).clamp(0.0, 1.0);
      for (var y = 0; y < header.height; y++) {
        final pixel = header.getPixel(x, y);
        header.setPixelRgba(x, y, pixel.r, pixel.g, pixel.b, (pixel.a * alpha).round());
      }
    }

    // Preserve the chosen logo's aspect ratio and transparent background.
    final logoSize = (topHeight * 0.89).round().clamp(1, topHeight).toInt();
    final resizedLogo = logo.width >= logo.height
        ? img.copyResize(logo, width: logoSize, interpolation: img.Interpolation.linear)
        : img.copyResize(logo, height: logoSize, interpolation: img.Interpolation.linear);
    img.compositeImage(header, resizedLogo,
      dstX: (header.width - resizedLogo.width) ~/ 2,
      dstY: (header.height - resizedLogo.height) ~/ 2,
    );

    return _GradeArtwork(
      img.encodePng(header), img.encodePng(footer),
      (displayWidth * header.height / header.width).round().clamp(1, 500).toInt(),
      (displayWidth * footer.height / footer.width).round().clamp(1, 250).toInt(),
    );
  }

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
    Uint8List? frameArtwork,
  }) {
    if (classrooms.isEmpty || terms.isEmpty) {
      throw StateError('لا توجد بيانات لإنشاء كشف الدرجات.');
    }
    final book = xls.Excel.createExcel();
    final used = <String>{};
    final headers = [
      'اسم الطالب', 'المادة الدراسية', ...terms,
      if (design.showsAverage) 'معدل السعي لجميع المواد',
    ];
    final decodedLogo = ministryLogo == null ? null : img.decodeImage(ministryLogo);
    if (ministryLogo != null && decodedLogo == null) {
      throw StateError('تعذر قراءة شعار وزارة التربية.');
    }
    final firstRoundColumns = [
      for (var t = 0; t < terms.length; t++)
        if (isFirstRound(terms[t])) t + 2,
    ];
    final compact = design.monochrome;
    final widths = <double>[30, 20,
      for (var i = 0; i < terms.length; i++) terms.length > 5 ? 11 : 14,
      if (design.showsAverage) 13,
    ];
    // Excel column widths use character units; approximate their pixel width
    // at 96 DPI, allowing a small safety margin at the outer edge.
    final artworkWidth = (widths.fold<double>(0, (sum, width) => sum + width * 7 + 5) - 4)
        .floor().clamp(100, 3000).toInt();
    if (frameArtwork != null && decodedLogo == null) {
      throw StateError('الشعار الزخرفي مطلوب للتصميم المختار.');
    }
    final artwork = frameArtwork == null ? null :
        _prepareArtwork(frameArtwork, decodedLogo!, design, artworkWidth);
    final headerOffset = artwork == null ? 0 : 1;
    var logoColumn = 1;
    final half = widths.fold<double>(0, (a, b) => a + b) / 2;
    var offset = widths.first;
    for (var col = 1; col < widths.length - 1; col++) {
      logoColumn = col;
      if (offset + widths[col] >= half) break;
      offset += widths[col];
    }
    final paleTitle = compact || design == GradeReportDesign.classic ||
        design == GradeReportDesign.colorful || design.showsAverage;
    final headerBorder = xls.Border(borderStyle: xls.BorderStyle.Thin,
      borderColorHex: xls.ExcelColor.fromHexString(design.border));
    final title = xls.CellStyle(
      bold: true, fontSize: design == GradeReportDesign.modern ? 17 : 15,
      backgroundColorHex: xls.ExcelColor.fromHexString(compact ? 'FFFFFFFF' : paleTitle ? design.tint : design.accentHex),
      fontColorHex: xls.ExcelColor.fromHexString(paleTitle ? design.ink : 'FFFFFFFF'),
      topBorder: headerBorder, bottomBorder: headerBorder,
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
    );
    final info = xls.CellStyle(
      bold: true, fontSize: 11,
      fontColorHex: xls.ExcelColor.fromHexString(design.ink),
      backgroundColorHex: xls.ExcelColor.fromHexString('FFFFFFFF'),
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
    );
    final heading = xls.CellStyle(
      bold: true, fontSize: 10,
      leftBorder: headerBorder, rightBorder: headerBorder,
      topBorder: headerBorder, bottomBorder: headerBorder,
      backgroundColorHex: xls.ExcelColor.fromHexString(design.monochrome ? 'FFE5E5E5' : design.accentHex),
      fontColorHex: xls.ExcelColor.fromHexString(design.monochrome ? 'FF111111' : 'FFFFFFFF'),
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
    );
    final termHeading = xls.CellStyle(
      bold: true, fontSize: 9,
      backgroundColorHex: xls.ExcelColor.fromHexString(design.tint),
      fontColorHex: xls.ExcelColor.fromHexString(design.ink),
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
      leftBorder: headerBorder, rightBorder: headerBorder,
      topBorder: headerBorder, bottomBorder: headerBorder,
    );
    xls.CellStyle bodyStyle(bool alternate, {bool name = false, bool average = false}) {
      final border = xls.Border(
        borderStyle: xls.BorderStyle.Thin,
        borderColorHex: xls.ExcelColor.fromHexString(design.border),
      );
      return xls.CellStyle(
        bold: name || average, fontSize: compact ? 10 : 11,
        fontColorHex: xls.ExcelColor.fromHexString(design.ink),
        backgroundColorHex: xls.ExcelColor.fromHexString(
          average || (name && design == GradeReportDesign.cards) ||
            (!compact && alternate) ? design.tint : 'FFFFFFFF'),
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
    final averageStyle = bodyStyle(false, name: true, average: true);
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
      for (var c = 0; c < headers.length; c++) {
        sheet.setColumnWidth(c, widths[c]);
      }
      void span(int r, int first, int last, String value, xls.CellStyle style) {
        if (last > first) sheet.merge(at(r, first), at(r, last));
        put(r, first, value, style);
      }
      void insertBand(Uint8List bytes, int row, int height) {
        // Reserve the complete row for the floating image. No grade cells or
        // merged student names are underneath it.
        span(row, 0, headers.length - 1, '', info);
        sheet.setRowHeight(row, (height * 0.75 + 4).ceilToDouble());
        sheet.addImage(xls.ExcelImage(
          imageBytes: bytes, imageType: xls.ExcelImageType.png,
          anchor: xls.ImageAnchor.fromPixels(column: 0, row: row,
            widthPixels: artworkWidth, heightPixels: height,
            colOffsetPixels: 2, rowOffsetPixels: 2),
        ));
      }
      if (artwork != null) {
        insertBand(artwork.header, 0, artwork.headerHeight);
      }

      final schoolLines = [
        if (schoolName.trim().isNotEmpty) schoolName.trim(),
        if (academicYear.trim().isNotEmpty) 'العام الدراسي: ${academicYear.trim()}',
      ].join('\n');
      final institutionRow = headerOffset;
      span(institutionRow, 0, logoColumn - 1, 'جمهورية العراق\nوزارة التربية', info);
      if (artwork != null) {
        // The selected logo is already centred in the artwork band.
        span(institutionRow, logoColumn, headers.length - 1, schoolLines, info);
        sheet.setRowHeight(institutionRow, 44);
      } else {
        // Retain the existing undecorated workbook API for callers/tests.
        put(institutionRow, logoColumn, '', info);
        span(institutionRow, logoColumn + 1, headers.length - 1, schoolLines, info);
        sheet.setRowHeight(institutionRow, compact ? 46 : 58);
        if (decodedLogo != null && ministryLogo != null) {
          final ratio = decodedLogo.width / decodedLogo.height;
          final size = compact ? 48 : 60;
          final width = ratio >= 1 ? size : (size * ratio).round().clamp(1, size).toInt();
          final height = ratio <= 1 ? size : (size / ratio).round().clamp(1, size).toInt();
          sheet.addImage(xls.ExcelImage(
            imageBytes: ministryLogo, imageType: xls.ExcelImageType.png,
            anchor: xls.ImageAnchor.fromPixels(column: logoColumn, row: institutionRow,
              widthPixels: width, heightPixels: height),
          ));
        }
      }
      span(1 + headerOffset, 0, headers.length - 1,
          design.showsAverage ? 'كشف الدرجات مع المعدلات' : 'كشف درجات الطلاب', title);
      sheet.setRowHeight(1 + headerOffset, compact ? 24 : design == GradeReportDesign.modern ? 34 : 29);
      span(2 + headerOffset, 0, headers.length - 1,
        'الصف: ${group.stage}  |  الشعبة: ${group.room}  |  عدد الطلاب: ${group.students.length}', info);
      sheet.setRowHeight(2 + headerOffset, 25);
      final headerRow = 3 + headerOffset;
      final termRow = 4 + headerOffset;
      sheet.merge(at(headerRow, 0), at(termRow, 0));
      put(headerRow, 0, headers[0], heading);
      sheet.merge(at(headerRow, 1), at(termRow, 1));
      put(headerRow, 1, headers[1], heading);
      span(headerRow, 2, terms.length + 1, 'الفصل الدراسي', heading);
      for (var i = 0; i < terms.length; i++) {
        put(termRow, i + 2, terms[i], termHeading);
      }
      if (design.showsAverage) {
        final col = headers.length - 1;
        sheet.merge(at(headerRow, col), at(termRow, col));
        put(headerRow, col, headers[col], heading);
      }
      sheet.setRowHeight(headerRow, 20);
      sheet.setRowHeight(termRow, 32);
      sheet.frozenRows = 5 + headerOffset;
      final students = group.students.values.toList()
        ..sort((a, b) {
          final byName = a.name.compareTo(b.name);
          return byName != 0 ? byName : a.id.compareTo(b.id);
        });
      final applyExemptions = exemptionsEnabled &&
          !isMinisterialStage(group.stage) && firstRoundColumns.isNotEmpty;
      var row = 5 + headerOffset;
      for (var i = 0; i < students.length; i++) {
        final student = students[i];
        final firstRow = row;
        final style = i.isOdd ? alternate : normal;
        final nameStyle = i.isOdd ? nameAlternate : nameNormal;
        final general = applyExemptions &&
            generalExemption(student, group.annualSubjectIds);
        for (final subject in group.subjects.entries) {
          sheet.setRowHeight(row, compact ? 16 : design == GradeReportDesign.cards ? 21 : 18);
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
          if (design.showsAverage) put(row, headers.length - 1, '', averageStyle);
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
          put(firstRow, col, mean?.toStringAsFixed(1) ?? '', averageStyle, numeric: true);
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
      if (artwork != null) {
        // Distinguish the user-selected artistic emblem from an official seal.
        span(row, 0, headers.length - 1, 'كشف صادر من مساعد EMIS - تصميم غير رسمي', info);
        sheet.setRowHeight(row, 22);
        insertBand(artwork.footer, row + 1, artwork.footerHeight);
      }
    }
    final bytes = book.encode();
    if (bytes == null || bytes.isEmpty) throw StateError('Excel encoding failed');
    return _finalizeXlsx(bytes);
  }

  // The writer omits RTL in serialized sheetView; enforce the XLSX attribute.
  static List<int> _finalizeXlsx(List<int> bytes) {
    final input = ZipDecoder().decodeBytes(bytes);
    final output = Archive();
    for (final file in input.files) {
      if (!file.isFile) continue;
      final data = file.content;
      if (RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(file.name)) {
        final xml = utf8.decode(data).replaceAllMapped(RegExp(r'<sheetView\b[^>]*>'), (match) {
          var tag = match.group(0)!;
          tag = tag.replaceAll(RegExp(r'\s+(?:rightToLeft|showGridLines)="[^"]*"'), '');
          final position = tag.endsWith('/>') ? tag.length - 2 : tag.length - 1;
          return tag.substring(0, position) +
              ' rightToLeft="1" showGridLines="0"' + tag.substring(position);
        });
        final encoded = utf8.encode(xml);
        output.addFile(ArchiveFile(file.name, encoded.length, encoded));
      } else {
        output.addFile(ArchiveFile(file.name, data.length, data));
      }
    }
    return ZipEncoder().encodeBytes(output);
  }

  static Future<bool> save(
    List<GradeReportClassroom> classrooms,
    List<String> terms, {
    bool exemptionsEnabled = false,
    GradeReportDesign design = GradeReportDesign.classic,
    String schoolName = '',
    String academicYear = '',
  }) async {
    final assets = await Future.wait([
      _assetBytes(decorativeLogoAsset),
      _assetBytes(design.frameAsset),
    ]);
    final bytes = workbook(classrooms, terms, exemptionsEnabled: exemptionsEnabled,
      design: design, schoolName: schoolName, academicYear: academicYear,
      ministryLogo: assets[0], frameArtwork: assets[1]);
    final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[^0-9]'), '');
    final path = await EmisFileStorage.saveBytes(
      dialogTitle: 'حفظ كشف الدرجات Excel',
      fileName: 'EMIS-grades-${design.name}-$stamp.xlsx',
      bytes: bytes,
    );
    return path != null;
  }
}
