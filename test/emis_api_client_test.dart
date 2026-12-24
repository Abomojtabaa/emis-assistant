import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import '../lib/emis_api_client.dart';

void main() {
  final uri = Uri.https('emis.moedu.gov.iq', '/api/test');
  test('rejects HTTP and unrelated domains before sending', () async {
    final client = EmisApiClient(client: MockClient((_) async {
      fail('Request must not be sent');
    }));
    addTearDown(client.close);
    await expectLater(client.get(Uri.parse('http://emis.moedu.gov.iq/'), {}), throwsArgumentError);
    await expectLater(client.get(Uri.https('example.com', '/'), {}), throwsArgumentError);
  });

  test('classroom reads use isolated central transport; writes remain on shared pool', () async {
    final route = Uri.https('emis.moedu.gov.iq', '/api/classroom/getteachersbyschool/12');
    var ordinary = 0, classroom = 0;
    final client = EmisApiClient(token: 'A',
      client: MockClient((request) async {
        ordinary++;
        expect(request.followRedirects, isFalse);
        return http.Response('{}', 200);
      }),
      classroomReadClient: MockClient((request) async {
        classroom++;
        expect(request.url, route);
        expect(request.method, 'GET');
        expect(request.headers['authorization'], 'Bearer A');
        expect(request.followRedirects, isFalse);
        return http.Response('[]', 200);
      }));
    addTearDown(client.close);
    expect((await client.get(route, {'Authorization': 'Bearer A'})).body, '[]');
    await client.get(uri, {'Authorization': 'Bearer A'});
    await client.post(route, {'Authorization': 'Bearer A'}, '{}');
    expect(classroom, 1);
    expect(ordinary, 2);
  });

  test('classroom read follows same HTTPS route canonicalization only', () async {
    final route = Uri.https('emis.moedu.gov.iq', '/api/classroom/getteachersbyschool/12');
    var calls = 0;
    final client = EmisApiClient(token: 'A', client: MockClient((request) async {
      calls++;
      expect(request.followRedirects, isFalse);
      expect(request.headers['authorization'], 'Bearer A');
      if (calls == 1) {
        return http.Response('', 307, headers: {'location': '${route.path}/'});
      }
      expect(request.url.path, '${route.path}/');
      return http.Response('[]', 200);
    }));
    addTearDown(client.close);
    expect((await client.get(route, {'Authorization': 'Bearer A'})).statusCode, 200);
    expect(calls, 2);
    expect(client.classroomRedirects, 1);
  });

  test('classroom rejects unsafe or different-route redirects and never replays POST', () async {
    final route = Uri.https('emis.moedu.gov.iq', '/api/classroom/getteachersbyschool/12');
    for (final target in [
      'https://example.com${route.path}',
      'http://emis.moedu.gov.iq${route.path}',
      '/account/login',
      '/api/classroom/getteachersbyschool/13',
      '${route.path}?schoolId=13',
      route.toString(),
    ]) {
      var calls = 0;
      final client = EmisApiClient(token: 'A', client: MockClient((request) async {
        calls++;
        expect(request.followRedirects, isFalse);
        return http.Response('', 302, headers: {'location': target});
      }));
      addTearDown(client.close);
      expect((await client.get(route, {'Authorization': 'Bearer A'})).statusCode, 302);
      expect(client.classroomBlockedRedirects, 1);
      expect(calls, 1);
      expect((await client.post(route, {'Authorization': 'Bearer A'}, '{}')).statusCode, 302);
      expect(calls, 2);
    }
  });

  test('classroom reads retain central token renewal and logout protection', () async {
    final route = Uri.https('emis.moedu.gov.iq', '/api/classroom/getteachersbyschool/12');
    var refreshes = 0, reads = 0;
    final client = EmisApiClient(token: 'A', refreshToken: 'R',
      client: MockClient((request) async {
        refreshes++;
        expect(request.url.path, '/api/account/refresh');
        return http.Response('{"accessToken":"B"}', 200);
      }),
      classroomReadClient: MockClient((request) async {
        reads++;
        return http.Response('[]', request.headers['authorization'] == 'Bearer B' ? 200 : 401);
      }));
    expect((await client.get(route, {'Authorization': 'Bearer A'})).statusCode, 200);
    expect(refreshes, 1);
    expect(reads, 2);
    client.close();
    await expectLater(client.get(route, {'Authorization': 'Bearer A'}), throwsStateError);
  });

  test('coalesces identical overlapping reads but isolates credentials', () async {
    final gate = Completer<void>();
    var count = 0;
    final client = EmisApiClient(client: MockClient((request) async {
      count++;
      expect(request.followRedirects, false);
      await gate.future;
      return http.Response(request.headers['authorization'] ?? '', 200);
    }));
    addTearDown(client.close);
    final first = client.get(uri, {'Authorization': 'Bearer A'}, coalesce: true);
    final second = client.get(uri, {'Authorization': 'Bearer A'}, coalesce: true);
    final other = client.get(uri, {'Authorization': 'Bearer B'}, coalesce: true);
    gate.complete();
    expect((await first).body, 'Bearer A');
    expect((await second).body, 'Bearer A');
    expect((await other).body, 'Bearer B');
    expect(count, 2);
    expect(client.coalesced, 1);
  });

  test('does not retry mutation or authentication failure', () async {
    var count = 0;
    final client = EmisApiClient(client: MockClient((request) async {
      count++;
      return http.Response('', request.method == 'POST' ? 503 : 401);
    }));
    addTearDown(client.close);
    expect((await client.post(uri, {}, '{}')).statusCode, 503);
    expect((await client.get(uri, {})).statusCode, 401);
    expect(count, 2);
  });

  test('retries temporary GET failure', () async {
    var count = 0;
    final client = EmisApiClient(client: MockClient((_) async =>
      http.Response('', ++count == 1 ? 503 : 200)));
    addTearDown(client.close);
    expect((await client.get(uri, {})).statusCode, 200);
    expect(count, 2);
    expect(client.retries, 1);
  });

  test('opt-in facade reads retry temporary errors but writes never replay', () async {
    var reads = 0, writes = 0;
    final client = EmisApiClient(client: MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response('', ++reads == 1 ? 503 : 200);
      }
      writes++;
      return http.Response('', 503);
    }));
    addTearDown(client.close);
    final read = await client.sendRequest(http.Request('GET', uri), readRetries: 1);
    expect(read.statusCode, 200);
    expect(reads, 2);
    final write = await client.sendRequest(http.Request('POST', uri), readRetries: 1);
    expect(write.statusCode, 503);
    expect(writes, 1);
  });

  test('opt-in read retry does not retry permission denial', () async {
    var calls = 0;
    final client = EmisApiClient(client: MockClient((_) async {
      calls++;
      return http.Response('', 403);
    }));
    addTearDown(client.close);
    final response = await client.sendRequest(http.Request('GET', uri), readRetries: 1);
    expect(response.statusCode, 403);
    expect(calls, 1);
  });

  test('closed session cannot send further requests', () async {
    final client = EmisApiClient(client: MockClient((_) async {
      fail('closed session sent a request');
    }));
    client.close();
    await expectLater(client.get(uri, {}), throwsStateError);
  });

  test('hidden probe refreshes expired session and old pages use current token', () async {
    var probes = 0, refreshes = 0, writes = 0;
    final client = EmisApiClient(token: 'A', refreshToken: 'R1',
      client: MockClient((request) async {
        if (request.url.path.endsWith('/refresh')) {
          refreshes++;
          expect(jsonDecode(request.body), {'accessToken': 'A', 'refreshToken': 'R1'});
          expect(request.followRedirects, false);
          return http.Response('{"accessToken":"B","refreshToken":"R2"}', 200);
        }
        if (request.url.path.endsWith('/getloggedinuser')) {
          probes++;
          expect(request.headers['authorization'], 'Bearer A');
          return http.Response('', 401);
        }
        writes++;
        expect(request.headers['authorization'], 'Bearer B');
        expect(request.body, '{}');
        return http.Response('', 200);
      }));
    addTearDown(client.close);
    await Future.wait([client.checkSession(), client.checkSession()]);
    expect(probes, 1);
    expect(refreshes, 1);
    expect(client.sessionRefreshes, 1);
    expect((await client.post(uri, {'Authorization': 'Bearer A'}, '{}')).statusCode, 200);
    expect(writes, 1);
    await expectLater(client.get(uri, {'Authorization': 'Bearer OTHER'}), throwsStateError);
  });

  test('parallel 401 reads share renewal and retry once with new credential', () async {
    var refreshes = 0, reads = 0;
    final gate = Completer<void>();
    final client = EmisApiClient(token: 'A', refreshToken: 'R',
      client: MockClient((request) async {
        if (request.url.path.endsWith('/refresh')) {
          refreshes++;
          await gate.future;
          return http.Response('{"data":{"accessToken":"B","refreshToken":"R2"}}', 200);
        }
        reads++;
        return http.Response('', request.headers['authorization'] == 'Bearer B' ? 200 : 401);
      }));
    addTearDown(client.close);
    final first = client.get(uri, {'Authorization': 'Bearer A'});
    final second = client.get(uri, {'Authorization': 'Bearer A'});
    await Future<void>.delayed(Duration.zero);
    gate.complete();
    expect((await first).statusCode, 200);
    expect((await second).statusCode, 200);
    expect(refreshes, 1);
    expect(reads, inInclusiveRange(2, 4));
  });

  test('401 on a mutation renews session but never repeats the mutation', () async {
    var writes = 0, refreshes = 0;
    final client = EmisApiClient(token: 'A', refreshToken: 'R',
      client: MockClient((request) async {
        if (request.url.path.endsWith('/refresh')) {
          refreshes++;
          return http.Response('{"accessToken":"B"}', 200);
        }
        writes++;
        return http.Response('', 401);
      }));
    addTearDown(client.close);
    expect((await client.post(uri, {'Authorization': 'Bearer A'}, '{}')).statusCode, 401);
    expect(writes, 1);
    expect(refreshes, 1);
    expect(client.authorizationFor('A'), 'Bearer B');
  });

  test('preflight renews a JWT near expiry before a write', () async {
    final claims = base64Url.encode(utf8.encode(jsonEncode({'exp':
      DateTime.now().add(const Duration(seconds: 20)).millisecondsSinceEpoch ~/ 1000})));
    final jwt = 'header.$claims.signature';
    var refreshes = 0, writes = 0;
    final client = EmisApiClient(token: jwt, refreshToken: 'R',
      client: MockClient((request) async {
        if (request.url.path.endsWith('/refresh')) {
          refreshes++;
          return http.Response('{"accessToken":"B"}', 200);
        }
        writes++;
        expect(request.headers['authorization'], 'Bearer B');
        return http.Response('', 200);
      }));
    addTearDown(client.close);
    expect((await client.post(uri, {'Authorization': 'Bearer $jwt'}, '{}')).statusCode, 200);
    expect(refreshes, 1);
    expect(writes, 1);
  });

  test('failed refresh and logout do not leak credentials or replay writes', () async {
    var requests = 0;
    final client = EmisApiClient(token: 'A', refreshToken: 'R',
      client: MockClient((request) async {
        requests++;
        return http.Response('', 401);
      }));
    await client.checkSession();
    expect(client.sessionRefreshFailures, 1);
    expect(client.authorizationFor('A'), 'Bearer A');
    client.close();
    await client.checkSession();
    expect(requests, 2);
    expect(() => client.authorizationFor('A'), throwsStateError);
  });

  test('login verification accepts account profiles, not HTML or generic JSON', () async {
    for(final item in <String,EmisLoginStatus>{
      '{"data":{"userName":"fixture","roles":["Teacher"]}}':EmisLoginStatus.valid,
      '<html>Login</html>':EmisLoginStatus.unavailable,
      '{"message":"error"}':EmisLoginStatus.unavailable,
      '{}':EmisLoginStatus.unavailable,
    }.entries){
      final client=EmisApiClient(token:'A',client:MockClient((request)async{
        expect(request.url.path,'/api/account/getloggedinuser');
        expect(request.headers['authorization'],'Bearer A');
        return http.Response(item.key,200);
      }));
      try{
        final result=await client.verifyLogin();
        expect(result.status,item.value);
        if(item.value==EmisLoginStatus.valid)expect(result.profile?['userName'],'fixture');
      }finally{client.close();}
    }
  });

  test('login verification renews once and verifies the rotated credential', () async {
    var reads=0,refreshes=0;
    final client=EmisApiClient(token:'A',refreshToken:'R',client:MockClient((r)async{
      if(r.url.path.endsWith('/refresh')){
        refreshes++;return http.Response('{"accessToken":"B","refreshToken":"R2"}',200);
      }
      reads++;
      return r.headers['authorization']=='Bearer B'
        ? http.Response('{"id":1,"isTeacher":true}',200)
        : http.Response('',401);
    }));
    addTearDown(client.close);
    expect((await client.verifyLogin()).status,EmisLoginStatus.valid);
    expect(client.authorizationFor('A'),'Bearer B');
    expect(reads,2);expect(refreshes,1);
  });

  test('login verification distinguishes unauthorized, forbidden and outage', () async {
    for(final item in <int,EmisLoginStatus>{
      401:EmisLoginStatus.rejected,403:EmisLoginStatus.forbidden,
      503:EmisLoginStatus.unavailable,
    }.entries){
      final client=EmisApiClient(token:'A',client:MockClient((_)async=>http.Response('',item.key)));
      try{expect((await client.verifyLogin()).status,item.value);}
      finally{client.close();}
    }
  });

  test('temporary refresh failure preserves candidate for retry', () async {
    final client=EmisApiClient(token:'A',refreshToken:'R',client:MockClient((r)async{
      if(r.url.path.endsWith('/refresh'))return http.Response('',503);
      return http.Response('',401);
    }));
    addTearDown(client.close);
    expect((await client.verifyLogin()).status,EmisLoginStatus.unavailable);
    expect(client.authorizationFor('A'),'Bearer A');
  });

  test('rejected refresh stops without replaying the failed credential', () async {
    var reads=0,refreshes=0;
    final client=EmisApiClient(token:'A',refreshToken:'R',client:MockClient((r)async{
      if(r.url.path.endsWith('/refresh')){refreshes++;return http.Response('',401);}
      reads++;return http.Response('',401);
    }));
    addTearDown(client.close);
    expect((await client.verifyLogin()).status,EmisLoginStatus.rejected);
    expect(reads,1);expect(refreshes,1);
  });
}
