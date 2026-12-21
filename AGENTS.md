# EMIS Assistant — mandatory shared-engine architecture (v30+)

Scope: all changes on this branch and descendants. Do not modify other branches without explicit authorization.

## Mandatory design rule
A new function must extend the responsible existing engine. UI screens orchestrate and render; they must not create independent HTTP clients, data stores, bulk workers, save-success rules, photo loaders or export writers. Register every new production Dart module in `architecture/engine_registry.json` with its applicable engine domains and regression tests. Pure UI/pure computation may use the UI or applicable domain engine; if a genuinely new engine is required, explicitly register it and review its public interface before adding features.

| Domain | Shared implementation |
| --- | --- |
| HTTP, sessions, HTTPS, token isolation | `EmisApiClient` / `emis_http.dart` |
| Session data, roster snapshots, invalidation | `EmisDataEngine` / `EmisRosterRequests` / `EmisStudentScan` |
| Batch tasks | `EmisBatchControl` / `runEmisBatch` |
| Photo scanning, verification and rendering | `EmisPhotoScanner` / `verifyEmisPhoto` / `EmisNetworkImage` |
| Live dropdowns | `EmisDropdownImporter` / `EmisOptions` |
| Grades | `emis_grade_verification.dart` / `grade_report_export.dart` |
| Attendance & leaves | `CoordinatorAttendanceApi` / existing teacher attendance flow |
| Classrooms | `ClassroomApi` |
| Documents | `EmisFileStorage` / existing Excel and PDF domain exporters |
| NFC / identity import | `NationalIdFormImport` and the existing platform NFC bridge |
| Search & audit | `SchoolIndex` / `EmisStudentScan` |
| Permissions / speech / navigation | existing platform and shared UI services |
| Guest | existing guest repositories and domain adapters, using demo data only |

- Never instantiate package:http Client in a screen. Use the session facade or typed service with injectable mock transport for testing.
- Do not cache grades, attendance, save verification, live catalogs or private images in the shared roster cache. No server, cloud, or persistent storage of personal records in the new engine. Explicit user-generated files are a separate feature.
- Roster pages and complete student scan snapshots have a maximum TTL of 15 minutes; transient display hints retain a 2-minute TTL. Both remain memory-only and subject to immediate invalidation and cache limits.
- Student smart tools must use EmisStudentScan and StudentScanScope.fromCatalogs for school/stage/room selection before detail retrieval. Use the common adaptive batch/recovery/progress/report API. Do not count failed reads as complete; reject stale revisions. Audit phone and closest-location rules live in the shared scanner and must be reused for screen and exported findings.
- Use a fresh server read after mutations where authoritative confirmation is required. Never automatically replay ambiguous writes. Invalidate cached data on mutation, account switch, token refresh or logout.
- Preserve EMIS endpoint payloads and role permissions; do not invent undocumented filter parameters. Use a bounded worker pool and preserve deterministic result ordering.
- New features must also have a guest/demo implementation when appropriate, and a regression test with synthetic data only.
- Run `python3 scripts/check_engine_architecture.py`, `flutter analyze --no-pub --no-fatal-infos`, and `flutter test --no-pub` before release. Architecture checks are mandatory in CI and build workflows. The legacy-module inventory is not an exemption from the prohibition on independent network clients; do not add new modules to that inventory.

This static gate catches known bypass patterns; it is not a substitute for reviewing business logic, native code, third-party libraries, or integration tests.
