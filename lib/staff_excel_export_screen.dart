import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:excel_community/excel_community.dart' as xls;
import 'package:flutter/material.dart';
import 'emis_http.dart' as http;
import 'package:image/image.dart' as img;

import 'app_core.dart';
import 'emis_dropdown_importer.dart';
import 'emis_file_storage.dart';
import 'emis_options.dart';
import 'emis_page_design.dart';
import 'emis_roster_requests.dart';
import 'staff_export_fields.dart';
import 'excel_a4_layout.dart';
import 'student_export_fields.dart';

/// Teacher and employee exports use the same documented roster/detail
/// requests as their management screens. Guest data never contacts EMIS.
class StaffExcelExportScreen extends StatefulWidget {
  const StaffExcelExportScreen({
    super.key, required this.isTeacher, this.token = '', this.schoolId = '',
    this.schoolName = '', this.guestRecords,
  });
  final bool isTeacher;
  final String token, schoolId, schoolName;
  final List<Map<String, String>>? guestRecords;

  @override
  State<StaffExcelExportScreen> createState() => _StaffExcelExportScreenState();
}

class _StaffExcelExportScreenState extends State<StaffExcelExportScreen> {
  final _client = http.sessionClient();
  final Set<String> _selected = {};
  bool _mergeName = false, _busy = false;
  String _status = '';
  double? _progress;
  xls.PageOrientation _orientation = xls.PageOrientation.landscape;

  bool get _guest => widget.guestRecords != null;
  String get _kind => widget.isTeacher ? 'المعلمين' : 'الموظفين';
  String get _nameLabel => _mergeName ? 'الاسم الرباعي واللقب' :
      widget.isTeacher ? 'اسم المعلم' : 'اسم الموظف';
  List<StudentExportField> get _available => staffExportFields(
    mergeName: _mergeName, guest: _guest, isTeacher: widget.isTeacher,
  );
  List<StudentExportField> get _fields =>
      _available.where((f) => _selected.contains(f.key)).toList();
  Map<String, String> get _headers => {
    'Authorization': widget.token.trim().toLowerCase().startsWith('bearer ')
        ? widget.token.trim() : 'Bearer ${widget.token.trim()}',
    'Accept': 'application/json',
    'Cache-Control': 'no-cache, no-store',
    'Pragma': 'no-cache',
  };

  @override
  void initState() {
    super.initState();
    if (_guest) _selected.addAll(['id', if (widget.isTeacher) 'specialization'
      else ...['positionType','department','address.mobilePhoneNumber']]);
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  void _report(String status, [double? progress]) {
    if (mounted) setState(() { _status = status; _progress = progress; });
  }

  void _toast(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<http.Response> _get(Uri uri) async {
    for (var i = 0; i < 3; i++) {
      if (!mounted) throw StateError('تم إلغاء العملية');
      try {
        final response = await _client.get(uri, headers: _headers)
            .timeout(const Duration(seconds: 20));
        if (response.statusCode != 200) throw StateError('HTTP ${response.statusCode}');
        return response;
      } catch (_) {
        if (i == 2) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 350 * (i + 1)));
      }
    }
    throw StateError('تعذر الاتصال بالخادم');
  }

  Future<List<Map<String, dynamic>>> _loadRoster() async {
    if (_guest) return widget.guestRecords!.map((r) => Map<String,dynamic>.from(r)).toList();
    final found = <String, Map<String, dynamic>>{};
    for (var page = 1; page <= 100; page++) {
      final uri = Uri.https('emis.moedu.gov.iq', '/api/employee/getemployeesbyentities', {
        'page': '$page', 'rowsPerPage': '500', 'sortBy': 'id', 'sortOrder': 'desc',
        'entityId': widget.schoolId, 'isTeacher': widget.isTeacher.toString(),
      });
      final rows = EmisRosterRequests.decodeRoster(await _get(uri));
      if (rows.isEmpty) return found.values.toList();
      final before = found.length;
      for (final row in rows) {
        final id = StudentExportValues.scalar(row['id']);
        if ((int.tryParse(id) ?? 0) <= 0) throw StateError('معرف سجل غير صالح');
        found[id] = row;
      }
      if (before == found.length) throw StateError('تعذر استكمال صفحات القائمة');
      _report('استيراد قائمة $_kind: ${found.length}');
    }
    throw StateError('لم يكتمل استيراد القائمة');
  }

