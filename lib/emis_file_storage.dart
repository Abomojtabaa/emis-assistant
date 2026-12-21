import 'dart:io';
import 'dart:convert';
import 'package:archive/archive.dart';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Stores generated EMIS documents in persistent, app-owned device storage.
/// On Android this uses the app-specific external files directory, so no
/// broad storage permission is required.
class EmisFileStorage {
  /// The Excel writer may omit RTL even when sheet.isRTL is true.
  /// Keep the actual OOXML direction consistent in all document exporters.
  static String rtlWorksheetXml(String xml) =>
      xml.replaceAllMapped(RegExp(r'<sheetView\b[^>]*>'), (match) {
        var tag = match.group(0)!;
        tag = tag.replaceAll(RegExp(r'\s+(?:rightToLeft|showGridLines)="[^"]*"'), '');
        final position = tag.endsWith('/>') ? tag.length - 2 : tag.length - 1;
        return tag.substring(0, position) +
            ' rightToLeft="1" showGridLines="0"' + tag.substring(position);
      });

  static Uint8List ensureRtlWorkbook(List<int> bytes) {
    final input = ZipDecoder().decodeBytes(bytes);
    final output = Archive();
    for (final file in input.files) {
      if (!file.isFile) continue;
      final data = file.content;
      final content = RegExp(r'^xl/worksheets/sheet\d+\.xml
  static const _androidSaver = MethodChannel('emis.document_save');

  /// Keep the duplicate suffix before the extension, including names already
  /// produced by a document provider with a suffix after the extension.
  static String normalizeFileName(String name) {
    final after = RegExp(r'^(.+)\.([A-Za-z0-9]{1,12})\s*\((\d+)\)(?:\.\2)?$',
        caseSensitive: false).firstMatch(name);
    if (after != null) {
      return '${after.group(1)}(${after.group(3)}).${after.group(2)}';
    }
    final before = RegExp(r'^(.+?)\s+\((\d+)\)(\.[A-Za-z0-9]{1,12})$')
        .firstMatch(name);
    if (before != null) {
      return '${before.group(1)}(${before.group(2)})${before.group(3)}';
    }
    return name;
  }

  /// Do not silently overwrite another file when correcting a provider name.
  static Future<File> _normalizedDesktopFile(String path) async {
    final original = File(path);
    final name = original.uri.pathSegments.last;
    final normalized = normalizeFileName(name);
    if (name == normalized) return original;
    final dot = normalized.lastIndexOf('.');
    final ext = dot < 0 ? '' : normalized.substring(dot);
    final stem = dot < 0 ? normalized : normalized.substring(0, dot);
    final suffix = RegExp(r'^(.*)\((\d+)\)$').firstMatch(stem);
    final base = suffix?.group(1) ?? stem;
    var index = int.tryParse(suffix?.group(2) ?? '') ?? 1;
    var candidate = File('${original.parent.path}${Platform.pathSeparator}$normalized');
    while (await candidate.exists()) {
      index++;
      candidate = File('${original.parent.path}${Platform.pathSeparator}$base($index)$ext');
    }
    return candidate;
  }

  /// Opens the native Save As dialog and saves the supplied bytes.
  ///
  /// Android and iOS require the bytes to be written by the native save provider:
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

    final data = Uint8List.fromList(bytes);
    final normalizedName = normalizeFileName(fileName);
    if (Platform.isAndroid) {
      // Correct MIME and normalize the actual document-provider filename
      // before writing. A content URI is never treated as a filesystem path.
      return _androidSaver.invokeMethod<String>('save', {
        'dialogTitle': dialogTitle,
        'fileName': normalizedName,
        'bytes': data,
      });
    }
    final isMobile = Platform.isIOS;
    final selectedPath = await FilePicker.platform.saveFile(
      dialogTitle: dialogTitle,
      fileName: normalizedName,
      // Mandatory on iOS. FilePicker writes these bytes through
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
    final output = await _normalizedDesktopFile(selectedPath);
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
).hasMatch(file.name)
          ? utf8.encode(rtlWorksheetXml(utf8.decode(data))) : data;
      output.addFile(ArchiveFile(file.name, content.length, content));
    }
    return Uint8List.fromList(ZipEncoder().encodeBytes(output));
  }

  static const _androidSaver = MethodChannel('emis.document_save');

  /// Keep the duplicate suffix before the extension, including names already
  /// produced by a document provider with a suffix after the extension.
  static String normalizeFileName(String name) {
    final after = RegExp(r'^(.+)\.([A-Za-z0-9]{1,12})\s*\((\d+)\)(?:\.\2)?$',
        caseSensitive: false).firstMatch(name);
    if (after != null) {
      return '${after.group(1)}(${after.group(3)}).${after.group(2)}';
    }
    final before = RegExp(r'^(.+?)\s+\((\d+)\)(\.[A-Za-z0-9]{1,12})$')
        .firstMatch(name);
    if (before != null) {
      return '${before.group(1)}(${before.group(2)})${before.group(3)}';
    }
    return name;
  }

  /// Do not silently overwrite another file when correcting a provider name.
  static Future<File> _normalizedDesktopFile(String path) async {
    final original = File(path);
    final name = original.uri.pathSegments.last;
    final normalized = normalizeFileName(name);
    if (name == normalized) return original;
    final dot = normalized.lastIndexOf('.');
    final ext = dot < 0 ? '' : normalized.substring(dot);
    final stem = dot < 0 ? normalized : normalized.substring(0, dot);
    final suffix = RegExp(r'^(.*)\((\d+)\)$').firstMatch(stem);
    final base = suffix?.group(1) ?? stem;
    var index = int.tryParse(suffix?.group(2) ?? '') ?? 1;
    var candidate = File('${original.parent.path}${Platform.pathSeparator}$normalized');
    while (await candidate.exists()) {
      index++;
      candidate = File('${original.parent.path}${Platform.pathSeparator}$base($index)$ext');
    }
    return candidate;
  }

  /// Opens the native Save As dialog and saves the supplied bytes.
  ///
  /// Android and iOS require the bytes to be written by the native save provider:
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

    final data = Uint8List.fromList(bytes);
    final normalizedName = normalizeFileName(fileName);
    if (Platform.isAndroid) {
      // Correct MIME and normalize the actual document-provider filename
      // before writing. A content URI is never treated as a filesystem path.
      return _androidSaver.invokeMethod<String>('save', {
        'dialogTitle': dialogTitle,
        'fileName': normalizedName,
        'bytes': data,
      });
    }
    final isMobile = Platform.isIOS;
    final selectedPath = await FilePicker.platform.saveFile(
      dialogTitle: dialogTitle,
      fileName: normalizedName,
      // Mandatory on iOS. FilePicker writes these bytes through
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
    final output = await _normalizedDesktopFile(selectedPath);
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
