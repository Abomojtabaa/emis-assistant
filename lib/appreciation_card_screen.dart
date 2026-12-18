import 'emis_page_design.dart';
import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:file_picker/file_picker.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf/pdf.dart' as pdf;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'appreciation_certificate_card.dart';
import 'appreciation_wave_certificate_card.dart';
import 'student_name_formatter.dart';
import 'emis_file_storage.dart';

class AppreciationStudentLite {
  final String id;
  final String name;
  final String fullName;
  final String grade;
  final String section;
  final ImageProvider? photo;
  final String photoUrl;

  const AppreciationStudentLite({
    this.id = '',
    required this.name,
    this.fullName = '',
    required this.grade,
    required this.section,
    this.photo,
    this.photoUrl = '',
  });
}

class AppreciationCard extends StatelessWidget {
  final AppreciationStudentLite student;
  final String reason;
  final String schoolName;
  final String principalName;
  final ImageProvider? schoolLogo;
  final ImageProvider? signature;

  const AppreciationCard({
    super.key,
    required this.student,
    required this.reason,
    required this.schoolName,
    required this.principalName,
    this.schoolLogo,
    this.signature,
  });

  static const double width = 640;
  static const double height = 400;
  static const gold = Color(0xFFB88A3B);
  static const navy = Color(0xFF203A5B);
  static const cream = Color(0xFFFFFCF5);

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: SizedBox(
        width: width,
        height: height,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Stack(
            children: [
              const Positioned.fill(child: CustomPaint(painter: _ClassicCertificatePainter())),
              Padding(
                padding: const EdgeInsets.fromLTRB(34, 24, 34, 20),
                child: Column(
                  children: [
                    SizedBox(
                      height: 58,
                      child: Row(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              border: Border.all(color: gold, width: 1.5),
                            ),
                            child: ClipOval(
                              child: schoolLogo == null
                                  ? const Icon(Icons.school_rounded, color: navy, size: 28)
                                  : Image(image: schoolLogo as ImageProvider, fit: BoxFit.contain),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              schoolName.isEmpty ? 'إدارة المدرسة' : schoolName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.tajawal(
                                color: navy, fontSize: 17, fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF3E8CF),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: gold.withOpacity(.55)),
                            ),
                            child: Text('شهادة تقدير', style: GoogleFonts.tajawal(
                              color: navy, fontSize: 12, fontWeight: FontWeight.w800,
                            )),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 7),
                    Container(width: 180, height: 2, decoration: const BoxDecoration(
                      gradient: LinearGradient(colors: [Colors.transparent, gold, Colors.transparent]),
                    )),
                    const SizedBox(height: 13),
                    Text('شهادة شكر وتقدير',
                      style: GoogleFonts.tajawal(fontSize: 29, fontWeight: FontWeight.w900, color: navy)),
                    const SizedBox(height: 3),
                    Text('تتقدم إدارة المدرسة بخالص الشكر والتقدير إلى',
                      style: GoogleFonts.tajawal(fontSize: 13, color: const Color(0xFF6C7480), fontWeight: FontWeight.w600)),
                    const SizedBox(height: 5),
                    SizedBox(
                      width: double.infinity,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(student.name,
                          style: GoogleFonts.tajawal(fontSize: 27, fontWeight: FontWeight.w900, color: const Color(0xFF9A702C))),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text('الصف ${student.grade}   |   الشعبة ${student.section}',
                      style: GoogleFonts.tajawal(fontSize: 12, color: navy, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 12),
                    Expanded(
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF7F1E5),
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(color: gold.withOpacity(.35)),
                        ),
                        alignment: Alignment.center,
                        child: Text(reason.isEmpty ? 'تقديراً لجهوده وتميزه' : reason,
                          textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.tajawal(fontSize: 16, height: 1.5, color: const Color(0xFF39465A), fontWeight: FontWeight.w700)),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 58,
                      child: Row(
                        children: [
                          Expanded(child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              SizedBox(height: 30, child: signature == null ? const SizedBox() : Image(image: signature as ImageProvider, fit: BoxFit.contain)),
                              Container(width: 145, height: 1, color: gold),
                              const SizedBox(height: 3),
                              SizedBox(
                                width: double.infinity,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text('مدير المدرسة ${principalName.isEmpty ? '' : '/ $principalName'}',
                                    style: GoogleFonts.tajawal(fontSize: 11.5, color: navy, fontWeight: FontWeight.w800)),
                                ),
                              ),
                            ],
                          )),
                          const SizedBox(width: 22),
                          Container(width: 1, height: 45, color: gold.withOpacity(.45)),
                          const SizedBox(width: 22),
                          Expanded(child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              const Spacer(),
                              Text('مع أطيب الأمنيات بدوام النجاح والتفوق',
                                textAlign: TextAlign.center,
                                style: GoogleFonts.tajawal(fontSize: 11, color: const Color(0xFF7B6A4E), fontWeight: FontWeight.w600)),
                              const SizedBox(height: 5),
                              Text('${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}',
                                style: GoogleFonts.tajawal(fontSize: 10, color: navy, fontWeight: FontWeight.w700)),
                            ],
                          )),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClassicCertificatePainter extends CustomPainter {
  const _ClassicCertificatePainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = AppreciationCard.cream);
    final border = RRect.fromRectAndRadius(
      Rect.fromLTWH(9, 9, size.width - 18, size.height - 18),
      const Radius.circular(13),
    );
    canvas.drawRRect(border, Paint()
      ..color = AppreciationCard.gold
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(15, 15, size.width - 30, size.height - 30), const Radius.circular(9)),
      Paint()..color = AppreciationCard.gold.withOpacity(.32)..style = PaintingStyle.stroke..strokeWidth = .8,
    );
    final corner = Paint()
      ..color = AppreciationCard.gold.withOpacity(.65)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    for (final right in [false, true]) {
      for (final bottom in [false, true]) {
        canvas.save();
        canvas.translate(right ? size.width - 18 : 18, bottom ? size.height - 18 : 18);
        canvas.scale(right ? -1.0 : 1.0, bottom ? -1.0 : 1.0);
        final path = Path()
          ..moveTo(0, 32)
          ..quadraticBezierTo(0, 0, 32, 0)
          ..moveTo(5, 24)
          ..quadraticBezierTo(7, 7, 24, 5);
        canvas.drawPath(path, corner);
        canvas.restore();
      }
    }
    final topLine = Path()
      ..moveTo(80, 0)
      ..quadraticBezierTo(size.width / 2, 13, size.width - 80, 0);
    canvas.drawPath(topLine, Paint()
      ..color = AppreciationCard.gold.withOpacity(.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class AppreciationCardScreen extends StatefulWidget {
  final List<AppreciationStudentLite> students;
  final String token;
  final String schoolId;
  final String schoolName;

  const AppreciationCardScreen({
    super.key, required this.students, required this.token, required this.schoolId, this.schoolName = '',
  });

  @override
  State<AppreciationCardScreen> createState() => _AppreciationCardScreenState();
}

class _AppreciationCardScreenState extends State<AppreciationCardScreen> {
  final _reason = TextEditingController();
  final _school = TextEditingController();
  final _principal = TextEditingController();
  final _search = TextEditingController();
  final Set<String> _selected = {};
  // Local certificate-only photo overrides; never written back to EMIS or its cache.
  final Map<String, ImageProvider> _studentPhotoOverrides = {};
  late List<AppreciationStudentLite> _students;
  String? _gradeFilter;
  String? _sectionFilter;
  bool _loadingStudentData = false;
  ImageProvider? _logo;
  ImageProvider? _signature;
  ImageProvider? _stamp;
  int _template = 0;
  bool _busy = false;
  double _captureOpacity = 0.010;

  String get _principalThreePartName => composeThreePartStudentName(
        fullName: _principal.text,
      );

  String _key(AppreciationStudentLite s) => s.id.isNotEmpty ? s.id : '${s.name}|${s.grade}|${s.section}';
  List<AppreciationStudentLite> get _chosen => _students.where((s) => _selected.contains(_key(s))).toList();
  List<String> get _grades => (_students.map((s) => s.grade).where((v) => v.isNotEmpty && v != '—').toSet().toList()..sort());
  List<String> get _sections => (_students.where((s) => _gradeFilter == null || s.grade == _gradeFilter).map((s) => s.section).where((v) => v.isNotEmpty && v != '—').toSet().toList()..sort());
  List<AppreciationStudentLite> get _filteredStudents => _students.where((s) {
    if (_gradeFilter != null && s.grade != _gradeFilter) return false;
    if (_sectionFilter != null && s.section != _sectionFilter) return false;
    return s.name.toLowerCase().contains(_search.text.trim().toLowerCase());
  }).toList();

  @override
  void initState() {
    super.initState();
    _students = widget.students.map((student) {
      final threePartName = composeThreePartStudentName(
        fullName: student.fullName.isNotEmpty ? student.fullName : student.name,
      );
      return AppreciationStudentLite(
        id: student.id,
        name: threePartName.isNotEmpty ? threePartName : student.name,
        fullName: threePartName.isNotEmpty ? threePartName : student.name,
        grade: student.grade,
        section: student.section,
        photo: student.photo,
        photoUrl: student.photoUrl,
      );
    }).toList();
    _school.text = widget.schoolName;
    _loadSchoolAndStudentData();
  }

  @override
  void dispose() {
    _reason.dispose(); _school.dispose(); _principal.dispose(); _search.dispose();
    super.dispose();
  }

  String _clean(dynamic value) {
    if (value == null || value is Map || value is List) return '';
    final text = value.toString().trim();
    return text == 'null' || text == '-' ? '' : text;
  }

  String _first(Map data, List<String> keys) {
    for (final key in keys) {
      final value = _clean(data[key]);
      if (value.isNotEmpty && value != '0') return value;
    }
    return '';
  }

  dynamic _unwrap(dynamic value) {
    for (var i = 0; i < 4; i++) {
      if (value is Map && value['data'] != null) { value = value['data']; continue; }
      if (value is Map && value['result'] != null) { value = value['result']; continue; }
      break;
    }
    return value;
  }

  Future<void> _loadSchoolAndStudentData() async {
    setState(() => _loadingStudentData = true);
    try {
      // Use the same Authorization value as the other EMIS tools.
      final headers = {
        'Authorization': widget.token,
        'Accept': 'application/json',
      };
      // Refresh the student list directly from EMIS. The dashboard list may
      // be empty/stale when this tool opens, so do not depend on it alone.
      try {
        final studentsResponse = await http.get(
          Uri.parse('https://emis.moedu.gov.iq/api/student/getstudents?page=1&rowsPerPage=5000&sortBy=id&sortOrder=desc&entityId=${Uri.encodeQueryComponent(widget.schoolId)}'),
          headers: headers,
        ).timeout(const Duration(seconds: 30));
        if (studentsResponse.statusCode >= 200 && studentsResponse.statusCode < 300) {
          final payload = _unwrap(jsonDecode(utf8.decode(studentsResponse.bodyBytes)));
          dynamic records = payload;
          if (records is Map) {
            records = records['items'] ?? records['students'] ?? records['records'] ?? records['list'];
          }
          if (records is List && records.isNotEmpty) {
            String nestedText(dynamic raw, List<String> keys) {
              if (raw is Map) {
                final map = Map<String, dynamic>.from(raw);
                final direct = _first(map, keys);
                if (direct.isNotEmpty) return direct;
                return _first(map, ['name', 'title', 'displayName', 'label', 'arabicName']);
              }
              return _clean(raw);
            }
            String field(Map<String, dynamic> row, List<String> keys, {List<String> nestedKeys = const []}) {
              final direct = _first(row, keys);
              if (direct.isNotEmpty) return direct;
              for (final key in nestedKeys) {
                final nested = nestedText(row[key], const []);
                if (nested.isNotEmpty) return nested;
              }
              return '';
            }
            final refreshed = <AppreciationStudentLite>[];
            for (final raw in records.whereType<Map>()) {
              final row = Map<String, dynamic>.from(raw);
              final given = field(row, ['name', 'firstName', 'studentFirstName', 'first_name']);
              final father = field(row, ['fatherName', 'fatherFullName', 'father_name']);
              final grandfather = field(row, ['grandFatherName', 'grandfatherName', 'grandFatherFullName', 'grandfatherFullName', 'grand_father_name']);
              final fullFallback = field(row, [
                'fullName', 'studentName', 'full_name', 'displayName',
                'studentFullName', 'fullStudentName',
              ]);
              // Prefer EMIS's complete display name for compound-aware parsing.
              final studentName = composeThreePartStudentName(
                givenName: given,
                fatherName: father,
                grandfatherName: grandfather,
                fullName: fullFallback,
              );
              final fullStudentName = studentName;
              if (studentName.isEmpty) continue;
              final grade = field(
                row,
                ['studentStage', 'stageName', 'stageDisplayName', 'studentStageName', 'stage_name', 'stage'],
                nestedKeys: ['stageInfo', 'stageData'],
              );
              final section = field(
                row,
                ['classRoomName', 'classroomName', 'classRoom', 'classroom', 'classRoomDisplayName', 'class_name', 'sectionName'],
                nestedKeys: ['classRoomInfo', 'classroomInfo', 'classRoomData', 'section'],
              );
              final gradeId = field(row, ['stageId', 'studentStageId', 'stage_id']);
              final sectionId = field(row, ['classRoomId', 'classroomId', 'sectionId', 'class_room_id']);
              refreshed.add(AppreciationStudentLite(
                id: _first(row, ['id', 'studentId', 'studentID']),
                name: studentName,
                fullName: fullStudentName,
                grade: grade.isNotEmpty ? grade : (gradeId.isNotEmpty ? gradeId : '—'),
                section: section.isNotEmpty ? section : (sectionId.isNotEmpty ? sectionId : '—'),
                photoUrl: field(row, ['imageUrl', 'avatarUrl', 'photoUrl', 'image', 'photo', 'studentImage']),
              ));
            }
            if (refreshed.isNotEmpty && mounted) {
              setState(() {
                _students = refreshed;
                _selected.removeWhere((key) => !refreshed.any((student) => _key(student) == key));
              });
            }
          }
        } else {
          debugPrint('Appreciation students HTTP ${studentsResponse.statusCode}');
        }
      } catch (e) {
        debugPrint('Appreciation student list refresh failed: $e');
      }

      // Load official school record, including the principal/manager fields.
      try {
        final response = await http.get(
          Uri.parse('https://emis.moedu.gov.iq/api/school/getschoolinformation/${Uri.encodeComponent(widget.schoolId)}'),
          headers: headers,
        ).timeout(const Duration(seconds: 15));
        if (response.statusCode >= 200 && response.statusCode < 300) {
          final decoded = _unwrap(jsonDecode(utf8.decode(response.bodyBytes)));
          if (decoded is Map) {
            final school = Map<String, dynamic>.from(decoded);
            final schoolName = _first(school, ['schoolName', 'name', 'entityName', 'title', 'schoolArabicName']);
            final principal = _first(school, [
              'principalName', 'schoolPrincipalName', 'schoolDirectorName',
              'directorName', 'managerName', 'schoolManagerName',
              'headmasterName', 'responsibleName', 'directorFullName',
              'principalFullName', 'schoolManagerFullName', 'schoolHeadName',
            ]);
            final principalGiven = _first(school, [
              'principalFirstName', 'schoolPrincipalFirstName',
              'directorFirstName', 'managerFirstName',
            ]);
            final principalFather = _first(school, [
              'principalFatherName', 'schoolPrincipalFatherName',
              'directorFatherName', 'managerFatherName',
            ]);
            final principalGrandfather = _first(school, [
              'principalGrandfatherName', 'principalGrandFatherName',
              'schoolPrincipalGrandfatherName', 'directorGrandfatherName',
              'managerGrandfatherName',
            ]);
            final principalRecord = school['principal'] ?? school['manager'] ?? school['director'] ?? school['schoolManager'];
            final principalMap = principalRecord is Map
                ? Map<String, dynamic>.from(principalRecord)
                : <String, dynamic>{};
            final nestedGiven = _first(principalMap, ['firstName', 'givenName', 'principalFirstName']);
            final nestedFather = _first(principalMap, ['fatherName', 'fatherFirstName']);
            final nestedGrandfather = _first(principalMap, [
              'grandfatherName', 'grandFatherName', 'grandFatherFirstName',
            ]);
            final nestedPrincipal = principalRecord is Map
                ? _first(principalMap, ['fullName', 'name', 'employeeName', 'displayName'])
                : _clean(principalRecord);
            final resolvedPrincipal = composeThreePartStudentName(
              givenName: principalGiven.isNotEmpty ? principalGiven : nestedGiven,
              fatherName: principalFather.isNotEmpty ? principalFather : nestedFather,
              grandfatherName: principalGrandfather.isNotEmpty
                  ? principalGrandfather
                  : nestedGrandfather,
              fullName: principal.isNotEmpty ? principal : nestedPrincipal,
            );
            if (mounted) {
              if (schoolName.isNotEmpty) {
                _school.text = schoolName;
              } else if (_school.text.trim().isEmpty) {
                _school.text = widget.schoolName;
              }
              if (resolvedPrincipal.isNotEmpty) _principal.text = resolvedPrincipal;
            }
          }
        }
      } catch (e) {
        debugPrint('Appreciation school profile load failed: $e');
      }

      final prefs = await SharedPreferences.getInstance();
      final rawCache = prefs.getString('emis_student_images_cache_${widget.schoolId}') ?? '{}';
      dynamic decodedCache;
      try { decodedCache = jsonDecode(rawCache); } catch (_) { decodedCache = <String, dynamic>{}; }
      final imageCache = decodedCache is Map ? decodedCache : <String, dynamic>{};
      final updatedImageCache = <String, dynamic>{...imageCache};
      var next = 0;

      String photoValue(dynamic value) {
        if (value is String) return _clean(value);
        if (value is Map) {
          for (final key in ['url', 'path', 'imageUrl', 'fileUrl', 'content', 'base64']) {
            final found = photoValue(value[key]);
            if (found.isNotEmpty) return found;
          }
        }
        return '';
      }

      String imageUrlFrom(Map details) {
        for (final key in ['imageUrl', 'avatarUrl', 'photoUrl', 'image', 'photo', 'studentImage', 'imagePath', 'photoPath', 'picture', 'profileImage']) {
          final found = photoValue(details[key]);
          if (found.isNotEmpty) return found;
        }
        return '';
      }

      Future<ImageProvider?> loadPhoto(String rawUrl) async {
        final value = rawUrl.trim();
        if (value.isEmpty) return null;
        if (value.startsWith('data:image') && value.contains(',')) return _memoryImageFromDataUrl(value);
        final fullUrl = value.startsWith('http') ? value : 'https://emis.moedu.gov.iq' + (value.startsWith('/') ? '' : '/') + value;
        try {
          final response = await http.get(Uri.parse(fullUrl), headers: headers).timeout(const Duration(seconds: 15));
          if (response.statusCode == 200 && response.bodyBytes.isNotEmpty && img.decodeImage(response.bodyBytes) != null) {
            return MemoryImage(response.bodyBytes);
          }
          debugPrint('Appreciation student image rejected: HTTP ' + response.statusCode.toString() + ', ' + fullUrl);
        } catch (e) {
          debugPrint('Appreciation student image download failed: ' + e.toString());
        }
        return null;
      }

      Future<void> worker() async {
        while (true) {
          final index = next++;
          if (index >= _students.length) return;
          final student = _students[index];
          if (student.id.isEmpty) continue;
          var imageUrl = student.photoUrl.trim();
          if (imageUrl.isEmpty) imageUrl = photoValue(imageCache[student.id]);
          if (imageUrl.isEmpty) {
            try {
              final response = await http.get(Uri.parse('https://emis.moedu.gov.iq/api/student/getstudent/' + Uri.encodeComponent(student.id)), headers: headers).timeout(const Duration(seconds: 15));
              if (response.statusCode >= 200 && response.statusCode < 300) {
                final details = _unwrap(jsonDecode(utf8.decode(response.bodyBytes)));
                if (details is Map) imageUrl = imageUrlFrom(details);
              } else {
                debugPrint('Appreciation student details HTTP ' + response.statusCode.toString() + ' for ' + student.id);
              }
            } catch (e) {
              debugPrint('Appreciation student photo lookup failed for ' + student.id + ': ' + e.toString());
            }
          }
          final provider = await loadPhoto(imageUrl);
          _students[index] = AppreciationStudentLite(
            id: student.id, name: student.name, fullName: student.fullName,
            grade: student.grade, section: student.section,
            photo: provider, photoUrl: imageUrl,
          );
          if (provider != null) updatedImageCache[student.id] = imageUrl;
        }
      }
      await Future.wait(List.generate(_students.length < 4 ? _students.length : 4, (_) => worker()));
      await prefs.setString('emis_student_images_cache_' + widget.schoolId, jsonEncode(updatedImageCache));
    } catch (e) {
      debugPrint('Appreciation student data load failed: $e');
    } finally {
      if (mounted) setState(() => _loadingStudentData = false);
    }
  }

  ImageProvider? _memoryImageFromDataUrl(String value) {
    try {
      final comma = value.indexOf(',');
      if (comma < 0) return null;
      return MemoryImage(base64Decode(value.substring(comma + 1)));
    } catch (_) {
      return null;
    }
  }

  Future<ImageProvider?> _pickImage() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 90);
    return picked == null ? null : FileImage(File(picked.path));
  }

  ImageProvider? _studentPhoto(AppreciationStudentLite student) =>
      _studentPhotoOverrides[_key(student)] ?? student.photo;

  Future<void> _replaceStudentPhoto(
    AppreciationStudentLite student,
    ImageSource source,
  ) async {
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        imageQuality: 95,
      );
      if (picked == null || !mounted) return;
      final replacement = FileImage(File(picked.path));
      setState(() {
        _studentPhotoOverrides[_key(student)] = replacement;
        _previewStudent = student;
      });
      // Deliberately keep this image only as a certificate preview override.
      // The original EMIS photo, student record and image cache remain untouched.
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر اختيار صورة الطالب: $e')),
      );
    }
  }

