import 'dart:async';
import 'dart:io' as io;
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'emis_data_engine.dart';

enum EmisLoginStatus { valid, rejected, forbidden, unavailable }

class EmisLoginVerification {
  const EmisLoginVerification(this.status,{this.profile});
  final EmisLoginStatus status;
  final Map<String,dynamic>? profile;
}

/// Pooled, first-party EMIS transport. No response body or token is persisted.
/// GET may be retried; mutations are never replayed automatically.
/// Refresh credentials and prior token aliases live only in this session.
class EmisApiClient {
  // The notebook has an independent, per-login cookie jar. No EMIS bearer,
  // persisted credentials, automatic redirects or retries of form submissions.
  static Map<String, String> notebookForm(String html, String number, String pin) {
    final hidden = <String, String>{};
    for (final input in RegExp(r'<input\b[^>]*>', caseSensitive: false).allMatches(html)) {
      final attributes = <String, String>{
        for (final m in RegExp(r'''(\w+)\s*=\s*["']([^"']*)["']''').allMatches(input[0]!))
          m[1]!.toLowerCase(): m[2]!,
      };
      if (attributes['type'] == 'hidden') {
        hidden[attributes['name'] ?? ''] = attributes['value'] ?? '';
      }
    }
    final token = hidden['__RequestVerificationToken'];
    if (hidden['_handler'] != 'LoginForm' || token == null || token.isEmpty) {
      throw const FormatException('Notebook form unavailable');
    }
    return {
      '_handler': 'LoginForm', '__RequestVerificationToken': token,
      'Model.PSchCode': number, 'Model.Password': pin,
    };
  }

  static Future<List<String>> notebookLogin(String number, String pin) async {
    const origin = 'https://edustd.ur.gov.iq';
    final login = Uri.parse('$origin/login?ReturnUrl=%2Fstudentssch');
    final client = io.HttpClient()..connectionTimeout = const Duration(seconds: 12);
    final jar = <String, io.Cookie>{};
    Future<(int, String)> send(Uri uri, [Map<String, String>? form]) async {
      final request = await client.openUrl(form == null ? 'GET' : 'POST', uri);
      request.followRedirects = false;
      request.cookies.addAll(jar.values);
      request.headers.set('Accept', 'text/html');
      if (form != null) {
        request.headers.set('Origin', origin);
        request.headers.set('Referer', login.toString());
        request.headers.set('Content-Type', 'application/x-www-form-urlencoded');
        request.add(utf8.encode(Uri(queryParameters: form).query));
      }
      final response = await request.close();
      for (final cookie in response.cookies) {
        if (cookie.value.isEmpty || cookie.maxAge == 0) {
          jar.remove(cookie.name);
        } else {
          jar[cookie.name] = cookie;
        }
      }
      final html = await response.transform(utf8.decoder).join();
      if (response.statusCode == 403) throw const io.HttpException('403');
      return (response.statusCode, html);
    }
    try {
      const limit = Duration(seconds: 20);
      final page = await send(login).timeout(limit);
      if (page.$1 != 200) throw const io.HttpException('login');
      final fields = notebookForm(page.$2, number, pin);
      final result = await send(login, fields).timeout(limit);
      if (result.$1 == 200 || result.$1 == 401) return [];
      if (![302, 303].contains(result.$1) || jar.isEmpty) {
        throw const io.HttpException('session');
      }
      // Never follow the HTTP Location. Verify access at the fixed HTTPS route.
      final check = await send(Uri.parse('$origin/studentssch')).timeout(limit);
      if (check.$1 != 200 || check.$2.contains('name="Model.Password"') ||
          !check.$2.contains('/logout')) {
        throw const io.HttpException('verification');
      }
      return [for (final c in jar.values)
        '${c.name}=${c.value}; Path=/; Secure; HttpOnly; SameSite=Lax'];
    } finally {
      client.close(force: true);
    }
  }

