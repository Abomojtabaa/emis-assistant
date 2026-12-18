#!/usr/bin/env python3
"""Fail-fast validation of the Android application ID before any costly build step."""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXPECTED_ID = "iq.moedu.emis.emis_app"
OBSOLETE_ID = "iq.moedu.emis.emisapp"


def require(condition: bool, message: str) -> None:
    if not condition:
        raise RuntimeError(message)


def main() -> int:
    gradle_path = ROOT / "android/app/build.gradle.kts"
    gradle = gradle_path.read_text(encoding="utf-8")

    require(
        re.search(r'(?m)^\s*namespace\s*=\s*"' + re.escape(EXPECTED_ID) + r'"\s*$', gradle) is not None,
        f"Android namespace must be {EXPECTED_ID}.",
    )
    require(
        re.search(r'(?m)^\s*applicationId\s*=\s*"' + re.escape(EXPECTED_ID) + r'"\s*$', gradle) is not None,
        f"defaultConfig applicationId must be {EXPECTED_ID}.",
    )

    secure_flavor = re.search(
        r'create\("secure"\)\s*\{(?P<body>.*?)\n\s*\}',
        gradle,
        re.S,
    )
    require(secure_flavor is not None, 'The Android "secure" product flavor is missing.')
    require(
        re.search(
            r'applicationId\s*=\s*"' + re.escape(EXPECTED_ID) + r'"',
            secure_flavor.group("body"),
        ) is not None,
        f'The "secure" flavor must explicitly set applicationId = "{EXPECTED_ID}".',
    )
    require(
        "applicationIdSuffix" not in secure_flavor.group("body"),
        'The "secure" flavor must not append an applicationIdSuffix.',
    )
    require(OBSOLETE_ID not in gradle, "Obsolete Android application ID found in build.gradle.kts.")

    activity_path = ROOT / "android/app/src/main/kotlin/iq/moedu/emis/emis_app/MainActivity.kt"
    require(activity_path.is_file(), f"MainActivity is missing at the package path: {activity_path.relative_to(ROOT)}")
    activity = activity_path.read_text(encoding="utf-8")
    require(
        re.search(r"(?m)^\s*package\s+" + re.escape(EXPECTED_ID) + r"\s*$", activity) is not None,
        f"MainActivity package declaration must be {EXPECTED_ID}.",
    )

    kotlin_root = ROOT / "android/app/src/main/kotlin"
    main_activities = list(kotlin_root.rglob("MainActivity.kt")) + list(kotlin_root.rglob("MainActivity.java"))
    require(len(main_activities) == 1, f"Expected exactly one Android MainActivity; found {len(main_activities)}.")
    require(
        main_activities[0].resolve() == activity_path.resolve(),
        "MainActivity source path does not match the configured Android package.",
    )

    for path in (ROOT / "android").rglob("*"):
        if not path.is_file() or path.suffix.lower() not in {".kt", ".java", ".kts", ".xml", ".gradle", ".properties"}:
            continue
        try:
            content = path.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            continue
        require(OBSOLETE_ID not in content, f"Obsolete application ID found in {path.relative_to(ROOT)}.")

    workflow_path = ROOT / ".github/workflows/build_apk.yml"
    workflow = workflow_path.read_text(encoding="utf-8")
    require(
        "uses: actions/checkout@v4" in workflow,
        "Android workflow must use actions/checkout@v4.",
    )
    require(
        not re.search(r"(?m)^\s*ref:\s*main\s*$", workflow),
        "Android workflow must not force checkout of main.",
    )
    require(
        'test "$(git rev-parse HEAD)" = "$GITHUB_SHA"' in workflow,
        "Android workflow must verify the selected workflow commit.",
    )
    require("scripts/verify_android_package.py" in workflow, "Android workflow does not run the package preflight.")
    require(EXPECTED_ID in workflow, f"Android workflow must verify {EXPECTED_ID}.")
    require('name: Verify Secure AAB' in workflow, "Android workflow is missing the AAB verification step.")
    require(
        'BUNDLETOOL_VERSION="1.18.3"' in workflow
        and 'bundletool-all-$BUNDLETOOL_VERSION.jar' in workflow
        and 'releases/download/$BUNDLETOOL_VERSION/' in workflow,
        "Android workflow must download and use the pinned Google bundletool 1.18.3 release.",
    )
    require('dump manifest' in workflow and '--module=base' in workflow, "Android workflow must inspect the base module manifest inside the AAB.")
    require('AAB application ID mismatch' in workflow, "Android workflow must fail when the AAB package ID is incorrect.")
    require("workflow_dispatch:" in workflow, "Android workflow must remain manually triggered.")
    require(not re.search(r"(?m)^\s*(push|pull_request):", workflow), "Automatic push/PR build triggers are not allowed.")

    print(f"PASS: namespace, defaultConfig, secure flavor and MainActivity all use {EXPECTED_ID}.")
    print(f"PACKAGE_ID_ASCII_HEX={EXPECTED_ID.encode('ascii').hex()}")
    print("PASS: no obsolete application ID or applicationIdSuffix found in Android source/configuration.")
    print("PASS: Android workflow checks the selected source commit, verifies the AAB manifest package ID and remains manual-only.")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as error:
        print(f"PACKAGE PREFLIGHT ERROR: {error}", file=sys.stderr)
        raise SystemExit(1)
