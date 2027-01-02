import 'emis_performance_engine.dart';
import 'dart:typed_data';
import 'package:excel_community/excel_community.dart' as xls;
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;
import 'emis_file_storage.dart';
import 'excel_a4_layout.dart';

/// Each table has a heading, column labels and plain text cells; no external
/// libraries, web views or network requests are needed to export the timetable.
class TimetableTable {
  final String title;
  final List<String> headers;
  final List<List<String>> rows;
  const TimetableTable(this.title,this.headers,this.rows);
}

class TimetableExport {
  final String school,year,principal;
  final bool logo;
  final int border, fontSize;
  const TimetableExport({required this.school,required this.year,
    this.principal='',this.logo=true,this.border=1,this.fontSize=11});

  Future<Uint8List> excel(List<TimetableTable> tables) async{
    final emblem=logo?await rootBundle.load('assets/archive/ministry_logo.png'):null;
    return EmisPerformanceEngine.run(_excelJob, (exporter: this, tables: tables, emblem: emblem));
  }

  static Uint8List _excelJob(({TimetableExport exporter, List<TimetableTable> tables, ByteData? emblem}) job) =>
      job.exporter._buildExcel(job.tables, job.emblem);

  Uint8List _buildExcel(List<TimetableTable> tables, ByteData? emblem) {
    final book=xls.Excel.createExcel();
    final b=xls.Border(borderStyle:border==3?xls.BorderStyle.Thick:
      border==2?xls.BorderStyle.Medium:xls.BorderStyle.Thin,
      borderColorHex:xls.ExcelColor.fromHexString('FF475569'));
    final style=xls.CellStyle(fontSize:fontSize,bold:true,fontFamily: 'Cairo',
      horizontalAlign:xls.HorizontalAlign.Center,verticalAlign:xls.VerticalAlign.Center,
      textWrapping:xls.TextWrapping.WrapText,leftBorder:b,rightBorder:b,topBorder:b,bottomBorder:b);
    final heading=xls.CellStyle(fontSize:fontSize,bold:true,fontFamily: 'Cairo',
      horizontalAlign:xls.HorizontalAlign.Center,verticalAlign:xls.VerticalAlign.Center,
      textWrapping:xls.TextWrapping.WrapText,backgroundColorHex:xls.ExcelColor.fromHexString('FFE0EBF5'),
      leftBorder:b,rightBorder:b,topBorder:b,bottomBorder:b);
    var index=0;
    for(final table in tables){
      final panels=ExcelA4Layout.panels([for(var i=0;i<table.headers.length;i++) i==0?14.0:24.0],true,identityCount:1);
      for(final panel in panels){
        final name='جدول ${++index}';
        if(index==1) book.rename('Sheet1',name);
        final sheet=book[name];
        final widths=ExcelA4Layout.fit([for(final i in panel) i==0?1.0:2.0],true);
        ExcelA4Layout.apply(sheet,widths,true);
        xls.CellIndex at(int r,int c)=>xls.CellIndex.indexByColumnRow(columnIndex:c,rowIndex:r);
        void put(int r,int c,String value,xls.CellStyle s){
          final cell=sheet.cell(at(r,c));cell.value=xls.TextCellValue(value);cell.cellStyle=s;
        }
        void span(int r,String value,double h){
          if(panel.length>1) sheet.merge(at(r,0),at(r,panel.length-1));
          put(r,0,value,heading);sheet.setRowHeight(r,h);
        }
        span(0,'جمهورية العراق — وزارة التربية',22);
        var r=1;
        if(emblem!=null){
          span(r,'',35);
          sheet.addImage(xls.ExcelImage(imageBytes:emblem.buffer.asUint8List(emblem.offsetInBytes,emblem.lengthInBytes),
            imageType:xls.ExcelImageType.png,anchor:xls.ImageAnchor.fromPixels(
              column:0,row:r,widthPixels:42,heightPixels:42,colOffsetPixels:4,rowOffsetPixels:2)));
          r++;
        }
        span(r++,school,22);span(r++,'$year — ${table.title}',26);
        for(var c=0;c<panel.length;c++){put(r,c,table.headers[panel[c]],heading);}
        sheet.setRowHeight(r++,35);
        for(final row in table.rows){
          final values=[for(final c in panel) row[c]];
          for(var c=0;c<values.length;c++){put(r,c,values[c],c==0?heading:style);}
          sheet.setRowHeight(r++,ExcelA4Layout.rowHeight(values,widths,fontSize:fontSize.toDouble(),minimum:32));
        }
        span(r,'مدير المدرسة: $principal',24);
      }
    }
    final bytes=book.encode();
    if(bytes==null||bytes.isEmpty) throw StateError('تعذر إنشاء Excel');
    return EmisFileStorage.ensureRtlWorkbook(bytes);
  }

