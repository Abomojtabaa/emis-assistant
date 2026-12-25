import 'package:flutter/material.dart';
import 'emis_page_design.dart';
import 'infrastructure_api.dart';
import 'emis_batch_control.dart';

const _titles={
  InfraKind.buildings:'الأبنية',InfraKind.appendices:'الملحقات',
  InfraKind.hostings:'الاستضافة المؤقتة',InfraKind.assets:'الأصول',
};
const _icons={
  InfraKind.buildings:Icons.apartment_rounded,InfraKind.appendices:Icons.meeting_room_rounded,
  InfraKind.hostings:Icons.groups_rounded,InfraKind.assets:Icons.inventory_2_rounded,
};
const _colors={
  InfraKind.buildings:EmisDesign.blue,InfraKind.appendices:EmisDesign.purple,
  InfraKind.hostings:EmisDesign.gold,InfraKind.assets:EmisDesign.emerald,
};
String _s(dynamic v)=>v==null?'':'$v'.trim();
String _d(dynamic v)=>v==null||v==''?'—':v is bool?(v?'نعم':'لا'):
    v is List?v.map(_d).join('، '):'$v';
String _error(Object e){
  final s=e is StateError?'${e.message}':'';
  return s.isNotEmpty&&RegExp(r'[\u0600-\u06ff]').hasMatch(s)?s:
    'تعذر الاتصال أو قراءة بيانات EMIS. تحقق من الجلسة وأعد المحاولة.';
}
List<InfraRow> _opts(Map<dynamic,String> v)=>
  [for(final e in v.entries)if(e.key!=null){'value':e.key,'displayName':e.value}];

class InfrastructureScreen extends StatelessWidget{
  const InfrastructureScreen({super.key,required this.token,required this.schoolId,required this.schoolName});
  final String token,schoolId,schoolName;
  @override Widget build(BuildContext context)=>Directionality(textDirection:TextDirection.rtl,
    child:EmisPageScaffold(
      appBar:const EmisPageAppBar(title:Text('البنى التحتية'),icon:Icons.apartment_rounded),
      body:ListView(padding:const EdgeInsets.all(16),children:[
        EmisSection(title:schoolName,icon:Icons.school_rounded,
          subtitle:'إدارة السجلات المرتبطة بالمدرسة',children:const []),
        for(final kind in InfraKind.values)Card(child:ListTile(
          leading:CircleAvatar(backgroundColor:_colors[kind]!.withOpacity(.14),
            child:Icon(_icons[kind],color:_colors[kind])),
          title:Text(_titles[kind]!),
          subtitle:Text(switch(kind){
            InfraKind.buildings=>'بيانات الأبنية وقطع الأراضي وحالة البناية',
            InfraKind.appendices=>'المختبرات والقاعات والمكتبات والمرافق',
            InfraKind.hostings=>'المدارس المضيفة والمستضافة ومدد الاستضافة',
            InfraKind.assets=>'الأجهزة والموجودات والسندات والحالة',
          }),
          trailing:const Icon(Icons.chevron_left_rounded),
          onTap:()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>
            _InfraList(token:token,schoolId:schoolId,schoolName:schoolName,kind:kind))),
        )),
      ]),
    ));
}

