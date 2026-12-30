import 'exam_card_screen.dart';
import 'emis_page_design.dart';
import 'oral_exam_screen.dart';
import 'timetable_screen.dart';
import 'package:flutter/material.dart';

import 'appreciation_card_screen.dart';
import 'emis_archive_screen.dart';
import 'student_excel_export_screen.dart';
import 'staff_excel_export_screen.dart';
import 'student_information_card_screen.dart';
import 'student_name_formatter.dart';
import 'official_letters_screen.dart';

class AdministrativeHubScreen extends StatelessWidget {
  final String token;
  final String schoolId;
  final String schoolName;
  final List<dynamic> allStudents;

  const AdministrativeHubScreen({
    super.key,
    required this.token,
    required this.schoolId,
    required this.schoolName,
    required this.allStudents,
  });

  String _value(dynamic value) {
    if (value == null || value is Map || value is List) return '';
    final text = value.toString().trim();
    return text == 'null' || text == '-' ? '' : text;
  }

  String _first(Map<String, dynamic> student, List<String> keys) {
    for (final key in keys) {
      final value = _value(student[key]);
      if (value.isNotEmpty && value != '0') return value;
    }
    return '';
  }

  List<AppreciationStudentLite> _appreciationStudents() {
    String threePartName(Map<String, dynamic> student) {
      return composeThreePartStudentName(
        givenName: _first(student, [
          'name', 'firstName', 'studentFirstName', 'first_name',
        ]),
        fatherName: _first(student, [
          'fatherName', 'fatherFullName', 'father_name',
        ]),
        grandfatherName: _first(student, [
          'grandFatherName', 'grandfatherName', 'grandFatherFullName',
          'grandfatherFullName', 'grand_father_name',
        ]),
        fullName: _first(student, [
          'fullName', 'studentName', 'displayName', 'studentFullName',
          'fullStudentName', 'full_name',
        ]),
        additionalNames: [
          _first(student, [
            'greatGrandFatherName', 'greatGrandfatherName',
            'great_grand_father_name',
          ]),
          _first(student, ['familyName', 'lastName', 'surname']),
        ].where((part) => part.isNotEmpty).toList(),
      );
    }

    return allStudents.whereType<Map>().map((raw) {
      final student = Map<String, dynamic>.from(raw);
      final name = threePartName(student);
      if (name.isEmpty) return null;
      final grade = _first(student, [
        'studentStage', 'stageName', 'stage', 'stageDisplayName',
      ]);
      final section = _first(student, [
        'classRoomName', 'classRoom', 'classroom', 'classRoomDisplayName',
      ]);
      return AppreciationStudentLite(
        id: _value(student['id']),
        name: name,
        fullName: composeFullStudentName(
          givenName: _first(student, [
            'name', 'firstName', 'studentFirstName', 'first_name',
          ]),
          fatherName: _first(student, [
            'fatherName', 'fatherFullName', 'father_name',
          ]),
          grandfatherName: _first(student, [
            'grandFatherName', 'grandfatherName', 'grandFatherFullName',
            'grandfatherFullName', 'grand_father_name',
          ]),
          fullName: _first(student, [
            'fullName', 'studentName', 'displayName', 'studentFullName',
            'fullStudentName', 'full_name',
          ]),
          additionalNames: [
            _first(student, [
              'greatGrandFatherName', 'greatGrandfatherName',
              'great_grand_father_name',
            ]),
            _first(student, ['familyName', 'lastName', 'surname']),
          ],
        ),
        grade: grade.isEmpty ? '—' : grade,
        section: section.isEmpty ? '—' : section,
        photoUrl: _first(student, [
          'imageUrl', 'avatarUrl', 'photoUrl', 'image', 'photo',
        ]),
      );
    }).whereType<AppreciationStudentLite>().toList();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final foreground = isDark ? Colors.white : const Color(0xFF0F172A);
    final muted = isDark ? Color(0xFFD9DFEF) : const Color(0xFF475569);

    void open(Widget page) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    }

