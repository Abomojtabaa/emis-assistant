import 'package:flutter_test/flutter_test.dart';
import 'package:iraq_emis/national_id_form_import.dart';

void main() {
  // Entirely synthetic fixtures; never include a real identity or portrait.
  const data = <String, String>{
    'authentication': 'BAC',
    'dg1': 'OK',
    'dg11': 'OK',
    'issuer': 'IRQ',
    'nationalNumberStatus': 'OK',
    'nationalNumber': '200000000001',
    'birth': '000101',
    'gender': 'MALE',
    'nationality': 'IRQ',
    'fullName': 'نور الدين أحمد خالد  مثال',
    'motherAndFatherName': 'مريم عبد الله',
    'placeOfBirth': 'مدينة افتراضية',
  };

  test('proposes a separate surname and keeps the known two-word first name', () {
    final fields = NationalIdFormImport.propose(data);
    expect(fields['name'], 'نور الدين');
    expect(fields['fatherName'], 'أحمد');
    expect(fields['grandFatherName'], 'خالد');
    expect(fields['surName'], 'مثال');
    expect(fields['fathersGrandFatherName'], '');
    expect(fields['mothersGrandFatherName'], '');
    expect(fields['motherName'], 'مريم');
    expect(fields['mothersFatherName'], 'عبد الله');
    expect(fields['dateOfBirth'], '2000-01-01');
  });

  test('does not guess a name without the observed delimiter', () {
    final fields = NationalIdFormImport.propose({...data, 'fullName': 'نور الدين أحمد خالد مثال'});
    expect(fields['surName'], '');
    expect(fields['grandFatherName'], '');
  });

  test('does not infer year if prefix and MRZ disagree', () {
    final fields = NationalIdFormImport.propose({...data, 'birth': '990101'});
    expect(fields['dateOfBirth'], '');
  });

  test('only authenticated Iraqi identity with the national number can be imported', () {
    expect(NationalIdFormImport.eligible(data), isTrue);
    expect(NationalIdFormImport.eligible({...data, 'authentication': 'NONE'}), isFalse);
    expect(NationalIdFormImport.eligible({...data, 'nationalNumberStatus': 'SOURCE_CONFLICT'}), isFalse);
    expect(NationalIdFormImport.eligible({...data, 'nationalNumber': 'ZZ0000001'}), isFalse);
  });

  test('unresolved lookup stays blank and values are from catalog', () {
    final values = NationalIdFormImport.resolve(
      {...NationalIdFormImport.propose(data), 'gender': 'MALE', 'nationality': 'IRQ'},
      {
        'idType': [{'value': '12', 'displayName': 'البطاقة الوطنية الموحدة'}],
        'gender': [{'value': '123', 'displayName': 'ذكر'}],
        'nationality': [{'value': 'Iraqi', 'displayName': 'عراقي'}],
      },
    );
    expect(values['idType'], '12');
    expect(values['gender'], '123');
    expect(values['nationality'], 'Iraqi');
    expect(values['issuingCountry'], '');
  });

  test('rejects a changed identifier, ID type or invalid date', () {
    final valid = <String, String>{
      'nationalId': '200000000001',
      'idType': '12',
      'gender': '1',
      'nationality': 'عراقي',
      'issuingCountry': 'العراق',
      'dateOfBirth': '2000-01-01',
    };
    expect(NationalIdFormImport.validateIdentity('200000000001', valid), isNull);
    expect(NationalIdFormImport.validateIdentity('200000000001', {...valid, 'nationalId': '200000000002'}), isNotNull);
    expect(NationalIdFormImport.validateIdentity('200000000001', {...valid, 'idType': '3'}), isNotNull);
    expect(NationalIdFormImport.validateIdentity('200000000001', {...valid, 'dateOfBirth': '2000-02-30'}), isNotNull);
  });

  test('father identity maps paternal grandfather, not the surname', () {
    expect(FatherNationalIdImport.proposeGrandfather('أحمد محمد خالد  مثال'), 'خالد');
    expect(FatherNationalIdImport.proposeGrandfather('أحمد محمد خالد مثال'), '');
  });

  test('father identity preserves compound paternal names using existing fields', () {
    expect(FatherNationalIdImport.proposeGrandfather(
      'محمد الصدر أحمد عبد الله  مثال',
      fatherName: 'محمد الصدر', grandfatherName: 'أحمد',
    ), 'عبد الله');
    expect(FatherNationalIdImport.proposeGrandfather(
      'أحمد محمد خالد  مثال',
      fatherName: 'علي', grandfatherName: 'محمد',
    ), '');
    expect(FatherNationalIdImport.proposeGrandfather('أحمد محمد عبد الله  مثال'), '');
  });

  test('gender resolves official numeric codes even without Arabic labels', () {
    final options = <String, List<dynamic>>{
      'gender': [{'value': 1}, {'value': 2}],
    };
    expect(NationalIdFormImport.resolve({'gender': 'MALE'}, options)['gender'], '1');
    expect(NationalIdFormImport.resolve({'gender': 'FEMALE'}, options)['gender'], '2');
    expect(NationalIdFormImport.resolve({'gender': 'F'}, {})['gender'], '2');
    expect(NationalIdFormImport.resolve({'gender': 'UNKNOWN'}, {})['gender'], '');
  });

  test('automatic import retains only authenticated fields and skips uncertain names', () {
    final direct = NationalIdFormImport.fromCard({...data, 'authentication': 'NONE'}, null);
    expect(direct, isNull);
    final auto = NationalIdFormImport.fromCard({...data, 'firstName': 'NUR ALDIN'}, null);
    expect(auto?.fields['name'], 'نور الدين');
    expect(auto?.fields['gender'], 'MALE');
    final uncertain = NationalIdFormImport.fromCard({...data, 'firstName': 'NUR'}, null);
    expect(uncertain?.fields['grandFatherName'], '');
    final father = FatherNationalIdImport.fromCard(
      {...data, 'fullName': 'أحمد محمد عبد الله  مثال'},
      fatherName: 'أحمد', grandfatherName: 'محمد',
    );
    expect(father?.grandfatherName, 'عبد الله');
  });
}
