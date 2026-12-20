import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_core.dart';
import 'emis_file_storage.dart';
import 'emis_options.dart';
import 'emis_page_design.dart';
import 'emis_roster_requests.dart';
import 'grade_report_export.dart';
import 'oral_exam_export.dart';
import 'oral_exam_models.dart';
import 'student_name_formatter.dart';

class OralExamScreen extends StatefulWidget {
  final String token, schoolId, schoolName;
  final List<dynamic> allStudents;
  final bool guest;
  const OralExamScreen({super.key, required this.token, required this.schoolId,
    required this.schoolName, required this.allStudents, this.guest = false});

  @override
  State<OralExamScreen> createState() => _OralExamScreenState();
}

class _OralExamScreenState extends State<OralExamScreen> {
  final _principal = TextEditingController();
  final _school = TextEditingController();
  final _year = TextEditingController();
  final _teacher = TextEditingController();
  final _auditor = TextEditingController();
  final _committee = TextEditingController();
  final Map<String,List<OralField>> _custom = {};
  final Map<String,OralReportRow> _marks = {};
  final Set<String> _subjects = {...oralSubjects.take(3)};
  final List<String> _extraSubjects = [];
  List<OralStudent> _students = [];
  String? _stage, _room;
  String _exam = 'نصف السنة';
  String _status = '';
  int _profile = 0, _missing = 0;
  bool _loading = false, _busy = false, _details = true, _words = true,
      _notes = true, _logo = true, _blank = true, _summary = false,
      _confirmed = false, _profileKnown = false;

  String get _prefKey => 'oral_exam_templates_v1_${widget.schoolId}';
  Map<String,String> get _headers => {
    'Authorization': widget.token.toLowerCase().startsWith('bearer ')
        ? widget.token : 'Bearer ${widget.token}',
    'Accept': 'application/json, text/plain, */*',
  };

  List<String> get _stages => _students.map((s)=>s.stage).toSet().toList()..sort();
  List<String> get _rooms => _students.where((s)=>s.stage==_stage)
      .map((s)=>s.room).toSet().toList()..sort();
  List<OralStudent> get _selected => _students.where((s)=>s.stage==_stage &&
      (_room==null || s.room==_room)).toList()
    ..sort((a,b)=>a.name.compareTo(b.name));
  String _key(String subject) => jsonEncode([_exam,_profile,subject]);
  String _markKey(String subject, OralStudent s) =>
      jsonEncode([_year.text.trim(),_exam,_profile,subject,s.stage,s.room,s.id]);
  List<OralField> _fields(String subject) =>
      _custom[_key(subject)] ?? oralPreset(_profile,subject);
  List<String> get _available => [...oralSubjects,..._extraSubjects].toSet().toList();

  @override
  void initState() {
    super.initState();
    _school.text=widget.schoolName;
    final now=DateTime.now();
    final y=now.month>=8?now.year:now.year-1;
    _year.text='$y-${y+1}';
    if(widget.guest) {
      _principal.text='أحمد عبد الله حسن';
    } else {
      for(final entry in AppCore.sessionActiveAcademicYear) {
        final value=oralFirst(entry,['name','academicYearName','title','label','displayName']);
        if(value.isNotEmpty) { _year.text=value; break; }
      }
    }
    _parse(widget.allStudents);
    _loadTemplates();
    if(!widget.guest) _refresh();
  }

  @override
  void dispose() {
    for(final c in [_principal,_school,_year,_teacher,_auditor,_committee]) { c.dispose(); }
    super.dispose();
  }

  String _catalogLabel(dynamic item) {
    if(item is Map) return oralFirst(item,[
      'name','stageName','classRoomName','classroomName','title','label','displayName']);
    return oralText(item);
  }

