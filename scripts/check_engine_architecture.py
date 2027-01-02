#!/usr/bin/env python3
"""Fail builds when a new feature bypasses the approved EMIS engines."""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LIB = ROOT / "lib"
REGISTRY = ROOT / "architecture" / "engine_registry.json"
RAW = {"lib/emis_api_client.dart", "lib/emis_data_engine.dart", "lib/emis_http.dart"}
WEB = {"lib/emis_live_sync.dart", "lib/emis_webview_screen.dart", "lib/settings_screen.dart"}
ENGINES = {
    "performance": {"lib/emis_performance_engine.dart"},
    "data": {"lib/emis_data_engine.dart", "lib/emis_api_client.dart", "lib/emis_roster_requests.dart", "lib/emis_http.dart", "lib/emis_student_scan.dart"},
    "network": {"lib/emis_api_client.dart", "lib/emis_http.dart"},
    "batch": {"lib/emis_batch_control.dart", "lib/emis_student_scan.dart", "lib/emis_photo_scanner.dart"},
    "photo": {"lib/emis_photo_scanner.dart", "lib/emis_photo_verification.dart", "lib/emis_network_image.dart"},
    "grades": {"lib/emis_grade_verification.dart", "lib/grade_report_export.dart"},
    "attendance": {"lib/coordinator_attendance_api.dart", "lib/daily_absence_screen.dart"},
    "dropdown": {"lib/emis_dropdown_importer.dart", "lib/emis_options.dart"},
    "documents": {"lib/emis_file_storage.dart"},
    "identity": {"lib/national_id_form_import.dart", "lib/guest_nfc_import.dart"},
    "guest": {"lib/guest_demo_screen.dart", "lib/guest_advanced_tools_screen.dart"},
    "diagnostics": {"lib/emis_loading_log.dart", "lib/app_performance_monitor.dart", "lib/emis_api_client.dart"},
    "ui": {"lib/emis_page_design.dart", "lib/central_keyboard_navigation.dart", "lib/app_core.dart"},
    "speech": {"lib/google_speech_service.dart", "lib/legacy_speech_service.dart"},
    "classrooms": {"lib/classroom_api.dart"},
    "search": {"lib/school_local_index.dart"},
    "permissions": {"lib/platform_permissions.dart", "lib/sensitive_feature_disclosure.dart"},
    "student_updates": {"lib/emis_student_scan.dart"},
    "profile_updates": {"lib/emis_edit_snapshot.dart"},
    "staff_dates": {"lib/emis_staff_dates.dart"},
    "excel": {"lib/excel_a4_layout.dart"},
    "oral": {"lib/oral_exam_export.dart", "lib/oral_exam_models.dart"},
    "timetable": {"lib/emis_timetable_engine.dart"},
}
IMPORT = re.compile(r"\b(?:import|export|part)\s+['\"]([^'\"]+)['\"]")
RAW_PACKAGE = re.compile(r"^package:(?:http/|dio/|chopper/|retrofit/|web_socket_channel/)")
BYPASS = re.compile(r"\b(?:HttpClient|HttpOverrides|IOClient|BrowserClient|RetryClient|RawSocket)\s*\(|\b(?:Socket|WebSocket)\s*\.\s*connect\s*\(|\b(?:http|raw)\s*\.\s*Client\s*\(|\b(?:Image\s*\.\s*network|NetworkImage)\s*\(")

def check(root=ROOT):
    lib = root / "lib"
    registry = json.loads((root / "architecture/engine_registry.json").read_text(encoding="utf-8"))
    legacy = set(registry["existing_modules"])
    declared = registry["features"]
    sources = {p.relative_to(root).as_posix(): p.read_text(encoding="utf-8")
               for p in lib.rglob("*.dart")}
    errors = []
    if registry.get("schema_version", 1) >= 2:
        roles = registry.get("module_roles", {})
        for path in sorted(legacy):
            if path not in roles:
                errors.append(f"{path}: existing module missing audit role")
            elif roles[path] == "engine_bound_feature" and path not in declared:
                errors.append(f"{path}: engine-bound feature missing registry contract")
        for path in roles:
            if path not in sources:
                errors.append(f"{path}: audited module does not exist")
    graph = {}
    for path, text in sources.items():
        deps = set()
        for target in IMPORT.findall(text):
            if RAW_PACKAGE.match(target) and path not in RAW:
                errors.append(f"{path}: direct HTTP package prohibited; import emis_http.dart")
            if target.startswith(("package:webview_flutter/", "package:webview_windows/")) and path not in WEB and path not in legacy:
                errors.append(f"{path}: new WebView must use EmisLiveSync or the login engine")
            if target.startswith("package:iraq_emis/"):
                deps.add("lib/" + target.split("/", 1)[1])
            elif not target.startswith(("dart:", "package:")):
                deps.add((root / path).parent.joinpath(target).resolve().relative_to(root.resolve()).as_posix())
        graph[path] = deps
        if path not in RAW and BYPASS.search(text):
            errors.append(f"{path}: independent network client or image transport prohibited")
        if path not in legacy and path not in declared:
            errors.append(f"{path}: register new module and its engine/test in architecture/engine_registry.json")

    def reachable(start):
        seen, pending = set(), [start]
        while pending:
            p = pending.pop()
            if p in seen:
                continue
            seen.add(p)
            pending.extend(graph.get(p, ()))
        return seen

    for path, spec in declared.items():
        if path not in sources:
            errors.append(f"{path}: registered feature does not exist")
            continue
        domains = spec.get("engines", [])
        tests = spec.get("tests", [])
        if not isinstance(domains, list) or not domains or not isinstance(tests, list) or not tests:
            errors.append(f"{path}: at least one engine and one regression test required")
            continue
        deps = reachable(path) - {path}
        for domain in domains:
            if domain not in ENGINES:
                errors.append(f"{path}: unknown engine domain {domain}")
            elif path not in ENGINES[domain] and not deps.intersection(ENGINES[domain]):
                errors.append(f"{path}: no direct or transitive dependency on the {domain} engine")
        for module in spec.get("required_modules", []):
            if module not in graph.get(path, set()):
                errors.append(f"{path}: required direct engine dependency missing: {module}")
        # Generic calls such as readEmisBatch<Map<String, dynamic>>(...) are
        # accepted. A bare import cannot satisfy a registered call contract.
        for symbol in spec.get("required_calls", []):
            pattern = r"(?<![\w.])" + re.escape(symbol) + r"\s*(?:<[^;\n(]+>)?\s*\("
            if not re.search(pattern, sources[path]):
                errors.append(f"{path}: required engine call missing: {symbol}")
        for test in tests:
            candidate = root / test
            if not test.startswith("test/") or not test.endswith("_test.dart") or not candidate.is_file():
                errors.append(f"{path}: missing regression test {test}")
    return errors, len(sources)

if __name__ == "__main__":
    errors, count = check()
    if errors:
        print("\n".join("ERROR: " + e for e in errors))
        sys.exit(1)
    print(f"PASS: shared-engine architecture checks for {count} Dart modules.")
