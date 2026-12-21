import 'dart:async';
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

  test('closed session cannot send further requests', () async {
    final client = EmisApiClient(client: MockClient((_) async {
      fail('closed session sent a request');
    }));
    client.close();
    await expectLater(client.get(uri, {}), throwsStateError);
  });
}
