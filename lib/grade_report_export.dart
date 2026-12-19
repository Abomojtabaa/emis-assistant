import 'dart:io';
import 'dart:typed_data';

import 'package:excel_community/excel_community.dart' as xls;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;

import 'app_core.dart';
import 'emis_file_storage.dart';

/// Read-only grade export; no requests that change EMIS records.
class GradeReportExport {
  static const headers = ['الصف', 'المادة', 'الفصل', 'اسم الطالب', 'الدرجة'];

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

  static List<int> _excel(List<List<String>> rows) {
    final book = xls.Excel.createExcel();
    book.rename('Sheet1', 'الدرجات');
    final sheet = book['الدرجات'];
    sheet.isRTL = true;
    sheet.frozenRows = 1;
    final heading = xls.CellStyle(bold: true,
      backgroundColorHex: xls.ExcelColor.fromHexString('FF312E81'),
      fontColorHex: xls.ExcelColor.fromHexString('FFFFFFFF'),
      horizontalAlign: xls.HorizontalAlign.Center);
    for (var c = 0; c < headers.length; c++) {
      final cell = sheet.cell(xls.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0));
      cell.value = xls.TextCellValue(headers[c]);
      cell.cellStyle = heading;
      sheet.setColumnWidth(c, c == 3 ? 35 : 23);
    }
    for (var r = 0; r < rows.length; r++) {
      for (var c = 0; c < headers.length; c++) {
        final cell = sheet.cell(xls.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r + 1));
        final value = rows[r][c];
        final number = c == 4 ? _number(value) : null;
        if (number != null && number.isFinite) {
          cell.value = number is int ? xls.IntCellValue(number) : xls.DoubleCellValue(number.toDouble());
        } else if (value.isNotEmpty) {
          cell.value = xls.TextCellValue(value);
        }
      }
    }
    final bytes = book.encode();
    if (bytes == null || bytes.isEmpty) throw StateError('Excel encoding failed');
    return bytes;
  }

  static Future<pw.Font> _font() async {
    final dir = await getTemporaryDirectory();
    final cached = File('${dir.path}/NotoNaskhArabic-EMIS.ttf');
    if (await cached.exists() && await cached.length() > 10000) {
      return pw.Font.ttf(ByteData.sublistView(await cached.readAsBytes()));
    }
    final response = await http.get(Uri.parse(
      'https://raw.githubusercontent.com/google/fonts/main/ofl/notonaskharabic/NotoNaskhArabic%5Bwght%5D.ttf',
    )).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200 || response.bodyBytes.length < 10000) {
      throw StateError('Arabic font unavailable');
    }
    await cached.writeAsBytes(response.bodyBytes, flush: true);
    return pw.Font.ttf(ByteData.sublistView(response.bodyBytes));
  }

  static Future<List<int>> _pdf(List<List<String>> rows) async {
    final font = await _font();
    final doc = pw.Document();
    pw.Widget cell(String value, {bool header = false}) => pw.Container(
      alignment: pw.Alignment.center,
      padding: const pw.EdgeInsets.all(5),
      color: header ? pdf.PdfColors.indigo : pdf.PdfColors.white,
      child: pw.Text(value, textDirection: pw.TextDirection.rtl,
        textAlign: pw.TextAlign.center,
        style: pw.TextStyle(font: font, fontSize: 10,
          color: header ? pdf.PdfColors.white : pdf.PdfColors.black)),
    );
    doc.addPage(pw.MultiPage(
      pageFormat: pdf.PdfPageFormat.a4.landscape,
      maxPages: 1000,
      theme: pw.ThemeData.withFont(base: font, bold: font),
      textDirection: pw.TextDirection.rtl,
      header: (_) => pw.Center(child: pw.Text('كشف درجات الطلاب',
        style: pw.TextStyle(font: font, fontSize: 17))),
      footer: (ctx) => pw.Center(child: pw.Text('صفحة ${ctx.pageNumber} من ${ctx.pagesCount}')),
      build: (_) => [
        pw.SizedBox(height: 8),
        pw.Table(
          border: pw.TableBorder.all(color: pdf.PdfColors.grey400, width: 0.5),
          columnWidths: const {
            0: pw.FlexColumnWidth(1), 1: pw.FlexColumnWidth(2.6),
            2: pw.FlexColumnWidth(1.7), 3: pw.FlexColumnWidth(1.5),
            4: pw.FlexColumnWidth(1.2),
          },
          children: [
            pw.TableRow(repeat: true, children: headers.reversed
                .map((v) => cell(v, header: true)).toList()),
            for (final row in rows)
              pw.TableRow(children: row.reversed.map((v) => cell(v)).toList()),
          ],
        ),
      ],
    ));
    return doc.save();
  }

  static Future<bool> save(List<List<String>> rows, {required bool asPdf}) async {
    if (rows.isEmpty) throw StateError('No grade rows');
    final bytes = asPdf ? await _pdf(rows) : _excel(rows);
    final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[^0-9]'), '');
    final path = await EmisFileStorage.saveBytes(
      dialogTitle: 'حفظ كشف الدرجات',
      fileName: 'EMIS-grades-$stamp.${asPdf ? 'pdf' : 'xlsx'}',
      bytes: bytes,
    );
    return path != null;
  }
}
