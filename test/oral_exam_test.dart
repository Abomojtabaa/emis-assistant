import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iraq_emis/oral_exam_models.dart';
import 'package:iraq_emis/oral_exam_export.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('all twelve grade profiles have editable oral assessment presets', () {
    for(var profile=0;profile<oralProfiles.length;profile++){
      for(final subject in oralSubjects){
        final fields=oralPreset(profile,subject);
        expect(fields,isNotEmpty);
        expect(fields.every((f)=>f.max>0),isTrue);
        expect(fields.fold<int>(0,(a,b)=>a+b.max),lessThanOrEqualTo(100));
      }
    }
    expect(oralProfileFor('الخامس العلمي - المتميزين'),10);
    expect(oralProfileFor('السادس الابتدائي'),5);
    expect(oralProfileFor('الثالث المتوسط'),8);
    expect(oralProfileFor('غير محدد'),isNull);
    expect(oralMinisterial(11),isTrue);
    expect(oralMinisterial(10),isFalse);
  });

  test('compound names count as one component', () {
    expect(oralStudentName({
      'name':'عبد الله','fatherName':'حسن','grandFatherName':'علي',
      'surName':'العبادي',
    }), 'عبد الله حسن علي');
    expect(oralStudentName({'fullName':'زين العابدين حسن علي كريم'}),
      'زين العابدين حسن علي');
    expect(oralStudentName({'fullName':'فاطمة الزهراء أحمد حسين كريم'}),
      'فاطمة الزهراء أحمد حسين');
  });

  test('missing grade is different from zero', () {
    expect(const OralReportRow('طالب',[0,0],'').total,0);
    expect(const OralReportRow('طالب',[0,null],'').total,isNull);
    expect(const OralReportRow('طالب',[5,7],'').total,12);
    expect(oralNumberWords(0),'صفر');
    expect(oralNumberWords(30),'ثلاثون');
    expect(oralNumberWords(100),'مئة');
  });

  test('Excel emits A4 RTL sheets, formulas, validation and ministry image', () async {
    const exporter=OralExamExport(school:'مدرسة تجريبية',year:'2026-2027',
      principal:'عبد الله حسن علي',exam:'نصف السنة');
    final rows=List.generate(26,(i)=>const OralReportRow('عبد الله حسن علي',[3,4],''));
    final bytes=await exporter.excel([
      OralReport('الأول المتوسط','أ','اللغة العربية',
        const [OralField('القراءة',10),OralField('المحادثة',10)],rows),
    ]);
    final zip=ZipDecoder().decodeBytes(bytes);
    final sheets=zip.files.where((f)=>RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(f.name)).toList();
    expect(sheets.length,2);
    for(final file in sheets){
      final xml=utf8.decode(file.content);
      expect(xml,contains('rightToLeft="1"'));
      expect(xml,contains('paperSize="9"'));
      expect(xml,contains('SUM('));
      expect(xml,contains('CHOOSE('));
      expect(xml,contains('dataValidation'));
    }
    expect(zip.files.any((f)=>f.name.startsWith('xl/media/')),isTrue);
  });
}