  Widget _buildCertificate(AppreciationStudentLite? preview) {
    return SizedBox(
      width: 640,
      child: _template == 0
          ? AppreciationCard(
              student: preview ?? const AppreciationStudentLite(
                name: 'اسم الطالب', grade: '—', section: '—',
              ),
              reason: _reason.text,
              schoolName: _school.text.trim().isEmpty
                  ? 'إدارة المدرسة'
                  : _school.text.trim(),
              principalName: _principalThreePartName,
              schoolLogo: _logo,
              signature: _signature,
            )
          : _template == 1
              ? AppreciationCertificateCard(
                  schoolName: _school.text.trim().isEmpty
                      ? 'إدارة المدرسة'
                      : _school.text.trim(),
                  studentName: preview?.name ?? 'اسم الطالب',
                  gradeAndSection: preview == null
                      ? '—'
                      : '${preview.grade} / ${preview.section}',
                  reason: _reason.text,
                  principalName: _principalThreePartName,
                  date: '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}',
                  schoolLogo: _logo,
                  studentPhoto: preview == null ? null : _studentPhoto(preview),
                  principalSignature: _signature,
                  schoolStamp: _stamp,
                )
              : AppreciationWaveCertificateCard(
                  studentName: preview?.name ?? 'اسم الطالب',
                  reason: _reason.text,
                  principalName: _principalThreePartName,
                  date: '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}',
                  schoolLogo: _logo,
                  signature: _signature,
                ),
    );
  }

