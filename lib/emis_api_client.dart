import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'emis_data_engine.dart';

/// Pooled, first-party EMIS transport. No response body or token is persisted.
/// GET may be retried; mutations are never replayed automatically.
class EmisApiClient {
  EmisApiClient({http.Client? client, String? token, bool loggedOut = false})
      : _client = client ?? http.Client(), _sessionToken = _normalizeToken(token),
        _loggedOut = loggedOut;
  String? _sessionToken;
  bool _loggedOut;
  static String? _normalizeToken(String? value) {
    final token = value?.trim().replaceFirst(RegExp(r'^Bearer\s+', caseSensitive: false), '');
    return token == null || token.isEmpty ? null : token;
  }
  void rebindToken(String token) {
    if (_closed || _loggedOut) throw StateError('EMIS session closed');
    _sessionToken = _normalizeToken(token);
    _inFlight.clear();
    data.invalidate();
  }
  void _validateAuth(Map<String,String> headers) {
    String? auth;
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'authorization') auth = _normalizeToken(entry.value);
    }
    if (auth != null && (_loggedOut || (_sessionToken != null && auth != _sessionToken))) {
      throw StateError('Credentials belong to an inactive EMIS session');
    }
  }
  static EmisApiClient shared = EmisApiClient();
  final http.Client _client;
  final EmisDataEngine data = EmisDataEngine();
  final Map<String, Future<http.Response>> _inFlight = {};
  bool _closed = false;
  int requests = 0, coalesced = 0, retries = 0, failures = 0;
  int? lastStatus, lastDurationMs;

  static void resetSession({String? token, bool loggedOut = false}) {
    shared.close();
    shared = EmisApiClient(token: token, loggedOut: loggedOut);
  }

  void close() {
    _closed = true;
    _inFlight.clear();
    data.close();
    _sessionToken = null;
    _client.close();
  }

  static bool isTrusted(Uri uri) => uri.scheme == 'https' &&
      uri.host == 'emis.moedu.gov.iq' && uri.port == 443 &&
      uri.userInfo.isEmpty;

  Future<http.Response> get(Uri uri, Map<String, String> headers, {
    bool coalesce = false, int maxRetries = 1, bool fresh = false,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    _validate(uri);
    _validateAuth(headers);
    if (fresh && EmisDataEngine.isRoster(uri)) data.invalidate();
    final canMerge = coalesce && !fresh && !EmisDataEngine.wantsFresh(headers) &&
        data.pendingWrites == 0;
    return data.readPage(uri, headers, () => _getUncached(uri, headers,
      coalesce: canMerge, maxRetries: maxRetries, timeout: timeout), fresh: fresh);
  }

  Future<http.Response> _getUncached(Uri uri, Map<String, String> headers, {
    required bool coalesce, required int maxRetries, required Duration timeout,
  }) async {
    final entries = headers.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final key = jsonEncode([uri.toString(), entries.map((e) =>
      [e.key, e.value]).toList(), maxRetries, timeout.inMicroseconds, data.revision]);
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
    if (_closed || _loggedOut) throw StateError('EMIS session closed');
    if (!isTrusted(uri)) throw ArgumentError('Untrusted EMIS destination');
  }

  /// Only this exact public font family is allowed outside EMIS, without
  /// credentials. It is not an EMIS data request.
  static bool isPublicFont(http.BaseRequest request) =>
      request.method.toUpperCase() == 'GET' &&
      request.url.scheme == 'https' && request.url.host == 'raw.githubusercontent.com' &&
      request.url.port == 443 && request.url.userInfo.isEmpty &&
      request.url.path.startsWith('/google/fonts/main/ofl/notonaskharabic/') &&
      !request.url.hasQuery &&
      !request.headers.keys.any((k) => const {'authorization','cookie','proxy-authorization','referer'}.contains(k.toLowerCase()));

  Future<http.Response> _dispatch(http.BaseRequest request, Duration timeout,
      {bool publicAsset = false}) async {
    if (!publicAsset) {
      _validate(request.url);
      _validateAuth(request.headers);
    }
    if (_closed) throw StateError('EMIS session closed');
    request.followRedirects = false;
    final mutation = !publicAsset && !const {'GET','HEAD','OPTIONS'}.contains(request.method.toUpperCase());
    if (mutation) data.beginMutation();
    final watch = Stopwatch()..start();
    requests++;
    try {
      final operation = (() async {
        final stream = await _client.send(request);
        return http.Response.fromStream(stream);
      })();
      // If the caller times out, the server may still commit the write.
      // Keep the cache blocked until the underlying request has settled.
      final response = await (mutation
          ? operation.whenComplete(data.endMutation)
          : operation).timeout(timeout);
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

  Future<http.Response> _send(String method, Uri uri,
      Map<String, String> headers, Duration timeout, {String? body}) {
    final request = http.Request(method, uri)..headers.addAll(headers);
    if (body != null) request.body = body;
    return _dispatch(request, timeout);
  }

  /// Compatibility path for existing request payloads and multipart uploads.
  /// It deliberately does not retry writes or change the original body.
  Future<http.StreamedResponse> sendRequest(http.BaseRequest request,
      {Duration timeout = const Duration(seconds: 90)}) async {
    final http.Response response;
    if (isPublicFont(request)) {
      response = await _dispatch(request, timeout, publicAsset: true);
    } else {
      _validate(request.url);
      if (request.method.toUpperCase() == 'GET' &&
          request is http.Request && request.bodyBytes.isEmpty) {
        response = await get(request.url, request.headers,
          coalesce: true, maxRetries: 0, timeout: timeout);
      } else {
        response = await _dispatch(request, timeout);
      }
    }
    return http.StreamedResponse(Stream.value(response.bodyBytes), response.statusCode,
      contentLength: response.bodyBytes.length, headers: response.headers,
      reasonPhrase: response.reasonPhrase, request: request,
      isRedirect: response.isRedirect, persistentConnection: response.persistentConnection);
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
    'dataHits': data.hits, 'dataMisses': data.misses,
    'dataMerged': data.merged, 'cachedEntries': data.cachedEntries,
    'dataRevision': data.revision,
  };
}
