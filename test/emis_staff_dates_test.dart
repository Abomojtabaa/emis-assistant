import 'package:flutter_test/flutter_test.dart';
import '../lib/emis_staff_dates.dart';
void main() {
  test('employment initiation is never assumed to be appointment or commencement', () {
    final record = <String,dynamic>{'dateOfStartWorking': '0001-01-01', 'initiateDate': '2016-09-10'};
    expect(staffDate(record, StaffDateKind.appointment), isNull);
    expect(staffDate(record, StaffDateKind.commencement), isNull);
    expect(staffRecordInitiation(record), '2016-09-10');
    expect(() => staffDatePayload(record, StaffDateKind.commencement, '2020-01-01'), throwsStateError);
  });
  test('appointment edit preserves explicit commencement and unrelated fields', () {
    final raw = <String,dynamic>{'id':1, 'dateOfStartWorking':'2010-03-01',
      'commencementDate':'2011-06-02','initiateDate':'2015-06-01', 'address':{'town':''}};
    final payload = staffDatePayload(raw, StaffDateKind.appointment, '2010-04-02');
    expect(payload['dateOfStartWorking'], '2010-04-02');
    expect(payload['commencementDate'], raw['commencementDate']);
    expect(payload['initiateDate'], raw['initiateDate']);
    expect(payload['address'], raw['address']);
    expect(raw['dateOfStartWorking'], '2010-03-01');
  });
  test('explicit commencement field changes independently', () {
    final raw = <String,dynamic>{'DateOfStartWorking':'2010-03-01', 'CommencementDate':'2011-06-02'};
    expect(staffDatePayload(raw, StaffDateKind.commencement, '2011-07-02'),
      {'DateOfStartWorking':'2010-03-01', 'CommencementDate':'2011-07-02'});
  });
  test('invalid calendar date is rejected', () {
    expect(validStaffDate('2025-02-29'), isNull);
    expect(validStaffDate('2024-02-29T00:00:00'), '2024-02-29');
  });
}
