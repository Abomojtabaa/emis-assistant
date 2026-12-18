import 'package:flutter_test/flutter_test.dart';
import 'package:iraq_emis/td1_access_fields.dart';

void main() {
  // Synthetic document, not a real person's details.
  const row1 = 'IDIRQZZ00000011<<<<<<<<<<<<<<<';
  const row2 = '9001011F3001019IRQ<<<<<<<<<<<4';
  const row3 = 'SAMPLE<<TEST<<<<<<<<<<<<<<<<<<';

  test('valid TD1 rows yield access fields', () {
    final fields = Td1AccessFields.parse('$row1\n$row2\n$row3');
    expect(fields?.document, 'ZZ0000001');
    expect(fields?.birth, '900101');
    expect(fields?.expiry, '300101');
  });

  test('invalid document check digit is rejected', () {
    final bad = row1.substring(0, 14) + '2' + row1.substring(15);
    expect(Td1AccessFields.parse('$bad\n$row2'), isNull);
  });

  test('invalid composite check digit is rejected', () {
    final bad = row2.substring(0, 29) + '5';
    expect(Td1AccessFields.parse('$row1\n$bad'), isNull);
  });

  test('truncated rows are rejected rather than guessed', () {
    expect(Td1AccessFields.parse('${row1.substring(0, 29)}\n$row2'), isNull);
  });
}
