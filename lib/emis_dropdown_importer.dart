import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'emis_http.dart' as http;

import 'app_core.dart';
import 'emis_loading_log.dart';
import 'emis_options.dart';
import 'employment_status_options.dart';

/// Imports the authoritative EMIS dropdown catalogs when an add-teacher or
/// add-employee form is opened. Failed/empty endpoints never erase the last
/// successful school catalog; official bundled catalogs remain a fallback.
class EmisDropdownImporter {
  EmisDropdownImporter._();

  static const String _baseUrl = 'https://emis.moedu.gov.iq/api';

  static const Map<String, String> _endpoints = <String, String>{
    'countryOfBirth': '/selectoption/بلد الولادة',
    'issuingCountry': '/selectoption/بلد الإصدار',
    'idType': '/selectoption/IdentificationType',
    'gender': '/selectoption/Gender',
    'motherTongue': '/selectoption/لغة',
    'specialNeeds': '/selectoption/ذوي الإحتياجات الخاصة',
    'maritalStatus': '/selectoption/الحالة الاجتماعية',
    'bloodGroup': '/selectoption/فصيلة الدم',
    'religion': '/selectoption/الديانة',
    'economicLevel': '/selectoption/حالة الاقتصادية',
    'educationLevel': '/selectoption/تحصیل الدراسي',
    'positionType': '/SelectOption/نوع الوظيفة',
    'specialization': '/selectoption/الإختصاص',
    'countryStructure': '/CountryStructure/getcountrystructure',
    'employeeCatalog': '/employee/getemployeesoptions',
  };

  static Map<String, String> _headers(String token) {
    final value = token.trim();
    final authorization = value.toLowerCase().startsWith('bearer ')
        ? value
        : 'Bearer $value';
    return <String, String>{
      'Authorization': authorization,
      'Accept': 'application/json, text/plain, */*',
      'Cache-Control': 'no-cache',
      'Pragma': 'no-cache',
      'User-Agent':
          'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
    };
  }

