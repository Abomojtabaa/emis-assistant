import 'package:flutter_test/flutter_test.dart';
import '../lib/emis_staff_accounts.dart';

void main() {
  test('explicit null account fields allow creation', () {
    final profile = StaffAccountProfile.fromRecord({
      'userId': null, 'userAccount': null, 'user': null,
    });
    expect(profile.state, StaffAccountState.unlinked);
  });

  test('missing account fields do not authorize creation', () {
    for (final record in <Map<String, dynamic>>[
      {}, {'userId': null}, {'user': null, 'userAccount': null},
    ]) {
      expect(StaffAccountProfile.fromRecord(record).state,
        StaffAccountState.unknown);
    }
  });

  test('existing account ID prevents duplicate creation', () {
    final profile = StaffAccountProfile.fromRecord({'userId': 12});
    expect(profile.state, StaffAccountState.linked);
    expect(profile.userName, isNull);
  });

  test('existing account exposes only non-password details', () {
    final profile = StaffAccountProfile.fromRecord({
      'user': {'userName': 'demo', 'email': 'demo@example.com',
        'isDisabled': true, 'password': 'not displayed'},
    });
    expect(profile.state, StaffAccountState.linked);
    expect(profile.userName, 'demo');
    expect(profile.email, 'demo@example.com');
    expect(profile.disabled, isTrue);
  });

  test('password validator rejects incomplete passwords', () {
    expect(validStaffAccountPassword('Demo123!'), isTrue);
    for (final password in ['Ab1!', 'demo123!', 'Demoabc!', 'Demo1234']) {
      expect(validStaffAccountPassword(password), isFalse);
    }
  });

  test('email validator rejects missing or malformed addresses', () {
    expect(validStaffAccountEmail(' demo@example.com '), isTrue);
    for (final email in ['', 'demo', 'demo@', 'demo@example', 'a b@example.com']) {
      expect(validStaffAccountEmail(email), isFalse);
    }
  });
}
