import 'emis_performance_engine.dart';
import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/painting.dart';
import 'dart:convert';
import 'package:archive/archive.dart';

import 'package:excel_community/excel_community.dart' as xls;
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

import 'app_core.dart';
import 'emis_file_storage.dart';
import 'excel_a4_layout.dart';
import 'student_name_formatter.dart';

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


  /// Parse the same school-information fields used by official letters.
  static String principalFromSchoolInformation(Map<dynamic, dynamic> school) {
    String first(Map<dynamic, dynamic> map, List<String> keys) {
      for (final key in keys) {
        final raw = map[key];
        if (raw is! String) continue;
        final value = raw.trim();
        if (value.isNotEmpty && value.toLowerCase() != 'null' &&
            value != '-' && !RegExp(r'^\d+$').hasMatch(value)) return value;
      }
      return '';
    }
    final full = first(school, [
      'principalName', 'schoolPrincipalName', 'schoolDirectorName',
      'directorName', 'managerName', 'schoolManagerName', 'headmasterName',
      'responsibleName', 'directorFullName', 'principalFullName',
      'schoolManagerFullName', 'schoolHeadName',
    ]);
    final nested = school['principal'] ?? school['manager'] ??
        school['director'] ?? school['schoolManager'];
    final person = nested is Map ? nested : <String, dynamic>{};
    final name = first(person, ['fullName', 'name', 'employeeName', 'displayName']);
    final fallback = full.isNotEmpty ? full : name.isNotEmpty ? name :
        first(school, ['principal', 'manager', 'director', 'schoolManager']);
    String pick(List<String> outer, List<String> inner) {
      final value = first(school, outer);
      return value.isNotEmpty ? value : first(person, inner);
    }
    final parts = [
      pick(['principalFirstName','schoolPrincipalFirstName','directorFirstName','managerFirstName'],
          ['firstName','givenName']),
      pick(['principalFatherName','schoolPrincipalFatherName','directorFatherName','managerFatherName'],
          ['fatherName','fatherFirstName']),
      pick(['principalGrandfatherName','principalGrandFatherName','schoolPrincipalGrandfatherName',
          'directorGrandfatherName','managerGrandfatherName'],
          ['grandfatherName','grandFatherName','grandFatherFirstName']),
      pick(['principalLastName','directorLastName','managerLastName'], ['lastName','surname']),
    ];
    return composeThreePartStudentName(
      givenName: parts[0], fatherName: parts[1], grandfatherName: parts[2],
      fullName: fallback, additionalNames: [parts[3]],
    );
  }

  // Render Arabic with Flutter's shaping engine, not a Latin bitmap font.
  static Future<Uint8List> _renderTitle(GradeReportDesign design) async {
    const width = 960, height = 112;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final painter = TextPainter(
      text: TextSpan(
        text: design.showsAverage ? 'كشف الدرجات مع المعدلات' : 'كشف درجات الطلاب',
        style: TextStyle(fontFamily: 'Cairo', fontSize: 64, fontWeight: ui.FontWeight.bold,
          color: const ui.Color(0xFFFFFFFF)),
      ),
      textDirection: ui.TextDirection.rtl, textAlign: ui.TextAlign.center,
      maxLines: 1,
    )..layout(maxWidth: width.toDouble());
    painter.paint(canvas, ui.Offset((width - painter.width) / 2,
      (height - painter.height) / 2));
    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    painter.dispose();
    image.dispose();
    picture.dispose();
    if (data == null) throw StateError('تعذر رسم عنوان كشف الدرجات.');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  // Remove transparent padding, not artwork. This also makes the logo and
  // title use their allotted area instead of scaling a large empty canvas.
  static img.Image _trimAlpha(img.Image source, {bool horizontalOnly = false}) {
    final rgba = source.convert(numChannels: 4);
    var left = rgba.width, right = -1, top = rgba.height, bottom = -1;
    for (var y = 0; y < rgba.height; y++) {
      for (var x = 0; x < rgba.width; x++) {
        if (rgba.getPixel(x, y).a <= 24) continue;
        if (x < left) left = x;
        if (x > right) right = x;
        if (y < top) top = y;
        if (y > bottom) bottom = y;
      }
    }
    if (right < left || bottom < top) return rgba;
    if (horizontalOnly) { top = 0; bottom = rgba.height - 1; }
    return img.copyCrop(rgba, x: left, y: top,
      width: right - left + 1, height: bottom - top + 1);
  }

  static img.Image _fitImage(img.Image source, int maxWidth, int maxHeight) {
    final factor = math.min(maxWidth / source.width, maxHeight / source.height);
    return img.copyResize(source,
      width: math.max(1, (source.width * factor).round()),
      height: math.max(1, (source.height * factor).round()),
      interpolation: img.Interpolation.linear);
  }

  // Keep the original geometric ribbons intact. Replace only the central
  // emblem area on the two frames that already contain an academic symbol.
  static _GradeArtwork _prepareArtwork(
    Uint8List frameBytes,
    GradeReportDesign design,
    int displayWidth,
    Uint8List? titleArtwork,
  ) {
    final decoded = img.decodePng(frameBytes);
    if (decoded == null || decoded.width < 10 || decoded.height < 10) {
      throw StateError('تعذر قراءة الإطار الزخرفي لكشف الدرجات.');
    }
    final frame = decoded.convert(numChannels: 4);
    final topFraction = switch (design) {
      GradeReportDesign.classic => 0.43,
      GradeReportDesign.modern => 0.44,
      GradeReportDesign.colorful => 0.43,
      GradeReportDesign.print => 0.36,
      GradeReportDesign.cards => 0.43,
      GradeReportDesign.statistics => 0.45,
    };
    final bottomFraction = design.monochrome ? 0.16 : 0.27;
    final topHeight = (frame.height * topFraction).round();
    final bottomHeight = (frame.height * bottomFraction).round();
    final crop = img.copyCrop(frame, x: 0, y: 0, width: frame.width, height: topHeight);
    final footer = img.copyCrop(frame, x: 0, y: frame.height - bottomHeight,
        width: frame.width, height: bottomHeight);
    // Remove the source emblem above the title; the selected emblem is
    // now a separate drawing in the institution row.
    final titleCenter = switch (design) {
      GradeReportDesign.classic => 0.31,
      GradeReportDesign.modern => 0.155,
      GradeReportDesign.colorful => 0.30,
      GradeReportDesign.print => 0.175,
      GradeReportDesign.cards => 0.25,
      GradeReportDesign.statistics => 0.225,
    };
    if (design == GradeReportDesign.classic || design == GradeReportDesign.colorful) {
      final radius = (frame.height * 0.23).round();
      final symbolBottom = math.min(crop.height,
          (frame.height * (titleCenter - 0.065)).round());
      for (var y = 0; y < symbolBottom; y++) {
        for (var x = math.max(0, crop.width ~/ 2 - radius);
            x < math.min(crop.width, crop.width ~/ 2 + radius); x++) {
          crop.setPixelRgba(x, y, 0, 0, 0, 0);
        }
      }
    }
    const canvasWidth = 1800;
    final headerHeight = design.monochrome ? 164 : 190;
    final footerHeight = design.monochrome ? 64 : 84;
    final header = img.copyResize(_trimAlpha(crop, horizontalOnly: true),
      width: canvasWidth, height: headerHeight, interpolation: img.Interpolation.linear);
    final bottom = img.copyResize(_trimAlpha(footer),
      width: canvasWidth, height: footerHeight, interpolation: img.Interpolation.linear);
    final cy = (titleCenter / topFraction * headerHeight).round()
        .clamp(35, headerHeight - 35).toInt();
    if (titleArtwork != null) {
      final text = img.decodePng(titleArtwork);
      if (text == null) throw StateError('تعذر قراءة عنوان الكشف.');
      // A central solid plaque prevents the enlarged lettering from being
      // lost against the multicoloured ribbon. Keep the side artwork visible.
      final w = (canvasWidth * 0.50).round(), hh = design.monochrome ? 66 : 76;
      final x0 = (canvasWidth - w) ~/ 2, y0 = cy - hh ~/ 2;
      final plaque = int.parse(design.accentHex, radix: 16);
      for (var y = math.max(0, y0); y < math.min(header.height, y0 + hh); y++) {
        for (var x = x0; x < x0 + w; x++) {
          final dx = math.max(0.0, (x - (x0 + w / 2)).abs() - (w - hh) / 2);
          final dy = y - cy;
          if (dx * dx + dy * dy <= hh * hh / 4) {
            header.setPixelRgba(x, y, (plaque >> 16) & 255,
              (plaque >> 8) & 255, plaque & 255, 255);
          }
        }
      }
      final rendered = _fitImage(_trimAlpha(text), w - 36, hh - 12);
      img.compositeImage(header, rendered,
        dstX: (header.width - rendered.width) ~/ 2,
        dstY: (cy - rendered.height ~/ 2).clamp(0, header.height - rendered.height).toInt());
    }

    return _GradeArtwork(
      img.encodePng(header), img.encodePng(bottom),
      (displayWidth * header.height / header.width).round().clamp(1, 500).toInt(),
      (displayWidth * bottom.height / bottom.width).round().clamp(1, 250).toInt(),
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
    String first(List<String> keys) {
      for (final key in keys) {
        final value = student[key];
        if (value is String && value.trim().isNotEmpty &&
            value.trim().toLowerCase() != 'null') return value.trim();
      }
      return '';
    }
    return composeThreePartStudentName(
      givenName: first(['firstName', 'givenName', 'studentFirstName']),
      fatherName: first(['fatherName', 'fatherFirstName', 'studentFatherName']),
      grandfatherName: first(['grandFatherName', 'grandfatherName',
          'grandFatherFirstName', 'studentGrandfatherName']),
      fullName: first(['name', 'studentName', 'fullName', 'displayName']),
    );
  }

  // Measure text in point-sized units. Widths are Excel character units
  // converted to physical points, including a margin for cell padding.
  static double _textHeight(String value, double width, double fontSize,
      {bool bold = false}) {
    final painter = TextPainter(
      text: TextSpan(text: value.isEmpty ? ' ' : value,
        style: TextStyle(fontFamily: 'Cairo', fontSize: fontSize,
          fontWeight: bold ? ui.FontWeight.bold : ui.FontWeight.normal)),
      textDirection: ui.TextDirection.rtl,
    )..layout(maxWidth: math.max(12.0, width));
    final lines = math.max(1, painter.computeLineMetrics().length);
    // Excel row height is based on the font point size, not the full
    // Flutter fallback font's ascent/descent box (which can be ~2x).
    final result = lines * fontSize * 1.15;
    painter.dispose();
    return result;
  }

  // Use the same physical column width as the A4 budget in _fitColumns.
  // Subtract padding once, rather than measuring against an artificially
  // narrow column (which creates extra wrapped lines and excess page breaks).
  // OOXML stored column widths include padding. Convert once using the
  // standard Calibri 11 maximum digit width (7px at 96dpi).
  static int columnPixels(double excelWidth) => ExcelA4Layout.columnPixels(excelWidth);

  static double _cellTextWidth(double excelWidth) =>
      math.max(12.0, columnPixels(excelWidth) * 0.75 - 7);

  static double _textWidth(String value, double fontSize) {
    final painter = TextPainter(
      text: TextSpan(text: value, style: TextStyle(fontFamily: 'Cairo', fontSize: fontSize,
        fontWeight: ui.FontWeight.bold)),
      textDirection: ui.TextDirection.rtl, maxLines: 1,
    )..layout();
    final result = painter.width;
    painter.dispose();
    return result;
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

  // A4 in physical points. Safety allowances are in addition to the margins.
  // The worksheet must fit at 100%, including in mobile print converters.
  static const _sideMargin = 0.14;
  static const _verticalMargin = 0.22;
  static const _headerFooterMargin = 0.10;
  static double _printableHeight(bool landscape) =>
      (landscape ? 595.28 : 841.89) - 2 * _verticalMargin * 72 - 28;

  // Same column units as drawings and text measurements; reserve one pixel
  // per column for rounding and use the additional A4 safety margins above.
  static List<double> _fitColumns(List<double> preferred, bool landscape) {
    final fitted = ExcelA4Layout.fit(preferred, landscape, margin: _sideMargin);
    if (fitted.any((width) => width < 2.7)) {
      throw StateError('عدد الأعمدة كبير جداً لورقة A4. قلل الفصول أو المواد المختارة.');
    }
    return fitted;
  }

  static String _excelColumn(int count) {
    var n = count;
    var name = '';
    while (n > 0) {
      n--;
      name = String.fromCharCode(65 + n % 26) + name;
      n ~/= 26;
    }
    return name;
  }

  static String _xmlText(String value) => value
      .replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

  static List<int> workbook(
    List<GradeReportClassroom> classrooms,
    List<String> terms, {
    bool exemptionsEnabled = false,
    GradeReportDesign design = GradeReportDesign.classic,
    String schoolName = '',
    String academicYear = '',
    Uint8List? ministryLogo,
    Uint8List? frameArtwork,
    Uint8List? titleArtwork,
    String principalName = '',
    bool horizontalSubjects = false,
  }) {
    if (classrooms.isEmpty || terms.isEmpty) {
      throw StateError('لا توجد بيانات لإنشاء كشف الدرجات.');
    }
    if (horizontalSubjects && terms.length != 1) {
      throw ArgumentError('Horizontal reports require exactly one term.');
    }
    final book = xls.Excel.createExcel();
    final used = <String>{};
    final decodedLogo = ministryLogo == null ? null : img.decodeImage(ministryLogo);
    if (ministryLogo != null && decodedLogo == null) {
      throw StateError('تعذر قراءة شعار وزارة التربية.');
    }
    if (frameArtwork != null && decodedLogo == null) {
      throw StateError('الشعار الزخرفي مطلوب للتصميم المختار.');
    }
    final firstRoundColumns = [
      for (var t = 0; t < terms.length; t++)
        if (isFirstRound(terms[t])) t + 2,
    ];
    final compact = design.monochrome;
    final separateEmblem = decodedLogo == null ? null : _trimAlpha(decodedLogo);
    final emblemBytes = separateEmblem == null ? null : img.encodePng(separateEmblem);
    final pageBreaks = <int, List<int>>{};
    final printAreas = <int, String>{};
    final printLandscape = <int, bool>{};
    final paleTitle = compact || design == GradeReportDesign.classic ||
        design == GradeReportDesign.colorful || design.showsAverage;
    final headerBorder = xls.Border(borderStyle: xls.BorderStyle.Thin,
      borderColorHex: xls.ExcelColor.fromHexString(design.border));
    final title = xls.CellStyle(
      bold: true, fontSize: design == GradeReportDesign.modern ? 19 : 17, fontFamily: 'Cairo',
      backgroundColorHex: xls.ExcelColor.fromHexString(compact ? 'FFFFFFFF' : paleTitle ? design.tint : design.accentHex),
      fontColorHex: xls.ExcelColor.fromHexString(paleTitle ? design.ink : 'FFFFFFFF'),
      topBorder: headerBorder, bottomBorder: headerBorder,
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
    );
    final info = xls.CellStyle(
      bold: true, fontSize: 12, fontFamily: 'Cairo',
      fontColorHex: xls.ExcelColor.fromHexString(design.ink),
      backgroundColorHex: xls.ExcelColor.fromHexString('FFFFFFFF'),
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
    );
    final heading = xls.CellStyle(
      bold: true, fontSize: 12, fontFamily: 'Cairo',
      leftBorder: headerBorder, rightBorder: headerBorder,
      topBorder: headerBorder, bottomBorder: headerBorder,
      backgroundColorHex: xls.ExcelColor.fromHexString(design.monochrome ? 'FFE5E5E5' : design.accentHex),
      fontColorHex: xls.ExcelColor.fromHexString(design.monochrome ? 'FF111111' : 'FFFFFFFF'),
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
    );
    final termHeading = xls.CellStyle(
      bold: true, fontSize: 11, fontFamily: 'Cairo',
      backgroundColorHex: xls.ExcelColor.fromHexString(design.tint),
      fontColorHex: xls.ExcelColor.fromHexString(design.ink),
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
      leftBorder: headerBorder, rightBorder: headerBorder,
      topBorder: headerBorder, bottomBorder: headerBorder,
    );
    // Use the same font size for measuring and rendering rotated headings.
    const rotatedHeadingFontSize = 11;
    final verticalSubjectHeading = xls.CellStyle(
      bold: true, fontSize: rotatedHeadingFontSize, rotation: 90, fontFamily: 'Cairo',
      backgroundColorHex: xls.ExcelColor.fromHexString(design.tint),
      fontColorHex: xls.ExcelColor.fromHexString(design.ink),
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
      leftBorder: headerBorder, rightBorder: headerBorder,
      topBorder: headerBorder, bottomBorder: headerBorder,
    );
    xls.CellStyle bodyStyle(bool alternate, {bool name = false, bool average = false,
        bool subject = false, bool outerLeft = false, bool outerRight = false,
        bool mergedMiddle = false, bool mergedEnd = false}) {
      final border = xls.Border(
        borderStyle: xls.BorderStyle.Thin,
        borderColorHex: xls.ExcelColor.fromHexString(design.border),
      );
      return xls.CellStyle(
        bold: true, fontSize: name && !average ? ExcelA4Layout.studentNameFontSize : (compact ? 12 : 13), fontFamily: 'Cairo',
        fontColorHex: xls.ExcelColor.fromHexString(design.ink),
        backgroundColorHex: xls.ExcelColor.fromHexString(
          average || (name && design == GradeReportDesign.cards) ||
            (!compact && alternate) ? design.tint : 'FFFFFFFF'),
        horizontalAlign: xls.HorizontalAlign.Center,
        verticalAlign: xls.VerticalAlign.Center,
        textWrapping: xls.TextWrapping.WrapText,
        leftBorder: outerLeft ? xls.Border(borderStyle: xls.BorderStyle.Medium,
            borderColorHex: xls.ExcelColor.fromHexString(design.accentHex)) : border,
        rightBorder: outerRight ? xls.Border(borderStyle: xls.BorderStyle.Medium,
            borderColorHex: xls.ExcelColor.fromHexString(design.accentHex)) : border,
        topBorder: mergedMiddle || mergedEnd ? null : border,
        bottomBorder: mergedMiddle ? null : border,
      );
    }
    final normal = bodyStyle(false), alternate = bodyStyle(true);
    final subjectNormal = bodyStyle(false, subject: true);
    final subjectAlternate = bodyStyle(true, subject: true);
    // In an RTL sheet the first logical column is drawn on the right.
    final nameNormal = bodyStyle(false, name: true, outerLeft: true);
    final nameAlternate = bodyStyle(true, name: true, outerLeft: true);
    final averageStyle = bodyStyle(false, name: true, average: true, outerRight: true);
    final lastNormal = bodyStyle(false, outerRight: true);
    final lastAlternate = bodyStyle(true, outerRight: true);
    final nameMiddle = bodyStyle(false, name: true, outerLeft: true, mergedMiddle: true);
    final nameEnd = bodyStyle(false, name: true, outerLeft: true, mergedEnd: true);
    final nameAltMiddle = bodyStyle(true, name: true, outerLeft: true, mergedMiddle: true);
    final nameAltEnd = bodyStyle(true, name: true, outerLeft: true, mergedEnd: true);
    final averageMiddle = bodyStyle(false, name: true, average: true,
        outerRight: true, mergedMiddle: true);
    final averageEnd = bodyStyle(false, name: true, average: true,
        outerRight: true, mergedEnd: true);
    xls.CellStyle exemptStyle({bool outer = false, bool middle = false, bool end = false}) => xls.CellStyle(
      bold: true, fontSize: 12, fontFamily: 'Cairo',
      fontColorHex: xls.ExcelColor.fromHexString(design.monochrome ? 'FF111111' : 'FF176534'),
      backgroundColorHex: xls.ExcelColor.fromHexString(design.monochrome ? 'FFE5E5E5' : 'FFDDF4E1'),
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
      leftBorder: xls.Border(borderStyle: xls.BorderStyle.Thin, borderColorHex: xls.ExcelColor.fromHexString(design.border)),
      rightBorder: xls.Border(borderStyle: outer ? xls.BorderStyle.Medium : xls.BorderStyle.Thin,
        borderColorHex: xls.ExcelColor.fromHexString(outer ? design.accentHex : design.border)),
      topBorder: middle || end ? null : headerBorder,
      bottomBorder: middle ? null : headerBorder,
    );
    final exemptionStyle = exemptStyle(), lastExemption = exemptStyle(outer: true);
    for (var index = 0; index < classrooms.length; index++) {
      final group = classrooms[index];
      final subjects = group.subjects.entries.toList();
      if (subjects.isEmpty) throw StateError('لا توجد مواد دراسية في الشعبة.');
      final headers = [
        'اسم الطالب',
        if (horizontalSubjects) ...subjects.map((s) => s.value)
        else ...['المادة الدراسية', ...terms],
        if (design.showsAverage) 'معدل السعي لجميع المواد',
      ];
      final landscape = !horizontalSubjects && headers.length > 6;
      // In a vertical, single-term report the subject column contains
      // longer text than the numeric grade column. Give that text room
      // instead of wasting width on numeric marks or forcing line breaks.
      final singleVerticalTerm = !horizontalSubjects && terms.length == 1;
      final preferredWidths = <double>[
        horizontalSubjects && subjects.length == 1 && !design.showsAverage ? 24 :
            singleVerticalTerm ? 27 : 30,
        if (horizontalSubjects)
          for (var i = 0; i < subjects.length; i++)
            subjects.length == 1 && !design.showsAverage ? 24 : subjects.length > 8 ? 6.5 : 8.5
        else ...[
          singleVerticalTerm ? 28.0 : 20.0,
          for (var i = 0; i < terms.length; i++)
            singleVerticalTerm ? 13.0 : terms.length > 5 ? 11.0 : 14.0,
        ],
        if (design.showsAverage) horizontalSubjects ? 9 : 13,
      ];
      final widths = _fitColumns(preferredWidths, landscape);
      final columnEdges = <int>[0];
      for (final width in widths) {
        columnEdges.add(columnEdges.last + columnPixels(width));
      }
      final artworkWidth = math.max(1, columnEdges.last - 4);
      final artwork = frameArtwork == null ? null :
          _prepareArtwork(frameArtwork, design, artworkWidth, titleArtwork);
      final headerOffset = artwork == null ? 0 : 1;
      // Physical dimensions fit A4 without requiring print scaling.
      final titleHeight = titleArtwork != null && artwork != null ? 2.0 : 29.0;
      final institutionHeight = artwork != null ? 58.0 : compact ? 54.0 : 62.0;
      const stageHeight = 27.0, headingHeight = 25.0, principalHeight = 29.0;
      final gradeHeight = horizontalSubjects ? 24.0 : 18.0;
      final bodyFontSize = compact ? 12.0 : 13.0;
      // Rotate whole Arabic subject labels, not individual Arabic letters.
      // The tallest label determines header height, not a fixed row count.
      final measuredTermHeight = horizontalSubjects
          ? math.max(60.0, subjects.fold<double>(0.0,
              (height, subject) => math.max(height, _textWidth(subject.value, rotatedHeadingFontSize.toDouble()))) + 14.0)
              .clamp(60.0, 400.0).toDouble()
          : math.max(32.0, terms.asMap().entries.fold<double>(0.0,
              (height, term) => math.max(height,
                _textHeight(term.value, _cellTextWidth(widths[term.key + 2]), 11.0, bold: true))) + 6.0);
      final termHeight = measuredTermHeight.ceilToDouble();
      // Full-width bands are prepared in their final proportions.
      final headerPixels = artwork?.headerHeight ?? 0;
      final footerPixels = artwork?.footerHeight ?? 0;
      final headerBandHeight = artwork == null ? 0.0 : (headerPixels * 0.75 + 4).ceilToDouble();
      final footerBandHeight = artwork == null ? 0.0 : (footerPixels * 0.75 + 4).ceilToDouble();
      final overhead = headerBandHeight + institutionHeight + titleHeight +
          stageHeight + headingHeight + termHeight + principalHeight + footerBandHeight;
      final bodyCapacity = math.max(0.0, _printableHeight(landscape) - overhead - 4);
      if (artwork != null && bodyCapacity <= 0) {
        throw StateError('ترويسة الكشف أكبر من المساحة المتاحة في ورقة A4.');
      }
      final subjectRowHeights = <double>[
        for (final subject in subjects)
          math.max(gradeHeight, _textHeight(subject.value, _cellTextWidth(widths[1]),
              bodyFontSize, bold: true) + 2.0),
      ];
      var logoColumn = 1;
      final half = widths.fold<double>(0, (a, b) => a + b) / 2;
      var offset = widths.first;
      for (var col = 1; col < widths.length - 1; col++) {
        logoColumn = col;
        if (offset + widths[col] >= half) break;
        offset += widths[col];
      }
      final centerX = columnEdges.last / 2;
      var emblemFirst = logoColumn;
      var emblemLast = logoColumn;
      if (headers.length >= 3) {
        var best = double.infinity;
        for (var first = 1; first < headers.length - 1; first++) {
          for (var last = first; last < headers.length - 1; last++) {
            final left = columnEdges[first], right = columnEdges[last + 1];
            final spanWidth = right - left;
            if (spanWidth < 58 && (first > 1 || last < headers.length - 2)) continue;
            final score = ((left + right) / 2 - centerX).abs() +
                (spanWidth - 72).abs() * 0.18;
            if (score < best) {
              best = score;
              emblemFirst = first;
              emblemLast = last;
            }
          }
        }
      }
      final sheetName = _sheetName('${group.stage} - ${group.room}', used);
      if (index == 0 && sheetName != 'Sheet1') {
        book.rename('Sheet1', sheetName);
      }
      final sheet = book[sheetName];
      sheet.isRTL = true;
      sheet.pageSetup = xls.PageSetup(
        orientation: landscape
            ? xls.PageOrientation.landscape
            : xls.PageOrientation.portrait,
        paperSize: xls.PaperSize.a4,
        fitToPage: false, fitToWidth: 1, fitToHeight: 0,
      );
      sheet.pageMargins = xls.PageMargins(
        left: _sideMargin, right: _sideMargin, top: _verticalMargin, bottom: _verticalMargin,
        header: _headerFooterMargin, footer: _headerFooterMargin,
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
      void insertBand(Uint8List bytes, int row, int displayHeight) {
        span(row, 0, headers.length - 1, '', info);
        sheet.setRowHeight(row, (displayHeight * 0.75 + 4).ceilToDouble());
        sheet.addImage(xls.ExcelImage(
          imageBytes: bytes, imageType: xls.ExcelImageType.png,
          anchor: xls.ImageAnchor.fromPixels(column: 0, row: row,
            widthPixels: artworkWidth, heightPixels: displayHeight,
            colOffsetPixels: 2, rowOffsetPixels: 2),
        ));
      }
      void writeHeader(int pageStart) {
      if (artwork != null) {
        insertBand(artwork.header, pageStart, headerPixels);
      }

      final schoolLines = [
        if (schoolName.trim().isNotEmpty) schoolName.trim(),
        if (academicYear.trim().isNotEmpty) 'العام الدراسي: ${academicYear.trim()}',
      ].join('\n');
      final institutionRow = pageStart + headerOffset;
      if (artwork != null && separateEmblem != null && emblemBytes != null) {
        final twoColumns = headers.length == 2;
        final emblemLeft = twoColumns ? 0 : columnEdges[emblemFirst];
        final emblemRight = twoColumns ? columnEdges.last : columnEdges[emblemLast + 1];
        if (twoColumns) {
          final rightInfo = xls.CellStyle(bold: true, fontSize: 12, fontFamily: 'Cairo',
            fontColorHex: xls.ExcelColor.fromHexString(design.ink),
            horizontalAlign: xls.HorizontalAlign.Right,
            verticalAlign: xls.VerticalAlign.Center,
            textWrapping: xls.TextWrapping.WrapText);
          final leftInfo = xls.CellStyle(bold: true, fontSize: 12, fontFamily: 'Cairo',
            fontColorHex: xls.ExcelColor.fromHexString(design.ink),
            horizontalAlign: xls.HorizontalAlign.Left,
            verticalAlign: xls.VerticalAlign.Center,
            textWrapping: xls.TextWrapping.WrapText);
          put(institutionRow, 0, 'جمهورية العراق\nوزارة التربية', rightInfo);
          put(institutionRow, 1, schoolLines, leftInfo);
        } else {
          span(institutionRow, 0, emblemFirst - 1, 'جمهورية العراق\nوزارة التربية', info);
          span(institutionRow, emblemFirst, emblemLast, '', info);
          span(institutionRow, emblemLast + 1, headers.length - 1, schoolLines, info);
        }
        final maxWidth = math.min(68, math.max(1, emblemRight - emblemLeft - 8));
        final fitted = _fitImage(separateEmblem, maxWidth, 68);
        final x = ((emblemLeft + emblemRight - fitted.width) / 2).round();
        var anchorCol = 0;
        while (anchorCol < headers.length - 1 && columnEdges[anchorCol + 1] <= x) {
          anchorCol++;
        }
        sheet.setRowHeight(institutionRow, institutionHeight);
        sheet.addImage(xls.ExcelImage(
          imageBytes: emblemBytes, imageType: xls.ExcelImageType.png,
          anchor: xls.ImageAnchor.fromPixels(column: anchorCol, row: institutionRow,
            widthPixels: fitted.width, heightPixels: fitted.height,
            colOffsetPixels: x - columnEdges[anchorCol],
            rowOffsetPixels: ((institutionHeight / 0.75 - fitted.height) / 2).round()),
        ));
      } else {
        span(institutionRow, 0, logoColumn - 1, 'جمهورية العراق\nوزارة التربية', info);
        // Retain the existing undecorated workbook API for callers/tests.
        put(institutionRow, logoColumn, '', info);
        span(institutionRow, logoColumn + 1, headers.length - 1, schoolLines, info);
        sheet.setRowHeight(institutionRow, institutionHeight);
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
      span(pageStart + 1 + headerOffset, 0, headers.length - 1,
          titleArtwork != null && artwork != null ? '' :
          design.showsAverage ? 'كشف الدرجات مع المعدلات' : 'كشف درجات الطلاب',
          titleArtwork != null && artwork != null ? info : title);
      sheet.setRowHeight(pageStart + 1 + headerOffset, titleHeight);
      span(pageStart + 2 + headerOffset, 0, headers.length - 1,
        'الصف: ${group.stage}  |  الشعبة: ${group.room}  |  عدد الطلاب: ${group.students.length}', info);
      sheet.setRowHeight(pageStart + 2 + headerOffset, stageHeight);
      final headerRow = pageStart + 3 + headerOffset;
      final termRow = pageStart + 4 + headerOffset;
      sheet.merge(at(headerRow, 0), at(termRow, 0));
      put(headerRow, 0, headers[0], heading);
      if (horizontalSubjects) {
        span(headerRow, 1, subjects.length, terms.single, heading);
        for (var i = 0; i < subjects.length; i++) {
          put(termRow, i + 1, subjects[i].value, verticalSubjectHeading);
        }
      } else {
        sheet.merge(at(headerRow, 1), at(termRow, 1));
        put(headerRow, 1, headers[1], heading);
        span(headerRow, 2, terms.length + 1, 'الفصل الدراسي', heading);
        for (var i = 0; i < terms.length; i++) {
          put(termRow, i + 2, terms[i], termHeading);
        }
      }
      if (design.showsAverage) {
        final col = headers.length - 1;
        sheet.merge(at(headerRow, col), at(termRow, col));
        put(headerRow, col, headers[col], heading);
      }
      sheet.setRowHeight(headerRow, headingHeight);
      sheet.setRowHeight(termRow, termHeight);

      }
      writeHeader(0);
      sheet.frozenRows = 5 + headerOffset;
      final students = group.students.values.toList()
        ..sort((a, b) {
          final byName = a.name.compareTo(b.name);
          return byName != 0 ? byName : a.id.compareTo(b.id);
        });
      final applyExemptions = exemptionsEnabled &&
          !isMinisterialStage(group.stage) && terms.any(isFirstRound);
      var row = 5 + headerOffset;
      final breaks = <int>[];
      int pageStudents = 0;
      double pageUsed = 0.0;
      final printedPrincipal = composeThreePartStudentName(fullName: principalName);
      int writeFooter(int start) {
        // Signature and decoration immediately follow the last student;
        // no artificial tall filler rows.
        final label = printedPrincipal.isEmpty
            ? 'مدير المدرسة: الاسم غير متوفر في EMIS'
            : 'مدير المدرسة: $printedPrincipal';
        span(start, 0, headers.length - 1, label, info);
        sheet.setRowHeight(start, principalHeight);
        if (artwork != null) {
          insertBand(artwork.footer, start + 1, footerPixels);
          return start + 2;
        }
        return start + 1;
      }
      for (var i = 0; i < students.length; i++) {
        final student = students[i];
        final displayName = student.name;
        final nameHeight = _textHeight(displayName, _cellTextWidth(widths.first),
            ExcelA4Layout.studentNameFontSize.toDouble(), bold: true) + 5;
        final rowHeights = horizontalSubjects
            ? <double>[math.max(gradeHeight, nameHeight)]
            : List<double>.from(subjectRowHeights);
        if (!horizontalSubjects && rowHeights.isNotEmpty) {
          final sum = rowHeights.fold<double>(0, (a, b) => a + b);
          // A vertically merged name can require more than the subject rows.
          if (nameHeight > sum) rowHeights[rowHeights.length - 1] += nameHeight - sum;
        }
        for (var j = 0; j < rowHeights.length; j++) {
          rowHeights[j] = rowHeights[j].ceilToDouble();
        }
        final blockHeight = rowHeights.fold<double>(0, (a, b) => a + b);
        if (artwork != null && blockHeight > bodyCapacity) {
          throw StateError('صفوف طالب واحد تتجاوز المساحة المتاحة في ورقة A4. قلل المواد المختارة.');
        }
        // Greedy packing by the actual height of the next student's complete
        // row/block. No preferred/minimum count and no last-page balancing.
        if (artwork != null && pageStudents > 0 &&
            pageUsed + blockHeight > bodyCapacity) {
          row = writeFooter(row);
          breaks.add(row);
          writeHeader(row);
          row += 5 + headerOffset;
          pageStudents = 0;
          pageUsed = 0.0;
        }
        pageStudents++;
        pageUsed += blockHeight;
        final firstRow = row;
        final style = i.isOdd ? alternate : normal;
        final nameStyle = i.isOdd ? nameAlternate : nameNormal;
        final general = applyExemptions &&
            generalExemption(student, group.annualSubjectIds);
        if (horizontalSubjects) {
          sheet.setRowHeight(row, rowHeights.single);
          put(row, 0, displayName, nameStyle);
          if (general && subjects.isNotEmpty) {
            if (subjects.length > 1) sheet.merge(at(row, 1), at(row, subjects.length));
            put(row, 1, 'اعفاء عام', subjects.length == 1 && !design.showsAverage ? lastExemption : exemptionStyle);
            for (var col = 2; col <= subjects.length; col++) {
              put(row, col, '', col == headers.length - 1 ? lastExemption : exemptionStyle);
            }
          } else {
            for (var j = 0; j < subjects.length; j++) {
              final subject = subjects[j];
              final exempt = applyExemptions && individualExemption(student, subject.key);
              final value = exempt ? 'اعفاء' :
                  student.gradesBySubject[subject.key]?[terms.single] ?? '';
              put(row, j + 1, value, exempt ? (!design.showsAverage && j == subjects.length - 1 ? lastExemption : exemptionStyle) :
                  (!design.showsAverage && j == subjects.length - 1 ?
                    (i.isOdd ? lastAlternate : lastNormal) : style), numeric: true);
            }
          }
          if (design.showsAverage) {
            final mean = annualAverage(student, group.annualSubjectIds);
            put(row, headers.length - 1, mean?.toStringAsFixed(1) ?? '', averageStyle, numeric: true);
          }
          row++;
          continue;
        }
        var subjectIndex = 0;
        for (final subject in group.subjects.entries) {
          sheet.setRowHeight(row, rowHeights[subjectIndex++]);
          put(row, 0, '', nameStyle);
          put(row, 1, subject.value, i.isOdd ? subjectAlternate : subjectNormal);
          final values = student.gradesBySubject[subject.key];
          for (var t = 0; t < terms.length; t++) {
            final exemptionColumn = applyExemptions && isFirstRound(terms[t]);
            final value = exemptionColumn && general
                ? ''
                : exemptionColumn && individualExemption(student, subject.key)
                    ? 'اعفاء'
                    : values?[terms[t]] ?? '';
            put(row, t + 2, value, value == 'اعفاء' ? (!design.showsAverage && t == terms.length - 1 ? lastExemption : exemptionStyle) :
                (!design.showsAverage && t == terms.length - 1 ?
                  (i.isOdd ? lastAlternate : lastNormal) : style), numeric: true);
          }
          if (design.showsAverage) put(row, headers.length - 1, '', averageStyle);
          row++;
        }
        if (row == firstRow) continue;
        if (row - firstRow > 1) {
          sheet.merge(at(firstRow, 0), at(row - 1, 0));
        }
        put(firstRow, 0, displayName, nameStyle);
        // Restore style-only merged cells after merge(), which can discard
        // their side and bottom borders in the XLSX serializer.
        for (var rr = firstRow + 1; rr < row; rr++) {
          final end = rr == row - 1;
          put(rr, 0, '', i.isOdd ? (end ? nameAltEnd : nameAltMiddle) :
              (end ? nameEnd : nameMiddle));
        }
        if (design.showsAverage) {
          final col = headers.length - 1;
          if (row - firstRow > 1) sheet.merge(at(firstRow, col), at(row - 1, col));
          final mean = annualAverage(student, group.annualSubjectIds);
          put(firstRow, col, mean?.toStringAsFixed(1) ?? '', averageStyle, numeric: true);
          for (var rr = firstRow + 1; rr < row; rr++) {
            put(rr, col, '', rr == row - 1 ? averageEnd : averageMiddle);
          }
        }
        if (general) {
          for (final col in firstRoundColumns) {
            if (row - firstRow > 1) {
              sheet.merge(at(firstRow, col), at(row - 1, col));
            }
            final outer = col == headers.length - 1;
            put(firstRow, col, 'اعفاء عام', outer ? lastExemption : exemptionStyle);
            for (var rr = firstRow + 1; rr < row; rr++) {
              put(rr, col, '', exemptStyle(outer: outer,
                middle: rr < row - 1, end: rr == row - 1));
            }
          }
        }
      }
      if (artwork != null || principalName.trim().isNotEmpty) {
        row = writeFooter(row);
      }
      pageBreaks[index + 1] = breaks;
      printLandscape[index + 1] = landscape;
      final quotedSheet = sheetName.replaceAll("'", "''");
      printAreas[index + 1] = "'$quotedSheet'!\$A\$1:\$${_excelColumn(headers.length)}\$$row";
    }
    final bytes = book.encode();
    if (bytes == null || bytes.isEmpty) throw StateError('Excel encoding failed');
    return _finalizeXlsx(bytes, pageBreaks, printAreas, printLandscape);
  }

  // The writer omits RTL in serialized sheetView; enforce the XLSX attribute.
  static List<int> _finalizeXlsx(List<int> bytes,
      Map<int, List<int>> pageBreaks, Map<int, String> printAreas,
      Map<int, bool> printLandscape) {
    final input = ZipDecoder().decodeBytes(bytes);
    final output = Archive();
    final media = <ArchiveFile>[];
    final duplicates = <String, String>{};
    for (final file in input.files) {
      if (!file.isFile || !file.name.startsWith('xl/media/')) continue;
      ArchiveFile? same;
      for (final candidate in media) {
        if (candidate.size != file.size) continue;
        final a = candidate.content, b = file.content;
        var equal = a.length == b.length;
        for (var i = 0; equal && i < a.length; i++) {
          if (a[i] != b[i]) equal = false;
        }
        if (equal) { same = candidate; break; }
      }
      if (same == null) {
        media.add(file);
      } else {
        duplicates[file.name.split('/').last] = same.name.split('/').last;
      }
    }
    for (final file in input.files) {
      if (!file.isFile) continue;
      final data = file.content;
      if (file.name.startsWith('xl/media/') &&
          duplicates.containsKey(file.name.split('/').last)) continue;
      if (file.name.endsWith('.rels') || file.name == '[Content_Types].xml') {
        var xml = utf8.decode(data);
        if (file.name.endsWith('.rels')) {
          xml = xml.replaceAllMapped(RegExp(r'(Target="[^"]*/)([^/"]+)(")'), (m) =>
              m.group(1)! + (duplicates[m.group(2)!] ?? m.group(2)!) + m.group(3)!);
        } else {
          xml = xml.replaceAllMapped(RegExp(r'<Override\b[^>]*PartName="/xl/media/([^"]+)"[^>]*/>'), (m) =>
              duplicates.containsKey(m.group(1)!) ? '' : m.group(0)!);
        }
        final encoded = utf8.encode(xml);
        output.addFile(ArchiveFile(file.name, encoded.length, encoded));
        continue;
      }
      if (file.name == 'xl/workbook.xml') {
        var xml = utf8.decode(data);
        final areas = printAreas.entries.map((entry) =>
          '<definedName name="_xlnm.Print_Area" localSheetId="${entry.key - 1}">'
          '${_xmlText(entry.value)}</definedName>').join();
        xml = xml.replaceAll(RegExp(
          r'<definedName\b[^>]*\bname="_xlnm\.Print_Area"[^>]*>[\s\S]*?</definedName>'), '');
        if (RegExp(r'<definedNames\s*/>').hasMatch(xml)) {
          xml = xml.replaceFirst(RegExp(r'<definedNames\s*/>'),
              '<definedNames>$areas</definedNames>');
        } else if (xml.contains('</definedNames>')) {
          xml = xml.replaceFirst('</definedNames>', '$areas</definedNames>');
        } else {
          xml = xml.replaceFirst('</sheets>', '</sheets><definedNames>$areas</definedNames>');
        }
        final encoded = utf8.encode(xml);
        output.addFile(ArchiveFile(file.name, encoded.length, encoded));
        continue;
      }
      if (RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(file.name)) {
        var xml = EmisFileStorage.rtlWorksheetXml(utf8.decode(data));
        final sheetIndex = int.parse(RegExp(r'sheet(\d+)\.xml$').firstMatch(file.name)!.group(1)!);
        final breaks = pageBreaks[sheetIndex];
        if (breaks != null) {
          const setupPr = '<pageSetUpPr fitToPage="0" autoPageBreaks="0"/>';
          final setupPrPattern = RegExp(r'<pageSetUpPr\b[^>]*(?:/>|>[\s\S]*?</pageSetUpPr>)');
          if (setupPrPattern.hasMatch(xml)) {
            xml = xml.replaceFirst(setupPrPattern, setupPr);
          } else if (RegExp(r'<sheetPr\s*/>').hasMatch(xml)) {
            xml = xml.replaceFirst(RegExp(r'<sheetPr\s*/>'), '<sheetPr>$setupPr</sheetPr>');
          } else if (xml.contains('</sheetPr>')) {
            xml = xml.replaceFirst('</sheetPr>', '$setupPr</sheetPr>');
          } else {
            xml = xml.replaceFirstMapped(RegExp(r'<worksheet\b[^>]*>'),
                (m) => '${m.group(0)}<sheetPr>$setupPr</sheetPr>');
          }
          final landscape = printLandscape[sheetIndex] == true;
          final setup = '<pageSetup paperSize="9" scale="100" '
              'orientation="${landscape ? 'landscape' : 'portrait'}" pageOrder="downThenOver"/>';
          const options = '<printOptions horizontalCentered="1" verticalCentered="0" '
              'headings="0" gridLines="0"/>';
          const margins = '<pageMargins left="$_sideMargin" right="$_sideMargin" '
              'top="$_verticalMargin" bottom="$_verticalMargin" '
              'header="$_headerFooterMargin" footer="$_headerFooterMargin"/>';
          // Drop conflicting settings and keep worksheet schema order.
          xml = xml.replaceAll(RegExp(r'<(?:printOptions|pageMargins|pageSetup)\b[^>]*(?:/>|>[\s\S]*?</(?:printOptions|pageMargins|pageSetup)>)'), '');
          xml = xml.replaceAll(RegExp(r'<(?:rowBreaks|colBreaks)\b[^>]*(?:/>|>[\s\S]*?</(?:rowBreaks|colBreaks)>)'), '');
          final rowBreaks = breaks.isEmpty ? '' :
            '<rowBreaks count="${breaks.length}" manualBreakCount="${breaks.length}">' +
            breaks.map((r) => '<brk id="$r" min="0" max="16383" man="1"/>').join() +
            '</rowBreaks>';
          final tail = RegExp(r'<(?:headerFooter|customProperties|cellWatches|ignoredErrors|smartTags|drawing|legacyDrawing|legacyDrawingHF|picture|oleObjects|controls|webPublishItems|tableParts|extLst)\b').firstMatch(xml);
          final at = tail?.start ?? xml.indexOf('</worksheet>');
          xml = xml.substring(0, at) + options + margins + setup + xml.substring(at);
          final afterHeader = xml.indexOf('</headerFooter>');
          final breakAt = afterHeader >= 0 ? afterHeader + '</headerFooter>'.length :
              xml.indexOf(setup) + setup.length;
          xml = xml.substring(0, breakAt) + rowBreaks + xml.substring(breakAt);
        }
        final encoded = utf8.encode(xml);
        output.addFile(ArchiveFile(file.name, encoded.length, encoded));
      } else {
        output.addFile(ArchiveFile(file.name, data.length, data));
      }
    }
    return ZipEncoder().encodeBytes(output);
  }

  static List<int> _buildInWorker(({List<GradeReportClassroom> classrooms, List<String> terms, bool exemptionsEnabled, GradeReportDesign design, String schoolName, String academicYear, List<Uint8List> assets, String principalName, bool horizontalSubjects}) job) => workbook(job.classrooms, job.terms, exemptionsEnabled: job.exemptionsEnabled,
      design: job.design, schoolName: job.schoolName, academicYear: job.academicYear,
      ministryLogo: job.assets[0], frameArtwork: job.assets[1], titleArtwork: job.assets[2],
      principalName: job.principalName, horizontalSubjects: job.horizontalSubjects);

  static Future<bool> save(
    List<GradeReportClassroom> classrooms,
    List<String> terms, {
    bool exemptionsEnabled = false,
    GradeReportDesign design = GradeReportDesign.classic,
    String schoolName = '',
    String academicYear = '',
    String principalName = '',
    bool horizontalSubjects = false,
  }) async {
    final assets = await Future.wait([
      _assetBytes(decorativeLogoAsset),
      _assetBytes(design.frameAsset),
      _renderTitle(design),
    ]);
    final bytes = await EmisPerformanceEngine.run(_buildInWorker, (classrooms: classrooms, terms: terms,
      exemptionsEnabled: exemptionsEnabled, design: design, schoolName: schoolName,
      academicYear: academicYear, assets: assets, principalName: principalName,
      horizontalSubjects: horizontalSubjects));
    final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[^0-9]'), '');
    final termSuffix = horizontalSubjects
        ? '-${terms.single.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '-').trim()}'
        : '';
    final path = await EmisFileStorage.saveBytes(
      dialogTitle: 'حفظ كشف الدرجات Excel',
      fileName: 'EMIS-grades-${design.name}$termSuffix-$stamp.xlsx',
      bytes: bytes,
    );
    return path != null;
  }
}