    Widget toolCard({
      required String title,
      required String subtitle,
      required IconData icon,
      required Color accent,
      required VoidCallback onTap,
    }) {
      return Card(
        color: isDark ? const Color(0xFF141829) : Colors.white,
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: accent.withOpacity(isDark ? .42 : .24),
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    color: accent.withOpacity(.13),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(icon, color: accent, size: 29),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(fontFamily: 'Cairo', 
                          color: foreground,
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        subtitle,
                        style: TextStyle(fontFamily: 'Cairo', 
                          color: muted,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(Icons.chevron_left_rounded, color: accent),
              ],
            ),
          ),
        ),
      );
    }

    return Directionality(
      textDirection: TextDirection.rtl,
      child: EmisPageScaffold(
        backgroundColor:
            isDark ? const Color(0xFF070913) : const Color(0xFFF2F5FA),
        appBar: EmisPageAppBar(icon: Icons.admin_panel_settings_rounded, 
          title: const Text('إداريات'),
          centerTitle: true,
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topRight,
                  end: Alignment.bottomLeft,
                  colors: [
                    Color(0xFF4C1D75),
                    Color(0xFF30204C),
                    Color(0xFF163D46),
                  ],
                ),
                borderRadius: BorderRadius.circular(22),
              ),
              child: const Row(
                children: [
                  Icon(
                    Icons.admin_panel_settings_rounded,
                    color: Colors.white,
                    size: 42,
                  ),
                  SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'الأدوات الإدارية',
                          style: TextStyle(fontFamily: 'Cairo', 
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'إدارة ملفات الطلاب وإصدار البطاقات والاستمارات',
                          style: TextStyle(fontFamily: 'Cairo', 
                            color: Color(0xFFD9DFEF),
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            toolCard(
              title: 'المخاطبات والكتب الرسمية',
              subtitle:
                  'إصدار كتب استدعاء ولي أمر وفحص ومعالجة وتأييد استمرارية للطلاب والمعلمين والموظفين، مع الشعار وحفظ الجهات بصيغة PDF.',
              icon: Icons.description_rounded,
              accent: const Color(0xFF7C3AED),
              onTap: () => open(OfficialLettersScreen(
                token: token,
                schoolId: schoolId,
                schoolName: schoolName,
                allStudents: allStudents,
              )),
            ),
            toolCard(
              title: 'إدارة الجداول المدرسية',
              subtitle: 'استيراد توزيع المدرسين والنصاب، إنشاء الجدول الذكي، القيود والتعديل والأرشفة، وتصدير Excel وPDF.',
              icon: Icons.calendar_month_rounded,
              accent: const Color(0xFF0D9488),
              onTap: () => open(TimetableScreen(
                token: token, schoolId: schoolId, schoolName: schoolName,
              )),
            ),
            toolCard(
              title: 'البطاقات الامتحانية',
              subtitle: 'ترتيب المواد والطلاب ومعاينة بطاقات A4 وحفظ ملف PDF لكل شعبة.',
              icon: Icons.assignment_outlined,
              accent: const Color(0xFF086864),
              onTap: () => open(ExamCardScreen(
                token: token, schoolId: schoolId, schoolName: schoolName,
                allStudents: allStudents,
              )),
            ),
            toolCard(
              title: 'كشوف الامتحانات الشفوية',
              subtitle: 'نماذج نصف السنة والدور الأول، وتوزيع الدرجات، وتصدير PDF وExcel مع شعار الوزارة.',
              icon: Icons.record_voice_over,
              accent: const Color(0xFF2563EB),
              onTap: () => open(OralExamScreen(
                token: token, schoolId: schoolId, schoolName: schoolName,
                allStudents: allStudents,
              )),
            ),
            toolCard(
              title: 'تصدير كشوفات الطلاب إلى Excel',
              subtitle:
                  'إنشاء ملفات A4 باتجاه RTL، واختيار بيانات الطلاب والصور، مع ملف مستقل لكل شعبة.',
              icon: Icons.table_view_rounded,
              accent: const Color(0xFF14B8A6),
              onTap: () => open(StudentExcelExportScreen(
                token: token,
                schoolId: schoolId,
                allStudents: allStudents,
              )),
            ),
            toolCard(
              title: 'تصدير كشوفات المعلمين إلى Excel',
              subtitle: 'اختيار جميع حقول المعلم أو بعضها، ودمج الاسم الرباعي واللقب.',
              icon: Icons.table_view_rounded,
              accent: const Color(0xFF3B82F6),
              onTap: () => open(StaffExcelExportScreen(
                isTeacher: true, token: token, schoolId: schoolId, schoolName: schoolName,
              )),
            ),
            toolCard(
              title: 'تصدير كشوفات الموظفين إلى Excel',
              subtitle: 'اختيار جميع حقول الموظف أو بعضها، ودمج الاسم الرباعي واللقب.',
              icon: Icons.table_view_rounded,
              accent: const Color(0xFF10B981),
              onTap: () => open(StaffExcelExportScreen(
                isTeacher: false, token: token, schoolId: schoolId, schoolName: schoolName,
              )),
            ),
            toolCard(
              title: 'أرشفة بيانات الطلاب في EMIS',
              subtitle:
                  'إنشاء استمارات أرشفة فردية حسب الشعبة أو الصف الكامل أو المدرسة بالكامل، مع استيراد البيانات والصور.',
              icon: Icons.archive_rounded,
              accent: const Color(0xFF0B86C8),
              onTap: () => open(EmisArchiveScreen(
                token: token,
                schoolId: schoolId,
                schoolName: schoolName,
                type: EmisArchiveType.students,
                records: allStudents,
              )),
            ),
            toolCard(
              title: 'بطاقة معلومات الطالب',
              subtitle:
                  'إنشاء بطاقات تعريفية فردية للطلاب مع تخصيص الحقول والتصميم والشعار والطباعة.',
              icon: Icons.badge_rounded,
              accent: const Color(0xFFEC4899),
              onTap: () => open(StudentInformationCardScreen(
                token: token,
                schoolId: schoolId,
                allStudents: allStudents,
              )),
            ),
            toolCard(
              title: 'بطاقة شكر وتقدير',
              subtitle:
                  'إنشاء شهادة شكر فردية أو جماعية مع شعار المدرسة وصورة الطالب والتوقيع ومشاركة البطاقات.',
              icon: Icons.workspace_premium_rounded,
              accent: const Color(0xFFD9A441),
              onTap: () => open(AppreciationCardScreen(
                students: _appreciationStudents(),
                token: token,
                schoolId: schoolId,
                schoolName: schoolName,
              )),
            ),
          ],
        ),
      ),
    );
  }
}
