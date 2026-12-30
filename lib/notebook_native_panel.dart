import 'package:flutter/material.dart';
import 'emis_page_design.dart';

/// Flutter-only presentation. The browser bridge is the sole authority for
/// session, selection, validation, order and save decisions.
class NotebookNativePanel extends StatefulWidget {
  const NotebookNativePanel({super.key, required this.school, required this.data, required this.schoolConfirmed,
    required this.stages, required this.selectedStage, required this.showAll,
    required this.loading, required this.sending, required this.catalogFailed,
    required this.loadMessage, required this.onStage, required this.onShowAll,
    required this.onRefreshStages, required this.onLoad, required this.onCommand,
    required this.onPlan, required this.onExport, required this.onOfficial,
    required this.onStaff});
  final String school, loadMessage;
  final Map<String, dynamic> data;
  final List<MapEntry<String,String>> stages;
  final String? selectedStage;
  final bool showAll, loading, sending, catalogFailed, schoolConfirmed;
  final ValueChanged<String?> onStage;
  final ValueChanged<bool> onShowAll;
  final VoidCallback onRefreshStages, onLoad, onPlan, onOfficial, onStaff;
  final void Function(Map<String,dynamic>) onCommand;
  final ValueChanged<bool> onExport;

  @override
  State<NotebookNativePanel> createState() => _NotebookNativePanelState();
}

