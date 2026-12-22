import 'package:flutter_test/flutter_test.dart';
import '../lib/excel_a4_layout.dart';

void main() {
  for (final landscape in [false,true]) {
    test('A4 total width stays fixed for every column count: $landscape', () {
      final budget=ExcelA4Layout.availablePixels(landscape);
      for(final count in [2,3,4,6,10,14,20]) {
        final widths=ExcelA4Layout.fit(List<double>.generate(count,(i)=>i==0?5:16),landscape);
        expect(widths.length,count);
        expect(widths.map(ExcelA4Layout.columnPixels).fold<int>(0,(a,b)=>a+b),budget);
        expect(budget*0.75,lessThanOrEqualTo(ExcelA4Layout.pageWidth(landscape)-2*ExcelA4Layout.sideMargin*72));
      }
    });
    test('large export preserves every field and repeats identity: $landscape', () {
      final weights=[5.0,32.0,...List<double>.filled(70,16)];
      final panels=ExcelA4Layout.panels(weights,landscape);
      expect(panels.length,greaterThan(1));
      expect(panels.expand((p)=>p.skip(2)).toList(),List<int>.generate(70,(i)=>i+2));
      for(final panel in panels) {
        expect(panel.take(2).toList(),[0,1]);
        final widths=ExcelA4Layout.fit([for(final i in panel)weights[i]],landscape);
        expect(widths.map(ExcelA4Layout.columnPixels).fold<int>(0,(a,b)=>a+b),
          ExcelA4Layout.availablePixels(landscape));
      }
    });
  }
  test('14pt student names use their own row-height measurement', () {
    expect(ExcelA4Layout.studentNameFontSize, 14);
    final widths=ExcelA4Layout.fit([5,32,16],false);
    final values=['1',List.filled(12,'عبد الرحمن').join(' '),'قصير'];
    final old=ExcelA4Layout.rowHeight(values,widths);
    final larger=ExcelA4Layout.rowHeight(values,widths,studentNameColumns: const {1});
    expect(larger,greaterThan(old));
  });
  test('wrapped text increases row height without changing page width', () {
    final widths=ExcelA4Layout.fit([5,32,16],false);
    final short=ExcelA4Layout.rowHeight(['1','اسم','قصير'],widths);
    final long=ExcelA4Layout.rowHeight(['1','اسم',List.filled(20,'عنوان طويل').join(' ')],widths);
    expect(long,greaterThan(short));
    expect(ExcelA4Layout.photoSize(widths[2]),lessThanOrEqualTo(64));
  });
}