class _InfraList extends StatefulWidget{
  const _InfraList({required this.token,required this.schoolId,required this.schoolName,required this.kind});
  final String token,schoolId,schoolName;
  final InfraKind kind;
  @override State<_InfraList> createState()=>_InfraListState();
}
class _InfraListState extends State<_InfraList>{
  late final api=InfrastructureApi(widget.token,widget.schoolId);
  List<InfraRow> _rows=[];
  InfraRow _summary={};
  bool _busy=true,_opening=false,_selecting=false,_deleting=false;
  final Set<int> _selected={};
  EmisBatchControl? _batch;
  int _batchDone=0,_batchTotal=0;
  bool get _supportsSelection=>widget.kind!=InfraKind.hostings;
  Set<int> get _eligible=>{for(final r in _rows)if(api.canManage(widget.kind,r))InfrastructureApi.id(r['id'])!};
  bool get _locked=>_busy||_opening||_deleting;
  String _query='';
  String? _failure;
  bool get _building=>widget.kind==InfraKind.buildings;
  bool get _add=>!_locked&&!_selecting&&_failure==null&&widget.kind!=InfraKind.hostings&&
      (!_building||_summary['canAddBuilding']==true);
  @override void initState(){super.initState();_load();}
  @override void dispose(){_batch?.cancel();api.close();super.dispose();}
  Future<void> _load()async{
    if(!mounted||_deleting||_busy&&_rows.isNotEmpty)return;
    setState((){_busy=true;_failure=null;});
    try{
      final rows=await api.list(widget.kind);
      final summary=_building?await api.summary():<String,dynamic>{};
      if(mounted)setState((){
        _rows=rows;_summary=summary;
        _selected.retainAll(_eligible);
        if(_eligible.isEmpty)_selecting=false;
      });
    }catch(e){if(mounted)setState(()=>_failure=_error(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  void _message(String s){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));}
  Future<void> _edit([InfraRow? selected])async{
    if(_locked||_selecting)return;
    setState(()=>_opening=true);
    try{
      final options=await api.catalogs(widget.kind);
      InfraRow entity={};InfraRow? original,land;
      if(_building){
        entity=await api.entity();
        final schools=await api.schools();
        if(!schools.any((r)=>InfrastructureApi.id(r['id'])==api.school)){
          final found=await api.schools(widget.schoolName);
          if(!found.any((r)=>InfrastructureApi.id(r['id'])==api.school))
            throw StateError('تعذر تأكيد المدرسة ضمن الجهات المتاحة');
        }
        if(selected==null){await api.verifyAddBuilding();}
        else{
          original=await api.building(InfrastructureApi.id(selected['id'])!);
          if(original['canManage']!=true||original['isDisabled']==true)
            throw StateError('لا تتوفر صلاحية تعديل البناية');
          final landId=InfrastructureApi.id(original['infrastructureLandId']);
          if(landId!=null)land=await api.land(landId);
        }
      }
      if(!_building&&selected!=null){
        original=await api.detail(widget.kind,InfrastructureApi.id(selected['id'])!);
        if(!api.canManage(widget.kind,original))
          throw StateError('لا تتوفر صلاحية تعديل السجل');
      }
      if(widget.kind==InfraKind.assets){
        final buildings=await api.list(InfraKind.buildings);
        options['realEstateId']=[
          for(final b in buildings)if(b['canManage']==true&&b['isDisabled']!=true&&
              InfrastructureApi.id(b['id'])!=null&&InfrastructureApi.id(b['assignedSchoolId'])==api.school)
            {'value':InfrastructureApi.id(b['id']),'displayName':b['name']}
        ];
      }
      if(!mounted)return;
      final changed=await Navigator.push<bool>(context,MaterialPageRoute(builder:(_)=>_Editor(
        api:api,kind:widget.kind,schoolName:widget.schoolName,options:options,entity:entity,
        summary:_summary,original:original,initialLand:land)));
      if(changed==true&&mounted)await _load();
    }catch(e){_message(_error(e));}
    finally{if(mounted)setState(()=>_opening=false);}
  }
  Future<void> _detail(InfraRow row)async{
    if(_locked||_selecting)return;
    setState(()=>_opening=true);
    try{
      var detail=row;InfraRow? land;
      if(_building&&InfrastructureApi.id(row['assignedSchoolId'])==api.school){
        detail=await api.building(InfrastructureApi.id(row['id'])!);
        final key=InfrastructureApi.id(detail['infrastructureLandId']);
        if(key!=null)land=await api.land(key);
      }
      if(!_building&&widget.kind!=InfraKind.hostings&&api.canManage(widget.kind,row)){
        detail=await api.detail(widget.kind,InfrastructureApi.id(row['id'])!);
      }
      if(!mounted)return;
      await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>_Details(
        kind:widget.kind,data:detail,land:land)));
    }catch(e){_message(_error(e));}
    finally{if(mounted)setState(()=>_opening=false);}
  }
  Future<void> _remove(InfraRow row)async{
    if(_locked||_selecting||!api.canManage(widget.kind,row))return;
    setState(()=>_opening=true);
    try{
      final original=await api.detail(widget.kind,InfrastructureApi.id(row['id'])!);
      if(!api.canManage(widget.kind,original))throw StateError('لا تتوفر صلاحية حذف السجل');
      if(!mounted)return;
      final confirmed=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(
        title:const Text('تأكيد الحذف'),
        content:Text('هل تريد حذف السجل «${_title(original)}» من EMIS؟ لا يمكن التراجع عن هذه العملية من التطبيق.'),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('إلغاء')),
          FilledButton(style:FilledButton.styleFrom(backgroundColor:Theme.of(c).colorScheme.error,
            foregroundColor:Theme.of(c).colorScheme.onError),
            onPressed:()=>Navigator.pop(c,true),child:const Text('حذف')),
        ]));
      if(confirmed!=true||!mounted)return;
      try{
        await api.remove(widget.kind,original);
        _message('تم حذف السجل والتحقق من اختفائه من قائمة EMIS.');
      }catch(e){
        _message('${_error(e)}؛ تحقق من القائمة قبل إعادة المحاولة.');
      }
      if(mounted)await _load();
    }catch(e){_message(_error(e));}
    finally{if(mounted)setState(()=>_opening=false);}
  }
  void _selectionMode(){
    if(_locked||!_supportsSelection)return;
    setState((){
      _selecting=!_selecting;
      if(!_selecting)_selected.clear();
    });
  }
  void _toggle(InfraRow row){
    if(_locked||!api.canManage(widget.kind,row))return;
    final key=InfrastructureApi.id(row['id'])!;
    setState((){
      _selecting=true;
      if(!_selected.add(key))_selected.remove(key);
    });
  }
  void _selectAll(){
    if(_locked||!_selecting)return;
    final eligible=_eligible;
    setState((){
      if(_selected.containsAll(eligible))_selected.clear();
      else _selected.addAll(eligible);
    });
  }
  Future<void> _removeSelected()async{
    if(_locked||!_selecting||_selected.isEmpty)return;
    final targets=[for(final r in _rows)
      if(_selected.contains(InfrastructureApi.id(r['id']))&&api.canManage(widget.kind,r))
        InfraRow.from(r)];
    if(targets.isEmpty)return;
    // Freeze the precise set before presenting the confirmation.
    setState(()=>_opening=true);
    try{
      final confirmed=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(
        title:const Text('تأكيد الحذف الجماعي'),
        content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,
          crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text('هل تريد حذف ${targets.length} سجل من قسم ${_titles[widget.kind]} في مدرسة ${widget.schoolName}؟'),
          const SizedBox(height:10),
          const Text('سيتم حذف السجلات المحددة فقط، بما فيها المحددة خارج نتائج البحث الحالية. لا يمكن التراجع عن الحذف من التطبيق.'),
          const SizedBox(height:10),
          for(final r in targets.take(8))Text('• ${_title(r)} (رقم ${r['id']})'),
          if(targets.length>8)Text('و ${targets.length-8} سجل آخر'),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('إلغاء')),
          FilledButton(style:FilledButton.styleFrom(backgroundColor:Theme.of(c).colorScheme.error,
            foregroundColor:Theme.of(c).colorScheme.onError),
            onPressed:()=>Navigator.pop(c,true),child:Text('حذف ${targets.length} سجل')),
        ]));
      if(confirmed!=true||!mounted)return;
      final control=EmisBatchControl();
      setState((){
        _batch=control;_deleting=true;_batchDone=0;_batchTotal=targets.length;
      });
      Map<int,Object?> results={};
      Object? batchError;
      try{
        results=await api.removeBatch(widget.kind,targets,control:control,
          onProgress:(done,total){
            if(mounted)setState(()=>_batchDone=done);
          });
      }catch(e){batchError=e;}
      if(!mounted)return;
      final removed=results.values.where((e)=>e==null).length;
      final failed=results.values.where((e)=>e!=null).length;
      final notRun=targets.length-results.length;
      setState((){
        _deleting=false;_batch=null;_selecting=false;_selected.clear();
      });
      await _load();
      if(!mounted)return;
      await showDialog<void>(context:context,builder:(c)=>AlertDialog(
        title:const Text('نتيجة الحذف الجماعي'),
        content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,
          crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text('المحدد: ${targets.length}'),
          Text('تم الحذف والتحقق: $removed',style:TextStyle(fontFamily: 'Cairo', color:EmisDesign.emerald)),
          Text('لم يتأكد حذفها: $failed',style:TextStyle(fontFamily: 'Cairo', color:Theme.of(c).colorScheme.error)),
          Text('لم تُنفذ: $notRun'),
          if(control.cancelled)const Text('أُوقفت العملية بعد إكمال السجل الجاري.'),
          if(batchError!=null)Text(_error(batchError!)),
          if(_failure!=null)const Text('تعذر تحديث القائمة؛ أعد تحميلها قبل أي محاولة جديدة.'),
          if(failed>0)...[
            const SizedBox(height:12),const Text('السجلات التي لم يتأكد حذفها:'),
            for(final r in targets)
              if(results[InfrastructureApi.id(r['id'])]!=null)
                Padding(padding:const EdgeInsets.symmetric(vertical:4),
                  child:Text('${_title(r)} (رقم ${r['id']}): ${_error(results[InfrastructureApi.id(r['id'])]!)}')),
            const Text('تحقق من القائمة قبل محاولة حذفها مجدداً.'),
          ],
        ])),
        actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('إغلاق'))]));
    }catch(e){_message(_error(e));}
    finally{
      if(mounted)setState((){
        _opening=false;_deleting=false;_batch=null;
      });
    }
  }
  Widget _selectionPanel(List<InfraRow> filtered){
    final eligible=_eligible;
    final shown=filtered.where((r)=>_selected.contains(InfrastructureApi.id(r['id']))).length;
    final hidden=_selected.length-shown;
    final all=eligible.isNotEmpty&&_selected.containsAll(eligible);
    return EmisSection(title:'التحديد المتعدد',icon:Icons.checklist_rounded,
      accent:_colors[widget.kind]!,children:[
        CheckboxListTile(contentPadding:EdgeInsets.zero,
          value:all,onChanged:_locked||eligible.isEmpty?null:(_)=>_selectAll(),
          title:Text('تحديد الكل (${eligible.length})'),
          subtitle:const Text('جميع السجلات القابلة للحذف في هذا القسم، وليس نتائج البحث فقط')),
        Text('المحدد: ${_selected.length} / ${eligible.length}'),
        if(hidden>0)Text('منها $hidden خارج نتائج البحث الحالية'),
        const SizedBox(height:8),
        FilledButton.icon(onPressed:_locked||_selected.isEmpty?null:_removeSelected,
          style:FilledButton.styleFrom(backgroundColor:Theme.of(context).colorScheme.error,
            foregroundColor:Theme.of(context).colorScheme.onError),
          icon:const Icon(Icons.delete_outline_rounded),
          label:Text('حذف المحدد (${_selected.length})')),
        TextButton(onPressed:_locked?null:_selectionMode,child:const Text('إلغاء التحديد')),
      ]);
  }
  String _title(InfraRow r)=>widget.kind==InfraKind.hostings?
    '${_d(r['hostedSchoolName'])} ← ${_d(r['hostSchoolName'])}':
    _s(r['name']).isNotEmpty?_s(r['name']):
    _s(r['appendixType']).isNotEmpty?_s(r['appendixType']):'سجل رقم ${r['id']}';
  String _subtitle(InfraRow r)=>switch(widget.kind){
    InfraKind.buildings=>'${_d(r['buildingStatusName'])} • الغرف: ${_d(r['totalNumberOfRooms'])} • ${_d(r['areaName'])}',
    InfraKind.appendices=>'${_d(r['appendixType'])} • ${_d(r['roomPlace'])} • ${_d(r['responsibleName'])}',
    InfraKind.hostings=>'${_d(r['startDate'])} — ${_d(r['endDate'])} • ${_d(r['statusName'])}',
    InfraKind.assets=>'${_d(r['assetType'])} • ${_d(r['currentStatusName'])} • الكمية: ${_d(r['quantity'])}',
  };
  @override Widget build(BuildContext context){
    final filtered=_rows.where((r)=>_query.isEmpty||r.values.where((v)=>v is String||v is num)
      .any((v)=>'$v'.toLowerCase().contains(_query.toLowerCase()))).toList();
    return PopScope(canPop:!_deleting,child:Directionality(textDirection:TextDirection.rtl,child:EmisPageScaffold(
      appBar:EmisPageAppBar(title:Text(_titles[widget.kind]!),icon:_icons[widget.kind]!,
        actions:[
          if(_supportsSelection)IconButton(
            onPressed:_locked||_failure!=null||(!_selecting&&_eligible.isEmpty)?null:_selectionMode,
            icon:Icon(_selecting?Icons.close_rounded:Icons.checklist_rounded),
            tooltip:_selecting?'إلغاء التحديد':'تحديد متعدد'),
          IconButton(onPressed:_locked?null:_load,icon:const Icon(Icons.refresh),
            tooltip:'تحديث البيانات'),
        ]),
      floatingActionButton:_add?FloatingActionButton.extended(onPressed:()=>_edit(),
        icon:const Icon(Icons.add),label:const Text('إضافة')):null,
      body:_busy?const Center(child:CircularProgressIndicator()):
        _failure!=null?Center(child:Padding(padding:const EdgeInsets.all(16),
          child:Column(mainAxisSize:MainAxisSize.min,children:[
            Text(_failure!,textAlign:TextAlign.center),const SizedBox(height:12),
            FilledButton.icon(onPressed:_load,icon:const Icon(Icons.refresh),label:const Text('إعادة التحميل')),
          ]))):
        Column(children:[
          if(_deleting)Padding(padding:const EdgeInsets.fromLTRB(16,10,16,0),
            child:EmisSection(title:'جاري الحذف الجماعي',icon:Icons.delete_outline_rounded,
              accent:EmisDesign.gold,children:[
                LinearProgressIndicator(value:_batchTotal==0?null:_batchDone/_batchTotal),
                const SizedBox(height:8),
                Text('تمت معالجة $_batchDone من $_batchTotal'),
                OutlinedButton.icon(
                  onPressed:_batch?.cancelled==true?null:()=>setState(()=>_batch?.cancel()),
                  icon:const Icon(Icons.stop_circle_outlined),
                  label:Text(_batch?.cancelled==true?'جارٍ إيقاف العملية':'إيقاف بعد السجل الجاري')),
              ]))
          else if(_opening)const LinearProgressIndicator(),
          Expanded(child:RefreshIndicator(onRefresh:()async{if(!_locked)await _load();},child:ListView(
            physics:const AlwaysScrollableScrollPhysics(),
            padding:const EdgeInsets.fromLTRB(16,16,16,96),children:[
              if(_building)EmisSection(title:'ملخص الأبنية',icon:Icons.analytics_rounded,
                accent:EmisDesign.blue,children:[
                  Wrap(spacing:6,runSpacing:6,children:[
                    for(final e in const {'total':'الإجمالي','suitable':'صالحة',
                      'needsRenovation':'بحاجة إلى ترميم','destroyed':'مهدمة',
                      'aboutToCollapse':'آيلة للسقوط'}.entries)
                      Chip(label:Text('${e.value}: ${_d(_summary[e.key])}')),
                  ]),
                  if(_summary['canAddBuilding']!=true)const Text('إضافة بناية غير متاحة حسب EMIS'),
                ]),
              TextField(enabled:!_deleting,decoration:const InputDecoration(labelText:'البحث في السجلات',
                prefixIcon:Icon(Icons.search)),onChanged:(v)=>setState(()=>_query=v.trim())),
              if(_supportsSelection&&!_selecting&&_eligible.isNotEmpty)
                OutlinedButton.icon(onPressed:_locked?null:_selectionMode,
                  icon:const Icon(Icons.checklist_rounded),label:const Text('تحديد متعدد للحذف')),
              if(_selecting)_selectionPanel(filtered),
              const SizedBox(height:12),Text('عدد النتائج: ${filtered.length} / ${_rows.length}'),
              if(widget.kind==InfraKind.hostings)const Padding(padding:EdgeInsets.symmetric(vertical:8),
                child:Text('عرض الاستضافات النشطة والسابقة من EMIS. عمليات تغيير الاستضافة غير متاحة لعدم تسجيل طلباتها في HAR.')),
              if(filtered.isEmpty)const Padding(padding:EdgeInsets.all(24),child:Center(child:Text('لا توجد سجلات'))),
              for(final r in filtered)Card(child:ListTile(
                leading:_selecting?Checkbox(
                    value:_selected.contains(InfrastructureApi.id(r['id'])),
                    onChanged:_locked||!api.canManage(widget.kind,r)?null:(_)=>_toggle(r))
                  :Icon(_icons[widget.kind],color:_colors[widget.kind]),
                selected:_selecting&&_selected.contains(InfrastructureApi.id(r['id'])),
                title:Text(_title(r)),subtitle:Text(_subtitle(r)),
                onTap:_locked?null:(_selecting?
                  (api.canManage(widget.kind,r)?()=>_toggle(r):null):()=>_detail(r)),
                onLongPress:_locked||!api.canManage(widget.kind,r)?null:()=>_toggle(r),
                trailing:_selecting?(!api.canManage(widget.kind,r)?
                  const Icon(Icons.lock_outline_rounded):null):api.canManage(widget.kind,r)?
                  PopupMenuButton<String>(enabled:!_opening&&!_busy,
                    tooltip:'إجراءات السجل',
                    onSelected:(action){if(action=='edit'){_edit(r);}else if(action=='delete'){_remove(r);}},
                    itemBuilder:(c)=>[
                      const PopupMenuItem(value:'edit',child:ListTile(
                        leading:Icon(Icons.edit_rounded),title:Text('تعديل'))),
                      PopupMenuItem(value:'delete',child:ListTile(
                        leading:Icon(Icons.delete_outline_rounded,color:Theme.of(c).colorScheme.error),
                        title:Text('حذف',style:TextStyle(fontFamily: 'Cairo', color:Theme.of(c).colorScheme.error)))),
                    ]):const Icon(Icons.chevron_left_rounded),
              )),
            ]))),
        ]),
    )));
  }
}

