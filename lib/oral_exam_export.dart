import 'dart:io';
import 'dart:typed_data';
import 'package:excel_community/excel_community.dart' as xls;
import 'package:flutter/services.dart';
import 'emis_http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;

import 'oral_exam_models.dart';
import 'emis_file_storage.dart';
import 'excel_a4_layout.dart';

class OralExamExport {
  final String school, year, principal, exam, teacher, auditor, committee;
  final bool details, words, notes, logo;
  const OralExamExport({required this.school, required this.year,
    required this.principal, required this.exam, this.teacher = '',
    this.auditor = '', this.committee = '', this.details = true,
    this.words = true, this.notes = true, this.logo = true});

  static const sideMargin = 12.0;
  static const verticalMargin = 15.0;
  static const tableHeaderHeight = 32.0;
  double get headerHeight => logo ? 108.0 : 78.0;
  static const footerHeight = 77.0;
  double pageWidth(bool landscape) => landscape ? 841.89 : 595.28;
  double pageHeight(bool landscape) => landscape ? 595.28 : 841.89;

  List<String> headers(OralReport report) => [
    'ت', 'اسم الطالب الثلاثي',
    if (report.summary || details)
      for (final field in report.fields) oralFieldHeading(field),
    if (!report.summary) oralFieldHeading(OralField('المجموع',oralMaximum(report.fields)??0)),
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

  // Minimum physical column widths in points.
  List<double> widths(OralReport report) => [
    20, 155,
    if (report.summary || details) for (final _ in report.fields) 45,
    if (!report.summary) 48,
    if (!report.summary && words) 78,
    if (notes) 70,
  ];

  bool landscapeFor(OralReport report) =>
      widths(report).fold<double>(0,(a,b)=>a+b) > pageWidth(false)-2*sideMargin-8;

  List<double> physicalWidths(OralReport report) {
    final minimum=widths(report);
    final landscape=landscapeFor(report);
    final scale=(pageWidth(landscape)-2*sideMargin-8)/
        minimum.fold<double>(0,(a,b)=>a+b);
    return minimum.map((w)=>w*scale).toList();
  }

  double rowHeight(OralReportRow row) =>
      (row.name.length>38 || (notes && row.notes.length>32)) ? 32 : 24;

  /// Pack rows using the space actually reserved for the header and signatures.
  List<List<OralReportRow>> paginate(OralReport report) {
    final capacity=pageHeight(landscapeFor(report))-2*verticalMargin
        -headerHeight-tableHeaderHeight-footerHeight-14;
    final result=<List<OralReportRow>>[];
    var current=<OralReportRow>[];
    var used=0.0;
    for(final row in report.rows) {
      final h=rowHeight(row);
      if(current.isNotEmpty && used+h>capacity) {
        result.add(current);
        current=<OralReportRow>[];
        used=0;
      }
      current.add(row);
      used+=h;
    }
    if(current.isNotEmpty) result.add(current);
    return result;
  }

  String title(OralReport report) => report.summary
      ? 'الكشف الجامع للدرجات الشفوية'
      : 'كشف درجات الامتحان الشفوي — ${report.subject}';

  String description(OralReport report, int page, int count) =>
      '$exam | الصف: ${report.stage} | الشعبة: ${report.room} | صفحة $page من $count';

  List<String> get signatureLabels => [
    'مدرس المادة\n$teacher\nالتوقيع: ................',
    'المدقق\n$auditor\nالتوقيع: ................',
    'مدير المدرسة\n$principal\nالتوقيع والختم',
  ];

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
    final normal = xls.CellStyle(fontSize: 12, bold: true, fontFamily: 'Arial',
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
      leftBorder: border, rightBorder: border, topBorder: border, bottomBorder: border);
    final nameStyle = xls.CellStyle(fontSize: 12, bold: true, fontFamily: 'Arial',
      horizontalAlign: xls.HorizontalAlign.Right,
      verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
      leftBorder: border, rightBorder: border, topBorder: border, bottomBorder: border);
    final head = xls.CellStyle(fontSize: 12, bold: true, fontFamily: 'Arial',
      horizontalAlign: xls.HorizontalAlign.Center, verticalAlign: xls.VerticalAlign.Center,
      textWrapping: xls.TextWrapping.WrapText,
      backgroundColorHex: xls.ExcelColor.fromHexString('FFE9EEF4'),
      leftBorder: border, rightBorder: border, topBorder: border, bottomBorder: border);
    final info = xls.CellStyle(fontSize: 12, bold: true, fontFamily: 'Arial',
      horizontalAlign: xls.HorizontalAlign.Center,
      verticalAlign: xls.VerticalAlign.Center, textWrapping: xls.TextWrapping.WrapText);
    var serial = 0;
    for (final report in reports) {
      final cols = headers(report);
      final landscape = landscapeFor(report);
      final colWidths = ExcelA4Layout.fit(widths(report),landscape,margin:sideMargin/72);
      // Excel pagination uses the new bold font; PDF pagination remains unchanged.
      final capacity=pageHeight(landscape)-2*verticalMargin-headerHeight-42-footerHeight-24;
      final chunks=<List<OralReportRow>>[];
      var pending=<OralReportRow>[];
      var used=0.0;
      for(final row in report.rows) {
        final h=ExcelA4Layout.rowHeight(rowValues(report,row,report.rows.length),colWidths,minimum:29);
        if(pending.isNotEmpty&&used+h>capacity) {chunks.add(pending);pending=<OralReportRow>[];used=0;}
        pending.add(row);used+=h;
      }
      if(pending.isNotEmpty) chunks.add(pending);
      final pages = chunks.length;
      var from=0;
      for (var p = 0; p < pages; p++) {
        serial++;
        final sheetName = 'كشف $serial';
        if (serial == 1) workbook.rename('Sheet1', sheetName);
        final sheet = workbook[sheetName];
        sheet.isRTL = true;
        sheet.pageSetup = xls.PageSetup(orientation: landscape ?
          xls.PageOrientation.landscape : xls.PageOrientation.portrait,
          paperSize: xls.PaperSize.a4, fitToPage: false, fitToWidth: 1, fitToHeight: 0);
        sheet.pageMargins = xls.PageMargins(left: sideMargin/72, right: sideMargin/72,
          top: verticalMargin/72, bottom: verticalMargin/72, header: 0.10, footer: 0.10);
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
        span(0,'جمهورية العراق — وزارة التربية',17);
        var start = 1;
        if (emblem != null && decoded != null) {
          span(start,'',30);
          final size = 35.0;
          final ratio = decoded.width / decoded.height;
          final w = (ratio >= 1 ? size : size*ratio).round().clamp(1,52).toInt();
          final h = (ratio <= 1 ? size : size/ratio).round().clamp(1,52).toInt();
          final edges = <double>[0];
          for (final cw in colWidths) { edges.add(edges.last + ExcelA4Layout.columnPixels(cw)); }
          final x = (edges.last-w)/2;
          var c=0;
          while (c < cols.length-1 && edges[c+1] <= x) { c++; }
          sheet.addImage(xls.ExcelImage(imageBytes: emblem, imageType: xls.ExcelImageType.png,
            anchor: xls.ImageAnchor.fromPixels(column:c,row:start,widthPixels:w,heightPixels:h,
              colOffsetPixels:(x-edges[c]).round(),rowOffsetPixels:3)));
          start++;
        }
        span(start++,school,16);
        span(start++,'العام الدراسي: \u200E${oralAcademicYear(year)}\u200E',14);
        span(start++,title(report),17);
        span(start++,description(report,p+1,pages),14);
        for (var c=0;c<cols.length;c++) { put(start,c,cols[c],head); }
        sheet.setRowHeight(start++,42);
        final chunk=chunks[p];
        final count = report.summary || details ? report.fields.length : 1;
        for (var c=0;c<count;c++) {
          final max = report.summary || details ? report.fields[c].max : oralMaximum(report.fields)??0;
          if(max<=0) continue;
          final letter=column(c+2);
          sheet.addDataValidation('$letter${start+1}:$letter${start+chunk.length}',
            xls.DataValidation.wholeNumber(xls.DataValidationOperator.between,0,max));
        }
        for (var i=0;i<chunk.length;i++) {
          final row=chunk[i], rr=start+i;
          final vals=rowValues(report,row,from+i+1);
          for(var c=0;c<vals.length;c++) {
            put(rr,c,vals[c],c==1?nameStyle:normal);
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
            final choices=List.generate((oralMaximum(report.fields)??100)+1,
              (i)=>'"${oralNumberWords(i)}"').join(',');
            sheet.cell(at(rr,c+1)).value=xls.FormulaCellValue(
              'IF($totalRef="","",IFERROR(CHOOSE($totalRef+1,$choices),""))',
              cachedValue:row.total==null?null:xls.TextCellValue(oralNumberWords(row.total!)));
          }
          sheet.setRowHeight(rr,ExcelA4Layout.rowHeight(vals,colWidths,minimum:29));
        }
        from+=chunk.length;
        start+=chunk.length;
        if(cols.length<5) {
          // Very narrow reports cannot contain three readable merged boxes.
          // Keep the same footer budget and use full-width signature lines.
          for(final label in signatureLabels) {
            span(start++,label.split('\n').where((v)=>v.isNotEmpty).join(' — '),19);
          }
        } else {
          final first=(cols.length/3).floor();
          final second=(cols.length*2/3).floor();
          final groups=[0,first,second,cols.length];
          for(var i=0;i<3;i++){
            final left=groups[i],right=groups[i+1]-1;
            if(right>left) sheet.merge(at(start,left),at(start,right));
            put(start,left,signatureLabels[i],info);
          }
          sheet.setRowHeight(start++,57);
        }
        span(start,'أعضاء اللجنة: $committee',20);
      }
    }
    final result=workbook.encode();
    if(result==null || result.isEmpty) throw StateError('تعذر إنشاء ملف Excel.');
    return EmisFileStorage.ensureRtlWorkbook(result);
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
      final landscape=landscapeFor(report);
      final chunks=paginate(report);
      final pages=chunks.length;
      final rowStyle=pw.TextStyle(font:font,fontSize:11);
      final headerStyle=pw.TextStyle(font:font,fontSize:10);
      final info=pw.TextStyle(font:font,fontSize:12,fontWeight:pw.FontWeight.bold);
      final w=physicalWidths(report).reversed.toList();
      var from=0;
      for(var p=0;p<pages;p++) {
        final pageIndex=p;
        final chunk=chunks[p];
        final first=from;
        from+=chunk.length;
        final rows=<List<String>>[cols,
          for(var i=0;i<chunk.length;i++) rowValues(report,chunk[i],first+i+1)];
        pw.Widget line(String value,double height,pw.TextStyle style) =>
          pw.SizedBox(height:height,child:pw.Center(child:pw.FittedBox(
            fit:pw.BoxFit.scaleDown,child:pw.Text(value,style:style,textAlign:pw.TextAlign.center,
              textDirection:pw.TextDirection.rtl))));
        pw.Widget signature(String label) => pw.Expanded(child:pw.Padding(
          padding:const pw.EdgeInsets.symmetric(horizontal:4),
          child:pw.Column(children:[
            for(final part in label.split('\n')) line(part,16,rowStyle),
          ])));
        document.addPage(pw.Page(
          pageFormat:landscape?pdf.PdfPageFormat.a4.landscape:pdf.PdfPageFormat.a4,
          margin:const pw.EdgeInsets.fromLTRB(sideMargin,verticalMargin,sideMargin,verticalMargin),
          theme:pw.ThemeData.withFont(base:font,bold:font),
          build:(_)=>pw.Directionality(textDirection:pw.TextDirection.rtl,
            child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
              line('جمهورية العراق — وزارة التربية',17,info),
              if(image!=null) pw.Center(child:pw.Image(image,width:30,height:30,fit:pw.BoxFit.contain)),
              line(school,16,info),
              pw.SizedBox(height:14,child:pw.Row(
                mainAxisAlignment:pw.MainAxisAlignment.center,
                children:[
                  pw.Text('العام الدراسي: ',style:headerStyle),
                  pw.Text(oralAcademicYear(year),style:headerStyle,textDirection:pw.TextDirection.ltr),
                ])),
              line(title(report),17,info),
              line(description(report,pageIndex+1,pages),14,headerStyle),
              pw.Table(border:pw.TableBorder.all(width:.5),
                columnWidths:{for(var c=0;c<w.length;c++) c:pw.FixedColumnWidth(w[c])},
                children:[
                  for(var i=0;i<rows.length;i++) pw.TableRow(
                    decoration:i==0?const pw.BoxDecoration(color:pdf.PdfColors.grey200):null,
                    children:[
                      for(var c=rows[i].length-1;c>=0;c--) pw.Container(
                        height:i==0?tableHeaderHeight:rowHeight(chunk[i-1]),
                        alignment:c==1&&i>0?pw.Alignment.centerRight:pw.Alignment.center,
                        padding:const pw.EdgeInsets.symmetric(horizontal:3,vertical:2),
                        child:pw.FittedBox(fit:pw.BoxFit.scaleDown,
                          alignment:c==1&&i>0?pw.Alignment.centerRight:pw.Alignment.center,
                          child:pw.Text(rows[i][c],style:i==0?headerStyle:rowStyle,
                            textAlign:c==1&&i>0?pw.TextAlign.right:pw.TextAlign.center,
                            softWrap:false))),
                    ]),
                ]),
              pw.Spacer(),
              pw.Directionality(textDirection:pw.TextDirection.ltr,
                child:pw.Row(children:[for(final label in signatureLabels.reversed) signature(label)])),
              pw.SizedBox(height:5),
              line('أعضاء اللجنة: $committee',20,rowStyle),
            ])),
        ));
      }
    }
    return document.save();
  }
}
