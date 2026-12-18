import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import '../lib/emis_roster_requests.dart';

http.Response response(Object value, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(value)), code);

void main() {
  test('direct and wrapped roster responses are accepted', () {
    final rows = [{'id': 1, 'name': 'طالب'}];
    expect(EmisRosterRequests.decodeRoster(response(rows)).single['id'], 1);
    expect(EmisRosterRequests.decodeRoster(response({'data': rows})).single['name'], 'طالب');
  });
  test('empty roster is distinguished from failure', () {
    expect(EmisRosterRequests.decodeRoster(response({'data': []})), isEmpty);
    expect(() => EmisRosterRequests.decodeRoster(response({'error': 'unavailable'})), throwsFormatException);
    expect(() => EmisRosterRequests.decodeRoster(response([], 503)), throwsException);
  });
}
