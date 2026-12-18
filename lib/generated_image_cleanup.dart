import 'dart:io';

/// Deletes only image files created by EMIS image-processing workflows.
/// User-selected originals are never removed by this helper.
bool isGeneratedEmisImage(File? file) {
  if (file == null) return false;
  final path = file.path;
  return path.contains('_nobg_') ||
      path.contains('_win_nobg_') ||
      path.contains('_prep_') ||
      path.contains('_seg_');
}

Future<void> cleanupGeneratedEmisImage(File? file) async {
  if (!isGeneratedEmisImage(file)) return;
  try {
    if (await file!.exists()) await file.delete();
  } catch (_) {
    // Cleanup is best-effort and must not interrupt the main workflow.
  }
}
