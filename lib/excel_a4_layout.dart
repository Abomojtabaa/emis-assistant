import 'dart:math' as math;
import 'package:excel_community/excel_community.dart' as xls;

/// Shared A4 geometry for editable Excel reports. Dimensions use points,
/// pixels at 96dpi, and stored OOXML character widths (7px digit width).
class ExcelA4Layout {
  ExcelA4Layout._();

  static const int studentNameFontSize = 14;
  static const sideMargin = 0.14;
  static const verticalMargin = 0.22;
  static const headerFooterMargin = 0.10;
  // Small printer/rounding allowance, not a variable content-dependent margin.
  static const safetyPoints = 8.0;

  static double pageWidth(bool landscape) => landscape ? 841.89 : 595.28;
  static double printableWidth(bool landscape, {double margin = sideMargin}) =>
      pageWidth(landscape) - 2 * margin * 72 - safetyPoints;
  static int columnPixels(double width) => math.max(1, (width * 7 + 0.5).floor());
  static int availablePixels(bool landscape, {double margin = sideMargin}) =>
      (printableWidth(landscape, margin: margin) / 0.75).floor();

  /// Distribute the same integer pixel budget for every column count.
  /// The last column absorbs rounding; never shrink the whole sheet.
  static List<double> fit(List<double> weights, bool landscape,
      {double margin = sideMargin}) {
    if (weights.isEmpty || weights.any((w) => !w.isFinite || w <= 0)) {
      throw ArgumentError('Invalid Excel column weights');
    }
    final budget = availablePixels(landscape, margin: margin);
    final total = weights.fold<double>(0, (a,b) => a+b);
    var remaining = budget;
    final pixels = <int>[];
    for (var i=0; i<weights.length; i++) {
      final n = i == weights.length-1 ? remaining :
          (budget * weights[i] / total).floor();
      if (n < 1) throw StateError('Too many columns for A4');
      pixels.add(n);
      remaining -= n;
    }
    return pixels.map((p) => p/7).toList(growable:false);
  }

  /// Wide data exports use additional tabs with repeated identity columns.
  /// Every requested data column appears once; identity fields repeat.
  static List<List<int>> panels(List<double> weights, bool landscape,
      {int identityCount = 2}) {
    if (weights.isEmpty || identityCount < 0 || identityCount > weights.length) {
      throw ArgumentError('Invalid identity column count');
    }
    final budget = availablePixels(landscape);
    final prefix = List<int>.generate(identityCount, (i)=>i);
    final prefixWeight = prefix.fold<double>(0,(sum,i)=>sum+weights[i]);
    final result = <List<int>>[];
    var current = [...prefix];
    var used = prefixWeight;
    for (var i=identityCount; i<weights.length; i++) {
      if (current.length > identityCount && (used+weights[i])*7 > budget) {
        result.add(current);
        current = [...prefix];
        used = prefixWeight;
      }
      current.add(i);
      used += weights[i];
    }
    if (current.isNotEmpty) result.add(current);
    return result;
  }

  static double weightFor(String label, int index) {
    if (label == 'ت') return 5;
    if (index == 1 || label.contains('الاسم الرباعي') || label == 'اسم الطالب') return 32;
    if (label.contains('الصورة')) return 12;
    if (label.contains('العنوان') || label.contains('ملاحظات') || label.contains('اسم الأم الثلاثي')) return 25;
    return label.length > 22 ? 22 : 16;
  }

  static void apply(xls.Sheet sheet, List<double> widths, bool landscape,
      {double margin = sideMargin}) {
    sheet.isRTL = true;
    sheet.pageSetup = xls.PageSetup(
      orientation: landscape ? xls.PageOrientation.landscape : xls.PageOrientation.portrait,
      paperSize: xls.PaperSize.a4, fitToPage: false, fitToWidth: 1, fitToHeight: 0,
    );
    sheet.pageMargins = xls.PageMargins(left: margin, right: margin,
      top: verticalMargin, bottom: verticalMargin,
      header: headerFooterMargin, footer: headerFooterMargin);
    for (var i=0; i<widths.length; i++) { sheet.setColumnWidth(i,widths[i]); }
  }

  static double rowHeight(List<String> values, List<double> widths,
      {double minimum = 29, double fontSize = 12,
      Set<int> studentNameColumns = const <int>{}}) {
    var height = minimum;
    for (var i=0; i<values.length; i++) {
      final size = studentNameColumns.contains(i) ? studentNameFontSize.toDouble() : fontSize;
      final capacity = math.max(1,(columnPixels(widths[i])*0.75/(size*0.72)).floor());
      final lines = values[i].split('\n').fold<int>(0,(n,line)=>
          n+math.max(1,(line.length/capacity).ceil()));
      height = math.max(height,lines*size*1.42+7);
    }
    return height.clamp(minimum,409.0).toDouble();
  }

  static int photoSize(double width) => math.min(64,math.max(1,columnPixels(width)-8));
}
