import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:google_mlkit_selfie_segmentation/google_mlkit_selfie_segmentation.dart';
import 'package:image/image.dart' as img;
import 'emis_http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_core.dart';
import 'emis_photo_verification.dart';
import 'emis_photo_scanner.dart';
import 'emis_photo_scan_dialog.dart';
import 'emis_appointment_date.dart';

class BatchTeacherPhotosScreen extends StatefulWidget {
  final String token;
  final String schoolId;
  final List<dynamic> allTeachers;

  const BatchTeacherPhotosScreen({
    super.key,
    required this.token,
    required this.schoolId,
    required this.allTeachers,
  });

  @override
  State<BatchTeacherPhotosScreen> createState() => _BatchTeacherPhotosScreenState();
}

class _BatchTeacherPhotosScreenState extends State<BatchTeacherPhotosScreen>
    with SingleTickerProviderStateMixin {
  List<Map<String, dynamic>> _allTeachersRaw = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _teachers = <Map<String, dynamic>>[];
  int _currentIndex = 0;
  final Set<String> _photographed = <String>{};
  final Set<String> _skipped = <String>{};
  final Set<String> _notPhotographed = <String>{};
  File? _currentImage;
  bool _saving = false;
  bool _restoringSession = false;
  bool _scanBusy = false, _scanReady = false, _onlyMissingPhotosMode = false;
  int _scanDone = 0;
  final Set<String> _verifiedPhotoIds = {};
  bool _processing = false;
  bool _backgroundRemovedForCurrentImage = false;
  SelfieSegmenter? _segmenter;

  late final AnimationController _ambientController;

  String _teacherId(Map<String, dynamic> teacher) =>
      teacher['id']?.toString() ?? '';

  String _teacherName(Map<String, dynamic> teacher) {
    final direct = teacher['employeeFullName'] ?? teacher['fullName'];
    if (direct != null && direct.toString().trim().isNotEmpty) {
      return direct.toString().trim();
    }
    final parts = [
      teacher['name'],
      teacher['fatherName'],
      teacher['grandFatherName'],
      teacher['surName'],
    ]
        .map((e) => e?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .toList();
    return parts.isEmpty ? 'بدون اسم' : parts.join(' ');
  }

  String get _sessionKey =>
      'batch_teacher_photo_session_${widget.schoolId}';

  @override
  void initState() {
    super.initState();
    _ambientController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..repeat();

    _allTeachersRaw = widget.allTeachers
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    _allTeachersRaw = uniquePhotoRecords(_allTeachersRaw, _teacherId);
    
    _teachers = List.from(_allTeachersRaw);
    _checkTeachersMissingPhotosOnInit();
  }

  Future<void> _checkTeachersMissingPhotosOnInit() async {
    if (!mounted || _scanBusy || _saving || _processing || _allTeachersRaw.isEmpty) return;
    setState((){
      _scanBusy=true;_scanReady=false;_scanDone=0;_verifiedPhotoIds.clear();
      _photographed.clear();_skipped.clear();_notPhotographed.clear();
      _teachers=List.of(_allTeachersRaw);_currentIndex=_teachers.length;
    });
    final scanner=EmisPhotoScanner(token:widget.token,student:false,expectedTeacher:true);
    String? choice;
    try{
      await AppCore.initPreferences();
      final paced=AppCore.prefs.getBool('fast_processing_queue_enabled')??true;
      final results=await scanner.scan(_allTeachersRaw.map(_teacherId).toList(),
        roster:_allTeachersRaw,
        concurrency:paced?3:8,paced:paced,cancelled:()=>!mounted,
        onProgress:(done,total){if(mounted)setState(()=>_scanDone=done);});
      if(!mounted)return;
      final missing=<String>{};
      final unknown=<String>[];
      for(var i=0;i<results.length;i++){
        final row=_allTeachersRaw[i],result=results[i],id=_teacherId(row);
        if(result.status==PhotoScanStatus.valid){
          _verifiedPhotoIds.add(id);row['imageUrl']=result.url;
        }else if(result.status==PhotoScanStatus.missing){
          missing.add(id);
          // Preserve original roster links for future verification.
        }else{unknown.add('${_teacherName(row)} — ${result.reason}');}
      }
      final prefs=await SharedPreferences.getInstance();
      if(!mounted)return;
      choice=await showEmisPhotoScanResult(context,title:'نتيجة فحص سجلات المعلمين',
        scope:'المعلمين',valid:_verifiedPhotoIds.length,missing:missing.length,unknownNames:unknown,
        canResume:prefs.containsKey(_sessionKey));
      if(!mounted||unknown.isNotEmpty||choice==null||choice=='cancel'||choice=='retry')return;
      if(choice=='resume'){
        final raw=prefs.getString(_sessionKey);
        final saved=raw==null?null:jsonDecode(raw);
        _onlyMissingPhotosMode=saved is Map&&saved['onlyMissingPhotosMode']==true;
        _teachers=_onlyMissingPhotosMode?_allTeachersRaw.where((r)=>missing.contains(_teacherId(r))).toList():List.of(_allTeachersRaw);
        await _restoreSession();
        if(!mounted)return;
        _photographed.retainAll(_verifiedPhotoIds);
        _skipped.removeAll(_photographed);
        _notPhotographed.removeAll(_photographed);
      }else{
        _onlyMissingPhotosMode=choice=='missing_only';
        _teachers=_onlyMissingPhotosMode?_allTeachersRaw.where((r)=>missing.contains(_teacherId(r))).toList():List.of(_allTeachersRaw);
      }
      setState((){
        _scanReady=true;_currentImage=null;_backgroundRemovedForCurrentImage=false;
        _currentIndex=_firstPendingIndex();
      });
      await _persistSession();
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('تعذر إكمال الفحص. أعد المحاولة قبل التصوير.')));
    }finally{
      scanner.close();
      if(mounted)setState(()=>_scanBusy=false);
      if(mounted&&choice=='retry')await _checkTeachersMissingPhotosOnInit();
    }
  }

  Future<void> _initializeSegmenter() async {
    _segmenter ??= SelfieSegmenter(
      mode: SegmenterMode.single,
      enableRawSizeMask: false,
    );
  }

  Future<File> _removeBackground(File imageFile) async {
    // ML Kit Selfie Segmentation is supported on Android and iOS, not Windows.
    // Keep the mobile implementation unchanged and prevent unsupported calls on desktop.
    if (Platform.isWindows) {
      throw UnsupportedError('إزالة الخلفية متاحة على Android و iOS فقط');
    }
    await _initializeSegmenter();
    final segmenter = _segmenter;
    if (segmenter == null) throw Exception('تعذر تهيئة أداة إزالة الخلفية');

    final bytes = await imageFile.readAsBytes();
    var source = img.decodeImage(bytes);
    if (source == null) throw Exception('تعذر قراءة الصورة');
    source = img.bakeOrientation(source);

    const maxDimension = 512;
    if (source.width > maxDimension || source.height > maxDimension) {
      source = img.copyResize(
        source,
        width: source.width >= source.height ? maxDimension : null,
        height: source.height > source.width ? maxDimension : null,
        interpolation: img.Interpolation.linear,
      );
    }

    final inputFile = File(
      '${imageFile.path}_teacher_seg_${DateTime.now().millisecondsSinceEpoch}.jpg',
    );
    await inputFile.writeAsBytes(img.encodeJpg(source, quality: 90), flush: true);
    try {
      final mask = await segmenter.processImage(InputImage.fromFilePath(inputFile.path));
      if (mask == null || mask.width <= 0 || mask.height <= 0 || mask.confidences.isEmpty) {
        throw Exception('لم يتم الحصول على قناع صالح للشخص');
      }
      if (mask.width != source.width || mask.height != source.height) {
        throw Exception('أبعاد قناع إزالة الخلفية غير متطابقة');
      }

      final result = img.Image(width: source.width, height: source.height, numChannels: 4);
      final count = source.width * source.height;
      if (mask.confidences.length < count) throw Exception('بيانات القناع غير مكتملة');
      for (var y = 0; y < source.height; y++) {
        for (var x = 0; x < source.width; x++) {
          final index = y * source.width + x;
          final confidence = mask.confidences[index].clamp(0.0, 1.0);
          final alpha = ((confidence - 0.35) / 0.40 * 255.0).round().clamp(0, 255);
          final pixel = source.getPixel(x, y);
          result.setPixelRgba(x, y, pixel.r, pixel.g, pixel.b, alpha);
        }
      }
      final output = File(
        '${imageFile.path}_teacher_nobg_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await output.writeAsBytes(img.encodePng(result, level: 6), flush: true);
      return output;
    } finally {
      try {
        if (await inputFile.exists()) await inputFile.delete();
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _ambientController.dispose();
    _segmenter?.close();
    super.dispose();
  }

  Future<void> _persistSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _sessionKey,
        jsonEncode({
          'photographed': _photographed.toList(),
          'skipped': _skipped.toList(),
          'notPhotographed': _notPhotographed.toList(),
          'currentIndex': _currentIndex,
          'onlyMissingPhotosMode': _onlyMissingPhotosMode,
          'updatedAt': DateTime.now().toIso8601String(),
        }),
      );
    } catch (e) {
      debugPrint('Persist teacher batch session error: $e');
    }
  }

  Future<void> _restoreSession() async {
    _restoringSession = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_sessionKey);
      if (raw != null && raw.isNotEmpty) {
        final data = jsonDecode(raw);
        final validIds = _teachers.map(_teacherId).toSet();
        if (data is Map) {
          _photographed.addAll(
            (data['photographed'] as List? ?? const [])
                .map((e) => '$e')
                .where(validIds.contains),
          );
          _skipped.addAll(
            (data['skipped'] as List? ?? const [])
                .map((e) => '$e')
                .where(validIds.contains),
          );
          _notPhotographed.addAll(
            (data['notPhotographed'] as List? ?? const [])
                .map((e) => '$e')
                .where(validIds.contains),
          );
          _notPhotographed.addAll(_skipped);
        }
      }
      _currentIndex = _firstPendingIndex();
    } catch (e) {
      debugPrint('Restore teacher batch session error: $e');
      _currentIndex = _firstPendingIndex();
    } finally {
      _restoringSession = false;
      if (mounted) setState(() {});
    }
  }

  int _firstPendingIndex() {
    for (var i = 0; i < _teachers.length; i++) {
      final id = _teacherId(_teachers[i]);
      if (!_photographed.contains(id) && !_skipped.contains(id)) return i;
    }
    return _teachers.length;
  }

  Map<String, dynamic>? get _currentTeacher =>
      _scanReady && _teachers.isNotEmpty && _currentIndex < _teachers.length
          ? _teachers[_currentIndex]
          : null;

  Future<void> _pickImage(ImageSource source) async {
    if (_currentTeacher == null || _saving) return;
    try {
      String? imagePath;
      if (Platform.isWindows) {
        // Windows has no camera implementation for image_picker. Use the native
        // file picker for image selection instead.
        if (source == ImageSource.camera) return;
        final result = await FilePicker.platform.pickFiles(
          type: FileType.image,
          allowMultiple: false,
          withData: false,
        );
        if (result == null || result.files.isEmpty) return;
        imagePath = result.files.single.path;
      } else {
        final picked = await ImagePicker().pickImage(
          source: source,
          imageQuality: 90,
          maxWidth: 2500,
          maxHeight: 2500,
        );
        imagePath = picked?.path;
      }
      if (imagePath == null || imagePath.isEmpty || !mounted) return;
      setState(() {
        _currentImage = File(imagePath!);
        _backgroundRemovedForCurrentImage = false;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تعذر اختيار صورة المعلم: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _removeBackgroundFromCurrentImage() async {
    final image = _currentImage;
    if (image == null || _processing || _saving || _backgroundRemovedForCurrentImage) return;
    setState(() => _processing = true);
    try {
      final processed = await _removeBackground(image);
      if (!mounted) return;
      setState(() {
        _currentImage = processed;
        _backgroundRemovedForCurrentImage = true;
        _processing = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تمت إزالة الخلفية من صورة المعلم')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _processing = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إزالة الخلفية: $e'), backgroundColor: Colors.red));
    }
  }

  Future<void> _showPreview() async {
    final image = _currentImage;
    if (image == null) return;
    File currentImage = image;
    bool processing = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('معاينة صورة المعلم', textAlign: TextAlign.center),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: 280,
                width: double.infinity,
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: InteractiveViewer(
                    minScale: 0.5,
                    maxScale: 5,
                    boundaryMargin: const EdgeInsets.all(30),
                    child: Image.file(currentImage, fit: BoxFit.contain),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const Text('قرّب الصورة وحركها لمراجعتها قبل الحفظ', style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold, color: Colors.grey, fontSize: 12), textAlign: TextAlign.center),
              const SizedBox(height: 12),
              if (!Platform.isWindows)
                SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: processing || _backgroundRemovedForCurrentImage
                      ? null
                      : () async {
                          setDialogState(() => processing = true);
                          try {
                            final processed = await _removeBackground(currentImage);
                            if (!mounted) return;
                            currentImage = processed;
                            _backgroundRemovedForCurrentImage = true;
                            setDialogState(() => processing = false);
                          } catch (e) {
                            if (!mounted) return;
                            setDialogState(() => processing = false);
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إزالة الخلفية: $e'), backgroundColor: Colors.red));
                          }
                        },
                  icon: processing ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_fix_high),
                  label: Text(processing ? 'جاري إزالة الخلفية...' : 'إزالة الخلفية'),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: processing ? null : () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: processing
                  ? null
                  : () {
                      setState(() => _currentImage = currentImage);
                      Navigator.pop(dialogContext);
                    },
              style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
              child: const Text('اعتماد', style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold, color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  Future<Map<String, dynamic>> _fetchFullTeacher(String id) async {
    final response = await http.get(
      Uri.parse('https://emis.moedu.gov.iq/api/employee/getemployee/$id'),
      headers: {'Authorization': widget.token, 'Accept': 'application/json'},
    );
    final body = utf8.decode(response.bodyBytes);
    if (response.statusCode != 200) {
      throw Exception('تعذر جلب بيانات المعلم الكاملة (${response.statusCode})');
    }
    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic>) {
      final data = decoded['data'];
      if (data is Map) return Map<String, dynamic>.from(data);
      return Map<String, dynamic>.from(decoded);
    }
    throw Exception('استجابة بيانات المعلم غير صالحة');
  }

  Future<String?> _uploadImage(File imageFile) async {
    final request = http.MultipartRequest(
      'POST',
      Uri.parse('https://emis.moedu.gov.iq/api/employee/uploadimage'),
    );
    request.headers['Authorization'] = widget.token;
    request.headers['Accept'] = 'application/json';
    request.files.add(
      await http.MultipartFile.fromPath(
        'image',
        imageFile.path,
        filename: imageFile.path.toLowerCase().endsWith('.png')
            ? 'teacher_${DateTime.now().microsecondsSinceEpoch}.png'
            : 'teacher_${DateTime.now().microsecondsSinceEpoch}.jpg',
      ),
    );
    final response = await request.send();
    final body = await response.stream.bytesToString();
    if (response.statusCode != 200) {
      throw Exception('فشل رفع الصورة (${response.statusCode})');
    }
    final decoded = jsonDecode(body);
    if (decoded is Map) {
      for (final source in [decoded, decoded['data']]) {
        if (source is! Map) continue;
        for (final key in ['imageUrl', 'url', 'fileUrl', 'path']) {
          final value = source[key]?.toString().trim() ?? '';
          if (value.isNotEmpty) return value;
        }
      }
      if (decoded['data'] is String) return decoded['data'] as String;
    }
    if (decoded is String && decoded.trim().isNotEmpty) return decoded;
    throw Exception('لم يرجع خادم EMIS رابط الصورة');
  }

  Map<String, dynamic> _buildEmployeePayload(
    Map<String, dynamic> old,
    String imageUrl,
  ) {
    final identification = old['identification'] is Map
        ? Map<String, dynamic>.from(old['identification'])
        : <String, dynamic>{};
    final address = old['address'] is Map
        ? Map<String, dynamic>.from(old['address'])
        : <String, dynamic>{};
    final employment = old['employmentRecord'] is Map
        ? Map<String, dynamic>.from(old['employmentRecord'])
        : <String, dynamic>{};

    final positions = employment['employmentPositions'];
    final currentPosition = old['currentEmploymentPosition'] ??
        (positions is List &&
                positions.isNotEmpty &&
                positions.first is Map
            ? positions.first['position']
            : null);

    final status = old['status'];
    final statusString = status == null ? '' : '$status'.trim();
    final positionString = currentPosition == null
        ? ''
        : '$currentPosition'.trim();

    return <String, dynamic>{
      'Id': old['id'],
      'EmployeeIdNumber': old['employeeIdNumber'] ?? '',
      'FamilyNumber': _nullable(old['familyNumber']),
      'IsTeacher': old['isTeacher'] ?? true,
      'EmploymentType': old['employmentType'] ?? '',
      'EmployeeCategory': old['employeeCategory'] ?? '',
      'Classification': old['classification'] ?? '',
      'JobDesignation': _nullable(old['jobDesignation']),
      'EmploymentGrade': _nullable(old['employmentGrade']),
      'WeeklyTeachingQuota': old['weeklyTeachingQuota'],
      'DateOfStartWorking': emisAppointmentDate(old),
      'EducationLevel': _nullable(old['educationLevel']),
      'GraduationYear': _dateOnlyOrNull(old['graduationYear']),
      'UniversityName': _nullable(old['universityName']),
      'Specialization': _nullable(old['specialization']),
      'Name': old['name'] ?? '',
      'FatherName': old['fatherName'] ?? '',
      'GrandFatherName': old['grandFatherName'] ?? '',
      'FathersGrandFatherName': old['fathersGrandFatherName'] ?? '',
      'SurName': old['surName'] ?? '',
      'MotherName': old['motherName'] ?? '',
      'MothersFatherName': old['mothersFatherName'] ?? '',
      'MothersGrandFatherName': old['mothersGrandFatherName'] ?? '',
      'ImageUrl': imageUrl,
      'DateOfBirth': _dateOnlyOrNull(old['dateOfBirth']),
      'Gender': _intOrNull(old['gender']),
      'Nationality': old['nationality'] ?? '',
      'CountryOfBirth': old['countryOfBirth'] ?? '',
      'HomeTown': old['homeTown'] ?? '',
      'IdentificationId': old['identificationId'] ?? 0,
      'Identification': {
        'IdNumber': identification['idNumber'] ?? '',
        'IssuingCountry': identification['issuingCountry'] ?? '',
        'IdType': _intOrNull(identification['idType']),
        'issuingDate': identification['issuingDate'],
        'NameOfDocument': identification['nameOfDocument'],
        'RecordNumber': identification['recordNumber'],
        'PageNumber': identification['pageNumber'],
        'Issuer': identification['issuer'],
      },
      'FatherIdentificationId': old['fatherIdentificationId'],
      'FatherIdentification': old['fatherIdentification'] is Map
          ? old['fatherIdentification']
          : {
              'IdNumber': '',
              'IssuingCountry': 'العراق',
              'IdType': 0,
              'issuingDate': null,
            },
      'MotherTongue': old['motherTongue'] ?? '',
      'MaritalStatus': old['maritalStatus'] ?? '',
      'BloodGroup': old['bloodGroup'] ?? '',
      'Religion': old['religion'] ?? '',
      'HomePhoneNumber': _nullable(old['homePhoneNumber']),
      'Status': _intOrNull(old['status']),
      'Notes': old['notes'] ?? '',
      'SpecialNeedsInformation': _nullable(old['specialNeedsInformation']),
      'EmergencyContactName': _nullable(old['emergencyContactName']),
      'EmergencyContactRelationship':
          _nullable(old['emergencyContactRelationship']),
      'EmergencyContactPhoneNumber':
          _nullable(old['emergencyContactPhoneNumber']),
      'Address': {
        'AddressType': 1,
        'Town': address['town'] ?? '',
        'Area': address['area'] ?? '',
        'Quarter': address['quarter'] ?? '',
        'Street': address['street'] ?? '',
        'ClosestLocation': address['closestLocation'] ?? '',
        'countryStructureId': address['countryStructureId'],
        'Latitude': '${address['latitude'] ?? 0}',
        'Longitude': '${address['longitude'] ?? 0}',
        'ApartmentNumber': address['apartmentNumber'] ?? '',
        'BuildingNumber': address['buildingNumber'] ?? '',
        'Address1': address['address1'] ?? '',
        'Address2': address['address2'] ?? '',
        'SchoolPhoneNumber': address['schoolPhoneNumber'] ?? '',
        'MobilePhoneNumber': address['mobilePhoneNumber'] ?? '',
        'Email': address['email'] ?? '',
        'Fax': address['fax'] ?? '',
        'Website': address['website'] ?? '',
      },
      'AgeExceptionReason': old['ageExceptionReason'],
      'AgeExceptionAttachmentUrl': old['ageExceptionAttachmentUrl'],
      'ageExceptionAttachment': null,
      'InitiateDate': emisAppointmentDate(old),
      'EmploymentStatuses': old['employmentStatuses'] ?? old['EmploymentStatuses'] ??
          employment['employmentStatuses'] ?? employment['EmploymentStatuses'] ?? [
          {
            'StatusType': statusString,
            'DisEngagementDate': null,
            'MinistryOfficialDocumentNumber': null,
            'Reason': null,
            'CurrentBelongToEntityId': int.tryParse(widget.schoolId),
          }
        ],
        'EmploymentPositions': old['employmentPositions'] ?? old['EmploymentPositions'] ??
            employment['employmentPositions'] ?? employment['EmploymentPositions'] ?? [
          {
            'Position': positionString,
            'InitiateDate': emisAppointmentDate(old) ?? '',
          }
        ],
        'IsCurrentlyActive': old['isCurrentlyActive'] ?? employment['isCurrentlyActive'] ?? true,
        'CurrentBelongToEntityId': old['currentBelongToEntityId'] ?? int.tryParse(widget.schoolId),
        'CurrentEmploymentPosition': old['currentEmploymentPosition'] ?? positionString,
        'CurrentPosition': old['currentPosition'] ?? positionString,
    };
  }

  dynamic _nullable(dynamic value) {
    if (value == null) return null;
    final s = '$value'.trim();
    return s.isEmpty ? null : value;
  }

  String? _dateOnlyOrNull(dynamic value) {
    if (value == null) return null;
    final s = '$value'.trim();
    if (s.isEmpty) return null;
    return s.length >= 10 ? s.substring(0, 10) : s;
  }

  int? _intOrNull(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    return int.tryParse('$value'.trim());
  }

  Future<bool> _saveCurrentTeacher() async {
    final teacher = _currentTeacher;
    final image = _currentImage;
    if (teacher == null || image == null || _saving) return false;
    final id = _teacherId(teacher);
    if (id.isEmpty) return false;

    setState(() => _saving = true);
    try {
      final fullTeacher = await _fetchFullTeacher(id);
      final imageUrl = await _uploadImage(image);
      if (imageUrl == null || imageUrl.isEmpty) {
        throw Exception('تعذر رفع صورة المعلم');
      }

      final payload = _buildEmployeePayload(fullTeacher, imageUrl);

      final response = await http.put(
        Uri.parse('https://emis.moedu.gov.iq/api/employee/updateemployee'),
        headers: {
          'Authorization': widget.token,
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(payload),
      );

      final body = utf8.decode(response.bodyBytes);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        var details = body.trim();
        if (details.length > 1200) details = details.substring(0, 1200);
        throw Exception(
          details.isEmpty
              ? 'فشل حفظ بيانات المعلم (${response.statusCode})'
              : 'فشل حفظ بيانات المعلم (${response.statusCode}): $details',
        );
      }

      await verifyEmisPhoto(token: widget.token, recordId: id, student: false, uploadedUrl: imageUrl);
      teacher['imageUrl'] = imageUrl;
      final originalIndex = widget.allTeachers.indexWhere(
        (e) => e is Map && e['id']?.toString() == id,
      );
      if (originalIndex >= 0 && widget.allTeachers[originalIndex] is Map) {
        widget.allTeachers[originalIndex]['imageUrl'] = imageUrl;
      }

      _photographed.add(id);
      _skipped.remove(id);
      _notPhotographed.remove(id);
      await _persistSession();
      return true;
    } catch (e) {
      _notPhotographed.add(id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('فشل حفظ صورة المعلم: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
      await _persistSession();
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _nextTeacher() async {
    if (_currentTeacher == null || _currentImage == null || _saving) return;
    final saved = await _saveCurrentTeacher();
    if (!saved || !mounted) return;
    final last = _currentIndex == _teachers.length - 1;
    setState(() {
      _currentImage = null;
      _backgroundRemovedForCurrentImage = false;
      _currentIndex = last ? _teachers.length : _currentIndex + 1;
    });
  }

  void _previousTeacher() {
    if (_currentIndex <= 0 || _saving || _teachers.isEmpty) return;
    setState(() {
      _currentIndex--;
      _currentImage = null;
      _backgroundRemovedForCurrentImage = false;
    });
  }

  Future<void> _skipCurrentTeacher() async {
    final teacher = _currentTeacher;
    if (teacher == null || _saving) return;
    final id = _teacherId(teacher);
    if (id.isEmpty) return;
    final last = _currentIndex == _teachers.length - 1;
    setState(() {
      _photographed.remove(id);
      _skipped.add(id);
      _notPhotographed.add(id);
      _currentImage = null;
      _backgroundRemovedForCurrentImage = false;
      _currentIndex = last ? _teachers.length : _currentIndex + 1;
    });
    await _persistSession();
  }

  Future<void> _showReport() async {
    final photographed = _teachers.where((t) => _photographed.contains(_teacherId(t))).toList();
    final skipped = _teachers.where((t) => _skipped.contains(_teacherId(t))).toList();
    final pending = _teachers.where((t) {
      final id = _teacherId(t);
      return !_photographed.contains(id) && !_skipped.contains(id);
    }).toList();
    final isDark = AppCore.themeNotifier.value == ThemeMode.dark;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: isDark ? const Color(0xFF141829) : const Color(0xFFFFFFFF),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(
              color: const Color(0xFFA855F7).withOpacity(0.45),
              width: 1.5,
            ),
          ),
          title: Text(
            'تقرير جلسة تصوير المعلمين',
            style: TextStyle(fontFamily: 'Cairo', 
              color: isDark ? Colors.white : const Color(0xFF0F172A),
              fontWeight: FontWeight.w900,
            ),
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _reportRow('تم التصوير', photographed.length, const Color(0xFF10B981)),
                  _reportRow('متجاهل', skipped.length, const Color(0xFFF59E0B)),
                  _reportRow('لم يُصوّر بعد', pending.length, const Color(0xFFEF4444)),
                  const Divider(),
                  if (skipped.isNotEmpty) ...[
                    const Text('المتجاهلون', style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900)),
                    ...skipped.map((t) => ListTile(dense: true, title: Text(_teacherName(t), style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700, color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569))))),
                  ],
                  if (pending.isNotEmpty) ...[
                    const Text('المتبقون', style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900)),
                    ...pending.map((t) => ListTile(dense: true, title: Text(_teacherName(t), style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700, color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569))))),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(
                'إغلاق',
                style: TextStyle(fontFamily: 'Cairo', 
                  color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _reportRow(String title, int count, Color color) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(backgroundColor: color.withOpacity(0.12), child: Text('$count', style: TextStyle(fontFamily: 'Cairo', color: color, fontWeight: FontWeight.w900))),
      title: Text(title, style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800)),
    );
  }

  Widget _counter(String title, String value, Color color) {
    return Column(
      children: [
        Text(value, style: TextStyle(fontFamily: 'Cairo', fontSize: 21, fontWeight: FontWeight.w900, color: color)),
        const SizedBox(height: 3),
        Text(title, style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700, color: Colors.grey, fontSize: 11.5)),
      ],
    );
  }

  Widget _buildAmbientGlow({required Color color, required double size}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [color, color.withOpacity(0.0)],
        ),
      ),
    );
  }

  Widget _buildTopHeader(bool isDark) {
    const purpleNeon = Color(0xFFA855F7);
    const goldNeon = Color(0xFFF59E0B);

    return AnimatedBuilder(
      animation: _ambientController,
      builder: (context, _) {
        final pulse = 0.5 + 0.5 * math.sin(_ambientController.value * 2 * math.pi);

        return Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          decoration: BoxDecoration(
            gradient: isDark
                ? const LinearGradient(
                    begin: Alignment.topRight,
                    end: Alignment.bottomLeft,
                    colors: [
                      Color(0xFF221535),
                      Color(0xFF161A30),
                      Color(0xFF112A2E),
                    ],
                  )
                : const LinearGradient(
                    begin: Alignment.topRight,
                    end: Alignment.bottomLeft,
                    colors: [
                      Color(0xFFFFFFFF),
                      Color(0xFFF5F3FF),
                      Color(0xFFEDE9FE),
                    ],
                  ),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: purpleNeon.withOpacity(isDark ? 0.50 : 0.32),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: purpleNeon.withOpacity(0.12 + pulse * 0.08),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Row(
            children: [
              _AnimatedBatchTeacherPhotosOrbIcon(
                icon: Icons.camera_indoor_rounded,
                primaryColor: purpleNeon,
                secondaryColor: goldNeon,
                animation: _ambientController,
                size: 60,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'أدوات ذكية متقدمة',
                      style: TextStyle(fontFamily: 'Cairo', 
                        color: isDark ? goldNeon : purpleNeon,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'إضافة صور المعلمين جماعيًا',
                      style: TextStyle(fontFamily: 'Cairo', 
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'التقاط صور الهيئة التدريسية ومعالجة الخلفية ورفعها مباشرة إلى EMIS',
                      style: TextStyle(fontFamily: 'Cairo', 
                        color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isDark ? Colors.white.withOpacity(0.08) : purpleNeon.withOpacity(0.10),
                    border: Border.all(
                      color: isDark ? Colors.white.withOpacity(0.18) : purpleNeon.withOpacity(0.28),
                    ),
                  ),
                  child: Icon(
                    Icons.arrow_back_ios_rounded,
                    size: 19,
                    color: isDark ? Colors.white : const Color(0xFF1E293B),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppCore.themeNotifier,
      builder: (context, mode, child) {
        final isDark = mode == ThemeMode.dark;
        final bg = isDark ? const Color(0xFF070913) : const Color(0xFFF2F5FA);
        final text = isDark ? Colors.white : const Color(0xFF0F172A);
        final teacher = _currentTeacher;
        final photographedCount = _photographed.length;
        final skippedCount = _skipped.length;
        final remaining = _teachers.length - photographedCount - skippedCount;

        const purpleNeon = Color(0xFFA855F7);
        const emeraldNeon = Color(0xFF10B981);
        const goldNeon = Color(0xFFF59E0B);
        const blueNeon = Color(0xFF3B82F6);

        return Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            backgroundColor: bg,
            appBar: null,
            body: Stack(
              children: [
                Positioned.fill(
                  child: AnimatedBuilder(
                    animation: _ambientController,
                    builder: (context, _) {
                      final shift = math.sin(_ambientController.value * 2 * math.pi) * 20;
                      return Stack(
                        children: [
                          Positioned(
                            top: -50 + shift,
                            right: -50,
                            child: _buildAmbientGlow(
                              color: isDark ? purpleNeon.withOpacity(0.18) : purpleNeon.withOpacity(0.12),
                              size: 250,
                            ),
                          ),
                          Positioned(
                            top: 240 - shift,
                            left: -70,
                            child: _buildAmbientGlow(
                              color: isDark ? goldNeon.withOpacity(0.15) : blueNeon.withOpacity(0.12),
                              size: 270,
                            ),
                          ),
                          Positioned(
                            bottom: -60 + shift,
                            right: 20,
                            child: _buildAmbientGlow(
                              color: isDark ? emeraldNeon.withOpacity(0.12) : purpleNeon.withOpacity(0.10),
                              size: 230,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                SafeArea(
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: Row(
                          children: [
                            Expanded(child: _buildTopHeader(isDark)),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                        child: Row(
                          children: [
                            Expanded(child: TextButton.icon(
                              onPressed: _scanBusy || _saving || _processing ? null : _checkTeachersMissingPhotosOnInit,
                              icon: const Icon(Icons.refresh_rounded), label: const Text('فحص الصور'),
                            )),
                            if (_teachers.isNotEmpty && _scanReady)
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton.icon(
                                    onPressed: _showReport,
                                    style: TextButton.styleFrom(foregroundColor: purpleNeon),
                                    icon: const Icon(Icons.assessment_outlined, size: 18),
                                    label: const Text('تقرير التصوير', style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900)),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (_scanBusy)
                        Padding(padding:const EdgeInsets.symmetric(horizontal:16,vertical:8),
                          child:Column(children:[
                            Text('فحص الصور: $_scanDone / ${_allTeachersRaw.length}',style:const TextStyle(fontFamily: 'Cairo', fontWeight:FontWeight.w900)),
                            LinearProgressIndicator(value:_allTeachersRaw.isEmpty?null:_scanDone/_allTeachersRaw.length),
                          ])),
                      if (_restoringSession)
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          child: LinearProgressIndicator(minHeight: 3, color: purpleNeon),
                        ),
                      if (_teachers.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
                            decoration: BoxDecoration(
                              gradient: isDark
                                  ? const LinearGradient(colors: [Color(0xFF141829), Color(0xFF1E1732)])
                                  : const LinearGradient(colors: [Colors.white, Color(0xFFF8FAFC)]),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: purpleNeon.withOpacity(isDark ? 0.35 : 0.22)),
                            ),
                            child: Row(
                              children: [
                                Expanded(child: _counter('المجموع', '${_teachers.length}', purpleNeon)),
                                Expanded(child: _counter('تم التصوير', '$photographedCount', emeraldNeon)),
                                Expanded(child: _counter('متبقٍ', '$remaining', goldNeon)),
                                Expanded(child: _counter('متجاهل', '$skippedCount', const Color(0xFFEF4444))),
                              ],
                            ),
                          ),
                        ),
                      const SizedBox(height: 6),
                      Expanded(
                        child: teacher == null
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Text(
                                    _scanBusy ? 'جارٍ التحقق من الصور...' : !_scanReady ? 'ابدأ فحص الصور واختر طريقة المتابعة.' : _teachers.isEmpty ? 'لا توجد سجلات ضمن النطاق المختار' : 'اكتملت جلسة التصوير',
                                    style: TextStyle(fontFamily: 'Cairo', color: text, fontSize: 17, fontWeight: FontWeight.w900),
                                  ),
                                ),
                              )
                            : ListView(
                                padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                                physics: const BouncingScrollPhysics(),
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(18),
                                    decoration: BoxDecoration(
                                      gradient: isDark
                                          ? LinearGradient(
                                              begin: Alignment.topLeft,
                                              end: Alignment.bottomRight,
                                              colors: [
                                                const Color(0xFF141829).withOpacity(0.95),
                                                Color.lerp(const Color(0xFF0F1322), blueNeon, 0.08)!,
                                              ],
                                            )
                                          : LinearGradient(
                                              begin: Alignment.topLeft,
                                              end: Alignment.bottomRight,
                                              colors: [
                                                Colors.white.withOpacity(0.96),
                                                Color.lerp(const Color(0xFFF8FAFC), blueNeon, 0.04)!,
                                              ],
                                            ),
                                      borderRadius: BorderRadius.circular(24),
                                      border: Border.all(
                                        color: blueNeon.withOpacity(isDark ? 0.45 : 0.30),
                                        width: 1.3,
                                      ),
                                    ),
                                    child: Column(
                                      children: [
                                        Text(
                                          'المعلم ${_currentIndex + 1} من ${_teachers.length}',
                                          style: TextStyle(fontFamily: 'Cairo', 
                                            color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                            fontWeight: FontWeight.w900,
                                            fontSize: 12.5,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          _teacherName(teacher),
                                          textAlign: TextAlign.center,
                                          style: TextStyle(fontFamily: 'Cairo', 
                                            color: text,
                                            fontSize: 20,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                        const SizedBox(height: 16),
                                        Container(
                                          height: 280,
                                          width: double.infinity,
                                          decoration: BoxDecoration(
                                            color: isDark ? const Color(0xFF0B0E1A) : const Color(0xFFF1F5F9),
                                            borderRadius: BorderRadius.circular(18),
                                            border: Border.all(
                                              color: purpleNeon.withOpacity(0.3),
                                            ),
                                          ),
                                          child: _currentImage == null
                                              ? const Center(
                                                  child: Icon(
                                                    Icons.person_rounded,
                                                    size: 90,
                                                    color: Colors.grey,
                                                  ),
                                                )
                                              : ClipRRect(
                                                  borderRadius: BorderRadius.circular(18),
                                                  child: Image.file(_currentImage!, fit: BoxFit.contain),
                                                ),
                                        ),
                                        const SizedBox(height: 16),
                                        Row(
                                          children: [
                                            if (!Platform.isWindows) ...[
                                              Expanded(
                                                child: FilledButton.icon(
                                                  onPressed: _saving ? null : () => _pickImage(ImageSource.camera),
                                                icon: const Icon(Icons.camera_alt_rounded, color: Colors.white, size: 20),
                                                label: const Text(
                                                  'التقاط الصورة',
                                                  style: TextStyle(fontFamily: 'Cairo', 
                                                    color: Colors.white,
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.w900,
                                                  ),
                                                ),
                                                style: FilledButton.styleFrom(
                                                  backgroundColor: blueNeon,
                                                  minimumSize: const Size.fromHeight(50),
                                                  shape: RoundedRectangleBorder(
                                                    borderRadius: BorderRadius.circular(16),
                                                  ),
                                                ),
                                              ),
                                              ),
                                              const SizedBox(width: 10),
                                            ],
                                            Expanded(
                                              child: OutlinedButton.icon(
                                                onPressed: _saving ? null : () => _pickImage(ImageSource.gallery),
                                                icon: const Icon(Icons.photo_library_outlined, size: 20),
                                                label: const Text(
                                                  'من الجهاز',
                                                  style: TextStyle(fontFamily: 'Cairo', 
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.w900,
                                                  ),
                                                ),
                                                style: OutlinedButton.styleFrom(
                                                  foregroundColor: purpleNeon,
                                                  minimumSize: const Size.fromHeight(50),
                                                  side: BorderSide(color: purpleNeon.withOpacity(0.4)),
                                                  shape: RoundedRectangleBorder(
                                                    borderRadius: BorderRadius.circular(16),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        if (_currentImage != null) ...[
                                          if (!Platform.isWindows) ...[
                                            const SizedBox(height: 12),
                                            SizedBox(
                                              width: double.infinity,
                                              height: 52,
                                              child: FilledButton.icon(
                                                onPressed: _saving || _processing || _backgroundRemovedForCurrentImage ? null : _removeBackgroundFromCurrentImage,
                                                icon: _processing
                                                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                                    : const Icon(Icons.auto_fix_high_rounded, color: Colors.white, size: 20),
                                                label: Text(
                                                  _processing ? 'جاري إزالة الخلفية...' : (_backgroundRemovedForCurrentImage ? 'تمت إزالة الخلفية' : 'إزالة الخلفية'),
                                                  style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900, color: Colors.white, fontSize: 15),
                                                ),
                                                style: FilledButton.styleFrom(
                                                  backgroundColor: purpleNeon,
                                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(height: 8),
                                          ],
                                          OutlinedButton.icon(
                                            onPressed: _showPreview,
                                            icon: const Icon(Icons.zoom_in_rounded, size: 18),
                                            label: const Text('معاينة الصورة', style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900)),
                                            style: OutlinedButton.styleFrom(
                                              foregroundColor: text,
                                              minimumSize: const Size.fromHeight(46),
                                              side: BorderSide(color: Colors.grey.withOpacity(0.3)),
                                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 10),
                                        OutlinedButton.icon(
                                          onPressed: _saving ? null : _skipCurrentTeacher,
                                          icon: const Icon(Icons.skip_next_rounded, color: Color(0xFFEF4444), size: 20),
                                          label: const Text(
                                            'تجاهل المعلم (غائب)',
                                            style: TextStyle(fontFamily: 'Cairo', color: Color(0xFFEF4444), fontSize: 15, fontWeight: FontWeight.w900),
                                          ),
                                          style: OutlinedButton.styleFrom(
                                            minimumSize: const Size.fromHeight(48),
                                            side: const BorderSide(color: Color(0xFFEF4444)),
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        OutlinedButton.icon(
                                          onPressed: _currentIndex <= 0 || _saving ? null : _previousTeacher,
                                          icon: const Icon(Icons.arrow_back_rounded, size: 18),
                                          label: const Text('الرجوع إلى المعلم السابق', style: TextStyle(fontFamily: 'Cairo', fontSize: 14.5, fontWeight: FontWeight.w900)),
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor: text,
                                            minimumSize: const Size.fromHeight(48),
                                            side: BorderSide(color: Colors.grey.withOpacity(0.3)),
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                          ),
                                        ),
                                        if (_currentImage != null) ...[
                                          const SizedBox(height: 10),
                                          SizedBox(
                                            width: double.infinity,
                                            height: 52,
                                            child: FilledButton.icon(
                                              onPressed: _saving ? null : _nextTeacher,
                                              icon: _saving ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 20),
                                              label: Text(
                                                _saving ? 'جارٍ الحفظ...' : (_currentIndex == _teachers.length - 1 ? 'حفظ المعلم وإنهاء' : 'حفظ المعلم والانتقال للتالي'),
                                                style: const TextStyle(fontFamily: 'Cairo', color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900),
                                              ),
                                              style: FilledButton.styleFrom(
                                                backgroundColor: emeraldNeon,
                                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _AnimatedBatchTeacherPhotosOrbIcon extends StatelessWidget {
  final IconData icon;
  final Color primaryColor;
  final Color secondaryColor;
  final Animation<double> animation;
  final double size;

  const _AnimatedBatchTeacherPhotosOrbIcon({
    required this.icon,
    required this.primaryColor,
    required this.secondaryColor,
    required this.animation,
    this.size = 60,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final t = animation.value;
        final floatOffset = math.sin(t * 2 * math.pi) * 2.8;

        return SizedBox(
          width: size,
          height: size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _BatchTeacherPhotosAtomOrbitPainter(
                    progress: t,
                    primaryColor: primaryColor,
                    secondaryColor: secondaryColor,
                  ),
                ),
              ),
              Transform.translate(
                offset: Offset(0, floatOffset),
                child: Container(
                  width: size * 0.64,
                  height: size * 0.64,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        primaryColor,
                        Color.lerp(primaryColor, Colors.black, 0.25)!,
                      ],
                    ),
                    border: Border.all(
                      color: Colors.white.withOpacity(0.45),
                      width: 1.3,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: primaryColor.withOpacity(0.45),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Icon(
                    icon,
                    size: size * 0.34,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _BatchTeacherPhotosAtomOrbitPainter extends CustomPainter {
  final double progress;
  final Color primaryColor;
  final Color secondaryColor;

  _BatchTeacherPhotosAtomOrbitPainter({
    required this.progress,
    required this.primaryColor,
    required this.secondaryColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final angle = progress * 2 * math.pi;

    for (final tilt in [0.45, -0.45]) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(tilt);
      final rect = Rect.fromCenter(
        center: Offset.zero,
        width: size.width * 0.94,
        height: size.height * 0.38,
      );
      final orbitPaint = Paint()
        ..color = primaryColor.withOpacity(0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4;
      canvas.drawOval(rect, orbitPaint);

      final dir = tilt > 0 ? angle : -angle + 1.5;
      final dx = (size.width * 0.47) * math.cos(dir);
      final dy = (size.height * 0.19) * math.sin(dir);
      canvas.drawCircle(
        Offset(dx, dy),
        2.6,
        Paint()..color = secondaryColor,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _BatchTeacherPhotosAtomOrbitPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
