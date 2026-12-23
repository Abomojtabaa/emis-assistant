import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import '../lib/emis_file_storage.dart';

void main() {
  test('generated files reject empty data and verify exact saved bytes', () async {
    final dir = await Directory.systemTemp.createTemp('emis-storage-test-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/fixture.pdf');
    await expectLater(EmisFileStorage.writeGeneratedFile(file, []), throwsStateError);
    expect(await file.exists(), isFalse);
    await EmisFileStorage.writeGeneratedFile(file, [1,2,3]);
    expect(await file.readAsBytes(), [1,2,3]);
  });
  test('font cache accepts SFNT headers, rejects HTML or short responses', () {
    final font = Uint8List(11000);
    font[1] = 1;
    expect(EmisFileStorage.validArabicFontBytes(font), isTrue);
    final html = Uint8List(11000)..setRange(0, 5, '<html'.codeUnits);
    expect(EmisFileStorage.validArabicFontBytes(html), isFalse);
    expect(EmisFileStorage.validArabicFontBytes([0,1,0,0]), isFalse);
  });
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
