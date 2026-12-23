import 'package:flutter_test/flutter_test.dart';
import 'package:iraq_emis/emis_options.dart';

void main() {
  group('add form catalog readiness without configured defaults', () {
    test('available options are usable with no selected default', () {
      final catalogs = <String, List<dynamic>>{
        'idType': [{'value': 12, 'displayName': 'البطاقة الوطنية'}],
        'gender': [{'value': 1, 'displayName': 'ذكر'}],
      };
      expect(EmisOptions.missingFormCatalogs(['idType', 'gender'], catalogs), isEmpty);
      expect(EmisOptions.missingFormCatalogs(['idType', 'religion'], catalogs), ['religion']);
    });
    test('empty and placeholder lists require a refresh', () {
      expect(EmisOptions.hasUsableFormCatalog('religion', []), isFalse);
      expect(EmisOptions.hasUsableFormCatalog('religion', [
        {'value': 'message', 'displayName': 'No options'},
      ]), isFalse);
    });
    test('geographic hierarchy must include actual child nodes', () {
      expect(EmisOptions.hasUsableFormCatalog('countryStructure', [
        {'value': 'IQ', 'displayName': 'العراق'},
      ]), isFalse);
      expect(EmisOptions.hasUsableFormCatalog('countryStructure', [
        {'value': 'IQ', 'displayName': 'العراق', 'children': [
          {'value': 'Q', 'displayName': 'القادسية'},
        ]},
      ]), isTrue);
    });
  });

  group('EMIS live dropdown protection', () {
    test('placeholder rows are rejected as non-options', () {
      expect(
        EmisOptions.isPlaceholderOption({
          'value': 'message',
          'displayName': 'No options',
          '_src': 'dom',
          '_complete': true,
        }),
        isTrue,
      );
      expect(
        EmisOptions.filterSelectableLiveOptions([
          {
            'value': 'message',
            'displayName': 'No options',
            '_src': 'dom',
            '_complete': true,
          },
        ]),
        isEmpty,
      );
    });

    test('placeholder complete response cannot erase a valid REST catalog', () {
      final existing = [
        {'value': '10', 'displayName': 'الدرجة الأولى'},
        {'value': '20', 'displayName': 'الدرجة الثانية'},
      ];
      final merged = EmisOptions.mergeLive(existing, [
        {
          'value': 'message',
          'displayName': 'No options',
          '_src': 'dom',
          '_complete': true,
        },
      ]);

      expect(merged, hasLength(2));
      expect(merged.map((item) => item['value']), ['10', '20']);
    });

    test('text-only DOM rows cannot replace or prune verified options', () {
      final existing = [
        {'value': '10', 'displayName': 'الدرجة الأولى'},
        {'value': '20', 'displayName': 'الدرجة الثانية'},
      ];
      final merged = EmisOptions.mergeLive(existing, [
        {
          'value': 'الدرجة الأولى',
          'displayName': 'الدرجة الأولى',
          '_src': 'dom',
          '_complete': true,
        },
      ]);

      expect(merged, hasLength(2));
      expect(merged.map((item) => item['value']), ['10', '20']);
    });

    test('verified text-valued options are accepted only when explicitly tagged', () {
      final textOption = {
        'value': 'عقد مؤقت',
        'displayName': 'عقد مؤقت',
        '_src': 'text',
        '_complete': true,
      };
      expect(EmisOptions.filterSelectableLiveOptions([textOption]), hasLength(1));
      expect(
        EmisOptions.filterSelectableLiveOptions([
          {...textOption, '_src': 'dom'},
        ]),
        isEmpty,
      );
    });

    test('complete text-valued catalog restores text values and prunes stale rows', () {
      final existing = [
        {'value': '12', 'displayName': 'عقد مؤقت'},
        {'value': '13', 'displayName': 'حالة قديمة'},
      ];
      final merged = EmisOptions.mergeLive(existing, [
        {
          'value': 'عقد مؤقت',
          'displayName': 'عقد مؤقت',
          '_src': 'text',
          '_complete': true,
        },
      ]);
      expect(merged, hasLength(1));
      expect(merged.single['value'], 'عقد مؤقت');
      // Re-merging a captured snapshot must retain its completeness marker.
      final mergedAgain = EmisOptions.mergeLive(existing, merged);
      expect(mergedAgain, hasLength(1));
      expect(mergedAgain.single['value'], 'عقد مؤقت');
    });

    test('partial status catalogs are unioned without losing distinct options', () {
      final merged = EmisOptions.mergeCatalogs([
        [
          {'value': '1', 'displayName': 'مستمر'},
          {'value': '2', 'displayName': 'منقطع'},
        ],
        [
          {'value': '1', 'displayName': 'مستمر'},
          {'value': '3', 'displayName': 'متقاعد'},
        ],
      ]);
      expect(merged, hasLength(3));
      expect(merged.map((item) => item['value']), ['1', '2', '3']);
    });

    test('identified network options are merged without discarding cached options', () {
      final existing = [
        {'value': '1', 'displayName': 'مستمر'},
        {'value': '2', 'displayName': 'منقطع'},
      ];
      final merged = EmisOptions.mergeLive(existing, [
        {
          'value': '3',
          'displayName': 'متقاعد',
          '_src': 'network',
        },
      ]);
      expect(merged, hasLength(3));
      expect(merged.map((item) => item['value']), ['3', '1', '2']);
    });

    test('complete network text catalogs are accepted and replace stale membership', () {
      final merged = EmisOptions.mergeLive([
        {'value': 'قديم', 'displayName': 'قديم'},
      ], [
        {
          'value': 'إعدادية',
          'displayName': 'إعدادية',
          '_src': 'network',
          '_id': false,
          '_complete': true,
        },
        {
          'value': 'بكالوريوس',
          'displayName': 'بكالوريوس',
          '_src': 'network',
          '_id': false,
          '_complete': true,
        },
      ]);
      expect(merged, hasLength(2));
      expect(merged.map((item) => item['value']), ['إعدادية', 'بكالوريوس']);
    });

    test('network options with explicit IDs remain trusted even if ID equals label', () {
      final merged = EmisOptions.mergeLive([], [
        {
          'value': 'مستمر',
          'displayName': 'مستمر',
          '_src': 'network',
          '_id': true,
        },
      ]);
      expect(merged, hasLength(1));
      expect(merged.single['value'], 'مستمر');
    });

    test('a complete Vue catalog may remove options no longer present', () {
      final existing = [
        {'value': '10', 'displayName': 'الدرجة الأولى'},
        {'value': '20', 'displayName': 'الدرجة الثانية'},
      ];
      final merged = EmisOptions.mergeLive(existing, [
        {
          'value': '10',
          'displayName': 'الدرجة الأولى',
          '_src': 'vue',
          '_complete': true,
        },
      ]);

      expect(merged, hasLength(1));
      expect(merged.single['value'], '10');
    });

    test('incomplete trusted catalog keeps previous options', () {
      final existing = [
        {'value': '10', 'displayName': 'الدرجة الأولى'},
        {'value': '20', 'displayName': 'الدرجة الثانية'},
      ];
      final merged = EmisOptions.mergeLive(existing, [
        {
          'value': '10',
          'displayName': 'الدرجة الأولى',
          '_src': 'attr',
          '_complete': false,
        },
      ]);

      expect(merged, hasLength(2));
      expect(merged.map((item) => item['value']), ['10', '20']);
    });
  });
}