  Future<Map<String,dynamic>> _detail(Map<String,dynamic> row) async {
    if (_guest) return normalizeStaffForExport(row, guest: true);
    final id = row['id'].toString();
    final response = await _get(Uri.https('emis.moedu.gov.iq','/api/employee/getemployee/$id'));
    final raw = EmisOptions.unwrap(jsonDecode(utf8.decode(response.bodyBytes)));
    if (raw is! Map || (raw['id'] ?? raw['Id'])?.toString() != id) {
      throw StateError('استجابة تفاصيل غير مطابقة');
    }
    final role = raw['isTeacher'] ?? raw['IsTeacher'];
    if (role is bool && role != widget.isTeacher) throw StateError('نوع السجل تغير؛ أعد التصدير');
    // No summary/default field substitution for the selected detail fields.
    return normalizeStaffForExport({
      'employeeFullName': row['employeeFullName'], ...Map<String,dynamic>.from(raw),
    });
  }

  Future<List<Map<String,dynamic>>> _loadDetails(List<Map<String,dynamic>> rows) async {
    final results = List<Map<String,dynamic>?>.filled(rows.length, null);
    var next = 0, done = 0;
    Future<void> worker() async {
      while (mounted) {
        final i = next++;
        if (i >= rows.length) return;
        results[i] = await _detail(rows[i]);
        _report('تحميل التفاصيل: ${++done} / ${rows.length}', .1 + .55 * done / rows.length);
      }
    }
    await Future.wait(List.generate(math.min(3,rows.length), (_) => worker()));
    if (!mounted || results.any((r) => r == null)) throw StateError('لم يكتمل تحميل التفاصيل');
    return results.cast<Map<String,dynamic>>();
  }

  Future<StudentExportValues> _catalogs(List<StudentExportField> fields) async {
    if (_guest) return const StudentExportValues(catalogs:{}, geography:[], roomsByStage:{});
    await AppCore.ensureLoaded();
    await AppCore.loadTeacherDropdownOptions(widget.schoolId);
    if (fields.any((f) => f.key.startsWith('geo.'))) {
      try {
        await EmisDropdownImporter.refreshCountryStructure(token:widget.token,schoolId:widget.schoolId);
      } catch (_) { /* Last loaded geographic catalog is retained. */ }
    }
    final geography = EmisOptions.parseGeographicTree(AppCore.getDropdownOptions('countryStructure'));
    if (fields.any((f) => f.key.startsWith('geo.')) && geography.isEmpty) {
      throw StateError('تعذر تحميل قائمة المواقع الجغرافية');
    }
    return StudentExportValues(catalogs:AppCore.getTeacherDropdownOptionsSnapshot(),
      geography:geography, roomsByStage:{});
  }

  Future<Uint8List?> _photo(Map<String,dynamic> row) async {
    final value = StudentExportValues.scalar(row['imageUrl']);
    if (value.isEmpty) return null;
    try {
      Uint8List bytes;
      if (_guest) {
        bytes = await File(value).readAsBytes();
      } else {
        final uri = Uri.parse('https://emis.moedu.gov.iq/').resolve(value);
        // Never send the session token to a different host.
        if (uri.scheme != 'https' || uri.host != 'emis.moedu.gov.iq' ||
            uri.userInfo.isNotEmpty || uri.port != 443) return null;
        bytes = (await _get(uri)).bodyBytes;
      }
      final image = img.decodeImage(bytes);
      if (image == null) return null;
      final resized = img.copyResize(image, width: 256);
      return Uint8List.fromList(img.encodeJpg(resized,quality:82));
    } catch (_) { return null; }
  }

