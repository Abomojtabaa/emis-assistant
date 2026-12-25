import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_mlkit_selfie_segmentation/google_mlkit_selfie_segmentation.dart';
import 'package:image/image.dart' as img;
import 'emis_http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'platform_image_picker.dart';
import 'selfie_background_remover.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_core.dart';
import 'emis_photo_verification.dart';
import 'emis_photo_scanner.dart';
import 'emis_photo_scan_dialog.dart';
import 'emis_appointment_date.dart';

class BatchEmployeePhotosScreen extends StatefulWidget {
  final String token;
  final String schoolId;
  final List<dynamic> allEmployees;

  const BatchEmployeePhotosScreen({
    super.key,
    required this.token,
    required this.schoolId,
    required this.allEmployees,
  });

  @override
  State<BatchEmployeePhotosScreen> createState() => _BatchEmployeePhotosScreenState();
}

class _BatchEmployeePhotosScreenState extends State<BatchEmployeePhotosScreen>
    with SingleTickerProviderStateMixin {
  List<Map<String, dynamic>> _allEmployeesRaw = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _employees = <Map<String, dynamic>>[];
  final Map<String, String> _fullEmployeeCache = {};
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

  String _employeeId(Map<String, dynamic> employee) {
    for (final key in ['id', 'employeeId', 'userId', 'personId']) {
      final value = employee[key];
      if (value != null && value.toString().trim().isNotEmpty && value.toString() != 'null') {
        return value.toString().trim();
      }
    }
    return '';
  }

  String _employeeName(Map<String, dynamic> employee) {
    final direct = employee['employeeFullName'] ??
        employee['fullName'] ??
        employee['employeeName'] ??
        employee['displayName'];
    if (direct != null && direct.toString().trim().isNotEmpty) {
      return direct.toString().trim();
    }
    final parts = [
      employee['name'],
      employee['fatherName'],
      employee['grandFatherName'],
      employee['fathersGrandFatherName'],
      employee['surName'],
    ].map((e) => e?.toString().trim() ?? '').where((e) => e.isNotEmpty).toList();
    return parts.isEmpty ? 'موظف بدون اسم' : parts.join(' ');
  }

  String get _sessionKey =>
      'batch_employee_photo_session_${widget.schoolId}';

  @override
  void initState() {
    super.initState();
    _ambientController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..repeat();

    _allEmployeesRaw = widget.allEmployees
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    _allEmployeesRaw = uniquePhotoRecords(_allEmployeesRaw, _employeeId);
    
    _employees = List.from(_allEmployeesRaw);
    _checkEmployeesMissingPhotosOnInit();
  }

  Future<void> _checkEmployeesMissingPhotosOnInit() async {
    if (!mounted || _scanBusy || _saving || _processing || _allEmployeesRaw.isEmpty) return;
    setState((){
      _scanBusy=true;_scanReady=false;_scanDone=0;_verifiedPhotoIds.clear();
      _photographed.clear();_skipped.clear();_notPhotographed.clear();
      _employees=List.of(_allEmployeesRaw);_currentIndex=_employees.length;
    });
    final scanner=EmisPhotoScanner(token:widget.token,student:false,expectedTeacher:false);
    String? choice;
    try{
      await AppCore.initPreferences();
      final paced=AppCore.prefs.getBool('fast_processing_queue_enabled')??true;
      final results=await scanner.scan(_allEmployeesRaw.map(_employeeId).toList(),
        roster:_allEmployeesRaw,
        concurrency:paced?3:8,paced:paced,cancelled:()=>!mounted,
        onProgress:(done,total){if(mounted)setState(()=>_scanDone=done);});
      if(!mounted)return;
      final missing=<String>{};
      final unknown=<String>[];
      for(var i=0;i<results.length;i++){
        final row=_allEmployeesRaw[i],result=results[i],id=_employeeId(row);
        if(result.status==PhotoScanStatus.valid){
          _verifiedPhotoIds.add(id);row['imageUrl']=result.url;
        }else if(result.status==PhotoScanStatus.missing){
          missing.add(id);
          // Preserve original roster links for future verification.
        }else{unknown.add('${_employeeName(row)} — ${result.reason}');}
      }
      final prefs=await SharedPreferences.getInstance();
      if(!mounted)return;
      choice=await showEmisPhotoScanResult(context,title:'نتيجة فحص سجلات الموظفين',
        scope:'الموظفين',valid:_verifiedPhotoIds.length,missing:missing.length,unknownNames:unknown,
        canResume:prefs.containsKey(_sessionKey));
      if(!mounted||unknown.isNotEmpty||choice==null||choice=='cancel'||choice=='retry')return;
      if(choice=='resume'){
        final raw=prefs.getString(_sessionKey);
        final saved=raw==null?null:jsonDecode(raw);
        _onlyMissingPhotosMode=saved is Map&&saved['onlyMissingPhotosMode']==true;
        _employees=_onlyMissingPhotosMode?_allEmployeesRaw.where((r)=>missing.contains(_employeeId(r))).toList():List.of(_allEmployeesRaw);
        await _restoreSession();
        if(!mounted)return;
        _photographed.retainAll(_verifiedPhotoIds);
        _skipped.removeAll(_photographed);
        _notPhotographed.removeAll(_photographed);
      }else{
        _onlyMissingPhotosMode=choice=='missing_only';
        _employees=_onlyMissingPhotosMode?_allEmployeesRaw.where((r)=>missing.contains(_employeeId(r))).toList():List.of(_allEmployeesRaw);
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
      if(mounted&&choice=='retry')await _checkEmployeesMissingPhotosOnInit();
    }
  }

  Future<void> _initializeSegmenter() async {
    _segmenter ??= SelfieSegmenter(
      mode: SegmenterMode.single,
      enableRawSizeMask: false,
    );
  }

  Future<File> _removeBackground(File imageFile) async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      final output = await SelfieBackgroundRemover.removeBackground(imageFile);
      if (output == null || !await output.exists()) {
        throw Exception('تعذر إزالة خلفية الصورة');
      }
      return output;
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
      '${imageFile.path}_employee_seg_${DateTime.now().millisecondsSinceEpoch}.jpg',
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
        '${imageFile.path}_employee_nobg_${DateTime.now().millisecondsSinceEpoch}.png',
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
      debugPrint('Persist employee batch session error: $e');
    }
  }

  Future<void> _restoreSession() async {
    _restoringSession = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_sessionKey);
      if (raw != null && raw.isNotEmpty) {
        final data = jsonDecode(raw);
        final validIds = _employees.map(_employeeId).toSet();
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
      debugPrint('Restore employee batch session error: $e');
      _currentIndex = _firstPendingIndex();
    } finally {
      _restoringSession = false;
      if (mounted) setState(() {});
    }
  }

  int _firstPendingIndex() {
    for (var i = 0; i < _employees.length; i++) {
      final id = _employeeId(_employees[i]);
      if (!_photographed.contains(id) && !_skipped.contains(id)) return i;
    }
    return _employees.length;
  }

  Map<String, dynamic>? get _currentEmployee =>
      _scanReady && _employees.isNotEmpty && _currentIndex < _employees.length
          ? _employees[_currentIndex]
          : null;

  Future<void> _pickImage(ImageSource source) async {
    if (_currentEmployee == null || _saving) return;
    try {
      final picked = await pickEmisImage(
        source: source,
        imageQuality: 90,
        maxWidth: 2500,
        maxHeight: 2500,
      );
      if (picked == null || picked.path.isEmpty || !mounted) return;
      setState(() {
        _currentImage = File(picked.path);
        _backgroundRemovedForCurrentImage = false;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تعذر اختيار صورة الموظف: $e'),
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
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تمت إزالة الخلفية من صورة الموظف')));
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
          title: const Text('معاينة صورة الموظف', textAlign: TextAlign.center),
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
              if (Platform.isWindows || Platform.isAndroid || Platform.isIOS || Platform.isLinux || Platform.isMacOS)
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

  String _authorizationHeader() =>
      widget.token.startsWith('Bearer ') ? widget.token : 'Bearer ${widget.token}';

  Future<String?> _uploadImageToServer(File imageFile) async {
    final request = http.MultipartRequest(
      'POST',
      Uri.parse('https://emis.moedu.gov.iq/api/employee/uploadimage'),
    );
    request.headers['Authorization'] = _authorizationHeader();
    request.headers['Accept'] = 'application/json';
    request.files.add(
      await http.MultipartFile.fromPath(
        'image',
        imageFile.path,
        filename: imageFile.path.toLowerCase().endsWith('.png')
            ? 'employee_${DateTime.now().microsecondsSinceEpoch}.png'
            : 'employee_${DateTime.now().microsecondsSinceEpoch}.jpg',
      ),
    );
    final streamed = await request.send();
    final response = await http.Response.fromStream(streamed);
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    try {
      final body = jsonDecode(response.body);
      if (body is String && body.trim().isNotEmpty) return body.trim();
      if (body is Map) {
        for (final key in ['url', 'imageUrl', 'fileUrl', 'path', 'data']) {
          final value = body[key];
          if (value is String && value.trim().isNotEmpty) return value.trim();
          if (value is Map) {
            for (final nested in ['url', 'imageUrl', 'fileUrl', 'path']) {
              if (value[nested] is String && value[nested].toString().trim().isNotEmpty) {
                return value[nested].toString().trim();
              }
            }
          }
        }
      }
    } catch (_) {
      final raw = response.body.trim().replaceAll('"', '');
      if (raw.startsWith('http') || raw.startsWith('/')) return raw;
    }
    return null;
  }

  Future<Map<String, dynamic>?> _fetchFullEmployee(String id) async {
    final cached = _fullEmployeeCache[id];
    if (cached != null) {
      try {
        return Map<String, dynamic>.from(jsonDecode(cached) as Map);
      } catch (_) {
        _fullEmployeeCache.remove(id);
      }
    }
    final response = await http.get(
      Uri.parse('https://emis.moedu.gov.iq/api/employee/getemployee/$id'),
      headers: {
        'Authorization': _authorizationHeader(),
        'Accept': 'application/json',
      },
    );
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    Map<String, dynamic>? employee;
    if (decoded is Map && decoded['data'] is Map) {
      employee = Map<String, dynamic>.from(decoded['data'] as Map);
    } else if (decoded is Map) {
      employee = Map<String, dynamic>.from(decoded);
    }
    if (employee != null) _fullEmployeeCache[id] = jsonEncode(employee);
    return employee;
  }

  Map<String, dynamic> _buildEmployeePayload(
    Map<String, dynamic> old,
    String imageUrl, {
    required bool isTeacher,
  }) {
    final identification = old['identification'] is Map
        ? Map<String, dynamic>.from(old['identification'] as Map)
        : <String, dynamic>{};
    final oldAddress = old['address'] is Map
        ? Map<String, dynamic>.from(old['address'] as Map)
        : <String, dynamic>{};
    final oldEmployment = old['employmentRecord'] is Map
        ? Map<String, dynamic>.from(old['employmentRecord'] as Map)
        : <String, dynamic>{};

    String text(String key) => old[key] == null ? '' : '${old[key]}'.trim();

    final todayIso = DateTime.now().toIso8601String().split('T').first;
    final startWorking =
        emisAppointmentDate(old);
    final dateOfBirth = _dateOnlyOrDefault(old['dateOfBirth'], todayIso);
    final structureIdInt = int.tryParse(
          oldAddress['countryStructureId']?.toString() ?? '',
        ) ??
        1;
    final schoolIdInt = int.tryParse(widget.schoolId) ??
        (old['currentBelongToEntityId'] is int
            ? old['currentBelongToEntityId'] as int
            : (oldEmployment['currentBelongToEntityId'] is int
                ? oldEmployment['currentBelongToEntityId'] as int
                : int.tryParse(
                      oldEmployment['currentBelongToEntityId']?.toString() ??
                          old['currentBelongToEntityId']?.toString() ??
                          '',
                    ) ??
                    1));
    final oldStatuses = oldEmployment['employmentStatuses'];
    final firstStatus = oldStatuses is List &&
            oldStatuses.isNotEmpty &&
            oldStatuses.first is Map
        ? Map<String, dynamic>.from(oldStatuses.first as Map)
        : <String, dynamic>{};
    final employmentStatus =
        (old['employmentStatus'] ?? firstStatus['statusType'] ?? '')
            .toString()
            .trim();
    final isCurrentlyActive =
        employmentStatus.isEmpty || employmentStatus == 'مستمر';
    final currentPosition = (old['currentPosition'] ??
            old['CurrentPosition'] ??
            AppCore.defaultCurrentPosition)
        .toString()
        .trim();
    final currentEmploymentPosition = (old['positionType'] ??
            old['currentEmploymentPosition'] ??
            old['CurrentEmploymentPosition'] ??
            '')
        .toString()
        .trim();

    return <String, dynamic>{
      'Id': int.tryParse(old['id']?.toString() ?? '') ?? old['id'],
      'EmployeeIdNumber': text('employeeIdNumber'),
      'FamilyNumber': _nullable(text('familyNumber')),
      'IsTeacher': isTeacher,
      'EmploymentType': _nullable(text('employmentType')),
      'EmployeeCategory': _nullable(text('employeeCategory')),
      'Classification': _nullable(text('classification')),
      'JobDesignation': _nullable(text('jobDesignation')),
      'EmploymentGrade': _nullable(text('employmentGrade')),
      'WeeklyTeachingQuota': int.tryParse(text('weeklyTeachingQuota')),
      'DateOfStartWorking': startWorking,
      'EducationLevel': text('educationLevel').isNotEmpty
          ? text('educationLevel')
          : AppCore.defaultEducationLevel,
      'GraduationYear': _nullable(
        _dateOnlyOrNull(old['graduationYear']),
      ),
      'UniversityName': _nullable(text('universityName')),
      'Specialization': text('specialization'),
      'Name': text('name'),
      'FatherName': text('fatherName'),
      'GrandFatherName': text('grandFatherName'),
      'FathersGrandFatherName': text('fathersGrandFatherName'),
      'SurName': text('surName'),
      'MotherName': text('motherName'),
      'MothersFatherName': text('mothersFatherName'),
      'MothersGrandFatherName': text('mothersGrandFatherName'),
      'ImageUrl': imageUrl,
      'DateOfBirth': dateOfBirth,
      'Gender': _intOrNull(text('gender')) ??
          _intOrNull(AppCore.defaultGender) ??
          1,
      'Nationality': text('nationality').isNotEmpty
          ? text('nationality')
          : AppCore.defaultCountry,
      'CountryOfBirth': text('countryOfBirth').isNotEmpty
          ? text('countryOfBirth')
          : AppCore.defaultCountry,
      'HomeTown': text('homeTown'),
      'IdentificationId': 0,
      'Identification': <String, dynamic>{
        'IdNumber': (identification['idNumber'] ?? '').toString().trim(),
        'IssuingCountry':
            (identification['issuingCountry'] ?? AppCore.defaultCountry)
                .toString()
                .trim(),
        'IdType': _intOrNull(identification['idType']?.toString() ?? '') ??
            _intOrNull(AppCore.defaultIdType) ??
            12,
        'nameOfDocument': _nullable(
          identification['nameOfDocument']?.toString(),
        ),
        'recordNumber': _nullable(identification['recordNumber']?.toString()),
        'pageNumber': _nullable(identification['pageNumber']?.toString()),
        'issuer': _nullable(identification['issuer']?.toString()),
        'issuingDate': _dateOnlyOrNull(identification['issuingDate']),
      },
      'FatherIdentificationId': null,
      'FatherIdentification': null,
      'MotherTongue': text('motherTongue').isNotEmpty
          ? text('motherTongue')
          : AppCore.defaultMotherTongue,
      'MaritalStatus': text('maritalStatus'),
      'BloodGroup': text('bloodGroup').isNotEmpty
          ? text('bloodGroup')
          : AppCore.defaultBloodGroup,
      'Religion': text('religion').isNotEmpty
          ? text('religion')
          : AppCore.defaultReligion,
      'HomePhoneNumber': old['homePhoneNumber']?.toString() ?? '',
      'Status': _intOrNull(text('status')) ?? 1,
      'Notes': text('notes'),
      'SpecialNeedsInformation': _nullable(text('specialNeedsInformation')),
      'EmergencyContactName': _nullable(text('emergencyContactName')),
      'EmergencyContactRelationship':
          _nullable(text('emergencyContactRelationship')),
      'EmergencyContactPhoneNumber':
          _nullable(text('emergencyContactPhoneNumber')),
      'Address': <String, dynamic>{
        'AddressType': 1,
        'Town': (oldAddress['town'] ?? AppCore.defaultTown).toString().trim(),
        'Area': (oldAddress['area'] ?? AppCore.defaultArea).toString().trim(),
        'Quarter': (oldAddress['quarter'] ?? '').toString().trim(),
        'Street': (oldAddress['street'] ?? '').toString().trim(),
        'ClosestLocation':
            (oldAddress['closestLocation'] ?? AppCore.defaultClosestLocation)
                .toString()
                .trim(),
        'countryStructureId': structureIdInt,
        'Latitude': '0',
        'Longitude': '0',
        'ApartmentNumber': oldAddress['apartmentNumber']?.toString() ?? '',
        'BuildingNumber': oldAddress['buildingNumber']?.toString() ?? '',
        'Address1': (oldAddress['address1'] ?? '').toString().trim(),
        'Address2': (oldAddress['address2'] ?? AppCore.defaultAddress2)
            .toString()
            .trim(),
        'SchoolPhoneNumber':
            oldAddress['schoolPhoneNumber']?.toString() ?? '',
        'MobilePhoneNumber':
            (oldAddress['mobilePhoneNumber'] ?? '').toString().trim(),
        'Email': (oldAddress['email'] ?? '').toString().trim(),
        'Fax': '',
        'Website': oldAddress['website']?.toString() ?? '',
      },
      'AgeExceptionReason': old['ageExceptionReason'],
      'AgeExceptionAttachmentUrl': old['ageExceptionAttachmentUrl'],
      'ageExceptionAttachment': null,
      'InitiateDate': startWorking,
      'EmploymentStatuses': <Map<String, dynamic>>[
        <String, dynamic>{
          'StatusType': employmentStatus,
          'DisEngagementDate': null,
          'MinistryOfficialDocumentNumber': null,
          'Reason': _nullable(old['employmentStatusReason']?.toString()),
          'AssignedEntityName':
              _nullable(old['assignedEntityName']?.toString()),
          'CurrentBelongToEntityId': schoolIdInt,
        },
      ],
      'EmploymentPositions': <Map<String, dynamic>>[
        <String, dynamic>{
          'Position': currentPosition,
          'InitiateDate': startWorking,
        },
      ],
      'IsCurrentlyActive': isCurrentlyActive,
      'CurrentBelongToEntityId': schoolIdInt,
      'CurrentEmploymentPosition': currentEmploymentPosition,
      'CurrentPosition': currentPosition,
    };
  }

  String? _nullable(dynamic value) {
    if (value == null) return null;
    final text = value.toString().trim();
    return text.isEmpty ? null : text;
  }

  String? _dateOnlyOrNull(dynamic value) {
    if (value == null) return null;
    final raw = value.toString().trim();
    if (raw.isEmpty) return null;
    final match = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(raw);
    if (match != null) {
      return '${match.group(1)!.padLeft(4, '0')}-${match.group(2)!.padLeft(2, '0')}-${match.group(3)!.padLeft(2, '0')}';
    }
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw.length >= 10 ? raw.substring(0, 10) : raw;
    return '${parsed.year.toString().padLeft(4, '0')}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}';
  }

  String _dateOnlyOrDefault(dynamic value, String fallback) =>
      _dateOnlyOrNull(value) ?? fallback;

  int? _intOrNull(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    return int.tryParse(value.toString().trim());
  }

  void _flattenToFormFields(
    Map<String, String> target,
    String prefix,
    dynamic value,
  ) {
    if (value == null) return;
    if (value is Map) {
      value.forEach((key, nestedValue) {
        final nextKey = prefix.isEmpty ? key.toString() : '$prefix.${key.toString()}';
        _flattenToFormFields(target, nextKey, nestedValue);
      });
    } else if (value is List) {
      for (var index = 0; index < value.length; index++) {
        _flattenToFormFields(target, '$prefix[$index]', value[index]);
      }
    } else {
      target[prefix] = value.toString();
    }
  }

  Future<http.Response> _sendEmployeeUpdateRequest(
    Map<String, dynamic> payload,
  ) async {
    final uri = Uri.parse('https://emis.moedu.gov.iq/api/employee/updateemployee');
    final jsonString = jsonEncode(payload);
    final headers = {
      'Authorization': _authorizationHeader(),
      'Accept': 'application/json',
      'Content-Type': 'application/json; charset=utf-8',
    };
    var response = await http.put(uri, headers: headers, body: jsonString);
    if (response.statusCode != 405 && response.statusCode != 415) return response;
    response = await http.post(uri, headers: headers, body: jsonString);
    if (response.statusCode != 405 && response.statusCode != 415) return response;
    final postMultipart = http.MultipartRequest('POST', uri);
    postMultipart.headers['Authorization'] = _authorizationHeader();
    postMultipart.headers['Accept'] = 'application/json';
    _flattenToFormFields(postMultipart.fields, '', payload);
    postMultipart.fields['emp'] = jsonString;
    response = await http.Response.fromStream(await postMultipart.send());
    if (response.statusCode != 405 && response.statusCode != 415) return response;
    final putMultipart = http.MultipartRequest('PUT', uri);
    putMultipart.headers['Authorization'] = _authorizationHeader();
    putMultipart.headers['Accept'] = 'application/json';
    _flattenToFormFields(putMultipart.fields, '', payload);
    putMultipart.fields['emp'] = jsonString;
    return http.Response.fromStream(await putMultipart.send());
  }

  Future<bool> _saveCurrentEmployee() async {
    final employee = _currentEmployee;
    final image = _currentImage;
    if (employee == null || image == null || _saving) return false;
    final id = _employeeId(employee);
    if (id.isEmpty) return false;
    setState(() => _saving = true);
    try {
      _fullEmployeeCache.remove(id);
      final fullEmployee = await _fetchFullEmployee(id);
      if (fullEmployee == null) {
        throw Exception('تعذر جلب بيانات الموظف الكاملة قبل تحديث الصورة');
      }
      final imageUrl = await _uploadImageToServer(image);
      if (imageUrl == null || imageUrl.isEmpty) {
        throw Exception('تعذر رفع صورة الموظف');
      }
      final payload = _buildEmployeePayload(fullEmployee, imageUrl, isTeacher: false);
      final response = await _sendEmployeeUpdateRequest(payload);
      if (response.statusCode != 200 && response.statusCode != 204) {
        var details = utf8.decode(response.bodyBytes).trim();
        if (details.length > 1200) details = details.substring(0, 1200);
        throw Exception(
          details.isEmpty
              ? 'فشل حفظ بيانات الموظف (${response.statusCode})'
              : 'فشل حفظ بيانات الموظف (${response.statusCode}): $details',
        );
      }
      await verifyEmisPhoto(token: widget.token, recordId: id, student: false, uploadedUrl: imageUrl);
      employee['imageUrl'] = imageUrl;
      employee['photoUrl'] = imageUrl;
      _fullEmployeeCache.remove(id);
      final originalIndex = widget.allEmployees.indexWhere(
        (entry) => entry is Map &&
            _employeeId(Map<String, dynamic>.from(entry)) == id,
      );
      if (originalIndex >= 0 && widget.allEmployees[originalIndex] is Map) {
        widget.allEmployees[originalIndex]['imageUrl'] = imageUrl;
        widget.allEmployees[originalIndex]['photoUrl'] = imageUrl;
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
            content: Text('فشل حفظ صورة الموظف: $e'),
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

  Future<void> _nextEmployee() async {
    if (_currentEmployee == null || _currentImage == null || _saving) return;
    final saved = await _saveCurrentEmployee();
    if (!saved || !mounted) return;
    final last = _currentIndex == _employees.length - 1;
    setState(() {
      _currentImage = null;
      _backgroundRemovedForCurrentImage = false;
      _currentIndex = last ? _employees.length : _currentIndex + 1;
    });
  }

  void _previousEmployee() {
    if (_currentIndex <= 0 || _saving || _employees.isEmpty) return;
    setState(() {
      _currentIndex--;
      _currentImage = null;
      _backgroundRemovedForCurrentImage = false;
    });
  }

  Future<void> _skipCurrentEmployee() async {
    final employee = _currentEmployee;
    if (employee == null || _saving) return;
    final id = _employeeId(employee);
    if (id.isEmpty) return;
    final last = _currentIndex == _employees.length - 1;
    setState(() {
      _photographed.remove(id);
      _skipped.add(id);
      _notPhotographed.add(id);
      _currentImage = null;
      _backgroundRemovedForCurrentImage = false;
      _currentIndex = last ? _employees.length : _currentIndex + 1;
    });
    await _persistSession();
  }

  Future<void> _showReport() async {
    final photographed = _employees.where((t) => _photographed.contains(_employeeId(t))).toList();
    final skipped = _employees.where((t) => _skipped.contains(_employeeId(t))).toList();
    final pending = _employees.where((t) {
      final id = _employeeId(t);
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
            'تقرير جلسة تصوير الموظفين',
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
                    ...skipped.map((t) => ListTile(dense: true, title: Text(_employeeName(t), style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700, color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569))))),
                  ],
                  if (pending.isNotEmpty) ...[
                    const Text('المتبقون', style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w900)),
                    ...pending.map((t) => ListTile(dense: true, title: Text(_employeeName(t), style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700, color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569))))),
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
              _AnimatedBatchEmployeePhotosOrbIcon(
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
                      'التصوير الجماعي للموظفين',
                      style: TextStyle(fontFamily: 'Cairo', 
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'التقاط صور الموظفين ومعالجة الخلفية ورفعها مباشرة إلى EMIS',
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
        final employee = _currentEmployee;
        final photographedCount = _photographed.length;
        final skippedCount = _skipped.length;
        final remaining = _employees.length - photographedCount - skippedCount;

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
                              onPressed: _scanBusy || _saving || _processing ? null : _checkEmployeesMissingPhotosOnInit,
                              icon: const Icon(Icons.refresh_rounded), label: const Text('فحص الصور'),
                            )),
                            if (_employees.isNotEmpty && _scanReady)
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
                            Text('فحص الصور: $_scanDone / ${_allEmployeesRaw.length}',style:const TextStyle(fontFamily: 'Cairo', fontWeight:FontWeight.w900)),
                            LinearProgressIndicator(value:_allEmployeesRaw.isEmpty?null:_scanDone/_allEmployeesRaw.length),
                          ])),
                      if (_restoringSession)
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          child: LinearProgressIndicator(minHeight: 3, color: purpleNeon),
                        ),
                      if (_employees.isNotEmpty)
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
                                Expanded(child: _counter('المجموع', '${_employees.length}', purpleNeon)),
                                Expanded(child: _counter('تم التصوير', '$photographedCount', emeraldNeon)),
                                Expanded(child: _counter('متبقٍ', '$remaining', goldNeon)),
                                Expanded(child: _counter('متجاهل', '$skippedCount', const Color(0xFFEF4444))),
                              ],
                            ),
                          ),
                        ),
                      const SizedBox(height: 6),
                      Expanded(
                        child: employee == null
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Text(
                                    _scanBusy ? 'جارٍ التحقق من الصور...' : !_scanReady ? 'ابدأ فحص الصور واختر طريقة المتابعة.' : _employees.isEmpty ? 'لا توجد سجلات ضمن النطاق المختار' : 'اكتملت جلسة التصوير',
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
                                          'الموظف ${_currentIndex + 1} من ${_employees.length}',
                                          style: TextStyle(fontFamily: 'Cairo', 
                                            color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                            fontWeight: FontWeight.w900,
                                            fontSize: 12.5,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          _employeeName(employee),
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
                                            if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) ...[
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
                                          if (Platform.isWindows || Platform.isAndroid || Platform.isIOS || Platform.isLinux || Platform.isMacOS) ...[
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
                                          onPressed: _saving ? null : _skipCurrentEmployee,
                                          icon: const Icon(Icons.skip_next_rounded, color: Color(0xFFEF4444), size: 20),
                                          label: const Text(
                                            'تجاهل الموظف (غائب)',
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
                                          onPressed: _currentIndex <= 0 || _saving ? null : _previousEmployee,
                                          icon: const Icon(Icons.arrow_back_rounded, size: 18),
                                          label: const Text('الرجوع إلى الموظف السابق', style: TextStyle(fontFamily: 'Cairo', fontSize: 14.5, fontWeight: FontWeight.w900)),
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
                                              onPressed: _saving ? null : _nextEmployee,
                                              icon: _saving ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 20),
                                              label: Text(
                                                _saving ? 'جارٍ الحفظ...' : (_currentIndex == _employees.length - 1 ? 'حفظ الموظف وإنهاء' : 'حفظ الموظف والانتقال للتالي'),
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

class _AnimatedBatchEmployeePhotosOrbIcon extends StatelessWidget {
  final IconData icon;
  final Color primaryColor;
  final Color secondaryColor;
  final Animation<double> animation;
  final double size;

  const _AnimatedBatchEmployeePhotosOrbIcon({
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
                  painter: _BatchEmployeePhotosAtomOrbitPainter(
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

class _BatchEmployeePhotosAtomOrbitPainter extends CustomPainter {
  final double progress;
  final Color primaryColor;
  final Color secondaryColor;

  _BatchEmployeePhotosAtomOrbitPainter({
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
  bool shouldRepaint(covariant _BatchEmployeePhotosAtomOrbitPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
