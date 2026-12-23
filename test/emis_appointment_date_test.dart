import 'package:flutter_test/flutter_test.dart';
import '../lib/emis_appointment_date.dart';

void main() {
  test('read first appointment from root only', () {
    expect(emisAppointmentDate({
      'dateOfStartWorking': '2010-03-15T00:00:00',
      'employmentRecord': {'initiateDate': '2020-01-01'},
    }), '2010-03-15');
    expect(emisAppointmentDate({'DateOfStartWorking':'2010-03-15'}), '2010-03-15');
  });
  test('empty or sentinel root never becomes an employment date', () {
    expect(emisAppointmentDate({
      'dateOfStartWorking': '0001-01-01T00:00:00',
      'EmploymentRecord': {'InitiateDate': '2012/4/5'},
    }), isNull);
  });
  test('invalid calendar dates never become another date', () {
    expect(emisAppointmentDate({'dateOfStartWorking': '2023-02-30'}), isNull);
    expect(emisAppointmentDate({}), isNull);
  });
  test('extract created ID from addemployee response without guessing', () {
    expect(emisAddedStaffId('{"id":42}'), '42');
    expect(emisAddedStaffId('{"data":{"Id":42}}'), '42');
    expect(emisAddedStaffId('{}'), isNull);
    expect(emisAddedStaffId('OK'), isNull);
  });
}
