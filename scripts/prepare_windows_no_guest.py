#!/usr/bin/env python3
"""Exclude guest-only code from the disposable Windows build checkout."""
import argparse
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
GUEST_MARKERS = (
    "guest_demo_students_v1",
    "guest_demo_teachers_v1",
    "guest_demo_employees_v1",
    "guest_demo_administration_v1",
    "guest_demo_grades_v1",
    "guest_demo_student_attendance_v1",
)
PRIVACY_SEGMENTS = (
    (" وضع الضيف بيئة تجريبية منفصلة", "لا تتطلب حساب EMIS."),
    (" في وضع الضيف توجد محاكاة معلنة", "بدلاً من بيانات أشخاص حقيقيين."),
    (" Guest mode is a separate demonstration", "does not require an EMIS account."),
    (" Guest mode includes a clearly labeled simulation", "instead of real personal data."),
)

def prepare(root: Path) -> None:
    lib = root / "lib"
    intro = lib / "intro_screen.dart"
    source = intro.read_text(encoding="utf-8")
    for name in ("IMPORTS", "POLICY", "ROUTE", "WIDGETS"):
        pattern = rf"(?m)^[ \t]*// BEGIN WINDOWS_GUEST_{name}[ \t]*\n[\s\S]*?^[ \t]*// END WINDOWS_GUEST_{name}[ \t]*\n"
        source, count = re.subn(pattern, "", source)
        if count != 1:
            raise RuntimeError(f"Missing or duplicate guest boundary: {name}")
    source = source.replace(
        "Text(_guestEnabled ? 'اختر طريقة الدخول للمتابعة' : 'سجّل الدخول إلى حسابك للمتابعة',",
        "const Text('سجّل الدخول إلى حسابك للمتابعة',",
    ).replace("style: const TextStyle(color: Color(0xFFD9DFEF), fontWeight: FontWeight.w700, fontSize: 15)", "style: TextStyle(color: Color(0xFFD9DFEF), fontWeight: FontWeight.w700, fontSize: 15)")
    if "_guestEnabled" in source or "GuestDemoScreen" in source or "الدخول كضيف" in source:
        raise RuntimeError("Guest entry is still present in Windows intro")

    privacy = lib / "privacy_policy_screen.dart"
    policy = privacy.read_text(encoding="utf-8")
    for first, last in PRIVACY_SEGMENTS:
        start = policy.find(first)
        end = policy.find(last, start)
        if start < 0 or end < 0:
            raise RuntimeError("Guest privacy wording changed; review Windows exclusions")
        policy = policy[:start] + policy[end + len(last):]

    guest_sources = sorted(lib.glob("guest_*.dart"))
    if not guest_sources or not (lib / "guest_demo_screen.dart").is_file():
        raise RuntimeError("No guest module found; check source branch")
    removed = set(guest_sources)
    removed_names = {p.name for p in removed}
    directive = re.compile(r"""\b(?:import|export|part)\s+["']([^"']+)["']""")
    for path in lib.rglob("*.dart"):
        if path in removed:
            continue
        text = source if path == intro else policy if path == privacy else path.read_text(encoding="utf-8")
        for target in directive.findall(text):
            if target.split("/")[-1] in removed_names:
                raise RuntimeError(f"Production module {path.name} imports guest source {target}")

    intro.write_text(source, encoding="utf-8")
    privacy.write_text(policy, encoding="utf-8")
    for path in guest_sources:
        path.unlink()
    for path in (root / "test").glob("guest_*_test.dart"):
        path.unlink()
    print(f"PASS: Windows checkout excludes {len(guest_sources)} guest modules, entry route and guest privacy text.")

def verify_release(release: Path) -> None:
    aot = release / "data" / "app.so"
    if not aot.is_file() or aot.stat().st_size == 0:
        raise RuntimeError(f"Missing Windows AOT library: {aot}")
    data = aot.read_bytes()
    for marker in GUEST_MARKERS:
        if marker.encode("utf-8") in data or marker.encode("utf-16-le") in data:
            raise RuntimeError(f"Guest storage marker in Windows AOT library: {marker}")
    assets = release / "data" / "flutter_assets"
    if not assets.is_dir():
        raise RuntimeError("Missing Flutter assets")
    for path in assets.rglob("*"):
        if path.name.startswith("guest_"):
            raise RuntimeError(f"Guest asset in Windows bundle: {path}")
    print("PASS: Windows AOT and asset bundle passed guest exclusion checks.")

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--verify-release", type=Path)
    args = parser.parse_args()
    if args.verify_release:
        verify_release(args.verify_release)
    else:
        prepare(ROOT)
