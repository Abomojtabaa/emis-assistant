import 'emis_performance_engine.dart';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'emis_file_storage.dart';
import 'oral_exam_models.dart';

List<String> examSubjects(String stage) {
  final profile = oralProfileFor(stage);
  if (profile != null && profile < 6) return [];
  final n = profile == null ? 0 : profile - 5;
  if (n == 0) return [];
  return [
    'التربية الإسلامية',
    'اللغة العربية',
    'اللغة الإنكليزية',
    'اللغة الفرنسية',
    if (n <= 3) 'الاجتماعيات',
    'الرياضيات',
    if ([1, 2, 4, 5].contains(n)) 'الحاسوب',
    'الفيزياء',
    'الكيمياء',
    'الأحياء',
    if (n <= 2) 'الأخلاقية',
    if (n == 4) 'جرائم البعث',
    'التربية الرياضية',
    'التربية الفنية',
  ];
}

String _sortKey(String s) => s
    .replaceAll(RegExp('[أإآ]'), 'ا')
    .replaceAll(RegExp('[ً-ٟـ]'), '')
    .replaceAll('ى', 'ي');

// Keep source order within unsorted rooms. Number before filtering a room.
List<OralStudent> examRoster(
  List<OralStudent> students,
  String stage,
  Set<String> sortedRooms,
) {
  final groups = <String, List<OralStudent>>{};
  for (final s in students.where((s) => s.stage == stage)) {
    (groups[s.room] ??= []).add(s);
  }
  final rooms = groups.keys.toList()..sort();
  final output = <OralStudent>[];
  for (final room in rooms) {
    final group = groups[room]!;
    if (sortedRooms.contains(room)) {
      group.sort((a, b) {
        final result = _sortKey(a.name).compareTo(_sortKey(b.name));
        return result == 0 ? a.id.compareTo(b.id) : result;
      });
    }
    output.addAll(group);
  }
  return output;
}

Future<Uint8List> examCardsPdf({
  required List<OralStudent> students,
  required List<String> subjects,
  required String school,
  required String principal,
  required String year,
  required Map<String, int> numbers,
  Future<void> Function(int index)? beforePage,
}) async {
  if (students.isEmpty || subjects.isEmpty || subjects.length > 20) {
    throw ArgumentError('بيانات البطاقة غير مكتملة');
  }
  final fontBytes = await EmisFileStorage.arabicPdfFontBytes();
  // Preserve the caller's progress/cancellation callback on the UI isolate.
  // With a callback, page generation remains cooperative rather than sending UI state to a worker.
  if (beforePage == null) {
    return EmisPerformanceEngine.run(_examCardsWorker, (students: students, subjects: subjects,
      school: school, principal: principal, year: year, numbers: numbers, fontBytes: fontBytes));
  }
  return _buildExamCards(students: students, subjects: subjects, school: school,
    principal: principal, year: year, numbers: numbers, fontBytes: fontBytes, beforePage: beforePage);
}

Future<Uint8List> _examCardsWorker(({List<OralStudent> students, List<String> subjects, String school, String principal, String year, Map<String,int> numbers, Uint8List fontBytes}) job) =>
    _buildExamCards(students: job.students, subjects: job.subjects, school: job.school,
      principal: job.principal, year: job.year, numbers: job.numbers, fontBytes: job.fontBytes);

