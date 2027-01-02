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

  // Keep the original oriented pixels for alpha compositing. ML Kit receives
  // a JPEG of the same dimensions, but the result is not recompressed to JPEG.
  static ({img.Image source, Uint8List jpeg}) prepareSegmentation(Uint8List bytes) {
    var source = img.decodeImage(bytes);
    if (source == null) throw StateError('تعذر قراءة الصورة');
    source = img.bakeOrientation(source);
    const maxDimension = 512;
    if (source.width > maxDimension || source.height > maxDimension) {
      source = img.copyResize(source,
        width: source.width >= source.height ? maxDimension : null,
        height: source.height > source.width ? maxDimension : null,
        interpolation: img.Interpolation.linear);
    }
    return (source: source, jpeg: Uint8List.fromList(img.encodeJpg(source, quality: 90)));
  }

  static Uint8List applySegmentation(({img.Image source, List<double> confidences}) job) {
    final source = job.source;
    if (job.confidences.length < source.width * source.height) {
      throw StateError('بيانات القناع غير مكتملة');
    }
    final result = img.Image(width: source.width, height: source.height, numChannels: 4);
    for (var y = 0; y < source.height; y++) {
      for (var x = 0; x < source.width; x++) {
        final confidence = job.confidences[y * source.width + x].clamp(0.0, 1.0);
        final alpha = ((confidence - 0.35) / 0.40 * 255.0).round().clamp(0, 255);
        final pixel = source.getPixel(x, y);
        result.setPixelRgba(x, y, pixel.r, pixel.g, pixel.b, alpha);
      }
    }
    return Uint8List.fromList(img.encodePng(result, level: 6));
  }

  static List<int>? encodeWorkbook(xls.Excel book) => book.encode();
}
