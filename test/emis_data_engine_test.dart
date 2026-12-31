import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import '../lib/emis_api_client.dart';
import '../lib/emis_data_engine.dart';

Uri roster(String school, {String page = '1'}) => Uri.https(
    'emis.moedu.gov.iq', '/api/student/getstudents',
    {'entityId': school, 'page': page, 'rowsPerPage': '500'});
Map<String,String> headers(String token) => {'Authorization': 'Bearer $token'};
http.Response rows(int id) => http.Response(jsonEncode({'data': [{'id': id}]}), 200);

void main() {
  test('academic hints expire individually, are school and session scoped, and invalidated by writes', () {
    var now=DateTime(2026);
    final engine=EmisDataEngine(now:()=>now);
    addTearDown(engine.close);
    engine.storeAcademicStageHints('1',headers('A'),{'1':{'stageId':'20','signature':'a'}},{'1','2'},engine.revision);
    expect(engine.academicStageHints('1',headers('A'))['1']?['stageId'],'20');
    expect(engine.academicStageHints('2',headers('A')),isEmpty);
    expect(engine.academicStageHints('1',headers('B')),isEmpty);
    now=now.add(const Duration(minutes:1));
    engine.storeAcademicStageHints('1',headers('A'),{'2':{'stageId':'21','signature':'b'}},{'1','2'},engine.revision);
    now=now.add(const Duration(minutes:1));
    expect(engine.academicStageHints('1',headers('A')).keys,['2']);
    engine.beginMutation();engine.endMutation();
    expect(engine.academicStageHints('1',headers('A')),isEmpty);
  });
  test('valid roster pages reused within TTL, not across schools or tokens', () async {
    var now = DateTime(2026);
    final engine = EmisDataEngine(now: () => now);
    addTearDown(engine.close);
    var calls = 0;
    Future<http.Response> load() async => rows(++calls);
    await engine.readPage(roster('1'), headers('A'), load);
    expect((await engine.readPage(roster('1'), headers('A'), load)).body, rows(1).body);
    expect(calls, 1);
    await engine.readPage(roster('2'), headers('A'), load);
    await engine.readPage(roster('1'), headers('B'), load);
    await engine.readPage(roster('1', page: '2'), headers('A'), load);
    expect(calls, 4);
    now = now.add(const Duration(minutes: 14, seconds: 59));
    await engine.readPage(roster('1'), headers('A'), load);
    expect(calls, 4);
    now = now.add(const Duration(seconds: 1));
    await engine.readPage(roster('1'), headers('A'), load);
    expect(calls, 5);
  });
  test('teacher and employee roster pages expire at 15 minutes', () async {
    var now = DateTime(2026);
    final engine = EmisDataEngine(now: () => now);
    addTearDown(engine.close);
    var calls = 0;
    Future<http.Response> load() async => rows(++calls);
    final uris = ['true', 'false'].map((teacher) => Uri.https(
      'emis.moedu.gov.iq', '/api/employee/getemployeesbyentities',
      {'entityId': '1', 'page': '1', 'rowsPerPage': '500', 'isTeacher': teacher})).toList();
    for (final uri in uris) {
      await engine.readPage(uri, headers('A'), load);
    }
    expect(calls, 2);
    now = now.add(const Duration(minutes: 14, seconds: 59));
    for (final uri in uris) {
      await engine.readPage(uri, headers('A'), load);
    }
    expect(calls, 2);
    now = now.add(const Duration(seconds: 1));
    for (final uri in uris) {
      await engine.readPage(uri, headers('A'), load);
    }
    expect(calls, 4);
  });
  test('complete student snapshot expires at 15 minutes while display hints expire at 2', () {
    var now = DateTime(2026);
    final engine = EmisDataEngine(now: () => now);
    addTearDown(engine.close);
    engine.storeStudentSnapshot('1', headers('A'), {'1': {'id': 1}}, engine.revision);
    engine.storeDisplayHints('students', '1', headers('A'), {'images': {}}, engine.revision);
    now = now.add(const Duration(minutes: 2));
    expect(engine.displayHints('students', '1', headers('A')), isNull);
    expect(engine.studentSnapshot('1', headers('A')), isNotNull);
    now = now.add(const Duration(minutes: 12, seconds: 59));
    expect(engine.studentSnapshot('1', headers('A')), isNotNull);
    now = now.add(const Duration(seconds: 1));
    expect(engine.studentSnapshot('1', headers('A')), isNull);
  });
  test('fresh, grades, attendance and invalid responses are not cached', () async {
    final engine = EmisDataEngine();
    addTearDown(engine.close);
    var calls = 0;
    Future<http.Response> load() async { calls++; return http.Response('{"error":true}',200); }
    await engine.readPage(roster('1'), headers('A'), load);
    await engine.readPage(roster('1'), headers('A'), load);
    expect(calls, 2);
    for (final path in ['/api/examscore/getstudentswithgrades','/api/selectoption/getClassRooms','/api/DailyAbsence/GetDailyAbsences']) {
      final uri = Uri.https('emis.moedu.gov.iq', path);
      await engine.readPage(uri, headers('A'), load);
      await engine.readPage(uri, headers('A'), load);
    }
    expect(calls, 8);
  });
  test('write invalidates and prevents stale in-flight roster from repopulating', () async {
    final engine = EmisDataEngine();
    addTearDown(engine.close);
    final gate = Completer<http.Response>();
    final pending = engine.readPage(roster('1'), headers('A'), () => gate.future);
    final assertion = expectLater(pending, throwsStateError);
    engine.beginMutation();
    engine.endMutation();
    gate.complete(rows(1));
    await assertion;
    expect(engine.cachedEntries, 0);
    expect((await engine.readPage(roster('1'), headers('A'), () async => rows(2))).body, rows(2).body);
  });
  test('complete snapshot is deep-copied and shared only within scope', () {
    final engine = EmisDataEngine();
    addTearDown(engine.close);
    engine.storeStudentSnapshot('1', headers('A'), {'1': {'id': 1, 'nested': {'x': 1}}}, engine.revision);
    final copy = engine.studentSnapshot('1', headers('A'))!;
    (copy['1']!['nested'] as Map)['x'] = 2;
    expect(engine.studentSnapshot('1', headers('A'))!['1']!['nested']['x'], 1);
    expect(engine.studentSnapshot('1', headers('B')), isNull);
    expect(engine.studentSnapshot('2', headers('A')), isNull);
    engine.invalidate();
    expect(engine.studentSnapshot('1', headers('A')), isNull);
  });
  test('session rejects previous account and invalidates after mutations', () async {
    var reads = 0, writes = 0;
    final client = EmisApiClient(token: 'A', client: MockClient((request) async {
      if (request.method == 'GET') return rows(++reads);
      writes++;
      return http.Response('', 200);
    }));
    addTearDown(client.close);
    await client.get(roster('1'), headers('A'));
    await client.get(roster('1'), headers('A'));
    expect(reads, 1);
    await client.post(Uri.https('emis.moedu.gov.iq','/api/student/updatestudent'), headers('A'), '{}');
    await client.get(roster('1'), headers('A'));
    expect(reads, 2);
    expect(writes, 1);
    client.rebindToken('B');
    await expectLater(client.get(roster('1'), headers('A')), throwsStateError);
    await client.get(roster('1'), headers('B'));
    expect(reads, 3);
  });
  test('explicit refresh never returns the cached roster', () async {
    var reads = 0;
    final client = EmisApiClient(client: MockClient((_) async => rows(++reads)));
    addTearDown(client.close);
    await client.get(roster('1'), headers('A'));
    await client.get(roster('1'), headers('A'), fresh: true);
    expect(reads, 2);
  });
  test('logged out transport rejects previous account without dispatch', () async {
    final client = EmisApiClient(loggedOut: true, client: MockClient((_) async {
      fail('logged out account reached transport');
    }));
    addTearDown(client.close);
    await expectLater(client.get(roster('1'), headers('A')), throwsStateError);
  });
}
