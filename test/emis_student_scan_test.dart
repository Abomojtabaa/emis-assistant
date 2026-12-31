import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import '../lib/emis_student_scan.dart';
import '../lib/emis_options.dart';
import '../lib/emis_batch_control.dart';

// Mock the real UTF-8 JSON response, including Arabic labels.
http.Response _jsonResponse(String body, int statusCode) =>
    http.Response.bytes(utf8.encode(body), statusCode,
      headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  test('school list count, candidates and selected stage are separate; reuse recent placements', () async {
    final reads=<String>[];
    final client=MockClient((request) async {
      if(request.url.path.endsWith('/getstudents')){
        final page=request.url.queryParameters['page'];
        final rows=page=='1'?[
          {'id':1,'studentStage':'الثالث المتوسط'},
          {'id':2,'studentStage':'السادس الإعدادي'},
        ]:page=='2'?[
          {'id':3},{'id':4},{'id':5},
        ]:[];
        return _jsonResponse(jsonEncode({'data':rows,'meta':{'totalCount':5}}),200);
      }
      final id=request.url.pathSegments.last;reads.add(id);
      return _jsonResponse(jsonEncode({'id':int.parse(id),'schoolId':12,
        'stageId':id=='1'||id=='3'?20:21}),200);
    });
    addTearDown(client.close);
    final scan=EmisStudentScan(schoolId:'12',token:'test',client:client);
    const labels={'الثالث المتوسط':'20','السادس الاعدادي':'21'};
    StudentScanReport? report;
    final first=await scan.scan(scope:const StudentScanScope(stageId:'20',stageLabels:labels),
      reuseAcademicHints:true,cancelled:()=>false,onProgress:(_,__) {},onReport:(r)=>report=r);
    expect(first.map((r)=>r['id']),[1,3]);
    expect(reads.toSet(),{'1','3','4','5'});
    expect(report!.schoolTotal,5);
    expect(report!.total,4);
    expect(report!.outsideScope,2);
    reads.clear();
    final second=await scan.scan(scope:const StudentScanScope(stageId:'21',stageLabels:labels),
      reuseAcademicHints:true,cancelled:()=>false,onProgress:(_,__) {},onReport:(r)=>report=r);
    expect(second.map((r)=>r['id']),[2,4,5]);
    expect(reads.toSet(),{'2','4','5'});
    expect(report!.excludedByRecentStage,1);
    reads.clear();
    await scan.scan(scope:const StudentScanScope(stageId:'21',stageLabels:labels),
      reuseAcademicHints:true,refreshAcademicHints:true,cancelled:()=>false,onProgress:(_,__) {});
    expect(reads.toSet(),{'2','3','4','5'});
    scan.clearRosterCache();reads.clear();
    await scan.scan(scope:const StudentScanScope(stageId:'21',stageLabels:labels),
      reuseAcademicHints:true,cancelled:()=>false,onProgress:(_,__) {});
    expect(reads.toSet(),{'2','3','4','5'});
  });
  test('incomplete declared roster and duplicate ids stop before detail reads', () async {
    for(final duplicate in [false,true]){
      var details=0;
      final client=MockClient((request) async {
        if(request.url.path.endsWith('/getstudents')){
          final rows=request.url.queryParameters['page']=='1'||duplicate?[{'id':1}]:[];
          return _jsonResponse(jsonEncode({'data':rows,'meta':{'totalCount':2}}),200);
        }
        details++;return _jsonResponse('{"id":1}',200);
      });
      final scan=EmisStudentScan(schoolId:'12',token:'test',client:client);
      await expectLater(scan.scan(cancelled:()=>false,onProgress:(_,__){}),throwsFormatException);
      expect(details,0);client.close();
    }
  });
  test('conflicting summary stage information is not excluded', () {
    const scope=StudentScanScope(stageId:'20',stageLabels:{'الثالث المتوسط':'20'});
    expect(scope.mayIncludeSummary({'stageId':21,'studentStage':'الثالث المتوسط'}),isTrue);
    expect(scope.summaryStageEvidence({'stageId':21,'studentStage':'الثالث المتوسط'}),{'20','21'});
    expect(scope.includesDetail({'stageId':20,'studentStageId':21}),isNull);
  });
  test('exam cards reuse a roster, pause before details and restrict selected IDs', () async {
    final fetched = <String>[];
    var pages = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/getstudents')) {
        pages++;
        return _jsonResponse(jsonEncode(pages == 1 ? [
          {'id': 1, 'stageId': 20, 'classRoomId': 3},
          {'id': 2, 'stageId': 20, 'classRoomId': 3},
          {'id': 3, 'stageId': 20, 'classRoomId': 4},
        ] : []), 200);
      }
      final id = request.url.pathSegments.last;
      fetched.add(id);
      return _jsonResponse(jsonEncode({'id': id, 'stageId': 20, 'classRoomId': 3}), 200);
    });
    addTearDown(client.close);
    final scan = EmisStudentScan(schoolId: '12', token: 'test', client: client);
    final roster = await scan.rosterForScan(cancelled: () => false);
    expect(roster.length, 3);
    final revision = scan.revision;
    final control = EmisBatchControl()..pause();
    StudentScanReport? report;
    final pending = scan.scan(
      scope: const StudentScanScope(stageId: '20', roomId: '3'),
      studentIds: {'2', '3'}, reuseRoster: true, control: control,
      onReport: (value) => report = value,
      onProgress: (_, __) {}, cancelled: () => false,
    );
    await Future<void>.delayed(Duration.zero);
    expect(fetched, isEmpty);
    control.resume();
    expect((await pending).single['id'], '2');
    expect(fetched, ['2']);
    expect(pages, 2);
    expect(report?.loaded, 1);
    expect(report?.failed, 0);
    expect(scan.isCurrentRoster(revision), isTrue);
    scan.clearRosterCache();
    expect(scan.isCurrentRoster(revision), isFalse);
  });


  test('academic placement writes once, preserves fields and confirms new room', () async {
    var record = <String,dynamic>{'id':1,'schoolId':12,'stageId':3,'classRoomId':4,
      'address':{'closestLocation':'fixture'}};
    var writes = 0;
    final client = MockClient((request) async {
      if (request.method == 'POST') {
        writes++;
        record = Map<String,dynamic>.from(jsonDecode(request.body) as Map);
        expect(record['address'], {'closestLocation':'fixture'});
        return _jsonResponse('{}', 200);
      }
      return _jsonResponse(jsonEncode(record), 200);
    });
    addTearDown(client.close);
    final service = EmisStudentScan(schoolId:'12',token:'test',client:client);
    await service.updateAcademicPlacement(id:'1',originalStageId:'3',targetStageId:'3',targetRoomId:'5');
    expect(writes,1);
    expect(record['classRoomId'],5);
    await expectLater(service.updateAcademicPlacement(id:'1',originalStageId:'9',targetStageId:'3',targetRoomId:'5'), throwsStateError);
    expect(writes,1);
  });
  test('stage promotion clears room and verifies source stage', () async {
    var record = <String,dynamic>{'id':1,'schoolId':12,'stageId':3,'classRoomId':4};
    final client = MockClient((request) async {
      if (request.method == 'POST') record = Map<String,dynamic>.from(jsonDecode(request.body) as Map);
      return _jsonResponse(jsonEncode(record),200);
    });
    addTearDown(client.close);
    final service=EmisStudentScan(schoolId:'12',token:'test',client:client);
    await service.updateAcademicPlacement(id:'1',originalStageId:'3',targetStageId:'5');
    expect(record['stageId'],5);
    expect(record['classRoomId'],isNull);
  });
  test('AA correction preserves every other record field and refuses changed original', () async {
    var record = <String,dynamic>{'id':1,'schoolId':12,
      'identification':{'idNumber':'AA0123456789123','idType':12},
      'address':{'closestLocation':'fixture'}};
    var writes = 0;
    final client=MockClient((request) async {
      if (request.method == 'POST') {
        writes++;
        record = Map<String,dynamic>.from(jsonDecode(request.body) as Map);
      }
      return _jsonResponse(jsonEncode(record),200);
    });
    addTearDown(client.close);
    final service=EmisStudentScan(schoolId:'12',token:'test',client:client);
    await service.updateAaIdentity(id:'1',original:'AA0123456789123',replacement:'123456789123');
    expect(record['identification'],{'idNumber':'123456789123','idType':12});
    expect(record['address'],{'closestLocation':'fixture'});
    expect(writes,1);
    await expectLater(service.updateAaIdentity(id:'1',original:'AA987654321123',replacement:'987654321123'), throwsStateError);
    expect(writes,1);
  });
  test('phone audit accepts eleven digits with 077 or 078 prefix', () {
    for (final value in ['07700000000', '07812345678', '٠٧٨١٢٣٤٥٦٧٨', '۰۷۷۰۰۰۰۰۰۰۰']) {
      expect(studentAuditPhoneReason(value), isEmpty, reason: value);
    }
    for (final value in [null, '', '07912345678', '07512345678', '0771234567', '078123456789', '12345678901']) {
      expect(studentAuditPhoneReason(value), isNotEmpty, reason: '$value');
    }
  });
  test('address audit checks only closest location', () {
    for (final value in [null, '', '  ', 0, '0', '٠']) {
      expect(missingStudentClosestLocation({'address': {'countryStructureId': 313, 'closestLocation': value}}), isTrue);
    }
    for (final value in ['قرب المدرسة', '00', '٠٠', '0 شارع', '1']) {
      expect(missingStudentClosestLocation({'address': {'closestLocation': value}}), isFalse);
    }
    expect(missingStudentClosestLocation({}), isTrue);
  });
  test('authentication failure stops scan without retry', () async {
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return _jsonResponse('{}', 401);
    });
    addTearDown(client.close);
    final service = EmisStudentScan(schoolId: '12', token: 'test', client: client);
    await expectLater(service.scan(cancelled: () => false, onProgress: (_, __) {}), throwsA(anything));
    expect(requests, 1);
  });
  test('serial recovery advances only successfully read records', () async {
    var attempts = 0;
    final progress = <int>[];
    final phases = <String>[];
    StudentScanReport? report;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/getstudents')) {
        return _jsonResponse(request.url.queryParameters['page'] == '1' ? '[{"id":1}]' : '[]', 200);
      }
      attempts++;
      return attempts <= 4 ? _jsonResponse('{}', 503) : _jsonResponse('{"id":1}', 200);
    });
    addTearDown(client.close);
    final service = EmisStudentScan(schoolId: '12', token: 'test', client: client);
    final records = await service.scan(cancelled: () => false,
      onProgress: (done, _) => progress.add(done),
      onPhase: phases.add, onReport: (value) => report = value);
    expect(records.length, 1);
    expect(progress, [0, 1]);
    expect(phases.any((phase) => phase.contains('الاستدراك')), isTrue);
    expect(report!.recovered, 1);
    expect(report!.failed, 0);
  });
  test('data revision change invalidates a running detail scan', () async {
    late EmisStudentScan service;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/getstudents')) {
        return _jsonResponse(request.url.queryParameters['page'] == '1' ? '[{"id":1}]' : '[]', 200);
      }
      service.clearRosterCache();
      return _jsonResponse('{"id":1}', 200);
    });
    addTearDown(client.close);
    service = EmisStudentScan(schoolId: '12', token: 'test', client: client);
    await expectLater(service.scan(reuseRoster: true,
      cancelled: () => false, onProgress: (_, __) {}), throwsStateError);
  });
  test('scope factory uses official labels and selects school, stage or room', () {
    final stages = <Map<String, dynamic>>[{'id':20,'name':'الأول'},{'id':21,'name':'الثاني'}];
    final rooms = <Map<String, dynamic>>[{'id':3,'name':'أ'},{'id':4,'name':'ب'}];
    StudentScanScope scope(String stage, String room) => StudentScanScope.fromCatalogs(
      stageId: stage, roomId: room, stages: stages, rooms: rooms);
    expect(scope('', '').mayIncludeSummary({'studentStage':'الثاني'}), isTrue);
    expect(scope('20', '').mayIncludeSummary({'studentStage':'الثاني'}), isFalse);
    expect(scope('20', '').mayIncludeSummary({'studentStage':'الأول','classRoom':'ب'}), isTrue);
    expect(scope('20', '3').mayIncludeSummary({'studentStage':'الأول','classRoom':'ب'}), isFalse);
    expect(scope('20', '3').mayIncludeSummary({'studentStage':'الأول','classRoom':'أ'}), isTrue);
  });
  test('surname missing condition detects null and placeholders', () {
    for (final value in [null, '', '  ', 'NULL', '-', '0']) {
      expect(missingStudentSurname(value), isTrue);
    }
    expect(missingStudentSurname('التميمي'), isFalse);
  });
  test('default geographic path resolves only within configured ancestors', () {
    final tree = [{'id': 1, 'name': 'العراق', 'children': [
      {'id': 2, 'name': 'محافظة', 'children': [
        {'id': 3, 'name': 'قضاء', 'children': [{'id': 4, 'name': 'ناحية'}]},
      ]},
    ]}];
    expect(geoOptionId(resolveDefaultStudentGeo(tree, ['العراق','محافظة','قضاء','ناحية']).last), '4');
    expect(geoOptionId(resolveDefaultStudentGeo(tree, ['العراق','محافظة','قضاء','']).last), '3');
    expect(resolveDefaultStudentGeo(tree, ['العراق','محافظة','قضاء','خطأ']), isEmpty);
    expect(findStudentGeoPath(tree, '4').map(geoOptionId), ['1','2','3','4']);
    expect(studentGeoId({'address': {'countryStructureId': 4}}), '4');
  });

  group('selective geographic updates', () {
    final tree = [
      {'id': 1, 'name': 'Iraq', 'children': [
        {'id': 2, 'name': 'Governorate A', 'children': [
          {'id': 3, 'name': 'District A', 'children': [
            {'id': 4, 'name': 'Town A'},
            {'id': 5, 'name': 'Town B'},
          ]},
          {'id': 6, 'name': 'District B'},
        ]},
        {'id': 7, 'name': 'Governorate B', 'children': [
          {'id': 8, 'name': 'District C', 'children': [
            {'id': 9, 'name': 'Town A'},
          ]},
        ]},
      ]},
    ];
    final townB = findStudentGeoPath(tree, '5');
    final districtB = findStudentGeoPath(tree, '6');
    final otherGovernorate = findStudentGeoPath(tree, '9');
    test('town-only update preserves exact ancestor IDs', () {
      final result = planStudentGeoUpdate(tree, '4', townB, {3});
      expect(result!.map(geoOptionId), ['1', '2', '3', '5']);
      expect(studentGeoFieldsDiffer(tree, '4', townB, {3}), isTrue);
      expect(studentGeoFieldsDiffer(tree, '4', townB, {0, 1, 2}), isFalse);
    });
    test('district-only update preserves an absent optional town', () {
      final result = planStudentGeoUpdate(tree, '3', districtB, {2});
      expect(result!.map(geoOptionId), ['1', '2', '6']);
    });
    test('does not discard an unselected town under another district', () {
      expect(planStudentGeoUpdate(tree, '4', districtB, {2}), isNull);
      expect(planStudentGeoUpdate(tree, '4', districtB, {2, 3})!.map(geoOptionId),
          ['1', '2', '6']);
    });
    test('does not silently change unselected geographic IDs', () {
      expect(planStudentGeoUpdate(tree, '4', otherGovernorate, {1}), isNull);
      expect(planStudentGeoUpdate(tree, '4', otherGovernorate, {1, 2}), isNull);
      expect(planStudentGeoUpdate(tree, '4', otherGovernorate, {1, 2, 3})!.map(geoOptionId),
          ['1', '7', '8', '9']);
    });
    test('explicitly selected optional town can be cleared', () {
      final district = findStudentGeoPath(tree, '3');
      expect(planStudentGeoUpdate(tree, '4', district, {3})!.map(geoOptionId),
          ['1', '2', '3']);
    });
    test('all fields can replace an unknown location, partial fields cannot', () {
      expect(planStudentGeoUpdate(tree, '999', townB, {3}), isNull);
      expect(planStudentGeoUpdate(tree, '999', townB, {0, 1, 2, 3})!.map(geoOptionId),
          ['1', '2', '3', '5']);
      expect(studentGeoFieldsDiffer(tree, '999', townB, {3}), isTrue);
    });
    test('no fields selected never produces an update', () {
      expect(planStudentGeoUpdate(tree, '4', townB, <int>{}), isNull);
      expect(studentGeoFieldsDiffer(tree, '4', townB, <int>{}), isFalse);
    });
  });

  group('geographic catalog with nonnumeric group values', () {
    final tree = EmisOptions.parseGeographicTree([
      {'value': '0', 'label': 'دولة أخرى'},
      {'value': '0', 'label': 'العراق', 'children': [
        {'value': 'IQ-G', 'label': 'القادسية', 'items': [
          {'id': 312, 'name': 'الديوانية', 'children': [
            {'id': 313, 'name': 'المركز'},
          ]},
        ]},
      ]},
      {'value': 'JO', 'label': 'الأردن'},
    ]);
    test('retains all countries even with shared or nonnumeric group values', () {
      expect(tree.map(geoOptionLabel), ['دولة أخرى', 'العراق', 'الأردن']);
      expect(tree.map(geoOptionKey).toSet().length, 3);
      final path = resolveDefaultStudentGeo(
          tree, ['العراق', 'القادسية', 'الديوانية', 'المركز']);
      expect(path.map(geoOptionId), ['0', 'IQ-G', '312', '313']);
      expect(validStudentGeoTarget(path), isTrue);
      expect(planStudentGeoUpdate(tree, '312', path, {3})!.map(geoOptionId),
          ['0', 'IQ-G', '312', '313']);
    });
    test('preserves a valid country when a deeper default is missing', () {
      expect(resolveStudentGeoPrefix(tree, ['العراق', 'غير موجود', '', ''])
          .map(geoOptionLabel), ['العراق']);
      expect(resolveDefaultStudentGeo(tree, ['العراق', 'غير موجود', '', '']),
          isEmpty);
      expect(resolveDefaultStudentGeo(
          tree, ['العراق', 'القادسية', 'الديوانية', 'غير موجود']), isEmpty);
    });
    test('normalizes Arabic labels and English Iraq alias', () {
      expect(resolveDefaultStudentGeo(
          tree, ['Iraq', 'القادسيّة', 'الديوانيه', '']).map(geoOptionId),
          ['0', 'IQ-G', '312']);
      expect(validStudentGeoTarget([tree.last]), isFalse);
    });
  });

  group('quick address academic scope', () {
    test('all school and stage-only filters', () {
      expect(const StudentScanScope().includesDetail({}), isTrue);
      const stage = StudentScanScope(stageId: '20');
      expect(stage.includesDetail({'stageId':20, 'classRoomId':null}), isTrue);
      expect(stage.includesDetail({'stageId':21, 'classRoomId':3}), isFalse);
      expect(stage.includesDetail({'stageName':'same name'}), isNull);
    });

    test('room filter verifies both IDs and does not trust names', () {
      const scope = StudentScanScope(stageId: '20', roomId: '3');
      expect(scope.includesDetail({'stageId':20,'classRoomId':3}), isTrue);
      expect(scope.includesDetail({'stageId':21,'classRoomId':3}), isFalse);
      expect(scope.includesDetail({'stageId':20,'classRoomId':4}), isFalse);
      expect(scope.includesDetail({'stageId':20,'classRoomId':null}), isFalse);
      expect(scope.includesDetail({'stageId':20,'classRoomName':'أ'}), isNull);
      expect(scope.mayIncludeSummary({'studentStage':'صف','classRoomName':'أ'}), isTrue);
    });

    test('scoped scan filters summaries and verifies fetched detail records', () async {
      final fetched = <String>[];
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/getstudents')) {
          final rows = request.url.queryParameters['page'] == '1' ? [
            {'id':1,'stageId':20,'classRoomId':3},
            {'id':2,'stageId':21,'classRoomId':3},
            {'id':3,'studentStage':'صف','classRoomName':'أ'},
            {'id':4,'stageId':20,'classRoomId':3},
            {'id':5,'stageId':20,'classRoomId':4},
          ] : [];
          return _jsonResponse(jsonEncode(rows), 200);
        }
        final id = request.url.pathSegments.last;
        fetched.add(id);
        return _jsonResponse(jsonEncode({
          'id':int.parse(id), 'stageId':20,
          'classRoomId': id == '4' ? 4 : 3,
          'address': {'countryStructureId':313},
        }),200);
      });
      final service = EmisStudentScan(schoolId:'12',token:'test',client:client);
      final rows = await service.scan(scope:const StudentScanScope(stageId:'20',roomId:'3'),
        onProgress:(_, __){},cancelled:()=>false);
      expect(rows.map((s)=>s['id']),[1,3]);
      expect(fetched.toSet(),{'1','3','4'});
      client.close();
    });

    test('label-only summaries scope detail requests and reuse roster across stages', () async {
      final fetched = <String>[];
      var listRequests = 0;
      final client = MockClient((request) async {
        expect(request.url.scheme, 'https');
        if (request.url.path.endsWith('/getstudents')) {
          listRequests++;
          final rows = request.url.queryParameters['page'] == '1' ? [
            {'id':1,'studentStage':'الأول متوسط (متميزون)','classRoom':'أ'},
            {'id':2,'studentStage':'الثاني متوسط (متميزون)','classRoom':'أ'},
            {'id':3,'studentStage':'الأول متوسط (متميزون)','classRoom':'ب'},
          ] : [];
          return _jsonResponse(jsonEncode(rows), 200);
        }
        final id = request.url.pathSegments.last;
        fetched.add(id);
        return _jsonResponse(jsonEncode({
          'id':int.parse(id), 'stageId': id == '2' ? 21 : 20,
          'classRoomId': id == '3' ? 4 : 3,
        }),200);
      });
      final service = EmisStudentScan(schoolId:'12',token:'test',client:client);
      const stages = {'الأول متوسط (متميزون)':'20','الثاني متوسط (متميزون)':'21'};
      final first = await service.scan(
        scope:const StudentScanScope(stageId:'20',roomId:'3',stageLabels:stages,roomLabels:{'أ':'3','ب':'4'}),
        reuseRoster:true, onProgress:(_, total){expect(total,1);}, cancelled:()=>false);
      expect(first.map((row)=>row['id']),[1]);
      expect(fetched,['1']);
      final requests = listRequests;
      final second = await service.scan(
        scope:const StudentScanScope(stageId:'21',stageLabels:stages),
        reuseRoster:true,onProgress:(_, total){expect(total,1);},cancelled:()=>false);
      expect(second.map((row)=>row['id']),[2]);
      expect(fetched,['1','2']);
      expect(listRequests,requests);
      service.clearRosterCache();
      await service.scan(scope:const StudentScanScope(stageId:'21',stageLabels:stages),
        reuseRoster:true,onProgress:(_, __){},cancelled:()=>false);
      expect(listRequests,greaterThan(requests));
      client.close();
    });

    test('ambiguous catalog labels do not exclude summary records', () {
      final labels = StudentScanScope.uniqueCatalogLabels([
        {'value':20,'displayName':'صف'},
        {'value':21,'displayName':'صف'},
      ]);
      expect(labels,isEmpty);
      expect(StudentScanScope(stageId:'20',stageLabels:labels).mayIncludeSummary({'studentStage':'صف'}),isTrue);
    });

    test('save refuses a student transferred after scanning', () async {
      final client = MockClient((request) async {
        expect(request.method,'GET');
        return _jsonResponse(jsonEncode({'id':1,'stageId':20,
          'classRoomId':4,'address':{'countryStructureId':313}}),200);
      });
      final service = EmisStudentScan(schoolId:'12',token:'test',client:client);
      await expectLater(service.updateGeo(id:'1',originalId:'313',targetId:'314',
        scope:const StudentScanScope(stageId:'20',roomId:'3')),throwsStateError);
      client.close();
    });

    test('room catalog uses the selected stage in the documented request', () async {
      final client = MockClient((request) async {
        expect(request.url.path,'/api/selectoption/getClassRooms');
        expect(request.url.queryParameters,{'schoolId':'12','stageId':'20'});
        return _jsonResponse(jsonEncode([{'id':3,'name':'أ'},{'id':4,'name':'ب'}]),200);
      });
      final service = EmisStudentScan(schoolId:'12',token:'test',client:client);
      expect((await service.academicRooms('20')).map(geoOptionId),['3','4']);
      client.close();
    });
  });
}
