import 'package:flutter/material.dart';
import 'emis_page_design.dart';

/// Presentation only; the notebook bridge verifies every save and checkpoint.
class NotebookNativePanel extends StatefulWidget {
  const NotebookNativePanel({super.key, required this.school, required this.data, required this.schoolConfirmed,
    required this.stages, required this.selectedStage, required this.showAll,
    required this.loading, required this.sending, required this.catalogFailed,
    required this.loadMessage, required this.onStage, required this.onShowAll,
    required this.onRefreshStages, required this.onLoad, required this.onCommand,
    required this.onExport, required this.onOfficial, required this.onStaff,
    this.settingsOpen=false, this.onCloseSettings, this.onBackSettings, this.onOpenSettings,this.scanSummary=''});
  final String school,loadMessage,scanSummary;
  final Map<String,dynamic> data;
  final List<MapEntry<String,String>> stages;
  final String? selectedStage;
  final bool showAll,loading,sending,catalogFailed,schoolConfirmed,settingsOpen;
  final ValueChanged<String?> onStage;
  final ValueChanged<bool> onShowAll;
  final VoidCallback onRefreshStages,onLoad,onOfficial,onStaff;
  final VoidCallback? onCloseSettings,onBackSettings,onOpenSettings;
  final void Function(Map<String,dynamic>) onCommand;
  final ValueChanged<bool> onExport;
  @override
  State<NotebookNativePanel> createState()=>_NotebookNativePanelState();
}
class _NotebookNativePanelState extends State<NotebookNativePanel>{
  final _search=TextEditingController();
  String filter='all';
  int limit=50;
  bool? _stageExpanded;
  Map<String,dynamic> get data=>widget.data;
  bool get ready=>widget.selectedStage!=null&&data['scope']==widget.selectedStage;
  bool get busy=>ready&&(data['busy']==true||data['confirming']==true);
  bool get batch=>ready&&data['batch']==true;
  bool get checked=>ready&&data['checked']==true;
  bool get setupNeeded=>ready&&data['setupNeeded']==true;
  bool get blocked=>busy||widget.loading||widget.sending;
  bool get locked=>blocked||batch;
  bool get stageExpanded=>_stageExpanded??!ready;
  String text(dynamic v)=>v?.toString()??'';
  int number(dynamic v)=>v is num?v.toInt():0;
  List<Map<String,dynamic>> maps(dynamic v)=>v is List?v.whereType<Map>().map((m)=>Map<String,dynamic>.from(m)).toList():[];
  List<Map<String,dynamic>> get rows=>ready?maps(data['rows']):[];
  String get stageLabel{
    for(final s in widget.stages){if(s.key==widget.selectedStage)return s.value;}
    return ready?text(data['stageLabel']):'اختر الصف';
  }
  void send(String action)=>widget.onCommand({'action':action});
  Widget action(String label,IconData icon,VoidCallback? tap)=>OutlinedButton.icon(onPressed:tap,icon:Icon(icon),label:Text(label));
  Widget panel(List<Widget> children)=>Container(
    margin:const EdgeInsets.only(bottom:10),padding:const EdgeInsets.all(12),
    decoration:EmisDesign.panelDecoration(Theme.of(context).brightness==Brightness.dark),
    child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:children),
  );
  Widget heading(String title)=>Padding(padding:const EdgeInsets.symmetric(vertical:5),
    child:Text(title,style:const TextStyle(fontFamily:'Cairo',fontWeight:FontWeight.w800,fontSize:16)));
  @override
  void didUpdateWidget(covariant NotebookNativePanel oldWidget){
    super.didUpdateWidget(oldWidget);
    if(oldWidget.selectedStage!=widget.selectedStage||oldWidget.data['scope']!=data['scope']){
      _search.clear();filter='all';limit=50;_stageExpanded=null;
    }
    if(ready&&oldWidget.data['checked']!=true&&checked)_stageExpanded=false;
  }
  @override
  void dispose(){_search.dispose();super.dispose();}
  String get phase{
    if(widget.settingsOpen&&ready||setupNeeded)return '٢ — تهيئة القيم المثبتة';
    if(!ready)return '١ — اختيار الصف الدراسي';
    if(data['operation']=='match'||!checked&&!batch&&!busy)return '٣ — جلب الطلاب والمطابقة';
    if(data['operation']=='confirm')return '٤ — تأكيد التسجيل';
    if(busy||batch)return '٥ — الإدخال والمتابعة';
    if(data['completed']==true)return '٦ — النتائج النهائية';
    return '٤ — تحديد الطلاب والانتساب';
  }
  Widget progressPanel(){
    final max=number(data['total']),done=number(data['progress']);
    final percent=max>0?(done/max).clamp(0.0,1.0).toDouble():0.0;
    final registering=data['operation']=='register';
    return panel([
      heading(data['operation']=='setup'?'تحميل معلومات الطلبة':data['operation']=='confirm'?'تأكيد التسجيل':data['operation']=='match'?'جاري المطابقة':busy?'جاري إدخال الطلاب':'دفعة متوقفة — قابلة للاستئناف'),
      Text(stageLabel),
      if(text(data['current']).isNotEmpty)Text(text(data['current']),style:const TextStyle(fontFamily:'Cairo',fontSize:18,fontWeight:FontWeight.w800)),
      const SizedBox(height:10),
      if(registering||batch)Text((percent*100).round().toString()+'%',textAlign:TextAlign.center,
        style:const TextStyle(fontFamily:'Cairo',fontWeight:FontWeight.w800,fontSize:30)),
      LinearProgressIndicator(value:registering||batch?percent:null),
      if(registering||batch)Text('$done / $max',textAlign:TextAlign.center),
      if(registering||batch)Text(text(data['metrics'])),
      Text(text(data['log'])),
      if(data['terminateRequested']==true||data['terminated']==true)const Text('جارٍ إنهاء الدفعة وحفظ حالة آخر عملية…')
      else if(busy)Wrap(spacing:8,runSpacing:6,children:[
        FilledButton.icon(onPressed:widget.sending?null:()=>send('stop'),icon:const Icon(Icons.pause_rounded),label:const Text('إيقاف مؤقت')),
        OutlinedButton.icon(onPressed:widget.sending?null:()=>send('terminate'),icon:const Icon(Icons.stop_circle_outlined),label:const Text('إيقاف نهائي')),
      ]),
      if(!busy&&batch&&data['terminateRequested']!=true&&data['terminated']!=true)Wrap(spacing:8,runSpacing:6,children:[
        action('استئناف',Icons.play_arrow_rounded,blocked||(!widget.schoolConfirmed&&data['restoreDecision']!=true)||(setupNeeded&&data['restoreDecision']!=true)?null:()=>send(data['restoreDecision']==true?'resumeRestored':'start')),
        action('إيقاف نهائي',Icons.stop_circle_outlined,blocked?null:()=>send('terminate')),
        action('إعدادات الصف',Icons.settings_outlined,blocked?null:widget.onOpenSettings),
      ]),
    ]);
  }
  Widget stagePicker()=>panel([
    Row(children:[
      Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[heading('الصف الدراسي'),Text(stageLabel)])),
      IconButton(tooltip:stageExpanded?'طي اختيار الصف':'تغيير الصف',onPressed:locked?null:()=>setState(()=>_stageExpanded=!stageExpanded),
        icon:Icon(stageExpanded?Icons.expand_less:Icons.expand_more)),
    ]),
    if(stageExpanded)...[
      Row(children:[
        Expanded(child:DropdownButtonFormField<String>(
          key:ValueKey(widget.selectedStage),isExpanded:true,
          initialValue:widget.stages.any((s)=>s.key==widget.selectedStage)?widget.selectedStage:null,
          decoration:const InputDecoration(labelText:'الصف المصدر في EMIS',border:OutlineInputBorder()),
          hint:Text(widget.catalogFailed?'تعذر تحميل الصفوف':'اختر الصف'),
          items:widget.stages.map((s)=>DropdownMenuItem(value:s.key,child:Text(s.value,overflow:TextOverflow.ellipsis))).toList(),
          onChanged:locked?null:widget.onStage,
        )),
        IconButton(tooltip:'تحديث الصفوف',onPressed:locked?null:widget.onRefreshStages,icon:const Icon(Icons.refresh)),
      ]),
    ],
    if(!ready||stageExpanded||batch)FilledButton.icon(
      onPressed:widget.selectedStage==null||blocked?null:widget.onLoad,
      icon:const Icon(Icons.download_rounded),
      label:Text(widget.loadMessage.isNotEmpty?widget.loadMessage:ready?'تحديث بيانات الصف والمطابقة':'جلب طلاب الصف')),
    if(batch)const Text('لتغيير الصف، اختر إيقاف نهائي للدفعة الحالية.'),
  ]);
  Widget optionsPanel(){
    final fields=maps(data['fields']).where((f)=>f['key']!='year'&&f['key']!='section').toList();
    final mixed=data['mixedSchool']==true;
    Map<String,dynamic>? field(String key){for(final f in fields){if(f['key']==key)return f;}return null;}
    Widget item(Map<String,dynamic> f){
      final key=text(f['key']),label=text(f['label']),scopeField=key=='sex'||key=='branch';
      final enabled=ready&&!blocked&&(!batch||key!='branch'&&(key!='sex'||mixed))&&(scopeField||data['settingsReady']==true);
      final options=<String>{if(f['options'] is List)...(f['options'] as List).whereType<String>()}.where((x)=>x.isNotEmpty).toList();
      final shown=label.isEmpty||options.contains(label)?options:[...options,label];
      final invalid=label.isNotEmpty&&!options.contains(label);
      return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        const SizedBox(height:8),
        DropdownButtonFormField<String>(
          key:ValueKey(text(data['scope'])+'|'+key+'|'+label),
          initialValue:label.isEmpty?null:label,isExpanded:true,
          decoration:InputDecoration(labelText:key=='branch'?'الفرع الوجهة في الدفتر':mixed&&key=='sex'?'الجنس لتحميل النموذج':text(f['title']),
            border:const OutlineInputBorder(),errorText:invalid?'القيمة المحفوظة غير متاحة':null),
          hint:const Text('اختر قيمة'),
          items:[const DropdownMenuItem(value:'',child:Text('غير مثبت')),for(final x in shown)DropdownMenuItem(value:x,child:Text(x,overflow:TextOverflow.ellipsis))],
          onChanged:enabled&&shown.isNotEmpty?(x)=>widget.onCommand({'action':'rule','key':key,'label':x??'','fixed':(x??'').isNotEmpty&&!(mixed&&key=='sex')}):null,
        ),
      ]);
    }
    Widget group(String title,List<String> keys)=>panel([heading(title),for(final key in keys)if(field(key)!=null)item(field(key)!)]);
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      panel([
        heading('إعدادات الصف الدراسي'),Text(stageLabel),
        Text(data['settingsValid']==true?'تم تحميل الخيارات والتحقق منها':'الخيارات تحتاج تحميل أو مراجعة'),
        const Text('اختيار القيمة يثبتها مباشرة. اختر غير مثبت لإلغائها. سنة التولد والشعبة من EMIS؛ شعبة المنتسب ض.'),
        if(mixed)const Text('مدرسة مختلطة: جنس كل طالب من EMIS. الاختيار هنا لتحميل النموذج فقط.'),
        if(batch)const Text('الفرع محمي أثناء الدفعة. يمكن تصحيح القيم الأخرى ثم إعادة المطابقة.'),
      ]),
      panel([
        heading('تحديد نطاق التسجيل'),
        const Text('اختر الفرع الذي تريد التسجيل فيه. أنت المسؤول عن صحة اختيار الصف والفرع.'),
        if(field('sex')!=null)item(field('sex')!),
        if(field('branch')!=null)item(field('branch')!),
        FilledButton.icon(onPressed:!blocked&&text(field('sex')?['label']).isNotEmpty&&text(field('branch')?['label']).isNotEmpty?()=>send('loadOptions'):null,
          icon:const Icon(Icons.download_rounded),label:const Text('معلومات الطلبة')),
        if(text(data['settingsMessage']).isNotEmpty)Text(text(data['settingsMessage'])),
        if(busy)...[const LinearProgressIndicator(),action('إيقاف التحميل',Icons.pause,widget.sending?null:()=>send('stop'))],
      ]),
      if(data['settingsReady']==true)...[
        group('البيانات العامة',['nation','religion','lang']),
        group('البيانات الامتحانية',['eligible','vision','fail']),
      ],
      action('مسح إعدادات الصف',Icons.restart_alt,ready&&!locked?()=>send('resetPrefs'):null),
      FilledButton(onPressed:blocked||data['settingsValid']==false?null:widget.onCloseSettings,child:const Text('تم — العودة إلى الطلاب')),
      TextButton(onPressed:blocked?null:widget.onBackSettings,child:const Text('رجوع لاختيار الصف')),
    ]);
  }
  bool needsReview(Map<String,dynamic> r)=>r['resolved']!=true&&r['kind']!='new'&&r['kind']!='update'&&r['kind']!='unchecked';
  int countFor(String f)=>f=='all'?rows.length:rows.where((r)=>f=='ready'?r['kind']=='new':f=='update'?r['kind']=='update':f=='matched'?r['resolved']==true:needsReview(r)).length;
  List<Map<String,dynamic>> get filtered=>rows.where((r){
    final q=_search.text.trim();
    return (text(r['name'])+' '+text(r['section'])+' '+text(r['status'])).contains(q)
      &&(filter=='all'||(filter=='ready'&&r['kind']=='new')||(filter=='update'&&r['kind']=='update')||(filter=='matched'&&r['resolved']==true)||(filter=='review'&&needsReview(r)));
  }).toList();
  Widget searchBar()=>Padding(padding:const EdgeInsets.fromLTRB(12,8,12,4),child:Column(children:[
    Row(children:[
      Expanded(child:TextField(controller:_search,onChanged:(_)=>setState(()=>limit=50),
        decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'البحث عن طالب',isDense:true,border:OutlineInputBorder()))),
      PopupMenuButton<String>(tooltip:'التحديد والانتساب',enabled:!locked,onSelected:send,itemBuilder:(context)=>const [
        PopupMenuItem(value:'allReady',child:Text('تحديد الجاهزين للإضافة والتحديث')),
        PopupMenuItem(value:'all',child:Text('تحديد جميع غير المطابقين')),
        PopupMenuItem(value:'none',child:Text('إلغاء التحديد')),
        PopupMenuItem(value:'affAll',child:Text('الكل انتساب')),
        PopupMenuItem(value:'affNone',child:Text('إلغاء الانتساب الجماعي')),
      ]),
    ]),
    SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[
      for(final f in const {'all':'الكل','ready':'إضافة','update':'تحديث','matched':'مسجل','review':'مراجعة'}.entries)
        Padding(padding:const EdgeInsetsDirectional.only(end:5),child:ChoiceChip(label:Text(f.value+' '+countFor(f.key).toString()),
          selected:filter==f.key,onSelected:(_)=>setState((){filter=f.key;limit=50;}))),
    ])),
  ]));
  Widget studentTile(Map<String,dynamic> r){
    final matched=r['resolved']==true,review=needsReview(r),colors=Theme.of(context).colorScheme;
    return ExpansionTile(
      key:PageStorageKey(text(data['scope'])+'|'+text(r['id'])),
      tilePadding:const EdgeInsets.symmetric(horizontal:6),
      childrenPadding:const EdgeInsetsDirectional.only(start:16,end:8,bottom:6),
      leading:matched?Icon(Icons.check_circle_outline,color:colors.primary):
        Checkbox(value:r['selected']==true,onChanged:locked?null:(x)=>widget.onCommand({'action':'row','id':r['id'],'field':'selected','value':x??false})),
      title:Text(text(r['name']),maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(fontFamily:'Cairo',fontWeight:FontWeight.w700,fontSize:13)),
      subtitle:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('التولد: '+text(r['year'])+' | الشعبة: '+text(r['target'])),
        Text(text(r['status']),maxLines:3,overflow:TextOverflow.ellipsis,style:TextStyle(fontFamily:'Cairo',fontSize:11,color:review?colors.error:matched?colors.primary:colors.onSurfaceVariant)),
      ]),
      children:[
        Align(alignment:AlignmentDirectional.centerStart,child:Text('شعبة EMIS: '+text(r['section'])+' | الجنس: '+text(r['gender']))),
        CheckboxListTile(contentPadding:EdgeInsets.zero,dense:true,title:const Text('انتساب (ض)'),value:r['aff']==true,
          onChanged:locked||matched||r['canAff']==false?null:(x)=>widget.onCommand({'action':'row','id':r['id'],'field':'aff','value':x??false})),
      ],
    );
  }
  Widget resultsPanel()=>panel([
    heading(data['completed']==true?'النتائج النهائية':'ملخص المطابقة'),
    if(widget.scanSummary.isNotEmpty)ExpansionTile(title:const Text('تفاصيل جلب بيانات الصف'),children:[Text(widget.scanSummary)]),
    Row(children:[_metric('طلاب الصف',rows.length),_metric('مسجل ومطابق',countFor('matched'))]),
    Row(children:[_metric('جاهز للإضافة',countFor('ready')),_metric('يحتاج تحديث',countFor('update'))]),
    Row(children:[_metric('للمراجعة',countFor('review')),_metric('تم تحديثه',rows.where((r)=>r['kind']=='updated').length)]),
    if(!checked&&!setupNeeded)const Text('سيعاد التحقق من المطابقة قبل التسجيل.'),
    if(!checked&&!setupNeeded)action('إعادة المطابقة',Icons.refresh,blocked?null:()=>send('scan')),
    if(setupNeeded)action('تهيئة إعدادات الصف',Icons.settings_outlined,blocked?null:widget.onOpenSettings),
    if(!batch&&text(data['log']).isNotEmpty)Text(text(data['log']),maxLines:3,overflow:TextOverflow.ellipsis),
    if(countFor('review')>0)TextButton(onPressed:()=>setState((){filter='review';limit=50;}),child:const Text('عرض الطلاب للمراجعة')),
    if(checked)ExpansionTile(title:const Text('إحصائيات الشعب والتقرير'),children:[
      Text(text(data['sections'])),
      Wrap(spacing:8,children:[
        action('Excel',Icons.table_chart_outlined,blocked?null:()=>widget.onExport(false)),
        action('PDF',Icons.picture_as_pdf_outlined,blocked?null:()=>widget.onExport(true)),
      ]),
    ]),
  ]);
  Widget _metric(String title,int value)=>Expanded(child:Padding(padding:const EdgeInsets.all(5),child:Column(children:[
    Text('$value',style:const TextStyle(fontFamily:'Cairo',fontWeight:FontWeight.w800,fontSize:20)),Text(title,textAlign:TextAlign.center),
  ])));
  @override
  Widget build(BuildContext context){
    final settings=widget.settingsOpen&&ready;
    final showStudents=ready&&!busy&&!settings&&data['restoreDecision']!=true&&data['terminated']!=true;
    final list=filtered;
    final selected=number(data['selected']);
    return Directionality(textDirection:TextDirection.rtl,child:Column(children:[
      if(!settings)Padding(padding:const EdgeInsets.fromLTRB(12,8,12,0),child:Align(
        alignment:AlignmentDirectional.centerStart,child:Text(phase,style:const TextStyle(fontFamily:'Cairo',fontWeight:FontWeight.w700)))),
      if(showStudents)searchBar(),
      Expanded(child:ListView(padding:const EdgeInsets.fromLTRB(12,6,12,12),children:[
        if(data['restoreDecision']==true||data['terminated']==true||data['terminateRequested']==true)progressPanel()
        else if(settings)optionsPanel()
        else if(busy)progressPanel()
        else ...[
          if(!ready||!widget.schoolConfirmed)panel([
            Row(children:[const Icon(Icons.verified_user_outlined),const SizedBox(width:8),
              Expanded(child:Text(widget.school,style:const TextStyle(fontFamily:'Cairo',fontWeight:FontWeight.w800,fontSize:15)))]),
            Text(widget.schoolConfirmed?'الجلسة متصلة — تم تأكيد المدرسة':'الجلسة متصلة — تحقق من المدرسة قبل الحفظ'),
            if(!widget.schoolConfirmed)action('التحقق من المدرسة',Icons.visibility_outlined,blocked?null:widget.onOfficial),
          ]),
          if(widget.loading)const LinearProgressIndicator(),
          stagePicker(),
          if(ready)...[
            if(batch)progressPanel(),
            resultsPanel(),
            if(!setupNeeded||batch)panel([
              heading('طلاب الصف'),
              if(list.isEmpty)const Text('لا توجد نتائج لهذه التصفية.'),
              for(final r in list.take(limit))...[studentTile(r),const Divider(height:1)],
              if(list.length>limit)TextButton(onPressed:()=>setState(()=>limit+=50),child:const Text('عرض المزيد')),
            ]),
          ]else const Padding(padding:EdgeInsets.all(12),child:Text('اختر الصف ثم اجلب طلابه. يتم التحقق من الإعدادات والمطابقة تلقائياً.')),
        ],
      ])),
      if(showStudents&&!batch&&!setupNeeded&&MediaQuery.viewInsetsOf(context).bottom==0)SafeArea(top:false,child:Padding(padding:const EdgeInsets.fromLTRB(12,4,12,8),
        child:SizedBox(width:double.infinity,child:FilledButton.icon(
          onPressed:blocked||selected==0||!widget.schoolConfirmed?null:()=>send('start'),
          icon:const Icon(Icons.play_arrow),label:Text('بدء إدخال '+selected.toString()+' طالباً'))))),
    ]));
  }
}