  Future<void> _export() async {
    if (_busy) return;
    final fields = _fields;
    final merge = _mergeName;
    setState(() { _busy = true; _status = 'استيراد قائمة $_kind...'; _progress = null; });
    try {
      final rows = await _loadRoster();
      if (rows.isEmpty) { _toast('لا توجد سجلات للتصدير.'); return; }
      final values = await _catalogs(fields);
      final details = await _loadDetails(rows);
      String name(Map<String,dynamic> r) {
        final value = staffExportName(r,mergeName:merge);
        return value.isEmpty ? 'بدون اسم' : value;
      }
      details.sort((a,b) => EmisOptions.norm(name(a)).compareTo(EmisOptions.norm(name(b))));
      final columns = ['ت', _nameLabel, ...fields.map((f) => f.label)];
      final book = xls.Excel.createExcel();
      final landscape = _orientation == xls.PageOrientation.landscape;
      final weights = [for(var i=0;i<columns.length;i++) ExcelA4Layout.weightFor(columns[i],i)];
      final panels = ExcelA4Layout.panels(weights,landscape);
      final titleStyle = xls.CellStyle(bold:true,fontFamily:'Arial',fontSize:18,
        fontColorHex:xls.ExcelColor.fromHexString('FFFFFFFF'),
        backgroundColorHex:xls.ExcelColor.fromHexString('FF312E81'),
        horizontalAlign:xls.HorizontalAlign.Center,verticalAlign:xls.VerticalAlign.Center);
      final headerStyle = xls.CellStyle(bold:true,fontFamily:'Arial',fontSize:12,
        fontColorHex:xls.ExcelColor.fromHexString('FFFFFFFF'),
        backgroundColorHex:xls.ExcelColor.fromHexString('FF4F46E5'),
        horizontalAlign:xls.HorizontalAlign.Center,verticalAlign:xls.VerticalAlign.Center,
        textWrapping:xls.TextWrapping.WrapText);
      final normal = xls.CellStyle(bold:true,fontFamily:'Arial',fontSize:12,horizontalAlign:xls.HorizontalAlign.Center,
        verticalAlign:xls.VerticalAlign.Center,textWrapping:xls.TextWrapping.WrapText);
      final alt = xls.CellStyle(bold:true,fontFamily:'Arial',fontSize:12,horizontalAlign:xls.HorizontalAlign.Center,
        verticalAlign:xls.VerticalAlign.Center,textWrapping:xls.TextWrapping.WrapText,
        backgroundColorHex:xls.ExcelColor.fromHexString('FFF1F5F9'));
      var missingPhotos=0;
      for(var p=0;p<panels.length;p++) {
        final selected=panels[p];
        final labels=[for(final c in selected) columns[c]];
        final widths=ExcelA4Layout.fit([for(final c in selected) weights[c]],landscape);
        final sheetName=panels.length==1?_kind:'$_kind ${p+1}';
        if(p==0) book.rename('Sheet1',sheetName);
        final sheet=book[sheetName];
        ExcelA4Layout.apply(sheet,widths,landscape);
        void put(int r,int c,String value,xls.CellStyle style) {
          final cell=sheet.cell(xls.CellIndex.indexByColumnRow(columnIndex:c,rowIndex:r));
          cell.value=xls.TextCellValue(value);cell.cellStyle=style;
        }
        for(var r=0;r<2;r++) {
          sheet.merge(xls.CellIndex.indexByColumnRow(columnIndex:0,rowIndex:r),
            xls.CellIndex.indexByColumnRow(columnIndex:labels.length-1,rowIndex:r));
        }
        put(0,0,'كشف $_kind${_guest ? ' - بيانات تجريبية' : ''}',titleStyle);
        put(1,0,'${widget.schoolName} | العدد: ${details.length} | الجزء ${p+1} من ${panels.length} | ${DateTime.now().toIso8601String().split('T').first}',normal);
        sheet.setRowHeight(0,38);
        sheet.setRowHeight(1,36);
        for(var c=0;c<labels.length;c++) {put(2,c,labels[c],headerStyle);}
        sheet.setRowHeight(2,ExcelA4Layout.rowHeight(labels,widths,minimum:42));
        sheet.frozenRows=3;
        final photoIndex=fields.indexWhere((f)=>f.key=='imageUrl');
        for(var i=0;i<details.length;i++) {
          if(!mounted) return;
          final row=details[i], r=i+3;
          final style=i.isEven?normal:alt;
          final rowValues=<String>[];
          for(var c=0;c<selected.length;c++) {
            final original=selected[c];
            var value='';
            if(original==0) {value='${i+1}';}
            else if(original==1) {value=name(row);}
            else {
              final field=fields[original-2];
              if(field.key=='imageUrl') {
                final bytes=await _photo(row);
                if(bytes==null) {value='لا توجد صورة متاحة';missingPhotos++;}
                else {
                  final size=ExcelA4Layout.photoSize(widths[c]);
                  sheet.addImage(xls.ExcelImage(imageBytes:bytes,imageType:xls.ExcelImageType.jpeg,
                    anchor:xls.ImageAnchor.fromPixels(column:c,row:r,widthPixels:size,heightPixels:size,
                      colOffsetPixels:(ExcelA4Layout.columnPixels(widths[c])-size)~/2,rowOffsetPixels:3)));
                }
              } else {value=staffExportValue(field,row,values,guest:_guest);}
            }
            rowValues.add(value);put(r,c,value,style);
          }
          sheet.setRowHeight(r,ExcelA4Layout.rowHeight(rowValues,widths,minimum:photoIndex>=0&&selected.contains(photoIndex+2)?58:29));
          _report('إنشاء الجزء ${p+1} / ${panels.length}: ${i+1} / ${details.length}',.65+.33*(p+(i+1)/details.length)/panels.length);
        }
      }
      final bytes=book.encode();
      if(bytes==null||bytes.isEmpty) throw StateError('تعذر إنشاء ملف Excel');
      if (!mounted) return;
      final saved=await EmisFileStorage.saveBytes(dialogTitle:'اختر مكان حفظ كشف $_kind',
        fileName:'كشف_${_kind}_${DateTime.now().millisecondsSinceEpoch}.xlsx',bytes:EmisFileStorage.ensureRtlWorkbook(bytes));
      if(saved==null||saved.trim().isEmpty) {_toast('تم إلغاء الحفظ.');return;}
      _toast('تم حفظ كشف $_kind بنجاح${missingPhotos>0?'؛ $missingPhotos صورة غير متاحة':''}.');
    } catch (_) {
      _toast('تعذر استكمال التصدير. تحقق من الاتصال والبيانات وأعد المحاولة؛ لن يُحفظ كشف ناقص التفاصيل.');
    } finally {
      if(mounted)setState((){_busy=false;_status='';_progress=null;});
    }
  }

