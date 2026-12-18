#!/usr/bin/env bash
set -euo pipefail

# Generate only the missing iOS runner. Android and Windows platform files
# are intentionally left untouched.
if [ ! -d ios ]; then
  flutter create --platforms=ios --org iq.moedu.emis .
fi

python3 <<'PY'
from pathlib import Path
import plistlib
import re

ios = Path("ios")
plist_path = ios / "Runner" / "Info.plist"
if not plist_path.exists():
    raise SystemExit(f"Missing generated plist: {plist_path}")

with plist_path.open("rb") as f:
    data = plistlib.load(f)

data.update({
    "CFBundleDisplayName": "مساعد EMIS",
    "NSCameraUsageDescription": "يستخدم مساعد EMIS الكاميرا عند اختيار التقاط صورة للطالب أو المعلم وإرفاقها بسجل EMIS.",
    "NSMicrophoneUsageDescription": "يستخدم مساعد EMIS الميكروفون عند الضغط على زر الإدخال الصوتي لتحويل الكلام إلى نص.",
    "NSSpeechRecognitionUsageDescription": "يستخدم مساعد EMIS التعرف على الكلام لتحويل الإملاء الصوتي إلى نص داخل حقول التطبيق.",
    "NSPhotoLibraryUsageDescription": "يتيح مساعد EMIS اختيار الصور لإرفاقها بسجلات الطلاب والمعلمين.",
    "NSPhotoLibraryAddUsageDescription": "يحتاج مساعد EMIS إلى حفظ الصور فقط عند اختيار المستخدم حفظها على الجهاز.",
})
with plist_path.open("wb") as f:
    plistlib.dump(data, f, sort_keys=False)

# Google ML Kit Selfie Segmentation 1.0.3 uses SwiftPM and requires
# Objective-C linker flags plus model resource bundles. Apply iOS settings.
project = ios / "Runner.xcodeproj" / "project.pbxproj"
if project.exists():
    text = project.read_text(encoding="utf-8")
    text, count = re.subn(
        r"IPHONEOS_DEPLOYMENT_TARGET = [0-9.]+;",
        "IPHONEOS_DEPLOYMENT_TARGET = 15.5;",
        text,
    )
    if count == 0:
        raise SystemExit("Could not locate iOS deployment target in project.pbxproj")
    text = re.sub(
        r"(PRODUCT_BUNDLE_IDENTIFIER = )[^;]+?(\.RunnerTests)?;",
        lambda match: match.group(1) + "iq.moedu.emis.emisapp" + (match.group(2) or "") + ";",
        text,
    )
    # ML Kit SwiftPM binaries require Objective-C categories to be loaded.
    linker_flags = 'OTHER_LDFLAGS = ("$(inherited)", "-ObjC", "-all_load",);'
    pattern = r"(\b[A-F0-9]{24} /\* (?:Debug|Release|Profile) \*/ = \{.*?\n\t\t\};)"
    def add_linker_flags(match):
        block = match.group(1)
        if "PRODUCT_BUNDLE_IDENTIFIER = iq.moedu.emis.emisapp;" not in block:
            return block
        if "OTHER_LDFLAGS" not in block:
            block = block.replace(
                "buildSettings = {",
                "buildSettings = {\n\t\t\t\t" + linker_flags,
                1,
            )
        return block
    text, block_count = re.subn(pattern, add_linker_flags, text, flags=re.DOTALL)
    if block_count < 3 or text.count(linker_flags) != 3:
        raise SystemExit("Could not apply ML Kit linker flags to all three Runner configurations")
    project.write_text(text, encoding="utf-8")
    # Keep Profile wired to CocoaPods' dedicated Profile xcconfig.
    profile_xcconfig = ios / "Flutter" / "Profile.xcconfig"
    profile_xcconfig.write_text(
        '#include? "Pods/Target Support Files/Pods-Runner/Pods-Runner.release.xcconfig"\n'
        '#include "Generated.xcconfig"\n',
        encoding="utf-8",
    )

    profile_ref = "A1B2C3D4E5F60718293A4B5C"
    release_ref = "7AFA3C8E1D35360C0083082E"
    debug_ref = "9740EEB21CF90195004384FC"
    file_ref_line = (
        f"\t\t{profile_ref} /* Profile.xcconfig */ = "
        "{isa = PBXFileReference; lastKnownFileType = text.xcconfig; "
        "name = Profile.xcconfig; path = Flutter/Profile.xcconfig; sourceTree = \"<group>\"; };"
    )
    if "Profile.xcconfig */ = {isa = PBXFileReference" not in text:
        anchor = f"\t\t{release_ref} /* Release.xcconfig */ ="
        if anchor not in text:
            raise SystemExit("Could not locate Release.xcconfig file reference")
        text = text.replace(anchor, file_ref_line + "\n" + anchor, 1)

    group_anchor = f"{release_ref} /* Release.xcconfig */,"
    if f"{profile_ref} /* Profile.xcconfig */," not in text:
        if group_anchor not in text:
            raise SystemExit("Could not locate Flutter xcconfig group")
        text = text.replace(
            group_anchor,
            f"{profile_ref} /* Profile.xcconfig */," + "\n\t\t\t\t" + group_anchor,
            1,
        )

    # Only the Runner target's Profile configuration should use this file.
    profile_block = re.search(
        r"(249021D4217E4FDB00AE95B9 /\* Profile \*/ = \{.*?baseConfigurationReference = )"
        + re.escape(release_ref)
        + r"( /\* Release\.xcconfig \*/;)",
        text,
        flags=re.DOTALL,
    )
    if profile_block:
        text = text[:profile_block.start()] + profile_block.group(1) + profile_ref + " /* Profile.xcconfig */;" + text[profile_block.end():]
    elif f"baseConfigurationReference = {profile_ref} /* Profile.xcconfig */;" not in text:
        raise SystemExit("Could not locate Runner Profile base configuration")

    project.write_text(text, encoding="utf-8")