  String _resolve(Map row,List<String> keys,List<dynamic> catalog) {
    for(final k in keys) {
      final raw=row[k];
      final label=_catalogLabel(raw);
      final candidate=label.isEmpty&&raw is Map
          ? oralFirst(raw,['id','value','stageId','classRoomId','classroomId']) : label;
      if(candidate.isEmpty) continue;
      if(RegExp(r'^\d+
        for(final e in catalog.whereType<Map>()) {
          if(oralFirst(e,['id','value','stageId','classRoomId'])==candidate) {
            final resolved=_catalogLabel(e);
            if(resolved.isNotEmpty) return resolved;
          }
        }
        continue;
      }
      return candidate;
    }
    return '';
  }

  void _parse(List<dynamic> source) {
    final results=<OralStudent>[];
    final seen=<String>{};
    var missing=0;
    for(final raw in source.whereType<Map>()) {
      final stage=_resolve(raw,['_stageName','studentStage','stageName','stage',
        'stageDisplayName','stageId','studentStageId'],AppCore.sessionSchoolStages);
      var sid=oralFirst(raw,['stageId','studentStageId']);
      if(sid.isEmpty) {
        for(final e in AppCore.sessionSchoolStages) {
          if(_catalogLabel(e)==stage) {
            sid=oralFirst(e,['id','stageId','value']); break;
          }
        }
      }
      final roomCatalog=<dynamic>[
        ...?AppCore.cachedClassRoomsByStage[sid],
        for(final entry in AppCore.sessionRoomsByStageSubject.entries)
          if(entry.key.startsWith('$sid:')) ...entry.value,
      ];
      final room=_resolve(raw,['_classRoomName','classRoomName','classroomName',
        'classRoom','classroom','room','sectionName','section','classRoomId','classroomId'],
        roomCatalog);
      final name=oralStudentName(raw);
      final id=oralFirst(raw,['id','studentId','studentID']);
      if(stage.isEmpty||room.isEmpty||name.isEmpty||id.isEmpty) { missing++; continue; }
      if(seen.add(id)) results.add(OralStudent(id,name,stage,room));
    }
    _students=results;
    _missing=missing;
    if(!_stages.contains(_stage)) _stage=_stages.isEmpty?null:_stages.first;
    if(!_rooms.contains(_room)) _room=null;
    final detected=oralProfileFor(_stage??'');
    _profileKnown=detected!=null;
    if(detected!=null) _profile=detected;
    _confirmed=false;
  }

  Future<void> _loadTemplates() async {
    try {
      final p=await SharedPreferences.getInstance();
      final raw=p.getString(_prefKey);
      if(raw==null||!mounted) return;
      final data=jsonDecode(raw);
      if(data is! Map) return;
      final parsed=<String,List<OralField>>{};
      for(final e in data.entries) {
        if(e.value is! List) continue;
        final fields=<OralField>[];
        for(final f in (e.value as List).whereType<Map>()) {
          final label=oralText(f['label']);
          final max=int.tryParse(oralText(f['max']));
          if(label.isNotEmpty&&max!=null&&max>0&&max<=100) fields.add(OralField(label,max));
        }
        if(fields.isNotEmpty&&fields.length<=8&&fields.fold<int>(0,(a,b)=>a+b.max)<=100) {
          parsed[e.key.toString()]=fields;
        }
      }
      setState((){
        _custom.addAll(parsed);
        for(final k in parsed.keys) {
          final key=jsonDecode(k);
          if(key is List&&key.length==3&&key[2] is String&&!_available.contains(key[2])) {
            _extraSubjects.add(key[2] as String);
          }
        }
      });
    } catch(_) { /* Keep usable defaults when stored templates are invalid. */ }
  }

  Future<void> _persistTemplates() async {
    final p=await SharedPreferences.getInstance();
    await p.setString(_prefKey,jsonEncode(_custom.map((k,v)=>MapEntry(k,
      v.map((f)=>{'label':f.label,'max':f.max}).toList()))));
  }

  Future<void> _refresh() async {
    if(_loading||widget.guest) return;
    setState(()=>_loading=true);
    final errors=<String>[];
    try {
      final response=await http.get(Uri.parse(
        'https://emis.moedu.gov.iq/api/school/getschoolinformation/${Uri.encodeComponent(widget.schoolId)}'),
        headers:_headers).timeout(const Duration(seconds:20));
      if(response.statusCode!=200) throw StateError('HTTP ${response.statusCode}');
      final data=EmisOptions.unwrap(jsonDecode(utf8.decode(response.bodyBytes)));
      if(data is! Map) throw const FormatException('بيانات المدرسة غير متاحة');
      final director=GradeReportExport.principalFromSchoolInformation(data);
      final name=oralFirst(data,['schoolName','name','entityName','title','schoolArabicName']);
      if(mounted) {
        if(director.isNotEmpty) _principal.text=director;
        if(name.isNotEmpty) _school.text=name;
        if(director.isEmpty) errors.add('اسم المدير غير متاح؛ أدخله يدوياً.');
      }
    } catch(_) { errors.add('تعذر جلب اسم المدير؛ يمكن إدخاله يدوياً.'); }
    try {
      final uri=Uri.https('emis.moedu.gov.iq','/api/student/getstudents',{
        'page':'1','rowsPerPage':'5000','sortBy':'id','sortOrder':'desc','entityId':widget.schoolId,
      });
      final data=EmisRosterRequests.decodeRoster(await EmisRosterRequests.get(uri,_headers));
      if(mounted) setState((){
        final previous=<String,Map>{
          for(final row in widget.allStudents.whereType<Map>())
            oralFirst(row,['id','studentId','studentID']):row,
        };
        _parse(data.map((row){
          final id=oralFirst(row,['id','studentId','studentID']);
          return <dynamic,dynamic>{
            ...?previous[id],
            ...row,
          };
        }).toList());
      });
      if(data.length>=5000) errors.add('بلغت القائمة حد 5000؛ تحقق من اكتمالها.');
    } catch(_) { errors.add('تعذر تحديث الطلاب؛ تعرض بيانات الجلسة الحالية.'); }
    if(mounted) setState((){_loading=false;_status=errors.join('\n');});
  }

  void _message(String value) {
    if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(value)));
  }

  Future<void> _editTemplate(String subject) async {
    final initial=_fields(subject);
    final labels=initial.map((f)=>TextEditingController(text:f.label)).toList();
    final maxima=initial.map((f)=>TextEditingController(text:'${f.max}')).toList();
    final trash=<TextEditingController>[];
    String error='';
    final result=await showDialog<List<OralField>>(context:context,builder:(ctx)=>
      StatefulBuilder(builder:(ctx,local)=>AlertDialog(
        title:Text('توزيع الدرجات — $subject'),
        content:SizedBox(width:500,child:SingleChildScrollView(child:Column(
          mainAxisSize:MainAxisSize.min,children:[
            const Text('قالب استرشادي؛ عدّله حسب تعليمات المدرسة. الحد الأقصى 8 حقول و100 درجة.'),
            for(var i=0;i<labels.length;i++) Row(children:[
              Expanded(child:TextField(controller:labels[i],
                decoration:const InputDecoration(labelText:'الحقل'))),
              const SizedBox(width:8),
              SizedBox(width:70,child:TextField(controller:maxima[i],
                keyboardType:TextInputType.number,
                decoration:const InputDecoration(labelText:'الدرجة'))),
              IconButton(icon:const Icon(Icons.remove_circle_outline),onPressed:labels.length==1?null:
                ()=>local((){trash.add(labels.removeAt(i));trash.add(maxima.removeAt(i));})),
            ]),
            TextButton.icon(onPressed:labels.length>=8?null:()=>local((){
              labels.add(TextEditingController()); maxima.add(TextEditingController(text:'5'));
            }),icon:const Icon(Icons.add),label:const Text('إضافة حقل')),
            if(error.isNotEmpty) Text(error,style:TextStyle(color:Theme.of(ctx).colorScheme.error)),
          ],
        ))),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),
          TextButton(onPressed:()=>Navigator.pop(ctx,oralPreset(_profile,subject)),child:const Text('استعادة القالب')),
          FilledButton(onPressed:(){
            final fields=<OralField>[];
            for(var i=0;i<labels.length;i++){
              final label=labels[i].text.trim();
              final max=int.tryParse(AppCore.normalizeDigitsOnly(maxima[i].text));
              if(label.isEmpty||label.length>36||max==null||max<=0||max>100){
                local(()=>error='أدخل عنواناً مختصراً ودرجة صحيحة موجبة.');return;
              }
              fields.add(OralField(label,max));
            }
            if(fields.fold<int>(0,(a,b)=>a+b.max)>100 ||
              fields.map((f)=>f.label).toSet().length!=fields.length){
              local(()=>error='لا تكرر الحقول ولا تتجاوز 100 درجة.');return;
            }
            Navigator.pop(ctx,fields);
          },child:const Text('اعتماد')),
        ],
      )));
    // Dialog route may still be animating; let its TextFields detach first.
    await Future<void>.delayed(const Duration(milliseconds:300));
    for(final c in [...labels,...maxima,...trash]) { c.dispose(); }
    if(result==null||!mounted) return;
    setState((){
      _custom[_key(subject)]=result;
      for(final student in _students) { _marks.remove(_markKey(subject,student)); }
      _confirmed=false;
    });
    try { await _persistTemplates(); } catch(_) { _message('تعذر حفظ القالب؛ يبقى متاحاً في هذه الجلسة.'); }
  }

  Future<void> _addSubject() async {
    final c=TextEditingController();
    final name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('إضافة مادة شفوية'),
      content:TextField(controller:c,decoration:const InputDecoration(labelText:'اسم المادة')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,c.text.trim()),child:const Text('إضافة'))],
    ));
    await Future<void>.delayed(const Duration(milliseconds:300)); c.dispose();
    if(!mounted||name==null||name.isEmpty||name.length>60) return;
    setState((){
      if(!_available.contains(name)) _extraSubjects.add(name);
      _subjects.add(name);_confirmed=false;
    });
    await _editTemplate(name);
  }

  Future<void> _editMarks(String subject, OralStudent student) async {
    final fields=_fields(subject);
    final key=_markKey(subject,student);
    final prior=_marks[key];
    final controllers=List.generate(fields.length,(i)=>TextEditingController(
      text:prior!=null&&prior.marks.length==fields.length?prior.marks[i]?.toString()??'':''));
    final note=TextEditingController(text:prior?.notes??'');
    String error='';
    final row=await showDialog<OralReportRow>(context:context,builder:(ctx)=>
      StatefulBuilder(builder:(ctx,local)=>AlertDialog(
        title:Text(student.name),
        content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          Text(subject),
          for(var i=0;i<fields.length;i++) TextField(controller:controllers[i],
            keyboardType:TextInputType.number,decoration:InputDecoration(
              labelText:'${fields[i].label} (من ${fields[i].max})')),
          TextField(controller:note,decoration:const InputDecoration(labelText:'الملاحظات'),maxLength:100),
          if(error.isNotEmpty) Text(error,style:TextStyle(color:Theme.of(ctx).colorScheme.error)),
        ])),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),
          FilledButton(onPressed:(){
            final values=<int?>[];
            for(var i=0;i<fields.length;i++){
              final raw=controllers[i].text.trim();
              if(raw.isEmpty){values.add(null);continue;}
              final v=int.tryParse(AppCore.normalizeDigitsOnly(raw));
              if(v==null||v<0||v>fields[i].max){
                local(()=>error='درجة ${fields[i].label} خارج النطاق.');return;
              }
              values.add(v);
            }
            Navigator.pop(ctx,OralReportRow(student.name,values,note.text.trim()));
          },child:const Text('حفظ الدرجة'))],
      )));
    await Future<void>.delayed(const Duration(milliseconds:300));
    for(final c in [...controllers,note]) { c.dispose(); }
    if(row!=null&&mounted) setState(()=>_marks[key]=row);
  }

  OralReportRow _row(String subject,OralStudent s) {
    final fields=_fields(subject);
    final saved=_marks[_markKey(subject,s)];
    if(!_blank&&saved!=null&&saved.marks.length==fields.length&&
        List.generate(fields.length,(i)=>saved.marks[i]==null||saved.marks[i]!<=fields[i].max)
          .every((v)=>v)) return saved;
    return OralReportRow(s.name,List<int?>.filled(fields.length,null),'');
  }

  List<OralReport> _reports() {
    final reports=<OralReport>[];
    final students=_selected;
    for(final room in students.map((s)=>s.room).toSet()){
      final group=students.where((s)=>s.room==room).toList();
      for(final subject in _subjects){
        reports.add(OralReport(_stage!,room,subject,_fields(subject),
          group.map((s)=>_row(subject,s)).toList()));
      }
      if(_summary){
        final subjects=_subjects.toList();
        for(var start=0;start<subjects.length;start+=6){
          final part=subjects.skip(start).take(6).toList();
          reports.add(OralReport(_stage!,room,'جامع',
            part.map((s)=>OralField(s,_fields(s).fold<int>(0,(a,b)=>a+b.max))).toList(),
            group.map((student)=>OralReportRow(student.name,
              part.map((s)=>_row(s,student).total).toList(),'')).toList(),summary:true));
        }
      }
    }
    return reports;
  }

  Future<void> _export(String type) async {
    if(_busy||_loading) return;
    if(_stage==null||_selected.isEmpty||_subjects.isEmpty||!_profileKnown){
      _message('حدد الصف والقالب والشعبة والمواد أولاً.');return;
    }
    if(_principal.text.trim().isEmpty||_school.text.trim().isEmpty||_year.text.trim().isEmpty){
      _message('أكمل اسم المدير والمدرسة والعام الدراسي.');return;
    }
    if(!_confirmed){_message('أكد توزيع الدرجات وفق تعليمات المدرسة أولاً.');return;}
    setState(()=>_busy=true);
    try {
      final config=OralExamExport(school:_school.text.trim(),year:_year.text.trim(),
        principal:composeThreePartStudentName(fullName:_principal.text.trim()),
        exam:_exam=='الدور الأول'&&oralMinisterial(_profile)?
          'نهاية السنة — كشف شفوي مدرسي غير وزاري':_exam,
        teacher:_teacher.text.trim(),auditor:_auditor.text.trim(),committee:_committee.text.trim(),
        details:_details,words:_words,notes:_notes,logo:_logo);
      final reports=_reports();
      final file='كشف_الشفوي_${_stage!}_${_room??"جميع الشعب"}_$_exam'
        .replaceAll(RegExp(r'[\\/:*?"<>|]'),'_');
      final Uint8List bytes=type=='excel'?await config.excel(reports):await config.pdfBytes(reports);
      if(!mounted)return;
      if(type=='preview'){
        await Navigator.push(context,MaterialPageRoute(builder:(_)=>Scaffold(
          appBar:AppBar(title:const Text('معاينة الكشف')),
          body:PdfPreview(build:(_)=>bytes,canChangePageFormat:false,canChangeOrientation:false,
            pdfFileName:'$file.pdf'),
        )));
      }else{
        final path=await EmisFileStorage.saveBytes(dialogTitle:'حفظ كشف الامتحان الشفوي',
          fileName:'$file.${type=="excel"?"xlsx":"pdf"}',bytes:bytes);
        if(path!=null)_message('تم حفظ الكشف بنجاح.');
      }
    }catch(e){_message('تعذر التصدير: $e');}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Widget _input(TextEditingController c,String label) => Padding(
    padding:const EdgeInsets.only(bottom:8),
    child:TextField(controller:c,onChanged:(_){if(c==_principal||c==_year)setState((){});},
      decoration:InputDecoration(labelText:label,border:const OutlineInputBorder())),
  );
  Widget _check(String text,bool value,ValueChanged<bool> change)=>
    CheckboxListTile(contentPadding:EdgeInsets.zero,title:Text(text),value:value,onChanged:(v)=>setState(()=>change(v??false)));

  @override
  Widget build(BuildContext context) => Directionality(textDirection:TextDirection.rtl,
    child:EmisPageScaffold(appBar:EmisPageAppBar(icon:Icons.record_voice_over,
      title:const Text('كشوف الامتحانات الشفوية'),actions:[
        if(!widget.guest)IconButton(icon:const Icon(Icons.refresh),onPressed:_loading||_busy?null:_refresh),
      ]),
      body:AbsorbPointer(absorbing:_busy||_loading,child:ListView(
        padding:const EdgeInsets.all(16),children:[
          if(_loading||_busy)const LinearProgressIndicator(),
          if(_status.isNotEmpty)Text(_status),
          if(_missing>0)Text('تنبيه: $_missing سجل بلا اسم أو صف أو شعبة أو رقم تعريفي؛ لم يُدرج في الكشف. تحقق من بيانات EMIS.'),
          const Text('بيانات المدرسة',style:TextStyle(fontWeight:FontWeight.bold,fontSize:17)),
          const SizedBox(height:8),
          _input(_school,'اسم المدرسة'),_input(_year,'العام الدراسي'),_input(_principal,'اسم المدير الثلاثي'),
          if(_principal.text.isNotEmpty)Text('الاسم المطبوع: ${composeThreePartStudentName(fullName:_principal.text)}'),
          const Divider(),
          DropdownButtonFormField<String>(value:_exam,isExpanded:true,
            decoration:const InputDecoration(labelText:'الامتحان'),
            items:['نصف السنة','الدور الأول'].map((s)=>DropdownMenuItem(value:s,child:Text(s))).toList(),
            onChanged:(s)=>setState((){_exam=s!;_confirmed=false;})),
          DropdownButtonFormField<String>(value:_stage,isExpanded:true,
            decoration:const InputDecoration(labelText:'الصف من سجلات الطلاب'),
            items:_stages.map((s)=>DropdownMenuItem(value:s,child:Text(s))).toList(),
            onChanged:(s)=>setState((){_stage=s;_room=null;final p=oralProfileFor(s??'');
              _profileKnown=p!=null;if(p!=null)_profile=p;_confirmed=false;})),
          DropdownButtonFormField<int>(value:_profileKnown?_profile:null,isExpanded:true,
            decoration:const InputDecoration(labelText:'قالب المرحلة والصف'),
            items:List.generate(oralProfiles.length,(i)=>DropdownMenuItem(value:i,child:Text(oralProfiles[i]))),
            onChanged:(v)=>setState((){_profile=v!;_profileKnown=true;_confirmed=false;})),
          DropdownButtonFormField<String>(value:_room??'',isExpanded:true,
            decoration:const InputDecoration(labelText:'الشعبة'),
            items:[const DropdownMenuItem(value:'',child:Text('جميع الشعب')),
              ..._rooms.map((s)=>DropdownMenuItem(value:s,child:Text(s)))],
            onChanged:(v)=>setState(()=>_room=v==''?null:v)),
          Text('عدد الطلاب المحددين: ${_selected.length}'),
          if(_exam=='الدور الأول'&&oralMinisterial(_profile))
            const Text('للصف المنتهي: هذا الكشف للاستخدام المدرسي فقط ولا تُضاف درجاته إلى الامتحان الوزاري تلقائياً.'),
          const Divider(),
          const Text('المواد والتوزيع',style:TextStyle(fontWeight:FontWeight.bold,fontSize:17)),
          const Text('اختر المواد التي تجري فيها امتحانات شفوية فعلاً. التوزيعات استرشادية وتحتاج تأكيد التعليمات المحلية.'),
          Row(children:[
            TextButton(onPressed:()=>setState((){_subjects.addAll(_available);_confirmed=false;}),child:const Text('تحديد الكل')),
            TextButton(onPressed:()=>setState((){_subjects.clear();_confirmed=false;}),child:const Text('إلغاء الكل')),
            const Spacer(),
            TextButton.icon(onPressed:_addSubject,icon:const Icon(Icons.add),label:const Text('مادة')),
          ]),
          for(final s in _available) Card(child:ListTile(
            leading:Checkbox(value:_subjects.contains(s),onChanged:(v)=>setState((){
              if(v==true){_subjects.add(s);}else{_subjects.remove(s);} _confirmed=false;
            })),
            title:Text(s),
            subtitle:Text(_fields(s).map((f)=>'${f.label} (${f.max})').join(' • ')),
            trailing:IconButton(icon:const Icon(Icons.edit),onPressed:()=>_editTemplate(s)),
          )),
          _check('أؤكد أن المواد والتوزيعات مطابقة لتعليمات المدرسة',_confirmed,(v)=>_confirmed=v),
          const Divider(),
          _check('كشف فارغ (للتسجيل اليدوي)',_blank,(v)=>_blank=v),
          if(!_blank) ...[
            const Text('الدرجات المدخلة محلية لهذه الجلسة فقط ولا تُرسل إلى EMIS.'),
            for(final subject in _subjects) ExpansionTile(title:Text(subject),children:[
              for(final student in _selected) ListTile(
                title:Text(student.name),
                subtitle:Text('الشعبة: ${student.room}'),
                trailing:Text(_row(subject,student).total?.toString()??'إدخال'),
                onTap:()=>_editMarks(subject,student)),
            ]),
          ],
          _check('إظهار تفاصيل توزيع الدرجات',_details,(v)=>_details=v),
          _check('الدرجة كتابةً',_words,(v)=>_words=v),
          _check('حقل الملاحظات',_notes,(v)=>_notes=v),
          _check('شعار وزارة التربية',_logo,(v)=>_logo=v),
          _check('إضافة كشف جامع للمواد المحددة',_summary,(v)=>_summary=v),
          _input(_teacher,'مدرس المادة (اختياري)'),_input(_auditor,'المدقق (اختياري)'),_input(_committee,'أعضاء اللجنة (اختياري)'),
          FilledButton.icon(onPressed:()=>_export('excel'),icon:const Icon(Icons.table_view),label:const Text('حفظ Excel')),
          FilledButton.icon(onPressed:()=>_export('pdf'),icon:const Icon(Icons.picture_as_pdf),label:const Text('حفظ PDF')),
          OutlinedButton.icon(onPressed:()=>_export('preview'),icon:const Icon(Icons.preview),label:const Text('معاينة وطباعة PDF')),
        ],
      )),
    ));
}
).hasMatch(candidate)) {
        for(final e in catalog.whereType<Map>()) {
          if(oralFirst(e,['id','value','stageId','classRoomId'])==label) {
            final resolved=_catalogLabel(e);
            if(resolved.isNotEmpty) return resolved;
          }
        }
        continue;
      }
      return label;
    }
    return '';
  }

  void _parse(List<dynamic> source) {
    final results=<OralStudent>[];
    final seen=<String>{};
    var missing=0;
    for(final raw in source.whereType<Map>()) {
      final stage=_resolve(raw,['_stageName','studentStage','stageName','stage',
        'stageDisplayName','stageId','studentStageId'],AppCore.sessionSchoolStages);
      final sid=oralFirst(raw,['stageId','studentStageId']);
      final roomCatalog=<dynamic>[
        ...?AppCore.cachedClassRoomsByStage[sid],
        for(final entry in AppCore.sessionRoomsByStageSubject.entries)
          if(entry.key.startsWith('$sid:')) ...entry.value,
      ];
      final room=_resolve(raw,['_classRoomName','classRoomName','classroomName',
        'classRoom','classroom','room','sectionName','section','classRoomId','classroomId'],
        roomCatalog);
      final name=oralStudentName(raw);
      final id=oralFirst(raw,['id','studentId','studentID']);
      if(stage.isEmpty||room.isEmpty||name.isEmpty||id.isEmpty) { missing++; continue; }
      if(seen.add(id)) results.add(OralStudent(id,name,stage,room));
    }
    _students=results;
    _missing=missing;
    if(!_stages.contains(_stage)) _stage=_stages.isEmpty?null:_stages.first;
    if(!_rooms.contains(_room)) _room=null;
    final detected=oralProfileFor(_stage??'');
    _profileKnown=detected!=null;
    if(detected!=null) _profile=detected;
    _confirmed=false;
  }

  Future<void> _loadTemplates() async {
    try {
      final p=await SharedPreferences.getInstance();
      final raw=p.getString(_prefKey);
      if(raw==null||!mounted) return;
      final data=jsonDecode(raw);
      if(data is! Map) return;
      final parsed=<String,List<OralField>>{};
      for(final e in data.entries) {
        if(e.value is! List) continue;
        final fields=<OralField>[];
        for(final f in (e.value as List).whereType<Map>()) {
          final label=oralText(f['label']);
          final max=int.tryParse(oralText(f['max']));
          if(label.isNotEmpty&&max!=null&&max>0&&max<=100) fields.add(OralField(label,max));
        }
        if(fields.isNotEmpty&&fields.length<=8&&fields.fold<int>(0,(a,b)=>a+b.max)<=100) {
          parsed[e.key.toString()]=fields;
        }
      }
      setState((){
        _custom.addAll(parsed);
        for(final k in parsed.keys) {
          final key=jsonDecode(k);
          if(key is List&&key.length==3&&key[2] is String&&!_available.contains(key[2])) {
            _extraSubjects.add(key[2] as String);
          }
        }
      });
    } catch(_) { /* Keep usable defaults when stored templates are invalid. */ }
  }

  Future<void> _persistTemplates() async {
    final p=await SharedPreferences.getInstance();
    await p.setString(_prefKey,jsonEncode(_custom.map((k,v)=>MapEntry(k,
      v.map((f)=>{'label':f.label,'max':f.max}).toList()))));
  }

  Future<void> _refresh() async {
    if(_loading||widget.guest) return;
    setState(()=>_loading=true);
    final errors=<String>[];
    try {
      final response=await http.get(Uri.parse(
        'https://emis.moedu.gov.iq/api/school/getschoolinformation/${Uri.encodeComponent(widget.schoolId)}'),
        headers:_headers).timeout(const Duration(seconds:20));
      if(response.statusCode!=200) throw StateError('HTTP ${response.statusCode}');
      final data=EmisOptions.unwrap(jsonDecode(utf8.decode(response.bodyBytes)));
      if(data is! Map) throw const FormatException('بيانات المدرسة غير متاحة');
      final director=GradeReportExport.principalFromSchoolInformation(data);
      final name=oralFirst(data,['schoolName','name','entityName','title','schoolArabicName']);
      if(mounted) {
        if(director.isNotEmpty) _principal.text=director;
        if(name.isNotEmpty) _school.text=name;
        if(director.isEmpty) errors.add('اسم المدير غير متاح؛ أدخله يدوياً.');
      }
    } catch(_) { errors.add('تعذر جلب اسم المدير؛ يمكن إدخاله يدوياً.'); }
    try {
      final uri=Uri.https('emis.moedu.gov.iq','/api/student/getstudents',{
        'page':'1','rowsPerPage':'5000','sortBy':'id','sortOrder':'desc','entityId':widget.schoolId,
      });
      final data=EmisRosterRequests.decodeRoster(await EmisRosterRequests.get(uri,_headers));
      if(mounted) setState(()=>_parse(data));
      if(data.length>=5000) errors.add('بلغت القائمة حد 5000؛ تحقق من اكتمالها.');
    } catch(_) { errors.add('تعذر تحديث الطلاب؛ تعرض بيانات الجلسة الحالية.'); }
    if(mounted) setState((){_loading=false;_status=errors.join('\n');});
  }

  void _message(String value) {
    if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(value)));
  }

  Future<void> _editTemplate(String subject) async {
    final initial=_fields(subject);
    final labels=initial.map((f)=>TextEditingController(text:f.label)).toList();
    final maxima=initial.map((f)=>TextEditingController(text:'${f.max}')).toList();
    final trash=<TextEditingController>[];
    String error='';
    final result=await showDialog<List<OralField>>(context:context,builder:(ctx)=>
      StatefulBuilder(builder:(ctx,local)=>AlertDialog(
        title:Text('توزيع الدرجات — $subject'),
        content:SizedBox(width:500,child:SingleChildScrollView(child:Column(
          mainAxisSize:MainAxisSize.min,children:[
            const Text('قالب استرشادي؛ عدّله حسب تعليمات المدرسة. الحد الأقصى 8 حقول و100 درجة.'),
            for(var i=0;i<labels.length;i++) Row(children:[
              Expanded(child:TextField(controller:labels[i],
                decoration:const InputDecoration(labelText:'الحقل'))),
              const SizedBox(width:8),
              SizedBox(width:70,child:TextField(controller:maxima[i],
                keyboardType:TextInputType.number,
                decoration:const InputDecoration(labelText:'الدرجة'))),
              IconButton(icon:const Icon(Icons.remove_circle_outline),onPressed:labels.length==1?null:
                ()=>local((){trash.add(labels.removeAt(i));trash.add(maxima.removeAt(i));})),
            ]),
            TextButton.icon(onPressed:labels.length>=8?null:()=>local((){
              labels.add(TextEditingController()); maxima.add(TextEditingController(text:'5'));
            }),icon:const Icon(Icons.add),label:const Text('إضافة حقل')),
            if(error.isNotEmpty) Text(error,style:TextStyle(color:Theme.of(ctx).colorScheme.error)),
          ],
        ))),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),
          TextButton(onPressed:()=>Navigator.pop(ctx,oralPreset(_profile,subject)),child:const Text('استعادة القالب')),
          FilledButton(onPressed:(){
            final fields=<OralField>[];
            for(var i=0;i<labels.length;i++){
              final label=labels[i].text.trim();
              final max=int.tryParse(AppCore.normalizeDigitsOnly(maxima[i].text));
              if(label.isEmpty||label.length>36||max==null||max<=0||max>100){
                local(()=>error='أدخل عنواناً مختصراً ودرجة صحيحة موجبة.');return;
              }
              fields.add(OralField(label,max));
            }
            if(fields.fold<int>(0,(a,b)=>a+b.max)>100 ||
              fields.map((f)=>f.label).toSet().length!=fields.length){
              local(()=>error='لا تكرر الحقول ولا تتجاوز 100 درجة.');return;
            }
            Navigator.pop(ctx,fields);
          },child:const Text('اعتماد')),
        ],
      )));
    // Dialog route may still be animating; let its TextFields detach first.
    await Future<void>.delayed(const Duration(milliseconds:300));
    for(final c in [...labels,...maxima,...trash]) { c.dispose(); }
    if(result==null||!mounted) return;
    setState((){
      _custom[_key(subject)]=result;
      for(final student in _students) { _marks.remove(_markKey(subject,student)); }
      _confirmed=false;
    });
    try { await _persistTemplates(); } catch(_) { _message('تعذر حفظ القالب؛ يبقى متاحاً في هذه الجلسة.'); }
  }

  Future<void> _addSubject() async {
    final c=TextEditingController();
    final name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('إضافة مادة شفوية'),
      content:TextField(controller:c,decoration:const InputDecoration(labelText:'اسم المادة')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,c.text.trim()),child:const Text('إضافة'))],
    ));
    await Future<void>.delayed(const Duration(milliseconds:300)); c.dispose();
    if(!mounted||name==null||name.isEmpty||name.length>60) return;
    setState((){
      if(!_available.contains(name)) _extraSubjects.add(name);
      _subjects.add(name);_confirmed=false;
    });
    await _editTemplate(name);
  }

  Future<void> _editMarks(String subject, OralStudent student) async {
    final fields=_fields(subject);
    final key=_markKey(subject,student);
    final prior=_marks[key];
    final controllers=List.generate(fields.length,(i)=>TextEditingController(
      text:prior!=null&&prior.marks.length==fields.length?prior.marks[i]?.toString()??'':''));
    final note=TextEditingController(text:prior?.notes??'');
    String error='';
    final row=await showDialog<OralReportRow>(context:context,builder:(ctx)=>
      StatefulBuilder(builder:(ctx,local)=>AlertDialog(
        title:Text(student.name),
        content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          Text(subject),
          for(var i=0;i<fields.length;i++) TextField(controller:controllers[i],
            keyboardType:TextInputType.number,decoration:InputDecoration(
              labelText:'${fields[i].label} (من ${fields[i].max})')),
          TextField(controller:note,decoration:const InputDecoration(labelText:'الملاحظات'),maxLength:100),
          if(error.isNotEmpty) Text(error,style:TextStyle(color:Theme.of(ctx).colorScheme.error)),
        ])),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),
          FilledButton(onPressed:(){
            final values=<int?>[];
            for(var i=0;i<fields.length;i++){
              final raw=controllers[i].text.trim();
              if(raw.isEmpty){values.add(null);continue;}
              final v=int.tryParse(AppCore.normalizeDigitsOnly(raw));
              if(v==null||v<0||v>fields[i].max){
                local(()=>error='درجة ${fields[i].label} خارج النطاق.');return;
              }
              values.add(v);
            }
            Navigator.pop(ctx,OralReportRow(student.name,values,note.text.trim()));
          },child:const Text('حفظ الدرجة'))],
      )));
    await Future<void>.delayed(const Duration(milliseconds:300));
    for(final c in [...controllers,note]) { c.dispose(); }
    if(row!=null&&mounted) setState(()=>_marks[key]=row);
  }

  OralReportRow _row(String subject,OralStudent s) {
    final fields=_fields(subject);
    final saved=_marks[_markKey(subject,s)];
    if(!_blank&&saved!=null&&saved.marks.length==fields.length&&
        List.generate(fields.length,(i)=>saved.marks[i]==null||saved.marks[i]!<=fields[i].max)
          .every((v)=>v)) return saved;
    return OralReportRow(s.name,List<int?>.filled(fields.length,null),'');
  }

  List<OralReport> _reports() {
    final reports=<OralReport>[];
    final students=_selected;
    for(final room in students.map((s)=>s.room).toSet()){
      final group=students.where((s)=>s.room==room).toList();
      for(final subject in _subjects){
        reports.add(OralReport(_stage!,room,subject,_fields(subject),
          group.map((s)=>_row(subject,s)).toList()));
      }
      if(_summary){
        final subjects=_subjects.toList();
        for(var start=0;start<subjects.length;start+=6){
          final part=subjects.skip(start).take(6).toList();
          reports.add(OralReport(_stage!,room,'جامع',
            part.map((s)=>OralField(s,_fields(s).fold<int>(0,(a,b)=>a+b.max))).toList(),
            group.map((student)=>OralReportRow(student.name,
              part.map((s)=>_row(s,student).total).toList(),'')).toList(),summary:true));
        }
      }
    }
    return reports;
  }

  Future<void> _export(String type) async {
    if(_busy||_loading) return;
    if(_stage==null||_selected.isEmpty||_subjects.isEmpty||!_profileKnown){
      _message('حدد الصف والقالب والشعبة والمواد أولاً.');return;
    }
    if(_principal.text.trim().isEmpty||_school.text.trim().isEmpty||_year.text.trim().isEmpty){
      _message('أكمل اسم المدير والمدرسة والعام الدراسي.');return;
    }
    if(!_confirmed){_message('أكد توزيع الدرجات وفق تعليمات المدرسة أولاً.');return;}
    setState(()=>_busy=true);
    try {
      final config=OralExamExport(school:_school.text.trim(),year:_year.text.trim(),
        principal:composeThreePartStudentName(fullName:_principal.text.trim()),
        exam:_exam=='الدور الأول'&&oralMinisterial(_profile)?
          'نهاية السنة — كشف شفوي مدرسي غير وزاري':_exam,
        teacher:_teacher.text.trim(),auditor:_auditor.text.trim(),committee:_committee.text.trim(),
        details:_details,words:_words,notes:_notes,logo:_logo);
      final reports=_reports();
      final file='كشف_الشفوي_${_stage!}_${_room??"جميع الشعب"}_$_exam'
        .replaceAll(RegExp(r'[\\/:*?"<>|]'),'_');
      final Uint8List bytes=type=='excel'?await config.excel(reports):await config.pdfBytes(reports);
      if(!mounted)return;
      if(type=='preview'){
        await Navigator.push(context,MaterialPageRoute(builder:(_)=>Scaffold(
          appBar:AppBar(title:const Text('معاينة الكشف')),
          body:PdfPreview(build:(_)=>bytes,canChangePageFormat:false,canChangeOrientation:false,
            pdfFileName:'$file.pdf'),
        )));
      }else{
        final path=await EmisFileStorage.saveBytes(dialogTitle:'حفظ كشف الامتحان الشفوي',
          fileName:'$file.${type=="excel"?"xlsx":"pdf"}',bytes:bytes);
        if(path!=null)_message('تم حفظ الكشف بنجاح.');
      }
    }catch(e){_message('تعذر التصدير: $e');}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Widget _input(TextEditingController c,String label) => Padding(
    padding:const EdgeInsets.only(bottom:8),
    child:TextField(controller:c,decoration:InputDecoration(labelText:label,border:const OutlineInputBorder())),
  );
  Widget _check(String text,bool value,ValueChanged<bool> change)=>
    CheckboxListTile(contentPadding:EdgeInsets.zero,title:Text(text),value:value,onChanged:(v)=>setState(()=>change(v??false)));

  @override
  Widget build(BuildContext context) => Directionality(textDirection:TextDirection.rtl,
    child:EmisPageScaffold(appBar:EmisPageAppBar(icon:Icons.record_voice_over,
      title:const Text('كشوف الامتحانات الشفوية'),actions:[
        if(!widget.guest)IconButton(icon:const Icon(Icons.refresh),onPressed:_loading||_busy?null:_refresh),
      ]),
      body:AbsorbPointer(absorbing:_busy||_loading,child:ListView(
        padding:const EdgeInsets.all(16),children:[
          if(_loading||_busy)const LinearProgressIndicator(),
          if(_status.isNotEmpty)Text(_status),
          if(_missing>0)Text('تنبيه: $_missing سجل بلا اسم أو صف أو شعبة أو رقم تعريفي؛ لم يُدرج في الكشف. تحقق من بيانات EMIS.'),
          const Text('بيانات المدرسة',style:TextStyle(fontWeight:FontWeight.bold,fontSize:17)),
          const SizedBox(height:8),
          _input(_school,'اسم المدرسة'),_input(_year,'العام الدراسي'),_input(_principal,'اسم المدير الثلاثي'),
          if(_principal.text.isNotEmpty)Text('الاسم المطبوع: ${composeThreePartStudentName(fullName:_principal.text)}'),
          const Divider(),
          DropdownButtonFormField<String>(value:_exam,isExpanded:true,
            decoration:const InputDecoration(labelText:'الامتحان'),
            items:['نصف السنة','الدور الأول'].map((s)=>DropdownMenuItem(value:s,child:Text(s))).toList(),
            onChanged:(s)=>setState((){_exam=s!;_confirmed=false;})),
          DropdownButtonFormField<String>(value:_stage,isExpanded:true,
            decoration:const InputDecoration(labelText:'الصف من سجلات الطلاب'),
            items:_stages.map((s)=>DropdownMenuItem(value:s,child:Text(s))).toList(),
            onChanged:(s)=>setState((){_stage=s;_room=null;final p=oralProfileFor(s??'');
              _profileKnown=p!=null;if(p!=null)_profile=p;_confirmed=false;})),
          DropdownButtonFormField<int>(value:_profileKnown?_profile:null,isExpanded:true,
            decoration:const InputDecoration(labelText:'قالب المرحلة والصف'),
            items:List.generate(oralProfiles.length,(i)=>DropdownMenuItem(value:i,child:Text(oralProfiles[i]))),
            onChanged:(v)=>setState((){_profile=v!;_profileKnown=true;_confirmed=false;})),
          DropdownButtonFormField<String>(value:_room??'',isExpanded:true,
            decoration:const InputDecoration(labelText:'الشعبة'),
            items:[const DropdownMenuItem(value:'',child:Text('جميع الشعب')),
              ..._rooms.map((s)=>DropdownMenuItem(value:s,child:Text(s)))],
            onChanged:(v)=>setState(()=>_room=v==''?null:v)),
          Text('عدد الطلاب المحددين: ${_selected.length}'),
          if(_exam=='الدور الأول'&&oralMinisterial(_profile))
            const Text('للصف المنتهي: هذا الكشف للاستخدام المدرسي فقط ولا تُضاف درجاته إلى الامتحان الوزاري تلقائياً.'),
          const Divider(),
          const Text('المواد والتوزيع',style:TextStyle(fontWeight:FontWeight.bold,fontSize:17)),
          const Text('اختر المواد التي تجري فيها امتحانات شفوية فعلاً. التوزيعات استرشادية وتحتاج تأكيد التعليمات المحلية.'),
          Row(children:[
            TextButton(onPressed:()=>setState((){_subjects.addAll(_available);_confirmed=false;}),child:const Text('تحديد الكل')),
            TextButton(onPressed:()=>setState((){_subjects.clear();_confirmed=false;}),child:const Text('إلغاء الكل')),
            const Spacer(),
            TextButton.icon(onPressed:_addSubject,icon:const Icon(Icons.add),label:const Text('مادة')),
          ]),
          for(final s in _available) Card(child:ListTile(
            leading:Checkbox(value:_subjects.contains(s),onChanged:(v)=>setState((){
              if(v==true){_subjects.add(s);}else{_subjects.remove(s);} _confirmed=false;
            })),
            title:Text(s),
            subtitle:Text(_fields(s).map((f)=>'${f.label} (${f.max})').join(' • ')),
            trailing:IconButton(icon:const Icon(Icons.edit),onPressed:()=>_editTemplate(s)),
          )),
          _check('أؤكد أن المواد والتوزيعات مطابقة لتعليمات المدرسة',_confirmed,(v)=>_confirmed=v),
          const Divider(),
          _check('كشف فارغ (للتسجيل اليدوي)',_blank,(v)=>_blank=v),
          if(!_blank) ...[
            const Text('الدرجات المدخلة محلية لهذه الجلسة فقط ولا تُرسل إلى EMIS.'),
            for(final subject in _subjects) ExpansionTile(title:Text(subject),children:[
              for(final student in _selected) ListTile(
                title:Text(student.name),
                subtitle:Text('الشعبة: ${student.room}'),
                trailing:Text(_row(subject,student).total?.toString()??'إدخال'),
                onTap:()=>_editMarks(subject,student)),
            ]),
          ],
          _check('إظهار تفاصيل توزيع الدرجات',_details,(v)=>_details=v),
          _check('الدرجة كتابةً',_words,(v)=>_words=v),
          _check('حقل الملاحظات',_notes,(v)=>_notes=v),
          _check('شعار وزارة التربية',_logo,(v)=>_logo=v),
          _check('إضافة كشف جامع للمواد المحددة',_summary,(v)=>_summary=v),
          _input(_teacher,'مدرس المادة (اختياري)'),_input(_auditor,'المدقق (اختياري)'),_input(_committee,'أعضاء اللجنة (اختياري)'),
          FilledButton.icon(onPressed:()=>_export('excel'),icon:const Icon(Icons.table_view),label:const Text('حفظ Excel')),
          FilledButton.icon(onPressed:()=>_export('pdf'),icon:const Icon(Icons.picture_as_pdf),label:const Text('حفظ PDF')),
          OutlinedButton.icon(onPressed:()=>_export('preview'),icon:const Icon(Icons.preview),label:const Text('معاينة وطباعة PDF')),
        ],
      )),
    ));
}
