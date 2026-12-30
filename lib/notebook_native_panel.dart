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
    required this.onExport, required this.onOfficial,
    required this.onStaff, this.settingsOpen=false, this.onCloseSettings});
  final String school, loadMessage;
  final Map<String, dynamic> data;
  final List<MapEntry<String,String>> stages;
  final String? selectedStage;
  final bool showAll, loading, sending, catalogFailed, schoolConfirmed;
  final ValueChanged<String?> onStage;
  final ValueChanged<bool> onShowAll;
  final VoidCallback onRefreshStages, onLoad, onOfficial, onStaff;
  final bool settingsOpen;
  final VoidCallback? onCloseSettings;
  final void Function(Map<String,dynamic>) onCommand;
  final ValueChanged<bool> onExport;

  @override
  State<NotebookNativePanel> createState() => _NotebookNativePanelState();
}

class _NotebookNativePanelState extends State<NotebookNativePanel> {
  String query = '', filter = 'all';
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
    if (oldWidget.data['scope'] != data['scope'] || oldWidget.selectedStage != widget.selectedStage) { limit = 40; query = ''; filter = 'all'; }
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
      label:Text(widget.loadMessage.isEmpty?'جلب الطلاب وفحص المطابقة':widget.loadMessage)),
  ]);

  Widget optionsPanel() {
    final fields=maps(data['fields']).where((f)=>f['key']!='year'&&f['key']!='section').toList();
    Map<String,dynamic>? field(String key) {
      for(final f in fields){if(f['key']==key)return f;}
      return null;
    }
    Widget item(Map<String,dynamic> f) {
      final key=text(f['key']), label=text(f['label']);
      final scopeField=key=='sex'||key=='branch';
      final enabled=ready&&!busy&&!widget.loading&&!widget.sending&&(!scopeField||!batch)&&(scopeField||data['settingsReady']==true);
      final options=<String>{if(f['options'] is List) ...((f['options'] as List).whereType<String>()),if(label.isNotEmpty)label}.where((x)=>x.isNotEmpty).toList();
      return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        const SizedBox(height:10),
        DropdownButtonFormField<String>(
          key:ValueKey(text(data['scope'])+'|'+key+'|'+label),
          initialValue:label.isEmpty?null:label,isExpanded:true,
          decoration:InputDecoration(labelText:text(f['title']),border:const OutlineInputBorder()),
          hint:const Text('اختر قيمة'),
          items:[const DropdownMenuItem(value:'',child:Text('بدون اختيار')),for(final v in options)DropdownMenuItem(value:v,child:Text(v,overflow:TextOverflow.ellipsis))],
          onChanged:enabled&&options.isNotEmpty?(v)=>widget.onCommand({'action':'rule','key':key,'label':v??'','fixed':f['fixed']==true}):null,
        ),
        CheckboxListTile(contentPadding:EdgeInsets.zero,dense:true,
          value:f['fixed']==true,title:const Text('تثبيت هذه القيمة للصف'),
          onChanged:enabled&&label.isNotEmpty?(v)=>widget.onCommand({'action':'rule','key':key,'label':label,'fixed':v??false}):null),
      ]);
    }
    return panel([
      heading('إعدادات الصف الدراسي'),
      Text(text(data['stageLabel'])),
      const Text('هذه الإعدادات محفوظة لهذا الصف وحده. سنة التولد والشعبة من EMIS، والمنتسب في ض.'),
      if(batch)const Text('الجنس والفرع محميان أثناء الدفعة. يمكنك تصحيح بقية القيم بعد تحميل معلومات الطلبة.'),
      if(field('sex')!=null)item(field('sex')!),
      if(field('branch')!=null)item(field('branch')!),
      FilledButton.icon(onPressed:ready&&!busy&&!widget.loading&&!widget.sending&&text(field('sex')?['label']).isNotEmpty&&text(field('branch')?['label']).isNotEmpty?()=>send('loadOptions'):null,
        icon:const Icon(Icons.download_rounded),label:const Text('معلومات الطلبة')),
      if(text(data['settingsMessage']).isNotEmpty)Text(text(data['settingsMessage'])),
      if(busy)const LinearProgressIndicator(),
      if(data['settingsReady']==true)
        for(final f in fields.where((f)=>f['key']!='sex'&&f['key']!='branch'))item(f),
      action('مسح إعدادات الصف',Icons.restart_alt,ready&&!locked?()=>send('resetPrefs'):null),
      FilledButton(onPressed:busy||widget.sending?null:widget.onCloseSettings,child:const Text('تم — العودة إلى الطلاب')),
    ]);
  }

  Widget studentPanel() {
    final rows=maps(data['rows']).where((r)=>
      (text(r['name'])+' '+text(r['section'])+' '+text(r['status'])).contains(query)&&
      (filter=='all'||(filter=='ready'&&r['kind']=='new')||(filter=='matched'&&r['resolved']==true)||(filter=='review'&&r['resolved']!=true&&r['kind']!='new'&&r['kind']!='unchecked'))).toList();
    return panel([
      heading('طلاب الصف — بالتسلسل الأبجدي'),
      const Text('يمكن إضافة الطالب المكتمل في أي موضع؛ يرتب الموقع القائمة. الطالب الناقص يؤجل ويمكن تسجيله بعد تحديث بياناته.'),
      Text('المحدد: '+text(data['selected']??0)),
      Wrap(spacing:6,children:[for(final f in const {'all':'الكل','ready':'جاهزون','matched':'مسجلون','review':'للمراجعة'}.entries) ChoiceChip(label:Text(f.value),selected:filter==f.key,onSelected:(_)=>setState((){filter=f.key;limit=40;}))]),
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
      FilledButton.icon(onPressed:ready&&checked&&!locked&&widget.schoolConfirmed&&(data['selected'] is num&&(data['selected'] as num)>0)?()=>send('start'):null,
        icon:const Icon(Icons.play_arrow),label:const Text('بدء إدخال الطلاب المحددين')),
    ]);
  }
  Widget resultsPanel() {
    final rows=maps(data['rows']);
    final matched=rows.where((r)=>r['resolved']==true).length;
    final available=rows.where((r)=>r['kind']=='new').length;
    final review=rows.where((r)=>r['resolved']!=true&&r['kind']!='new'&&r['kind']!='unchecked').length;
    Widget metric(String label,int value)=>Expanded(child:Column(children:[
      Text(value.toString(),style:const TextStyle(fontFamily:'Cairo',fontSize:20,fontWeight:FontWeight.w800)),Text(label,textAlign:TextAlign.center),
    ]));
    return panel([
      heading('نتائج المطابقة والإدخال'),
      Row(children:[metric('الإجمالي',rows.length),metric('مسجل ومطابق',matched)]),
      const SizedBox(height:10),
      Row(children:[metric('جاهز للإدخال',available),metric('للمراجعة',review)]),
      if(!checked)const Text('المطابقة غير مكتملة؛ أعد جلب الطلاب أو الفحص قبل الإدخال.'),
      if(text(data['log']).isNotEmpty&&!batch)Text(text(data['log'])),
      if(checked)ExpansionTile(title:const Text('إحصائيات الشعب والتقرير'),children:[
        Text(text(data['sections'])),
        Wrap(spacing:8,children:[
          action('Excel',Icons.table_chart_outlined,!locked?()=>widget.onExport(false):null),
          action('PDF',Icons.picture_as_pdf_outlined,!locked?()=>widget.onExport(true):null),
        ]),
      ]),
      if(!checked||batch)action('إعادة المطابقة',Icons.refresh,ready&&!busy&&!widget.loading&&!widget.sending?()=>send('scan'):null),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(textDirection:TextDirection.rtl,child:ListView(
      padding:const EdgeInsets.all(12),children:[
        if(widget.settingsOpen&&ready)optionsPanel()
        else ...[
          if(ready&&(busy||batch))progressPanel()
          else panel([
            Row(children:[
              const Icon(Icons.verified_user_outlined),
              const SizedBox(width:8),
              Expanded(child:Text(widget.school,style:const TextStyle(fontFamily:'Cairo',fontWeight:FontWeight.w800,fontSize:16))),
            ]),
            Text(widget.schoolConfirmed?'الجلسة متصلة — تم تأكيد المدرسة':'الجلسة متصلة — تحقق من المدرسة قبل الحفظ.'),
            if(!widget.schoolConfirmed)action('التحقق من المدرسة',Icons.visibility_outlined,widget.loading||widget.sending?null:widget.onOfficial),
          ]),
          if(!busy) ...[
            if(widget.loading)const LinearProgressIndicator(),
            stagePicker(),
            if(ready) ...[
              resultsPanel(),
              if(!batch)studentPanel(),
              if(batch)ExpansionTile(title:const Text('طلاب الدفعة وحالاتهم'),children:[studentPanel()]),
            ]else const Padding(padding:EdgeInsets.all(12),child:Text('اختر الصف ثم اجلب الطلاب لبدء المطابقة.')),
          ],
        ],
      ],
    ));
  }
}
