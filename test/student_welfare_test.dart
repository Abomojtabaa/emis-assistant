import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import '../lib/emis_student_scan.dart';
void main() {
  test('welfare distinguishes false from missing or unknown', () {
    expect(studentSocialWelfare({'isCoveredBySocialWelfare': true}), isTrue);
    expect(studentSocialWelfare({'IsCoveredBySocialWelfare': 'false'}), isFalse);
    expect(studentSocialWelfare({}), isNull);
    expect(studentSocialWelfare({'isCoveredBySocialWelfare': 'unknown'}), isNull);
  });
  test('disable only confirmed covered students in scope, preserve all other fields', () async {
    var record = <String,dynamic>{'id': 1, 'schoolId': 12, 'stageId': 3, 'classRoomId': 4,
      'isCoveredBySocialWelfare':true,'address':{'closestLocation':null}};
    var writes = 0;
    final client = MockClient((req) async {
      if (req.method == 'POST') {
        writes++;
        record = Map<String,dynamic>.from(jsonDecode(req.body) as Map);
      }
      return http.Response(jsonEncode(record), 200);
    });
    addTearDown(client.close);
    final service = EmisStudentScan(schoolId:'12', token:'test', client:client);
    await expectLater(service.disableSocialWelfare(id:'1', scope:const StudentScanScope(stageId:'9')), throwsStateError);
    expect(writes, 0);
    await service.disableSocialWelfare(id:'1', scope:const StudentScanScope(stageId:'3',roomId:'4'));
    expect(writes, 1);
    expect(record['isCoveredBySocialWelfare'], isFalse);
    expect(record['address'], {'closestLocation':null});
    await service.disableSocialWelfare(id:'1', scope:const StudentScanScope(stageId:'3',roomId:'4'));
    expect(writes, 1);
  });
}
