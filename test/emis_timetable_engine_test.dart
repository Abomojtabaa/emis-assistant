import 'package:flutter_test/flutter_test.dart';
import 'package:iraq_emis/emis_timetable_engine.dart';

TimetableAssignment row(String id,String room,String teacher,int hours,{String subject='رياضيات'})=>
  TimetableAssignment(id:id,roomId:room,room:room,teacherId:teacher,teacher:teacher,
    subjectId:subject,subject:subject,hours:hours);

void main(){
  test('capacity and unknown weekly hours are diagnosed before generation',(){
    final p=TimetableProblem(days:const ['أ','ب'],periods:2,
      assignments:[row('a','1','t',5),row('b','2','u',0)]);
    expect(TimetableEngine(p).preflight(),isNotEmpty);
  });
  test('original 36 lessons cannot fit a 35 slot week',(){
    final p=TimetableProblem(days:const ['1','2','3','4','5'],periods:7,
      assignments:[for(var i=0;i<6;i++)row('a$i','1','t$i',6,subject:'s$i')]);
    expect(TimetableEngine(p).preflight().any((s)=>s.contains('36')&&s.contains('35')),isTrue);
  });
  test('fixed event uses its unique unit id rather than assignment array offset',(){
    final p=TimetableProblem(days:const ['أ','ب'],periods:3,
      assignments:[row('a','1','t',2),row('b','2','u',2)],
      fixed:const {'b:1':4});
    final e=TimetableEngine(p);
    final r=e.solve(TimetableStrategy.greedy,milliseconds:1000);
    expect(r.placements['b:1'],4);
    expect(e.validate(r.placements),isEmpty);
  });
  test('independent validator detects teacher collision, forbidden slot and subject daily cap',(){
    final p=TimetableProblem(days:const ['أ','ب'],periods:3,maxSubjectPerDay:1,
      assignments:[row('a','1','t',2),row('b','2','t',1)],
      blocked:const {'t':[2]});
    final e=TimetableEngine(p);
    expect(e.validate({'a:0':0,'a:1':1,'b:0':0}),isNotEmpty);
    expect(e.validate({'a:0':2,'a:1':3,'b:0':4}),isNotEmpty);
    expect(e.validate({'a:0':0,'a:1':3,'b:0':4}),isEmpty);
  });
  test('late sport periods are rejected',(){
    final p=TimetableProblem(days:const ['أ'],periods:7,
      assignments:[row('a','1','t',1,subject:'التربية الرياضية')]);
    final e=TimetableEngine(p);
    expect(e.validate({'a:0':5}),isNotEmpty);
    expect(e.validate({'a:0':4}),isEmpty);
  });
  test('all strategies preserve hard constraints',(){
    final p=TimetableProblem(days:const ['أ','ب','ج'],periods:3,
      assignments:[row('a','1','t',3),row('b','2','t',2),row('c','1','u',3,subject:'علوم')],
      fixed:const {'a:0':0},blocked:const {'t':[5]});
    for(final s in TimetableStrategy.values){
      final e=TimetableEngine(p);
      final result=e.solve(s,milliseconds:150,seed:42);
      expect(e.validate(result.placements,complete:false),isEmpty,reason:s.name);
      expect(result.placements['a:0'],0,reason:s.name);
      expect(result.placements.length,p.events.length,reason:s.name);
    }
  });
  test('swap is atomic and never moves a pinned event or conflicts with another room',(){
    final p=TimetableProblem(days:const ['أ','ب'],periods:3,
      assignments:[row('a','1','t',1),row('b','1','u',1),row('c','2','t',1)],
      fixed:const {'a:0':0});
    final e=TimetableEngine(p);
    const original={'a:0':0,'b:0':1,'c:0':2};
    expect(e.move(original,'a:0',1),isNull);
    expect(e.move(original,'b:0',0),isNull);
    expect(e.move(original,'b:0',2),{'a:0':0,'b:0':2,'c:0':2});
    expect(original['b:0'],1);
  });
  test('teacher daily cap and shared laboratory collision are hard constraints',(){
    final p=TimetableProblem(days:const ['أ','ب'],periods:4,
      assignments:[row('a','1','t',2),row('b','2','u',2)],
      teacherDailyLimits:const {'t':1},resources:const {'a':'lab','b':'lab'});
    final engine=TimetableEngine(p);
    expect(engine.validate({'a:0':0,'a:1':1,'b:0':4,'b:1':5}),isNotEmpty);
    expect(engine.validate({'a:0':0,'a:1':4,'b:0':0,'b:1':5}),isNotEmpty);
    expect(engine.validate({'a:0':0,'a:1':4,'b:0':1,'b:1':5}),isEmpty);
    expect(engine.preflight(),isEmpty);
    final r=engine.solve(TimetableStrategy.greedy,milliseconds:1000);
    expect(engine.validate(r.placements),isEmpty);
  });
  test('impossible daily teacher limit is detected in preflight',(){
    final p=TimetableProblem(days:const ['أ','ب'],periods:4,
      assignments:[row('a','1','t',3)],teacherDailyLimits:const {'t':1});
    expect(TimetableEngine(p).preflight(),isNotEmpty);
  });
  test('model round trip retains constraints and stable IDs',(){
    final p=TimetableProblem(days:const ['أ','ب'],periods:3,
      assignments:[row('a','1','t',2)],fixed:const {'a:1':3},blocked:const {'t':[1]});
    final restored=TimetableProblem.fromJson(p.toJson());
    expect(restored.toJson(),p.toJson());
  });
}
