import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:excel_community/excel_community.dart' as xls;

/// CPU-only jobs. Never pass widgets, clients, platform channels or tokens.
/// Limit worker isolates globally to avoid saturating low-end devices.
class EmisPerformanceEngine {
  EmisPerformanceEngine._();
  static const int maxWorkers = 2;
  static int _active = 0;
  static final _waiting = <Completer<void>>[];

  static Future<R> run<M, R>(ComputeCallback<M, R> callback, M message) async {
    if (_active < maxWorkers) {
      _active++;
    } else {
      final permit = Completer<void>();
      _waiting.add(permit);
      await permit.future;
    }
    try {
      return await compute(callback, message, debugLabel: 'emis.cpu');
    } finally {
      if (_waiting.isNotEmpty) {
        _waiting.removeAt(0).complete();
      } else {
        _active--;
      }
    }
  }

  /// Event queue, not a microtask, so pending input can be processed.
  static Future<void> yieldToUi() => Future<void>.delayed(Duration.zero);

  static dynamic _strictJson(Uint8List bytes) => jsonDecode(utf8.decode(bytes));
  static dynamic _lenientJson(Uint8List bytes) {
    final text = utf8.decode(bytes, allowMalformed: true).trim();
    return text.isEmpty ? <String, dynamic>{} : jsonDecode(text);
  }

  static Future<dynamic> decodeJson(Uint8List bytes, {bool lenient = false}) async {
    final parser = lenient ? _lenientJson : _strictJson;
    if (bytes.length < 32 * 1024) return parser(bytes);
    return run(parser, bytes);
  }

  static bool imageIsValid(Uint8List bytes) {
    final image = img.decodeImage(bytes);
    return image != null && image.width > 0 && image.height > 0;
  }

  static Uint8List? resizePhoto(Uint8List bytes) {
    final image = img.decodeImage(bytes);
    if (image == null) return null;
    return Uint8List.fromList(img.encodeJpg(
      img.copyResize(image, width: 256), quality: 82));
  }

  static List<int>? encodeWorkbook(xls.Excel book) => book.encode();
}