  Widget _group(String title,List<StudentExportField> fields) {
    final visible=fields.where((f)=>!_mergeName||!studentExportNameKeys.contains(f.key)).toList();
    final selected=visible.where((f)=>_selected.contains(f.key)).length;
    final theme=Theme.of(context);
    return Padding(padding:const EdgeInsets.only(top:8),child:DecoratedBox(
      decoration:EmisDesign.panelDecoration(theme.brightness==Brightness.dark),
      child:ExpansionTile(
        tilePadding:const EdgeInsets.symmetric(horizontal:12),
        childrenPadding:const EdgeInsets.symmetric(horizontal:12,vertical:6),
        title:Text(title,style:theme.textTheme.titleMedium),
        subtitle:Text('$selected / ${visible.length}'),
        children:[
          if(_mergeName&&title=='الاسم الكامل') const Text('أجزاء الاسم مدمجة في عمود الاسم الرباعي واللقب.'),
          CheckboxListTile(contentPadding:EdgeInsets.zero,title:const Text('تحديد جميع حقول المجموعة'),
            value:selected==visible.length,onChanged:_busy?null:(v)=>setState((){
              if(v==true){_selected.addAll(visible.map((f)=>f.key));}
              else{_selected.removeAll(visible.map((f)=>f.key));}
            })),
          for(final f in visible) CheckboxListTile(contentPadding:EdgeInsets.zero,
            title:Text(f.label,style:theme.textTheme.bodyMedium),
            value:_selected.contains(f.key),onChanged:_busy?null:(v)=>setState((){
              if(v==true){_selected.add(f.key);}else{_selected.remove(f.key);}
            })),
        ],
      ),
    ));
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection:TextDirection.rtl,
    child:EmisPageScaffold(
      appBar:EmisPageAppBar(icon:Icons.table_chart_rounded,title:Text('تصدير كشوفات $_kind إلى Excel')),
      body:ListView(padding:const EdgeInsets.all(14),children:[
        EmisSection(title:'البيانات المطلوب تضمينها',
          subtitle:_guest?'البيانات التجريبية المحلية فقط':'جميع السجلات في المدرسة حسب النوع المحدد',
          icon:Icons.checklist_rounded,children:[
            SwitchListTile(contentPadding:EdgeInsets.zero,value:_mergeName,
              title:const Text('دمج الاسم الرباعي واللقب'),
              subtitle:Text(_mergeName?'عمود واحد دون تكرار أجزاء الاسم':'يمكن اختيار أجزاء الاسم في أعمدة منفصلة'),
              onChanged:_busy?null:(v)=>setState((){
                final wasAll=_available.every((f)=>_selected.contains(f.key));
                _mergeName=v;
                if(wasAll)_selected.addAll(_available.map((f)=>f.key));
              })),
            FilledButton.icon(onPressed:_busy?null:()=>setState(()=>_selected.addAll(_available.map((f)=>f.key))),
              icon:const Icon(Icons.select_all),label:const Text('اختيار جميع الحقول')),
            OutlinedButton.icon(onPressed:_busy?null:()=>setState(_selected.clear),
              icon:const Icon(Icons.clear_all),label:const Text('إلغاء تحديد جميع الحقول')),
            Text('${_fields.length} من ${_available.length} حقل إضافي محدد',
              style:Theme.of(context).textTheme.titleSmall),
            const Text('التسلسل والاسم أساسيان. الحقول غير المسجلة تبقى فارغة.'),
            for(final e in staffExportGroups.entries) _group(e.key,e.value),
            if(_guest) _group('حقول السجل التجريبي',_available.where((f)=>f.key=='id'||f.key=='department').toList()),
          ]),
        EmisSection(title:'إعدادات ورقة A4',icon:Icons.print_outlined,children:[
          SegmentedButton<xls.PageOrientation>(segments:const[
            ButtonSegment(value:xls.PageOrientation.portrait,label:Text('عمودي')),
            ButtonSegment(value:xls.PageOrientation.landscape,label:Text('أفقي')),
          ],selected:{_orientation},onSelectionChanged:_busy?null:(v)=>setState(()=>_orientation=v.first)),
          const Text('اتجاه من اليمين إلى اليسار. عند اختيار حقول كثيرة يمتد الكشف على صفحات أفقية للطباعة.'),
        ]),
        if(_busy)...[LinearProgressIndicator(value:_progress),const SizedBox(height:8),Text(_status)],
        FilledButton.icon(onPressed:_busy?null:_export,icon:const Icon(Icons.table_view_rounded),
          label:Text(_busy?'جارٍ تجهيز الكشف...':'اختيار مكان حفظ ملف Excel')),
      ]),
    ),
  );
}
