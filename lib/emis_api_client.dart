import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;

/// Pooled, first-party EMIS transport. No response body or token is persisted.
/// GET may be retried; mutations are never replayed automatically.
class EmisApiClient {
  EmisApiClient({http.Client? client}) : _client = client ?? http.Client();
  static EmisApiClient shared = EmisApiClient();
  final http.Client _client;
  final Map<String, Future<http.Response>> _inFlight = {};
  bool _closed = false;
  int requests = 0, coalesced = 0, retries = 0, failures = 0;
  int? lastStatus, lastDurationMs;

  static void resetSession() {
    shared.close();
    shared = EmisApiClient();
  }

  void close() {
    _closed = true;
    _inFlight.clear();
    _client.close();
  }

  static bool isTrusted(Uri uri) => uri.scheme == 'https' &&
      uri.host == 'emis.moedu.gov.iq' && uri.port == 443 &&
      uri.userInfo.isEmpty;

  Future<http.Response> get(Uri uri, Map<String, String> headers, {
    bool coalesce = false, int maxRetries = 1,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    _validate(uri);
    final entries = headers.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final key = jsonEncode([uri.toString(), entries.map((e) =>
      [e.key, e.value]).toList(), maxRetries, timeout.inMicroseconds]);
    if (!coalesce) return _get(uri, headers, maxRetries, timeout);
    final active = _inFlight[key];
    if (active != null) {
      coalesced++;
      return active;
    }
    final request = _get(uri, headers, maxRetries, timeout);
    _inFlight[key] = request;
    try {
      return await request;
    } finally {
      if (identical(_inFlight[key], request)) _inFlight.remove(key);
    }
  }

  void _validate(Uri uri) {
    if (_closed) throw StateError('EMIS session closed');
    if (!isTrusted(uri)) throw ArgumentError('Untrusted EMIS destination');
  }

  Future<http.Response> _send(String method, Uri uri,
      Map<String, String> headers, Duration timeout, {String? body}) async {
    _validate(uri);
    final watch = Stopwatch()..start();
    requests++;
    try {
      final request = http.Request(method, uri)
        ..followRedirects = false
        ..headers.addAll(headers);
      if (body != null) request.body = body;
      final response = await (() async {
        final stream = await _client.send(request);
        return http.Response.fromStream(stream);
      })().timeout(timeout);
      lastStatus = response.statusCode;
      if (response.statusCode >= 400) failures++;
      if (_closed) throw StateError('EMIS session closed');
      return response;
    } catch (_) {
      failures++;
      rethrow;
    } finally {
      lastDurationMs = watch.elapsedMilliseconds;
    }
  }

  Future<http.Response> _get(Uri uri, Map<String, String> headers,
      int maxRetries, Duration timeout) async {
    for (var attempt = 0; ; attempt++) {
      try {
        final res = await _send('GET', uri, headers, timeout);
        // Do not retry authentication errors, malformed input or redirects.
        if (attempt >= maxRetries || !const {408, 429, 502, 503, 504}.contains(res.statusCode)) {
          return res;
        }
        final retryAfter = int.tryParse(res.headers['retry-after'] ?? '');
        if (res.statusCode == 429 && (retryAfter == null || retryAfter > 5)) return res;
        retries++;
        await Future<void>.delayed(Duration(milliseconds:
          retryAfter != null && retryAfter > 0 && retryAfter <= 5
            ? retryAfter * 1000 : 400 * (attempt + 1)));
      } on TimeoutException {
        if (attempt >= maxRetries || _closed) rethrow;
        retries++;
        await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
      } on http.ClientException {
        if (attempt >= maxRetries || _closed) rethrow;
        retries++;
        await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
      }
    }
  }

  Future<http.Response> post(Uri uri, Map<String, String> headers, String body,
      {Duration timeout = const Duration(seconds: 25)}) =>
      _send('POST', uri, headers, timeout, body: body);

  Map<String, int?> get diagnostics => {
    'requests': requests, 'coalesced': coalesced, 'retries': retries,
    'failures': failures, 'lastStatus': lastStatus,
    'lastDurationMs': lastDurationMs,
  };
}
