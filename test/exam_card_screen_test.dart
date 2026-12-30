import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iraq_emis/oral_exam_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('stage selection prefers roster IDs and rejects ambiguous labels', () {
    const stages = [
      {'value': 12, 'displayName': 'الرابع إعدادي'},
      {'id': 22, 'name': 'الرابع إعدادي'}
    ];
    expect(cardStageId('الرابع إعدادي', ['12', '12'], stages), '12');
    expect(cardStageId('الرابع إعدادي', ['12', '22'], stages), isNull);
    expect(cardStageId('الرابع إعدادي', [], stages), isNull);
    expect(cardStageId('الرابع إعدادي', [], stages.take(1).toList()), '12');
  });
  test(
      'EMIS labels preserve order and exclude duplicates, placeholders and IDs',
      () {
    expect(
        cardSubjectLabels([
          {'subjectId': 1, 'subjectName': 'الفيزياء'},
          {'id': 2, 'displayName': 'العربية'},
          {'value': 3, 'label': 'الفيزياء'},
          {'value': 4, 'name': 'لا توجد بيانات'},
          {'id': 9},
        ]),
        ['الفيزياء', 'العربية']);
  });
  testWidgets(
    'guest cards reorder and reload stage subjects without networking',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const page = MaterialApp(
        home: OralExamScreen(
          guest: true,
          examCards: true,
          token: '',
          schoolId: 'demo',
          schoolName: 'مدرسة تجريبية',
          allStudents: [
            {
              'id': '1',
              'name': 'أحمد محمد علي',
              'stage': 'الأول متوسط',
              'room': 'أ',
            },
          ],
        ),
      );
      await tester.pumpWidget(page);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('البطاقات الامتحانية'), findsOneWidget);
      expect(find.text('مواد الأول متوسط (13)'), findsOneWidget);
      await tester.tap(find.byTooltip('خفض').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(page);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        tester.getTopLeft(find.text('اللغة العربية')).dy,
        lessThan(tester.getTopLeft(find.text('التربية الإسلامية')).dy),
      );
    },
  );
}
