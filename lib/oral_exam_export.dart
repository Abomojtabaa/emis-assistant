import 'dart:io';
import 'dart:typed_data';
import 'package:excel_community/excel_community.dart' as xls;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;

import 'oral_exam_models.dart';

class OralExamExport {
  final String school, year, principal, exam, teacher, auditor, committee;
  final bool details, words, notes, logo;
  const OralExamExport({required this.school, required this.year,
    required this.principal, required this.exam, this.teacher = '',
    this.auditor = '', this.committee = '', this.details = true,
    this.words = true, this.notes = true, this.logo = true});

  static const pageRows = 24;

  List<String> headers(OralReport report) => [
    'ت', 'اسم الطالب الثلاثي',
    if (report.summary || details)
      for (final field in report.fields) '${field.label}\n(${field.max})',
    if (!report.summary) 'المجموع\n(${report.fields.fold<int>(0, (a,b) => a+b.max)})',
    if (!report.summary && words) 'الدرجة كتابةً',
    if (notes) 'الملاحظات',
  ];

  List<String> rowValues(OralReport report, OralReportRow row, int index) => [
    '$index', row.name,
    if (report.summary || details) ...row.marks.map((v) => v?.toString() ?? ''),
    if (!report.summary) row.total?.toString() ?? '',
    if (!report.summary && words) row.total == null ? '' : oralNumberWords(row.total!),
    if (notes) row.notes,
  ];

  List<double> widths(OralReport report) => [
    5, 33,
    if (report.summary || details) for (final _ in report.fields) 12,
    if (!report.summary) 12,
    if (!report.summary && words) 20,
    if (notes) 18,
  ];

  String title(OralReport report) => report.summary
      ? 'الكشف الجامع للدرجات الشفوية'
      : 'كشف درجات الامتحان الشفوي — ${report.subject}';

  String description(OralReport report, int page, int count) =>
      '$exam | الصف: ${report.stage} | الشعبة: ${report.room} | صفحة $page من $count';

  String get signatures => 'مدرس المادة: $teacher       المدقق: $auditor';
  String get signature2 => 'اللجنة: $committee       مدير المدرسة: $principal';

