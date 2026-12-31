import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import '../lib/emis_roster_requests.dart';
import '../lib/emis_api_client.dart';
import 'package:http/testing.dart';

http.Response response(Object value, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(value)), code);

void main() {
  test('complete school roster respects reported total and server page clamp', () async {
    final pages = <String>[];
    final engine = EmisApiClient(token: 'test', client: MockClient((request) async {
      final q = request.url.queryParameters;
      pages.add(q['page']!);
      expect(q['entityId'], '12');
      expect(q['isTeacher'], 'true');
      expect(request.headers['cache-control'], 'no-cache');
      return response({'data': [{'id': int.parse(q['page']!)}], 'meta': {'totalCount': 3}});
    }));
    addTearDown(engine.close);
    final rows = await EmisRosterRequests.readAll(schoolId: '12',
      headers: {'Authorization': 'Bearer test'}, isTeacher: true, engine: engine);
    expect(rows.map((r) => r['id']), [1, 2, 3]);
    expect(pages, ['1', '2', '3']);
  });
  test('no total requires terminal empty page; duplicates and incomplete totals fail', () async {
    for (final mode in ['complete', 'duplicate', 'incomplete']) {
      final engine = EmisApiClient(token: 'test', client: MockClient((request) async {
        final page = request.url.queryParameters['page'];
        if (mode == 'complete') return response(page == '1' ? [{'id':1}] : []);
        if (mode == 'duplicate') return response([{'id':1}]);
        return response({'data': page == '1' ? [{'id':1}] : [], 'meta': {'totalCount':2}});
      }));
      addTearDown(engine.close);
      final load = EmisRosterRequests.readAll(schoolId:'12',
        headers:{'Authorization':'Bearer test'}, engine: engine);
      if (mode == 'complete') {
        expect((await load).single['id'], 1);
      } else {
        await expectLater(load, throwsFormatException);
      }
    }
  });
  test('mutation during a complete roster load invalidates the result', () async {
    late final EmisApiClient engine;
    engine = EmisApiClient(token:'test', client:MockClient((request) async {
      engine.data.invalidate();
      return response({'data':[{'id':1}], 'meta':{'totalCount':1}});
    }));
    addTearDown(engine.close);
    await expectLater(EmisRosterRequests.readAll(schoolId:'12',
      headers:{'Authorization':'Bearer test'}, engine:engine), throwsStateError);
  });
  test('direct and wrapped roster responses are accepted', () {
    final rows = [{'id': 1, 'name': 'طالب'}];
    expect(EmisRosterRequests.decodeRoster(response(rows)).single['id'], 1);
    expect(EmisRosterRequests.decodeRoster(response({'data': rows})).single['name'], 'طالب');
  });
  test('server total can be top-level or nested in meta', () {
    expect(EmisRosterRequests.reportedTotal(response({'data':[], 'meta':{'totalCount':534}})),534);
    expect(EmisRosterRequests.reportedTotal(response({'data':[], 'meta':{}, 'totalCount':534})),534);
    expect(EmisRosterRequests.reportedTotal(response([])),isNull);
    expect(()=>EmisRosterRequests.reportedTotal(response({'totalCount':'invalid'})),throwsFormatException);
  });
  test('empty roster is distinguished from failure', () {
    expect(EmisRosterRequests.decodeRoster(response({'data': []})), isEmpty);
    expect(() => EmisRosterRequests.decodeRoster(response({'error': 'unavailable'})), throwsFormatException);
    expect(() => EmisRosterRequests.decodeRoster(response([], 503)), throwsException);
  });
}
