import 'emis_page_design.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:excel_community/excel_community.dart' as xls;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'emis_http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;
import 'emis_file_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_core.dart';
import 'emis_options.dart';
import 'emis_dropdown_importer.dart';
import 'student_export_fields.dart';

class StudentExcelExportScreen extends StatefulWidget {
  final String token;
  final String schoolId;
  final List<dynamic> allStudents;

  const StudentExcelExportScreen({
    super.key,
    required this.token,
    required this.schoolId,
    required this.allStudents,
  });

  @override
  State<StudentExcelExportScreen> createState() => _StudentExcelExportScreenState();
}

enum _ExportScope { classroom, stage, school }

class _StudentExcelExportScreenState extends State<StudentExcelExportScreen> {
  static const _purple = Color(0xFF7C3AED);
  static const _teal = Color(0xFF0F9D91);
  late List<Map<String, dynamic>> _students;
  _ExportScope _scope = _ExportScope.classroom;
  String? _stage;
  String? _room;
  xls.PageOrientation _orientation = xls.PageOrientation.portrait;
  bool _id = false, _phone = false, _dob = false, _photos = false;
  bool _mother = false, _address = false, _welfare = false, _economic = false;
  bool _fourNames = false;
  final Set<String> _extra = {};
  StudentExportValues _values = const StudentExportValues(catalogs: {}, geography: [], roomsByStage: {});
  List<StudentExportField> get _extraFields =>
      selectedStudentExportFields(_extra, mergeName: _fourNames);
  Set<String> get _selectableExtraKeys => {
    for (final field in studentExportGroups.values.expand((f) => f))
      if (!_fourNames || !studentExportNameKeys.contains(field.key)) field.key,
  };
  int get _selectedCount => _columns().length - 2;
  int get _availableCount => 8 + _selectableExtraKeys.length;
  bool get _allFields => _id && _phone && _dob && _photos && _mother && _address && _welfare && _economic && _selectableExtraKeys.every(_extra.contains);
  void _selectAll(bool value) => setState(() {
    _id = _phone = _dob = _photos = _mother = _address = _welfare = _economic = value;
    _extra.clear();
    if (value) _extra.addAll(_selectableExtraKeys);
  });
  bool _loading = false, _exporting = false;
  double _progress = 0;
  String _status = '';

  Map<String, String> get _headers => {
    'Authorization': widget.token.toLowerCase().startsWith('bearer ') ? widget.token : 'Bearer ${widget.token}',
    'Accept': 'application/json, text/plain, */*',
    'Content-Type': 'application/json',
  };

  @override
  void initState() {
    super.initState();
    _students = widget.allStudents.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    _restoreImageCache();
    if (_students.isEmpty) _loadStudents();
  }

