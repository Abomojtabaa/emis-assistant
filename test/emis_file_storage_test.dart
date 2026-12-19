import 'package:flutter_test/flutter_test.dart';
import '../lib/emis_file_storage.dart';

void main() {
  test('duplicate suffix always precedes extension', () {
    expect(EmisFileStorage.normalizeFileName('test3.xlsx (1)'), 'test3(1).xlsx');
    expect(EmisFileStorage.normalizeFileName('report.pdf (2)'), 'report(2).pdf');
    expect(EmisFileStorage.normalizeFileName('report (2).pdf'), 'report(2).pdf');
    expect(EmisFileStorage.normalizeFileName('report.pdf (2).pdf'), 'report(2).pdf');
    expect(EmisFileStorage.normalizeFileName('كشف الدرجات.xlsx (12)'), 'كشف الدرجات(12).xlsx');
    expect(EmisFileStorage.normalizeFileName('report(2).pdf'), 'report(2).pdf');
    expect(EmisFileStorage.normalizeFileName('report.v2.pdf'), 'report.v2.pdf');
    expect(EmisFileStorage.normalizeFileName('file.png (1)'), 'file(1).png');
  });
}
