import 'dart:convert';
import 'dart:io' show gzip;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../lib/classroom_api.dart';

// Mock the real UTF-8 JSON response, including Arabic labels.
http.Response _jsonResponse(String body, int statusCode) =>
    http.Response.bytes(utf8.encode(body), statusCode,
      headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  // Synthetic fixtures matching both HAR captures, with no real staff
  // identifiers or personal data included in the repository.
  Map<String, dynamic> teacher(int id, {bool active = true, bool isTeacher = true}) => {
    'id': id, 'name': 'اسم تجريبي', 'fatherName': 'الأب',
    'grandFatherName': 'الجد', 'employeeIdNumber': 'fixture',
    'isTeacher': isTeacher, 'isDisabled': !active,
  };

  test('reads all 67 teacher rows using the exact HAR route and shape', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(request.url.path, '/api/classroom/getteachersbyschool/12');
      expect(request.url.hasQuery, isFalse);
      // Exact original v28.2 request headers; no browser spoofing.
      expect(request.headers['accept-encoding'], isNull);
      expect(request.headers['referer'], isNull);
      expect(request.headers['user-agent'], isNull);
      expect(request.headers['accept'], 'application/json');
      expect(request.headers['content-type'], 'application/json');
      expect(request.headers['cache-control'], 'no-cache');
      return _jsonResponse(jsonEncode([for (var i = 1; i <= 67; i++) teacher(i)]), 200);
    });
    addTearDown(client.close);
    final rows = await ClassroomApi('test-token', '12', client).teachers();
    expect(rows.length, 67);
    expect(rows.first['name'], 'اسم تجريبي');
    expect(calls, 1);
  });

  test('HTTP 200 invalid UTF-8 retries with gzip and recovers Arabic JSON', () async {
    final encodings = <String?>[];
    final client = MockClient((request) async {
      encodings.add(request.headers['accept-encoding']);
      if (encodings.length == 1) {
        return http.Response.bytes([0xff, 0xfe, 0x80], 200, headers: {
          'content-type': 'application/json', 'content-encoding': 'br',
        });
      }
      return http.Response.bytes(gzip.encode(utf8.encode(jsonEncode([teacher(1)]))), 200,
        headers: {'content-type': 'application/json', 'content-encoding': 'gzip'});
    });
    addTearDown(client.close);
    expect((await ClassroomApi('test-token', '12', client).teachers()).single['id'], 1);
    expect(encodings, [null, 'gzip']);
  });

  test('already decompressed JSON with retained compression header is accepted', () async {
    final client = MockClient((_) async => http.Response.bytes(
      utf8.encode(jsonEncode([teacher(1)])), 200,
      headers: {'content-encoding': 'gzip', 'content-type': 'application/json'},
    ));
    addTearDown(client.close);
    expect((await ClassroomApi('test-token', '12', client).teachers()).length, 1);
  });

  test('teacher format validation filters disabled and non-teaching rows', () {
    expect(ClassroomApi.parseTeachers([teacher(1), teacher(2, active: false),
      teacher(3, isTeacher: false)]).map((r) => r['id']), [1]);
    expect(ClassroomApi.parseTeachers([]), isEmpty);
    expect(() => ClassroomApi.parseTeachers([{'id': 1}]), throwsFormatException);
    expect(() => ClassroomApi.parseTeachers([teacher(1), teacher(1)]), throwsFormatException);
  });

  test('decodes BOM and a JSON-string wrapped response without guessing IDs', () {
    final raw = jsonEncode([teacher(1)]);
    expect(ClassroomApi.decodeJsonBytes(utf8.encode('\uFEFF$raw')), [teacher(1)]);
    expect(ClassroomApi.decodeJsonBytes(utf8.encode(jsonEncode(raw))), [teacher(1)]);
  });

  test('HTML 200 switches to the live school roster and filters ineligible teachers', () async {
    final calls = <String>[];
    final client = MockClient((request) async {
      calls.add(request.url.path);
      if (request.url.path.contains('/classroom/')) {
        return http.Response('<html>Not a JSON response</html>', 200,
          headers: {'content-type': 'text/html'});
      }
      expect(request.url.path, '/api/employee/getemployeesbyentities');
      expect(request.url.queryParameters, {
        'page': '1', 'rowsPerPage': '1000', 'sortBy': 'id',
        'sortOrder': 'desc', 'entityId': '12', 'isTeacher': 'true',
      });
      return _jsonResponse(jsonEncode({
        'data': [
          {'id': 1, 'employeeFullName': 'معلم تجريبي', 'isDisabled': false},
          {'id': 2, 'employeeFullName': 'معلم آخر', 'currentEmploymentStatus': 'مستمر'},
          {'id': 3, 'employeeFullName': 'غير نشط', 'isDisabled': true},
          {'id': 4, 'employeeFullName': 'حالة غير معروفة'},
          {'id': 5, 'employeeFullName': 'ليس معلماً', 'isTeacher': false},
          {'id': 6, 'employeeFullName': 'متقاعد', 'currentEmploymentStatus': 'متقاعد'},
        ], 'meta': {'totalCount': 6}
      }), 200);
    });
    addTearDown(client.close);
    final api = ClassroomApi('test-token', '12', client);
    final rows = await api.teachers();
    expect(rows.map((r) => r['id']), [1, 2]);
    expect(rows.first['employeeFullName'], 'معلم تجريبي');
    expect(api.teacherRosterNotice, contains('2'));
    expect(api.teacherRosterNotice, contains('لم تُدرج 1'));
    expect(calls, ['/api/classroom/getteachersbyschool/12',
      '/api/employee/getemployeesbyentities']);
  });

  test('fallback roster honors server pagination and does not accept duplicate IDs', () async {
    var calls = 0;
    final client = MockClient((request) async {
      if (request.url.path.contains('/classroom/')) return http.Response('<html/>', 200);
      calls++;
      return _jsonResponse(jsonEncode({'data': [
        {'id': calls, 'employeeFullName': 'معلم تجريبي', 'isDisabled': false},
      ], 'meta': {'totalCount': 2}}), 200);
    });
    addTearDown(client.close);
    expect((await ClassroomApi('test-token', '12', client).teachers()).length, 2);
    expect(calls, 2);
  });

  test('fallback excludes unknown eligibility instead of treating it as active', () {
    expect(ClassroomApi.rosterTeacherEligibility({'id': 1}), isNull);
    expect(ClassroomApi.rosterTeacherEligibility({
      'isDisabled': true, 'currentEmploymentStatus': 'مستمر',
    }), isFalse);
    expect(ClassroomApi.rosterTeacherEligibility({'currentEmploymentStatus': 'Active'}), isTrue);
    expect(ClassroomApi.normalizeRosterTeacher({'id': 0, 'name': 'test'}), isNull);
  });

  test('HTML 200 from both sources reports safe diagnostics', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response('<html>PRIVATE BODY</html>', 200, headers: {
        'content-type': 'text/html', 'content-encoding': 'identity',
      });
    });
    addTearDown(client.close);
    try {
      await ClassroomApi('PRIVATE TOKEN', '12345', client).teachers();
      fail('Expected malformed response failure');
    } on ClassroomRequestFailure catch (error) {
      expect(error.invalidResponse, isTrue);
      expect(error.diagnostic, contains('HTTP 200'));
      expect(error.diagnostic, contains('type=text/html'));
      expect(error.diagnostic, contains('bytes='));
      expect(error.diagnostic, isNot(contains('PRIVATE')));
      expect(error.diagnostic, isNot(contains('12345')));
    }
    expect(calls, 2);
  });

  test('independent datasets retain successful values and retry only failures', () {
    final state = ClassroomLoadState();
    expect(state.targets(failedOnly: true), ClassroomDataset.values);
    state.succeed(ClassroomDataset.rooms);
    state.succeed(ClassroomDataset.teachers);
    state.succeed(ClassroomDataset.stages);
    state.fail(ClassroomDataset.options, 'HTTP 503');
    expect(state.hasData(ClassroomDataset.rooms), isTrue);
    expect(state.readyFor([ClassroomDataset.rooms, ClassroomDataset.teachers]), isTrue);
    expect(state.readyFor(ClassroomDataset.values), isFalse);
    expect(state.targets(failedOnly: true), [ClassroomDataset.options]);
    state.succeed(ClassroomDataset.options);
    expect(state.readyFor(ClassroomDataset.values), isTrue);
    state.fail(ClassroomDataset.rooms, 'timeout');
    expect(state.hasData(ClassroomDataset.rooms), isTrue);
    expect(state.ready(ClassroomDataset.rooms), isFalse);
    expect(state.targets(failedOnly: true), [ClassroomDataset.rooms]);
  });

  test('classroom errors contain status and endpoint but no identifiers or body', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response('PRIVATE BODY', 403);
    });
    addTearDown(client.close);
    final api = ClassroomApi('PRIVATE TOKEN', '12345', client);
    try {
      await api.teachers();
      fail('Expected a request failure');
    } on ClassroomRequestFailure catch (error) {
      expect(error.statusCode, 403);
      expect(error.diagnostic, contains('classroom/getteachersbyschool'));
      expect(error.diagnostic, contains('HTTP 403'));
      expect(error.diagnostic, isNot(contains('PRIVATE')));
      expect(error.diagnostic, isNot(contains('12345')));
    }
    expect(calls, 1);
  });

  test('empty or malformed successful reads are not accepted as empty lists', () async {
    final client = MockClient((_) async => http.Response('', 200));
    addTearDown(client.close);
    final api = ClassroomApi('test-token', '12', client);
    await expectLater(api.classrooms(), throwsA(isA<ClassroomRequestFailure>()));
    expect(() => ClassroomApi.records([{'id': 1}, 'bad']), throwsFormatException);
    expect(ClassroomApi.records({'data': {'rows': [{'id': 1}]}}), [{'id': 1}]);
  });

  test('options allow wrapped catalogs without inventing enum IDs', () {
    final options = ClassroomApi.parseOptions({'data': {
      'classRoomGender': ['بنين', 'بنات'], 'language': ['العربية'],
    }});
    expect(options['classroomgender'], ['بنين', 'بنات']);
    expect(options['language'], ['العربية']);
    expect(() => ClassroomApi.parseOptions({'language': ['العربية']}), throwsFormatException);
  });

  test('repeated classroom page fails instead of silently showing incomplete data', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return _jsonResponse('{"data":[{"id":1}],"meta":{"totalCount":2}}', 200);
    });
    addTearDown(client.close);
    await expectLater(ClassroomApi('test-token', '12', client).classrooms(), throwsStateError);
    expect(calls, 2);
  });

  test('creates classroom with HAR payload and uses returned ID for assignments', () async {
    final calls = <http.Request>[];
    final client = MockClient((request) async {
      calls.add(request);
      return http.Response(request.url.path.endsWith('addclassroom')
          ? '{"id":123}' : '{"message":"ok"}', 200);
    });
    final api = ClassroomApi('test-token', '12', client);
    final id = await api.add(name: ' أ ', stage: '34', gender: 1,
      language: 1, special: false, capacity: 40, supervisor: '56');
    await api.assign(id, {'78': '56'});
    expect(calls[0].method, 'POST');
    expect(calls[0].url.path, '/api/classroom/addclassroom');
    expect(jsonDecode(calls[0].body), {
      'name':'أ', 'stageId':34, 'schoolId':12, 'classRoomGender':1,
      'language':1, 'specialEducation':false, 'maxCapacity':40, 'supervisorId':56,
    });
    expect(calls[1].url.path, '/api/classroom/assignteachers');
    expect(jsonDecode(calls[1].body), {
      'classRoomId':123, 'teacherAssignments':[{'subjectId':78,'employeeId':56}],
    });
    client.close();
  });

  test('reads all pages of the school classrooms', () async {
    final pages = <String>[];
    final client = MockClient((request) async {
      final page = request.url.queryParameters['page']!;
      pages.add(page);
      expect(request.url.queryParameters['schoolId'], '12');
      return _jsonResponse(jsonEncode({
        'data': [{'id':int.parse(page)}],
        'meta': {'totalCount':2},
      }), 200);
    });
    final api = ClassroomApi('test-token', '12', client);
    expect((await api.classrooms()).map((r) => r['id']), [1,2]);
    expect(pages, ['1','2']);
    client.close();
  });

  test('does not accept failed assignment as success', () async {
    final client = MockClient((request) async => http.Response('failed', 403));
    final api = ClassroomApi('test-token', '12', client);
    await expectLater(api.assign('123', {'78':'56'}), throwsStateError);
    client.close();
  });
  test('HAR null assignment field is unknown, not an empty distribution', () {
    expect(ClassroomApi.assignmentsFromRoom({'teacherAssignments': null}), isNull);
    expect(ClassroomApi.assignmentsFromRoom({'teacherAssignments': []}), isEmpty);
    expect(ClassroomApi.assignmentsFromRoom({
      'teacherAssignments': [
        {'subjectId': 10, 'employeeId': 20},
        {'subjectId': 11, 'employeeId': 21},
      ],
    }), {'10': '20', '11': '21'});
    expect(ClassroomApi.assignmentsFromRoom({
      'teacherAssignments': [{'subjectId': 10}],
    }), isNull);
    expect(ClassroomApi.assignmentsFromRoom({
      'teacherAssignments': [
        {'subjectId': 10, 'employeeId': 20},
        {'subjectId': 10, 'employeeId': 21},
      ],
    }), isNull);
  });

  ClassroomRecord fixture() => {
    'id':123, 'schoolId':12, 'classRoomId':123, 'name':'أ',
    'stageId':34, 'classRoomGender':1, 'language':1,
    'specialEducation':false, 'maxCapacity':40, 'academicYearId':2027,
    'supervisorId':56, 'totalActiveStudents':28, 'isDisabled':false,
    'teacherAssignments':[{'subjectId':78,'employeeId':56}],
  };

  test('detail GET returns prior assignments omitted by list', () async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/api/classroom/getclassroom/123');
      return _jsonResponse(jsonEncode(fixture()), 200);
    });
    final api = ClassroomApi('test-token', '12', client);
    expect(ClassroomApi.assignmentsFromRoom(await api.classroom('123')), {'78':'56'});
    client.close();
  });

  test('detail GET rejects a different school', () async {
    final client = MockClient((request) async =>
      _jsonResponse(jsonEncode({...fixture(), 'schoolId':99}), 200));
    await expectLater(ClassroomApi('test-token','12',client).classroom('123'), throwsStateError);
    client.close();
  });

  test('metadata update uses exact HAR body and accepts empty HTTP 200', () async {
    var room = fixture();
    final calls = <String>[];
    final client = MockClient((request) async {
      calls.add(request.url.path);
      if (request.method == 'POST') {
        expect(request.url.path, '/api/classroom/updateclassroom');
        final body = jsonDecode(request.body) as Map<String,dynamic>;
        expect(body, {'id':123,'name':'ب','stageId':34,'schoolId':12,
          'classRoomGender':1,'language':1,'specialEducation':false,
          'maxCapacity':45,'academicYearId':2027,'supervisorId':57});
        room = {...room, ...body};
        return http.Response('',200);
      }
      return _jsonResponse(jsonEncode(room),200);
    });
    final api = ClassroomApi('test-token','12',client);
    final result = await api.update(original:fixture(),name:'ب',gender:1,
      language:1,special:false,capacity:45,supervisor:'57');
    expect(ClassroomApi.assignmentsFromRoom(result), {'78':'56'});
    expect(calls, ['/api/classroom/getclassroom/123',
      '/api/classroom/updateclassroom','/api/classroom/getclassroom/123']);
    client.close();
  });

  test('metadata update restores exact previous assignments if cleared', () async {
    var room = fixture();
    var restored = false;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('updateclassroom')) {
        room = {...room, ...Map<String,dynamic>.from(jsonDecode(request.body) as Map),
          'teacherAssignments':[]};
        return http.Response('',200);
      }
      if (request.url.path.endsWith('assignteachers')) {
        final body = jsonDecode(request.body);
        expect(body, {'classRoomId':123,
          'teacherAssignments':[{'subjectId':78,'employeeId':56}]});
        room['teacherAssignments'] = body['teacherAssignments'];
        restored = true;
        return http.Response('{"message":"ok"}',200);
      }
      return _jsonResponse(jsonEncode(room),200);
    });
    final result = await ClassroomApi('test-token','12',client).update(
      original:fixture(),name:'ب',gender:1,language:1,special:false,
      capacity:40,supervisor:'56');
    expect(restored,isTrue);
    expect(ClassroomApi.assignmentsFromRoom(result),{'78':'56'});
    client.close();
  });

  test('metadata update refuses changed distribution before writing', () async {
    final client = MockClient((request) async {
      expect(request.method,'GET');
      return _jsonResponse(jsonEncode({...fixture(),
        'teacherAssignments':[{'subjectId':78,'employeeId':99}]}),200);
    });
    await expectLater(ClassroomApi('test-token','12',client).update(
      original:fixture(),name:'ب',gender:1,language:1,special:false,
      capacity:40,supervisor:'56'),throwsStateError);
    client.close();
  });
}
