import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'emis_http.dart' as http;
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_core.dart';
import 'emis_file_storage.dart';
import 'emis_options.dart';
import 'emis_page_design.dart';
import 'emis_roster_requests.dart';
import 'oral_exam_export.dart';
import 'exam_card_export.dart';
import 'oral_exam_models.dart';

String? cardStageId(String stage, Iterable<String> rosterIds,
    List<Map<String, dynamic>> catalog) {
  final ids =
      rosterIds.where((id) => RegExp(r'^[1-9]\d*$').hasMatch(id)).toSet();
  if (ids.isEmpty) {
    for (final item in catalog) {
      final name = oralFirst(
          item, ['name', 'stageName', 'title', 'label', 'displayName', 'text']);
      final id = oralFirst(item, ['id', 'stageId', 'value']);
      if (name == stage && RegExp(r'^[1-9]\d*$').hasMatch(id)) ids.add(id);
    }
  }
  return ids.length == 1 ? ids.single : null;
}

List<String> cardSubjectLabels(List<dynamic> data) {
  final options = EmisOptions.parseList(data, valueKeys: const [
    'subjectId',
    'id',
    'value'
  ], labelKeys: const [
    'subjectName',
    'displayName',
    'label',
    'name',
    'text',
    'title'
  ]);
  return options
      .where((e) => !EmisOptions.isPlaceholderOption(e))
      .map((e) => oralText(e['displayName']))
      .where((s) => s.isNotEmpty && !RegExp(r'^[0-9٠-٩]+$').hasMatch(s))
      .toSet()
      .toList();
}

class OralExamScreen extends StatefulWidget {
  final String token, schoolId, schoolName;
  final List<dynamic> allStudents;
  final bool guest;
  final bool examCards;
  const OralExamScreen({super.key, required this.token, required this.schoolId,
    required this.schoolName, required this.allStudents, this.examCards = false, this.guest = false});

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
  final Map<String,Map<dynamic,dynamic>> _rawById = {};
  final Set<String> _checkedNameDetails = {};
  final Set<String> _subjects = {...oralDefaultSubjects(0)};
  final List<String> _extraSubjects = [];
  List<OralStudent> _students = [];
  String? _stage, _room;
  String _exam = 'نصف السنة';
  String _status = '';
  String _importedPrincipal = '';
  String get _printedPrincipal => _principal.text.trim() == _importedPrincipal
      ? _importedPrincipal : oralDisplayName(_principal.text.trim());
  int _profile = 0, _missing = 0;
  bool _loading = false, _busy = false, _details = true, _words = false,
      _notes = true, _logo = true, _blank = true, _summary = false,
      _confirmed = false, _profileKnown = false;