class _Field{
  const _Field(this.key,this.label,{this.kind='text',this.required=false,this.option});
  final String key,label,kind;
  final bool required;
  final String? option;
}
const _buildingFields=[
  _Field('name','اسم البناية',required:true),
  _Field('ministryEntityId','الجهة المالكة',kind:'choice',required:true),
  _Field('assignedSchoolId','المدرسة المخصصة',kind:'choice',required:true),
  _Field('numberOfClassRoomsByDesign','عدد الصفوف حسب التصميم',kind:'choice',required:true),
  _Field('extraClassRooms','الصفوف الإضافية',kind:'int',required:true),
  _Field('numberOfNoneStudyingRooms','الغرف غير الدراسية',kind:'int',required:true),
  _Field('numberOfFloors','عدد الطوابق',kind:'positive',required:true),
  _Field('constructionDate','تاريخ البناء',kind:'date'),
  _Field('buildingMaterials','مواد البناء',kind:'multi',required:true),
  _Field('currentStatus','الحالة الأولية للبناية',kind:'choice',required:true),
  _Field('affiliation','عائدية البناية',kind:'choice',required:true),
  _Field('otherAffiliationName','اسم الجهة الأخرى',required:true),
  _Field('isInUse','حالة الاستخدام',kind:'yesno',required:true),
  _Field('fenceType','نوع السياج',kind:'choice'),_Field('fenceStatus','حالة السياج',kind:'choice'),
  _Field('hasServiceWing','يتوفر جناح خدمات',kind:'bool'),
  _Field('isExpandible','توجد مساحة للتوسعة',kind:'bool'),
  _Field('hasPlayYard','توجد ساحة رياضية',kind:'bool'),
  _Field('hasGarden','توجد حديقة مدرسية',kind:'bool'),
  _Field('hasIndependentActivityHall','توجد قاعة نشاط مستقلة',kind:'bool'),
  _Field('additionalNotes','ملاحظات إضافية',kind:'memo'),
];
const _landFields=[
  _Field('landOwnershipStatus','حالة ملكية الأرض',kind:'choice',required:true),
  _Field('landAffiliation','عائدية الأرض',kind:'choice',required:true),
  _Field('otherAffiliationName','اسم الجهة الأخرى',required:true),
  _Field('coordinates','الإحداثيات (خط العرض، خط الطول)',kind:'coordinates',required:true),
  _Field('governorate','المحافظة',kind:'choice',required:true),
  _Field('directorate','مديرية التربية',kind:'choice',required:true),
  _Field('district','القضاء',kind:'choice',required:true),
  _Field('subdistrict','الناحية',kind:'choice',required:true),
  _Field('neighborhood','الحي'),_Field('locality','المحلة'),_Field('alley','الزقاق'),
  _Field('nearestLandmark','أقرب نقطة دالة'),
  _Field('areaName','اسم المقاطعة',required:true),_Field('areaNumber','رقم المقاطعة',required:true),
  _Field('plotNumber','رقم القطعة',required:true),
  _Field('landPlotType','نوع القطعة',kind:'choice',required:true),
  _Field('deedType','نوع السند',kind:'choice',required:true),
  _Field('otherDeedTypeName','اسم نوع السند الآخر',required:true),
  _Field('deedNumber','رقم السند',required:true),
  _Field('plotArea','مساحة القطعة (م²)',kind:'decimal',required:true),
  _Field('plotShape','شكل القطعة'),_Field('owningSchoolName','المدرسة المالكة'),
  _Field('hasWater','تتوفر المياه',kind:'bool'),_Field('hasElectricity','تتوفر الكهرباء',kind:'bool'),
  _Field('hasSewage','يتوفر الصرف الصحي',kind:'bool'),
  _Field('isAllocatedForSchool','مخصصة لمدرسة',kind:'bool'),
  _Field('hasConstructionProject','يوجد مشروع بناء',kind:'bool'),
  _Field('projectName','اسم المشروع'),_Field('projectStatus','حالة المشروع',kind:'choice',required:true),
  _Field('projectNotImplementedReason','سبب التوقف أو عدم التنفيذ',kind:'memo'),
  _Field('isEncroached','يوجد تجاوز',kind:'yesno',required:true),
  _Field('encroachmentType','نوع التجاوز',kind:'choice',required:true),
  _Field('partialEncroachmentType','نوع التجاوز الجزئي',required:true),
  _Field('encroachingParty','الجهة المتجاوزة',kind:'choice',required:true),
  _Field('encroachingPartyName','اسم الجهة المتجاوزة',required:true),
  _Field('additionalNotes','ملاحظات إضافية',kind:'memo'),
];
const _appendixFields=[
  _Field('appendixType','نوع الملحق',kind:'choice',option:'appendixtype',required:true),
  _Field('name','اسم الملحق'),_Field('roomPlace','موقع الغرفة',kind:'choice',option:'roomplace'),
  _Field('capacity','السعة',kind:'int'),_Field('area','المساحة',kind:'decimal'),
  _Field('labType','نوع المختبر',kind:'choice',option:'labtype',required:true),
  _Field('libraryType','نوع المكتبة',kind:'choice',option:'librarytype'),
  _Field('booksCount','عدد الكتب',kind:'int'),
  _Field('canteenPlaceType','نوع موقع الحانوت',kind:'choice',option:'canteenplacetype'),
  _Field('committeeHeadName','اسم رئيس اللجنة'),_Field('committeeMembers','أعضاء اللجنة',kind:'memo'),
  _Field('investorName','اسم المستثمر'),
  _Field('hasGames','توجد ألعاب',kind:'yesno'),
  _Field('notes','الملاحظات',kind:'memo'),
];
const _assetFields=[
  _Field('name','اسم الأصل',kind:'choice',required:true),
  _Field('serialNumber','الرقم التسلسلي'),
  _Field('quantity','الكمية',kind:'positive',required:true),
  _Field('assetType','نوع الأصل',kind:'choice',required:true),
  _Field('ownershipType','عائدية الأصل',kind:'choice',required:true),
  _Field('realEstateId','البناية',kind:'choice',required:true),
  _Field('wing','موقع الأصل',kind:'choice',required:true),
  _Field('purchaseDate','تاريخ الشراء',kind:'date'),_Field('serviceStartDate','تاريخ بدء الخدمة',kind:'date'),
  _Field('source','المصدر'),_Field('entryVoucherNumber','رقم مستند الإدخال'),
  _Field('entryVoucherDate','تاريخ مستند الإدخال',kind:'date'),
  _Field('exitVoucherNumber','رقم مستند الإخراج'),_Field('exitVoucherDate','تاريخ مستند الإخراج',kind:'date'),
  _Field('currentStatus','الحالة الأولية للأصل',kind:'choice',required:true),
  _Field('notes','الملاحظات',kind:'memo'),
];
class _Fields extends StatelessWidget{
  const _Fields({required this.fields,required this.values,required this.options,required this.change});
  final List<_Field> fields;
  final InfraRow values;
  final Map<String,List<InfraRow>> options;
  final void Function(String,dynamic) change;
  String? _validate(_Field f,dynamic v){
    if(v==null||v==''||v is List&&v.isEmpty)return f.required?'هذا الحقل مطلوب':null;
    if(f.kind=='int'||f.kind=='positive'){
      final n=int.tryParse('$v');
      if(n==null||n<(f.kind=='positive'?1:0))return 'أدخل عدداً صحيحاً صالحاً';
    }
    if(f.kind=='decimal'){
      final n=double.tryParse('$v');
      if(n==null||!n.isFinite||n<0||(f.required&&n==0))return 'أدخل مساحة صالحة';
    }
    if(f.kind=='date'){
      final s='$v',d=DateTime.tryParse('$v');
      if(!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s)||d==null||
          d.toIso8601String().substring(0,10)!=s)return 'اكتب التاريخ YYYY-MM-DD';
    }
    if(f.kind=='coordinates'){
      final p='$v'.split(',');
      final lat=p.length==2?double.tryParse(p[0].trim()):null;
      final lon=p.length==2?double.tryParse(p[1].trim()):null;
      if(lat==null||lon==null||!lat.isFinite||!lon.isFinite||lat.abs()>90||lon.abs()>180)
        return 'أدخل إحداثيات صالحة مفصولة بفاصلة';
    }
    return null;
  }
  dynamic _typed(_Field f,String v){
    final s=v.trim();if(s.isEmpty)return null;
    if(f.kind=='int'||f.kind=='positive')return int.tryParse(s)??s;
    if(f.kind=='decimal')return double.tryParse(s)??s;return s;
  }
  Widget _input(BuildContext context,_Field f){
    final v=values[f.key];
    if(f.kind=='bool')return SwitchListTile(title:Text(f.label),contentPadding:EdgeInsets.zero,
      value:v==true,onChanged:(x)=>change(f.key,x));
    if(const {'choice','yesno','multi'}.contains(f.kind)){
      final source=f.kind=='yesno'?_opts({true:'نعم',false:'لا'}):options[f.option??f.key]??[];
      final unique=<String,InfraRow>{for(final r in source)if(r['value']!=null)'${r['value']}':r};
      if(f.kind=='multi'){
        final selected=v is List?v:[];
        return FormField<List<dynamic>>(key:ValueKey(f.key),initialValue:List<dynamic>.from(selected),
          validator:(_)=>_validate(f,values[f.key]),
          builder:(state)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(f.label),const SizedBox(height:6),
            if(unique.isEmpty)const Text('لا توجد خيارات من EMIS'),
            Wrap(spacing:6,runSpacing:6,children:[
              for(final r in unique.values)FilterChip(label:Text(_d(r['displayName'])),
                selected:selected.any((x)=>'$x'=='${r['value']}'),
                onSelected:(on){
                  final next=List<dynamic>.from(selected)..removeWhere((x)=>'$x'=='${r['value']}');
                  if(on)next.add(r['value']);change(f.key,next);state.didChange(next);
                }),
            ]),
            if(state.hasError)Text(state.errorText!,style:TextStyle(fontFamily: 'Cairo', color:Theme.of(context).colorScheme.error)),
          ]));
      }
      final current=v!=null&&unique.containsKey('$v')?'$v':null;
      return DropdownButtonFormField<String>(
        key:ValueKey('${f.key}:${unique.keys.join("|")}:$current'),
        initialValue:current,isExpanded:true,
        decoration:InputDecoration(labelText:f.label,
          helperText:unique.isEmpty?'لا توجد خيارات من EMIS':null),
        items:[if(!f.required)const DropdownMenuItem<String>(value:'',child:Text('غير محدد')),
          for(final e in unique.entries)DropdownMenuItem<String>(value:e.key,
            child:Text(_d(e.value['displayName']),overflow:TextOverflow.ellipsis))],
        validator:(x)=>_validate(f,x),
        onChanged:unique.isEmpty?null:(x)=>change(f.key,x==null||x.isEmpty?null:unique[x]!['value']),
      );
    }
    return TextFormField(key:ValueKey(f.key),initialValue:_s(v),
      decoration:InputDecoration(labelText:f.label,
        hintText:f.kind=='date'?'YYYY-MM-DD':f.kind=='coordinates'?'31.000000, 44.000000':null),
      textDirection:f.kind=='date'||f.kind=='coordinates'?TextDirection.ltr:null,
      keyboardType:const {'int','positive','decimal'}.contains(f.kind)?
        TextInputType.numberWithOptions(decimal:f.kind=='decimal'):TextInputType.text,
      maxLines:f.kind=='memo'?3:1,validator:(x)=>_validate(f,x?.trim()),
      onChanged:(x)=>change(f.key,_typed(f,x)));
  }
  @override Widget build(BuildContext context)=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,
    children:[for(final f in fields)Padding(padding:const EdgeInsets.only(bottom:12),child:_input(context,f))]);
}
class _Lookup extends StatefulWidget{
  const _Lookup({required this.title,required this.search});
  final String title;
  final Future<List<InfraRow>> Function(String) search;
  @override State<_Lookup> createState()=>_LookupState();
}
class _LookupState extends State<_Lookup>{
  final _q=TextEditingController();List<InfraRow> _rows=[];
  bool _busy=false,_searched=false;String? _failure;
  @override void dispose(){_q.dispose();super.dispose();}
  Future<void> _run()async{
    if(_busy||_q.text.trim().length<2)return;
    setState((){_busy=true;_failure=null;_rows=[];});
    try{final r=await widget.search(_q.text.trim());if(mounted)setState((){_rows=r;_searched=true;});}
    catch(e){if(mounted)setState(()=>_failure=_error(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context)=>Directionality(textDirection:TextDirection.rtl,
    child:AlertDialog(title:Text(widget.title),content:SizedBox(width:480,height:340,
      child:Column(children:[
        TextField(controller:_q,decoration:const InputDecoration(labelText:'اكتب حرفين أو أكثر'),
          onSubmitted:(_)=>_run()),const SizedBox(height:8),
        FilledButton.icon(onPressed:_busy?null:_run,icon:const Icon(Icons.search),label:const Text('بحث')),
        if(_busy)const LinearProgressIndicator(),
        if(_failure!=null)Text(_failure!),
        if(_searched&&!_busy&&_rows.isEmpty&&_failure==null)const Text('لا توجد نتائج'),
        Expanded(child:ListView(children:[for(final r in _rows)ListTile(
          title:Text(_d(r['displayName'])),subtitle:r['directorate']==null?null:Text(_d(r['directorate'])),
          onTap:_busy?null:()=>Navigator.pop(context,r))])),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء'))]));
}
class _LandEditor extends StatefulWidget{
  const _LandEditor({required this.entity,required this.schoolName,required this.geo,required this.coordinates});
  final InfraRow entity;final String schoolName;final List<InfraRow> geo;final dynamic coordinates;
  @override State<_LandEditor> createState()=>_LandEditorState();
}
class _LandEditorState extends State<_LandEditor>{
  final _form=GlobalKey<FormState>();
  late final InfraRow v={
    for(final k in InfrastructureApi.landFields)k:null,
    'coordinates':widget.coordinates,'directorate':widget.entity['ancestorGDOName'],
    'ministryEntityId':InfrastructureApi.id(widget.entity['ancestorGDOId']),
    'owningSchoolName':widget.schoolName,'hasWater':false,'hasElectricity':false,
    'hasSewage':false,'isAllocatedForSchool':true,'hasConstructionProject':false,
  };
  List<InfraRow> _children(Iterable<InfraRow> rows)=>[
    for(final r in rows)if(r['children'] is List)
      ...InfrastructureApi.rows(r['children']).where((x)=>x['isDisabled']!=true)
  ];
  List<InfraRow> _nodes(Iterable<InfraRow> rows)=>[
    for(final r in rows)if(_s(r['name']).isNotEmpty){'value':r['name'],'displayName':r['name']}
  ];
  Map<String,List<InfraRow>> get _options{
    final p=_children(widget.geo),d=_children(p.where((r)=>r['name']==v['governorate']));
    final s=_children(d.where((r)=>r['name']==v['district']));
    return {
      'landOwnershipStatus':_opts({1:'مملوكة للوزارة',2:'قيد التخصيص',3:'متنازع عليها',4:'غير محددة'}),
      'landAffiliation':_opts({1:'وزارة التربية',2:'مستأجرة',3:'جهة أخرى'}),
      'landPlotType':_opts({1:'طابو صرف',2:'أرض زراعية'}),
      'deedType':_opts({25:'سند 25 (دائمي)',23:'سند 23 (مؤقت)',1:'أخرى'}),
      'projectStatus':_opts({1:'متوقف',2:'ساري العمل به',3:'لم ينفذ'}),
      'encroachmentType':_opts({1:'تجاوز كلي',2:'تجاوز جزئي'}),
      'encroachingParty':_opts({1:'حكومية',2:'غير حكومية'}),
      'directorate':_opts({widget.entity['ancestorGDOName']:_s(widget.entity['ancestorGDOName'])}),
      'governorate':_nodes(p),'district':_nodes(d),'subdistrict':_nodes(s),
    };
  }
  bool _visible(_Field f)=>switch(f.key){
    'otherAffiliationName'=>v['landAffiliation']==3,
    'otherDeedTypeName'=>v['deedType']==1,
    'projectName'||'projectStatus'=>v['hasConstructionProject']==true,
    'projectNotImplementedReason'=>v['hasConstructionProject']==true&&const {1,3}.contains(v['projectStatus']),
    'encroachmentType'||'encroachingParty'||'encroachingPartyName'=>v['isEncroached']==true,
    'partialEncroachmentType'=>v['isEncroached']==true&&v['encroachmentType']==2,
    _=>true,
  };
  void _save(){
    if(!_form.currentState!.validate())return;
    final body=InfraRow.from(v);
    for(final f in _landFields)if(!_visible(f))body[f.key]=null;
    Navigator.pop(context,body);
  }
  @override Widget build(BuildContext context)=>Directionality(textDirection:TextDirection.rtl,
    child:EmisPageScaffold(appBar:const EmisPageAppBar(title:Text('تسجيل قطعة أرض جديدة'),icon:Icons.landscape_rounded),
      body:Form(key:_form,child:ListView(padding:const EdgeInsets.all(16),children:[
        EmisSection(title:'المعلومات القانونية والجغرافية والخدمات',icon:Icons.landscape_rounded,
          children:[_Fields(fields:_landFields.where(_visible).toList(),values:v,options:_options,
            change:(k,x)=>setState((){
              v[k]=x;if(k=='governorate'){v['district']=null;v['subdistrict']=null;}
              if(k=='district')v['subdistrict']=null;
            }))]),
        FilledButton.icon(onPressed:_save,icon:const Icon(Icons.check),label:const Text('اعتماد الأرض وربطها بالبناية')),
        const Text('لن تُرسل بيانات الأرض إلا عند تأكيد حفظ البناية.'),
      ]))));
}
class _Editor extends StatefulWidget{
  const _Editor({required this.api,required this.kind,required this.schoolName,
    required this.options,required this.entity,required this.summary,this.original,this.initialLand});
  final InfrastructureApi api;final InfraKind kind;final String schoolName;
  final Map<String,List<InfraRow>> options;final InfraRow entity,summary;
  final InfraRow? original,initialLand;
  @override State<_Editor> createState()=>_EditorState();
}
class _EditorState extends State<_Editor>{
  final _form=GlobalKey<FormState>();
  late InfraRow v;late Map<String,List<InfraRow>> options;
  InfraRow? _land,_draft;String? _failure;
  bool _saving=false,_loading=false,_attempted=false;
  bool get building=>widget.kind==InfraKind.buildings;
  bool get editing=>widget.original!=null;
  @override void initState(){
    super.initState();options=Map.of(widget.options);_land=widget.initialLand;
    final school=widget.api.school;
    if(building){
      v={for(final k in InfrastructureApi.buildingFields)k:null,
        'name':widget.schoolName,'buildingMaterials':<dynamic>[],
        'assignedSchoolId':school,'ministryEntityId':school,'isDisabled':false,
        'extraClassRooms':0,'numberOfNoneStudyingRooms':0,'numberOfFloors':1,
        'hasServiceWing':false,'isExpandible':false,'hasPlayYard':false,'hasGarden':false,
        'hasIndependentActivityHall':false,'coordinates':widget.summary['defaultCoordinates'],
        ...?widget.original};
      options['assignedSchoolId']=_opts({school:widget.schoolName});
      final owner=InfrastructureApi.id(widget.entity['ancestorGDOId']);
      options['ministryEntityId']=_opts({school:widget.schoolName,
        if(owner!=null)owner:_s(widget.entity['ancestorGDOName'])});
      if(v['constructionDate'] is String&&_s(v['constructionDate']).length>10)
        v['constructionDate']=_s(v['constructionDate']).substring(0,10);
    }else if(widget.kind==InfraKind.appendices){
      v={for(final k in InfrastructureApi.appendixFields)k:null,
        'id':0,'ministryEntityId':school,'isDisabled':false,...?widget.original};
    }else{
      v={for(final k in InfrastructureApi.assetFields)k:null,'schoolId':school,
        'quantity':1,'serialNumber':'','ownershipType':2,'isDisabled':false,...?widget.original};
      for(final field in ['purchaseDate','serviceStartDate','entryVoucherDate','exitVoucherDate']){
        if(v[field] is String&&_s(v[field]).length>10)v[field]=_s(v[field]).substring(0,10);
      }
      options['ownershipType']=_opts({1:'عائد للبناية',2:'عائد للمدرسة'});
      options['wing']=_opts({1:'الجناح الإداري',2:'الجناح الدراسي'});
    }
  }
  bool _visible(_Field f){
    if(building){
      if(f.key=='currentStatus')return !editing;
      if(f.key=='otherAffiliationName')return v['affiliation']=='جهة أخرى';
    }
    if(widget.kind==InfraKind.appendices){
      final t=v['appendixType'];
      if(f.key=='roomPlace')return const {'مختبر','قاعة','مكتبة','ورشة'}.contains(t);
      if(f.key=='name')return !const {'مختبر','مكتبة','حانوت'}.contains(t);
      if(f.key=='area')return const {'ساحة مدرسية','ساحة خضراء','ساحة رياضية','استوديو'}.contains(t)
        ||(editing&&widget.original?['appendixType']==t&&widget.original?['area']!=null);
      if(f.key=='capacity')return const {'قاعة','مسرح','مختبر','ورشة','مكتبة'}.contains(t)
        ||(editing&&widget.original?['appendixType']==t&&widget.original?['capacity']!=null);
      if(f.key=='labType')return t=='مختبر';
      if(const {'libraryType','booksCount'}.contains(f.key))return t=='مكتبة';
      if(const {'canteenPlaceType','committeeHeadName','committeeMembers','investorName'}.contains(f.key))return t=='حانوت';
      if(f.key=='hasGames')return t=='حديقة ألعاب';
    }
    if(widget.kind==InfraKind.assets){
      if(f.key=='realEstateId')return v['ownershipType']==1;
      if(f.key=='currentStatus')return !editing;
    }
    return true;
  }
  void _applyLand(InfraRow r){
    _land=r;_draft=null;v['infrastructureLandId']=InfrastructureApi.id(r['id']??r['value']);
    v['areaName']=r['areaName'];v['areaNumber']=r['areaNumber'];
    v['landNumber']=r['plotNumber'];v['coordinates']=r['coordinates'];
  }
  Future<void> _searchLand()async{
    final r=await showDialog<InfraRow>(context:context,builder:(_)=>_Lookup(
      title:'البحث عن قطعة أرض مسجلة',search:widget.api.landSearch));
    if(r==null||!mounted)return;setState(()=>_loading=true);
    try{
      final key=InfrastructureApi.id(r['value']);
      if(key==null)throw StateError('رقم الأرض غير صالح');
      final data=await widget.api.land(key);
      if(mounted)setState(()=>_applyLand(data));
    }catch(e){if(mounted)setState(()=>_failure=_error(e));}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  Future<void> _newLand()async{
    setState(()=>_loading=true);
    try{
      if(InfrastructureApi.id(widget.entity['ancestorGDOId'])==null||
          _s(widget.entity['ancestorGDOName']).isEmpty)throw StateError('تعذر تأكيد المديرية');
      final geo=await widget.api.geography();
      if(!mounted)return;
      final data=await Navigator.push<InfraRow>(context,MaterialPageRoute(builder:(_)=>_LandEditor(
        entity:widget.entity,schoolName:widget.schoolName,geo:geo,coordinates:widget.summary['defaultCoordinates'])));
      if(data!=null&&mounted)setState((){
        _draft=data;_land=null;v['infrastructureLandId']=null;
        v['areaName']=data['areaName'];v['areaNumber']=data['areaNumber'];
        v['landNumber']=data['plotNumber'];v['coordinates']=data['coordinates'];
      });
    }catch(e){if(mounted)setState(()=>_failure=_error(e));}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  bool get _responsibleVisible=>widget.kind==InfraKind.appendices&&
    !const {'ساحة مدرسية','ساحة خضراء','ساحة رياضية','استوديو'}.contains(v['appendixType']);
  void _change(String key,dynamic value){
    setState((){
      if(v[key]!=value){
        if(widget.kind==InfraKind.appendices&&const {'appendixType','roomPlace'}.contains(key))
          v['roomId']=null;
        if(widget.kind==InfraKind.assets&&const {'ownershipType','realEstateId','wing'}.contains(key))
          v['roomId']=null;
        if(widget.kind==InfraKind.assets&&key=='ownershipType')v['realEstateId']=null;
      }
      v[key]=value;
      if(widget.kind==InfraKind.appendices&&key=='appendixType'){
        for(final field in _appendixFields)if(!_visible(field))v[field.key]=null;
        if(!_responsibleVisible){v['responsibleEmployeeId']=null;v['responsibleName']=null;}
      }
    });
  }
  Future<void> _employee()async{
    final r=await showDialog<InfraRow>(context:context,builder:(_)=>_Lookup(
      title:'البحث عن الموظف المسؤول',search:widget.api.employeeSearch));
    if(r!=null&&mounted)setState((){
      v['responsibleEmployeeId']=InfrastructureApi.id(r['value']);v['responsibleName']=r['displayName'];
    });
  }
  Future<void> _save()async{
    if(_saving||_loading||_attempted||!_form.currentState!.validate())return;
    if(building&&_draft==null&&InfrastructureApi.id(v['infrastructureLandId'])==null){
      setState(()=>_failure='اختر أرضاً مسجلة أو أدخل بيانات أرض جديدة');return;
    }
    final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(
      title:const Text('تأكيد الحفظ في EMIS'),
      content:Text(_draft!=null?'ستسجل قطعة الأرض أولاً ثم تربط بالبناية. هل تؤكد؟':
        'هل تؤكد ${editing?'تعديل':'إضافة'} السجل للمدرسة الحالية؟'),
      actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('حفظ'))]));
    if(ok!=true||!mounted||_saving)return;
    setState((){_saving=true;_attempted=true;_failure=null;});
    bool landCreated=false;
    try{
      if(building){
        if(_draft!=null){
          if(!editing)await widget.api.verifyAddBuilding();
          final data=InfraRow.from(_draft!);
          final key=await widget.api.addLand(data);landCreated=true;_applyLand({...data,'id':key});
        }
        if(v['affiliation']!='جهة أخرى')v['otherAffiliationName']=null;
        await widget.api.saveBuilding(v,original:widget.original);
      }else if(widget.kind==InfraKind.appendices){
        for(final f in _appendixFields)if(!_visible(f))v[f.key]=null;
        if(v['roomPlace']==null)v['roomId']=null;
        if(!_responsibleVisible){v['responsibleEmployeeId']=null;v['responsibleName']=null;}
        await widget.api.addAppendix(v,original:widget.original);
      }else{await widget.api.addAsset(v,original:widget.original);}
      if(!mounted)return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('قبل EMIS الطلب. ستعاد قراءة القائمة.')));
      setState(()=>_saving=false);Navigator.pop(context,true);
    }catch(e){
      if(mounted)setState((){
        _failure='${landCreated?'تم تسجيل الأرض برقم ${v['infrastructureLandId']} قبل تعذر حفظ البناية. ':''}${_error(e)}\nلتجنب التكرار تحقق من السجلات قبل إرسال طلب جديد.';
      });
    }finally{if(mounted)setState(()=>_saving=false);}
  }
  @override Widget build(BuildContext context){
    final disabled=_loading||_saving||_attempted;
    final fields=(building?_buildingFields:widget.kind==InfraKind.appendices?_appendixFields:_assetFields)
      .where(_visible).toList();
    return PopScope(canPop:!_saving,child:Directionality(textDirection:TextDirection.rtl,
      child:EmisPageScaffold(appBar:EmisPageAppBar(
        title:Text('${editing?'تعديل':'إضافة'} ${_titles[widget.kind]}'),icon:_icons[widget.kind]!),
        body:Form(key:_form,child:ListView(padding:const EdgeInsets.all(16),children:[
          if(_loading||_saving)const LinearProgressIndicator(),
          if(_failure!=null)EmisSection(title:'تنبيه',icon:Icons.warning_amber_rounded,
            accent:EmisDesign.gold,children:[Text(_failure!)]),
          if(building)EmisSection(title:'قطعة الأرض',icon:Icons.landscape_rounded,children:[
            if(_draft!=null||_land!=null)...[
              Text('المقاطعة: ${_d(v['areaName'])} / ${_d(v['areaNumber'])}'),
              Text('القطعة: ${_d(v['landNumber'])} • ${_d(v['coordinates'])}'),
              Text(_draft!=null?'قطعة جديدة بانتظار الحفظ':'رقم السجل: ${_d(v['infrastructureLandId'])}'),
            ],
            OutlinedButton.icon(onPressed:disabled?null:_searchLand,
              icon:const Icon(Icons.search),label:const Text('اختيار أرض مسجلة')),
            OutlinedButton.icon(onPressed:disabled?null:_newLand,
              icon:const Icon(Icons.add_location_alt_outlined),label:const Text('تسجيل أرض جديدة')),
          ]),
          EmisSection(title:'بيانات السجل',icon:_icons[widget.kind]!,children:[
            AbsorbPointer(absorbing:disabled,child:_Fields(fields:fields,values:v,options:options,
              change:_change)),
            if(editing&&widget.kind==InfraKind.assets)Text('الحالة الحالية: '+_d(widget.original?['currentStatusName'])),
            if(_responsibleVisible)...[
              Text('الموظف المسؤول: ${_d(v['responsibleName'])}'),
              OutlinedButton.icon(onPressed:disabled?null:_employee,
                icon:const Icon(Icons.person_search),label:const Text('اختيار الموظف المسؤول')),
              if(v['responsibleEmployeeId']!=null)TextButton(onPressed:disabled?null:()=>setState((){
                v['responsibleEmployeeId']=null;v['responsibleName']=null;
              }),child:const Text('إلغاء اختيار المسؤول')),
            ],
          ]),
          if(_attempted&&!_saving)FilledButton.icon(onPressed:()=>Navigator.pop(context,true),
            icon:const Icon(Icons.refresh),label:const Text('العودة وإعادة تحميل السجلات'))
          else FilledButton.icon(onPressed:disabled?null:_save,
            icon:const Icon(Icons.save_rounded),label:const Text('حفظ في EMIS')),
        ])),
      )));
  }
}
const _labels=<String,String>{
  'id':'رقم السجل','buildingStatusName':'حالة البناية','currentStatusName':'الحالة',
  'assignedSchoolName':'المدرسة المخصصة','ministryEntityName':'الجهة المالكة',
  'infrastructureLandName':'قطعة الأرض','infrastructureLandId':'رقم سجل الأرض',
  'totalNumberOfRooms':'إجمالي الغرف','areaName':'اسم المقاطعة','areaNumber':'رقم المقاطعة',
  'landNumber':'رقم القطعة','coordinates':'الإحداثيات','affiliationName':'العائدية',
  'isDisabled':'السجل معطل','isVerified':'تم التحقق','isSharedFromHost':'مشتركة من مضيف',
  'responsibleName':'الموظف المسؤول','responsibleEmployeeId':'رقم الموظف',
  'roomId':'رقم الغرفة','roomName':'الغرفة','serialNumber':'الرقم التسلسلي',
  'schoolName':'المدرسة','realEstateName':'اسم البناية','wingName':'الجناح',
  'ownershipTypeName':'العائدية','hostedSchoolName':'المدرسة المستضافة',
  'hostSchoolName':'المدرسة المضيفة','hostRealEstateName':'البناية المضيفة',
  'startDate':'تاريخ البداية','endDate':'تاريخ النهاية','hostingReason':'سبب الاستضافة',
  'otherHostingReason':'السبب الآخر','statusName':'الحالة',
  'landOwnershipStatusName':'حالة الملكية','landAffiliationName':'عائدية الأرض',
  'landPlotTypeName':'نوع القطعة','deedTypeName':'نوع السند',
  'projectStatusName':'حالة المشروع','encroachmentTypeName':'نوع التجاوز',
  'propertyRecordDocumentPath':'وثيقة سجل العقار','landAllocationDocumentPath':'وثيقة التخصيص',
  'landMapDocumentPath':'خارطة الأرض','createdAt':'تاريخ الإنشاء','lastUpdateAt':'آخر تحديث',
};
class _Details extends StatelessWidget{
  const _Details({required this.kind,required this.data,this.land});
  final InfraKind kind;final InfraRow data;final InfraRow? land;
  List<Widget> _details(InfraRow row,List<_Field> fields){
    final labels={for(final f in fields)f.key:f.label,..._labels};
    const hidden={'createdBy','lastUpdateBy','byUserId','statusHistories'};
    return [for(final e in row.entries)
      if(!hidden.contains(e.key)&&e.value!=null&&e.value!=''&&e.value is! Map&&
          (e.value is! List||e.key=='buildingMaterials'))
        Padding(padding:const EdgeInsets.symmetric(vertical:5),child:Row(
          crossAxisAlignment:CrossAxisAlignment.start,children:[
            Expanded(child:Text(labels[e.key]??e.key)),
            Expanded(child:Text(_d(e.value),textAlign:TextAlign.end)),
          ]))];
  }
  @override Widget build(BuildContext context){
    final fields=switch(kind){
      InfraKind.buildings=>_buildingFields,InfraKind.appendices=>_appendixFields,
      InfraKind.assets=>_assetFields,InfraKind.hostings=><_Field>[],
    };
    final history=data['statusHistories'];
    return Directionality(textDirection:TextDirection.rtl,child:EmisPageScaffold(
      appBar:EmisPageAppBar(title:Text('تفاصيل ${_titles[kind]}'),icon:_icons[kind]!),
      body:ListView(padding:const EdgeInsets.all(16),children:[
        EmisSection(title:'تفاصيل السجل',icon:_icons[kind]!,children:_details(data,fields)),
        if(land!=null)EmisSection(title:'تفاصيل قطعة الأرض',icon:Icons.landscape_rounded,
          children:_details(land!,_landFields)),
        if(history is List)EmisSection(title:'سجل تغييرات الحالة',icon:Icons.history,
          children:[if(history.isEmpty)const Text('لا توجد تغييرات مسجلة'),
            for(final h in history.whereType<Map>())ListTile(title:Text(_d(h['newStatusName'])),
              subtitle:Text('${_d(h['at'])}\n${_d(h['reason'])}\n${_d(h['byUserName'])}')),
          ]),
      ]),
    ));
  }
}
