import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../lib/infrastructure_api.dart';

http.Response reply(Object data) => http.Response.bytes(
  utf8.encode(jsonEncode(data)), 200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

// Synthetic fixtures: no captured school IDs, tokens or personal data.
InfraRow asset({int school = 42, int quantity = 2}) => {
  'id': 7, 'schoolId': school, 'name': 'أصل تجريبي',
  'quantity': quantity, 'isDisabled': false, 'ownershipType': 2,
  'currentStatus': 1, 'lastUpdateAt': '2026-01-01T00:00:00',
};

void main() {
  test('building pagination reads every page using the current school', () async {
    var calls = 0;
    final api = InfrastructureApi('fixture-token', '42', client: MockClient((r) async {
      calls++;
      expect(r.method, 'GET');
      expect(r.url.scheme, 'https');
      expect(r.url.host, 'emis.moedu.gov.iq');
      expect(r.url.path, '/api/realestate/getallrealestates');
      expect(r.url.queryParameters['schoolId'], '42');
      expect(r.url.queryParameters['page'], '$calls');
      return reply({'data': [{'id': calls}], 'meta': {'totalCount': 2}});
    }));
    addTearDown(api.close);
    expect((await api.list(InfraKind.buildings)).map((r) => r['id']), [1, 2]);
    expect(calls, 2);
  });

  test('duplicate pages fail rather than reporting an incomplete list', () async {
    final api = InfrastructureApi('fixture-token', '42', client: MockClient((_) async =>
      reply({'data': [{'id': 1}], 'meta': {'totalCount': 2}})));
    addTearDown(api.close);
    await expectLater(api.list(InfraKind.buildings), throwsStateError);
  });

  test('management requires matching school, active record and building permission', () {
    final api = InfrastructureApi('fixture-token', '42', client: MockClient((_) async {
      fail('Scope check must not send a request');
    }));
    addTearDown(api.close);
    expect(api.canManage(InfraKind.assets, asset()), isTrue);
    expect(api.canManage(InfraKind.assets, asset(school: 99)), isFalse);
    expect(api.canManage(InfraKind.assets, {...asset(), 'isDisabled': true}), isFalse);
    expect(api.canManage(InfraKind.assets, {'id': 7}), isFalse);
    final building = {'id': 9, 'assignedSchoolId': 42, 'isDisabled': false, 'canManage': true};
    expect(api.canManage(InfraKind.buildings, building), isTrue);
    expect(api.canManage(InfraKind.buildings, {...building, 'isSharedFromHost': true}), isFalse);
    expect(api.canManage(InfraKind.buildings, {...building, 'canManage': false}), isFalse);
    expect(api.canManage(InfraKind.hostings, building), isFalse);
  });

  test('foreign school detail cannot authorize deletion', () async {
    var calls = 0;
    final api = InfrastructureApi('fixture-token', '42', client: MockClient((r) async {
      calls++;
      expect(r.method, 'GET');
      return reply(asset(school: 99));
    }));
    addTearDown(api.close);
    await expectLater(api.remove(InfraKind.assets, asset()), throwsStateError);
    expect(calls, 1);
  });

  test('changed record blocks an update before POST', () async {
    var calls = 0;
    final api = InfrastructureApi('fixture-token', '42', client: MockClient((r) async {
      calls++;
      expect(r.method, 'GET');
      return reply(asset(quantity: 3));
    }));
    addTearDown(api.close);
    await expectLater(api.addAsset({...asset(), 'quantity': 4}, original: asset()), throwsStateError);
    expect(calls, 1);
  });

  test('asset edit sends ID and updated quantity without initial status', () async {
    var posts = 0;
    final api = InfrastructureApi('fixture-token', '42', client: MockClient((r) async {
      if (r.method == 'GET') {
        expect(r.url.path, '/api/asset/getasset/7');
        return reply(asset());
      }
      posts++;
      expect(r.method, 'POST');
      expect(r.url.path, '/api/asset/updateasset');
      final body = jsonDecode(r.body) as Map;
      expect(body['id'], 7);
      expect(body['schoolId'], 42);
      expect(body['quantity'], 4);
      expect(body.containsKey('currentStatus'), isFalse);
      return http.Response('', 200);
    }));
    addTearDown(api.close);
    await api.addAsset({...asset(), 'quantity': 4}, original: asset());
    expect(posts, 1);
  });

  test('delete sends exactly one empty POST and verifies fresh school list', () async {
    final calls = <String>[];
    final api = InfrastructureApi('fixture-token', '42', client: MockClient((r) async {
      calls.add('${r.method} ${r.url.path}');
      if (r.url.path == '/api/asset/getasset/7') return reply(asset());
      if (r.url.path == '/api/asset/removeasset') {
        expect(r.method, 'POST');
        expect(r.url.queryParameters, {'id': '7'});
        expect(r.body, isEmpty);
        return http.Response('', 200);
      }
      expect(r.url.queryParameters['schoolId'], '42');
      return reply([]);
    }));
    addTearDown(api.close);
    await api.remove(InfraKind.assets, asset());
    expect(calls, ['GET /api/asset/getasset/7', 'POST /api/asset/removeasset',
      'GET /api/asset/getallassets']);
  });

  test('delete cannot report success when server list retains the record', () async {
    var posts = 0;
    final api = InfrastructureApi('fixture-token', '42', client: MockClient((r) async {
      if (r.method == 'POST') { posts++; return http.Response('', 200); }
      if (r.url.path == '/api/asset/getasset/7') return reply(asset());
      return reply([asset()]);
    }));
    addTearDown(api.close);
    await expectLater(api.remove(InfraKind.assets, asset()), throwsStateError);
    expect(posts, 1);
  });
}
