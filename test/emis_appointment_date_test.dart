import 'package:flutter_test/flutter_test.dart';
import '../lib/emis_appointment_date.dart';

void main() {
  test('root date is preferred to employment initiation', () {
    expect(emisAppointmentDate({
      'dateOfStartWorking': '2010-03-15T00:00:00',
      'employmentRecord': {'initiateDate': '2020-01-01'},
    }), '2010-03-15');
  });
  test('empty or sentinel root dates fall back to employment record', () {
    expect(emisAppointmentDate({
      'dateOfStartWorking': '0001-01-01T00:00:00',
      'EmploymentRecord': {'InitiateDate': '2012/4/5'},
    }), '2012-04-05');
  });
  test('invalid calendar dates never become another date', () {
    expect(emisAppointmentDate({'dateOfStartWorking': '2023-02-30'}), isNull);
    expect(emisAppointmentDate({}), isNull);
  });
}
