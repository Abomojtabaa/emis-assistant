import 'dart:io';

import 'package:permission_handler/permission_handler.dart';

import 'sensitive_feature_disclosure.dart';

/// Requests microphone access only after a clear disclosure.
/// Desktop speech providers are subject to their own OS/browser permission UI.
Future<bool> ensureEmisMicrophonePermission() async {
  final disclosed = await showEmisSensitiveFeatureDisclosure(
    preferenceKey: 'emis_microphone_disclosure_accepted_v1',
    title: 'استخدام الميكروفون',
    message: 'يستخدم مساعد EMIS الميكروفون عندما تضغط زر الإدخال الصوتي. '
        'يُرسل الصوت إلى خدمة التعرف الصوتي المتاحة على جهازك لتحويله إلى نص؛ '
        'وقد تتم معالجته بواسطة مزود النظام أو Google بحسب إعدادات جهازك. '
        'لن يبدأ الاستماع إذا اخترت «ليس الآن»، ويمكنك إيقافه أو سحب الإذن لاحقاً من إعدادات الجهاز.',
  );
  if (!disclosed) return false;

  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    // The operating system/browser will display its own microphone prompt.
    return true;
  }

  final current = await Permission.microphone.status;
  if (current.isGranted) return true;
  final requested = await Permission.microphone.request();
  return requested.isGranted;
}
