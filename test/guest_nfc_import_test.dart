import 'package:flutter_test/flutter_test.dart';
import 'package:iraq_emis/guest_nfc_import.dart';

void main() {
  test('guest sample fixtures use only placeholder numbers and explicit sex', () {
    final numbers = <String>{};
    for (final role in ['student', 'teacher', 'employee']) {
      for (final female in [false, true]) {
        final fields = GuestNfcResult.sampleFields(role, female);
        final number = fields['nationalId']!;
        expect(number, matches(RegExp(r'^00000000000[1-6]$')));
        expect(numbers.add(number), isTrue);
        expect(fields['gender'], female ? 'FEMALE' : 'MALE');
        expect(fields['name'], isNotEmpty);
        expect(fields['dateOfBirth'], isNotEmpty);
        expect(fields.containsKey('authentication'), isFalse);
        expect(fields.containsKey('authenticityVerified'), isFalse);
      }
    }
  });
}
