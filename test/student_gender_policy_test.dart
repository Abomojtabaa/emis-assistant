import 'package:flutter_test/flutter_test.dart';
import '../lib/student_gender_policy.dart';

void main() {
  group('student gender policy', () {
    test('canonical numeric and textual student values', () {
      for (final value in [1, '1', '١', '۱', 'ذكر', 'Male', ' M ']) {
        expect(StudentGenderPolicy.studentCode(value), 1);
      }
      for (final value in [2, '2', '٢', '۲', 'أنثى', 'Female', 'F']) {
        expect(StudentGenderPolicy.studentCode(value), 2);
      }
      for (final value in [null, '', 0, 3, 'مختلطة', 'غير معروف']) {
        expect(StudentGenderPolicy.studentCode(value), isNull);
      }
    });
    test('school restrictions and mixed schools', () {
      for (final school in StudentSchoolGender.values) {
        expect(StudentGenderPolicy.requiresException(school, 1), school == StudentSchoolGender.girls);
        expect(StudentGenderPolicy.requiresException(school, 2), school == StudentSchoolGender.boys);
        expect(StudentGenderPolicy.requiresException(school, null), isFalse);
      }
    });
    test('school API shapes and unknown numeric codes', () {
      expect(StudentGenderPolicy.schoolTypeFromResponse({'gender': 1}), StudentSchoolGender.boys);
      expect(StudentGenderPolicy.schoolTypeFromResponse({'data': {'gender': '2'}}), StudentSchoolGender.girls);
      expect(StudentGenderPolicy.schoolTypeFromResponse({'gender': 'مختلطة'}), StudentSchoolGender.mixed);
      expect(StudentGenderPolicy.schoolTypeFromResponse({'gender': 3, 'genderName': 'مختلط'}), StudentSchoolGender.mixed);
      expect(StudentGenderPolicy.schoolTypeFromResponse({'gender': 3}), StudentSchoolGender.unknown);
      expect(StudentGenderPolicy.schoolTypeFromResponse({'gender': 3, 'id': 1}), StudentSchoolGender.unknown);
      expect(StudentGenderPolicy.schoolTypeFromResponse({'gender': {'id': 3, 'displayName': 'مختلطة'}}), StudentSchoolGender.mixed);
      expect(StudentGenderPolicy.schoolTypeFromResponse(null), StudentSchoolGender.unknown);
    });
    test('school-only and invalid lookup choices are not student choices', () {
      final options = StudentGenderPolicy.studentOptions([
        {'value': 'Male', 'displayName': 'ذكر'},
        {'value': 3, 'displayName': 'مختلط'},
        {'value': 2, 'displayName': 'أنثى'},
      ]);
      expect(options.map((item) => item['value']).toList(), [1, 2]);
      expect(StudentGenderPolicy.studentOptions(null).length, 2);
    });
    test('server validation message', () {
      expect(StudentGenderPolicy.serverMessage({'errors': {'gender': ['اختر الجنس']}}), 'اختر الجنس');
      expect(StudentGenderPolicy.serverMessage({'message': 'رفض الحفظ'}), 'رفض الحفظ');
      expect(StudentGenderPolicy.serverMessage({}), isNull);
    });
  });
}
