import 'emis_performance_engine.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

class _Snapshot {
  _Snapshot(this.value, this.expires, this.size);
  final Object value;
  final DateTime expires;
  final int size;
}

/// A session-owned, memory-only data store. Only validated roster pages and
/// explicitly completed roster snapshots may be retained. Details, writes,
/// attendance, grades, images and live catalogs always come from EMIS.
class EmisDataEngine {
  EmisDataEngine({DateTime Function()? now}) : _now = now ?? DateTime.now;
  final DateTime Function() _now;
  final Map<String, _Snapshot> _cache = {};
  final Map<String, Future<http.Response>> _inFlight = {};
  final _changes = StreamController<int>.broadcast();
  // Roster pages and complete scan snapshots share this policy.
  static const lifetime = Duration(minutes: 15);
  // Keep transient display hints (phone, gender and image links) short-lived.
  static const displayHintLifetime = Duration(minutes: 2);
  static const academicHintLifetime = Duration(minutes: 2);
  static const maxBytes = 12 * 1024 * 1024;
  static const maxEntries = 48;
  int _revision = 0, _writes = 0, _bytes = 0;
  bool _closed = false;
  int hits = 0, misses = 0, merged = 0;
  int get revision => _revision;
  int get pendingWrites => _writes;
  int get cachedEntries => _cache.length;
  Stream<int> get changes => _changes.stream;

  void invalidate() {
    if (_closed) return;
    _revision++;
    _cache.clear();
    _inFlight.clear();
    _bytes = 0;
    _changes.add(_revision);
  }

  void beginMutation() {
    if (_closed) throw StateError('EMIS session closed');
    _writes++;
    invalidate();
  }

  void endMutation() {
    if (_closed) return;
    if (_writes > 0) _writes--;
    invalidate();
  }

  void close() {
    if (_closed) return;
    invalidate();
    _closed = true;
    unawaited(_changes.close());
  }

  static String? scopeKey(Map<String, String> headers) {
    final normalized = <String, String>{
      for (final e in headers.entries) e.key.toLowerCase(): e.value.trim()
    };
    final auth = normalized['authorization'];
    if (auth == null || auth.isEmpty) return null;
    final keys = normalized.keys.toList()..sort();
    return jsonEncode([for (final k in keys) [k, normalized[k]]]);
  }

  static bool isRoster(Uri uri) {
    if (uri.scheme != 'https' || uri.host != 'emis.moedu.gov.iq' ||
        uri.port != 443 || uri.userInfo.isNotEmpty) return false;
    final path = uri.path.toLowerCase();
    if (path != '/api/student/getstudents' &&
        path != '/api/employee/getemployeesbyentities') return false;
    final q = uri.queryParametersAll;
    if (q.values.any((v) => v.length != 1)) return false;
    if ((q['entityId']?.single ?? '').isEmpty) return false;
    const allowed = {'page','rowsPerPage','sortBy','sortOrder','entityId','isTeacher'};
    if (q.keys.any((k) => !allowed.contains(k))) return false;
    if (path.contains('/employee/') &&
        !const {'true','false'}.contains(q['isTeacher']?.single)) return false;
    return true;
  }

  static bool wantsFresh(Map<String, String> headers) => headers.entries.any((e) =>
    const {'cache-control','pragma'}.contains(e.key.toLowerCase()) &&
      RegExp(r'no-cache|no-store|max-age\s*=\s*0', caseSensitive: false).hasMatch(e.value));

  static String? _pageKey(Uri uri, Map<String, String> headers) {
    if (!isRoster(uri)) return null;
    final scope = scopeKey(headers);
    if (scope == null) return null;
    final q = uri.queryParametersAll;
    final keys = q.keys.toList()..sort();
    return jsonEncode(['page', scope, uri.path, [for (final k in keys) [k, q[k]]]]);
  }

  static http.Response _copy(http.Response r) => http.Response.bytes(
    Uint8List.fromList(r.bodyBytes), r.statusCode, headers: Map.of(r.headers),
    reasonPhrase: r.reasonPhrase, isRedirect: r.isRedirect,
    persistentConnection: r.persistentConnection);

  static Future<bool> _validRoster(http.Response response) async {
    if (response.statusCode != 200 || (response.headers['cache-control'] ?? '').toLowerCase().contains('no-store')) return false;
    try {
      dynamic raw = await EmisPerformanceEngine.decodeJson(response.bodyBytes);
      for (var i=0; i<4 && raw is Map; i++) {
        if (raw['success'] == false || raw['isSuccess'] == false) return false;
        raw = raw['data'] ?? raw['result'] ?? raw['items'];
      }
      return raw is List && raw.every((r) => r is Map &&
        (r['id']?.toString().trim() ?? '').isNotEmpty);
    } catch (_) { return false; }
  }

  _Snapshot? _lookup(String key) {
    final entry = _cache[key];
    if (entry == null) return null;
    if (!_now().isBefore(entry.expires)) {
      _cache.remove(key);
      _bytes -= entry.size;
      return null;
    }
    return entry;
  }