  Future<void> _restoreImageCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('emis_verified_student_images_v2_${widget.schoolId}');
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final student in _students) {
        final id = _v(student['id']);
        final cached = _v(decoded[id]);
        if (id.isNotEmpty && cached.isNotEmpty && cached != '-') {
          student['imageUrl'] = cached;
        }
      }
      if (mounted) setState(() {});
    } catch (_) {}
  }

  dynamic _unwrap(dynamic value) {
    // EMIS endpoints do not all use the same response envelope:
    // some return {data: ...}, while others return {result: ...}.
    // Unwrap either form (including nested combinations) before reading
    // student fields, otherwise the detail object is merged as a wrapper
    // and every optional export field appears empty.
    var current = value;
    for (var i = 0; i < 6; i++) {
      if (current is! Map) break;
      if (current['data'] != null) {
        current = current['data'];
        continue;
      }
      if (current['result'] != null) {
        current = current['result'];
        continue;
      }
      break;
    }
    return current;
  }

  Future<void> _loadStudents() async {
    setState(() => _loading = true);
    try {
      final r = await http.get(
        Uri.parse('https://emis.moedu.gov.iq/api/student/getstudents?page=1&rowsPerPage=5000&sortBy=id&sortOrder=desc&entityId=${widget.schoolId}'),
        headers: _headers,
      ).timeout(const Duration(seconds: 30));
      if (r.statusCode < 200 || r.statusCode >= 300) throw Exception('HTTP ${r.statusCode}');
      final data = _unwrap(jsonDecode(utf8.decode(r.bodyBytes)));
      if (data is List) _students = data.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      await _restoreImageCache();
    } catch (e) {
      _toast('تعذر تحميل قائمة الطلاب: $e', true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _v(dynamic v) {
    final s = v?.toString().trim() ?? '';
    return s.isEmpty || s.toLowerCase() == 'null' || s == '-' ? '' : s;
  }

  String _stageOf(Map<String, dynamic> s) => _v(s['_stageName'] ?? s['studentStage'] ?? s['stageName'] ?? s['stage']);
  String _roomOf(Map<String, dynamic> s) => _v(s['_classRoomName'] ?? s['classRoomName'] ?? s['classRoom'] ?? s['classroom']);

  String _name(Map<String, dynamic> s) {
    if (_fourNames) {
      final full = mergedStudentExportName(s);
      return full.isEmpty ? 'بدون اسم' : full;
    }
    // الاسم الثلاثي هو: الاسم + اسم الأب + اسم الجد.
    // عند تفعيل الخيار فقط نضيف اسم جد الأب، ويبقى اللقب في الحالتين.
    final firstThree = [
      _v(s['name'] ?? s['firstName']),
      _v(s['fatherName']),
      _v(s['grandFatherName']),
    ].where((x) => x.isNotEmpty).toList();
    final parts = <String>[
      ...firstThree,
      if (_fourNames && _v(s['fathersGrandFatherName']).isNotEmpty)
        _v(s['fathersGrandFatherName']),
      if (_v(s['surName']).isNotEmpty) _v(s['surName']),
    ];
    if (parts.isNotEmpty) return parts.join(' ');

    // Some list/detail API responses provide only fullName/studentName.
    // In that case, split the stored name so the switch still controls
    // whether the fourth name is included instead of printing it unconditionally.
    final fallback = _v(s['fullName'] ?? s['studentName']);
    if (fallback.isEmpty) return 'بدون اسم';
    final fallbackParts = fallback.split(RegExp(r'\s+')).where((x) => x.isNotEmpty).toList();
    if (fallbackParts.length >= 4) {
      final surname = fallbackParts.last;
      final availableGivenNames = fallbackParts.sublist(0, fallbackParts.length - 1);
      final givenNames = _fourNames
          ? availableGivenNames.take(4).toList()
          : availableGivenNames.take(3).toList();
      return [...givenNames, surname].join(' ');
    }
    return fallback;
  }

  String _sortKey(String s) => s.replaceAll(RegExp('[أإآٱ]'), 'ا').replaceAll('ى', 'ي').replaceAll('ة', 'ه').replaceAll(RegExp(r'\s+'), ' ').trim();

  List<String> get _stages => (_students.map(_stageOf).where((x) => x.isNotEmpty).toSet().toList()..sort((a,b) => _sortKey(a).compareTo(_sortKey(b))));
  List<String> get _rooms => (_students.where((s) => _stage == null || _stageOf(s) == _stage).map(_roomOf).where((x) => x.isNotEmpty).toSet().toList()..sort((a,b) => _sortKey(a).compareTo(_sortKey(b))));

  List<Map<String, dynamic>> get _selected {
    final rows = _students.where((s) {
      if (_scope == _ExportScope.school) return true;
      if (_stage == null || _stageOf(s) != _stage) return false;
      return _scope == _ExportScope.stage || (_room != null && _roomOf(s) == _room);
    }).toList();
    rows.sort((a,b) => _sortKey(_name(a)).compareTo(_sortKey(_name(b))));
    return rows;
  }

  Map<String, dynamic> _ident(Map<String, dynamic> s) => s['identification'] is Map ? Map<String, dynamic>.from(s['identification']) : <String, dynamic>{};
  String _idNumber(Map<String, dynamic> s) {
    final x = _ident(s);
    return _v(x['idNumber'] ?? s['idNumber'] ?? s['nationalIdNumber'] ?? x['jinsiyaIdNumber'] ?? x['birthCertificateNumber'] ?? x['otherIdNumber']);
  }
  String _phoneOf(Map<String, dynamic> s) {
    final a = s['address'] is Map ? Map<String, dynamic>.from(s['address']) : <String, dynamic>{};
    for (final x in [s['homePhoneNumber'], a['mobilePhoneNumber'], s['mobilePhoneNumber'], a['homePhoneNumber'], a['schoolPhoneNumber'], a['phoneNumber'], s['phoneNumber'], s['phone']]) {
      if (_v(x).isNotEmpty) return _v(x);
    }
    return '';
  }
  String _dobOf(Map<String, dynamic> s) {
    final raw = _v(s['dateOfBirth']);
    final m = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})').firstMatch(raw);
    if (m != null) return '${m.group(1)}-${m.group(2)!.padLeft(2,'0')}-${m.group(3)!.padLeft(2,'0')}';
    return raw.split('T').first;
  }
  String _motherOf(Map<String, dynamic> s) => [_v(s['motherName']), _v(s['mothersFatherName']), _v(s['mothersGrandFatherName'])].where((x) => x.isNotEmpty).join(' ');
  String _addressOf(Map<String, dynamic> s) {
    final a = s['address'] is Map ? Map<String, dynamic>.from(s['address']) : <String, dynamic>{};
    return ['town','area','quarter','street','address1','address2','closestLocation']
      .map((k) => _v(a[k])).where((x) => x.isNotEmpty && x != '0').join('، ');
  }
  String _welfareOf(Map<String, dynamic> s) {
    final x = s['isCoveredBySocialWelfare'];
    if (x == true || x?.toString().toLowerCase() == 'true' || x?.toString() == '1') return 'مشمول';
    if (x == false || x?.toString().toLowerCase() == 'false' || x?.toString() == '0') return 'غير مشمول';
    return '';
  }
  String _imageRaw(Map<String, dynamic> s) {
    for (final x in [s['imageUrl'], s['avatarUrl'], s['photoUrl'], s['image'], s['photo']]) {
      final raw = _v(x);
      if (raw.isNotEmpty && !raw.startsWith('{') && !raw.startsWith('[') && !raw.toLowerCase().contains('placeholder')) return raw;
    }
    return '';
  }
  String _imageUrl(Map<String, dynamic> s) {
    final raw = _imageRaw(s);
    if (raw.isEmpty) return '';
    return raw.startsWith('http') ? raw : 'https://emis.moedu.gov.iq${raw.startsWith('/') ? '' : '/'}$raw';
  }

  bool _needsDetails(Map<String, dynamic> s) =>
      _fourNames || _id || _phone || _dob || _photos || _mother ||
      _address || _welfare || _economic || _extra.isNotEmpty;

  Future<Map<String, dynamic>> _details(Map<String, dynamic> s) async {
    if (!_needsDetails(s)) return s;
    final id = _v(s['id']);
    if (id.isEmpty) throw StateError('لا يوجد معرّف لسجل الطالب');
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final r = await http.get(Uri.parse('https://emis.moedu.gov.iq/api/student/getstudent/$id'),
          headers: _headers).timeout(const Duration(seconds: 18));
        if (r.statusCode != 200) throw StateError('HTTP ${r.statusCode}');
        final d = _unwrap(jsonDecode(utf8.decode(r.bodyBytes)));
        if (d is! Map || _v(d['id']) != id) throw StateError('استجابة غير مطابقة');
        final full = Map<String, dynamic>.from(d);
        final merged = <String, dynamic>{...s, ...full};
        // Keep the roster's display labels if detail omits them; never replace
        // a nonempty current detail value or an academic ID with a stale one.
        for (final key in ['studentStage','stageName','stage','classRoomName','classRoom','classroom']) {
          if (_v(merged[key]).isEmpty && _v(s[key]).isNotEmpty) merged[key] = s[key];
        }
        return merged;
      } catch (_) {
        if (attempt == 2) throw StateError('تعذر استيراد تفاصيل أحد الطلاب. أعد التصدير حتى لا ينشأ كشف ناقص.');
        await Future<void>.delayed(Duration(milliseconds: 350 * (attempt + 1)));
      }
    }
    throw StateError('تعذر استيراد بيانات الطالب');
  }

  Future<void> _prepareExportValues() async {
    await AppCore.ensureLoaded();
    await AppCore.loadTeacherDropdownOptions(widget.schoolId);
    if (_extra.any((key) => key.startsWith('geo.'))) {
      try {
        await EmisDropdownImporter.refreshCountryStructure(token: widget.token, schoolId: widget.schoolId);
      } catch (_) { /* Keep the current catalog if refresh fails. */ }
      if (AppCore.getDropdownOptions('countryStructure').isEmpty) {
        throw StateError('تعذر تحميل قائمة المواقع الجغرافية اللازمة للتصدير.');
      }
    }
    final catalogs = AppCore.getDropdownCatalogSnapshot();
    catalogs['stageId'] = EmisOptions.parseList(AppCore.cachedAvailableStages);
    catalogs['academicYearId'] = EmisOptions.mergeCatalogs([
      catalogs['academicYearId'] ?? const <Map<String,dynamic>>[],
      AppCore.sessionActiveAcademicYear,
    ]);
    _values = StudentExportValues(
      catalogs: catalogs,
      geography: EmisOptions.parseGeographicTree(AppCore.getDropdownOptions('countryStructure')),
      roomsByStage: {for (final e in AppCore.cachedClassRoomsByStage.entries) e.key: List<dynamic>.of(e.value)},
    );
  }

  Future<Uint8List?> _photo(Map<String, dynamic> s) async {
    final url = _imageUrl(s);
    if (url.isEmpty) return null;
    try {
      final r = await http.get(Uri.parse(url), headers: _headers).timeout(const Duration(seconds: 12));
      if (r.statusCode != 200 || r.bodyBytes.length < 200) return null;
      final b = r.bodyBytes;
      final decoded = img.decodeImage(b);
      if (decoded == null) return null;
      // Normalize and resize photos to keep the workbook compact and widely compatible.
      final resized = img.copyResize(decoded, width: 256);
      return Uint8List.fromList(img.encodeJpg(resized, quality: 82));
    } catch (_) { return null; }
  }

  Future<List<Map<String, dynamic>>> _loadDetails(List<Map<String, dynamic>> source) async {
    await _prepareExportValues();
    final result = List<Map<String, dynamic>?>.filled(source.length, null);
    var next = 0, done = 0;
    Future<void> worker() async {
      while (true) {
        final i = next++;
        if (i >= source.length) return;
        result[i] = await _details(source[i]);
        done++;
        if (mounted) setState(() { _progress = 0.1 + done / source.length * 0.35; _status = 'جاري تجهيز البيانات: $done / ${source.length}'; });
      }
    }
    await Future.wait(List.generate(math.min(4, source.length), (_) => worker()));
    return result.whereType<Map<String, dynamic>>().toList();
  }

  List<MapEntry<String,List<Map<String,dynamic>>>> _groups(List<Map<String,dynamic>> rows) {
    if (_scope == _ExportScope.classroom) return [MapEntry('${_stage ?? ''} - ${_room ?? ''}', rows)];
    final grouped = <String,List<Map<String,dynamic>>>{};
    for (final s in rows) {
      final stage = _stageOf(s).isEmpty ? 'صف غير محدد' : _stageOf(s);
      final room = _roomOf(s).isEmpty ? 'شعبة غير محددة' : _roomOf(s);
      grouped.putIfAbsent('$stage - $room', () => []).add(s);
    }
    final entries = grouped.entries.toList()..sort((a,b) => _sortKey(a.key).compareTo(_sortKey(b.key)));
    return entries;
  }

  List<String> _columns() => [
    'ت',
    _fourNames ? 'الاسم الرباعي واللقب' : 'اسم الطالب',
    if (_id) 'رقم الهوية',
    if (_phone) 'رقم الهاتف',
    if (_dob) 'تاريخ الميلاد',
    if (_photos) 'الصورة',
    if (_mother) 'اسم الأم الثلاثي',
    if (_address) 'العنوان',
    if (_welfare) 'الرعاية الاجتماعية',
    if (_economic) 'المستوى المعيشي',
    ..._extraFields.map((f) => f.label),
  ];

  String _fileSafe(String s) => s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();

  Future<File> _workbook(String group, List<Map<String,dynamic>> rows, Directory dir, int index) async {
    final book = xls.Excel.createExcel();
    book.rename('Sheet1', 'الطلاب');
    final sheet = book['الطلاب'];
    sheet.isRTL = true;
    sheet.pageMargins = xls.PageMargins(left: 0.25, right: 0.25, top: 0.45, bottom: 0.45, header: 0.2, footer: 0.2);
    final cols = _columns();
    // Keep the body readable instead of letting Excel shrink wide sheets.
    // Large/all-field exports remain full-size and can span horizontal pages.
    final preferredWidths = <double>[
      for (final label in cols)
        label == 'ت' ? 5.0 : label == 'الصورة' ? 12.0 :
        label == 'اسم الطالب' || label == 'الاسم الرباعي واللقب' ? 33.0 :
        label == 'العنوان' || label == 'اسم الأم الثلاثي' ? 27.0 :
        label.length > 22 ? 23.0 : 16.0,
    ];
    final availablePixels = ((_orientation == xls.PageOrientation.landscape
        ? 841.89 : 595.28) - 36.0 - 12.0) / 0.75;
    final preferredPixels = preferredWidths.fold<double>(0, (a, b) => a + b * 7 + 5);
    final ratio = math.min(1.0, (availablePixels - cols.length * 5) /
        preferredWidths.fold<double>(0, (a, b) => a + b * 7));
    final fitSinglePage = cols.length <= 12 && (preferredPixels <= availablePixels || ratio >= 0.78);
    final widths = [
      for (final width in preferredWidths)
        fitSinglePage && ratio > 0 ? (width * ratio * 100).floorToDouble() / 100 : width,
    ];
    sheet.pageSetup = xls.PageSetup(
      orientation: _orientation, paperSize: xls.PaperSize.a4,
      fitToPage: fitSinglePage, fitToWidth: fitSinglePage ? 1 : 0, fitToHeight: 0,
    );
    final title = xls.CellStyle(bold: true, fontFamily: 'Arial', fontSize: 18, fontColorHex: xls.ExcelColor.fromHexString('FFFFFFFF'), backgroundColorHex: xls.ExcelColor.fromHexString('FF312E81'), horizontalAlign: xls.HorizontalAlign.Center, verticalAlign: xls.VerticalAlign.Center, textWrapping: xls.TextWrapping.WrapText);
    final info = xls.CellStyle(bold: true, fontFamily: 'Arial', fontSize: 12, fontColorHex: xls.ExcelColor.fromHexString('FF334155'), backgroundColorHex: xls.ExcelColor.fromHexString('FFEEF2FF'), horizontalAlign: xls.HorizontalAlign.Center, verticalAlign: xls.VerticalAlign.Center);
    final head = xls.CellStyle(bold: true, fontFamily: 'Arial', fontSize: 12, fontColorHex: xls.ExcelColor.fromHexString('FFFFFFFF'), backgroundColorHex: xls.ExcelColor.fromHexString('FF4F46E5'), horizontalAlign: xls.HorizontalAlign.Center, verticalAlign: xls.VerticalAlign.Center, textWrapping: xls.TextWrapping.WrapText);
    final normal = xls.CellStyle(bold: true, fontFamily: 'Arial', fontSize: 12, fontColorHex: xls.ExcelColor.fromHexString('FF1E293B'), horizontalAlign: xls.HorizontalAlign.Center, verticalAlign: xls.VerticalAlign.Center, textWrapping: xls.TextWrapping.WrapText, bottomBorder: xls.Border(borderStyle: xls.BorderStyle.Thin, borderColorHex: xls.ExcelColor.fromHexString('FFCBD5E1')));
    final alternate = xls.CellStyle(bold: true, fontFamily: 'Arial', fontSize: 12, fontColorHex: xls.ExcelColor.fromHexString('FF1E293B'), backgroundColorHex: xls.ExcelColor.fromHexString('FFF8FAFC'), horizontalAlign: xls.HorizontalAlign.Center, verticalAlign: xls.VerticalAlign.Center, textWrapping: xls.TextWrapping.WrapText, bottomBorder: xls.Border(borderStyle: xls.BorderStyle.Thin, borderColorHex: xls.ExcelColor.fromHexString('FFCBD5E1')));
    void put(int r,int c,String value,xls.CellStyle style) {
      final cell = sheet.cell(xls.CellIndex.indexByColumnRow(columnIndex:c,rowIndex:r));
      cell.value = xls.TextCellValue(value);
      cell.cellStyle = style;
    }
    sheet.merge(xls.CellIndex.indexByColumnRow(columnIndex:0,rowIndex:0),xls.CellIndex.indexByColumnRow(columnIndex:cols.length-1,rowIndex:0));
    put(0,0,'كشف بيانات الطلاب',title); sheet.setRowHeight(0,38);
    sheet.merge(xls.CellIndex.indexByColumnRow(columnIndex:0,rowIndex:1),xls.CellIndex.indexByColumnRow(columnIndex:cols.length-1,rowIndex:1));
    put(1,0,group,info); sheet.setRowHeight(1,28);
    sheet.merge(xls.CellIndex.indexByColumnRow(columnIndex:0,rowIndex:2),xls.CellIndex.indexByColumnRow(columnIndex:cols.length-1,rowIndex:2));
    put(2,0,'عدد الطلاب: ${rows.length}    |    تاريخ التصدير: ${DateTime.now().toIso8601String().substring(0,10)}',info); sheet.setRowHeight(2,26);
    for (var c=0;c<cols.length;c++) {
      put(3,c,cols[c],head);
      sheet.setColumnWidth(c, widths[c]);
    }
    sheet.setRowHeight(3,42); sheet.frozenRows = 4;
    final photoBytes = List<Uint8List?>.filled(rows.length, null);
    if (_photos) {
      var nextPhoto = 0;
      var completedPhotos = 0;
      Future<void> photoWorker() async {
        while (true) {
          final index = nextPhoto++;
          if (index >= rows.length) return;
          photoBytes[index] = await _photo(rows[index]);
          completedPhotos++;
          if (mounted) {
            setState(() {
              _progress = 0.38 + (completedPhotos / rows.length) * 0.10;
              _status = 'تحميل صور الطلاب: $completedPhotos / ${rows.length}';
            });
          }
        }
      }
      await Future.wait(List.generate(math.min(4, rows.length), (_) => photoWorker()));
    }
    for (var i=0;i<rows.length;i++) {
      final s=rows[i]; final row=i+4; final style=i.isEven?normal:alternate; var c=0;
      put(row,c++,(i + 1).toString(),style);
      put(row,c++,_name(s),style);
      if (_id) put(row,c++,_idNumber(s),style);
      if (_phone) put(row,c++,_phoneOf(s),style);
      if (_dob) put(row,c++,_dobOf(s),style);
      if (_photos) {
        final photoCol=c++; put(row,photoCol,'',style);
        final bytes=photoBytes[i];
        if (bytes!=null) {
          final png=bytes.length>=4&&bytes[0]==0x89&&bytes[1]==0x50&&bytes[2]==0x4E&&bytes[3]==0x47;
          sheet.addImage(xls.ExcelImage(imageBytes:bytes,imageType:png?xls.ExcelImageType.png:xls.ExcelImageType.jpeg,anchor:xls.ImageAnchor.fromPixels(column:photoCol,row:row,widthPixels:64,heightPixels:64)));
        } else { put(row,photoCol,'لا توجد صورة',style); }
      }
      if (_mother) put(row,c++,_motherOf(s),style);
      if (_address) put(row,c++,_addressOf(s),style);
      if (_welfare) put(row,c++,_welfareOf(s),style);
      if (_economic) put(row,c++,_values.lookup('economicLevel', s['economicLevel']),style);
      for (final field in _extraFields) { put(row,c++,_values.read(field,s),style); }
      // Estimate wrapping at the actual allocated width, preserving long names
      // and addresses without clipping larger bold Arabic text.
      double height = _photos ? 58 : 29;
      for (var j = 0; j < cols.length; j++) {
        if (cols[j] == 'الصورة') continue;
        final value = sheet.cell(xls.CellIndex.indexByColumnRow(columnIndex:j,rowIndex:row)).value?.toString() ?? '';
        final capacity = math.max(1, (widths[j] * 0.85).floor());
        final lines = value.split('\n').fold<int>(0, (n, line) => n + math.max(1, (line.length / capacity).ceil()));
        height = math.max(height, lines * 17.0 + 7);
      }
      sheet.setRowHeight(row,height.clamp(29.0, 409.0).toDouble());
      if (mounted && i%8==0) setState(() { _progress=0.48+(i+1)/rows.length*0.47; _status='إنشاء الملف: ${i+1} / ${rows.length}'; });
    }
    final bytes=book.encode();
    if (bytes==null||bytes.isEmpty) throw Exception('تعذر إنشاء ملف الشعبة $group');
    final file=File('${dir.path}/${index.toString().padLeft(3,'0')}_${_fileSafe(group)}.xlsx');
    await file.writeAsBytes(bytes,flush:true);
    return file;
  }

  Future<pw.Font> _loadPdfArabicFont() async {
    final dir = await getTemporaryDirectory();
    final cached = File('${dir.path}/NotoNaskhArabic-EMIS.ttf');
    if (await cached.exists() && await cached.length() > 10000) {
      return pw.Font.ttf(await cached.readAsBytes().then((b) => ByteData.sublistView(b)));
    }
    // Use an Arabic-capable font so the PDF displays connected Arabic glyphs
    // on Android, iOS and Windows rather than relying on PDF base fonts.
    final response = await http.get(Uri.parse(
      'https://raw.githubusercontent.com/google/fonts/main/ofl/notonaskharabic/NotoNaskhArabic%5Bwght%5D.ttf',
    )).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200 || response.bodyBytes.length < 10000) {
      throw Exception('تعذر تحميل خط العربية اللازم لإنشاء PDF.');
    }
    await cached.writeAsBytes(response.bodyBytes, flush: true);
    return pw.Font.ttf(ByteData.sublistView(response.bodyBytes));
  }

  pw.Widget _pdfCell(
    String value,
    pw.TextStyle style, {
    required bool header,
    required bool alternate,
  }) {
    return pw.Container(
      alignment: pw.Alignment.center,
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 5),
      decoration: pw.BoxDecoration(
        color: header
            ? const pdf.PdfColor(0.31, 0.27, 0.90)
            : (alternate
                ? const pdf.PdfColor(0.97, 0.98, 0.99)
                : pdf.PdfColors.white),
        border: pw.Border.all(
          color: const pdf.PdfColor(0.80, 0.84, 0.89),
          width: 0.45,
        ),
      ),
      child: pw.Text(
        value,
        textAlign: pw.TextAlign.center,
        textDirection: pw.TextDirection.rtl,
        style: style,
      ),
    );
  }

  Future<File> _pdfFile(
    String group,
    List<Map<String, dynamic>> rows,
    Directory dir,
    int index,
    pw.Font font,
  ) async {
    final columns = _columns();
    // PDF tables are laid out left-to-right, so reverse the column order to
    // reproduce the Excel sheet's right-to-left layout.
    final pdfColumns = columns.reversed.toList();
    final headerStyle = pw.TextStyle(
      font: font, fontSize: 8.2, fontWeight: pw.FontWeight.bold,
      color: pdf.PdfColors.white,
    );
    final bodyStyle = pw.TextStyle(
      font: font, fontSize: 7.8, color: const pdf.PdfColor(0.12, 0.16, 0.22),
    );
    final titleStyle = pw.TextStyle(
      font: font, fontSize: 16, fontWeight: pw.FontWeight.bold,
      color: pdf.PdfColors.white,
    );
    final infoStyle = pw.TextStyle(
      font: font, fontSize: 9, fontWeight: pw.FontWeight.bold,
      color: const pdf.PdfColor(0.20, 0.25, 0.36),
    );

    final photos = List<Uint8List?>.filled(rows.length, null);
    if (_photos && rows.isNotEmpty) {
      var next = 0;
      var done = 0;
      Future<void> worker() async {
        while (true) {
          final i = next++;
          if (i >= rows.length) return;
          photos[i] = await _photo(rows[i]);
          done++;
          if (mounted) {
            setState(() {
              _progress = 0.15 + done / rows.length * 0.25;
              _status = 'تحميل صور PDF: $done / ${rows.length}';
            });
          }
        }
      }
      await Future.wait(List.generate(math.min(4, rows.length), (_) => worker()));
    }

    final tableRows = <pw.TableRow>[
      pw.TableRow(
        repeat: true,
        children: pdfColumns.map((c) => _pdfCell(
          c, headerStyle, header: true, alternate: false,
        )).toList(),
      ),
    ];
    for (var i = 0; i < rows.length; i++) {
      final student = rows[i];
      final values = <String>[
        (i + 1).toString(),
        _name(student),
        if (_id) _idNumber(student),
        if (_phone) _phoneOf(student),
        if (_dob) _dobOf(student),
        if (_photos) '',
        if (_mother) _motherOf(student),
        if (_address) _addressOf(student),
        if (_welfare) _welfareOf(student),
        if (_economic) _values.lookup('economicLevel', student['economicLevel']),
        ..._extraFields.map((field) => _values.read(field, student)),
      ];
      final cells = <pw.Widget>[];
      for (var c = values.length - 1; c >= 0; c--) {
        if (_photos && columns[c] == 'الصورة' && photos[i] != null) {
          cells.add(pw.Container(
            alignment: pw.Alignment.center,
            padding: const pw.EdgeInsets.all(3),
            decoration: pw.BoxDecoration(
              color: i.isEven ? pdf.PdfColors.white : const pdf.PdfColor(0.97, 0.98, 0.99),
              border: pw.Border.all(color: const pdf.PdfColor(0.80, 0.84, 0.89), width: 0.45),
            ),
            child: pw.Image(pw.MemoryImage(photos[i]!), width: 42, height: 42, fit: pw.BoxFit.contain),
          ));
        } else {
          cells.add(_pdfCell(
            _photos && columns[c] == 'الصورة' ? 'لا توجد صورة' : values[c],
            bodyStyle, header: false, alternate: i.isOdd,
          ));
        }
      }
      tableRows.add(pw.TableRow(children: cells));
      if (mounted && i % 10 == 0) {
        setState(() {
          _progress = 0.42 + (i + 1) / rows.length * 0.48;
          _status = 'تنسيق ملف PDF: ${i + 1} / ${rows.length}';
        });
      }
    }

    final pageFormat = _orientation == xls.PageOrientation.landscape
        ? pdf.PdfPageFormat.a4.landscape
        : pdf.PdfPageFormat.a4;
    final document = pw.Document();
    document.addPage(pw.MultiPage(
      maxPages: 1000,
      pageFormat: pageFormat,
      margin: const pw.EdgeInsets.fromLTRB(18, 22, 18, 24),
      theme: pw.ThemeData.withFont(base: font, bold: font),
      textDirection: pw.TextDirection.rtl,
      header: (context) => pw.Container(
        width: double.infinity,
        padding: const pw.EdgeInsets.symmetric(vertical: 9, horizontal: 10),
        decoration: const pw.BoxDecoration(
          color: pdf.PdfColor(0.19, 0.18, 0.51),
          borderRadius: pw.BorderRadius.all(pw.Radius.circular(5)),
        ),
        child: pw.Text('كشف بيانات الطلاب', textAlign: pw.TextAlign.center, style: titleStyle),
      ),
      footer: (context) => pw.Container(
        alignment: pw.Alignment.center,
        margin: const pw.EdgeInsets.only(top: 8),
        child: pw.Text(
          'صفحة ${context.pageNumber} من ${context.pagesCount}',
          style: pw.TextStyle(font: font, fontSize: 8, color: pdf.PdfColors.grey),
        ),
      ),
      build: (context) => [
        pw.SizedBox(height: 8),
        pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.all(7),
          decoration: const pw.BoxDecoration(color: pdf.PdfColor(0.93, 0.95, 1)),
          child: pw.Text(group, textAlign: pw.TextAlign.center, style: infoStyle),
        ),
        pw.SizedBox(height: 4),
        pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.all(6),
          decoration: const pw.BoxDecoration(color: pdf.PdfColor(0.93, 0.95, 1)),
          child: pw.Text(
            'عدد الطلاب: ${rows.length}    |    تاريخ التصدير: ${DateTime.now().toIso8601String().substring(0, 10)}',
            textAlign: pw.TextAlign.center, style: infoStyle,
          ),
        ),
        pw.SizedBox(height: 8),
        pw.Table(
          border: pw.TableBorder.all(color: const pdf.PdfColor(0.80, 0.84, 0.89), width: 0.45),
          defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
          columnWidths: {
            for (var i = 0; i < pdfColumns.length; i++)
              i: pw.FlexColumnWidth(pdfColumns[i] == 'ت' ? 0.45 : pdfColumns[i] == 'الصورة' ? 0.75 : (pdfColumns[i] == 'اسم الطالب' || pdfColumns[i] == 'الاسم الرباعي واللقب') ? 1.7 : pdfColumns[i] == 'العنوان' ? 1.5 : 1),
          },
          children: tableRows,
        ),
      ],
    ));
    final bytes = await document.save();
    final file = File('${dir.path}/${index.toString().padLeft(3, '0')}_${_fileSafe(group)}.pdf');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  Future<void> _exportPdf() async {
    if (_exporting || _loading) return;
    if (_columns().length > 10) {
      _toast('عدد الأعمدة كبير لورقة PDF بحجم A4. اختر 8 حقول إضافية كحد أقصى أو صدّر جميع الحقول إلى Excel.', true);
      return;
    }
    if (_scope != _ExportScope.school && _stage == null) {
      _toast('اختر الصف الدراسي أولاً.', true);
      return;
    }
    if (_scope == _ExportScope.classroom && _room == null) {
      _toast('اختر الشعبة أولاً.', true);
      return;
    }
    final selected = _selected;
    if (selected.isEmpty) {
      _toast('لا يوجد طلاب ضمن النطاق المحدد.', true);
      return;
    }
    setState(() {
      _exporting = true;
      _progress = 0.03;
      _status = 'بدء تجهيز ملفات PDF...';
    });
    try {
      final font = await _loadPdfArabicFont();
      final detailed = await _loadDetails(selected);
      final groups = _groups(detailed);
      final tempRoot = await getTemporaryDirectory();
      final dir = await Directory('${tempRoot.path}/emis_student_pdf_${DateTime.now().microsecondsSinceEpoch}').create(recursive: true);
      var savedCount = 0;
      var cancelled = false;
      final savedPaths = <String>[];
      try {
        for (var i = 0; i < groups.length; i++) {
          final group = groups[i];
          group.value.sort((a, b) => _sortKey(_name(a)).compareTo(_sortKey(_name(b))));
          final file = await _pdfFile(group.key, group.value, dir, i + 1, font);
          final savedPath = await EmisFileStorage.saveBytes(
            dialogTitle: 'اختر مكان حفظ ملف PDF',
            fileName: file.uri.pathSegments.last,
            bytes: await file.readAsBytes(),
          );
          if (savedPath == null || savedPath.trim().isEmpty) {
            cancelled = true;
            break;
          }
          savedCount++;
          savedPaths.add(savedPath);
          if (mounted) setState(() {
            _progress = (i + 1) / groups.length;
            _status = 'تم حفظ $savedCount من ${groups.length} ملف PDF';
          });
        }
      } finally {
        if (await dir.exists()) await dir.delete(recursive: true);
      }
      if (savedCount == 0 && cancelled) {
        _toast('تم إلغاء اختيار مكان حفظ ملفات PDF.', false);
        return;
      }
      if (!mounted) return;
      setState(() {
        _progress = 1;
        _status = 'تم حفظ $savedCount ملف PDF في المواقع التي اخترتها.';
      });
      _toast(
        cancelled
            ? 'تم حفظ $savedCount ملف PDF. أُلغي حفظ بقية الملفات.'
            : 'تم حفظ $savedCount ملف PDF في المواقع التي اخترتها.',
        false,
      );
    } catch (e) {
      _toast('تعذر حفظ ملفات PDF على الجهاز: $e', true);
    } finally {
      if (mounted) setState(() {
        _exporting = false;
        _progress = 0;
        _status = '';
      });
    }
  }

  Future<void> _export() async {
    if (_exporting||_loading) return;
    if (_scope!=_ExportScope.school && _stage==null) { _toast('اختر الصف الدراسي أولاً.',true); return; }
    if (_scope==_ExportScope.classroom && _room==null) { _toast('اختر الشعبة أولاً.',true); return; }
    final selected=_selected;
    if (selected.isEmpty) { _toast('لا يوجد طلاب ضمن النطاق المحدد.',true); return; }
    setState(() { _exporting=true; _progress=0.03; _status='بدء تجهيز ملفات Excel...'; });
    try {
      final detailed=await _loadDetails(selected);
      final groups=_groups(detailed);
      final tempRoot = await getTemporaryDirectory();
      final dir = await Directory('${tempRoot.path}/emis_student_excel_${DateTime.now().microsecondsSinceEpoch}').create(recursive: true);
      var savedCount = 0;
      var cancelled = false;
      try {
        for (var i = 0; i < groups.length; i++) {
          final group = groups[i];
          group.value.sort((a,b)=>_sortKey(_name(a)).compareTo(_sortKey(_name(b))));
          final file = await _workbook(group.key,group.value,dir,i+1);
          final savedPath = await EmisFileStorage.saveBytes(
            dialogTitle: 'اختر مكان حفظ ملف Excel',
            fileName: file.uri.pathSegments.last,
            bytes: await file.readAsBytes(),
          );
          if (savedPath == null || savedPath.trim().isEmpty) {
            cancelled = true;
            break;
          }
          savedCount++;
          if (mounted) setState(() {
            _progress = (i + 1) / groups.length;
            _status = 'تم حفظ $savedCount من ${groups.length} ملف Excel';
          });
        }
      } finally {
        if (await dir.exists()) await dir.delete(recursive: true);
      }
      if (savedCount == 0 && cancelled) {
        _toast('تم إلغاء اختيار مكان حفظ ملفات Excel.', false);
        return;
      }
      if (!mounted) return;
      setState(() { _progress=1; _status='تم حفظ $savedCount ملف Excel في المواقع التي اخترتها.'; });
      _toast(
        cancelled
            ? 'تم حفظ $savedCount ملف Excel. أُلغي حفظ بقية الملفات.'
            : 'تم حفظ $savedCount ملف Excel في المواقع التي اخترتها.',
        false,
      );
    } catch(e) { _toast('تعذر إنشاء ملفات Excel: $e',true); }
    finally { if(mounted) setState(() { _exporting=false; _progress=0; _status=''; }); }
  }


  Future<void> _cleanupGeneratedFiles() async {
    if (_exporting || _loading) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تنظيف الملفات السابقة'),
          content: const Text(
            'سيتم حذف ملفات Excel وPDF التي أنشأتها شاشة التصدير من مجلد ملفات EMIS المحفوظة على الجهاز. هل تريد المتابعة؟',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('حذف الملفات'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final dir = await EmisFileStorage.exportRoot('StudentLists');
      var deleted = 0;
      await for (final entity in dir.list(followLinks: false)) {
        try {
          if (entity is Directory) {
            final filesInFolder = await entity
                .list(recursive: true, followLinks: false)
                .where((item) => item is File)
                .length;
            await entity.delete(recursive: true);
            deleted += filesInFolder;
          } else if (entity is File) {
            await entity.delete();
            deleted++;
          }
        } catch (_) {
          // Continue cleaning other files if one item is locked.
        }
      }
      if (mounted) {
        _toast(
          deleted == 0
              ? 'لا توجد ملفات سابقة تحتاج إلى التنظيف.'
              : 'تم حذف $deleted ملفاً محفوظاً بنجاح.',
          false,
        );
      }
    } catch (e) {
      if (mounted) _toast('تعذر تنظيف الملفات المحفوظة: $e', true);
    }
  }

  void _toast(String message,bool error) {
    if(!mounted)return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(message,textDirection:TextDirection.rtl),backgroundColor:error?const Color(0xFFB91C1C):_teal,behavior:SnackBarBehavior.floating));
  }

  Widget _card(bool dark, String title, IconData icon, List<Widget> children) =>
      EmisSection(title: title, icon: icon, children: children);

  Widget _scopeChoice(bool dark,String title,String subtitle,_ExportScope value) {
    final chosen=_scope==value;
    return InkWell(onTap:_exporting?null:()=>setState((){_scope=value;if(value==_ExportScope.school){_stage=null;_room=null;}else if(value==_ExportScope.stage){_room=null;}}),borderRadius:BorderRadius.circular(14),
      child:Container(margin:const EdgeInsets.only(bottom:7),padding:const EdgeInsets.all(11),decoration:BoxDecoration(color:chosen?_purple.withOpacity(.09):(dark?const Color(0xFF0D1322):const Color(0xFFF8FAFC)),borderRadius:BorderRadius.circular(14),border:Border.all(color:chosen?_purple: (dark?EmisDesign.purple.withOpacity(.42):const Color(0xFFE2E8F0)))),
        child:Row(children:[Icon(chosen?Icons.radio_button_checked:Icons.radio_button_off,color:chosen?_purple:Colors.grey),const SizedBox(width:8),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(title,style:TextStyle(color:dark?Colors.white:const Color(0xFF172033),fontWeight:FontWeight.w800)),Text(subtitle,style:TextStyle(color:dark?Color(0xFFD9DFEF):const Color(0xFF475569),fontSize: 12))]))]),
      ),
    );
  }

  Widget _option(bool dark,String title,bool value,ValueChanged<bool> change,IconData icon) => CheckboxListTile(
    value:value,onChanged:_exporting?null:(v)=>change(v??false),dense:true,contentPadding:EdgeInsets.zero,activeColor:_purple,controlAffinity:ListTileControlAffinity.leading,
    secondary:Icon(icon,color:_teal,size:20),title:Text(title,style:TextStyle(color:dark?Colors.white:const Color(0xFF172033),fontWeight:FontWeight.w700,fontSize:12.5)),
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable:AppCore.themeNotifier,
    builder:(context,mode,_) {
      final dark=mode==ThemeMode.dark;
      return Directionality(textDirection:TextDirection.rtl,child:EmisPageScaffold(
        backgroundColor:dark?const Color(0xFF070913):const Color(0xFFF2F5FA),
        appBar:EmisPageAppBar(icon: Icons.table_chart_rounded, title:const Text('تصدير كشوفات الطلاب إلى Excel و PDF'),centerTitle:true,backgroundColor:dark?const Color(0xFF111827):Colors.white,foregroundColor:dark?Colors.white:const Color(0xFF172033),elevation:0),
        body:_loading?const Center(child:CircularProgressIndicator()):ListView(padding:const EdgeInsets.all(14),children:[
          Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(gradient:const LinearGradient(colors:[Color(0xFF312E81),Color(0xFF6366F1),Color(0xFF0F9D91)],begin:Alignment.topRight,end:Alignment.bottomLeft),borderRadius:BorderRadius.circular(22)),
            child:Row(children:[const Icon(Icons.table_view_rounded,color:Colors.white,size:38),const SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('كشوفات مدرسية جاهزة للطباعة',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900,fontSize:15)),const SizedBox(height:4),Text('${_students.length} طالباً • ترتيب أبجدي • ورق A4 • RTL',style:const TextStyle(color:Color(0xFFD9DFEF),fontSize: 12))]))])),
          const SizedBox(height:13),
          _card(dark,'نطاق التصدير',Icons.account_tree_rounded,[
            _scopeChoice(dark,'شعبة واحدة','ملف واحد للشعبة المحددة',_ExportScope.classroom),
            _scopeChoice(dark,'صف دراسي كامل','ملف مستقل لكل شعبة في الصف',_ExportScope.stage),
            _scopeChoice(dark,'المدرسة بالكامل','ملف مستقل لكل شعبة في المدرسة',_ExportScope.school),
            if(_scope!=_ExportScope.school) DropdownButtonFormField<String>(value:_stage,isExpanded:true,decoration:const InputDecoration(labelText:'الصف الدراسي',border:OutlineInputBorder(),prefixIcon:Icon(Icons.school_outlined)),items:_stages.map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:_exporting?null:(v)=>setState((){_stage=v;_room=null;})),
            if(_scope==_ExportScope.classroom) ...[const SizedBox(height:9),DropdownButtonFormField<String>(value:_room,isExpanded:true,decoration:const InputDecoration(labelText:'الشعبة',border:OutlineInputBorder(),prefixIcon:Icon(Icons.groups_outlined)),items:_rooms.map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:_exporting?null:(v)=>setState(()=>_room=v))],
            const SizedBox(height:7),
            Text(_scope==_ExportScope.school?'سيُنشأ ملف منفصل لكل شعبة، مع تمييز الشعب المتشابهة بحسب الصف.':_scope==_ExportScope.stage?'سيُنشأ ملف مستقل لكل شعبة تابعة للصف المختار.':'سيُنشأ ملف واحد للشعبة المختارة.',style:TextStyle(color:dark?Color(0xFFD9DFEF):const Color(0xFF475569),fontSize: 12)),
          ]),
          _card(dark,'البيانات المطلوب تضمينها',Icons.checklist_rounded,[
            Text('اسم الطالب إلزامي للترتيب الأبجدي. اختر أي حقل إضافي أو جميع الحقول.',style:TextStyle(color:dark?Color(0xFFD9DFEF):const Color(0xFF475569),fontSize: 12)),
            const SizedBox(height:7),
            SwitchListTile(
              value: _fourNames,
              onChanged: _exporting ? null : (v) => setState(() {
                final wasAll = _allFields;
                _fourNames = v;
                if (wasAll) _extra.addAll(_selectableExtraKeys);
              }),
              contentPadding: EdgeInsets.zero,
              title: const Text('دمج الاسم الرباعي واللقب'),
              subtitle: Text(_fourNames
                  ? 'عمود واحد: الاسم + اسم الأب + اسم الجد + اسم جد الأب + اللقب، دون تكرار الأجزاء.'
                  : 'الاسم الثلاثي واللقب، مع إمكانية اختيار أجزاء الاسم كأعمدة مستقلة.'),
              secondary: const Icon(Icons.badge_outlined),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _exporting ? null : () => _selectAll(true),
              icon: const Icon(Icons.select_all),
              label: const Text('اختيار جميع الحقول'),
            ),
            OutlinedButton.icon(
              onPressed: _exporting ? null : () => _selectAll(false),
              icon: const Icon(Icons.deselect),
              label: const Text('إلغاء تحديد جميع الحقول'),
            ),
            Text('$_selectedCount من $_availableCount حقل إضافي محدد',
              style: Theme.of(context).textTheme.titleSmall),
            const Divider(),
            _option(dark,'رقم الهوية',_id,(v)=>setState(()=>_id=v),Icons.badge_outlined),
            _option(dark,'رقم الهاتف',_phone,(v)=>setState(()=>_phone=v),Icons.phone_outlined),
            _option(dark,'تاريخ الميلاد',_dob,(v)=>setState(()=>_dob=v),Icons.cake_outlined),
            _option(dark,'صور الطلاب (تُدرج بجانب اسم كل طالب)',_photos,(v)=>setState(()=>_photos=v),Icons.photo_camera_back_outlined),
            _option(dark,'اسم الأم الثلاثي',_mother,(v)=>setState(()=>_mother=v),Icons.family_restroom_outlined),
            _option(dark,'العنوان',_address,(v)=>setState(()=>_address=v),Icons.location_on_outlined),
            _option(dark,'المشمولون بالرعاية الاجتماعية',_welfare,(v)=>setState(()=>_welfare=v),Icons.volunteer_activism_outlined),
            _option(dark,'المستوى المعيشي',_economic,(v)=>setState(()=>_economic=v),Icons.stacked_bar_chart_rounded),
            for (final entry in studentExportGroups.entries)
              Padding(padding: const EdgeInsets.only(top: 8), child: DecoratedBox(
                decoration: EmisDesign.panelDecoration(dark),
                child: ExpansionTile(
                  tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                  childrenPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  title: Text(entry.key, style: Theme.of(context).textTheme.titleMedium),
                  subtitle: Text('${entry.value.where((f) => _selectableExtraKeys.contains(f.key) && _extra.contains(f.key)).length} / ${entry.value.where((f) => _selectableExtraKeys.contains(f.key)).length}'),
                  children: [
                    CheckboxListTile(contentPadding: EdgeInsets.zero,
                      value: entry.value.where((f) => _selectableExtraKeys.contains(f.key)).every((f) => _extra.contains(f.key)),
                      onChanged: _exporting ? null : (v) => setState(() {
                        if (v == true) { _extra.addAll(entry.value.map((f) => f.key).where(_selectableExtraKeys.contains)); }
                        else { _extra.removeAll(entry.value.map((f) => f.key)); }
                      }), title: const Text('تحديد جميع حقول المجموعة')),
                    if (_fourNames && entry.key == 'الأسماء')
                      const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('أجزاء اسم الطالب مدمجة في عمود الاسم الرباعي واللقب.')),
                    for (final field in entry.value.where((f) => _selectableExtraKeys.contains(f.key)))
                      _option(dark, field.label, _extra.contains(field.key), (v) => setState(() {
                        if (v) { _extra.add(field.key); } else { _extra.remove(field.key); }
                      }), Icons.checklist_rounded),
                  ],
                ),
              )),
            const SizedBox(height: 8),
            const Text('يمكن تصدير جميع الحقول إلى Excel. عند اختيار حقول كثيرة استخدم Excel بدلاً من PDF.'),
          ]),
          _card(dark,'إعدادات ورقة A4',Icons.print_outlined,[
            SegmentedButton<xls.PageOrientation>(segments:const[ButtonSegment(value:xls.PageOrientation.portrait,label:Text('عمودي'),icon:Icon(Icons.stay_current_portrait)),ButtonSegment(value:xls.PageOrientation.landscape,label:Text('أفقي'),icon:Icon(Icons.stay_current_landscape))],selected:{_orientation},onSelectionChanged:_exporting?null:(v)=>setState(()=>_orientation=v.first)),
            const SizedBox(height:7),
            Text('حجم الورق A4، واتجاه ورقة Excel من اليمين إلى اليسار، مع ضبط عرض الأعمدة للطباعة. عند اختيار حقول كثيرة يمتد الكشف على عدة صفحات بدلاً من تصغير الخط.',style:TextStyle(color:dark?Color(0xFFD9DFEF):const Color(0xFF475569),fontSize: 12)),
          ]),
          if(_exporting)...[LinearProgressIndicator(value:_progress==0?null:_progress,minHeight:7,borderRadius:BorderRadius.circular(10)),const SizedBox(height:7),Text(_status,textAlign:TextAlign.center,style:TextStyle(color:dark?Color(0xFFD9DFEF):const Color(0xFF475569),fontSize: 12,fontWeight:FontWeight.w700)),const SizedBox(height:8)],
          SizedBox(
            height: 52,
            child: FilledButton.icon(
              onPressed: _exporting || _loading ? null : _export,
              style: FilledButton.styleFrom(
                backgroundColor: _purple,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
              icon: _exporting
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.table_view_rounded),
              label: Text(_exporting ? 'جارٍ تجهيز الملف...' : 'اختيار مكان حفظ ملفات Excel'),
            ),
          ),
          const SizedBox(height: 9),
          SizedBox(
            height: 52,
            child: OutlinedButton.icon(
              onPressed: _exporting || _loading ? null : _exportPdf,
              style: OutlinedButton.styleFrom(
                foregroundColor: _purple,
                side: const BorderSide(color: _purple, width: 1.4),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
              icon: const Icon(Icons.picture_as_pdf_rounded),
              label: const Text('اختيار مكان حفظ ملفات PDF'),
            ),
          ),
        ]),
      ));
    },
  );
}
