import 'package:flutter_test/flutter_test.dart';
import '../lib/student_export_fields.dart';

void main() {
  test('export fields are unique and cover conditional identity and location fields', () {
    final fields = studentExportGroups.values.expand((f) => f).toList();
    expect(fields.map((f) => f.key).toSet().length, fields.length);
    expect(fields.map((f) => f.label).toSet().length, fields.length);
    expect(fields.map((f) => f.key), containsAll([
      'identification.idNumber', 'fatherIdentification.idNumber',
      'geo.0', 'geo.3', 'address.quarter', 'ageExceptionReason',
      'genderExceptionReason', 'stageId', 'classRoomId',
    ]));
  });
  test('nested IDs stay text and geography is read from the student', () {
    const values = StudentExportValues(catalogs: {
      'gender': [{'id': 2, 'name': 'أنثى'}],
    }, geography: [
      {'id': 1, 'name': 'العراق', 'children': [
        {'id': 2, 'name': 'القادسية', 'children': [
          {'id': 3, 'name': 'الديوانية', 'children': [{'id': 4, 'name': 'المركز'}]},
        ]},
      ]},
    ], roomsByStage: {});
    final student = <String,dynamic>{
      'gender': 2, 'identification': {'idNumber': '001234567890'},
      'fatherIdentification': {'idNumber': '009876543210'},
      'address': {'countryStructureId': 4, 'quarter': '001'},
      'isDroppedOutFromSchool': false,
    };
    expect(values.read(const StudentExportField('gender','الجنس','gender'),student),'أنثى');
    expect(values.read(const StudentExportField('identification.idNumber','الهوية'),student),'001234567890');
    expect(values.read(const StudentExportField('fatherIdentification.idNumber','هوية الأب'),student),'009876543210');
    expect(values.read(const StudentExportField('geo.0','الدولة'),student),'العراق');
    expect(values.read(const StudentExportField('geo.3','الناحية'),student),'المركز');
    expect(values.read(const StudentExportField('address.quarter','المحلة'),student),'001');
    expect(values.read(const StudentExportField('address.street','زقاق'),student),'');
    expect(values.read(const StudentExportField('isDroppedOutFromSchool','متسرب'),student),'لا');
  });

  test('merged name includes all four given names and the surname once', () {
    expect(mergedStudentExportName({
      'name':'أحمد','fatherName':'علي','grandFatherName':'حسن',
      'fathersGrandFatherName':'محمود','surName':'التميمي',
    }), 'أحمد علي حسن محمود التميمي');
    expect(mergedStudentExportName({'fullName':'عبد الله علي حسن محمود التميمي'}),
      'عبد الله علي حسن محمود التميمي');
    expect(mergedStudentExportName({'name':'أحمد علي حسن محمود','surName':'التميمي'},guest:true),
      'أحمد علي حسن محمود التميمي');
  });

  test('select all keeps every non-name field when names are merged', () {
    final all = studentExportGroups.values.expand((f) => f).map((f) => f.key).toSet();
    final separate = selectedStudentExportFields(all, mergeName:false);
    final merged = selectedStudentExportFields(all, mergeName:true);
    expect(separate.length, all.length);
    expect(merged.length, all.length - 5);
    expect(merged.map((f) => f.key), isNot(contains('surName')));
    expect(merged.map((f) => f.key), containsAll(['motherName','mothersFatherName','geo.0']));
    expect(selectedStudentExportFields({}, mergeName:true), isEmpty);
  });
}