  void _store(String key, Object value, int size, int generation,
      {Duration ttl = lifetime}) {
    if (_closed || _writes != 0 || generation != _revision || size > maxBytes) return;
    final old = _cache.remove(key);
    if (old != null) _bytes -= old.size;
    while (_cache.isNotEmpty && (_cache.length >= maxEntries || _bytes + size > maxBytes)) {
      final removed = _cache.remove(_cache.keys.first)!;
      _bytes -= removed.size;
    }
    _cache[key] = _Snapshot(value, _now().add(ttl), size);
    _bytes += size;
  }

  Future<http.Response> readPage(Uri uri, Map<String,String> headers,
      Future<http.Response> Function() load, {bool fresh = false}) async {
    if (_closed) throw StateError('EMIS session closed');
    final key = _pageKey(uri, headers);
    if (key == null || fresh || wantsFresh(headers) || _writes != 0) return load();
    final cached = _lookup(key);
    if (cached != null) {
      hits++;
      return _copy(cached.value as http.Response);
    }
    final active = _inFlight[key];
    if (active != null) {
      merged++;
      final generation = _revision;
      final response = await active;
      if (_closed || generation != _revision) throw StateError('EMIS roster changed during read');
      return _copy(response);
    }
    misses++;
    final generation = _revision;
    final future = load();
    _inFlight[key] = future;
    try {
      final response = await future;
      if (_closed || generation != _revision) throw StateError('EMIS roster changed during read');
      final valid = await _validRoster(response);
      if (_closed || generation != _revision) throw StateError('EMIS roster changed during read');
      if (valid) {
        _store(key, _copy(response), response.bodyBytes.length, generation);
      }
      return _copy(response);
    } finally {
      if (identical(_inFlight[key], future)) _inFlight.remove(key);
    }
  }

  String? _hintKey(String name, String school, Map<String,String> headers) {
    final scope = scopeKey(headers);
    return scope == null ? null : jsonEncode(['display-hints', scope, school, name]);
  }

  Map<String,dynamic>? displayHints(String name, String school, Map<String,String> headers) {
    if (_closed || _writes != 0) return null;
    final key = _hintKey(name, school, headers);
    if (key == null) return null;
    final cached = _lookup(key);
    return cached == null ? null : Map<String,dynamic>.from(jsonDecode(cached.value as String) as Map);
  }

  void storeDisplayHints(String name, String school, Map<String,String> headers,
      Map<String,dynamic> hints, int generation) {
    final key = _hintKey(name, school, headers);
    if (key == null) return;
    final encoded = jsonEncode(hints);
    _store(key, encoded, utf8.encode(encoded).length, generation,
      ttl: displayHintLifetime);
  }

  String? _academicKey(String school, Map<String,String> headers) {
    final scope=scopeKey(headers);
    return scope==null?null:jsonEncode(['academic-stage-hints',scope,school]);
  }

  Map<String,Map<String,dynamic>> academicStageHints(String school, Map<String,String> headers) {
    if(_closed||_writes!=0)return {};
    final key=_academicKey(school,headers);
    if(key==null)return {};
    final entry=_lookup(key);
    if(entry==null)return {};
    final raw=jsonDecode(entry.value as String) as Map;
    final now=_now().millisecondsSinceEpoch;
    return {for(final item in raw.entries)
      if(item.value is Map && item.value['expires'] is int && (item.value['expires'] as int)>now)
        item.key.toString():Map<String,dynamic>.from(item.value as Map)};
  }

  /// Store only IDs, summary-placement signature and expiration; no detail or name.
  /// Merging does not extend the lifetime of a previously read placement.
  void storeAcademicStageHints(String school, Map<String,String> headers,
      Map<String,Map<String,String>> verified, Set<String> rosterIds, int generation) {
    if(_closed||_writes!=0||generation!=_revision)return;
    final key=_academicKey(school,headers);
    if(key==null)return;
    final existing=academicStageHints(school,headers)..removeWhere((id,_)=>!rosterIds.contains(id));
    final expires=_now().add(academicHintLifetime).millisecondsSinceEpoch;
    for(final item in verified.entries){
      if(!rosterIds.contains(item.key))continue;
      final stage=item.value['stageId'];
      final signature=item.value['signature'];
      if((int.tryParse(stage??'')??0)<=0||signature==null)continue;
      existing[item.key]={'stageId':stage,'signature':signature,'expires':expires};
    }
    final encoded=jsonEncode(existing);
    _store(key,encoded,utf8.encode(encoded).length,generation,ttl:academicHintLifetime);
  }

  String? _snapshotKey(String school, Map<String,String> headers) {
    final scope = scopeKey(headers);
    return scope == null ? null : jsonEncode(['complete-students',scope,school]);
  }

  Map<String,Map<String,dynamic>>? studentSnapshot(String school, Map<String,String> headers) {
    if (_closed || _writes != 0) return null;
    final key = _snapshotKey(school, headers);
    if (key == null) return null;
    final entry = _lookup(key);
    if (entry == null) return null;
    hits++;
    final raw = jsonDecode(entry.value as String) as Map;
    return raw.map((k,v) => MapEntry(k.toString(), Map<String,dynamic>.from(v as Map)));
  }

  void storeStudentSnapshot(String school, Map<String,String> headers,
      Map<String,Map<String,dynamic>> rows, int generation) {
    final key = _snapshotKey(school, headers);
    if (key == null) return;
    final encoded = jsonEncode(rows);
    _store(key, encoded, utf8.encode(encoded).length, generation);
  }
}
