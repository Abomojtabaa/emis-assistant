import 'package:flutter_test/flutter_test.dart';
import '../lib/emis_student_scan.dart';

void main() {
  test('detect missing issuing country including null and whitespace', () {
    for (final value in [null, '', '  ', 'null', '0', '-']) {
      expect(missingStudentIssuingCountry({'identification': {'issuingCountry': value}}), isTrue);
    }
    expect(missingStudentIssuingCountry({}), isTrue);
    expect(missingStudentIssuingCountry({'identification': {'issuingCountry': 'العراق'}}), isFalse);
    expect(missingStudentIssuingCountry({'Identification': {'IssuingCountry': 'مصر'}}), isFalse);
  });
  test('never change the document type to fill an issuing country', () {
    final national = {'identification': {'idType': 12}};
    final other = {'identification': {'idType': 16}};
    expect(compatibleStudentIssuingCountry(national, 'العراق'), isTrue);
    expect(compatibleStudentIssuingCountry(national, 'مصر'), isFalse);
    expect(compatibleStudentIssuingCountry(other, 'مصر'), isTrue);
    expect(compatibleStudentIssuingCountry({}, 'العراق'), isFalse);
  });
}
