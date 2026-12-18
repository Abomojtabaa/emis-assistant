import 'package:flutter_test/flutter_test.dart';
import '../lib/staff_export_fields.dart';
import '../lib/student_export_fields.dart';

void main() {
  const values = StudentExportValues(catalogs:{}, geography:[
    {'id':1,'name':'العراق','children':[
      {'id':2,'name':'القادسية','children':[{'id':3,'name':'الديوانية'}]},
    ]},
  ],roomsByStage:{});

  test('staff field selection includes all edit fields and merges only name parts', () {
    final all = staffExportFields(mergeName:false);
    final merged = staffExportFields(mergeName:true);
    expect(all.map((f)=>f.key).toSet().length,all.length);
    expect(merged.length,all.length-5);
    expect(merged.map((f)=>f.key),containsAll([
      'motherName','identification.idNumber','familyNumber','positionType',
      'employmentStatusReason','assignedEntityName','specialization',
      'emergencyContactPhoneNumber','geo.0','address.email','imageUrl',
    ]));
  });

  test('read actual nested identification, address, employment history and names', () {
    final row = normalizeStaffForExport({
      'name':'أحمد','fatherName':'علي','grandFatherName':'حسن',
      'fathersGrandFatherName':'محمود','surName':'التميمي',
      'identification':{'IdNumber':'001234567890'},
      'address':{'countryStructureId':3,'branch':'001','neighborhood':'حي 2'},
      'currentEmploymentPosition':'مدرس',
      'employmentStatuses':[{'statusType':'Active','reason':'سبب','assignedEntityName':'جهة'}],
      'employmentPositions':[{'position':'مدير'}],
    });
    String read(String key)=>staffExportValue(
      staffExportFields(mergeName:false).firstWhere((f)=>f.key==key),row,values);
    expect(staffExportName(row,mergeName:true),'أحمد علي حسن محمود التميمي');
    expect(staffExportName(row,mergeName:false),'أحمد علي حسن التميمي');
    expect(read('identification.idNumber'),'001234567890');
    expect(read('address.address1'),'001');
    expect(read('address.address2'),'حي 2');
    expect(read('geo.0'),'العراق');
    expect(read('geo.2'),'الديوانية');
    expect(read('employmentStatus'),'مستمر');
    expect(read('employmentStatusReason'),'سبب');
    expect(read('assignedEntityName'),'جهة');
    expect(read('positionType'),'مدرس');
    expect(read('currentPosition'),'مدير');
    expect(read('address.email'),'');
  });

  test('guest aliases preserve local values without inventing name parts', () {
    final row=normalizeStaffForExport({'name':'سارة ناظم عبد الكريم',
      'specialty':'اللغة العربية','phone':'07700000001','nationalId':'001234567890'},guest:true);
    expect(staffExportName(row,mergeName:true),'سارة ناظم عبد الكريم');
    expect(row['name'],isNull);
    expect(row['specialization'],'اللغة العربية');
    expect(row['address']['mobilePhoneNumber'],'07700000001');
    expect(row['identification']['idNumber'],'001234567890');
    expect(staffExportFields(mergeName:false,guest:true,isTeacher:false).map((f)=>f.key),contains('department'));
  });
}