  String get _prefKey => 'oral_exam_templates_v2_${widget.schoolId}';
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
        if(value.isNotEmpty) { _year.text=oralAcademicYear(value); break; }
      }
    }
    _parse(widget.allStudents);
    if(widget.examCards){_loadCards();}else{_loadTemplates();}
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
      if(RegExp(r'^\d+$').hasMatch(candidate)) {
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
    _rawById.clear();
    _checkedNameDetails.clear();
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
      var room=_resolve(raw,['_classRoomName','classRoomName','classroomName',
        'classRoom','classroom','room','sectionName','section','classRoomId','classroomId'],
        roomCatalog);
      if(widget.examCards&&room.isEmpty)room='غير محددة';
      final name=oralStudentName(raw);
      final id=oralFirst(raw,['id','studentId','studentID']);
      if(stage.isEmpty||room.isEmpty||name.isEmpty||id.isEmpty) { missing++; continue; }
      if(seen.add(id)) {
        _rawById[id]=Map<dynamic,dynamic>.from(raw);
        results.add(OralStudent(id,name,stage,room));
      }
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
          final max=int.tryParse(f['max']?.toString()??'');
          if(label.isNotEmpty&&max!=null&&max>=0&&max<=100) fields.add(OralField(label,max));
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
      final director=oralPrincipalName(data);
      final name=oralFirst(data,['schoolName','name','entityName','title','schoolArabicName']);
      if(mounted) {
        if(director.isNotEmpty) { _importedPrincipal=director; _principal.text=director; }
        if(name.isNotEmpty) _school.text=name;
        if(director.isEmpty) errors.add('اسم المدير غير متاح؛ أدخله يدوياً.');
      }
    } catch(_) { errors.add('تعذر جلب اسم المدير؛ يمكن إدخاله يدوياً.'); }
    try {
      final data = await EmisRosterRequests.readAll(
        schoolId: widget.schoolId, headers: _headers, cancelled: () => !mounted,
      );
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
      if(widget.examCards&&mounted)await _loadCards();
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
    final maxima=initial.map((f)=>TextEditingController(text:f.max>0?'${f.max}':'')).toList();
    final trash=<TextEditingController>[];
    String error='';
    final result=await showDialog<List<OralField>>(context:context,builder:(ctx)=>
      StatefulBuilder(builder:(ctx,local)=>AlertDialog(
        title:Text('توزيع الدرجات — $subject'),
        content:SizedBox(width:500,child:SingleChildScrollView(child:Column(
          mainAxisSize:MainAxisSize.min,children:[
            Text(oralPresetSource(_profile,subject)),
            const Text('اترك الدرجة القصوى فارغة إن لم تتوفر التعليمات؛ يمكن تصدير الكشف الفارغ دونها. الحد الأقصى 8 حقول و100 درجة.'),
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
            if(error.isNotEmpty) Text(error,style:TextStyle(fontFamily: 'Cairo', color:Theme.of(ctx).colorScheme.error)),
          ],
        ))),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),
          TextButton(onPressed:()=>Navigator.pop(ctx,oralPreset(_profile,subject)),child:const Text('استعادة القالب')),
          FilledButton(onPressed:(){
            final fields=<OralField>[];
            for(var i=0;i<labels.length;i++){
              final label=labels[i].text.trim();
              final raw=AppCore.normalizeDigitsOnly(maxima[i].text.trim());
              final max=raw.isEmpty?0:int.tryParse(raw);
              if(label.isEmpty||label.length>36||max==null||max<0||max>100||(raw.isNotEmpty&&max==0)){
                local(()=>error='أدخل عنواناً مختصراً ودرجة موجبة أو اتركها فارغة.');return;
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
    if(oralMaximum(fields)==null){_message('حدد الدرجات القصوى لهذه المادة قبل إدخال الدرجات.');return;}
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
          if(error.isNotEmpty) Text(error,style:TextStyle(fontFamily: 'Cairo', color:Theme.of(ctx).colorScheme.error)),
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

  /// A roster can contain only a display name or an incomplete split name.
  /// Fetch details only for affected selected students, in bounded workers.
  Future<void> _prepareSelectedNames() async {
    if(widget.guest) return;
    final pending=_selected.where((s)=>!_checkedNameDetails.contains(s.id) &&
      oralStructuredNameParts(_rawById[s.id]??{}).length<3).toList();
    if(pending.isEmpty) return;
    final replacements=<String,OralStudent>{};
    var cursor=0, unresolved=0;
    Future<void> worker() async {
      while(cursor<pending.length) {
        final student=pending[cursor++];
        try {
          final uri=Uri.https('emis.moedu.gov.iq',
            '/api/student/getstudent/'+Uri.encodeComponent(student.id));
          final response=await EmisRosterRequests.get(uri,_headers);
          if(response.statusCode!=200) throw StateError('HTTP');
          final data=EmisOptions.unwrap(jsonDecode(utf8.decode(response.bodyBytes)));
          if(data is! Map) throw const FormatException('student details');
          final combined=<dynamic,dynamic>{...?_rawById[student.id]};
          for(final entry in data.entries) {
            if(oralText(entry.value).isNotEmpty) combined[entry.key]=entry.value;
          }
          _rawById[student.id]=combined;
          if(oralStructuredNameParts(combined).length==3) {
            _checkedNameDetails.add(student.id);
            replacements[student.id]=OralStudent(student.id,_cardNames[student.id]??oralStudentName(combined),
              student.stage,student.room);
          } else {
            unresolved++;
          }
        } catch(_) { unresolved++; }
      }
    }
    await Future.wait(List.generate(pending.length<6?pending.length:6,(_)=>worker()));
    if(!mounted)return;
    setState((){
      _students=_students.map((s)=>replacements[s.id]??s).toList();
      if(unresolved>0) {
        _status='تعذر التحقق من الحقول الثلاثية لعدد $unresolved من الطلاب؛ استُخدمت الأسماء المتاحة دون اختراع أسماء ناقصة.';
      }
    });
    if(unresolved>0) _message(_status);
  }

  OralReportRow _row(String subject,OralStudent s) {
    final fields=_fields(subject);
    final saved=_marks[_markKey(subject,s)];
    if(!_blank&&saved!=null&&saved.marks.length==fields.length&&
        List.generate(fields.length,(i)=>saved.marks[i]==null||saved.marks[i]!<=fields[i].max)
          .every((v)=>v)) return OralReportRow(s.name,saved.marks,saved.notes);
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
            part.map((s)=>OralField(s,oralMaximum(_fields(s))??0)).toList(),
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
    final detected=oralProfileFor(_stage!);
    if(detected!=null&&detected!=_profile){
      setState((){_profile=detected;_profileKnown=true;_confirmed=false;});
      _message('تم تصحيح القالب وفق الصف؛ أعد تأكيد الدرجات.');return;
    }
    if(!_blank&&_subjects.any((s)=>oralMaximum(_fields(s))==null)){
      _message('حدد الدرجات القصوى للمواد المختارة قبل تصدير كشف متضمن الدرجات.');return;
    }
    if(!_confirmed){_message('أكد المواد والتوزيع وفق تعليمات المدرسة أولاً.');return;}
    setState(()=>_busy=true);
    try {
      await _prepareSelectedNames();
      if(!mounted)return;
      final config=OralExamExport(school:_school.text.trim(),year:oralAcademicYear(_year.text),
        principal:_printedPrincipal,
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
    child:TextField(controller:c,textDirection:c==_year?TextDirection.ltr:null,onChanged:(_){if(c==_principal||c==_year)setState((){});},
      decoration:InputDecoration(labelText:label,border:const OutlineInputBorder())),
  );
  Widget _check(String text,bool value,ValueChanged<bool> change)=>
    CheckboxListTile(contentPadding:EdgeInsets.zero,title:Text(text),value:value,onChanged:(v)=>setState(()=>change(v??false)));

  final _cardTemplates = <String, List<String>>{};
  final _alphabetical = <String, Set<String>>{};
  String? _cardStudent;
  final _sources = <String, String>{};
  final _updatedSubjects = <String, List<String>>{};
  String? get _stageId {
    if (widget.guest || _stage == null) return null;
    return cardStageId(
        _stage!,
        [
          for (final student in _students)
            if (student.stage == _stage)
              oralFirst(
                  _rawById[student.id] ?? {}, ['stageId', 'studentStageId'])
        ],
        AppCore.sessionSchoolStages);
  }

  List<String> get _liveSubjects {
    if (widget.guest) return [];
    final fresh = _updatedSubjects[_stage];
    if (fresh != null) return fresh;
    final id = _stageId;
    return id == null ? [] : cardSubjectLabels(AppCore.getSessionSubjects(id));
  }

  List<String> get _defaults {
    final preset = examSubjects(_stage ?? '');
    return widget.guest && preset.isEmpty
        ? oralSubjects.take(5).toList()
        : preset;
  }

  String get _source =>
      _sources[_stage] ??
      (_cardTemplates.containsKey(_stage)
          ? 'manual'
          : widget.guest
              ? 'default'
              : 'emis');
  List<String> get _cardSubjects {
    if (_source == 'manual') return _cardTemplates[_stage] ?? [];
    if (_source == 'default') return _defaults;
    final live = _liveSubjects;
    return live.isEmpty ? _defaults : live;
  }

  String _sourceKey(String stage) => 'source:${_cardKey(stage)}';
  Future<void> _selectSource(String source) async {
    final stage = _stage!;
    setState(() => _sources[stage] = source);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_sourceKey(stage), source)) {
        throw StateError('save');
      }
    } catch (_) {
      _message('تعذر حفظ اختيار المصدر.');
    }
  }

  Future<void> _refreshSubjects() async {
    final id = _stageId;
    if (widget.guest || _busy || id == null) return;
    final stage = _stage!;
    setState(() => _busy = true);
    try {
      final uri = Uri.https(
          'emis.moedu.gov.iq',
          '/api/subject/getsubjectsselect',
          {'stageId': id, 'schoolId': widget.schoolId});
      final response = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200)
        throw StateError('HTTP ${response.statusCode}');
      final data =
          EmisOptions.unwrap(jsonDecode(utf8.decode(response.bodyBytes)));
      if (data is! List) throw const FormatException();
      final labels = cardSubjectLabels(data);
      if (!mounted || stage != _stage || id != _stageId) return;
      if (labels.isEmpty) {
        _message('لم تُرجع المنصة مواد صالحة. بقيت القائمة السابقة.');
        return;
      }
      setState(() => _updatedSubjects[stage] = labels);
      await _selectSource('emis');
      _message('تم تحديث مواد $stage من EMIS.');
    } catch (_) {
      _message('تعذر تحديث المواد من EMIS. بقيت القائمة السابقة.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Set<String> get _sortedRooms =>
      _alphabetical.putIfAbsent(_stage ?? '', () => <String>{});
  List<OralStudent> get _ordered =>
      examRoster(_students, _stage ?? '', _sortedRooms);
  String _cardKey(String stage) =>
      jsonEncode(['exam-cards', widget.schoolId, stage]);

  Future<void> _loadCards() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        for (final stage in _stages) {
          final mode = prefs.getString(_sourceKey(stage));
          if (mode == 'manual' ||
              mode == 'default' ||
              (mode == 'emis' && !widget.guest)) {
            _sources.putIfAbsent(stage, () => mode!);
          }
          final saved = prefs.getStringList(_cardKey(stage));
          if (saved != null && saved.isNotEmpty && saved.length <= 20) {
            _cardTemplates.putIfAbsent(stage, () => saved);
          }
        }
      });
    } catch (_) {
      _message('تعذر استرجاع ترتيب المواد.');
    }
  }

  Future<void> _setSubjects(List<String> subjects) async {
    final stage = _stage!;
    if (_source != 'manual' && _cardTemplates.containsKey(stage)) {
      final replace = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                  title: const Text('استبدال تخصيص المواد؟'),
                  content: Text(
                      'سيحل هذا الترتيب محل قائمتك اليدوية المحفوظة للصف $stage.'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('إلغاء')),
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('استبدال')),
                  ]));
      if (replace != true || !mounted || _stage != stage) return;
    }
    setState(() {
      _cardTemplates[stage] = subjects;
      _sources[stage] = 'manual';
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setStringList(_cardKey(stage), subjects) ||
          !await prefs.setString(_sourceKey(stage), 'manual')) {
        throw StateError('save');
      }
    } catch (_) {
      _message('تغيّر الترتيب لهذه الجلسة فقط.');
    }
  }

  Future<void> _editSubjects() async {
    var value = _cardSubjects.join('\n');
    final result = await showDialog<List<String>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('مواد $_stage'),
        content: TextFormField(
          initialValue: value,
          minLines: 4,
          maxLines: 15,
          onChanged: (v) => value = v,
          decoration: const InputDecoration(
            helperText: 'مادة في كل سطر، حتى ٢٠ مادة',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          if (examSubjects(_stage!).isNotEmpty)
            TextButton(
              onPressed: () => Navigator.pop(ctx, examSubjects(_stage!)),
              child: const Text('استعادة الأصل'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(
              ctx,
              value
                  .split('\n')
                  .map((s) => s.trim())
                  .where((s) => s.isNotEmpty)
                  .toList(),
            ),
            child: const Text('اعتماد'),
          ),
        ],
      ),
    );
    if (!mounted || result == null) return;
    if (result.isEmpty || result.length > 20) {
      _message('أدخل من مادة واحدة إلى ٢٠ مادة.');
      return;
    }
    await _setSubjects(result);
  }

  Future<void> _exportCards(bool preview) async {
    if (_busy || _loading || _stage == null) return;
    if (_cardSubjects.length > 20) {
      _message('الحد الأقصى ٢٠ مادة.');
      return;
    }
    if ([_principal, _school, _year].any((c) => c.text.trim().isEmpty) ||
        _cardSubjects.isEmpty) {
      _message('أكمل بيانات المدرسة والمدير والسنة والمواد.');
      return;
    }
    setState(() => _busy = true);
    try {
      await _prepareSelectedNames();
      if (!mounted) return;
      final roster = _ordered;
      final numbers = <String, int>{
        if (_numberCards)
          for (var i = 0; i < roster.length; i++) roster[i].id: i + 1,
      };
      final groups = <String, List<OralStudent>>{};
      for (final s in roster) {
        if ((_room == null || s.room == _room) &&
            (_cardStudent == null || s.id == _cardStudent)) {
          (groups[s.room] ??= []).add(s);
        }
      }
      if (groups.isEmpty) {
        _message('لا توجد بطاقات ضمن الاختيار.');
        return;
      }
      var saved = 0;
      for (final entry in groups.entries) {
        if (!mounted) return;
        final filename =
            'بطاقات_${_stage}_${entry.key}${_cardStudent == null ? "" : "_فردية"}.pdf'
                .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
        final bytes = await examCardsPdf(
          students: entry.value,
          subjects: _cardSubjects,
          school: _school.text.trim(),
          principal: _printedPrincipal,
          year: oralAcademicYear(_year.text),
          numbers: numbers,
        );
        if (!mounted) return;
        if (preview) {
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => Scaffold(
                appBar: AppBar(title: Text('معاينة الشعبة ${entry.key}')),
                body: PdfPreview(
                  build: (_) => bytes,
                  canChangePageFormat: false,
                  canChangeOrientation: false,
                  pdfFileName: filename,
                ),
              ),
            ),
          );
        } else {
          final path = await EmisFileStorage.saveBytes(
            dialogTitle: 'حفظ بطاقات الشعبة ${entry.key}',
            fileName: filename,
            bytes: bytes,
          );
          if (path == null) break;
          saved++;
        }
      }
      if (!preview) _message('تم حفظ $saved من ${groups.length} ملف.');
    } catch (e) {
      _message('تعذر إنشاء البطاقات: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  final _cardNames = <String, String>{};

  Future<void> _correctCard() async {
    final student = _students.firstWhere((s) => s.id == _cardStudent);
    var name = _cardNames[student.id] ?? student.name;
    var room = student.room;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تصحيح البطاقة لهذه الجلسة فقط'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: name,
                onChanged: (v) => name = v.trim(),
                decoration: const InputDecoration(labelText: 'الاسم الثلاثي'),
              ),
              TextFormField(
                initialValue: room,
                onChanged: (v) => room = v.trim(),
                decoration: const InputDecoration(labelText: 'الشعبة'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('اعتماد'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (name.isEmpty || room.isEmpty) {
      _message('أدخل الاسم والشعبة.');
      return;
    }
    setState(() {
      if (name != student.name) _cardNames[student.id] = name;
      _students[_students.indexOf(student)] = OralStudent(
        student.id,
        name,
        student.stage,
        room,
      );
      if (_room != null) _room = room;
    });
  }

  bool _numberCards = false;
  Widget _cardsPage() {
    final subjects = _cardSubjects;
    final rooms = _room == null ? _rooms : [_room!];
    final roster = _ordered.where((s) => rooms.contains(s.room)).toList();
    void move(int i, int j) {
      if (subjects.length > 20) {
        _message("عدّل القائمة إلى ٢٠ مادة أولاً.");
        return;
      }
      final next = [...subjects];
      final item = next.removeAt(i);
      next.insert(j, item);
      _setSubjects(next);
    }

    return Directionality(
      textDirection: TextDirection.rtl,
      child: EmisPageScaffold(
        appBar: EmisPageAppBar(
          icon: Icons.assignment_outlined,
          title: const Text('البطاقات الامتحانية'),
          actions: [
            if (!widget.guest)
              IconButton(
                icon: const Icon(Icons.refresh),
                onPressed: _loading || _busy
                    ? null
                    : () {
                        _cardStudent = null;
                        _cardNames.clear();
                        _refresh();
                      },
              ),
          ],
        ),
        body: Material(
            type: MaterialType.transparency,
            child: AbsorbPointer(
              absorbing: _busy || _loading,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_loading || _busy) const LinearProgressIndicator(),
                  if (_status.isNotEmpty) Text(_status),
                  if (_missing > 0)
                    Text('سجلات مستبعدة لنقص بيانات الطالب أو الصف: $_missing'),
                  _input(_school, 'اسم المدرسة'),
                  _input(_principal, 'اسم المدير الثلاثي'),
                  _input(_year, 'السنة الدراسية'),
                  if (_stage == null && !_loading)
                    const Text('لا توجد صفوف متاحة.'),
                  if (_stage != null) ...[
                    const Text('الصف الدراسي'),
                    DropdownButton<String>(
                      value: _stage,
                      isExpanded: true,
                      items: [
                        for (final g in _stages)
                          DropdownMenuItem(value: g, child: Text(g)),
                      ],
                      onChanged: (v) => setState(() {
                        _stage = v;
                        _room = null;
                        _cardStudent = null;
                      }),
                    ),
                    DropdownButton<String>(
                      value: _room ?? '',
                      isExpanded: true,
                      items: [
                        const DropdownMenuItem(
                            value: '', child: Text('كل الشعب')),
                        for (final r in _rooms)
                          DropdownMenuItem(value: r, child: Text('شعبة $r')),
                      ],
                      onChanged: (v) => setState(() {
                        _room = v == '' ? null : v;
                        _cardStudent = null;
                      }),
                    ),
                    DropdownButton<String>(
                      value: _cardStudent ?? '',
                      isExpanded: true,
                      items: [
                        DropdownMenuItem(
                          value: '',
                          child: Text('كل الطلاب (${roster.length})'),
                        ),
                        for (final s in roster)
                          DropdownMenuItem(
                            value: s.id,
                            child: Text('${s.name} — ${s.room}'),
                          ),
                      ],
                      onChanged: (v) =>
                          setState(() => _cardStudent = v == '' ? null : v),
                    ),
                    if (_cardStudent != null)
                      TextButton.icon(
                        onPressed: _correctCard,
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('تصحيح الاسم والشعبة للبطاقة'),
                      ),
                    _check(
                      'ترقيم متصل لشعب الصف',
                      _numberCards,
                      (v) => _numberCards = v,
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      tristate: true,
                      title: const Text('ترتيب أبجدي داخل كل شعبة محددة'),
                      value: rooms.every(_sortedRooms.contains)
                          ? true
                          : rooms.any(_sortedRooms.contains)
                              ? null
                              : false,
                      onChanged: (_) => setState(() {
                        if (rooms.every(_sortedRooms.contains)) {
                          _sortedRooms.removeAll(rooms);
                        } else {
                          _sortedRooms.addAll(rooms);
                        }
                      }),
                    ),
                    const Text('مصدر المواد الدراسية'),
                    DropdownButton<String>(
                        value: _source,
                        isExpanded: true,
                        items: [
                          if (!widget.guest)
                            const DropdownMenuItem(
                                value: 'emis',
                                child: Text('مواد EMIS تلقائيًا')),
                          const DropdownMenuItem(
                              value: 'default',
                              child: Text('المواد الافتراضية')),
                          const DropdownMenuItem(
                              value: 'manual', child: Text('التخصيص اليدوي')),
                        ],
                        onChanged: (v) {
                          if (v == null) return;
                          if (v == 'manual' &&
                              !_cardTemplates.containsKey(_stage)) {
                            _editSubjects();
                            return;
                          }
                          _selectSource(v);
                        }),
                    if (!widget.guest && _source == 'emis') ...[
                      if (_liveSubjects.isEmpty)
                        Text(subjects.isEmpty
                            ? 'لم تتوفر مواد الصف في الجلسة.'
                            : 'لم تتوفر مواد الصف في الجلسة. تظهر المواد الافتراضية مؤقتًا.'),
                      if (_stageId == null)
                        const Text(
                            'تعذر تحديد معرّف صف واحد. تحقق من بيانات الصف.')
                      else
                        TextButton.icon(
                            onPressed: _refreshSubjects,
                            icon: const Icon(Icons.sync),
                            label: const Text('تحديث المواد من EMIS')),
                    ],
                    if (_source != 'manual')
                      const Text(
                          'تعديل المواد أو ترتيبها يحفظ قائمة يدوية لهذا الصف.'),
                    if (subjects.length > 20)
                      const Text('تجاوزت القائمة ٢٠ مادة. عدّلها قبل التصدير.'),
                    if (_source == 'default' &&
                        widget.guest &&
                        examSubjects(_stage!).isEmpty)
                      const Text('مواد تجريبية قابلة للتعديل.'),
                    if (!widget.guest && subjects.isEmpty)
                      const Text('أضف مواد هذا الصف من تعديل المواد.'),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('مواد $_stage (${subjects.length})'),
                      trailing: TextButton(
                        onPressed: _editSubjects,
                        child: const Text('تعديل المواد'),
                      ),
                    ),
                    for (var i = 0; i < subjects.length; i++)
                      Row(
                        children: [
                          DropdownButton<int>(
                            value: i,
                            items: [
                              for (var j = 0; j < subjects.length; j++)
                                DropdownMenuItem(
                                    value: j, child: Text('${j + 1}')),
                            ],
                            onChanged: (j) {
                              if (j != null) move(i, j);
                            },
                          ),
                          Expanded(
                            child: Text(
                              subjects[i],
                              style: const TextStyle(
                                  fontFamily: 'Cairo',
                                  fontWeight: FontWeight.bold),
                            ),
                          ),
                          IconButton(
                            tooltip: 'رفع',
                            onPressed: i == 0 ? null : () => move(i, i - 1),
                            icon: const Icon(Icons.arrow_upward),
                          ),
                          IconButton(
                            tooltip: 'خفض',
                            onPressed: i + 1 == subjects.length
                                ? null
                                : () => move(i, i + 1),
                            icon: const Icon(Icons.arrow_downward),
                          ),
                        ],
                      ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: () => _exportCards(true),
                      child: const Text('معاينة وطباعة حسب الشعبة'),
                    ),
                    FilledButton(
                      onPressed: () => _exportCards(false),
                      child: const Text('حفظ PDF مستقل لكل شعبة'),
                    ),
                  ],
                ],
              ),
            )),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.examCards?_cardsPage():Directionality(textDirection:TextDirection.rtl,
    child:EmisPageScaffold(appBar:EmisPageAppBar(icon:Icons.record_voice_over,
      title:const Text('كشوف الامتحانات الشفوية'),actions:[
        if(!widget.guest)IconButton(icon:const Icon(Icons.refresh),onPressed:_loading||_busy?null:_refresh),
      ]),
      body:AbsorbPointer(absorbing:_busy||_loading,child:ListView(
        padding:const EdgeInsets.all(16),children:[
          if(_loading||_busy)const LinearProgressIndicator(),
          if(_status.isNotEmpty)Text(_status),
          if(_missing>0)Text('تنبيه: $_missing سجل بلا اسم أو صف أو شعبة أو رقم تعريفي؛ لم يُدرج في الكشف. تحقق من بيانات EMIS.'),
          const Text('بيانات المدرسة',style:TextStyle(fontFamily: 'Cairo', fontWeight:FontWeight.bold,fontSize:17)),
          const SizedBox(height:8),
          _input(_school,'اسم المدرسة'),_input(_year,'العام الدراسي'),_input(_principal,'اسم المدير الثلاثي'),
          if(_principal.text.isNotEmpty)Text('الاسم المطبوع: $_printedPrincipal'),
          const Divider(),
          DropdownButtonFormField<String>(value:_exam,isExpanded:true,
            decoration:const InputDecoration(labelText:'الامتحان'),
            items:['نصف السنة','الدور الأول'].map((s)=>DropdownMenuItem(value:s,child:Text(s))).toList(),
            onChanged:(s)=>setState((){_exam=s!;_confirmed=false;})),
          DropdownButtonFormField<String>(key:ValueKey('stage:$_stage'),value:_stage,isExpanded:true,
            decoration:const InputDecoration(labelText:'الصف من سجلات الطلاب'),
            items:_stages.map((s)=>DropdownMenuItem(value:s,child:Text(s))).toList(),
            onChanged:(s)=>setState((){_stage=s;_room=null;final p=oralProfileFor(s??'');
              _profileKnown=p!=null;if(p!=null)_profile=p;_confirmed=false;})),
          DropdownButtonFormField<int>(key:ValueKey('profile:$_stage:$_profileKnown:$_profile'),value:_profileKnown?_profile:null,isExpanded:true,
            decoration:const InputDecoration(labelText:'قالب المرحلة والصف'),
            items:List.generate(oralProfiles.length,(i)=>DropdownMenuItem(value:i,child:Text(oralProfiles[i]))),
            onChanged:oralProfileFor(_stage??'')!=null?null:(v)=>setState((){_profile=v!;_profileKnown=true;_confirmed=false;})),
          if(oralProfileFor(_stage??'')!=null) const Text('تم تحديد القالب تلقائياً وفق الصف؛ يمكن تعديل توزيع درجات كل مادة أدناه.'),
          DropdownButtonFormField<String>(key:ValueKey('room:$_stage:${_room??""}'),value:_room??'',isExpanded:true,
            decoration:const InputDecoration(labelText:'الشعبة'),
            items:[const DropdownMenuItem(value:'',child:Text('جميع الشعب')),
              ..._rooms.map((s)=>DropdownMenuItem(value:s,child:Text(s)))],
            onChanged:(v)=>setState(()=>_room=v==''?null:v)),
          Text('عدد الطلاب المحددين: ${_selected.length}'),
          if(_exam=='الدور الأول'&&oralMinisterial(_profile))
            const Text('للصف المنتهي: هذا الكشف للاستخدام المدرسي فقط ولا تُضاف درجاته إلى الامتحان الوزاري تلقائياً.'),
          const Divider(),
          const Text('المواد والتوزيع',style:TextStyle(fontFamily: 'Cairo', fontWeight:FontWeight.bold,fontSize:17)),
          const Text('اختر المواد المشمولة فعلاً. القوالب مستندة إلى مصادر متفاوتة التاريخ والتوثيق، وليست تعميماً وزارياً موحداً لعام 2026–2027. المواد الإضافية لا تعتمد تلقائياً.'),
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
            subtitle:Text([
              _fields(s).map((f)=>f.max>0?'${f.label} (${f.max})':f.label).join(' • '),
              if(oralMaximum(_fields(s))==null) 'الدرجات القصوى تحتاج تحديد المدرسة',
              _custom.containsKey(_key(s))?'توزيع محلي معدّل':oralPresetSource(_profile,s),
            ].join('\n')),
            trailing:IconButton(icon:const Icon(Icons.edit),onPressed:()=>_editTemplate(s)),
          )),
          _check('أؤكد أن المواد والتوزيعات مطابقة لتعليمات المدرسة',_confirmed,(v)=>_confirmed=v),
          const Divider(),
          _check('كشف فارغ (للتسجيل اليدوي)',_blank,(v)=>_blank=v),
          if(!_blank) ...[
            const Text('الدرجات المدخلة محلية لهذه الجلسة فقط ولا تُرسل إلى EMIS. يجب تحديد السلم للمواد التي لم تتوفر درجاتها.'),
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
