import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:iraq_emis/emis_performance_engine.dart';
import 'package:excel_community/excel_community.dart' as xls;

int twice(int value) => value * 2;
int fail(int value) => throw StateError('test');

void main() {
  test('segmentation preserves size and alpha', () async {
    final image = img.Image(width: 2, height: 1);
    image.setPixelRgb(0, 0, 100, 120, 140);
    image.setPixelRgb(1, 0, 100, 120, 140);
    final prepared = await EmisPerformanceEngine.run(EmisPerformanceEngine.prepareSegmentation, Uint8List.fromList(img.encodePng(image)));
    final result = await EmisPerformanceEngine.run(EmisPerformanceEngine.applySegmentation,
      (source: prepared.source, confidences: <double>[0, 1]));
    final decoded = img.decodePng(result)!;
    expect(decoded.width, 2);
    expect(decoded.getPixel(0, 0).a, 0);
    expect(decoded.getPixel(1, 0).a, 255);
  });
  test('large JSON decoded without changing values', () async {
    final data = List.generate(4000, (i) => {'id': i, 'name': 'test'});
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(data)));
    expect(await EmisPerformanceEngine.decodeJson(bytes), data);
  });
  test('worker releases permit after failure', () async {
    await expectLater(EmisPerformanceEngine.run(fail, 1), throwsA(anything));
    expect(await Future.wait(List.generate(8,
      (i) => EmisPerformanceEngine.run(twice, i))), List.generate(8, (i) => i * 2));
  });
  test('Excel encoding on worker preserves workbook', () async {
    final book = xls.Excel.createExcel();
    book['Sheet1'].cell(xls.CellIndex.indexByString('A1')).value = xls.TextCellValue('test');
    final bytes = await EmisPerformanceEngine.run(EmisPerformanceEngine.encodeWorkbook, book);
    expect(bytes, isNotNull);
    expect(xls.Excel.decodeBytes(bytes!)['Sheet1'].cell(xls.CellIndex.indexByString('A1')).value.toString(), contains('test'));
  });
}