  Future<Uint8List> _logo() async {
    final data = await rootBundle.load('assets/archive/ministry_logo.png');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  static String column(int zero) {
    var n = zero + 1;
    var s = '';
    while (n > 0) {
      n--;
      s = String.fromCharCode(65 + n % 26) + s;
      n ~/= 26;
    }
    return s;
  }

  Future<Uint8List> excel(List<OralReport> reports) async {
    final workbook = xls.Excel.createExcel();
    final emblem = logo ? await _logo() : null;
    final decoded = emblem == null ? null : img.decodeImage(emblem);
    final border = xls.Border(borderStyle: xls.BorderStyle.Thin,
      borderColorHex: xls.ExcelColor.fromHexString('FF555555'));
    final normal = xls.CellStyle(fontSize: 10,
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
      leftBorder: border, rightBorder: border, topBorder: border, bottomBorder: border);
    final head = xls.CellStyle(fontSize: 10, bold: true,
      horizontalAlign: xls.HorizontalAlign.Center, verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
      backgroundColorHex: xls.ExcelColor.fromHexString('FFE9EEF4'),
      leftBorder: border, rightBorder: border, topBorder: border, bottomBorder: border);
    final info = xls.CellStyle(fontSize: 11, bold: true,
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center, textWrapping: xls.TextWrapping.WrapText);
    var serial = 0;
    for (final report in reports) {
      final cols = headers(report);
      final preferred = widths(report);
      final landscape = cols.length > 7;
      final budget = landscape ? 125.0 : 86.0;
      final scale = budget / preferred.fold<double>(0, (a,b) => a+b);
      final colWidths = preferred.map((v) => v * scale).toList();
      final rowsPerPage = landscape ? 16 : pageRows;
      final pages = (report.rows.length / rowsPerPage).ceil();
      for (var p = 0; p < pages; p++) {
        serial++;
        final sheetName = 'كشف $serial';
        if (serial == 1) workbook.rename('Sheet1', sheetName);
        final sheet = workbook[sheetName];
        sheet.isRTL = true;
        sheet.pageSetup = xls.PageSetup(orientation: landscape ?
          xls.PageOrientation.landscape : xls.PageOrientation.portrait,
          paperSize: xls.PaperSize.a4, fitToPage: true, fitToWidth: 1, fitToHeight: 1);
        sheet.pageMargins = xls.PageMargins(left: 0.14, right: 0.14,
          top: 0.22, bottom: 0.22, header: 0.10, footer: 0.10);
        xls.CellIndex at(int r, int c) =>
            xls.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r);
        void put(int r, int c, String value, xls.CellStyle style) {
          final cell = sheet.cell(at(r,c));
          cell.value = xls.TextCellValue(value);
          cell.cellStyle = style;
        }
        void span(int r, String value, double h) {
          sheet.merge(at(r,0), at(r,cols.length-1));
          put(r,0,value,info);
          sheet.setRowHeight(r,h);
        }
        for (var c=0;c<cols.length;c++) {
          sheet.setColumnWidth(c,colWidths[c]);
        }
        span(0,'جمهورية العراق — وزارة التربية',21);
        var start = 1;
        if (emblem != null && decoded != null) {
          span(start,'',45);
          final size = 52.0;
          final ratio = decoded.width / decoded.height;
          final w = (ratio >= 1 ? size : size*ratio).round().clamp(1,52).toInt();
          final h = (ratio <= 1 ? size : size/ratio).round().clamp(1,52).toInt();
          final edges = <double>[0];
          for (final cw in colWidths) { edges.add(edges.last + cw*7+5); }
          final x = (edges.last-w)/2;
          var c=0;
          while (c < cols.length-1 && edges[c+1] <= x) { c++; }
          sheet.addImage(xls.ExcelImage(imageBytes: emblem, imageType: xls.ExcelImageType.png,
            anchor: xls.ImageAnchor.fromPixels(column:c,row:start,widthPixels:w,heightPixels:h,
              colOffsetPixels:(x-edges[c]).round(),rowOffsetPixels:3)));
          start++;
        }
        span(start++,school,19);
        span(start++,'العام الدراسي: $year',19);
        span(start++,title(report),24);
        span(start++,description(report,p+1,pages),22);
        for (var c=0;c<cols.length;c++) { put(start,c,cols[c],head); }
        sheet.setRowHeight(start++,30);
        final from=p*rowsPerPage;
        final chunk=report.rows.skip(from).take(rowsPerPage).toList();
        final count = report.summary || details ? report.fields.length : 1;
        for (var c=0;c<count;c++) {
          final max = report.summary || details ? report.fields[c].max : report.fields.fold<int>(0,(a,b)=>a+b.max);
          final letter=column(c+2);
          sheet.addDataValidation('$letter${start+1}:$letter${start+chunk.length}',
            xls.DataValidation.wholeNumber(xls.DataValidationOperator.between,0,max));
        }
        for (var i=0;i<chunk.length;i++) {
          final row=chunk[i], rr=start+i;
          final vals=rowValues(report,row,from+i+1);
          for(var c=0;c<vals.length;c++) {
            put(rr,c,vals[c],normal);
            if(c==0 || (c>=2 && c<2+(report.summary || details ? report.fields.length : 0))) {
              final number=int.tryParse(vals[c]);
              if(number!=null) sheet.cell(at(rr,c)).value=xls.IntCellValue(number);
            }
          }
          if(!report.summary) {
            final c=2+(details ? report.fields.length : 0);
            final cell=sheet.cell(at(rr,c));
            if(details) {
              final range='C${rr+1}:${column(c-1)}${rr+1}';
              cell.value=xls.FormulaCellValue('IF(COUNT($range)=${report.fields.length},SUM($range),"")',
                cachedValue:row.total==null?null:xls.IntCellValue(row.total!));
            } else if(row.total!=null) {
              cell.value=xls.IntCellValue(row.total!);
            }
          }
          if (!report.summary && words) {
            final c=2+(details ? report.fields.length : 0);
            final totalRef='${column(c)}${rr+1}';
            final choices=List.generate(report.fields.fold<int>(0,(a,b)=>a+b.max)+1,
              (i)=>'"${oralNumberWords(i)}"').join(',');
            sheet.cell(at(rr,c+1)).value=xls.FormulaCellValue(
              'IF($totalRef="","",IFERROR(CHOOSE($totalRef+1,$choices),""))',
              cachedValue:row.total==null?null:xls.TextCellValue(oralNumberWords(row.total!)));
          }
          sheet.setRowHeight(rr,landscape?19:24);
        }
        start+=chunk.length;
        span(start++,signatures,23);
        span(start,signature2,23);
      }
    }
    final result=workbook.encode();
    if(result==null || result.isEmpty) throw StateError('تعذر إنشاء ملف Excel.');
    return Uint8List.fromList(result);
  }

