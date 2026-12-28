import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iraq_emis/notebook_native_panel.dart';

void main() {
  testWidgets('Active notebook batch retains pause control in the native view', (tester) async {
    final commands = <Map<String, dynamic>>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: NotebookNativePanel(
      school: 'مدرسة اختبار',
      data: const {'scope': '3', 'busy': true, 'batch': true,
        'current': 'طالب اختبار', 'total': 2, 'progress': 1},
      schoolConfirmed: true,
      stages: const [MapEntry('3', 'الثالث المتوسط')],
      selectedStage: '3', showAll: false,
      loading: false, sending: false, catalogFailed: false, loadMessage: '',
      onStage: (_) {}, onShowAll: (_) {}, onRefreshStages: () {}, onLoad: () {},
      onCommand: commands.add, onPlan: () {}, onExport: (_) {},
      onOfficial: () {}, onStaff: () {},
    ))));
    expect(find.text('طالب اختبار'), findsOneWidget);
    expect(find.text('إيقاف مؤقت'), findsOneWidget);
    await tester.ensureVisible(find.text('إيقاف مؤقت'));
    await tester.tap(find.text('إيقاف مؤقت'));
    expect(commands, [{'action': 'stop'}]);
    expect(tester.takeException(), isNull);
  });
}