  Future<Uint8List> pdfBytes(List<TimetableTable> tables) async{
    final fontBytes=await EmisFileStorage.arabicPdfFontBytes();
    final data=logo?await rootBundle.load('assets/archive/ministry_logo.png'):null;
    return EmisPerformanceEngine.run(_pdfJob, (exporter: this, tables: tables, fontBytes: fontBytes, data: data));
  }

  static Future<Uint8List> _pdfJob(({TimetableExport exporter, List<TimetableTable> tables, Uint8List fontBytes, ByteData? data}) job) =>
      job.exporter._buildPdf(job.tables, job.fontBytes, job.data);

  Future<Uint8List> _buildPdf(List<TimetableTable> tables, Uint8List fontBytes, ByteData? data) async {
    final font=pw.Font.ttf(ByteData.sublistView(fontBytes));
    final image=data==null?null:pw.MemoryImage(data.buffer.asUint8List(data.offsetInBytes,data.lengthInBytes));
    final doc=pw.Document();
    for(final table in tables){
      // A4 landscape panels keep long school-wide reports legible.
      for(var c=1;c<table.headers.length;c+=5){
        final columns=[0,for(var i=c;i<table.headers.length&&i<c+5;i++) i];
        for(var start=0;start<table.rows.length;start+=10){
          final rows=[table.headers,...table.rows.skip(start).take(10)];
          doc.addPage(pw.Page(pageFormat:pdf.PdfPageFormat.a4.landscape,
            margin:const pw.EdgeInsets.all(14),theme:pw.ThemeData.withFont(base:font,bold:font),
            build:(_)=>pw.Directionality(textDirection:pw.TextDirection.rtl,child:pw.Column(
              crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
                pw.Center(child:pw.Text('جمهورية العراق — وزارة التربية')),
                if(image!=null)pw.Center(child:pw.Image(image,width:32,height:32,fit:pw.BoxFit.contain)),
                pw.Center(child:pw.Text(school,style:pw.TextStyle(font:font,fontSize:14))),
                pw.Center(child:pw.Text('$year — ${table.title}')),
                pw.SizedBox(height:8),
                pw.Table(border:pw.TableBorder.all(width:border*.5),
                  children:[for(var r=0;r<rows.length;r++) pw.TableRow(
                    decoration:r==0?const pw.BoxDecoration(color:pdf.PdfColors.grey200):null,
                    children:[for(final col in columns.reversed) pw.Container(
                      height:34,padding:const pw.EdgeInsets.all(3),alignment:pw.Alignment.center,
                      child:pw.FittedBox(fit:pw.BoxFit.scaleDown,child:pw.Text(rows[r][col],
                        textAlign:pw.TextAlign.center,textDirection:pw.TextDirection.rtl,
                        style:pw.TextStyle(font:font,fontSize:fontSize.toDouble()))))])]),
                pw.SizedBox(height:12),pw.Text('مدير المدرسة: $principal'),
              ]))));
        }
      }
    }
    return doc.save();
  }
}