  Future<ui.Image> _captureCertificateImage(
    AppreciationStudentLite student,
  ) async {
    final captureKey = GlobalKey();
    final overlay = Overlay.of(context, rootOverlay: true);

    // Mount the certificate in the root overlay at a real, on-screen position.
    // The previous boundary lived inside an OverflowBox in the scrolling page;
    // it could be attached without ever receiving a painted OffsetLayer.
    final entry = OverlayEntry(
      builder: (overlayContext) => Positioned(
        left: 0,
        top: 0,
        child: IgnorePointer(
          child: Opacity(
            opacity: _captureOpacity,
            child: RepaintBoundary(
              key: captureKey,
              child: _buildCertificate(student),
            ),
          ),
        ),
      ),
    );

    overlay.insert(entry);
    try {
      // Allow layout, paint, and image-provider listeners to complete.
      await WidgetsBinding.instance.endOfFrame;
      await WidgetsBinding.instance.endOfFrame;

      final captureContext = captureKey.currentContext;
      if (captureContext == null) {
        throw StateError('لم يتم تركيب مساحة التقاط الشهادة.');
      }
      final renderObject = captureContext.findRenderObject();
      if (renderObject is! RenderRepaintBoundary || !renderObject.attached) {
        throw StateError('مساحة التقاط الشهادة غير متصلة بواجهة العرض.');
      }
      if (renderObject.debugNeedsPaint) {
        await WidgetsBinding.instance.endOfFrame;
      }
      if (renderObject.debugNeedsPaint || renderObject.layer == null) {
        throw StateError('لم تُنشأ طبقة الرسم الخاصة بالشهادة بعد.');
      }

      return await renderObject.toImage(pixelRatio: 3);
    } finally {
      entry.remove();
      entry.dispose();
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  Future<void> _export() async {
    final selected = List<AppreciationStudentLite>.from(_chosen);
    if (selected.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اختر طالباً واحداً على الأقل')),
      );
      return;
    }

    setState(() => _busy = true);
    final files = <File>[];
    var stage = 'تهيئة إنشاء البطاقة';
    try {
      for (var i = 0; i < selected.length; i++) {
        final student = selected[i];
        stage = 'تحميل صور الشهادة';
        for (final provider in [
          _studentPhoto(student),
          _logo,
          _signature,
          _stamp,
        ]) {
          if (provider != null) {
            try {
              await precacheImage(provider, context);
            } catch (e) {
              debugPrint('Certificate image preload skipped: $e');
            }
          }
        }

        stage = 'رسم شهادة الطالب ' + student.name;
        final capturedImage = await _captureCertificateImage(student);
        try {
          stage = 'قراءة بيانات الصورة الخام';
          final rgbaData = await capturedImage.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          if (rgbaData == null) {
            throw StateError('تعذر قراءة بيانات بكسلات الشهادة.');
          }

          stage = 'ترميز صورة الشهادة بصيغة PNG';
          final rgbaBytes = Uint8List.fromList(
            rgbaData.buffer.asUint8List(
              rgbaData.offsetInBytes,
              rgbaData.lengthInBytes,
            ),
          );
          final raster = img.Image.fromBytes(
            width: capturedImage.width,
            height: capturedImage.height,
            bytes: rgbaBytes.buffer,
            order: img.ChannelOrder.rgba,
          );
          final pngBytes = img.encodePng(raster);

          stage = 'حفظ صورة الشهادة';
          final fileName = 'appreciation_${i + 1}.png';
          final savedPath = await EmisFileStorage.saveBytes(
            dialogTitle: 'اختر مكان حفظ بطاقة الشكر بصيغة PNG',
            fileName: fileName,
            bytes: Uint8List.fromList(pngBytes),
          );
          if (savedPath == null || savedPath.trim().isEmpty) {
            stage = 'ألغى المستخدم حفظ بطاقة PNG';
            break;
          }
          files.add(File(savedPath));
        } finally {
          capturedImage.dispose();
        }
      }

      if (files.isEmpty) {
        stage = 'تم إلغاء حفظ بطاقات PNG';
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('لم يتم حفظ أي بطاقة PNG.')),
          );
        }
        return;
      }
      stage = 'اكتمل حفظ البطاقات على الجهاز';
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تم حفظ ${files.length} بطاقة PNG في المواقع التي اخترتها.')),
        );
      }
    } catch (e, stackTrace) {
      debugPrint('Appreciation PNG export failed at [' + stage + ']: $e');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 8),
            content: Text('تعذر إنشاء PNG (' + stage + '): $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportPdf() async {
    final selected = List<AppreciationStudentLite>.from(_chosen);
    if (selected.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اختر طالباً واحداً على الأقل')),
      );
      return;
    }

    setState(() => _busy = true);
    var stage = 'تهيئة ملف PDF';
    try {
      final document = pw.Document();

      for (final student in selected) {
        stage = 'تحميل صور الشهادة';
        for (final provider in [
          _studentPhoto(student),
          _logo,
          _signature,
          _stamp,
        ]) {
          if (provider != null) {
            try {
              await precacheImage(provider, context);
            } catch (e) {
              debugPrint('PDF certificate image preload skipped: $e');
            }
          }
        }

        stage = 'رسم شهادة الطالب ' + student.name;
        final capturedImage = await _captureCertificateImage(student);
        try {
          stage = 'قراءة بيانات صورة الشهادة';
          final rgbaData = await capturedImage.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          if (rgbaData == null) {
            throw StateError('تعذرت قراءة بيانات صورة الشهادة.');
          }

          stage = 'تحويل الشهادة إلى صورة للطباعة داخل PDF';
          final rgbaBytes = Uint8List.fromList(
            rgbaData.buffer.asUint8List(
              rgbaData.offsetInBytes,
              rgbaData.lengthInBytes,
            ),
          );
          final raster = img.Image.fromBytes(
            width: capturedImage.width,
            height: capturedImage.height,
            bytes: rgbaBytes.buffer,
            order: img.ChannelOrder.rgba,
          );
          final jpegBytes = Uint8List.fromList(
            img.encodeJpg(raster, quality: 96),
          );
          final pdfImage = pw.MemoryImage(jpegBytes);
          const pageWidth = 640.0;
          final pageHeight =
              pageWidth * capturedImage.height / capturedImage.width;

          document.addPage(
            pw.Page(
              pageFormat: pdf.PdfPageFormat(
                pageWidth,
                pageHeight,
                marginAll: 0,
              ),
              build: (context) => pw.SizedBox(
                width: pageWidth,
                height: pageHeight,
                child: pw.Image(pdfImage, fit: pw.BoxFit.fill),
              ),
            ),
          );
        } finally {
          capturedImage.dispose();
        }
      }

      stage = 'حفظ ملف PDF';
      final pdfBytes = await document.save();
      if (pdfBytes.isEmpty) {
        throw StateError('تم إنشاء ملف PDF فارغ.');
      }
      final fileName = 'appreciation_certificates.pdf';
      final savedPath = await EmisFileStorage.saveBytes(
        dialogTitle: 'اختر مكان حفظ بطاقات الشكر بصيغة PDF',
        fileName: fileName,
        bytes: pdfBytes,
      );
      if (savedPath == null || savedPath.trim().isEmpty) {
        stage = 'ألغى المستخدم حفظ ملف PDF';
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تم إلغاء حفظ ملف PDF.')),
          );
        }
        return;
      }

      stage = 'اكتمل حفظ ملف PDF على الجهاز';
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تم حفظ ملف PDF بنجاح في: $savedPath')),
        );
      }
    } catch (e, stackTrace) {
      debugPrint('Appreciation PDF export failed at [' + stage + ']: $e');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 8),
            content: Text('تعذر إنشاء PDF (' + stage + '): $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

    AppreciationStudentLite? _previewStudent;

  @override
  Widget build(BuildContext context) {
    final preview = _previewStudent ?? (_chosen.isEmpty ? null : _chosen.first);
    final filtered = _filteredStudents;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: EmisPageScaffold(
        appBar: EmisPageAppBar(icon: Icons.workspace_premium_rounded, title: const Text('بطاقة شكر وتقدير')),
        body: Stack(
          children: [
            ListView(padding: const EdgeInsets.all(16), children: [
              Center(child: FittedBox(child: _buildCertificate(preview))),
              const SizedBox(height: 18),
              const EmisSection(title: 'إعدادات بطاقة الشكر والتقدير', icon: Icons.workspace_premium_rounded, children: []),
          DropdownButtonFormField<int>(
            value: _template,
            decoration: const InputDecoration(labelText: 'قالب البطاقة', border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(value: 0, child: Text('القالب الأول — الكريمي والذهبي')),
              DropdownMenuItem(value: 1, child: Text('القالب الثاني — الكحلي والذهبي')),
              DropdownMenuItem(value: 2, child: Text('القالب الثالث — الأزرق والأبيض (الشعار)')),
            ],
            onChanged: (v) => setState(() => _template = v ?? 0),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: _gradeFilter,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'الصف الدراسي', border: OutlineInputBorder()),
            items: [const DropdownMenuItem<String>(value: null, child: Text('جميع الصفوف')), ..._grades.map((v) => DropdownMenuItem(value: v, child: Text(v)))],
            onChanged: (v) => setState(() { _gradeFilter = v; _sectionFilter = null; }),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: _sectionFilter,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'الشعبة', border: OutlineInputBorder()),
            items: [const DropdownMenuItem<String>(value: null, child: Text('جميع الشُعب')), ..._sections.map((v) => DropdownMenuItem(value: v, child: Text(v)))],
            onChanged: (v) => setState(() => _sectionFilter = v),
          ),
          const SizedBox(height: 10),
          TextField(controller: _search, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'البحث عن طالب', prefixIcon: Icon(Icons.search), border: OutlineInputBorder())),
          const Padding(
            padding: EdgeInsets.only(bottom: 6),
            child: Text(
              'لاستبدال صورة طالب في الشهادة، اضغط أيقونة الصورة بجانب اسمه. التغيير خاص بالشهادة ولا يغيّر صورة الطالب في EMIS.',
              style: TextStyle(fontSize: 12),
            ),
          ),
          Row(children: [
            Expanded(child: Text('الطلاب المحددون: ${_chosen.length}${_loadingStudentData ? ' • جاري تحميل بيانات وصور الطلاب...' : ''}')),
            TextButton(onPressed: filtered.isEmpty ? null : () => setState(() {
              final keys = filtered.map(_key).toSet();
              if (keys.every(_selected.contains)) { _selected.removeAll(keys); } else { _selected.addAll(keys); }
            }), child: const Text('تحديد / إلغاء المعروض')),
          ]),
          Container(height: 230, decoration: BoxDecoration(border: Border.all(color: Theme.of(context).dividerColor), borderRadius: BorderRadius.circular(12)),
            child: ListView(children: filtered.map((s) => CheckboxListTile(
              dense: true, value: _selected.contains(_key(s)),
              title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              secondary: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    backgroundImage: _studentPhoto(s),
                    child: _studentPhoto(s) == null ? const Icon(Icons.person_outline) : null,
                  ),
                  PopupMenuButton<ImageSource>(
                    tooltip: 'استبدال صورة الطالب للشهادة',
                    icon: const Icon(Icons.add_a_photo_outlined, size: 20),
                    onSelected: (source) => _replaceStudentPhoto(s, source),
                    itemBuilder: (context) => const [
                      PopupMenuItem(
                        value: ImageSource.camera,
                        child: Row(children: [
                          Icon(Icons.photo_camera_outlined),
                          SizedBox(width: 8),
                          Text('التقاط صورة بالكاميرا'),
                        ]),
                      ),
                      PopupMenuItem(
                        value: ImageSource.gallery,
                        child: Row(children: [
                          Icon(Icons.photo_library_outlined),
                          SizedBox(width: 8),
                          Text('اختيار صورة من الجهاز'),
                        ]),
                      ),
                    ],
                  ),
                ],
              ),
              subtitle: Text('الصف ${s.grade} • الشعبة ${s.section}'),
              onChanged: (v) => setState(() { if (v == true) { _selected.add(_key(s)); } else { _selected.remove(_key(s)); } _previewStudent = _chosen.isEmpty ? null : _chosen.first; }),
            )).toList())),
          const SizedBox(height: 12),
          TextField(controller: _school, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'اسم المدرسة (مستورد من بيانات EMIS)', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(controller: _reason, maxLines: 3, maxLength: 140, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'سبب الشكر والتقدير', border: OutlineInputBorder())),
          Wrap(
            spacing: 8,
            children: ['تفوقه الدراسي المتميز', 'حسن أخلاقه وانضباطه', 'مشاركته الفاعلة في الأنشطة', 'مساعدته لزملائه']
                .map((r) => ActionChip(
                      label: Text(r),
                      onPressed: () => setState(() => _reason.text = r),
                    ))
                .toList(),
          ),
          const SizedBox(height: 12),
          TextField(controller: _principal, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'اسم المدير (مستورد من بيانات المدرسة إن توفر)', border: OutlineInputBorder())),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(onPressed: () async { final p = await _pickImage(); if (p != null) setState(() => _logo = p); }, icon: const Icon(Icons.image_outlined), label: const Text('شعار المدرسة')),
            OutlinedButton.icon(onPressed: () async { final p = await _pickImage(); if (p != null) setState(() => _signature = p); }, icon: const Icon(Icons.draw_outlined), label: const Text('توقيع المدير')),
            if (_template == 1)
              OutlinedButton.icon(onPressed: () async { final p = await _pickImage(); if (p != null) setState(() => _stamp = p); }, icon: const Icon(Icons.verified_outlined), label: const Text('الختم الرسمي')),
          ]),
          const SizedBox(height: 16),
          Card(
            margin: const EdgeInsets.only(top: 14),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'شفافية مساحة الالتقاط (للاختبار)',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      Text(
                        _captureOpacity.toStringAsFixed(3),
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(
                          fontFeatures: [ui.FontFeature.tabularFigures()],
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: _captureOpacity,
                    min: 0.001,
                    max: 1.0,
                    divisions: 999,
                    label: _captureOpacity.toStringAsFixed(3),
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _captureOpacity = value),
                  ),
                  const Text(
                    'غيّر القيمة ثم جرّب إنشاء PNG أو PDF. القيمة تؤثر في طبقة الالتقاط المؤقتة فقط، ولا يفترض أن تغيّر ألوان الشهادة المحفوظة.',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: _busy ? null : _exportPdf,
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('حفظ البطاقات PDF على الجهاز'),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _export,
                icon: const Icon(Icons.image_outlined),
                label: const Text('حفظ البطاقات PNG على الجهاز'),
              ),
            ],
          ),
            ]),
          ],
        ),
      ),
    );
  }
}
