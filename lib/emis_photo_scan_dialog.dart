import 'package:flutter/material.dart';
import 'emis_page_design.dart';

/// Shared result dialog. An incomplete scan cannot start a new photo
/// session; retry or return without changing the saved session.
Future<String?> showEmisPhotoScanResult(BuildContext context, {
  required String title, required String scope, required int valid,
  required int missing, required List<String> unknownNames,
  required bool canResume,
}) => showDialog<String>(
  context:context, barrierDismissible:false,
  builder:(dialog)=>Directionality(
    textDirection:TextDirection.rtl,
    child:AlertDialog(
      title:Row(children:[
        const Icon(Icons.fact_check_rounded,color:EmisDesign.purple),
        const SizedBox(width:10),Expanded(child:Text(title,
          style:Theme.of(dialog).textTheme.titleLarge)),
      ]),
      content:SingleChildScrollView(child:Column(
        mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,
        children:[
          EmisSection(title:scope,icon:Icons.groups_rounded,children:[
            _count(dialog,'إجمالي السجلات',valid+missing+unknownNames.length,EmisDesign.purple),
            const Divider(),
            _count(dialog,'لديهم صورة صالحة',valid,const Color(0xFF10B981)),
            const Divider(),
            _count(dialog,'ليس لديهم صورة صالحة',missing,const Color(0xFFF59E0B)),
            const Divider(),
            _count(dialog,'تعذر التحقق',unknownNames.length,const Color(0xFFEF4444)),
          ]),
          if(unknownNames.isNotEmpty)...[
            Text('الفحص غير مكتمل. لم تُصنّف السجلات المتعذرة على أنها بلا صور. أعد الفحص قبل بدء التصوير.',
              style:Theme.of(dialog).textTheme.bodyMedium),
            ExpansionTile(title:const Text('السجلات التي تعذر التحقق منها'),
              children:[for(final name in unknownNames) ListTile(dense:true,title:Text(name))]),
          ] else ...[
            FilledButton.icon(
              onPressed:missing==0?null:()=>Navigator.pop(dialog,'missing_only'),
              icon:const Icon(Icons.person_add_alt_1_rounded),
              label:Text('تصوير من ليس لديهم صور ($missing)')),
            const SizedBox(height:8),
            OutlinedButton.icon(
              onPressed:valid+missing==0?null:()=>Navigator.pop(dialog,'all'),
              icon:const Icon(Icons.camera_enhance_rounded),
              label:Text('إعادة تصوير الجميع (${valid+missing})')),
            if(canResume) TextButton.icon(onPressed:()=>Navigator.pop(dialog,'resume'),
              icon:const Icon(Icons.play_arrow_rounded),label:const Text('استكمال الجلسة السابقة بعد التحقق')),
          ],
          const SizedBox(height:8),
          OutlinedButton.icon(onPressed:()=>Navigator.pop(dialog,'retry'),
            icon:const Icon(Icons.refresh_rounded),label:const Text('إعادة الفحص من الخادم')),
          TextButton(onPressed:()=>Navigator.pop(dialog,'cancel'),child:const Text('إغلاق والعودة')),
        ],
      )),
    ),
  ),
);

Widget _count(BuildContext context,String label,int number,Color color) => Row(children:[
  Expanded(child:Text(label,style:Theme.of(context).textTheme.bodyMedium)),
  const SizedBox(width:8),
  Container(padding:const EdgeInsets.symmetric(horizontal:12,vertical:5),
    decoration:BoxDecoration(color:color.withOpacity(.15),borderRadius:BorderRadius.circular(12),
      border:Border.all(color:color.withOpacity(.5))),
    child:Text('$number',style:Theme.of(context).textTheme.titleMedium)),
]);
