import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:isolate';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:printing/printing.dart';
import 'package:file_picker/file_picker.dart';
import 'classroom_api.dart';
import 'app_core.dart';
import 'emis_options.dart';
import 'oral_exam_models.dart';
import 'emis_http.dart' as http;
import 'emis_page_design.dart';
import 'emis_file_storage.dart';
import 'emis_timetable_engine.dart';
import 'timetable_export.dart';

void timetableWorker(List<dynamic> args){
  final port=args[0] as SendPort;
  try{
    final problem=TimetableProblem.fromJson(args[1] as Map);
    final strategy=TimetableStrategy.values[args[2] as int];
    final budget=args[3] as int;
    final engine=TimetableEngine(problem);
    final clock=Stopwatch()..start();
    Map<String,int>? best=Map<String,int>.from(args[4] as Map);
    if(engine.validate(best,complete:false).isNotEmpty) best=null;
    var score=best==null?0x7fffffff:engine.score(best);
    var seed=0;
    do{
      final remaining=budget-clock.elapsedMilliseconds;
      final r=engine.solve(strategy,milliseconds:remaining.clamp(100,3000).toInt(),
        seed:++seed,initial:best);
      if(r.penalty<score){best=r.placements;score=r.penalty;}
      port.send({'map':best??<String,int>{},'score':score,
        'progress':(clock.elapsedMilliseconds/budget).clamp(0.0,1.0)});
      if(strategy==TimetableStrategy.greedy||score==0) break;
    }while(clock.elapsedMilliseconds<budget);
    port.send({'done':true});
  }catch(e){port.send({'error':'$e'});}
}

class TimetableScreen extends StatefulWidget {
  final String token,schoolId,schoolName;
  const TimetableScreen({super.key,required this.token,required this.schoolId,required this.schoolName});
  @override
  State<TimetableScreen> createState()=>_TimetableScreenState();
}

class _TimetableScreenState extends State<TimetableScreen>{
  final _client=http.sessionClient(timeout:const Duration(seconds:30),readRetries:1);
  late final _api=ClassroomApi(widget.token,widget.schoolId,_client);
  static const _week=['الأحد','الاثنين','الثلاثاء','الأربعاء','الخميس','الجمعة','السبت'];
  List<String> _days=_week.take(5).toList();
  int _periods=7,_maxDaily=2,_budget=30000,_border=1,_fontSize=11;
  bool _late=true,_logo=true,_loading=true,_busy=false,_generating=false;
  String _year='',_principal='',_query='',_view='school';
  String? _room,_teacher,_selected;
  String _notice='';
  double _progress=0;
  TimetableStrategy _strategy=TimetableStrategy.adaptive;
  List<TimetableAssignment> _rows=[];
  Map<String,String> _rooms={},_teachers={};
  Map<String,Map<String,String>> _subjects={};
  Map<String,List<int>> _blocked={};
  Map<String,int> _fixed={},_placed={},_teacherLimits={};
  Map<String,String> _resources={};
  Set<String> _preferEarly={};
  int _preferredConsecutive=4;
  final List<Map<String,int>> _undo=[],_redo=[];
  List<Map<String,dynamic>> _archives=[];
  Isolate? _isolate;
  ReceivePort? _port;
  StreamSubscription<dynamic>? _subscription;
  int _generation=0;
  Future<void> _saveQueue=Future<void>.value();
  TimetableProblem get _problem=>TimetableProblem(days:List.of(_days),periods:_periods,
    assignments:List.of(_rows),maxSubjectPerDay:_maxDaily,blockLate:_late,
    blocked:_blocked.map((k,v)=>MapEntry(k,List.of(v))),fixed:Map.of(_fixed),
    teacherDailyLimits:Map.of(_teacherLimits),resources:Map.of(_resources),
    preferEarlySubjects:Set.of(_preferEarly),maxPreferredConsecutive:_preferredConsecutive);
  bool get _locked=>_busy||_generating||_loading;

  String? get _scope{
    try{
      final parts=widget.token.trim().split(' ').last.split('.');
      if(parts.length!=3)return null;
      final m=jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map;
      final id=(m['sub']??m['nameid']??m['http://schemas.xmlsoap.org/ws/2005/05/identity/claims/nameidentifier'])?.toString();
      if(id==null||id.trim().isEmpty)return null;
      return 'timetable_v1:${base64Url.encode(utf8.encode(id))}:${widget.schoolId}';
    }catch(_){return null;}
  }

