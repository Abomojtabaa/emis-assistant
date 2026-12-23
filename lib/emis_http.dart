/// Compatibility facade: legacy request shapes remain unchanged, but every
/// production EMIS HTTP request passes through the session's shared engine.
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as raw;
import 'emis_api_client.dart';

export 'package:http/http.dart' hide get, post, put, patch, delete, head, read,
    readBytes, Request, MultipartRequest, StreamedRequest, runWithClient;

class _SessionClient extends raw.BaseClient {
  _SessionClient(this._engine, this._timeout, this._readRetries);
  final EmisApiClient _engine;
  final Duration _timeout;
  final int _readRetries;
  bool _closed = false;
  @override
  Future<raw.StreamedResponse> send(raw.BaseRequest request) {
    if (_closed) throw StateError('HTTP facade closed');
    return _engine.sendRequest(request, timeout: _timeout, readRetries: _readRetries);
  }
  @override
  void close() { _closed = true; }
}

/// A client facade is bound to the session at creation. Closing it never
/// closes the pooled transport shared by other pages.
raw.Client sessionClient({
  Duration timeout = const Duration(seconds: 90),
  int readRetries = 0,
}) => _SessionClient(EmisApiClient.shared, timeout, readRetries);

Future<raw.Response> _withClient(Future<raw.Response> Function(raw.Client) action) async {
  final client = sessionClient();
  try { return await action(client); } finally { client.close(); }
}
Future<raw.Response> get(Uri url, {Map<String,String>? headers}) =>
    _withClient((c) => c.get(url, headers: headers));
Future<raw.Response> head(Uri url, {Map<String,String>? headers}) =>
    _withClient((c) => c.head(url, headers: headers));
Future<raw.Response> post(Uri url, {Map<String,String>? headers, Object? body, Encoding? encoding}) =>
    _withClient((c) => c.post(url, headers: headers, body: body, encoding: encoding));
Future<raw.Response> put(Uri url, {Map<String,String>? headers, Object? body, Encoding? encoding}) =>
    _withClient((c) => c.put(url, headers: headers, body: body, encoding: encoding));
Future<raw.Response> patch(Uri url, {Map<String,String>? headers, Object? body, Encoding? encoding}) =>
    _withClient((c) => c.patch(url, headers: headers, body: body, encoding: encoding));
Future<raw.Response> delete(Uri url, {Map<String,String>? headers, Object? body, Encoding? encoding}) =>
    _withClient((c) => c.delete(url, headers: headers, body: body, encoding: encoding));
Future<String> read(Uri url, {Map<String,String>? headers}) async {
  final response = await get(url, headers: headers);
  if (response.statusCode >= 400) throw raw.ClientException('HTTP ${response.statusCode}', url);
  return response.body;
}
Future<Uint8List> readBytes(Uri url, {Map<String,String>? headers}) async {
  final response = await get(url, headers: headers);
  if (response.statusCode >= 400) throw raw.ClientException('HTTP ${response.statusCode}', url);
  return response.bodyBytes;
}

class MultipartRequest extends raw.MultipartRequest {
  MultipartRequest(super.method, super.url);
  final EmisApiClient _engine = EmisApiClient.shared;
  @override
  Future<raw.StreamedResponse> send() => _engine.sendRequest(this);
}

class Request extends raw.Request {
  Request(super.method, super.url);
  final EmisApiClient _engine = EmisApiClient.shared;
  @override
  Future<raw.StreamedResponse> send() => _engine.sendRequest(this);
}
