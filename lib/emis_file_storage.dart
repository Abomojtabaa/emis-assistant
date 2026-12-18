import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

/// Stores generated EMIS documents in persistent, app-owned device storage.
/// On Android this uses the app-specific external files directory, so no
/// broad storage permission is required.
class EmisFileStorage {
  /// Opens the native Save As dialog and saves the supplied bytes.
  ///
  /// Android and iOS require [bytes] to be passed to FilePicker.saveFile:
  /// the native document picker owns the destination and writes the content.
  /// Treating its returned document URI as a dart:io File path causes errors
  /// (and cannot reliably write to Storage Access Framework destinations).
  ///
  /// Desktop platforms return a filesystem path, so write and verify the
  /// bytes ourselves there. Keep this shared path consistent for PDF, PNG,
  /// Excel, and other generated EMIS documents.
  static Future<String?> saveBytes({
    required String dialogTitle,
    required String fileName,
    required List<int> bytes,
  }) async {
    if (bytes.isEmpty) {
      throw StateError('لا يمكن حفظ ملف فارغ.');
    }

    final isMobile = Platform.isAndroid || Platform.isIOS;
    final data = Uint8List.fromList(bytes);
    final selectedPath = await FilePicker.platform.saveFile(
      dialogTitle: dialogTitle,
      fileName: fileName,
      // Mandatory on Android/iOS. FilePicker writes these bytes through
      // the native picker; do not try to reopen its content URI with File.
      bytes: isMobile ? data : null,
    );
    if (selectedPath == null || selectedPath.trim().isEmpty) return null;

    if (isMobile) {
      // The native picker has already saved the bytes. Its returned value may
      // be a content/document URI rather than a normal filesystem path.
      return selectedPath;
    }

    // Desktop save dialogs select a destination; Dart writes the contents.
    final output = File(selectedPath);
    await output.parent.create(recursive: true);
    await output.writeAsBytes(data, flush: true);

    if (!await output.exists()) {
      throw FileSystemException(
        'لم يتم إنشاء الملف في المسار المحدد.',
        selectedPath,
      );
    }
    final actualLength = await output.length();
    if (actualLength != data.length) {
      throw FileSystemException(
        'حجم الملف المحفوظ لا يطابق حجم البيانات الأصلية.',
        selectedPath,
      );
    }
    return output.absolute.path;
  }

  static Future<Directory> createExportDirectory(String category) async {
    final base = await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    final root = Directory('${base.path}/EMIS/Exports/$category');
    await root.create(recursive: true);

    final now = DateTime.now();
    final stamp = '${now.year}${_two(now.month)}${_two(now.day)}_'
        '${_two(now.hour)}${_two(now.minute)}${_two(now.second)}';
    final output = Directory('${root.path}/$stamp');
    await output.create(recursive: true);
    return output;
  }

  static Future<Directory> exportRoot(String category) async {
    final base = await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    final root = Directory('${base.path}/EMIS/Exports/$category');
    await root.create(recursive: true);
    return root;
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
}
