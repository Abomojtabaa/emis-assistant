import 'package:flutter_test/flutter_test.dart';
import '../lib/emis_options.dart';

void main() {
  const countries = <Map<String, dynamic>>[
    {'value': 'العراق', 'displayName': 'العراق'},
    {'value': 'سوريا', 'displayName': 'سوريا'},
    {'value': 'مصر', 'displayName': 'مصر'},
  ];
  const classifications = <Map<String, dynamic>>[
    {'value': 1, 'displayName': 'محلي'},
    {'value': 2, 'displayName': 'أجنبي'},
  ];

  test('country catalog replaces old local/foreign classifications', () {
    final result = EmisOptions.nationalityCatalog(classifications, countries);
    expect(result.map((e) => e['value']), ['العراق', 'سوريا', 'مصر']);
  });

  test('a complete classification snapshot cannot erase country choices', () {
    final incoming = [
      for (final item in classifications) {...item, '_src': 'network', '_complete': true},
    ];
    final result = EmisOptions.mergeFieldLive('nationality', countries, incoming);
    expect(result.map((e) => e['value']), ['العراق', 'سوريا', 'مصر']);
  });

  test('partial official nationality options preserve the full catalog', () {
    final result = EmisOptions.mergeFieldLive('nationality', countries, [
      {'value': 'سوريا', 'displayName': 'سوريا', '_src': 'vue', '_complete': true},
    ]);
    expect(result.length, 3);
    expect(result.map((e) => e['value']), containsAll(['العراق', 'سوريا', 'مصر']));
  });

  test('authoritative nationality option retains its value and avoids duplicate labels', () {
    final result = EmisOptions.nationalityCatalog([
      {'value': 'IRQ', 'displayName': 'العراق'},
    ], countries);
    expect(result.length, 3);
    expect(result.first['value'], 'IRQ');
  });

  test('classification aliases do not match country names', () {
    expect(EmisOptions.isNationalityClassification('أجنبي'), isTrue);
    expect(EmisOptions.isNationalityClassification('محلي'), isTrue);
    expect(EmisOptions.isNationalityClassification('Foreign'), isTrue);
    expect(EmisOptions.isNationalityClassification('العراق'), isFalse);
    expect(EmisOptions.nationalityCatalog(classifications, const []), isEmpty);
  });
}
