import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_navigator.dart';

/// Shows a one-time, just-in-time disclosure before a sensitive feature is used.
/// Declining the disclosure prevents the feature from requesting OS permission
/// or opening the camera.
Future<bool> showEmisSensitiveFeatureDisclosure({
  required String preferenceKey,
  required String title,
  required String message,
}) async {
  final preferences = await SharedPreferences.getInstance();
  if (preferences.getBool(preferenceKey) == true) return true;

  final context = emisNavigatorKey.currentContext;
  if (context == null || !context.mounted) return false;

  final accepted = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      title: Text(title, textAlign: TextAlign.right),
      content: SingleChildScrollView(
        child: Text(message, textAlign: TextAlign.right),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('ليس الآن'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('موافق والمتابعة'),
        ),
      ],
    ),
  );

  if (accepted != true) return false;
  await preferences.setBool(preferenceKey, true);
  return true;
}