  @override
  void initState(){
    super.initState();
    final now=DateTime.now();
    final start=now.month>=9?now.year:now.year-1;
    _year='$start–${start+1}';
    for(final entry in AppCore.sessionActiveAcademicYear){
      final value=oralFirst(entry,['name','academicYearName','title','label','displayName']);
      if(value.isNotEmpty){_year=oralAcademicYear(value);break;}
    }
    _restore();
  }
  @override
  void dispose(){
    _isolate?.kill(priority:Isolate.immediate);_subscription?.cancel();_port?.close();
    _client.close();super.dispose();
  }
  void _message(String value){
    if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(value)));
  }
  Map<String,dynamic> _snapshot()=>{'schoolId':widget.schoolId,'year':_year,
    'principal':_principal,'problem':_problem.toJson(),'rooms':_rooms,'teachers':_teachers,
    'subjects':_subjects,'placed':_placed,'strategy':_strategy.index,'budget':_budget,
    'logo':_logo,'border':_border,'fontSize':_fontSize};
  void _apply(Map raw){
    if(raw['schoolId']!=widget.schoolId)throw const FormatException('مدرسة مختلفة');
    final p=TimetableProblem.fromJson(raw['problem'] as Map);
    if(p.periods<1||p.periods>12||p.days.isEmpty||p.days.length>7||
      p.maxSubjectPerDay<1||p.maxSubjectPerDay>p.periods)throw const FormatException('إعدادات غير صالحة');
    final rooms=Map<String,String>.from(raw['rooms'] as Map);
    final teachers=Map<String,String>.from(raw['teachers'] as Map);
    final subjects=(raw['subjects'] as Map).map((k,v)=>MapEntry(k as String,Map<String,String>.from(v as Map)));
    if(p.assignments.length>10000||p.assignments.any((a)=>a.hours<0||a.hours>p.slots))throw const FormatException('نصاب غير صالح');
    final placed=Map<String,int>.from(raw['placed'] as Map);
    if(placed.isNotEmpty&&TimetableEngine(p).validate(placed,complete:false).isNotEmpty){
      throw const FormatException('الجدول المحفوظ غير صالح');
    }
    _days=p.days;_periods=p.periods;_maxDaily=p.maxSubjectPerDay;_late=p.blockLate;
    _rows=p.assignments;_blocked=p.blocked;_fixed=p.fixed;
    _teacherLimits=p.teacherDailyLimits;_resources=p.resources;
    _preferEarly=p.preferEarlySubjects;_preferredConsecutive=p.maxPreferredConsecutive;
    _rooms=rooms;_teachers=teachers;_subjects=subjects;_placed=placed;
    _year=raw['year'] as String;_principal=raw['principal'] as String? ?? '';
    _strategy=TimetableStrategy.values[(raw['strategy'] as int? ?? 9).clamp(0,9).toInt()];
    final budget=raw['budget'] as int? ?? 30000;
    _budget=const [10000,30000,60000,300000].contains(budget)?budget:30000;
    _border=(raw['border'] as int? ?? 1).clamp(1,3).toInt();
    _fontSize=(raw['fontSize'] as int? ?? 11).clamp(9,14).toInt();
    _logo=raw['logo'] as bool? ?? true;
    _room=null;_teacher=null;_selected=null;_undo.clear();_redo.clear();
  }
  Future<void> _restore() async{
    try{
      final key=_scope;
      if(key!=null){
        final prefs=await SharedPreferences.getInstance();
        final value=prefs.getString(key);
        if(value!=null){
          final data=jsonDecode(value) as Map;
          _apply(data['current'] as Map);
          _archives=(data['archives'] as List? ?? []).map((a)=>Map<String,dynamic>.from(a as Map)).toList();
        }
      }else{_notice='تعذر تحديد نطاق الحساب؛ الحفظ المحلي غير متاح لهذه الجلسة.';}
    }catch(_){_notice='تعذر قراءة الجدول المحفوظ. لم تُحمّل بيانات تالفة.';}
    if(mounted)setState(()=>_loading=false);
  }
  Future<void> _save(){
    final key=_scope;
    if(key==null)return Future<void>.value();
    final value=jsonEncode({'current':_snapshot(),'archives':_archives});
    _saveQueue=_saveQueue.then((_)async{
      try{
        final prefs=await SharedPreferences.getInstance();
        if(!await prefs.setString(key,value))throw StateError('save');
      }catch(_){_message('تعذر حفظ الجدول محلياً.');}
    });
    return _saveQueue;
  }
  void _change(VoidCallback fn,{bool invalidate=true}){
    setState((){
      fn();
      if(invalidate){_placed={};_undo.clear();_redo.clear();_selected=null;}
    });
    unawaited(_save());
  }
  Future<bool> _confirm(String title,String message)async=>
    await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:Text(title),
      content:Text(message),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('متابعة'))]))==true;
  Future<String?> _ask(String title,String initial,{TextInputType? keyboard})async{
    var value=initial;
    return showDialog<String>(context:context,builder:(c)=>AlertDialog(title:Text(title),
      content:TextFormField(initialValue:initial,keyboardType:keyboard,onChanged:(v)=>value=v),
      actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(c,value.trim()),child:const Text('حفظ'))]));
  }
  String _id(Map r)=>'${r['id']??r['value']??r['stageId']??''}';
  String _label(Map r)=>'${r['displayName']??r['name']??r['label']??r['stageName']??_id(r)}';
  String _teacherName(Map r){
    final full='${r['employeeFullName']??''}'.trim();
    return full.isNotEmpty?full:['name','fatherName','grandFatherName'].map((k)=>'${r[k]??''}'.trim()).where((s)=>s.isNotEmpty).join(' ');
  }

  Future<void> _import()async{
    if(_rows.isNotEmpty&&!await _confirm('استيراد من EMIS',
      'سيتم استبدال التوزيع الحالي مع الحفاظ على نصاب التوزيعات المطابقة، وإزالة القيود والجدول الحالي. احفظ نسخة في الأرشيف أولاً.'))return;
    if(!mounted)return;
    setState((){_busy=true;_notice='جاري استيراد بيانات المدرسة';});
    try{
      var principal=_principal;
      try{
        final token=widget.token.trim();
        final response=await _client.get(Uri.https('emis.moedu.gov.iq',
          '/api/school/getschoolinformation/${widget.schoolId}'),headers:{
          'Authorization':token.toLowerCase().startsWith('bearer ')?token:'Bearer $token',
          'Accept':'application/json',
        });
        if(response.statusCode==200){
          final info=EmisOptions.unwrap(jsonDecode(utf8.decode(response.bodyBytes)));
          if(info is Map){final name=oralPrincipalName(info);if(name.isNotEmpty)principal=name;}
        }
      }catch(_){/* The principal can be entered locally. */}
      final teachers=await _api.teachers();
      final rooms=(await _api.classrooms()).where((r)=>r['isDisabled']!=true).toList();
      final stages=await _api.stages();
      final names={for(final t in teachers)if(_id(t).isNotEmpty&&_teacherName(t).isNotEmpty)_id(t):_teacherName(t)};
      final stageNames={for(final s in stages)_id(s):_label(s)};
      final roomNames=<String,String>{};
      final subjects=<String,Map<String,String>>{};
      final stageSubjects=<String,List<ClassroomRecord>>{};
      final assignments=<TimetableAssignment>[];
      final previous={for(final a in _rows)a.id:a};
      final years=<String>{};
      for(var i=0;i<rooms.length;i++){
        if(!mounted)return;
        final room=rooms[i],id=_id(room),stage='${room['stageId']??''}';
        setState(()=>_notice='استيراد الشعبة ${i+1} من ${rooms.length}');
        final detail=await _api.classroom(id);
        if(detail['isDisabled']==true)continue;
        if('${detail['stageId']}'!=stage)throw StateError('تغير الصف أثناء الاستيراد');
        final year='${detail['academicYearName']??room['academicYearName']??''}'.trim();
        if(year.isNotEmpty)years.add(year);
        final assigned=ClassroomApi.assignmentsFromRoom(detail);
        if(assigned==null)throw StateError('تعذر قراءة توزيع شعبة $id');
        final list=stageSubjects[stage]??=await _api.subjects(stage);
        final roomName='${room['stageName']??stageNames[stage]??stage} / ${room['name']??id}';
        roomNames[id]=roomName;
        final catalog=<String,String>{};
        for(final sub in list){
          final sid=_id(sub);
          if(sid.isEmpty)continue;
          catalog[sid]=_label(sub);
          if(sub['isOptional']==true&&!assigned.containsKey(sid))continue;
          final tid=assigned[sid]??'';
          final aid='$id:$sid';
          final old=previous[aid];
          assignments.add(TimetableAssignment(id:aid,roomId:id,room:roomName,
            teacherId:names.containsKey(tid)?tid:'',teacher:names[tid]??(tid.isEmpty?'غير محدد':'مدرس رقم $tid'),
            subjectId:sid,subject:_label(sub),hours:names.containsKey(tid)&&old?.teacherId==tid?old!.hours:0));
        }
        // Never silently omit assignments absent from the returned subject list.
        for(final entry in assigned.entries.where((e)=>!catalog.containsKey(e.key))){
          catalog[entry.key]='مادة رقم ${entry.key}';
          final aid='$id:${entry.key}';
          assignments.add(TimetableAssignment(id:aid,roomId:id,room:roomName,
            teacherId:names.containsKey(entry.value)?entry.value:'',teacher:names[entry.value]??'مدرس رقم ${entry.value}',
            subjectId:entry.key,subject:catalog[entry.key]!,hours:0));
        }
        subjects[id]=catalog;
      }
      if(rooms.isEmpty||names.isEmpty||assignments.isEmpty)throw StateError('لم تكتمل بيانات المدرسة');
      if(!mounted)return;
      _change((){
        _rooms=roomNames;_teachers=names;_subjects=subjects;_rows=assignments;
        _blocked={};_fixed={};_teacherLimits={};_resources={};_preferEarly={};
        _room=null;_teacher=null;_principal=principal;
        if(years.length==1)_year=years.first;
        _notice='تم استيراد ${roomNames.length} شعبة و${names.length} مدرساً. أكمل النصاب الأسبوعي (صفر يعني غير محدد).';
      });
    }catch(_){if(mounted)setState(()=>_notice='فشل الاستيراد الكامل؛ بقيت البيانات السابقة دون تغيير. تحقق من الجلسة وحاول مجدداً.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _editAssignment([TimetableAssignment? existing])async{
    if(_rooms.isEmpty||_teachers.isEmpty){_message('استورد بيانات المدرسة أو أضف البيانات المحلية أولاً.');return;}
    var room=existing?.roomId??_rooms.keys.first;
    var subject=existing?.subjectId??(_subjects[room]?.keys.firstOrNull??'');
    var teacher=existing?.teacherId??_teachers.keys.first;
    var hours='${existing?.hours??1}';
    var applyAll=false;
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,update){
      final subs=_subjects[room]??<String,String>{};
      Widget choice(String label,String current,Map<String,String> values,ValueChanged<String> set)=>
        DropdownButtonFormField<String>(isExpanded:true,value:values.containsKey(current)?current:null,
          decoration:InputDecoration(labelText:label),
          items:[for(final e in values.entries)DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis))],
          onChanged:(v){if(v!=null)update(()=>set(v));});
      return AlertDialog(title:Text(existing==null?'إضافة توزيع محلي':'تعديل توزيع محلي'),
        content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          choice('الشعبة',room,_rooms,(v){room=v;subject=_subjects[v]?.keys.firstOrNull??'';}),
          choice('المادة',subject,subs,(v)=>subject=v),
          choice('المدرس',teacher,_teachers,(v)=>teacher=v),
          TextFormField(initialValue:hours,decoration:const InputDecoration(labelText:'الحصص الأسبوعية'),
            keyboardType:TextInputType.number,onChanged:(v)=>hours=v),
          CheckboxListTile(value:applyAll,title:const Text('تطبيق النصاب على المادة نفسها في شعب الصف نفسه'),
            onChanged:(v)=>update(()=>applyAll=v??false)),
        ])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('إلغاء')),
          FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('حفظ'))]);
    }));
    if(ok!=true||!mounted)return;
    final n=int.tryParse(hours);
    final name=_subjects[room]?[subject];
    if(n==null||n<1||n>_problem.slots||name==null||!_teachers.containsKey(teacher)){
      _message('أكمل جميع الحقول وأدخل نصاباً صالحاً.');return;
    }
    final id='$room:$subject';
    if(_rows.any((a)=>a.id==id&&a.id!=existing?.id)){_message('توزيع المادة موجود في هذه الشعبة.');return;}
    _change((){
      if(existing!=null){
        _rows.removeWhere((a)=>a.id==existing.id);
        _fixed.removeWhere((k,v)=>k.startsWith('${existing.id}:'));
        if(existing.id!=id)_resources.remove(existing.id);
      }
      _rows.add(TimetableAssignment(id:id,roomId:room,room:_rooms[room]!,
        teacherId:teacher,teacher:_teachers[teacher]!,subjectId:subject,subject:name,hours:n));
      if(applyAll){
        final stage=_rooms[room]!.split(' / ').first;
        final ids=_rows.where((a)=>a.room.split(' / ').first==stage&&a.subjectId==subject&&a.hours!=n).map((a)=>a.id).toSet();
        _fixed.removeWhere((k,v)=>ids.any((a)=>k.startsWith('$a:')));
        _rows=[for(final a in _rows)if(ids.contains(a.id))a.withHours(n)else a];
      }
    });
  }

  Future<void> _addCatalog(String kind)async{
    String? room;
    if(kind=='subject'){
      if(_rooms.isEmpty){_message('أضف شعبة أولاً');return;}
      room=await showDialog<String>(context:context,builder:(c)=>SimpleDialog(title:const Text('اختر الشعبة'),
        children:[for(final e in _rooms.entries)SimpleDialogOption(onPressed:()=>Navigator.pop(c,e.key),child:Text(e.value))]));
      if(room==null||!mounted)return;
    }
    final label=await _ask(kind=='room'?'اسم الصف والشعبة':kind=='teacher'?'اسم المدرس':'اسم المادة','');
    if(label==null||label.isEmpty||!mounted)return;
    final id='local_${DateTime.now().microsecondsSinceEpoch}';
    _change((){
      if(kind=='room'){_rooms[id]=label;_subjects[id]={};}
      else if(kind=='teacher'){_teachers[id]=label;}
      else{_subjects.putIfAbsent(room!,()=>{})[id]=label;}
    });
  }

  Future<void> _catalog()async{
    final entries=<MapEntry<String,String>>[
      for(final e in _rooms.entries)MapEntry('room|${e.key}','شعبة: ${e.value}'),
      for(final e in _teachers.entries)MapEntry('teacher|${e.key}','مدرس: ${e.value}'),
      for(final r in _subjects.entries)for(final e in r.value.entries)
        MapEntry('subject|${r.key}|${e.key}','مادة: ${_rooms[r.key]??r.key} / ${e.value}'),
    ];
    if(entries.isEmpty){_message('لا توجد قوائم بعد');return;}
    final choice=await showDialog<String>(context:context,builder:(c)=>SimpleDialog(
      title:const Text('اختر سجلاً محلياً'),
      children:[for(final e in entries)SimpleDialogOption(onPressed:()=>Navigator.pop(c,e.key),child:Text(e.value))]));
    if(choice==null||!mounted)return;
    final parts=choice.split('|'),kind=parts[0],id=parts[1];
    final old=kind=='room'?_rooms[id]:kind=='teacher'?_teachers[id]:_subjects[id]?[parts[2]];
    if(old==null)return;
    final action=await showDialog<String>(context:context,builder:(c)=>SimpleDialog(
      title:Text(old),children:[
        SimpleDialogOption(onPressed:()=>Navigator.pop(c,'rename'),child:const Text('تعديل الاسم محلياً')),
        SimpleDialogOption(onPressed:()=>Navigator.pop(c,'delete'),child:const Text('حذف السجل والتوزيعات المرتبطة محلياً')),
      ]));
    if(action==null||!mounted)return;
    bool affected(TimetableAssignment a)=>kind=='room'?a.roomId==id:kind=='teacher'?a.teacherId==id:
      a.roomId==id&&a.subjectId==parts[2];
    if(action=='delete'){
      if(!await _confirm('حذف محلي','سيتم حذف التوزيعات والقيود المرتبطة. لا يتغير أي سجل في EMIS.'))return;
      if(!mounted)return;
      _change((){
        final removed=_rows.where(affected).map((a)=>a.id).toSet();
        _fixed.removeWhere((k,v)=>removed.any((a)=>k.startsWith('$a:')));
        _rows.removeWhere(affected);
        _resources.removeWhere((k,v)=>removed.contains(k));
        if(kind=='room'){_rooms.remove(id);_subjects.remove(id);if(_room==id)_room=null;}
        else if(kind=='teacher'){_teachers.remove(id);_blocked.remove(id);_teacherLimits.remove(id);if(_teacher==id)_teacher=null;}
        else{_subjects[id]?.remove(parts[2]);}
      });
    }else{
      final name=await _ask('الاسم الجديد',old);
      if(name==null||name.isEmpty||!mounted)return;
      _change((){
        if(kind=='room'){_rooms[id]=name;}
        else if(kind=='teacher'){_teachers[id]=name;}
        else{_subjects[id]![parts[2]]=name;}
        _rows=[for(final a in _rows)
          if(affected(a))TimetableAssignment(id:a.id,roomId:a.roomId,room:kind=='room'?name:a.room,
            teacherId:a.teacherId,teacher:kind=='teacher'?name:a.teacher,subjectId:a.subjectId,
            subject:kind=='subject'?name:a.subject,hours:a.hours)else a];
      },invalidate:false);
    }
  }

  Future<void> _settings()async{
    var days=List<String>.of(_days),p='$_periods',m='$_maxDaily',year=_year,principal=_principal,late=_late;
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,update)=>AlertDialog(
      title:const Text('إعدادات الجدول'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        TextFormField(initialValue:year,decoration:const InputDecoration(labelText:'العام الدراسي'),onChanged:(v)=>year=v),
        TextFormField(initialValue:principal,decoration:const InputDecoration(labelText:'مدير المدرسة'),onChanged:(v)=>principal=v),
        Wrap(children:[for(final d in _week)FilterChip(label:Text(d),selected:days.contains(d),
          onSelected:(v)=>update((){if(v){days.add(d);}else{days.remove(d);}}))]),
        TextFormField(initialValue:p,decoration:const InputDecoration(labelText:'عدد الحصص اليومية'),
          keyboardType:TextInputType.number,onChanged:(v)=>p=v),
        TextFormField(initialValue:m,decoration:const InputDecoration(labelText:'أقصى تكرار للمادة في اليوم'),
          keyboardType:TextInputType.number,onChanged:(v)=>m=v),
        SwitchListTile(title:const Text('منع الرياضة والفنية من الدرس السادس فما بعد'),value:late,
          onChanged:(v)=>update(()=>late=v)),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('حفظ'))])));
    if(ok!=true||!mounted)return;
    final periods=int.tryParse(p),maxDaily=int.tryParse(m);
    if(days.isEmpty||periods==null||periods<1||periods>12||maxDaily==null||maxDaily<1||maxDaily>periods||year.trim().isEmpty){
      _message('إعدادات غير صالحة');return;
    }
    days=_week.where(days.contains).toList();
    final changed=days.join('|')!=_days.join('|')||periods!=_periods;
    if(changed&&(_blocked.isNotEmpty||_fixed.isNotEmpty)&&!await _confirm('تغيير أوقات الدوام','سيتم حذف القيود الزمنية القديمة منعاً لتطبيقها على أوقات خاطئة.'))return;
    if(!mounted)return;
    _change((){
      _days=days;_periods=periods;_maxDaily=maxDaily;_year=year.trim();_principal=principal.trim();_late=late;
      if(changed){_blocked={};_fixed={};_teacherLimits.removeWhere((k,v)=>v>periods);}
    },invalidate:changed||maxDaily!=_maxDaily||late!=_late);
  }

  Future<void> _blockTeacher()async{
    if(_teachers.isEmpty){_message('لا يوجد مدرسون');return;}
    var teacher=_teachers.keys.first;
    var selected=(_blocked[teacher]??[]).toSet();
    var limit='${_teacherLimits[teacher]??_periods}';
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,update)=>AlertDialog(
      title:const Text('الأوقات الممنوعة للمدرس'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        DropdownButtonFormField<String>(isExpanded:true,value:teacher,
          items:[for(final e in _teachers.entries)DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis))],
          onChanged:(v){if(v!=null)update((){teacher=v;selected=(_blocked[v]??[]).toSet();limit='${_teacherLimits[v]??_periods}';});}),
        TextFormField(key:ValueKey(teacher),initialValue:limit,keyboardType:TextInputType.number,
          decoration:const InputDecoration(labelText:'أقصى عدد حصص يومياً'),onChanged:(v)=>limit=v),
        for(var d=0;d<_days.length;d++)...[
          CheckboxListTile(title:Text(_days[d]),value:List.generate(_periods,(p)=>d*_periods+p).every(selected.contains),
            onChanged:(v)=>update((){for(var p=0;p<_periods;p++){final s=d*_periods+p;if(v==true){selected.add(s);}else{selected.remove(s);}}})),
          Wrap(children:[for(var p=0;p<_periods;p++)FilterChip(label:Text('${p+1}'),selected:selected.contains(d*_periods+p),
            onSelected:(v)=>update((){final s=d*_periods+p;if(v){selected.add(s);}else{selected.remove(s);}}))]),
        ],
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('حفظ'))])));
    if(ok!=true||!mounted)return;
    final daily=int.tryParse(limit);
    if(daily==null||daily<1||daily>_periods){_message('الحد اليومي غير صالح');return;}
    _change((){if(selected.isEmpty){_blocked.remove(teacher);}else{_blocked[teacher]=selected.toList()..sort();}
      if(daily==_periods){_teacherLimits.remove(teacher);}else{_teacherLimits[teacher]=daily;}});
  }

  Future<void> _resource()async{
    if(_rows.isEmpty){_message('أضف توزيعاً أولاً');return;}
    var selected=_rows.first.id;
    var name=_resources[selected]??'';
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,update)=>AlertDialog(
      title:const Text('تعيين مرفق مشترك'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('استخدم الاسم نفسه للمختبر أو القاعة في جميع التوزيعات التي تحتاج إليها. لا يسمح بتزامن حصتين في المرفق نفسه.'),
        DropdownButtonFormField<String>(isExpanded:true,value:selected,
          items:[for(final a in _rows)DropdownMenuItem(value:a.id,child:Text('${a.room} / ${a.subject}',overflow:TextOverflow.ellipsis))],
          onChanged:(v){if(v!=null)update((){selected=v;name=_resources[v]??'';});}),
        TextFormField(key:ValueKey(selected),initialValue:name,
          decoration:const InputDecoration(labelText:'اسم المرفق (فارغ لإلغاء القيد)'),onChanged:(v)=>name=v),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('حفظ'))])));
    if(ok!=true||!mounted)return;
    _change((){final n=name.trim();if(n.isEmpty){_resources.remove(selected);}else{_resources[selected]=n;}});
  }
  Future<void> _preferences()async{
    final subjects=<String,String>{for(final catalog in _subjects.values)...catalog};
    var selected=Set<String>.of(_preferEarly),consecutive='$_preferredConsecutive';
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,update)=>AlertDialog(
      title:const Text('تفضيلات التحسين (غير إلزامية)'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('تفضيل المواد الآتية في الدروس الأولى دون تجاوز القيود الإلزامية:'),
        for(final e in subjects.entries)CheckboxListTile(value:selected.contains(e.key),title:Text(e.value),
          onChanged:(v)=>update((){if(v==true){selected.add(e.key);}else{selected.remove(e.key);}})),
        TextFormField(initialValue:consecutive,keyboardType:TextInputType.number,
          decoration:const InputDecoration(labelText:'الحد المفضل للحصص المتتالية للمدرس'),
          onChanged:(v)=>consecutive=v),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('حفظ'))])));
    if(ok!=true||!mounted)return;
    final max=int.tryParse(consecutive);
    if(max==null||max<1||max>12){_message('الحد المفضل غير صالح');return;}
    _change((){_preferEarly=selected;_preferredConsecutive=max;},invalidate:false);
  }

  String _slot(int s)=>'${_days[s~/_periods]} — الدرس ${s%_periods+1}';
  Future<void> _force()async{
    final choices=_problem.events;
    if(choices.isEmpty){_message('أكمل توزيع الحصص أولاً');return;}
    var event=choices.keys.first,slot=0;
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,update)=>AlertDialog(
      title:const Text('تثبيت حصة إجبارية'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        DropdownButtonFormField<String>(isExpanded:true,value:event,
          items:[for(final e in choices.entries)DropdownMenuItem(value:e.key,child:Text(
            '${e.value.room} / ${e.value.subject} / ${e.key.split(':').last}',overflow:TextOverflow.ellipsis))],
          onChanged:(v){if(v!=null)update(()=>event=v);}),
        DropdownButtonFormField<int>(isExpanded:true,value:slot,
          items:[for(var s=0;s<_problem.slots;s++)DropdownMenuItem(value:s,child:Text(_slot(s)))],
          onChanged:(v){if(v!=null)update(()=>slot=v);}),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('تثبيت'))])));
    if(ok!=true||!mounted)return;
    final fixed=Map<String,int>.of(_fixed)..[event]=slot;
    final p=TimetableProblem(days:_days,periods:_periods,assignments:_rows,
      maxSubjectPerDay:_maxDaily,blockLate:_late,blocked:_blocked,fixed:fixed,
      teacherDailyLimits:_teacherLimits,resources:_resources,preferEarlySubjects:_preferEarly,
      maxPreferredConsecutive:_preferredConsecutive);
    if(TimetableEngine(p).validate(fixed,complete:false).isNotEmpty){_message('يتعارض التثبيت مع القيود الحالية');return;}
    _change(()=>_fixed=fixed);
  }

  Future<void> _generate()async{
    final errors=TimetableEngine(_problem).preflight();
    if(errors.isNotEmpty){
      await showDialog<void>(context:context,builder:(c)=>AlertDialog(title:const Text('مشكلات تمنع إنشاء جدول كامل'),
        content:SingleChildScrollView(child:Text(errors.join('\n\n'))),
        actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('إغلاق'))]));
      return;
    }
    final generation=++_generation;
    final port=ReceivePort();_port=port;
    setState((){_generating=true;_progress=0;_notice='جاري إنشاء الجدول وتحسينه';_selected=null;});
    _subscription=port.listen((dynamic raw){
      if(!mounted||generation!=_generation)return;
      final m=raw as Map;
      if(m['error']!=null){_message('تعذر إنشاء الجدول');_stop();return;}
      if(m['done']==true){_stop();return;}
      final result=Map<String,int>.from(m['map'] as Map);
      if(TimetableEngine(_problem).validate(result,complete:false).isEmpty){
        setState((){_placed=result;_progress=(m['progress'] as num).toDouble();});
      }
    });
    try{
      final isolate=await Isolate.spawn(timetableWorker,
        [port.sendPort,_problem.toJson(),_strategy.index,_budget,_placed]);
      if(!mounted||generation!=_generation){isolate.kill(priority:Isolate.immediate);return;}
      _isolate=isolate;
    }catch(_){if(mounted&&generation==_generation){_message('تعذر تشغيل محرك الجدولة');_stop();}}
  }
  void _stop(){
    _generation++;_isolate?.kill(priority:Isolate.immediate);_isolate=null;
    _subscription?.cancel();_subscription=null;_port?.close();_port=null;
    if(!mounted)return;
    setState((){
      _generating=false;_undo.clear();_redo.clear();
      final missing=_problem.events.length-_placed.length;
      _notice=missing==0&&TimetableEngine(_problem).validate(_placed).isEmpty?'تم توزيع جميع الحصص؛ راجع جودة الجدول':'بقيت $missing حصة غير موزعة. النتيجة غير قابلة للاعتماد.';
    });unawaited(_save());
  }
  void _move(String event,int slot){
    final next=TimetableEngine(_problem).move(_placed,event,slot);
    if(next==null){_message('النقل يسبب تعارضاً أو يخالف قيداً إلزامياً');return;}
    _change((){
      _undo.add(Map.of(_placed));_redo.clear();_placed=next;_selected=null;
    },invalidate:false);
  }
  void _history(bool undo){
    final from=undo?_undo:_redo,to=undo?_redo:_undo;
    if(from.isEmpty)return;
    _change((){to.add(Map.of(_placed));_placed=from.removeLast();_selected=null;},invalidate:false);
  }
  Future<void> _archive()async{
    final name=await _ask('اسم النسخة المؤرشفة','جدول $_year');
    if(name==null||name.isEmpty||!mounted)return;
    // JSON round-trip detaches snapshots from editable draft collections.
    final snap=Map<String,dynamic>.from(jsonDecode(jsonEncode(_snapshot())) as Map);
    _change(()=>_archives.add({'name':name,'date':DateTime.now().toIso8601String(),'snapshot':snap}),invalidate:false);
  }
  Future<void> _openArchive(Map<String,dynamic> a)async{
    if(!await _confirm('استعادة النسخة','سيتم استبدال المسودة الحالية بالنسخة المحفوظة.'))return;
    if(!mounted)return;
    try{_change(()=>_apply(a['snapshot'] as Map),invalidate:false);}
    catch(_){_message('تعذر استعادة النسخة');}
  }
  Future<void> _backup()async{
    await EmisFileStorage.saveBytes(dialogTitle:'حفظ نسخة احتياطية',fileName:'timetable.json',
      bytes:utf8.encode(jsonEncode({'current':_snapshot(),'archives':_archives})));
  }
  Future<void> _restoreBackup()async{
    try{
      final picked=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['json'],withData:true);
      if(picked==null||!mounted)return;
      final bytes=picked.files.single.bytes;
      if(bytes==null||bytes.length>10000000)throw const FormatException('backup');
      final raw=jsonDecode(utf8.decode(bytes)) as Map;
      if((raw['current'] as Map)['schoolId']!=widget.schoolId)throw const FormatException('school');
      if(!await _confirm('استعادة النسخة الاحتياطية','سيتم استبدال المسودة والأرشيف الحاليين.'))return;
      if(!mounted)return;
      final archives=(raw['archives'] as List? ?? []).map((a)=>Map<String,dynamic>.from(a as Map)).toList();
      if(archives.any((a)=>(a['snapshot'] as Map)['schoolId']!=widget.schoolId))throw const FormatException('school');
      _change((){_apply(raw['current'] as Map);_archives=archives;},invalidate:false);
    }catch(_){_message('نسخة احتياطية غير صالحة أو تخص مدرسة أخرى');}
  }

  TimetableTable _table(String view,{String? selected}){
    final events=_problem.events;
    final at=<String,TimetableAssignment>{};
    for(final e in _placed.entries){
      final a=events[e.key];if(a==null)continue;
      at['${a.roomId}|${e.value}']=a;
      at['${a.teacherId}|${e.value}|t']=a;
    }
    String roomCell(String id,int slot){
      final a=at['$id|$slot'];return a==null?'—':'${a.subject}\n${a.teacher}';
    }
    if(view=='room'||view=='teacher'){
      final teacher=view=='teacher',id=selected??(teacher?_teacher:_room)??'';
      return TimetableTable('جدول ${teacher?_teachers[id]??id:_rooms[id]??id}',
        ['الدرس',..._days],[for(var p=0;p<_periods;p++)[
          '${p+1}',for(var d=0;d<_days.length;d++)
          if(teacher) (() {final a=at['$id|${d*_periods+p}|t'];return a==null?'—':'${a.room}\n${a.subject}';})()
          else roomCell(id,d*_periods+p)
        ]]);
    }
    if(view=='free'){
      return TimetableTable('المدرسون المتفرغون',['اليوم / الدرس','المدرسون المتاحون'],
        [for(var s=0;s<_problem.slots;s++)[_slot(s),_teachers.entries.where((e)=>
          !at.containsKey('${e.key}|$s|t')&&!(_blocked[e.key]??[]).contains(s)).map((e)=>e.value).join('، ')]]);
    }
    return TimetableTable('الجدول العام',['اليوم / الدرس',..._rooms.values],
      [for(var s=0;s<_problem.slots;s++)[_slot(s),for(final id in _rooms.keys)roomCell(id,s)]]);
  }
  Future<void> _export()async{
    final engine=TimetableEngine(_problem);
    if(engine.preflight().isNotEmpty||engine.validate(_placed).isNotEmpty||_problem.events.isEmpty){
      _message('لا يمكن اعتماد أو تصدير جدول ناقص أو متعارض');return;
    }
    var mode=_view,format='Excel',logo=_logo,border=_border,font=_fontSize;
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,update)=>AlertDialog(
      title:const Text('تصدير وطباعة'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        DropdownButtonFormField<String>(value:mode,items:const [
          DropdownMenuItem(value:'school',child:Text('الجدول العام')),
          DropdownMenuItem(value:'room',child:Text('الشعبة المختارة')),
          DropdownMenuItem(value:'teacher',child:Text('المدرس المختار')),
          DropdownMenuItem(value:'allRooms',child:Text('جميع الشعب')),
          DropdownMenuItem(value:'allTeachers',child:Text('جميع المدرسين')),
          DropdownMenuItem(value:'free',child:Text('المدرسون المتفرغون'))],onChanged:(v){if(v!=null)update(()=>mode=v);}),
        DropdownButtonFormField<String>(value:format,items:const [
          DropdownMenuItem(value:'Excel',child:Text('Excel')),
          DropdownMenuItem(value:'PDF',child:Text('PDF — حفظ')),
          DropdownMenuItem(value:'Print',child:Text('PDF — معاينة وطباعة'))],onChanged:(v){if(v!=null)update(()=>format=v);}),
        SwitchListTile(title:const Text('شعار الوزارة'),value:logo,onChanged:(v)=>update(()=>logo=v)),
        DropdownButtonFormField<int>(value:border,decoration:const InputDecoration(labelText:'سمك الحدود'),
          items:const [DropdownMenuItem(value:1,child:Text('خفيف')),DropdownMenuItem(value:2,child:Text('متوسط')),
            DropdownMenuItem(value:3,child:Text('سميك'))],onChanged:(v){if(v!=null)update(()=>border=v);}),
        DropdownButtonFormField<int>(value:font,decoration:const InputDecoration(labelText:'حجم الخط'),
          items:[for(var i=9;i<=14;i++)DropdownMenuItem(value:i,child:Text('$i'))],
          onChanged:(v){if(v!=null)update(()=>font=v);}),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('تصدير'))])));
    if(ok!=true||!mounted)return;
    if((mode=='room'&&_room==null)||(mode=='teacher'&&_teacher==null)){_message('اختر الشعبة أو المدرس في العرض أولاً');return;}
    setState((){_busy=true;_logo=logo;_border=border;_fontSize=font;});
    unawaited(_save());
    try{
      final tables=mode=='allRooms'?[for(final id in _rooms.keys)_table('room',selected:id)]:
        mode=='allTeachers'?[for(final id in _teachers.keys)_table('teacher',selected:id)]:[_table(mode)];
      final exporter=TimetableExport(school:widget.schoolName,year:_year,principal:_principal,
        logo:logo,border:border,fontSize:font);
      final bytes=format=='Excel'?await exporter.excel(tables):await exporter.pdfBytes(tables);
      if(format=='Print'){await Printing.layoutPdf(onLayout:(_)=>bytes);}
      else{final result=await EmisFileStorage.saveBytes(dialogTitle:'حفظ جدول الدروس',
        fileName:'جدول_الدروس.${format=='Excel'?'xlsx':'pdf'}',bytes:bytes);
        if(result!=null)_message('تم حفظ الجدول');}
    }catch(_){_message('تعذر تصدير الجدول');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Widget _button(String label,IconData icon,VoidCallback action)=>OutlinedButton.icon(
    onPressed:_locked?null:action,icon:Icon(icon),label:Text(label));
  Widget _section(String title,IconData icon,List<Widget> children)=>EmisSection(
    title:title,icon:icon,accent:EmisDesign.blue,children:children);

  Widget _schedule(){
    if(_rooms.isEmpty)return const Text('لا توجد شعب');
    final events=_problem.events;
    final roomIds=_view=='room'?[_room??_rooms.keys.first]:_rooms.keys.toList();
    final bySlot=<String,String>{};
    for(final e in _placed.entries){
      final a=events[e.key];if(a!=null)bySlot['${a.roomId}|${e.value}']=e.key;
    }
    if(_view=='teacher'||_view=='free'){
      final table=_table(_view,selected:_teacher??_teachers.keys.firstOrNull);
      return SingleChildScrollView(scrollDirection:Axis.horizontal,child:DataTable(
        columns:[for(final h in table.headers)DataColumn(label:Text(h))],
        rows:[for(final r in table.rows)DataRow(cells:[for(final c in r)DataCell(
          SizedBox(width:_view=='free'&&r.indexOf(c)==1?460:110,child:Text(c,maxLines:4,overflow:TextOverflow.ellipsis)))])]));
    }
    return SingleChildScrollView(scrollDirection:Axis.horizontal,child:DataTable(
      dataRowMinHeight:62,dataRowMaxHeight:78,
      columns:[const DataColumn(label:Text('اليوم / الدرس')),
        for(final id in roomIds)DataColumn(label:Text(_rooms[id]??id))],
      rows:[for(var s=0;s<_problem.slots;s++)DataRow(cells:[
        DataCell(Text(_slot(s))),for(final id in roomIds)DataCell(
          Builder(builder:(c){
            final event=bySlot['$id|$s'],a=events[event];
            return DragTarget<String>(onWillAcceptWithDetails:(d)=>!_locked&&events[d.data]?.roomId==id,
              onAcceptWithDetails:(d)=>_move(d.data,s),builder:(c,candidates,rejected){
                final tile=Container(width:110,padding:const EdgeInsets.all(4),
                  decoration:BoxDecoration(border:Border.all(color:_selected!=null&&_selected==event?
                    Theme.of(context).colorScheme.primary:Theme.of(context).dividerColor),
                    borderRadius:BorderRadius.circular(6)),
                  child:Text(a==null?'—':'${_fixed.containsKey(event)?'🔒 ':''}${a.subject}\n${a.teacher}',
                    maxLines:3,overflow:TextOverflow.ellipsis,textAlign:TextAlign.center));
                return InkWell(onTap:_locked?null:(){
                  if(_selected==event&&event!=null){setState(()=>_selected=null);}
                  else if(_selected!=null&&events[_selected]?.roomId==id){_move(_selected!,s);}
                  else if(event!=null){setState(()=>_selected=event);}
                },child:event==null||_fixed.containsKey(event)||_locked?tile:LongPressDraggable<String>(
                  data:event,feedback:Material(child:tile),child:tile));
              });
          }),
        ),
      ])]));
  }

  @override
  Widget build(BuildContext context){
    final count=_problem.events.length;
    return Directionality(textDirection:TextDirection.rtl,child:EmisPageScaffold(
      appBar:EmisPageAppBar(title:const Text('إدارة الجداول المدرسية'),icon:Icons.calendar_month_rounded),
      body:_loading?const Center(child:CircularProgressIndicator()):ListView(
        padding:const EdgeInsets.all(16),children:[
          _section(widget.schoolName,Icons.school_rounded,[
            Text('العام الدراسي: $_year'),
            Text('${_rooms.length} شعبة • ${_teachers.length} مدرس • $count حصة أسبوعية'),
            if(_notice.isNotEmpty)Text(_notice),
            if(_busy)const LinearProgressIndicator(),
            Wrap(spacing:6,runSpacing:6,children:[
              _button('استيراد من EMIS',Icons.cloud_download_rounded,_import),
              _button('إعدادات الدوام',Icons.settings_rounded,_settings),
              _button('إضافة شعبة',Icons.add,()=>_addCatalog('room')),
              _button('إضافة مدرس',Icons.person_add,()=>_addCatalog('teacher')),
              _button('إضافة مادة',Icons.book,()=>_addCatalog('subject')),
              _button('إدارة القوائم المحلية',Icons.edit_note,_catalog),
            ]),
          ]),
          const SizedBox(height:10),
          _section('توزيع المدرسين والنصاب',Icons.groups_rounded,[
            Text('${_rows.where((a)=>a.hours<=0||a.teacherId.isEmpty).length} توزيع يحتاج إلى استكمال'),
            TextField(enabled:!_locked,decoration:const InputDecoration(labelText:'بحث في التوزيعات',prefixIcon:Icon(Icons.search)),
              onChanged:(v)=>setState(()=>_query=v.trim())),
            _button('إضافة توزيع محلي',Icons.add,_editAssignment),
            ExpansionTile(title:Text('عرض التوزيعات (${_rows.length})'),
              children:[for(final a in _rows.where((a)=>'${a.room} ${a.subject} ${a.teacher}'.contains(_query)))
                ListTile(title:Text('${a.room} — ${a.subject}'),
                  subtitle:Text('${a.teacher} • ${a.hours==0?'النصاب غير محدد':'${a.hours} حصة'}'),
                  onTap:_locked?null:()=>_editAssignment(a),
                  trailing:IconButton(icon:const Icon(Icons.delete_outline),onPressed:_locked?null:()async{
                    if(await _confirm('حذف توزيع محلي','لن يتغير توزيع المدرس في EMIS.')&&mounted){
                      _change((){_rows.removeWhere((r)=>r.id==a.id);_fixed.removeWhere((k,v)=>k.startsWith('${a.id}:'));_resources.remove(a.id);});
                    }
                  })),
              ]),
          ]),
          const SizedBox(height:10),
          _section('القيود والاستثناءات',Icons.rule_rounded,[
            Wrap(spacing:6,runSpacing:6,children:[
              _button('منع أيام أو حصص مدرس',Icons.block,_blockTeacher),
              _button('تثبيت حصة إجبارية',Icons.lock_outline,_force),
              _button('المختبرات والمرافق المشتركة',Icons.meeting_room,_resource),
              _button('تفضيلات جودة الجدول',Icons.tune,_preferences),
            ]),
            for(final e in _teacherLimits.entries)ListTile(title:Text(_teachers[e.key]??e.key),
              subtitle:Text('الحد اليومي: ${e.value} حصص'),trailing:IconButton(icon:const Icon(Icons.delete_outline),
                onPressed:_locked?null:()=>_change(()=>_teacherLimits.remove(e.key)))),
            for(final e in _resources.entries)ListTile(title:Text(e.value),
              subtitle:Text(_rows.where((a)=>a.id==e.key).map((a)=>'${a.room} / ${a.subject}').join()),
              trailing:IconButton(icon:const Icon(Icons.delete_outline),onPressed:_locked?null:()=>_change(()=>_resources.remove(e.key)))),
            for(final e in _blocked.entries)ListTile(title:Text(_teachers[e.key]??e.key),
              subtitle:Text('${e.value.length} وقت ممنوع'),
              trailing:IconButton(icon:const Icon(Icons.delete_outline),onPressed:_locked?null:()=>_change(()=>_blocked.remove(e.key)))),
            for(final e in _fixed.entries)ListTile(title:Text('${_problem.events[e.key]?.room??''} — ${_problem.events[e.key]?.subject??''}'),
              subtitle:Text(_slot(e.value)),trailing:IconButton(icon:const Icon(Icons.lock_open),
                onPressed:_locked?null:()=>_change(()=>_fixed.remove(e.key),invalidate:false))),
          ]),
          const SizedBox(height:10),
          _section('إنشاء الجدول الذكي',Icons.auto_awesome,[
            DropdownButtonFormField<TimetableStrategy>(isExpanded:true,value:_strategy,
              decoration:const InputDecoration(labelText:'خوارزمية الجدولة'),
              items:[for(final e in timetableStrategyLabels.entries)DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis))],
              onChanged:_locked?null:(v){if(v!=null)_change(()=>_strategy=v,invalidate:false);}),
            DropdownButtonFormField<int>(value:_budget,decoration:const InputDecoration(labelText:'ميزانية وقت البحث'),
              items:const [DropdownMenuItem(value:10000,child:Text('سريع — 10 ثوانٍ')),
                DropdownMenuItem(value:30000,child:Text('ذكي — 30 ثانية')),
                DropdownMenuItem(value:60000,child:Text('متقدم — دقيقة')),
                DropdownMenuItem(value:300000,child:Text('متقدم — 5 دقائق'))],
              onChanged:_locked?null:(v){if(v!=null)_change(()=>_budget=v,invalidate:false);}),
            if(_generating)...[LinearProgressIndicator(value:_progress),Text('${(_progress*100).round()}%'),
              OutlinedButton.icon(onPressed:_stop,icon:const Icon(Icons.stop),label:const Text('إيقاف والاحتفاظ بأفضل نتيجة'))]
            else FilledButton.icon(onPressed:_locked?null:_generate,icon:const Icon(Icons.play_arrow),label:const Text('إنشاء / تحسين الجدول')),
            Text('موزعة: ${_placed.length} من $count — غير موزعة: ${count-_placed.length}'),
            if(count>0&&TimetableEngine(_problem).validate(_placed).isEmpty)
              const Text('اجتاز الجدول فحص القيود الإلزامية'),
          ]),
          const SizedBox(height:10),
          _section('عرض وتعديل الجدول',Icons.calendar_view_week,[
            DropdownButtonFormField<String>(value:_view,items:const [
              DropdownMenuItem(value:'school',child:Text('الجدول العام')),
              DropdownMenuItem(value:'room',child:Text('جدول الشعبة')),
              DropdownMenuItem(value:'teacher',child:Text('جدول المدرس')),
              DropdownMenuItem(value:'free',child:Text('المدرسون المتفرغون'))],
              onChanged:_locked?null:(v){if(v!=null)setState((){_view=v;_selected=null;
                _room??=_rooms.keys.firstOrNull;_teacher??=_teachers.keys.firstOrNull;});}),
            if(_view=='room')DropdownButtonFormField<String>(isExpanded:true,value:_rooms.containsKey(_room)?_room:null,
              items:[for(final e in _rooms.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],
              onChanged:_locked?null:(v)=>setState((){_room=v;_selected=null;})),
            if(_view=='teacher')DropdownButtonFormField<String>(isExpanded:true,value:_teachers.containsKey(_teacher)?_teacher:null,
              items:[for(final e in _teachers.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],
              onChanged:_locked?null:(v)=>setState(()=>_teacher=v)),
            const Text('اضغط الحصة ثم المكان المطلوب في الشعبة نفسها، أو اضغط مطولاً واسحبها. يمكنك تثبيت الحصة المحددة من الزر أدناه.'),
            Wrap(spacing:6,children:[
              if(_selected!=null&&_placed.containsKey(_selected)) _button(
                _fixed.containsKey(_selected)?'إلغاء التثبيت':'تثبيت الحصة المحددة',Icons.lock_outline,(){
                  final id=_selected!;
                  _change((){if(_fixed.containsKey(id)){_fixed.remove(id);}else{_fixed[id]=_placed[id]!;}
                    _selected=null;_undo.clear();_redo.clear();},invalidate:false);
                }),
              _button('تراجع',Icons.undo,()=>_history(true)),
              _button('إعادة',Icons.redo,()=>_history(false)),
              _button('تصدير وطباعة',Icons.print,_export),
            ]),
            if(_placed.isNotEmpty)_schedule(),
          ]),
          const SizedBox(height:10),
          _section('أرشيف الجداول والنسخ الاحتياطي',Icons.archive_rounded,[
            Wrap(spacing:6,runSpacing:6,children:[
              _button('حفظ نسخة في الأرشيف',Icons.save,_archive),
              _button('نسخة احتياطية',Icons.download,_backup),
              _button('استعادة نسخة',Icons.upload,_restoreBackup),
            ]),
            for(final a in _archives)ListTile(title:Text('${a['name']}'),
              subtitle:Text('${(a['snapshot'] as Map)['year']} — ${a['date']}'),
              onTap:_locked?null:()=>_openArchive(a),
              trailing:IconButton(icon:const Icon(Icons.delete_outline),onPressed:_locked?null:()async{
                if(await _confirm('حذف النسخة','هل تريد حذف هذه النسخة من الأرشيف؟')&&mounted)
                  _change(()=>_archives.remove(a),invalidate:false);
              })),
          ]),
        ])));
  }
}