# Apply ML Kit's iOS deployment target and microphone permission settings.
# Flutter templates may use a numeric platform version, a helper expression,
# or omit the platform declaration entirely.
podfile = ios / "Podfile"
if not podfile.exists():
    raise SystemExit(f"Missing generated CocoaPods Podfile: {podfile}")

text = podfile.read_text(encoding="utf-8")
# Normalize this section on every run. Keep exactly one platform declaration
# and one version variable so repeated workflow runs remain idempotent.
text = re.sub(r"^\s*\$iOSVersion\s*=.*(?:\r?\n|$)", "", text, flags=re.MULTILINE)
text = re.sub(r"^\s*platform\s*:ios\s*,.*(?:\r?\n|$)", "", text, flags=re.MULTILINE)
text = "platform :ios, '15.5'\n$iOSVersion = '15.5'\n\n" + text.lstrip()

marker = "flutter_additional_ios_build_settings(target)"
if marker not in text:
    raise SystemExit("Generated Podfile does not contain Flutter's iOS build-settings hook")

target_patch = """flutter_additional_ios_build_settings(target)
      target.build_configurations.each do |config|
        config.build_settings['EXCLUDED_ARCHS[sdk=*]'] = 'armv7'
        config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = $iOSVersion
        config.build_settings['GCC_PREPROCESSOR_DEFINITIONS'] ||= ['$(inherited)', 'PERMISSION_MICROPHONE=1']
      end"""
if "PERMISSION_MICROPHONE=1" not in text:
    text = text.replace(marker, target_patch, 1)

post_install = "post_install do |installer|"
if post_install not in text:
    raise SystemExit("Generated Podfile does not contain post_install hook")

pods_project_patch = """post_install do |installer|
  installer.pods_project.build_configurations.each do |config|
    config.build_settings['EXCLUDED_ARCHS[sdk=*]'] = 'armv7'
    config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = $iOSVersion
  end"""
if "installer.pods_project.build_configurations.each" not in text:
    text = text.replace(post_install, pods_project_patch, 1)

podfile.write_text(text, encoding="utf-8")

print("iOS project prepared: iOS 15.5+, privacy usage descriptions, ML Kit architecture settings.")
PY
