import 'dart:async';
import 'emis_performance_engine.dart';

import 'package:flutter/foundation.dart';
import 'emis_http.dart' as http;
import 'emis_api_client.dart';
import 'emis_batch_control.dart';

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
  static const studentFormFields = <String>[
    'gender', 'countryOfBirth', 'nationality', 'issuingCountry', 'idType',
    'motherTongue', 'studyLanguage', 'maritalStatus', 'bloodGroup',
    'religion', 'economicLevel', 'specialNeeds', 'countryStructure', 'stageId',
  ];
  static const staffFormFields = <String>[
    'gender', 'countryOfBirth', 'nationality', 'issuingCountry', 'idType',
    'employmentType', 'employeeCategory', 'classification', 'employmentGrade',
    'positionType', 'currentPosition', 'status', 'educationLevel',
    'specialization', 'motherTongue', 'maritalStatus', 'bloodGroup', 'religion',
    'countryStructure',
  ];
  static final Map<(EmisApiClient, String), Future<void>> _formImports = {};
  static (EmisApiClient, String)? _preparedSession;
  static DateTime? _preparedAt;
  static bool _preparedWithFailures = false;

  /// A nonempty fallback is not proof that the live school catalog has
  /// been imported. All entry points share one full refresh per session.
  /// Failed requests may be retried after a short cooldown.
  static Future<void> prepareSchoolForms({
    required String token, required String schoolId, bool force = false,
  }) async {
    final session = EmisApiClient.shared;
    final id = schoolId.trim();
    if (id.isEmpty || token.trim().isEmpty) return;
    await AppCore.loadTeacherDropdownOptions(id);
    if (!identical(session, EmisApiClient.shared) ||
        !AppCore.hasDropdownCatalogForSchool(id)) return;
    session.authorizationFor(token);
    final key = (session, id);
    final active = _formImports[key];
    if (active != null) {
      await active;
      return;
    }
    final preparedAt = _preparedAt;
    if (!force && _preparedSession == key && preparedAt != null &&
        (!_preparedWithFailures ||
            DateTime.now().difference(preparedAt) < const Duration(seconds: 30))) {
      return;
    }
    final future = (() async {
      final failures = await importForSchool(token: token, schoolId: id,
        includeTransfers: false);
      if (identical(session, EmisApiClient.shared) &&
          AppCore.hasDropdownCatalogForSchool(id)) {
        _preparedSession = key;
        _preparedAt = DateTime.now();
        _preparedWithFailures = failures.isNotEmpty;
      }
    })();
    _formImports[key] = future;
    try { await future; }
    finally {
      if (identical(_formImports[key], future)) _formImports.remove(key);
    }
  }

  /// Never depend on the settings screen or on configured default values.
  static Future<void> ensureForForm({
    required String token, required String schoolId, required bool student,
    bool force = false,
  }) async {
    final session = EmisApiClient.shared;
    final id = schoolId.trim();
    await prepareSchoolForms(token: token, schoolId: id, force: force);
    if (student && id.isNotEmpty && token.trim().isNotEmpty &&
        identical(session, EmisApiClient.shared) &&
        AppCore.hasDropdownCatalogForSchool(id)) {
      await _ensureStudentStages(token, id, session);
    }
  }

  static Future<void> _ensureStudentStages(String token, String id, EmisApiClient session) async {
    if (AppCore.cachedAvailableStages.isNotEmpty) return;
    final raw = await _getDecoded(token,
      '/selectoption/getAvailableStagesForStudent?schoolId=${Uri.encodeQueryComponent(id)}',
      'stageId');
    if (!identical(session, EmisApiClient.shared) || !AppCore.hasDropdownCatalogForSchool(id)) return;
    final stages = EmisOptions.parseList(raw)
        .where((item) => !EmisOptions.isPlaceholderOption(item)).toList();
    if (stages.isEmpty) return;
    await AppCore.setTeacherDropdownOptions({'stageId': stages}, schoolId: id);
    if (identical(session, EmisApiClient.shared) && AppCore.hasDropdownCatalogForSchool(id)) {
      AppCore.setAcademicStagesCache(stages: stages);
    }
  }

  static const Map<String, String> _endpoints = <String, String>{
    'countryOfBirth': '/selectoption/بلد الولادة',
    'nationality': '/selectoption/الجنسية',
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
    'classification': '/selectoption/التصنيف',
    'status': '/selectoption/الحالة الوظيفية',
    'specialization': '/selectoption/الإختصاص',
    'ministryEntitiesWithSchools': '/MinistryEntity/GetMinistryEntitiesWithSchools',
    'vaccinations': '/selectoption/Vaccination',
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
    final client = http.sessionClient(timeout: const Duration(seconds: 18), readRetries: 1);
    try {
      final response = await client.get(Uri.parse('$_baseUrl$path'), headers: _headers(token));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await EmisLoadingLog.record(
          'استيراد قائمة EMIS: $label؛ HTTP ${response.statusCode}؛ durationMs=${watch.elapsedMilliseconds}',
        );
        return null;
      }
      final decoded = await EmisPerformanceEngine.decodeJson(response.bodyBytes, lenient: true);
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
    } finally { client.close(); }
  }

  static Future<void> _runConcurrent<T>(
    List<T> items,
    Future<void> Function(T item) task, {
    int maxConcurrent = 4,
    bool Function()? cancelled,
    void Function(int completed, int total)? onProgress,
  }) => runEmisBatch(
    count: items.length, concurrency: maxConcurrent, pace: Duration.zero,
    cancelled: cancelled ?? () => false,
    onProgress: (completed, total) => onProgress?.call(completed, total),
    task: (index) async {
      try { await task(items[index]); }
      catch (error) {
        debugPrint('تعذر استيراد أحد خيارات EMIS: ${error.runtimeType}');
      }
    },
  );

  /// Refresh only the geographic catalog when the quick-address tool opens.
  /// A failed/empty response must not erase the last usable school catalog.
  static Future<bool> refreshCountryStructure({
    required String token,
    required String schoolId,
  }) async {
    final session = EmisApiClient.shared;
    final id = schoolId.trim();
    if (id.isEmpty || token.trim().isEmpty) return false;
    await AppCore.ensureLoaded();
    await AppCore.loadTeacherDropdownOptions(id);
    if (!identical(session, EmisApiClient.shared) || !AppCore.hasDropdownCatalogForSchool(id)) return false;
    session.authorizationFor(token);
    final raw = await _getDecoded(
      token, _endpoints['countryStructure']!, 'countryStructure',
    );
    final tree = EmisOptions.parseGeographicTree(raw);
    if (tree.isEmpty || !identical(session, EmisApiClient.shared) ||
        !AppCore.hasDropdownCatalogForSchool(id)) return false;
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
    bool includeTransfers = true,
    Set<String>? requestedFields,
    void Function(int completed, int total)? onProgress,
  }) async {
    final session = EmisApiClient.shared;
    final id = schoolId.trim();
    if (id.isEmpty || token.trim().isEmpty) {
      return <String>['بيانات المدرسة أو جلسة الدخول غير متوفرة'];
    }

    await AppCore.ensureLoaded();
    await AppCore.loadTeacherDropdownOptions(id);

    if (!identical(session, EmisApiClient.shared) || !AppCore.hasDropdownCatalogForSchool(id)) {
      return <String>['sessionChanged'];
    }
    session.authorizationFor(token);
    final loaded = AppCore.getTeacherDropdownOptionsSnapshot();
    final catalogOptions = <String, List<Map<String, dynamic>>>{};
    List<Map<String, dynamic>>? catalogStatuses;
    final failures = <String>[];

    final requested = requestedFields == null ? null : <String>{
      ...requestedFields,
      if (requestedFields.contains('studyLanguage')) 'motherTongue',
      if (requestedFields.contains('nationality')) 'countryOfBirth',
      if (requestedFields.any((field) => staffFormFields.contains(field) &&
          !studentFormFields.contains(field))) 'employeeCatalog',
    };
    await _runConcurrent(
      _endpoints.entries.where((entry) => requested == null ||
          requested.contains(entry.key)).toList(growable: false),
      (entry) async {
        if (!identical(session, EmisApiClient.shared)) return;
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
      cancelled: () => !identical(session, EmisApiClient.shared) ||
          !AppCore.hasDropdownCatalogForSchool(id),
      onProgress: onProgress,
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
              : EmisOptions.employmentTypeWithFallback(EmisOptions.mergeCatalogs([current, cached]));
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
        loaded[entry.key] = EmisOptions.employmentTypeWithFallback(current);
        continue;
      }
      loaded[entry.key] = EmisOptions.mergeCatalogs(<Iterable<dynamic>>[
        loaded[entry.key] ?? const <Map<String, dynamic>>[],
        entry.value,
      ]);
    }

    final statuses = catalogStatuses ??
        catalogOptions['employmentStatus'] ??
        loaded['status'] ?? EmisEmploymentStatusOptions.officialOptions;
    loaded['employmentStatus'] = EmisOptions.mergeCatalogs(<Iterable<dynamic>>[
      loaded['employmentStatus'] ?? const <Map<String, dynamic>>[],
      statuses,
      EmisEmploymentStatusOptions.officialOptions,
    ]);
    loaded['status'] = EmisOptions.mergeCatalogs(<Iterable<dynamic>>[
      loaded['status'] ?? const <Map<String, dynamic>>[],
      loaded['employmentStatus']!,
    ]);

    if (includeTransfers && identical(session, EmisApiClient.shared)) {
      final transferOptions = await _getDecoded(
        token, '/employeetransfer/getallemployeetransferoptions', 'transferOptions',
      );
      if (transferOptions == null) {
        failures.add('transferOptions');
      } else if (identical(session, EmisApiClient.shared) && AppCore.hasDropdownCatalogForSchool(id)) {
        await AppCore.setSessionTransferOptions(transferOptions, schoolId: id);
      }
    }
    if (!identical(session, EmisApiClient.shared) || !AppCore.hasDropdownCatalogForSchool(id)) {
      return <String>['sessionChanged'];
    }

    loaded['nationality'] = EmisOptions.nationalityCatalog(
      loaded['nationality'] ?? const [],
      loaded['countryOfBirth'] ?? const [],
    );
    // Preserve live options received while REST requests were in flight.
    // For the targeted form path, publish only the catalog keys we refreshed
    // plus their real aliases; do not rewrite unrelated school snapshots.
    final toSave = requestedFields == null ? loaded : <String, List<Map<String, dynamic>>>{
      for (final entry in loaded.entries)
        if (requested!.contains(entry.key) || catalogOptions.containsKey(entry.key) ||
            (entry.key == 'studyLanguage' && requested.contains('motherTongue')) ||
            (entry.key == 'nationality' && requested.contains('countryOfBirth')) ||
            (const ['status', 'employmentStatus'].contains(entry.key) &&
                (requested.contains('status') || requested.contains('employeeCatalog'))))
          entry.key: entry.value,
    };
    await AppCore.setTeacherDropdownOptions(toSave, schoolId: id);
    await EmisLoadingLog.record(
      'اكتمل تحميل قوائم نموذج الإضافة؛ schoolIdPresent=true؛ '
      'catalogs=${loaded.entries.where((entry) => entry.value.isNotEmpty).map((entry) => '${entry.key}:${entry.value.length}').join(',')}؛ '
      'failures=${failures.join(',')}',
    );
    return failures;
  }
}