  Future<pw.Font> _font() async {
    final dir=await getTemporaryDirectory();
    final file=File('${dir.path}/NotoNaskhArabic-EMIS.ttf');
    if(await file.exists() && await file.length()>10000) {
      return pw.Font.ttf(ByteData.sublistView(await file.readAsBytes()));
    }
    final response=await http.get(Uri.parse(
      'https://raw.githubusercontent.com/google/fonts/main/ofl/notonaskharabic/NotoNaskhArabic%5Bwght%5D.ttf',
    )).timeout(const Duration(seconds:30));
    if(response.statusCode!=200 || response.bodyBytes.length<10000) {
      throw StateError('تعذر تحميل خط العربية اللازم لإنشاء PDF.');
    }
    await file.writeAsBytes(response.bodyBytes,flush:true);
    return pw.Font.ttf(ByteData.sublistView(response.bodyBytes));
  }

  Future<Uint8List> pdfBytes(List<OralReport> reports) async {
    final font=await _font();
    final image=logo ? pw.MemoryImage(await _logo()) : null;
    final document=pw.Document();
    for(final report in reports) {
      final cols=headers(report);
      final landscape=cols.length>7;
      final perPage=landscape?16:24;
      final pages=(report.rows.length/perPage).ceil();
      final rowStyle=pw.TextStyle(font:font,fontSize:landscape?9:10);
      final info=pw.TextStyle(font:font,fontSize:12,fontWeight:pw.FontWeight.bold);
      for(var p=0;p<pages;p++) {
        final pageIndex=p;
        final from=p*perPage;
        final chunk=report.rows.skip(from).take(perPage).toList();
        final rows=<List<String>>[cols,
          for(var i=0;i<chunk.length;i++) rowValues(report,chunk[i],from+i+1)];
        final w=widths(report).reversed.toList();
        document.addPage(pw.Page(
          pageFormat:landscape?pdf.PdfPageFormat.a4.landscape:pdf.PdfPageFormat.a4,
          margin:const pw.EdgeInsets.fromLTRB(13,16,13,16),
          theme:pw.ThemeData.withFont(base:font,bold:font),
          build:(_)=>pw.Directionality(textDirection:pw.TextDirection.rtl,
            child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
              pw.Text('جمهورية العراق — وزارة التربية',style:info,textAlign:pw.TextAlign.center),
              if(image!=null) pw.Center(child:pw.Image(image,width:42,height:42,fit:pw.BoxFit.contain)),
              pw.Text(school,style:info,textAlign:pw.TextAlign.center),
              pw.Text('العام الدراسي: $year',style:rowStyle,textAlign:pw.TextAlign.center),
              pw.Text(title(report),style:info,textAlign:pw.TextAlign.center),
              pw.Text(description(report,pageIndex+1,pages),style:rowStyle,textAlign:pw.TextAlign.center),
              pw.SizedBox(height:6),
              pw.Table(border:pw.TableBorder.all(width:.45),
                columnWidths:{for(var c=0;c<w.length;c++) c:pw.FlexColumnWidth(w[c])},
                children:[
                  for(var i=0;i<rows.length;i++) pw.TableRow(
                    decoration:i==0?const pw.BoxDecoration(color:pdf.PdfColors.grey200):null,
                    children:[
                      for(final value in rows[i].reversed) pw.Container(
                        constraints:pw.BoxConstraints(minHeight:i==0?30:landscape?17:23),
                        alignment:pw.Alignment.center,
                        padding:const pw.EdgeInsets.symmetric(horizontal:2,vertical:2),
                        child:pw.FittedBox(fit:pw.BoxFit.scaleDown,
                          child:pw.Text(value,style:rowStyle,textAlign:pw.TextAlign.center,
                            softWrap:false))),
                    ]),
                ]),
              pw.SizedBox(height:8),
              pw.Text(signatures,style:rowStyle,textAlign:pw.TextAlign.center),
              pw.SizedBox(height:4),
              pw.Text(signature2,style:info,textAlign:pw.TextAlign.center),
              pw.Text('التواقيع والختم',style:rowStyle,textAlign:pw.TextAlign.center),
            ])),
        ));
      }
    }
    return document.save();
  }
}