Future<Uint8List> _buildExamCards({required List<OralStudent> students,
  required List<String> subjects, required String school, required String principal,
  required String year, required Map<String,int> numbers, required Uint8List fontBytes,
  Future<void> Function(int index)? beforePage}) async {
  final font = pw.Font.ttf(ByteData.sublistView(fontBytes));
  final doc = pw.Document();
  const ink = PdfColor.fromInt(0xff171c45);
  const titles = [
    'الدرجة\nالنهائية',
    'درجة\nالامتحان النهائي',
    'معدل\nالسعي السنوي',
    'معدل\nالنصف الثاني',
    'درجة امتحان\nنصف السنة',
    'معدل\nالنصف الأول',
  ];
  final step = 556 / subjects.length;
  for (var index = 0; index < students.length; index++) {
    if (beforePage != null) {
      await beforePage(index);
      await EmisPerformanceEngine.yieldToUi();
    }
    final student = students[index];
    final number = numbers[student.id];
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(17),
        theme: pw.ThemeData.withFont(base: font, bold: font),
        build: (_) {
          pw.Widget label(String value, double size, {bool ltr = false}) =>
              pw.FittedBox(
                fit: pw.BoxFit.scaleDown,
                child: pw.Text(
                  value,
                  textAlign: pw.TextAlign.center,
                  textDirection:
                      ltr ? pw.TextDirection.ltr : pw.TextDirection.rtl,
                  style: pw.TextStyle(
                    font: font,
                    fontSize: size,
                    color: ink,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              );
          pw.Widget box(
            double x,
            double y,
            double w,
            double h,
            String value, {
            double size = 13,
            bool vertical = false,
            bool ltr = false,
          }) =>
              pw.Positioned(
                left: x,
                top: y,
                child: pw.Container(
                  width: w,
                  height: h,
                  padding: const pw.EdgeInsets.all(2),
                  alignment: pw.Alignment.center,
                  child: vertical
                      ? pw.Transform.rotateBox(
                          unconstrained: true,
                          angle: 1.57079632679,
                          child: pw.SizedBox(
                            width: 65,
                            height: 43,
                            child: label(value, 11),
                          ),
                        )
                      : label(value, size, ltr: ltr),
                ),
              );
          pw.Widget line(double x, double y, double w, double h) =>
              pw.Positioned(
                left: x,
                top: y,
                child: pw.Container(width: w, height: h, color: ink),
              );
          return pw.SizedBox(
            width: 561,
            height: 807,
            child: pw.Stack(
              children: [
                box(410, 0, 150, 24, 'إدارة'),
                box(410, 24, 150, 32, school),
                box(200, 0, 210, 32, 'بطاقة درجات الامتحانات', size: 18),
                box(221, 32, 77, 27, year, ltr: true),
                box(298, 32, 91, 27, 'للسنة الدراسية'),
                box(0, 0, 200, 21, 'الاسم: ${student.name}'),
                box(
                  0,
                  21,
                  200,
                  21,
                  'الصف والشعبة: ${student.stage} / ${student.room}',
                ),
                if (number != null) box(0, 42, 200, 20, 'الرقم: $number'),
                line(0, 63, 560, 1.6),
                line(0, 63, 1.6, 74),
                line(0, 137, 560, 1.6),
                line(558, 63, 1.6, 688),
                for (var i = 0; i <= 6; i++) line(93 + i * 54.0, 63, 1.6, 688),
                box(0, 63, 93, 74, 'الملاحظات', size: 15),
                box(417, 63, 142, 74, 'الدروس', size: 15),
                for (var i = 0; i < 6; i++)
                  box(93 + i * 54.0, 63, 54, 74, titles[i], vertical: true),
                for (var i = 0; i < subjects.length; i++) ...[
                  box(417, 137 + i * step, 142, step, subjects[i], size: 15),
                  line(93, 137 + (i + 1) * step, 466, 1.6),
                ],
                box(417, 693, 142, 29, 'المجموع'),
                line(93, 722, 466, 1.6),
                box(417, 722, 142, 29, 'السلوك'),
                line(0, 750, 560, 1.6),
                box(0, 210, 93, 30, 'النتيجة'),
                box(0, 500, 93, 25, 'ختم وتوقيع'),
                box(0, 525, 93, 25, 'المدير'),
                box(0, 550, 93, 30, principal),
                for (var i = 0; i < 3; i++)
                  box(i * 186.0, 760, 186, 40, 'توقيع ولي أمر الطالب'),
              ],
            ),
          );
        },
      ),
    );
  }
  return doc.save();
}