  static Future<dynamic> _getDecoded(
    String token,
    String path,
    String label,
  ) async {
    final watch = Stopwatch()..start();
    try {
      final response = await http
          .get(Uri.parse('$_baseUrl$path'), headers: _headers(token))
          .timeout(const Duration(seconds: 18));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await EmisLoadingLog.record(
          'استيراد قائمة EMIS: $label؛ HTTP ${response.statusCode}؛ durationMs=${watch.elapsedMilliseconds}',
        );
        return null;
      }
      final body = utf8.decode(response.bodyBytes, allowMalformed: true).trim();
      if (body.isEmpty) return null;
      final decoded = jsonDecode(body);
      await EmisLoadingLog.record(
        'استيراد قائمة EMIS: $label؛ نجاح؛ durationMs=${watch.elapsedMilliseconds}',
      );
      return decoded;
    } catch (error) {
      await EmisLoadingLog.record(
        'فشل استيراد قائمة EMIS: $label؛ errorType=${error.runtimeType}',
      );
      debugPrint('تعذر استيراد قائمة EMIS: $label');
      return null;
    }
  }

  static Future<void> _runConcurrent<T>(
    List<T> items,
    Future<void> Function(T item) task, {
    int maxConcurrent = 4,
  }) async {
    if (items.isEmpty) return;
    var nextIndex = 0;
    final workers = items.length < maxConcurrent ? items.length : maxConcurrent;

    Future<void> worker() async {
      while (true) {
        final index = nextIndex++;
        if (index >= items.length) return;
        try {
          await task(items[index]);
        } catch (error) {
          debugPrint('تعذر استيراد أحد خيارات EMIS: ${error.runtimeType}');
        }
      }
    }

    await Future.wait(List<Future<void>>.generate(workers, (_) => worker()));
  }

  /// Refresh only the geographic catalog when the quick-address tool opens.
  /// A failed/empty response must not erase the last usable school catalog.
  static Future<bool> refreshCountryStructure({
    required String token,
    required String schoolId,
  }) async {
    final id = schoolId.trim();
    if (id.isEmpty || token.trim().isEmpty) return false;
    await AppCore.ensureLoaded();
    await AppCore.loadTeacherDropdownOptions(id);
    final raw = await _getDecoded(
      token, _endpoints['countryStructure']!, 'countryStructure',
    );
    final tree = EmisOptions.parseGeographicTree(raw);
    if (tree.isEmpty) return false;
    await AppCore.setTeacherDropdownOptions(
      {'countryStructure': tree}, schoolId: id,
    );
    return true;
  }

  /// Returns the endpoint names that could not be refreshed. Existing cached
  /// and official fallback options are still saved and remain available.
  static Future<List<String>> importForSchool({
    required String token,
    required String schoolId,
  }) async {
    final id = schoolId.trim();
    if (id.isEmpty || token.trim().isEmpty) {
      return <String>['بيانات المدرسة أو جلسة الدخول غير متوفرة'];
    }

    await AppCore.ensureLoaded();
    await AppCore.loadTeacherDropdownOptions(id);

    final loaded = AppCore.getTeacherDropdownOptionsSnapshot();
    final catalogOptions = <String, List<Map<String, dynamic>>>{};
    List<Map<String, dynamic>>? catalogStatuses;
    final failures = <String>[];

    await _runConcurrent(
      _endpoints.entries.toList(growable: false),
      (entry) async {
        final decoded = await _getDecoded(token, entry.value, entry.key);
        if (decoded == null) {
          failures.add(entry.key);
          return;
        }

        if (entry.key == 'employeeCatalog') {
          final catalog = EmisOptions.extractCatalog(decoded);
          for (final item in catalog.entries) {
            if (item.value.isNotEmpty) {
              catalogOptions[item.key] =
                  List<Map<String, dynamic>>.from(item.value);
            }
          }
          catalogStatuses = EmisEmploymentStatusOptions.extract(decoded) ??
              catalogOptions['employmentStatus'];
          if (!catalogOptions.containsKey('ministryEntity') ||
              !catalogOptions.containsKey('classification')) {
            failures.add('employeeCatalog');
          }
          return;
        }

        if (entry.key == 'countryStructure') {
          final tree = EmisOptions.parseGeographicTree(decoded);
          if (tree.isEmpty) {
            failures.add(entry.key);
          } else {
            // The endpoint returns the hierarchy, not a flat option catalog.
            loaded[entry.key] = tree;
          }
          return;
        }

        final parsed = EmisOptions.parseList(decoded)
            .where((option) => !EmisOptions.isPlaceholderOption(option))
            .toList(growable: false);
        if (parsed.isEmpty) {
          failures.add(entry.key);
          return;
        }
        loaded[entry.key] = EmisOptions.mergeCatalogs(<Iterable<dynamic>>[
          parsed,
          loaded[entry.key] ?? const <Map<String, dynamic>>[],
        ]);
      },
    );

    // getemployeesoptions contains the employee/teacher catalog arrays.
    for (final entry in catalogOptions.entries) {
      if (entry.key == 'employmentType') {
        final current = EmisOptions.employmentTypeCatalog(entry.value);
        if (current.isNotEmpty) {
          final cached = EmisOptions.employmentTypeCatalog(loaded[entry.key] ?? const []);
          // A partial REST catalog must not erase the richer form catalog.
          loaded[entry.key] = current.length >= 10 && current.length >= cached.length
              ? current
              : EmisOptions.employmentTypeCatalog(EmisOptions.mergeCatalogs([current, cached]));
        }
        continue;
      }
      loaded[entry.key] = EmisOptions.mergeCatalogs(<Iterable<dynamic>>[
        entry.value,
        loaded[entry.key] ?? const <Map<String, dynamic>>[],
      ]);
    }

    // EMIS uses the same live language catalog for mother tongue and study language.
    final languages = loaded['motherTongue'];
    if (languages != null && languages.isNotEmpty) {
      loaded['studyLanguage'] = EmisOptions.mergeCatalogs(<Iterable<dynamic>>[
        loaded['studyLanguage'] ?? const <Map<String, dynamic>>[],
        languages,
      ]);
    }

    // Merge the official bundled catalogs as fallback values, without
    // replacing options already returned by EMIS.
    for (final entry in EmisOptions.officialTeacherOptions.entries) {
      if (entry.key == 'employmentType') {
        final current = EmisOptions.employmentTypeCatalog(loaded[entry.key] ?? const []);
        loaded[entry.key] = current.isNotEmpty ? current : EmisOptions.employmentTypeCatalog(entry.value);
        continue;
      }
      loaded[entry.key] = EmisOptions.mergeCatalogs(<Iterable<dynamic>>[
        loaded[entry.key] ?? const <Map<String, dynamic>>[],
        entry.value,
      ]);
    }

    final statuses = catalogStatuses ??
        catalogOptions['employmentStatus'] ??
        EmisEmploymentStatusOptions.officialOptions;
    loaded['employmentStatus'] = EmisOptions.mergeCatalogs(<Iterable<dynamic>>[
      loaded['employmentStatus'] ?? const <Map<String, dynamic>>[],
      statuses,
      EmisEmploymentStatusOptions.officialOptions,
    ]);
    loaded['status'] = EmisOptions.mergeCatalogs(<Iterable<dynamic>>[
      loaded['status'] ?? const <Map<String, dynamic>>[],
      loaded['employmentStatus']!,
    ]);

    final transferOptions = await _getDecoded(
      token,
      '/employeetransfer/getallemployeetransferoptions',
      'transferOptions',
    );
    if (transferOptions == null) {
      failures.add('transferOptions');
    } else {
      await AppCore.setSessionTransferOptions(
        transferOptions,
        schoolId: id,
      );
    }

    loaded['nationality'] = EmisOptions.nationalityCatalog(
      loaded['nationality'] ?? const [],
      loaded['countryOfBirth'] ?? const [],
    );
    await AppCore.setTeacherDropdownOptions(loaded, schoolId: id);
    await EmisLoadingLog.record(
      'اكتمل تحميل قوائم نموذج الإضافة؛ schoolIdPresent=true؛ '
      'catalogs=${loaded.entries.where((entry) => entry.value.isNotEmpty).map((entry) => '${entry.key}:${entry.value.length}').join(',')}؛ '
      'failures=${failures.join(',')}',
    );
    return failures;
  }
}
