import 'dart:typed_data';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'emis_api_client.dart';

/// All EMIS record images use the same authenticated transport, never
/// Flutter's independent NetworkImage HTTP client. No persistent image cache.
class EmisNetworkImage extends StatefulWidget {
  const EmisNetworkImage(this.url, {super.key, this.headers, this.fit,
    this.width, this.height, this.errorBuilder});
  final String url;
  final Map<String,String>? headers;
  final BoxFit? fit;
  final double? width, height;
  final ImageErrorWidgetBuilder? errorBuilder;
  @override
  State<EmisNetworkImage> createState() => _EmisNetworkImageState();
}

class _EmisNetworkImageState extends State<EmisNetworkImage> {
  late Future<Uint8List> _bytes;
  late EmisApiClient _engine;
  Future<Uint8List> _load() async {
    final uri = Uri.parse(widget.url);
    final response = await _engine.get(uri, {
      ...?widget.headers, 'Accept': 'image/*',
    }, coalesce: true, maxRetries: 0, timeout: const Duration(seconds: 15));
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      throw StateError('تعذر تحميل الصورة');
    }
    return response.bodyBytes;
  }
  @override
  void initState() {
    super.initState();
    _engine = EmisApiClient.shared;
    _bytes = _load();
  }
  @override
  void didUpdateWidget(covariant EmisNetworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || !mapEquals(oldWidget.headers, widget.headers)) {
      _bytes = _load();
    }
  }
  Widget _fallback(BuildContext context, Object error, StackTrace? stack) =>
      widget.errorBuilder?.call(context, error, stack) ??
      const Center(child: Icon(Icons.broken_image_outlined));
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _bytes, builder: (context, snapshot) {
      if (!identical(_engine, EmisApiClient.shared)) {
        return _fallback(context, StateError('EMIS session closed'), null);
      }
      if (snapshot.connectionState != ConnectionState.done) {
        return SizedBox(width: widget.width, height: widget.height,
          child: const Center(child: Icon(Icons.person_outline)));
      }
      if (snapshot.hasError || !snapshot.hasData) {
        return _fallback(context, snapshot.error ?? StateError('No image'), snapshot.stackTrace);
      }
      return Image.memory(snapshot.data!, width: widget.width, height: widget.height,
        fit: widget.fit, cacheWidth: widget.fit == BoxFit.cover ? 384 : null,
        errorBuilder: _fallback);
    });
}
