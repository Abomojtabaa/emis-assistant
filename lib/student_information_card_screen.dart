import 'emis_page_design.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'emis_http.dart' as http;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';

import 'app_core.dart';
import 'emis_file_storage.dart';

class StudentInformationCardScreen extends StatefulWidget {
  final String token;
  final String schoolId;
  final List<dynamic> allStudents;

  const StudentInformationCardScreen({
    super.key,
    required this.token,
    required this.schoolId,
    required this.allStudents,
  });

  @override
  State<StudentInformationCardScreen> createState() =>
      _StudentInformationCardScreenState();
}

class _StudentInformationCardScreenState
    extends State<StudentInformationCardScreen> {
  static const _labels = <String, String>{
    'name': 'اسم الطالب',
    'photo': 'صورة الطالب',
    'gender': 'الجنس',
    'dob': 'تاريخ الميلاد',
    'nationalIdNumber': 'رقم الهوية الوطنية',
    'stage': 'الصف',
    'room': 'الشعبة',
    'fatherName': 'اسم الأب',
    'motherName': 'اسم الأم',
    'mobile': 'هاتف ولي الأمر',
    'nationality': 'الجنسية',
    'blood': 'فصيلة الدم',
    'address': 'العنوان',
  };

  late final List<Map<String, dynamic>> _students;
  final Set<String> _selected = <String>{};
  final TextEditingController _search = TextEditingController();
  Map<String, bool> _fields = {for (final key in _labels.keys) key: true};
  String? _stage;
  String? _room;
  String _template = 'modern';
  String _color = 'navy';
  bool _busy = false;
  Uint8List? _schoolLogo;
  final Map<String, Map<String, dynamic>> _detailsCache = {};
  final Map<String, Uint8List?> _photoCache = {};
  List<Map<String, dynamic>> _savedCards = [];
  String _schoolName = '';
  String get _savedIndexKey => 'emis_student_info_card_saved_v1_' + widget.schoolId;
  String get _phoneCacheKey => 'emis_student_phones_cache_' + widget.schoolId;
  String get _genderCacheKey => 'emis_student_genders_cache_' + widget.schoolId;
  String get _imageCacheKey => 'emis_student_images_cache_' + widget.schoolId;

  String get _logoKey => 'emis_student_info_card_logo_v1_' + widget.schoolId;
  String get _settingsKey => 'emis_student_info_card_settings_v1_' + widget.schoolId;

  @override
  void initState() {
    super.initState();
    final seen = <String>{};
    _students = widget.allStudents
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((e) {
          final id = _value(e['id']);
          return id.isNotEmpty && seen.add(id);
        }).toList();
    _restore();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _value(dynamic value) {
    if (value == null || value is Map || value is List) return '';
    final text = value.toString().trim();
    if (text.isEmpty || text.toLowerCase() == 'null' || text == '-') return '';
    return text;
  }

  String _name(Map<String, dynamic> s) {
    final direct = _value(s['fullName'] ?? s['studentName']);
    if (direct.isNotEmpty) return direct;
    return [
      s['name'] ?? s['firstName'],
      s['fatherName'],
      s['grandFatherName'],
      s['surName'],
    ].map(_value).where((v) => v.isNotEmpty).join(' ');
  }

  String _stageOf(Map<String, dynamic> s) =>
      _firstValue([s['studentStage'], s['stageName'], s['stage'], s['stageDisplayName']]);
  String _roomOf(Map<String, dynamic> s) =>
      _firstValue([s['classRoomName'], s['classRoom'], s['classroom'], s['classRoomDisplayName']]);

  List<String> get _stages => (_students.map(_stageOf)
      .where((v) => v.isNotEmpty).toSet().toList()..sort());
  List<String> get _rooms => (_students
      .where((s) => _stage == null || _stageOf(s) == _stage)
      .map(_roomOf).where((v) => v.isNotEmpty).toSet().toList()..sort());

  List<Map<String, dynamic>> get _visible {
    final query = _search.text.trim().toLowerCase();
    return _students.where((s) {
      if (_stage != null && _stageOf(s) != _stage) return false;
      if (_room != null && _roomOf(s) != _room) return false;
      if (query.isEmpty) return true;
      return _name(s).toLowerCase().contains(query) ||
          _value(s['id']).contains(query) ||
          _value(s['nationalIdNumber']).contains(query);
    }).toList();
  }

  List<Map<String, dynamic>> get _sectionStudents => _students.where((s) =>
      (_stage == null || _stageOf(s) == _stage) && (_room == null || _roomOf(s) == _room)).toList();

  List<Map<String, dynamic>> get _selectedStudents {
    final rows = _students
        .where((s) => _selected.contains(_value(s['id'])))
        .toList();
    rows.sort((a, b) => _name(a).compareTo(_name(b)));
    return rows;
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawSettings = prefs.getString(_settingsKey);
      if (rawSettings != null) {
        final settings = jsonDecode(rawSettings);
        if (settings is Map) {
          final fields = settings['fields'];
          if (fields is Map) {
            for (final key in _labels.keys) {
              if (fields[key] is bool) _fields[key] = fields[key] as bool;
            }
          }
          if (['official', 'modern', 'minimal'].contains(settings['template'])) {
            _template = settings['template'].toString();
          }
          if (['navy', 'blue', 'teal', 'purple'].contains(settings['color'])) {
            _color = settings['color'].toString();
          }
        }
      }
      final rawSaved = prefs.getString(_savedIndexKey);
      if (rawSaved != null) {
        final decodedSaved = jsonDecode(rawSaved);
        if (decodedSaved is List) _savedCards = decodedSaved.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      }
      final logo = prefs.getString(_logoKey);
      if (logo != null) {
        final bytes = base64Decode(logo);
        if (img.decodeImage(bytes) != null) _schoolLogo = bytes;
      }
      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('Student information card restore error: $e');
    }
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_settingsKey, jsonEncode({
      'fields': _fields,
      'template': _template,
      'color': _color,
    }));
  }

  Future<void> _pickLogo() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.single;
      Uint8List? bytes = file.bytes;
      if ((bytes == null || bytes.isEmpty) && file.path != null) {
        bytes = await File(file.path!).readAsBytes();
      }
      if (bytes == null || bytes.isEmpty || img.decodeImage(bytes) == null) {
        _message('اختر صورة PNG أو JPG أو JPEG صالحة', true);
        return;
      }
      final decoded = img.decodeImage(bytes)!;
      if (bytes.length > 1000000 || decoded.width > 1200 || decoded.height > 1200) {
        final resized = img.copyResize(
          decoded,
          width: decoded.width >= decoded.height ? 1000 : null,
          height: decoded.height > decoded.width ? 1000 : null,
        );
        final canvas = img.Image(width: resized.width, height: resized.height, numChannels: 3);
        img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
        img.compositeImage(canvas, resized);
        bytes = Uint8List.fromList(img.encodeJpg(canvas, quality: 88));
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_logoKey, base64Encode(bytes));
      if (mounted) setState(() => _schoolLogo = bytes);
      _message('تم حفظ شعار المدرسة على هذا الجهاز');
    } catch (e) {
      _message('تعذر استيراد الشعار: $e', true);
    }
  }

  Future<void> _removeLogo() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_logoKey);
    if (mounted) setState(() => _schoolLogo = null);
  }

  void _message(String message, [bool error = false]) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message, textDirection: TextDirection.rtl),
      backgroundColor: error ? Colors.red.shade800 : Colors.teal.shade700,
    ));
  }

  String _formatDate(dynamic raw) {
    final value = _value(raw);
    if (value.isEmpty) return '';
    final iso = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})').firstMatch(value);
    if (iso != null) return iso.group(1)! + '-' + iso.group(2)!.padLeft(2, '0') + '-' + iso.group(3)!.padLeft(2, '0');
    final dmy = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})').firstMatch(value);
    if (dmy != null) return dmy.group(3)! + '-' + dmy.group(2)!.padLeft(2, '0') + '-' + dmy.group(1)!.padLeft(2, '0');
    return value.split('T').first;
  }

  String _firstValue(List<dynamic> candidates) {
    for (final candidate in candidates) {
      dynamic value = candidate;
      if (value is Map) value = value['displayName'] ?? value['name'] ?? value['text'] ?? value['value'] ?? value['number'];
      final result = _value(value);
      if (result.isNotEmpty && result != '0') return result;
    }
    return '';
  }

  String _genderValue(Map<String, dynamic> s) {
    final raw = _firstValue([s['genderName'], s['genderText'], s['genderDisplayName'], s['studentGender'], s['gender'], s['sex']]).toLowerCase();
    if (['1', 'ذكر', 'male', 'm', 'بنين'].contains(raw)) return 'ذكر';
    if (['2', 'أنثى', 'انثى', 'female', 'f', 'بنات'].contains(raw)) return 'أنثى';
    return raw;
  }

  Future<Map<String, dynamic>> _fetchStudentDetails(String id) async {
    if (_detailsCache.containsKey(id)) return _detailsCache[id]!;
    final response = await http.get(
      Uri.parse('https://emis.moedu.gov.iq/api/student/getstudent/' + Uri.encodeComponent(id)),
      headers: {'Authorization': widget.token, 'Accept': 'application/json'},
    ).timeout(const Duration(seconds: 15));
    if (response.statusCode < 200 || response.statusCode >= 300) throw Exception('HTTP ' + response.statusCode.toString());
    dynamic decoded = jsonDecode(utf8.decode(response.bodyBytes));
    for (var i = 0; i < 3; i++) {
      if (decoded is Map && decoded['data'] != null) { decoded = decoded['data']; continue; }
      if (decoded is Map && decoded['result'] != null) { decoded = decoded['result']; continue; }
      break;
    }
    if (decoded is Map) {
      final details = Map<String, dynamic>.from(decoded);
      _detailsCache[id] = details;
      return details;
    }
    return <String, dynamic>{};
  }

  Future<void> _enrichStudents(List<Map<String, dynamic>> students) async {
    var next = 0;
    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= students.length) return;
        final student = students[index];
        final id = _value(student['id']);
        if (id.isEmpty) continue;
        try {
          final details = await _fetchStudentDetails(id);
          student.addAll(details);
          final prefs = await SharedPreferences.getInstance();
          final phones = jsonDecode(prefs.getString(_phoneCacheKey) ?? '{}');
          final genders = jsonDecode(prefs.getString(_genderCacheKey) ?? '{}');
          final images = jsonDecode(prefs.getString(_imageCacheKey) ?? '{}');
          if (phones is Map && _value(phones[id]).isNotEmpty && _value(student['homePhoneNumber']).isEmpty) student['homePhoneNumber'] = phones[id];
          if (genders is Map && _value(genders[id]).isNotEmpty && _value(student['gender']).isEmpty) student['gender'] = genders[id];
          if (images is Map && _value(images[id]).isNotEmpty && _firstValue([student['imageUrl'], student['avatarUrl'], student['photoUrl'], student['image'], student['photo']]).isEmpty) student['imageUrl'] = images[id];
        } catch (e) { debugPrint('Student card details failed: ' + e.toString()); }
      }
    }
    await Future.wait(List.generate(students.length < 4 ? students.length : 4, (_) => worker()));
  }

  String _parentTripleName(
    Map<String, dynamic> student, {
    required bool father,
  }) {
    final prefix = father ? 'father' : 'mother';
    final nested = student[prefix] is Map
        ? Map<String, dynamic>.from(student[prefix] as Map)
        : <String, dynamic>{};

    // Prefer a complete parent name when the API supplies one. Otherwise
    // assemble the three name parts from the individual EMIS fields.
    final complete = _firstValue([
      student['${prefix}FullName'],
      student['${prefix}ThreeNames'],
      student['${prefix}NameFull'],
      nested['fullName'],
      nested['threeNames'],
    ]);
    if (complete.isNotEmpty) return complete;

    final parts = father
        ? [
            student['fatherName'] ?? nested['name'],
            student['fatherFatherName'] ?? student['fatherGrandFatherName'] ??
                student['fatherSecondName'] ?? nested['fatherName'] ??
                nested['grandFatherName'],
            student['fatherGreatGrandFatherName'] ??
                student['fatherThirdName'] ?? student['fatherSurname'] ??
                student['fatherFamilyName'] ?? nested['greatGrandFatherName'] ??
                nested['surname'],
          ]
        : [
            student['motherName'] ?? nested['name'],
            student['motherFatherName'] ?? student['motherGrandFatherName'] ??
                student['motherSecondName'] ?? nested['fatherName'] ??
                nested['grandFatherName'],
            student['motherGreatGrandFatherName'] ??
                student['motherThirdName'] ?? student['motherSurname'] ??
                student['motherFamilyName'] ?? nested['greatGrandFatherName'] ??
                nested['surname'],
          ];
    final names = <String>[];
    for (final part in parts) {
      final value = _value(part);
      if (value.isNotEmpty && (names.isEmpty || names.last != value)) {
        names.add(value);
      }
    }
    return names.join(' ');
  }

  Map<String, String> _studentValues(Map<String, dynamic> s) {
    final address = s['address'] is Map ? Map<String, dynamic>.from(s['address']) : <String, dynamic>{};
    final addressParts = [
      address['governorateName'] ?? address['governorate'] ?? s['addressGovernorateName'] ?? s['governorateName'],
      address['districtName'] ?? address['district'] ?? s['addressDistrictName'] ?? s['districtName'],
      address['town'] ?? s['town'], address['area'] ?? s['area'],
      address['quarter'] ?? s['quarter'], address['street'] ?? s['street'],
      address['address1'] ?? s['address1'], address['address2'] ?? s['address2'],
    ].map((v) => _firstValue([v])).where((v) => v.isNotEmpty && v != '0').toSet().toList();
    return {
      'name': _name(s), 'photo': '',
      'gender': _genderValue(s),
      'dob': _formatDate(s['dateOfBirth'] ?? s['birthDate']),
      'nationalIdNumber': _firstValue([s['nationalIdNumber'], s['nationalIdentityNumber'], s['nationalId'], s['identityNumber']]),
      'stage': _firstValue([s['studentStage'], s['stageName'], s['stage'], s['stageDisplayName']]),
      'room': _firstValue([s['classRoomName'], s['classRoom'], s['classroom'], s['classRoomDisplayName']]),
      'fatherName': _parentTripleName(s, father: true),
      'motherName': _parentTripleName(s, father: false),
      'mobile': _firstValue([address['mobilePhoneNumber'], s['mobilePhoneNumber'], address['homePhoneNumber'], s['homePhoneNumber'], address['schoolPhoneNumber'], address['phoneNumber'], s['phoneNumber'], s['phone']]),
      'nationality': _firstValue([s['nationalityName'], s['nationality'], s['nationalityDisplayName']]),
      'blood': _firstValue([s['bloodGroupName'], s['bloodGroup'], s['bloodType']]),
      'address': addressParts.join('، '),
    };
  }

  PdfColor get _primary {
    switch (_color) {
      case 'blue': return PdfColor.fromInt(0xFF2563EB);
      case 'teal': return PdfColor.fromInt(0xFF0F766E);
      case 'purple': return PdfColor.fromInt(0xFF6D4BC3);
      default: return PdfColor.fromInt(0xFF172C49);
    }
  }

  Future<Uint8List?> _loadStudentPhoto(Map<String, dynamic> student) async {
    final id = _value(student['id']);
    if (_photoCache.containsKey(id)) return _photoCache[id];
    var url = _firstValue([student['imageUrl'], student['avatarUrl'], student['photoUrl'], student['image'], student['photo']]);
    if (url.isEmpty) {
      final prefs = await SharedPreferences.getInstance();
      final raw = jsonDecode(prefs.getString(_imageCacheKey) ?? '{}');
      if (raw is Map) url = _value(raw[id]);
    }
    if (url.isEmpty) { _photoCache[id] = null; return null; }
    if (url.startsWith('data:image') && url.contains(',')) {
      try {
        final bytes = base64Decode(url.substring(url.indexOf(',') + 1));
        return img.decodeImage(bytes) == null ? null : bytes;
      } catch (_) {
        return null;
      }
    }
    if (!url.startsWith('http')) {
      url = 'https://emis.moedu.gov.iq' + (url.startsWith('/') ? '' : '/') + url;
    }
    try {
      final response = await http.get(Uri.parse(url), headers: {
        'Authorization': widget.token.toLowerCase().startsWith('bearer ')
            ? widget.token
            : 'Bearer ' + widget.token,
      }).timeout(const Duration(seconds: 12));
      final result = response.statusCode == 200 && img.decodeImage(response.bodyBytes) != null ? response.bodyBytes : null;
      _photoCache[id] = result;
      return result;
    } catch (_) {
      _photoCache[id] = null;
      return null;
    }
  }

  Future<Uint8List> _makeCircularPortrait(Uint8List bytes) async {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return bytes;
    final oriented = img.bakeOrientation(decoded);

    Rect? faceBox;
    // ML Kit face detection runs locally on Android/iOS. It locates the face
    // first, then the crop is composed around the complete face rather than
    // using a fixed top-biased square that can cut off the forehead or chin.
    if (Platform.isAndroid || Platform.isIOS) {
      File? tempImage;
      FaceDetector? detector;
      try {
        tempImage = File(
          '${Directory.systemTemp.path}/emis_face_${DateTime.now().microsecondsSinceEpoch}.jpg',
        );
        await tempImage.writeAsBytes(img.encodeJpg(oriented, quality: 94), flush: true);
        detector = FaceDetector(
          options: FaceDetectorOptions(
            performanceMode: FaceDetectorMode.accurate,
            enableLandmarks: true,
            minFaceSize: 0.06,
          ),
        );
        final faces = await detector.processImage(
          InputImage.fromFilePath(tempImage.path),
        );
        if (faces.isNotEmpty) {
          faces.sort((a, b) =>
              (b.boundingBox.width * b.boundingBox.height)
                  .compareTo(a.boundingBox.width * a.boundingBox.height));
          faceBox = faces.first.boundingBox;
        }
      } catch (_) {
        // Fall back to a conservative portrait composition if detection fails.
      } finally {
        await detector?.close();
        if (tempImage != null && await tempImage.exists()) {
          await tempImage.delete();
        }
      }
    }

    final imageWidth = oriented.width.toDouble();
    final imageHeight = oriented.height.toDouble();
    late double cropSide;
    late double centerX;
    late double centerY;
    if (faceBox != null) {
      final faceWidth = faceBox!.width;
      final faceHeight = faceBox!.height;
      // 1.9x the face height leaves breathing room above the hairline,
      // below the chin and around both cheeks inside the circular frame.
      cropSide = (faceHeight * 1.9)
          .clamp(1.0, imageWidth < imageHeight ? imageWidth : imageHeight)
          .toDouble();
      cropSide = (cropSide > faceWidth * 1.65
          ? cropSide
          : faceWidth * 1.65)
          .clamp(1.0, imageWidth < imageHeight ? imageWidth : imageHeight)
          .toDouble();
      centerX = faceBox!.center.dx;
      centerY = faceBox!.center.dy - faceHeight * 0.035;
    } else {
      // Safe fallback for unsupported platforms or photos with no detected face.
      cropSide = imageWidth < imageHeight ? imageWidth : imageHeight;
      centerX = imageWidth / 2;
      centerY = imageHeight * 0.42;
    }

    final maxSide = imageWidth < imageHeight ? imageWidth : imageHeight;
    cropSide = cropSide.clamp(1.0, maxSide).toDouble();
    var cropX = centerX - cropSide / 2;
    var cropY = centerY - cropSide / 2;
    cropX = cropX.clamp(0.0, imageWidth - cropSide).toDouble();
    cropY = cropY.clamp(0.0, imageHeight - cropSide).toDouble();

    final square = img.copyCrop(
      oriented,
      x: cropX.round(),
      y: cropY.round(),
      width: cropSide.round(),
      height: cropSide.round(),
    );
    final resized = img.copyResize(square, width: 600, height: 600);
    final output = img.Image(width: 600, height: 600, numChannels: 4);
    // The PDF renderer used by the app preview can flatten PNG alpha on some
    // paths. Instead of relying on transparent square corners, composite them
    // to the exact solid header ground used behind the portrait in each theme.
    // This guarantees that no grey source-photo corners can leak outside the
    // circular face, in either the preview or the printed PDF.
    final cornerColor = _template == 'minimal'
        ? const [244, 248, 250]
        : (_template == 'official'
            ? const [8, 29, 58]
            : const [7, 83, 83]);
    const center = 299.5;
    const radius = 299.0;
    for (var py = 0; py < 600; py++) {
      for (var px = 0; px < 600; px++) {
        final dx = px - center;
        final dy = py - center;
        final pixel = resized.getPixel(px, py);
        if (dx * dx + dy * dy <= radius * radius) {
          output.setPixelRgba(px, py, pixel.r.toInt(), pixel.g.toInt(),
              pixel.b.toInt(), 255);
        } else {
          output.setPixelRgba(px, py, cornerColor[0], cornerColor[1],
              cornerColor[2], 255);
        }
      }
    }
    return Uint8List.fromList(img.encodePng(output));
  }

  Future<Uint8List> _buildPdf(List<Map<String, dynamic>> students) async {
    await _enrichStudents(students);
    // Cairo has a heavier, modern Arabic sans-serif appearance closer to the supplied design.
    final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo-400.ttf'));
    final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo-700.ttf'));
    final photos = <String, Uint8List?>{};

    if (_fields['photo'] == true) {
      var nextPhoto = 0;
      Future<void> photoWorker() async {
        while (true) {
          final index = nextPhoto++;
          if (index >= students.length) return;
          final student = students[index];
          photos[_value(student['id'])] = await _loadStudentPhoto(student);
        }
      }
      await Future.wait(
        List.generate(students.length < 4 ? students.length : 4, (_) => photoWorker()),
      );
    }

    final document = pw.Document(
      title: 'بطاقات معلومات الطلاب',
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
    );

    String schoolName = _schoolName;
    if (schoolName.isEmpty) {
      for (final student in students) {
        schoolName = _firstValue([
          student['schoolName'],
          student['schoolDisplayName'],
          student['schoolArabicName'],
          student['school_name'],
          student['entityName'],
          student['institutionName'],
          student['school'],
        ]);
        if (schoolName.isNotEmpty) break;
      }
    }
    if (schoolName.isNotEmpty) _schoolName = schoolName;

    final navy = PdfColor.fromInt(0xFF061A3A);
    final deepNavy = PdfColor.fromInt(0xFF09264B);
    final teal = PdfColor.fromInt(0xFF087C68);
    final tealLight = PdfColor.fromInt(0xFFBDE8DF);
    final ink = PdfColor.fromInt(0xFF071A3B);
    final panel = PdfColor.fromInt(0xFFF4F8FA);
    final rowFill = PdfColor.fromInt(0xFFE9EEF3);
    final white = PdfColors.white;
    final pictogramAsset = jsonDecode(
      await rootBundle.loadString('assets/student_card/pictograms.json'),
    ) as Map<String, dynamic>;
    final iconSvgs = Map<String, dynamic>.from(pictogramAsset['icons'] as Map);
    final flagSvgs = Map<String, dynamic>.from(pictogramAsset['flags'] as Map);
    String nationalityFlagCode(String value) {
      final n = value.trim().toLowerCase()
          .replaceAll('أ', 'ا').replaceAll('إ', 'ا').replaceAll('آ', 'ا');
      const aliases = <String, String>{
        'العراق':'iq','عراقي':'iq','iraq':'iq',
        'سوريا':'sy','سوري':'sy','syria':'sy',
        'الاردن':'jo','اردني':'jo','jordan':'jo',
        'فلسطين':'ps','فلسطيني':'ps','palestine':'ps',
        'مصر':'eg','مصري':'eg','egypt':'eg',
        'السعودية':'sa','سعودي':'sa','saudi arabia':'sa',
        'الكويت':'kw','كويتي':'kw','kuwait':'kw',
        'الامارات':'ae','اماراتي':'ae','uae':'ae',
        'قطر':'qa','قطري':'qa','qatar':'qa',
        'البحرين':'bh','بحريني':'bh','bahrain':'bh',
        'عمان':'om','عماني':'om','oman':'om',
        'اليمن':'ye','يمني':'ye','yemen':'ye',
        'لبنان':'lb','لبناني':'lb','lebanon':'lb',
        'ايران':'ir','ايراني':'ir','iran':'ir',
        'تركيا':'tr','تركي':'tr','turkey':'tr','türkiye':'tr',
        'الهند':'in','هندي':'in','india':'in',
        'باكستان':'pk','باكستاني':'pk','pakistan':'pk',
        'بنغلاديش':'bd','بنغلاديشي':'bd','bangladesh':'bd',
        'السودان':'sd','سوداني':'sd','sudan':'sd',
        'الصومال':'so','صومالي':'so','somalia':'so',
        'الفلبين':'ph','فلبيني':'ph','philippines':'ph',
        'المانيا':'de','الماني':'de','germany':'de',
        'فرنسا':'fr','فرنسي':'fr','france':'fr',
        'بريطانيا':'gb','بريطاني':'gb','المملكة المتحدة':'gb','united kingdom':'gb','uk':'gb',
        'الولايات المتحدة':'us','امريكا':'us','امريكي':'us','united states':'us','usa':'us'
      };
      return aliases[n] ?? '';
    }

    for (final student in students) {
      final values = _studentValues(student);
      final photo = photos[_value(student['id'])];
      final circularPhoto = photo == null ? null : await _makeCircularPortrait(photo);
      final visible = _labels.keys.where((key) =>
        key != 'photo' && key != 'name' &&
        _fields[key] == true && (values[key] ?? '').isNotEmpty
      ).toList();
      final name = values['name'] ?? '';
      final nameSize = name.length > 42 ? 19.0 : (name.length > 30 ? 22.0 : 26.0);
      final schoolSize = schoolName.length > 42 ? 11.0 : (schoolName.length > 28 ? 13.0 : 15.0);
      final now = DateTime.now();
      final issueDate = now.day.toString().padLeft(2, '0') + '-' +
          now.month.toString().padLeft(2, '0') + '-' + now.year.toString();

      document.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(0),
        theme: pw.ThemeData.withFont(base: regular, bold: bold),
        build: (_) {
          final rowHeight = (41.0 + (10 - visible.length).clamp(0, 4) * 1.5)
              .clamp(41.0, 47.0).toDouble();
          pw.Widget infoRow(String key) {
            return pw.Container(
              height: rowHeight,
              margin: const pw.EdgeInsets.only(bottom: 0),
              padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: pw.BoxDecoration(
                color: rowFill,
                border: pw.Border.all(color: white, width: 1.3),
                borderRadius: pw.BorderRadius.circular(22),
              ),
              child: pw.Row(
                // Keep the icon first in the row, before the Arabic text.
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Container(
                    width: 37,
                    height: 31,
                    alignment: pw.Alignment.center,
                    decoration: pw.BoxDecoration(
                      color: PdfColor.fromInt(0xFFF9FCFD),
                      border: pw.Border.all(color: PdfColor.fromInt(0xFFD5E7E5), width: 0.8),
                      borderRadius: pw.BorderRadius.circular(18),
                      boxShadow: [pw.BoxShadow(color: PdfColors.grey300, blurRadius: 2)],
                    ),
                    child: pw.SvgImage(
                      svg: key == 'nationality' &&
                              nationalityFlagCode(values['nationality'] ?? '').isNotEmpty
                          ? flagSvgs[nationalityFlagCode(values['nationality'] ?? '')] as String
                          : (iconSvgs[key] ?? iconSvgs['nationality']) as String,
                      fit: pw.BoxFit.contain,
                    ),
                  ),
                  pw.SizedBox(width: 8),
                  pw.Expanded(
                    child: pw.Text(
                      (_labels[key] ?? '') + ': ' + (values[key] ?? ''),
                      textDirection: pw.TextDirection.rtl,
                      textAlign: pw.TextAlign.right,
                      maxLines: 2,
                      style: pw.TextStyle(font: bold, fontSize: 14.5, color: ink),
                    ),
                  ),
                ],
              ),
            );
          }

          return pw.Directionality(
            textDirection: pw.TextDirection.rtl,
            child: pw.Stack(
              children: [
                // Each template has its own page ground, not merely a recolored header.
                pw.Positioned.fill(
                  child: pw.Container(
                    decoration: _template == 'modern'
                        ? pw.BoxDecoration(
                            gradient: pw.LinearGradient(
                              begin: pw.Alignment.topLeft,
                              end: pw.Alignment.bottomRight,
                              colors: [navy, deepNavy, PdfColor.fromInt(0xFF06453F)],
                            ),
                          )
                        : pw.BoxDecoration(
                            color: _template == 'official'
                                ? PdfColor.fromInt(0xFFF4F5F7)
                                : PdfColors.white,
                            border: pw.Border.all(
                              color: _template == 'official'
                                  ? PdfColor.fromInt(0xFFD6B968)
                                  : PdfColor.fromInt(0xFFE6ECEF),
                              width: _template == 'official' ? 3 : 1,
                            ),
                          ),
                  ),
                ),
                // Deep geometric arcs remain behind the content as a subtle frame.
                if (_template == 'modern')
                  pw.Positioned(
                  left: -118, top: 105,
                  child: pw.Container(
                    width: 270, height: 520,
                    decoration: pw.BoxDecoration(
                      border: pw.Border(
                        right: pw.BorderSide(color: PdfColor.fromInt(0x5535C8A5), width: 5),
                      ),
                      borderRadius: pw.BorderRadius.horizontal(
                        right: pw.Radius.elliptical(150, 260),
                      ),
                    ),
                  ),
                ),
                if (_template == 'modern')
                  pw.Positioned(
                  right: -118, top: 105,
                  child: pw.Container(
                    width: 270, height: 520,
                    decoration: pw.BoxDecoration(
                      border: pw.Border(
                        left: pw.BorderSide(color: PdfColor.fromInt(0x5535C8A5), width: 5),
                      ),
                      borderRadius: pw.BorderRadius.horizontal(
                        left: pw.Radius.elliptical(150, 260),
                      ),
                    ),
                  ),
                ),
                // Main light panel with rounded lower corners, like the reference card.
                pw.Positioned(
                  left: 38, right: 38, top: 185, bottom: 52,
                  child: pw.Container(
                    padding: const pw.EdgeInsets.fromLTRB(17, 76, 17, 12),
                    decoration: pw.BoxDecoration(
                      color: panel,
                      borderRadius: const pw.BorderRadius.vertical(
                        top: pw.Radius.circular(28),
                        bottom: pw.Radius.circular(34),
                      ),
                      border: pw.Border.all(
                        color: _template == 'official'
                            ? PdfColor.fromInt(0xFFD6B968)
                            : (_template == 'minimal'
                                ? PdfColor.fromInt(0xFFE2E8F0)
                                : PdfColor.fromInt(0xFFE1F0ED)),
                        width: _template == 'official' ? 2 : 1.2,
                      ),
                    ),
                    child: pw.Column(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                      children: [
                        if (_fields['name'] == true)
                          pw.Container(
                            margin: const pw.EdgeInsets.only(bottom: 13),
                            child: pw.Text(
                              name.isNotEmpty ? name : 'غير متوفر',
                              textAlign: pw.TextAlign.center,
                              style: pw.TextStyle(font: bold, fontSize: nameSize, color: ink),
                            ),
                          ),
                        ...visible.map(infoRow),
                      ],
                    ),
                  ),
                ),
                // Curved school header: a broad emerald/navy dome overlaps
                // the white information panel, with the photo sitting above both.
                if (_template == 'modern')
                  pw.Positioned(
                  left: 0, right: 0, top: 0,
                  child: pw.SvgImage(
                    width: PdfPageFormat.a4.width,
                    height: 274,
                    fit: pw.BoxFit.fill,
                    svg: '''<svg xmlns="http://www.w3.org/2000/svg" width="595" height="274" viewBox="0 0 595 274">
                      <defs>
                        <linearGradient id="headerGrad" x1="0" y1="0" x2="1" y2="1">
                          <stop offset="0" stop-color="#061A3A"/>
                          <stop offset=".48" stop-color="#07354A"/>
                          <stop offset="1" stop-color="#087C68"/>
                        </linearGradient>
                        <linearGradient id="headerGlow" x1="0" y1="0" x2="1" y2="1">
                          <stop offset="0" stop-color="#153D61" stop-opacity=".7"/>
                          <stop offset="1" stop-color="#10A889" stop-opacity=".22"/>
                        </linearGradient>
                      </defs>
                      <path d="M0 0 H595 V112 C530 145 486 188 426 215 C383 235 343 250 297.5 253 C252 250 212 235 169 215 C109 188 65 145 0 112 Z" fill="url(#headerGrad)"/>
                      <path d="M0 0 H595 V38 C492 85 431 151 350 183 C327 192 310 198 297.5 201 C285 198 268 192 245 183 C164 151 103 85 0 38 Z" fill="url(#headerGlow)" opacity=".65"/>
                      <path d="M-12 92 C84 140 135 206 199 232 C237 247 267 255 297.5 258" fill="none" stroke="#48C9AA" stroke-opacity=".45" stroke-width="2"/>
                      <path d="M607 92 C511 140 460 206 396 232 C358 247 328 255 297.5 258" fill="none" stroke="#48C9AA" stroke-opacity=".45" stroke-width="2"/>
                      <path d="M0 0 H595" stroke="#8BE5D2" stroke-opacity=".24" stroke-width="2"/>
                    </svg>''',
                  ),
                ),
                if (_template == 'official')
                  pw.Positioned(
                    left: 0, right: 0, top: 0,
                    child: pw.Container(
                      height: 245,
                      decoration: pw.BoxDecoration(
                        gradient: pw.LinearGradient(
                          begin: pw.Alignment.topLeft,
                          end: pw.Alignment.bottomRight,
                          colors: [navy, deepNavy],
                        ),
                        border: pw.Border(
                          bottom: pw.BorderSide(color: PdfColor.fromInt(0xFFD6B968), width: 4),
                        ),
                      ),
                    ),
                  ),
                if (_template == 'minimal')
                  pw.Positioned(
                    left: 0, right: 0, top: 0,
                    child: pw.Container(
                      height: 235,
                      color: PdfColor.fromInt(0xFFF4F8FA),
                      child: pw.Align(
                        alignment: pw.Alignment.bottomCenter,
                        child: pw.Container(
                          height: 5,
                          color: teal,
                        ),
                      ),
                    ),
                  ),
                pw.Positioned(
                  left: 34, right: 34, top: 8,
                  child: pw.Container(
                    height: 154,
                    child: pw.Column(
                      mainAxisAlignment: pw.MainAxisAlignment.start,
                      children: [
                        if (_schoolLogo != null)
                          pw.Container(
                            width: 64, height: 64,
                            padding: const pw.EdgeInsets.all(3),
                            decoration: pw.BoxDecoration(
                              color: white,
                              border: pw.Border.all(color: PdfColor.fromInt(0xFFD8C77A), width: 2),
                              borderRadius: pw.BorderRadius.circular(32),
                            ),
                            child: pw.ClipOval(
                              child: pw.Image(pw.MemoryImage(_schoolLogo!), fit: pw.BoxFit.contain),
                            ),
                          ),
                        if (schoolName.isNotEmpty)
                          pw.Padding(
                            padding: pw.EdgeInsets.only(top: _schoolLogo != null ? 3 : 28),
                            child: pw.Text(
                              schoolName,
                              textAlign: pw.TextAlign.center,
                              style: pw.TextStyle(font: bold, fontSize: schoolSize, color: _template == 'minimal' ? ink : white),
                            ),
                          ),
                        pw.SizedBox(height: 6),
                        pw.Text(
                          'بطاقة معلومات الطالب',
                          textAlign: pw.TextAlign.center,
                          style: pw.TextStyle(font: bold, fontSize: 24, color: _template == 'minimal' ? ink : white),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_template == 'modern')
                  pw.Positioned(
                    left: 0, right: 0, top: 292,
                    child: pw.SvgImage(
                      width: PdfPageFormat.a4.width,
                      height: 24,
                      fit: pw.BoxFit.fill,
                      svg: '''<svg xmlns="http://www.w3.org/2000/svg" width="595" height="24" viewBox="0 0 595 24">
                        <path d="M-8 0 C72 2 105 12 170 17 C220 22 260 23 297.5 24" fill="none" stroke="#72DCC5" stroke-opacity=".9" stroke-width="3.2" stroke-linecap="round"/>
                        <path d="M-8 0 C72 2 105 12 170 17 C220 22 260 23 297.5 24" fill="none" stroke="#E0FFF7" stroke-opacity=".8" stroke-width=".8" stroke-linecap="round"/>
                        <path d="M-8 8 C72 10 108 18 175 21 C222 23 260 24 297.5 24" fill="none" stroke="#0A3150" stroke-opacity=".9" stroke-width="2.1" stroke-linecap="round"/>
                        <path d="M603 0 C523 2 490 12 425 17 C375 22 335 23 297.5 24" fill="none" stroke="#72DCC5" stroke-opacity=".9" stroke-width="3.2" stroke-linecap="round"/>
                        <path d="M603 0 C523 2 490 12 425 17 C375 22 335 23 297.5 24" fill="none" stroke="#E0FFF7" stroke-opacity=".8" stroke-width=".8" stroke-linecap="round"/>
                        <path d="M603 8 C523 10 487 18 420 21 C373 23 335 24 297.5 24" fill="none" stroke="#0A3150" stroke-opacity=".9" stroke-width="2.1" stroke-linecap="round"/>
                      </svg>''',
                    ),
                  ),
                // The portrait is the topmost layer, cleanly masking the inner wing edges.
                if (_fields['photo'] == true)
                  pw.Positioned(
                    top: 154, left: 0, right: 0,
                    child: pw.Center(
                      child: pw.Container(
                        width: 116, height: 116,
                        padding: const pw.EdgeInsets.all(5),
                        decoration: pw.BoxDecoration(
                          color: white,
                          border: pw.Border.all(color: PdfColor.fromInt(0xFFB9DAD5), width: 3),
                          borderRadius: pw.BorderRadius.circular(60),
                          boxShadow: [pw.BoxShadow(color: PdfColors.grey600, blurRadius: 9, spreadRadius: 1)],
                        ),
                        child: pw.ClipOval(
                          child: circularPhoto != null
                            ? pw.Image(pw.MemoryImage(circularPhoto), fit: pw.BoxFit.contain)
                            : pw.Container(
                                color: PdfColor.fromInt(0xFFE1E9ED),
                                alignment: pw.Alignment.center,
                                child: pw.Text('؟', style: pw.TextStyle(font: bold, fontSize: 34, color: navy)),
                              ),
                        ),
                      ),
                    ),
                  ),
                pw.Positioned(
                  left: 0, right: 0, bottom: 13,
                  child: pw.Text(
                    'تاريخ الإصدار: ' + issueDate,
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(font: regular, fontSize: 11, color: _template == 'minimal' ? ink : PdfColor.fromInt(0xFFDDE9EE)),
                  ),
                ),
              ],
            ),
          );
        },
      ));
    }
    return document.save();
  }

  Future<void> _preview() async {
    if (_selectedStudents.isEmpty) {
      _message('حدد طالباً واحداً على الأقل', true);
      return;
    }
    setState(() => _busy = true);
    try {
      await _enrichStudents(_selectedStudents);
      final missing = <String, int>{};
      if (_fields['photo'] == true) {
        var photoIndex = 0;
        var missingPhotos = 0;
        Future<void> checkPhotoWorker() async {
          while (true) {
            final index = photoIndex++;
            if (index >= _selectedStudents.length) return;
            if (await _loadStudentPhoto(_selectedStudents[index]) == null) missingPhotos++;
          }
        }
        await Future.wait(List.generate(_selectedStudents.length < 4 ? _selectedStudents.length : 4, (_) => checkPhotoWorker()));
        if (missingPhotos > 0) missing['صورة الطالب'] = missingPhotos;
      }
      for (final entry in _labels.entries) {
        if (_fields[entry.key] != true || entry.key == 'photo') continue;
        final count = _selectedStudents.where((student) => _studentValues(student)[entry.key]!.isEmpty).length;
        if (count > 0) missing[entry.value] = count;
      }
      if (missing.isNotEmpty && mounted) {
        final lines = missing.entries.map((e) => e.key + ': ' + e.value.toString() + ' طالب').join('\n');
        final proceed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          title: const Text('تنبيه: توجد بيانات غير متوفرة'),
          content: Text('بعض الحقول المفعّلة لا تحتوي على بيانات لدى بعض الطلاب:\n' + lines + '\n\nيمكنك المتابعة، وستظهر هذه الحقول فقط عندما تتوفر قيمها.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('العودة')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('المتابعة')),
          ],
        ));
        if (proceed != true) return;
      }
      final bytes = await _buildPdf(_selectedStudents);
      if (!mounted) return;
      final saved = await _saveGeneratedPdf(bytes, _selectedStudents.length);
      if (!saved || !mounted) return;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => _StudentCardPdfPreview(
          bytes: bytes,
          fileName: 'EMIS_Student_Information_Cards.pdf',
        ),
      ));
    } catch (e) {
      _message('تعذر إنشاء البطاقات: $e', true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _saveGeneratedPdf(Uint8List bytes, int count) async {
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    final fileName = 'student_cards_' + stamp + '.pdf';
    final savedPath = await EmisFileStorage.saveBytes(
      dialogTitle: 'اختر مكان حفظ بطاقات معلومات الطلاب PDF',
      fileName: fileName,
      bytes: bytes,
    );
    if (savedPath == null || savedPath.trim().isEmpty) {
      _message('تم إلغاء حفظ بطاقات معلومات الطلاب', true);
      return false;
    }
    _savedCards.insert(0, {
      'name': fileName,
      'path': savedPath,
      'count': count,
      'createdAt': DateTime.now().toIso8601String(),
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_savedIndexKey, jsonEncode(_savedCards));
    if (mounted) setState(() {});
    _message('تم حفظ بطاقات معلومات الطلاب في: $savedPath');
    return true;
  }

  Future<void> _deleteSavedCard(Map<String, dynamic> item) async {
    final path = _value(item['path']);
    if (path.isNotEmpty) { final file = File(path); if (await file.exists()) await file.delete(); }
    _savedCards.remove(item);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_savedIndexKey, jsonEncode(_savedCards));
    if (mounted) setState(() {});
  }

  Future<void> _clearSavedCards() async {
    if (_savedCards.isEmpty) { _message('لا توجد بطاقات محفوظة لتنظيفها'); return; }
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('تنظيف البطاقات المحفوظة'),
      content: Text('سيتم حذف جميع ملفات PDF المحفوظة (' + _savedCards.length.toString() + '). هل تريد المتابعة؟'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف الكل')),
      ],
    ));
    if (confirmed != true) return;
    for (final item in List<Map<String, dynamic>>.from(_savedCards)) {
      final path = _value(item['path']);
      if (path.isNotEmpty) { final file = File(path); if (await file.exists()) await file.delete(); }
    }
    _savedCards.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_savedIndexKey, jsonEncode(_savedCards));
    if (mounted) setState(() {});
    _message('تم حذف جميع البطاقات المحفوظة');
  }

  Widget _section(String title, IconData icon, List<Widget> children) =>
      EmisSection(title: title, icon: icon, children: children);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppCore.themeNotifier,
      builder: (context, mode, _) {
        final dark = mode == ThemeMode.dark;
        final rows = _visible;
        final allSelected = rows.isNotEmpty &&
            rows.every((s) => _selected.contains(_value(s['id'])));
        return Directionality(
          textDirection: TextDirection.rtl,
          child: EmisPageScaffold(
            appBar: EmisPageAppBar(icon: Icons.badge_rounded, title: const Text('بطاقة معلومات الطالب'), centerTitle: true),
            backgroundColor: dark ? const Color(0xFF070913) : const Color(0xFFF2F5FA),
            body: ListView(padding: const EdgeInsets.all(14), children: [
              _section('اختيار الطلاب', Icons.groups_2_rounded, [
                TextField(
                  controller: _search,
                  onChanged: (_) => setState(() { _selected.clear(); }),
                  decoration: const InputDecoration(
                    hintText: 'ابحث باسم الطالب أو رقم الهوية',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(child: DropdownButtonFormField<String>(
                    value: _stage,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'الصف'),
                    items: [
                      const DropdownMenuItem<String>(value: null, child: Text('كل الصفوف')),
                      ..._stages.map((v) => DropdownMenuItem(value: v, child: Text(v))),
                    ],
                    onChanged: (v) => setState(() { _stage = v; _room = null; _selected.clear(); }),
                  )),
                  const SizedBox(width: 8),
                  Expanded(child: DropdownButtonFormField<String>(
                    value: _room,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'الشعبة'),
                    items: [
                      const DropdownMenuItem<String>(value: null, child: Text('كل الشعب')),
                      ..._rooms.map((v) => DropdownMenuItem(value: v, child: Text(v))),
                    ],
                    onChanged: (v) => setState(() { _room = v; _selected.clear(); }),
                  )),
                ]),
                Row(children: [
                  Expanded(child: Text('الطلاب المعروضون: ' + rows.length.toString())),
                  TextButton(
                    onPressed: rows.isEmpty ? null : () => setState(() {
                      for (final s in rows) {
                        final id = _value(s['id']);
                        if (allSelected) { _selected.remove(id); } else { _selected.add(id); }
                      }
                    }),
                    child: Text(allSelected ? 'إلغاء تحديد المعروض' : 'تحديد المعروض'),
                  ),
                ]),
                if (_stage != null && _room != null)
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: rows.isEmpty ? null : () => setState(() {
                        final classRows = _sectionStudents;
                        final isAllSelected = classRows.isNotEmpty && classRows.every((s) => _selected.contains(_value(s['id'])));
                        for (final s in classRows) {
                          final id = _value(s['id']);
                          if (isAllSelected) { _selected.remove(id); } else { _selected.add(id); }
                        }
                      }),
                      icon: const Icon(Icons.groups_rounded),
                      label: Text(_sectionStudents.isNotEmpty && _sectionStudents.every((s) => _selected.contains(_value(s['id']))) ? 'إلغاء تحديد جميع طلاب الشعبة' : 'تحديد جميع طلاب الشعبة'),
                    ),
                  ),
                SizedBox(
                  height: 250,
                  child: ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (_, index) {
                      final s = rows[index];
                      final id = _value(s['id']);
                      final subtitle = [_stageOf(s), _roomOf(s)]
                          .where((v) => v.isNotEmpty).join(' • ');
                      return CheckboxListTile(
                        dense: true,
                        value: _selected.contains(id),
                        title: Text(_name(s), maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: subtitle.isEmpty ? null : Text(subtitle),
                        onChanged: (v) => setState(() {
                          if (v == true) { _selected.add(id); } else { _selected.remove(id); }
                        }),
                      );
                    },
                  ),
                ),
                Row(
                  children: [
                    Expanded(child: Text('المحدد: ' + _selected.length.toString(),
                      style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold, color: Colors.teal))),
                    if (_selected.isNotEmpty)
                      TextButton.icon(
                        onPressed: () => setState(() => _selected.clear()),
                        icon: const Icon(Icons.clear_all),
                        label: const Text('مسح التحديد'),
                      ),
                  ],
                ),
              ]),
              _section('الحقول الظاهرة في البطاقة', Icons.checklist_rounded, [
                ..._labels.entries.map((entry) => CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(entry.value),
                  value: _fields[entry.key] ?? true,
                  onChanged: (v) => setState(() {
                    _fields[entry.key] = v ?? false;
                    _saveSettings();
                  }),
                )),
              ]),
              _section('إدارة البطاقات المحفوظة', Icons.folder_delete_outlined, [
                Row(children: [
                  Expanded(child: Text('ملفات PDF المحفوظة: ' + _savedCards.length.toString())),
                  TextButton.icon(onPressed: _savedCards.isEmpty ? null : _clearSavedCards, icon: const Icon(Icons.delete_sweep), label: const Text('تنظيف الكل')),
                ]),
                ..._savedCards.map((item) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.picture_as_pdf, color: Colors.red),
                  title: Text(_value(item['name']), maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(_value(item['createdAt']).replaceFirst('T', ' ')),
                  trailing: IconButton(onPressed: () => _deleteSavedCard(item), icon: const Icon(Icons.delete_outline, color: Colors.red)),
                )),
              ]),
              _section('التصميم والشعار', Icons.palette_outlined, [
                DropdownButtonFormField<String>(
                  value: _template,
                  decoration: const InputDecoration(labelText: 'القالب'),
                  items: const [
                    DropdownMenuItem(value: 'official', child: Text('رسمي')),
                    DropdownMenuItem(value: 'modern', child: Text('عصري')),
                    DropdownMenuItem(value: 'minimal', child: Text('بسيط')),
                  ],
                  onChanged: (v) { if (v != null) setState(() { _template = v; _saveSettings(); }); },
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: _color,
                  decoration: const InputDecoration(labelText: 'اللون الأساسي'),
                  items: const [
                    DropdownMenuItem(value: 'navy', child: Text('كحلي')),
                    DropdownMenuItem(value: 'blue', child: Text('أزرق')),
                    DropdownMenuItem(value: 'teal', child: Text('أخضر مزرق')),
                    DropdownMenuItem(value: 'purple', child: Text('بنفسجي')),
                  ],
                  onChanged: (v) { if (v != null) setState(() { _color = v; _saveSettings(); }); },
                ),
                const SizedBox(height: 10),
                if (_schoolLogo != null)
                  Row(children: [
                    Image.memory(_schoolLogo!, width: 64, height: 64, fit: BoxFit.contain),
                    const SizedBox(width: 10),
                    const Expanded(child: Text('شعار المدرسة المحفوظ على الجهاز')),
                    IconButton(onPressed: _removeLogo, icon: const Icon(Icons.delete_outline)),
                  ]),
                OutlinedButton.icon(
                  onPressed: _pickLogo,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('استيراد شعار المدرسة من الجهاز'),
                ),
                const Text('يدعم PNG وJPG وJPEG، ويُحفظ الشعار محلياً لهذه المدرسة.',
                    style: TextStyle(fontFamily: 'Cairo', fontSize: 12, fontWeight: FontWeight.w700)),
              ]),
              FilledButton.icon(
                onPressed: _busy ? null : _preview,
                icon: _busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.picture_as_pdf_rounded),
                label: Text(_busy ? 'جارٍ إنشاء البطاقات...' : 'معاينة وطباعة / مشاركة PDF'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              ),
              const SizedBox(height: 8),
              Text('كل طالب في صفحة A4 مستقلة. الإعدادات والشعار محفوظان على هذا الجهاز.',
                  textAlign: TextAlign.center, style: TextStyle(fontFamily: 'Cairo', color: EmisDesign.muted(Theme.of(context).brightness == Brightness.dark), fontSize: 12, fontWeight: FontWeight.w700)),
            ]),
          ),
        );
      },
    );
  }
}

class _StudentCardPdfPreview extends StatelessWidget {
  final Uint8List bytes;
  final String fileName;
  const _StudentCardPdfPreview({required this.bytes, required this.fileName});

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: EmisPageScaffold(
        appBar: EmisPageAppBar(icon: Icons.badge_rounded, title: const Text('معاينة بطاقات الطلاب')),
        body: PdfPreview(
          build: (_) async => bytes,
          pdfFileName: fileName,
          canChangePageFormat: false,
          canChangeOrientation: false,
          allowPrinting: true,
          allowSharing: true,
          canDebug: false,
        ),
      ),
    );
  }
}