class _NotebookNativePanelState extends State<NotebookNativePanel> {
  String tab = 'students', query = '';
  int limit = 40;
  Map<String,dynamic> get data => widget.data;
  bool get busy => data['busy'] == true || data['confirming'] == true;
  bool get batch => data['batch'] == true;
  bool get ready => widget.selectedStage != null && data['scope'] == widget.selectedStage;
  bool get locked => busy || batch || widget.loading || widget.sending;
  bool get checked => ready && data['checked'] == true;
  String text(dynamic v) => v?.toString() ?? '';
  List<Map<String,dynamic>> maps(dynamic v) => v is List
      ? v.whereType<Map>().map((m) => Map<String,dynamic>.from(m)).toList() : [];
  void send(String action) => widget.onCommand({'action':action});
  Widget action(String label, IconData icon, VoidCallback? onTap) =>
      OutlinedButton.icon(onPressed:onTap,icon:Icon(icon),label:Text(label));
  Widget panel(List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    decoration: EmisDesign.panelDecoration(Theme.of(context).brightness == Brightness.dark),
    padding: const EdgeInsets.all(12),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
  );
  Widget heading(String title) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Text(title,style: const TextStyle(fontFamily: 'Cairo', fontWeight:FontWeight.w800,fontSize:16)));
  @override
  void didUpdateWidget(covariant NotebookNativePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data['scope'] != data['scope']) { limit = 40; query = ''; }
  }

  Widget progressPanel() {
    final max = (data['total'] is num ? data['total'] as num : 1).toDouble();
    final done = (data['progress'] is num ? data['progress'] as num : 0).toDouble();
    return panel([
      heading(busy ? 'العملية جارية' : batch ? 'دفعة قابلة للاستئناف' : 'آخر نتيجة'),
      if (text(data['current']).isNotEmpty)
        Text(text(data['current']),style:const TextStyle(fontFamily: 'Cairo', fontSize:18,fontWeight:FontWeight.w800)),
      const SizedBox(height:8),
      LinearProgressIndicator(value: max > 0 ? (done/max).clamp(0.0,1.0).toDouble() : null),
      const SizedBox(height:6),
      Text(done.toInt().toString()+' / '+max.toInt().toString(),textAlign:TextAlign.center),
      Text(text(data['metrics'])),
      Text(text(data['log'])),
      if (busy) FilledButton.icon(onPressed:widget.sending?null:()=>send('stop'),
        icon:const Icon(Icons.pause_rounded),label:const Text('إيقاف مؤقت')),
      if (!busy && batch) Wrap(spacing:8,runSpacing:6,children:[
        action('استئناف',Icons.play_arrow_rounded,widget.sending||!widget.schoolConfirmed?null:()=>send('start')),
        action('إنهاء الدفعة',Icons.stop_circle_outlined,widget.sending?null:()=>send('resetBatch')),
      ]),
    ]);
  }

  Widget stagePicker() => panel([
    heading('اختيار الصف الدراسي'),
    Row(children:[
      Expanded(child: DropdownButtonFormField<String>(
        key:ValueKey(widget.selectedStage),
        initialValue:widget.stages.any((s)=>s.key==widget.selectedStage)?widget.selectedStage:null,
        isExpanded:true,
        decoration:const InputDecoration(labelText:'الصف',border:OutlineInputBorder()),
        hint:Text(widget.catalogFailed?'تعذر تحميل الصفوف':'اختر الصف المنتهي'),
        items:widget.stages.map((s)=>DropdownMenuItem(value:s.key,child:Text(s.value,overflow:TextOverflow.ellipsis))).toList(),
        onChanged:locked?null:widget.onStage,
      )),
      IconButton(tooltip:'تحديث الصفوف',onPressed:locked?null:widget.onRefreshStages,icon:const Icon(Icons.refresh)),
    ]),
    CheckboxListTile(contentPadding:EdgeInsets.zero,dense:true,
      title:const Text('إظهار جميع الصفوف المتاحة للمدرسة'),
      value:widget.showAll,onChanged:locked?null:(v)=>widget.onShowAll(v??false)),
    FilledButton.icon(
      onPressed:widget.selectedStage==null||busy||widget.loading||widget.sending?null:widget.onLoad,
      icon:const Icon(Icons.download_rounded),
      label:Text(widget.loadMessage.isEmpty?'جلب / تحديث طلاب الصف':widget.loadMessage)),
  ]);

  Widget optionsPanel() {
    final fields=maps(data['fields']).where((f)=>f['key']!='year'&&f['key']!='section').toList();
    return panel([
      heading('القيم المثبتة والإعدادات المسبقة'),
      const Text('سنة التولد والشعبة من بيانات كل طالب في EMIS، والشعبة ض للمنتسبين؛ لا يمكن تثبيتهما للدفعة. بقية القيم تُقرأ من خيارات الموقع.'),
      action('تحميل خيارات النموذج',Icons.sync,ready&&!locked?()=>send('loadOptions'):null),
      for(final f in fields) ...[
        const SizedBox(height:8),
        Builder(builder:(context){
          final key=text(f['key']), label=text(f['label']);
          final options=<String>{if(f['options'] is List) ...((f['options'] as List).whereType<String>()),
            if(label.isNotEmpty)label}.where((x)=>x.isNotEmpty).toList();
          return DropdownButtonFormField<String>(
            key:ValueKey(key+'|'+label),
            initialValue:label.isEmpty?null:label,
            isExpanded:true,
            decoration:InputDecoration(labelText:text(f['title']),border:const OutlineInputBorder()),
            hint:Text(options.isEmpty?'حمّل الخيارات من الموقع':'اختر قيمة'),
            items:options.map((v)=>DropdownMenuItem(value:v,child:Text(v,overflow:TextOverflow.ellipsis))).toList(),
            onChanged:!ready||locked||options.isEmpty?null:(v)=>widget.onCommand({'action':'rule','key':key,'label':v??'','fixed':f['fixed']==true}),
          );
        }),
        CheckboxListTile(contentPadding:EdgeInsets.zero,dense:true,
          value:f['fixed']==true,title:const Text('تثبيت هذه القيمة للدفعة'),
          onChanged:!ready||locked?null:(v)=>widget.onCommand({'action':'rule','key':text(f['key']),'label':text(f['label']),'fixed':v??false})),
      ],
      action('مسح الإعدادات المثبتة',Icons.restart_alt,ready&&!locked?()=>send('resetPrefs'):null),
    ]);
  }

  Widget studentPanel() {
    final rows=maps(data['rows']).where((r)=>
      (text(r['name'])+' '+text(r['section'])+' '+text(r['status'])).contains(query)).toList();
    return panel([
      heading('طلاب الصف — بالتسلسل الأبجدي'),
      const Text('يمكن إضافة الطالب المكتمل في أي موضع؛ يرتب الموقع القائمة. الطالب الناقص يؤجل ويمكن تسجيله بعد تحديث بياناته.'),
      Text('المحدد: '+text(data['selected']??0)),
      Wrap(spacing:6,runSpacing:6,children:[
        action('تحديد الكل',Icons.select_all,ready&&!locked?()=>send('all'):null),
        action('إلغاء التحديد',Icons.clear,ready&&!locked?()=>send('none'):null),
        action('الكل انتساب',Icons.checklist,ready&&!locked?()=>send('affAll'):null),
        action('إلغاء الانتساب',Icons.list_alt,ready&&!locked?()=>send('affNone'):null),
      ]),
      TextField(onChanged:(v)=>setState((){query=v.trim();limit=40;}),
        decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'بحث بالاسم أو الشعبة أو الحالة')),
      for(final r in rows.take(limit)) Card(
        child: Column(children:[
          CheckboxListTile(
            value:r['selected']==true,
            title:Text(text(r['name']),style:const TextStyle(fontFamily: 'Cairo', fontWeight:FontWeight.w700)),
            subtitle:Text('التولد: '+text(r['year'])+' | شعبة المصدر: '+text(r['section'])+' | المطلوبة: '+text(r['target'])+'\n'+text(r['status'])),
            onChanged:!ready||locked||r['resolved']==true?null:(v)=>widget.onCommand({'action':'row','id':r['id'],'field':'selected','value':v??false}),
          ),
          CheckboxListTile(dense:true,title:const Text('انتساب'),value:r['aff']==true,
            onChanged:!ready||locked||r['resolved']==true?null:(v)=>widget.onCommand({'action':'row','id':r['id'],'field':'aff','value':v??false})),
        ]),
      ),
      if(rows.length>limit) TextButton(onPressed:()=>setState(()=>limit+=40),child:const Text('عرض المزيد')),
      const SizedBox(height:8),
      FilledButton.icon(onPressed:ready&&!locked&&widget.schoolConfirmed&&(data['selected'] is num&&(data['selected'] as num)>0)?()=>send('start'):null,
        icon:const Icon(Icons.play_arrow),label:const Text('بدء إدخال الطلاب المحددين')),
    ]);
  }
  Widget auditPanel() => panel([
    heading('المزامنة ومدقق التسلسل الأبجدي'),
    const Text('يرتب الموقع الأسماء تلقائياً. المقارنة المحلية للأسماء المركبة للتدقيق فقط، ولا تمنع إضافة طالب مكتمل. يمكن إعادة الفحص أثناء توقف الدفعة.'),
    action('فحص البيانات والتسلسل من جديد',Icons.fact_check_outlined,ready&&!busy&&!widget.loading&&!widget.sending?()=>send('scan'):null),
    action('تدقيق التسلسل والمواضع المقترحة',Icons.sort_by_alpha,checked&&!busy&&!widget.loading&&!widget.sending?widget.onPlan:null),
    Text(text(data['stats'])),
    Text(text(data['sections'])),
    Text(text(data['log'])),
  ]);

  @override
  Widget build(BuildContext context) {
    return Directionality(textDirection:TextDirection.rtl,child:ListView(
      padding:const EdgeInsets.all(12),children:[
        panel([
          Row(children:[
            const Icon(Icons.verified_user_outlined),
            const SizedBox(width:8),
            Expanded(child:Text(widget.school,style:const TextStyle(fontFamily: 'Cairo', fontWeight:FontWeight.w800,fontSize:16))),
          ]),
          const Text('جلسة الدفتر متصلة — واجهة التطبيق'),
          Text(widget.schoolConfirmed?'تم تأكيد الحساب بواسطة المستخدم.':'اسم المدرسة من EMIS. قبل الحفظ افتح الموقع الرسمي وتحقق من الحساب، ثم اضغط رمز تأكيد المدرسة في شريط العنوان.'),
          Wrap(spacing:8,runSpacing:6,children:[
            action(widget.schoolConfirmed?'الموقع الرسمي':'التحقق من المدرسة في الموقع',Icons.visibility_outlined,busy||widget.sending||widget.loading?null:widget.onOfficial),
            action('الكادر — الموقع الرسمي',Icons.people_outline,locked?null:widget.onStaff),
          ]),
        ]),
        if(widget.loading)const LinearProgressIndicator(),
        if(ready&&(busy||batch||text(data['log']).isNotEmpty))progressPanel(),
        if(!busy) ...[
          stagePicker(),
          if(ready) ...[
            Wrap(spacing:6,runSpacing:4,children:[
              for(final item in const {'students':'إدخال الطلاب','options':'القيم المثبتة','audit':'المطابقة والتسلسل','reports':'التقارير'}.entries)
                ChoiceChip(label:Text(item.value),selected:tab==item.key,onSelected:(_)=>setState(()=>tab=item.key)),
            ]),
            if(tab=='students') ...[if(!batch)optionsPanel(),studentPanel()],
            if(tab=='options')optionsPanel(),
            if(tab=='audit')auditPanel(),
            if(tab=='reports')panel([
              heading('التقارير والإحصائيات'),
              Text(text(data['stats'])),Text(text(data['sections'])),
              action('حفظ Excel',Icons.table_chart_outlined,checked&&!widget.loading&&!widget.sending?()=>widget.onExport(false):null),
              action('حفظ PDF',Icons.picture_as_pdf_outlined,checked&&!widget.loading&&!widget.sending?()=>widget.onExport(true):null),
            ]),
          ]else const Padding(padding:EdgeInsets.all(12),child:Text('اختر الصف ثم اجلب الطلاب لعرض الأدوات.')),
        ],
      ],
    ));
  }
}

