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
      onCommand: commands.add, onExport: (_) {},
      onOfficial: () {}, onStaff: () {},
    ))));
    expect(find.text('طالب اختبار'), findsOneWidget);
    expect(find.text('إيقاف مؤقت'), findsOneWidget);
    expect(find.text('إيقاف نهائي'), findsOneWidget);
    await tester.ensureVisible(find.text('إيقاف مؤقت'));
    await tester.tap(find.text('إيقاف مؤقت'));
    expect(commands, [{'action': 'stop'}]);
    expect(tester.takeException(), isNull);
  });
  testWidgets('Notebook settings expose dependent fields only after scoped form load', (tester) async {
    final commands = <Map<String,dynamic>>[];
    Widget screen(bool loaded, {String selected='3'}) => MaterialApp(home: Scaffold(body: NotebookNativePanel(
      school:'مدرسة اختبار',
      data:{
        'scope':'3','stageLabel':'الثالث المتوسط','settingsReady':loaded,
        'fields':[
          {'key':'sex','title':'الجنس','label':'ذكر','options':['ذكر'],'fixed':true},
          {'key':'branch','title':'الفرع','label':'متوسط','options':['متوسط'],'fixed':true},
          {'key':'nation','title':'الجنسية','label':'','options':['عراقي'],'fixed':false},
          {'key':'year','title':'سنة التولد','label':'2010','options':['2010'],'fixed':true},
        ],
      },
      schoolConfirmed:true, stages:const [MapEntry('3','الثالث المتوسط'),MapEntry('6','السادس العلمي')],
      selectedStage:selected,showAll:false,loading:false,sending:false,catalogFailed:false,loadMessage:'',
      onStage:(_){},onShowAll:(_){},onRefreshStages:(){},onLoad:(){},onCommand:commands.add,
      onExport:(_){},onOfficial:(){},onStaff:(){},settingsOpen:true,onCloseSettings:(){},
    )));
    await tester.pumpWidget(screen(false));
    expect(find.text('الجنسية'),findsNothing);
    expect(find.text('سنة التولد'),findsNothing);
    await tester.ensureVisible(find.text('معلومات الطلبة'));
    await tester.tap(find.text('معلومات الطلبة'));
    expect(commands,[{'action':'loadOptions'}]);
    await tester.pumpWidget(screen(true));
    expect(find.text('الجنسية'),findsOneWidget);
    expect(find.text('سنة التولد'),findsNothing);
    await tester.pumpWidget(screen(true,selected:'6'));
    expect(find.text('معلومات الطلبة'),findsNothing);
    expect(tester.takeException(),isNull);
  });
  testWidgets('Ready roster has persistent search and start footer', (tester) async {
    final commands=<Map<String,dynamic>>[];
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:NotebookNativePanel(
      school:'مدرسة اختبار',data:const {'scope':'3','checked':true,'selected':1,
        'rows':[{'id':'1','name':'طالب تجريبي','year':'2010','section':'أ','target':'أ','kind':'new','selected':true}]},
      schoolConfirmed:true,stages:const [MapEntry('3','الثالث المتوسط')],
      selectedStage:'3',showAll:false,loading:false,sending:false,catalogFailed:false,loadMessage:'',
      onStage:(_){},onShowAll:(_){},onRefreshStages:(){},onLoad:(){},onCommand:commands.add,
      onExport:(_){},onOfficial:(){},onStaff:(){},
    ))));
    expect(find.byType(TextField),findsOneWidget);
    expect(find.text('بدء إدخال 1 طالباً'),findsOneWidget);
    await tester.tap(find.text('بدء إدخال 1 طالباً'));
    expect(commands,[{'action':'start'}]);
    expect(tester.takeException(),isNull);
  });
}