  EmisApiClient({http.Client? client, http.Client? classroomReadClient,
    String? token, String? refreshToken, bool loggedOut = false})
      : _client = client ?? http.Client(),
        _classroomReadClient = classroomReadClient ?? client ?? http.Client(),
        _sessionToken = _normalizeToken(token),
        _refreshToken = _normalizeToken(refreshToken), _loggedOut = loggedOut;
  String? _sessionToken;
  bool _loggedOut;
  String? _refreshToken;
  final Set<String> _priorTokens = {};
  Future<bool>? _refreshing;
  Future<void>? _checking;
  Timer? _sessionMonitor;
  DateTime? _lastRefreshAttempt;
  int? _lastRefreshHttpStatus;
  int sessionChecks = 0, sessionRefreshes = 0, sessionRefreshFailures = 0;
  static const sessionCheckInterval = Duration(minutes: 2);
  static const _refreshLead = Duration(seconds: 90);
  static const _refreshCooldown = Duration(seconds: 15);
  static String? _normalizeToken(String? value) {
    final token = value?.trim().replaceFirst(RegExp(r'^Bearer\s+', caseSensitive: false), '');
    return token == null || token.isEmpty ? null : token;
  }
  void rebindToken(String token) {
    if (_closed || _loggedOut) throw StateError('EMIS session closed');
    _sessionToken = _normalizeToken(token);
    _priorTokens.clear();
    _refreshToken = null;
    _inFlight.clear();
    data.invalidate();
  }
  void _validateAuth(Map<String,String> headers) {
    String? auth;
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'authorization') auth = _normalizeToken(entry.value);
    }
    if (auth != null && (_loggedOut || (_sessionToken != null && auth != _sessionToken && !_priorTokens.contains(auth)))) {
      throw StateError('Credentials belong to an inactive EMIS session');
    }
  }
  /// Resolve only credentials belonging to this login; never upgrade a token
  /// from a different account or attach credentials to a public request.
  String authorizationFor(String original) {
    if (_closed || _loggedOut) throw StateError('EMIS session closed');
    _validateAuth({'Authorization': original});
    return _normalizeToken(original) == null || _sessionToken == null
        ? original : 'Bearer $_sessionToken';
  }

  String? _requestToken(Map<String, String> headers) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'authorization') {
        return _normalizeToken(entry.value);
      }
    }
    return null;
  }

  bool get _canRefresh => !_closed && !_loggedOut &&
      _sessionToken != null && _refreshToken != null;

  bool get _expiresSoon {
    try {
      final parts = _sessionToken?.split('.');
      if (parts == null || parts.length != 3) return false;
      // exp is a scheduling hint only; the server remains authoritative.
      final claims = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      final exp = claims is Map ? claims['exp'] : null;
      if (exp is! num) return false;
      return DateTime.now().add(_refreshLead).millisecondsSinceEpoch >= exp * 1000;
    } catch (_) { return false; }
  }

  /// Single-flight refresh. The rejected token check avoids refreshing twice
  /// when multiple concurrent requests receive 401 for the same old token.
  Future<bool> refreshAccessToken({String? rejectedToken}) async {
    if (_closed || _loggedOut) return false;
    if (rejectedToken != null && _sessionToken != null &&
        rejectedToken != _sessionToken && _priorTokens.contains(rejectedToken)) return true;
    final active = _refreshing;
    if (active != null) return active;
    if (!_canRefresh) return false;
    final last = _lastRefreshAttempt;
    if (last != null && DateTime.now().difference(last) < _refreshCooldown) return false;
    _lastRefreshAttempt = DateTime.now();
    final future = _refresh();
    _refreshing = future;
    try { return await future; }
    finally { if (identical(_refreshing, future)) _refreshing = null; }
  }

  Future<http.Response> _sessionCall(http.Request request) async {
    _validate(request.url);
    request.followRedirects = false;
    return (() async => http.Response.fromStream(await _client.send(request)))()
        .timeout(const Duration(seconds: 15));
  }

  Future<bool> _refresh() async {
    final previous = _sessionToken!;
    final refresh = _refreshToken!;
    _lastRefreshHttpStatus = null;
    try {
      final request = http.Request('POST', Uri.https('emis.moedu.gov.iq', '/api/account/refresh'))
        ..headers.addAll({'Accept': 'application/json', 'Content-Type': 'application/json'})
        ..body = jsonEncode({'accessToken': previous, 'refreshToken': refresh});
      final response = await _sessionCall(request);
      _lastRefreshHttpStatus=response.statusCode;
      if (_closed || _loggedOut || _sessionToken != previous || _refreshToken != refresh) return false;
      if (response.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map) {
          final payload = decoded['data'] is Map ? decoded['data'] as Map : decoded;
          final tokenValue = payload['token'] ?? decoded['token'];
          final nested = tokenValue is Map ? tokenValue : null;
          final access = payload['accessToken'] ?? decoded['accessToken'] ??
              nested?['accessToken'] ?? (tokenValue is String ? tokenValue : null);
          final rotated = payload['refreshToken'] ?? decoded['refreshToken'] ?? nested?['refreshToken'];
          final next = access is String ? _normalizeToken(access) : null;
          if (next != null) {
            // Same authenticated session: keep old page credentials as aliases,
            // but send only the current token. Do not invalidate active roster
            // scans merely because the credential was renewed.
            if (next != previous) _priorTokens.add(previous);
            _sessionToken = next;
            if (rotated is String) _refreshToken = _normalizeToken(rotated) ?? refresh;
            sessionRefreshes++;
            return true;
          }
        }
      }
    } catch (_) {
      // Network errors must not discard a valid session or disclose credentials.
    }
    sessionRefreshFailures++;
    return false;
  }

  /// Server-verified profile, using the existing one-time renewal/read replay.
  Future<EmisLoginVerification> verifyLogin() async {
    final token=_sessionToken;
    if (_closed||_loggedOut||token==null)
      return const EmisLoginVerification(EmisLoginStatus.rejected);
    try {
      final response=await get(Uri.https('emis.moedu.gov.iq','/api/account/getloggedinuser'),
        {'Authorization':'Bearer $token','Accept':'application/json',
          'Cache-Control':'no-cache','Pragma':'no-cache'},
        fresh:true,maxRetries:0,timeout:const Duration(seconds:15));
      if (response.statusCode==401) {
        if (_canRefresh && _sessionToken==token &&
            !const {400,401,403}.contains(_lastRefreshHttpStatus)) {
          return const EmisLoginVerification(EmisLoginStatus.unavailable);
        }
        return const EmisLoginVerification(EmisLoginStatus.rejected);
      }
      if (response.statusCode==403)
        return const EmisLoginVerification(EmisLoginStatus.forbidden);
      if (response.statusCode!=200)
        return const EmisLoginVerification(EmisLoginStatus.unavailable);
      dynamic raw=jsonDecode(utf8.decode(response.bodyBytes));
      if (raw is Map) {
        if(raw['success']==false||raw['isSuccess']==false)
          return const EmisLoginVerification(EmisLoginStatus.unavailable);
        if(raw['data'] is Map) {raw=raw['data'];}
        else if(raw['result'] is Map) {raw=raw['result'];}
      } else if(raw is List&&raw.isNotEmpty&&raw.first is Map) {raw=raw.first;}
      if(raw is! Map||raw.isEmpty||raw['success']==false||raw['isSuccess']==false)
        return const EmisLoginVerification(EmisLoginStatus.unavailable);
      final profile=Map<String,dynamic>.from(raw);
      const identityKeys=['id','userId','userName','employeeName','employeeFullName',
        'fullName','name','firstName','roles','isTeacher'];
      final recognized=identityKeys.any((key){
        final value=profile[key];
        return (key=='isTeacher'&&value is bool)||(value is num&&value>0)||
          (value is String&&value.trim().isNotEmpty&&value.trim().toLowerCase()!='null')||
          (key=='roles'&&value is List&&value.isNotEmpty);
      });
      if(!recognized||_closed||_loggedOut)
        return const EmisLoginVerification(EmisLoginStatus.unavailable);
      return EmisLoginVerification(EmisLoginStatus.valid,profile:profile);
    }catch(_){
      return const EmisLoginVerification(EmisLoginStatus.unavailable);
    }
  }

  /// A lightweight, uncached authenticated probe; no roster or user data is
  /// retained. A failed connection is retried on a later tick or request.
  Future<void> checkSession() async {
    if (_closed || _loggedOut || _sessionToken == null) return;
    final active = _checking;
    if (active != null) return active;
    final future = _checkSession();
    _checking = future;
    try { await future; }
    finally { if (identical(_checking, future)) _checking = null; }
  }

  Future<void> _checkSession() async {
    try {
      if (_expiresSoon) await refreshAccessToken();
      final active = _refreshing;
      if (active != null) await active;
      final sent = _sessionToken;
      if (_closed || _loggedOut || sent == null) return;
      sessionChecks++;
      final request = http.Request('GET', Uri.https('emis.moedu.gov.iq', '/api/account/getloggedinuser'))
        ..headers.addAll({'Authorization': 'Bearer $sent', 'Accept': 'application/json',
          'Cache-Control': 'no-cache', 'Pragma': 'no-cache'});
      final response = await _sessionCall(request);
      if (response.statusCode == 401) await refreshAccessToken(rejectedToken: sent);
    } catch (_) { /* Silent; the next probe or request can recover. */ }
  }

  void startSessionMonitor() {
    if (_closed || _loggedOut || _sessionToken == null || _sessionMonitor != null) return;
    unawaited(checkSession());
    _sessionMonitor = Timer.periodic(sessionCheckInterval, (_) => unawaited(checkSession()));
  }

  void stopSessionMonitor() {
    _sessionMonitor?.cancel();
    _sessionMonitor = null;
  }

  Future<void> _prepareAuthorization(http.BaseRequest request) async {
    _validateAuth(request.headers);
    if (_requestToken(request.headers) == null || _sessionToken == null) return;
    final active = _refreshing;
    if (active != null) await active;
    if (_expiresSoon) await refreshAccessToken();
    _validate(request.url);
    _validateAuth(request.headers);
    for (final key in request.headers.keys.toList()) {
      if (key.toLowerCase() == 'authorization') {
        request.headers[key] = authorizationFor(request.headers[key]!);
      }
    }
  }

  static EmisApiClient shared = EmisApiClient();
  final http.Client _client;
  // Preserve the independent classroom read connection pool of v28.2,
  // but own it here, within the authenticated central session.
  final http.Client _classroomReadClient;
  int classroomReads = 0, classroomRedirects = 0, classroomBlockedRedirects = 0;
  final EmisDataEngine data = EmisDataEngine();
  final Map<String, Future<http.Response>> _inFlight = {};
  bool _closed = false;
  int requests = 0, coalesced = 0, retries = 0, failures = 0;
  int? lastStatus, lastDurationMs;

  static void resetSession({String? token, String? refreshToken, bool loggedOut = false}) {
    shared.close();
    shared = EmisApiClient(token: token, refreshToken: refreshToken, loggedOut: loggedOut);
  }

  void close() {
    _closed = true;
    stopSessionMonitor();
    _priorTokens.clear();
    _refreshToken = null;
    _inFlight.clear();
    data.close();
    _sessionToken = null;
    _client.close();
    if (!identical(_classroomReadClient, _client)) _classroomReadClient.close();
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

  static bool _isClassroomRead(http.BaseRequest request) =>
      request.method.toUpperCase() == 'GET' &&
      request.url.path.toLowerCase().startsWith('/api/classroom/');

  static String _canonicalClassroomPath(Uri uri) =>
      uri.path.toLowerCase().replaceFirst(RegExp(r'/+$'), '');

  /// A redirect can only canonicalize the same classroom read route.
  /// Do not follow a login page, different school/endpoint, non-HTTPS URL,
  /// changed query, or any cross-origin location with session credentials.
  static bool _safeClassroomRedirect(Uri previous, Uri target) =>
      isTrusted(target) && !target.hasFragment &&
      _canonicalClassroomPath(previous) == _canonicalClassroomPath(target) &&
      previous.hasQuery == target.hasQuery && previous.query == target.query;

  Future<http.Response> _classroomRead(http.BaseRequest original, Duration timeout) async {
    classroomReads++;
    final watch = Stopwatch()..start();
    var request = original;
    final visited = <String>{request.url.toString()};
    for (var hop = 0; ; hop++) {
      _validate(request.url);
      // The underlying IO client must never auto-follow a redirect.
      request.followRedirects = false;
      final response = await http.Response.fromStream(
        await _classroomReadClient.send(request),
      );
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        return response;
      }
      final location = response.headers['location'];
      final target = location == null ? null : request.url.resolve(location);
      if (hop >= 3 || target == null ||
          !_safeClassroomRedirect(request.url, target) ||
          !visited.add(target.toString())) {
        classroomBlockedRedirects++;
        return response;
      }
      if (watch.elapsed >= timeout || _closed || _loggedOut) {
        throw TimeoutException('Classroom read deadline exceeded', timeout);
      }
      final next = http.Request('GET', target)..headers.addAll(request.headers);
      await _prepareAuthorization(next);
      _validate(next.url);
      if (watch.elapsed >= timeout) {
        throw TimeoutException('Classroom read deadline exceeded', timeout);
      }
      classroomRedirects++;
      request = next;
    }
  }

  Future<http.Response> _dispatch(http.BaseRequest request, Duration timeout,
      {bool publicAsset = false, bool recoverUnauthorized = true}) async {
    if (!publicAsset) {
      _validate(request.url);
      await _prepareAuthorization(request);
    }
    final sentToken = publicAsset ? null : _requestToken(request.headers);
    if (_closed) throw StateError('EMIS session closed');
    request.followRedirects = false;
    final mutation = !publicAsset && !const {'GET','HEAD','OPTIONS'}.contains(request.method.toUpperCase());
    if (mutation) data.beginMutation();
    final watch = Stopwatch()..start();
    requests++;
    try {
      final operation = !publicAsset && _isClassroomRead(request)
          ? _classroomRead(request, timeout)
          : (() async {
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
      if (recoverUnauthorized && response.statusCode == 401 && sentToken != null) {
        await refreshAccessToken(rejectedToken: sentToken);
        if (_closed) throw StateError('EMIS session closed');
      }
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
      {Duration timeout = const Duration(seconds: 90), int readRetries = 0}) async {
    final http.Response response;
    if (isPublicFont(request)) {
      response = await _dispatch(request, timeout, publicAsset: true);
    } else {
      _validate(request.url);
      if (request.method.toUpperCase() == 'GET' &&
          request is http.Request && request.bodyBytes.isEmpty) {
        response = await get(request.url, request.headers,
          coalesce: true, maxRetries: readRetries, timeout: timeout);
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
        final request = http.Request('GET', uri)..headers.addAll(headers);
        var res = await _dispatch(request, timeout);
        final sent = _requestToken(request.headers);
        // Only an authenticated read may be replayed after a successful
        // renewal, once. Writes/multipart requests are never replayed.
        if (res.statusCode == 401 && sent != null &&
            _sessionToken != null && sent != _sessionToken &&
            _priorTokens.contains(sent)) {
          retries++;
          final retry = http.Request('GET', uri)..headers.addAll(headers);
          res = await _dispatch(retry, timeout, recoverUnauthorized: false);
        }
        // Do not retry remaining authentication errors, malformed input or redirects.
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
    'sessionChecks': sessionChecks,
    'sessionRefreshes': sessionRefreshes,
    'sessionRefreshFailures': sessionRefreshFailures,
    'classroomReads': classroomReads,
    'classroomRedirects': classroomRedirects,
    'classroomBlockedRedirects': classroomBlockedRedirects,
  };
}
