import 'package:flutter_test/flutter_test.dart';
import '../lib/emis_edit_snapshot.dart';
void main() {
  test('rebasing preserves changes made on the server to unrelated fields', () {
    final initial = <String,dynamic>{'id':1,'name':'old','address':{'town':'before','mobilePhoneNumber':'old'}};
    final changed = EmisEditSnapshot.copy(initial);
    (changed['address'] as Map)['mobilePhoneNumber'] = 'edited';
    final latest = EmisEditSnapshot.copy(initial);
    (latest['address'] as Map)['town'] = 'changed elsewhere';
    final result = EmisEditSnapshot(initial, initial).rebase(latest).student(changed, changed);
    expect(result['address'], {'town':'changed elsewhere','mobilePhoneNumber':'edited'});
    expect(() => EmisEditSnapshot(initial, initial).rebase({'id':2}), throwsStateError);
  });
  test('unmodified nulls and absent fields stay exactly original', () {
    final raw = <String, dynamic>{'id': 12, 'gender': null, 'address': {'town': '', 'latitude': 32.5}};
    final before = <String, dynamic>{'id': 12, 'gender': null, 'address': {'town': '', 'latitude': 32.5, 'area': ''}};
    final after = EmisEditSnapshot.copy(before);
    after['name'] = 'edited';
    final payload = EmisEditSnapshot(raw, before).student(after, after);
    expect(payload, {'id': 12, 'gender': null, 'address': {'town': '', 'latitude': 32.5}, 'name': 'edited'});
  });
  test('staff phone edit keeps dates status history and geographic information', () {
    final raw = <String, dynamic>{
      'id': 2, 'dateOfStartWorking': null, 'initiateDate': '2015-03-01',
      'employmentStatuses': [{'statusType':'Active', 'reason':'original'}, {'statusType':'Old'}],
      'address': {'mobilePhoneNumber':'old', 'latitude': 32.1, 'closestLocation':null},
    };
    final before = EmisEditSnapshot.copy(raw)..['employmentStatus'] = 'مستمر';
    final after = EmisEditSnapshot.copy(before);
    (after['address'] as Map)['mobilePhoneNumber'] = 'new';
    final payload = EmisEditSnapshot(raw, before).staff(after, {'Address': {'MobilePhoneNumber':'new','Latitude':'0','ClosestLocation':'default'}, 'DateOfBirth':'2026-01-01'});
    expect(payload['dateOfStartWorking'], isNull);
    expect(payload.containsKey('DateOfBirth'), isFalse);
    expect(payload['initiateDate'], '2015-03-01');
    expect(payload['employmentStatuses'], raw['employmentStatuses']);
    expect(payload['address'], {'mobilePhoneNumber':'new', 'latitude':32.1, 'closestLocation':null});
  });
}