/// Read-only audit preview. Position numbers refer to displayed row positions,
/// never database record identifiers. There is deliberately no Apply button.
class NotebookOrderPreview extends StatefulWidget {
  const NotebookOrderPreview({super.key,required this.data});
  final Map<String,dynamic> data;
  @override
  State<NotebookOrderPreview> createState()=>_NotebookOrderPreviewState();
}
class _NotebookOrderPreviewState extends State<NotebookOrderPreview> {
  int group=0,limit=50;
  bool proposed=true;
  List<Map<String,dynamic>> maps(dynamic v)=>v is List?v.whereType<Map>().map((m)=>Map<String,dynamic>.from(m)).toList():[];
  String str(dynamic v)=>v?.toString()??'';
  @override
  Widget build(BuildContext context){
    final groups=maps(widget.data['groups']);
    final g=groups.isEmpty?<String,dynamic>{}:groups[group.clamp(0,groups.length-1).toInt()];
    final showProposed=proposed&&g['complete']!=false;
    final rows=maps(g[showProposed?'proposed':'current']);
    return AlertDialog(
      title:const Text('تدقيق التسلسل والمطابقة'),
      content:SizedBox(width:600,child:SingleChildScrollView(child:Column(
        crossAxisAlignment:CrossAxisAlignment.stretch,mainAxisSize:MainAxisSize.min,children:[
          const Text('المقارنة بحسب حقول الاسم الأصلية. المواضع المعروضة ليست معرّفات قاعدة البيانات؛ لا يتم تبديل هويات الطلاب.'),
          Text('وقت الفحص: '+str(widget.data['auditedAt'])),
          Text('سجلات ناقصة لم تُدرج في المقترح: '+str(widget.data['incomplete'])),
          if(groups.isEmpty) const Text('لا توجد مجموعات مكتملة للفحص.'),
          if(groups.isNotEmpty) ...[
            DropdownButtonFormField<int>(initialValue:group,isExpanded:true,
              items:[for(var i=0;i<groups.length;i++) DropdownMenuItem(value:i,child:Text(str(groups[i]['scope']),overflow:TextOverflow.ellipsis))],
              onChanged:(v)=>setState((){group=v??0;limit=50;proposed=false;})),
            Builder(builder:(context){
              final gate=g['examGate'];
              if(gate is! Map)return const Text('تعذر التحقق من الأرقام الامتحانية.');
              return Text('الأرقام الامتحانية: صفر '+str(gate['zero'])+' | مخصصة '+str(gate['assigned'])+' | غير مؤكدة '+str(gate['unknown'])+'\n'+(gate['allZero']==true?'جميع الأرقام في هذه المجموعة صفر.':'توجد أرقام مخصصة أو غير مؤكدة؛ للعلم فقط. لا تُعدل الأرقام أو الهويات بواسطة المدقق.'));
            }),
            Text('أخطاء ترتيب متجاورة: '+maps(g['inversions']).length.toString()+
              ' | طلاب غير موجودين: '+str(g['missing'])+' | مواضع متأثرة: '+(g['complete']==false?'غير محسومة':str(g['moved']))),
            if(g['complete']==false)const Text('لم يثبت تطابق حقول أسماء جميع السجلات. لن تُعرض مواضع مقترحة بالتخمين؛ راجع السجلات المشار إليها.'),
            for(final x in maps(g['inversions']).take(20))
              Text(str(x['before'])+' ← '+str(x['first'])+' / '+str(x['second'])),
            for(final x in maps(g['review']).take(20))
              Text('مراجعة: '+str(x['name'])+' — '+str(x['reason'])),
            Wrap(spacing:8,children:[
              ChoiceChip(label:const Text('الحالي'),selected:!showProposed,onSelected:(_)=>setState(()=>proposed=false)),
              ChoiceChip(label:const Text('المقترح'),selected:showProposed,onSelected:g['complete']==false?null:(_)=>setState(()=>proposed=true)),
            ]),
            for(final r in rows.take(limit)) ListTile(
              dense:true,contentPadding:EdgeInsets.zero,
              leading:Text(str(showProposed?r['to']:r['from'])),
              title:Text(str(r['name'])),
              subtitle:Text('الشعبة: '+str(r['section'])+' | الامتحاني: '+(r['from']==null?'غير مسجل':str(r['exam']).isEmpty?'غير مؤكد':str(r['exam']))+
                (showProposed?(r['from']==null?' | طالب مفقود — موضع مقترح':' | الموضع الحالي: '+str(r['from'])):'')),
            ),
            if(rows.length>limit)TextButton(onPressed:()=>setState(()=>limit+=50),child:const Text('عرض المزيد')),
          ],
          const Text('الموقع يرتب السجلات تلقائياً. المقترح للمقارنة فقط؛ لا يلزم إزاحة أي سجل. يمكن حفظ لقطة من القائمة، أو فتح الموقع لتصحيح بيانات الطالب نفسه ثم إعادة الفحص.'),
        ],
      ))),
      actions:[TextButton(onPressed:()=>Navigator.pop(context,'close'),child:const Text('إغلاق')),
        OutlinedButton.icon(onPressed:groups.isEmpty?null:()=>Navigator.pop(context,'export'),icon:const Icon(Icons.save_alt),label:const Text('حفظ لقطة وخطة Excel')),
        FilledButton.icon(onPressed:()=>Navigator.pop(context,'official'),icon:const Icon(Icons.open_in_browser),label:const Text('فتح الموقع الرسمي'))],
    );
  }
}
