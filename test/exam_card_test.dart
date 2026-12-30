import 'package:flutter_test/flutter_test.dart';
import 'package:iraq_emis/exam_card_export.dart';
import 'package:iraq_emis/oral_exam_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const students = [
    OralStudent('1', 'زيد علي حسن', 'الأول متوسط', 'ب'),
    OralStudent('2', 'سليم حسن علي', 'الأول متوسط', 'أ'),
    OralStudent('3', 'أحمد علي حسن', 'الأول متوسط', 'أ'),
    OralStudent('4', 'أحمد علي زيد', 'الأول متوسط', 'ب'),
    OralStudent('5', 'حسن علي زيد', 'الثاني متوسط', 'أ'),
  ];
  test('subject lists are independent for each stage', () {
    expect(oralProfiles.skip(6).map((stage) => examSubjects(stage).length), [
      13,
      13,
      11,
      12,
      11,
      10,
    ]);
    expect(examSubjects('الأول متوسط'), examSubjects('الثاني متوسط'));
    expect(examSubjects('الرابع إعدادي'), contains('جرائم البعث'));
  });
  test(
    'order by room, alphabetize only selected rooms and restart by stage',
    () {
      final roster = examRoster(students, 'الأول متوسط', {'أ'});
      expect(roster.map((s) => s.id), ['3', '2', '1', '4']);
      expect(examRoster(students, 'الثاني متوسط', {}).single.id, '5');
    },
  );
  test('render Arabic cards using the shared font', () async {
    final bytes = await examCardsPdf(
      students: students.sublist(1, 3),
      subjects: examSubjects('الأول متوسط'),
      school: 'مدرسة تجريبية',
      principal: 'علي حسن محمود',
      year: '2026-2027',
      numbers: {'2': 1, '3': 2},
    );
    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
  });
}
