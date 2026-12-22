import 'package:flutter_test/flutter_test.dart';
import '../lib/emis_options.dart';

void main() {
  const labels = [
    'ملاك', 'عقد', 'محاضر مجاني', 'محاضر بآجر',
    'مكلف من خارج وزارة التربية (عقد)',
    'منسب من خارج وزارة التربية (عقد)',
    'مكلف من خارج وزارة التربية (ملاك)',
    'منسب من خارج وزارة التربية (ملاك)',
    'منسب إلى الكلية التربوية المفتوحة',
    'مكلف إلى الكلية التربوية المفتوحة',
  ];
  const old = [
    {'value': 'ملاك', 'displayName': 'ملاك دائم'},
    {'value': 'مكلف او منسبي من خارج الوزاراة', 'displayName': 'مكلف او منسبي من خارج الوزاراة'},
  ];
  test('old cache and empty cache both display the ten observed labels', () {
    for (final cache in [old, const <Map<String, dynamic>>[]]) {
      final result = EmisOptions.employmentTypeWithFallback(cache);
      expect(result.map((e) => e['displayName']).toList(), labels);
      expect(result.where((e) => e['_src'] == 'observedLabel').length, 6);
    }
  });

  test('live value supersedes provisional text without duplicate labels', () {
    final cached = EmisOptions.employmentTypeWithFallback(old);
    final live = [
      {'value': 'verified-test-value', 'displayName': labels[4], '_src': 'vue'},
    ];
    final merged = EmisOptions.employmentTypeWithFallback(
      EmisOptions.mergeFieldLive('employmentType', cached, live),
    );
    expect(merged.length, 10);
    expect(merged[4]['value'], 'verified-test-value');
    expect(merged[4]['_src'], 'vue');
  });

  test('obsolete combined option removed and permanent label corrected', () {
    final result = EmisOptions.employmentTypeCatalog(old);
    expect(result.length, 1);
    expect(result.single['value'], 'ملاك');
    expect(result.single['displayName'], 'ملاك');
  });
  test('all ten observed official labels keep their actual captured values', () {
    // Synthetic IDs are test fixtures only, never production option values.
    final live = [
      for (var i = 0; i < labels.length; i++)
        {'value': 'fixture-$i', 'displayName': labels[i], '_src': 'vue', '_complete': true},
    ];
    final result = EmisOptions.mergeFieldLive('employmentType', old, live);
    expect(result.map((item) => item['displayName']).toList(), labels);
    expect(result.map((item) => item['value']).toList(), live.map((item) => item['value']).toList());
  });
  test('four-item complete-looking capture cannot shrink ten official choices', () {
    final all = [
      for (var i = 0; i < labels.length; i++)
        {'value': 'verified-$i', 'displayName': labels[i], '_src': 'vue', '_complete': true},
    ];
    final result = EmisOptions.mergeFieldLive('employmentType', all, all.take(4).toList());
    expect(result.length, 10);
    expect(result.map((e) => e['value']).toSet(), all.map((e) => e['value']).toSet());
  });

  test('legacy capture cannot reintroduce the combined option', () {
    final current = [{'value': 'verified-value', 'displayName': labels[4]}];
    final result = EmisOptions.mergeFieldLive('employmentType', current, [
      {...old[1], '_src': 'text', '_complete': true},
    ]);
    expect(result.single['value'], 'verified-value');
  });
  test('display fallback restores all ten after a four-option live capture', () {
    final partial = [
      for (var i = 0; i < 4; i++)
        {'value': 'verified-$i', 'displayName': labels[i], '_src': 'vue'},
    ];
    final display = EmisOptions.employmentTypeWithFallback(partial);
    expect(display.map((e) => e['displayName']).toList(), labels);
    expect(display.take(4).map((e) => e['value']).toList(),
        partial.map((e) => e['value']).toList());
    expect(EmisOptions.officialOptionsForEmploymentType('ملاك')
        .map((e) => e['displayName']).toList(), ['موظف', 'معلم']);
  });
  test('employment type and employment status remain distinct aliases', () {
    expect(EmisOptions.resolveFieldKey('نوع التعيين', EmisOptions.dropdownFieldAliases), 'employmentType');
    expect(EmisOptions.resolveFieldKey('الحالة الوظيفية', EmisOptions.dropdownFieldAliases), 'employmentStatus');
  });
}
