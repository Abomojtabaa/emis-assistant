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
        expect(fields.every((f)=>f.max>=0),isTrue);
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

  test('distinguished and gifted stage labels select the middle school preset', () {
    for(final stage in ['الأول متوسط (متميزون)','الأول المتوسط (متفوقون)',
      'أول متوسط','١ متوسط','الصف الأول متوسط']) {
      expect(oralProfileFor(stage),6);
    }
    expect(oralPreset(6,oralSubjects[1]).map((f)=>f.max).toList(),[5,5,5,5]);
    expect(oralAcademicYear('2027-2026'),'2026–2027');
    expect(oralAcademicYear('٢٠٢٦ / ٢٠٢٧'),'2026–2027');
  });

  test('independent father and grandfather fields are not fused into compounds', () {
    expect(oralStudentName({'name':'محمد','fatherName':'علي','grandFatherName':'حسن',
      'fathersGrandFatherName':'كريم'}),'محمد علي حسن');
    expect(oralStudentName({'name':'حسين','fatherName':'حسين','grandFatherName':'علي'}),
      'حسين حسين علي');
    expect(oralStudentName({'name':'ذو','fatherName':'الفقار','grandFatherName':'محمد',
      'fathersGrandFatherName':'حسن'}),'ذو الفقار محمد حسن');
    expect(oralStudentName({'name':'علي أكبر','fatherName':'حيدر','grandFatherName':'سالم'}),
      'علي أكبر حيدر سالم');
    expect(oralStudentName({'fullName':'محمد الجواد رائد حسن كريم'}),
      'محمد الجواد رائد حسن');
    expect(oralPrincipalName({'principalFirstName':'محمد','principalFatherName':'علي',
      'principalGrandfatherName':'حسن'}),'محمد علي حسن');
  });

  test('117 students across three sections fit six portrait pages without loss', () {
    const exporter=OralExamExport(school:'مدرسة',year:'2026-2027',
      principal:'مدير المدرسة',exam:'نصف السنة',words:false);
    const withWords=OralExamExport(school:'مدرسة',year:'2026-2027',
      principal:'مدير المدرسة',exam:'نصف السنة',words:true);
    var pages=0;
    for(final count in [40,40,37]) {
      final rows=List.generate(count,(i)=>OralReportRow('طالب تجريبي $i',[null,null,null,null],''));
      final report=OralReport('الأول متوسط (متميزون)','أ',oralSubjects[1],
        oralPreset(6,oralSubjects[1]),rows);
      expect(exporter.landscapeFor(report),isFalse);
      expect(withWords.landscapeFor(report),isFalse);
      final chunks=exporter.paginate(report);
      expect(chunks.length,2);
      expect(chunks.expand((r)=>r).toList(),rows);
      expect(exporter.physicalWidths(report).fold<double>(0,(a,b)=>a+b),
        lessThan(exporter.pageWidth(false)));
      pages+=chunks.length;
    }
    expect(pages,6);
    final wide=OralReport('الأول المتوسط','أ','مادة',List.generate(8,(i)=>OralField('حقل $i',5)),
      const [OralReportRow('طالب',[null,null,null,null,null,null,null,null],'')]);
    expect(withWords.landscapeFor(wide),isTrue);
  });


  test('sixth primary Arabic matches school specimen without invented maxima', () {
    final fields=oralPreset(5,oralSubjects[1]);
    expect(fields.map((f)=>f.label).toList(),
      ['القواعد','القراءة','الإنشاء','المحادثة','الإملاء']);
    expect(oralMaximum(fields),isNull);
    expect(fields.map(oralFieldHeading).toList(),
      ['القواعد','القراءة','الإنشاء','المحادثة','الإملاء']);
    expect(oralMaximum(oralPreset(6,oralSubjects[1])),20);
    expect(oralMaximum(oralPreset(4,oralSubjects[2])),40);
  });

  test('blank school specimen exports without zero-mark validation', () async {
    const exporter=OralExamExport(school:'مدرسة',year:'2026-2027',
      principal:'مدير المدرسة',exam:'نصف السنة',logo:false);
    final fields=oralPreset(5,oralSubjects[1]);
    final report=OralReport('السادس الابتدائي','أ',oralSubjects[1],fields,
      [OralReportRow('طالب تجريبي',List<int?>.filled(fields.length,null),'')]);
    final headings=exporter.headers(report);
    expect(headings,contains('القواعد'));
    expect(headings,contains('المجموع'));
    expect(headings.any((h)=>h.contains('(0)')),isFalse);
    final bytes=await exporter.excel([report]);
    final zip=ZipDecoder().decodeBytes(bytes);
    final sheet=zip.files.firstWhere((f)=>f.name=='xl/worksheets/sheet1.xml');
    final xml=utf8.decode(sheet.content);
    expect(xml,contains('SUM('));
    expect(xml, isNot(contains('<dataValidation ')));
  });

}
