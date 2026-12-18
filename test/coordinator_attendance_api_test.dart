import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:file_picker/file_picker.dart';
import 'dart:typed_data';
import 'package:iraq_emis/coordinator_attendance_api.dart';

void main() {
  test('student payload includes existing id and only absences', () {
    final p = studentAttendancePayload(schoolId: 1, stageId: 2, classroomId: 3,
      academicYearId: 4, date: '2026-12-02', recordId: 5, absenceTaken: false,
      rows: [{'studentId': 6, 'isAbsent': true, 'absenceType': 'غائب بدون عذر'},
        {'studentId': 7, 'isAbsent': false}]);
    expect(p, {'id': 5, 'schoolId': 1, 'stageId': 2, 'classroomId': 3,
      'academicYearId': 4, 'date': '2026-12-02', 'absenceTaken': false,
      'studentDailyAbsences': [{'studentId': 6, 'absenceType': 'غائب بدون عذر'}]});
  });
  test('clearing student absence sends empty list', () {
    final p = studentAttendancePayload(schoolId: 1, stageId: 2, classroomId: 3,
      academicYearId: 4, date: '2026-12-02', recordId: 5, absenceTaken: false,
      rows: [{'studentId': 6, 'isAbsent': false}]);
    expect(p['studentDailyAbsences'], isEmpty);
  });
  test('employee changes exclude leave rows and encode clearing as null', () {
    final p = employeeAttendancePayload(schoolId: 1, date: '2026-12-02',
      attendanceTaken: true, changed: [
        {'employeeId': 2, 'isAbsent': true}, {'employeeId': 3, 'isAbsent': false},
        {'employeeId': 4, 'isAbsent': true, 'hasLeave': true}]);
    expect(p['employeeAbsenceChanges'], [
      {'employeeId': 2, 'isAbsent': true, 'absenceType': 2},
      {'employeeId': 3, 'isAbsent': false, 'absenceType': null}]);
    expect(p.containsKey('id'), isFalse);
  });
  test('employee roster loads all pages', () async {
    final api = CoordinatorAttendanceApi('test', '1', client: MockClient((request) async {
      expect(request.url.path, '/api/EmployeeDailyAttendance');
      final page = int.parse(request.url.queryParameters['page']!);
      return http.Response(jsonEncode({'data': {'id': 0, 'attendanceTaken': false,
        'employees': [{'employeeId': page, 'isAbsent': false}]},
        'meta': {'totalCount': 2}}), 200);
    }));
    expect((await api.roster(employees: true, date: '2026-12-02')).rows.length, 2);
  });
  test('student roster rejects duplicate pages', () async {
    final api = CoordinatorAttendanceApi('test', '1', client: MockClient((request) async {
      expect(request.url.path, '/api/DailyAbsence/GetDailyAbsences');
      expect(request.url.queryParameters['showOnlyAbsences'], 'false');
      return http.Response(jsonEncode({'data': {'id': 0, 'absenceTaken': false,
        'data': [{'studentId': 5, 'classroomId': 3}]}, 'meta': 2}), 200);
    }));
    await expectLater(api.roster(employees: false, date: '2026-12-02',
      stage: '2', room: '3'), throwsFormatException);
  });
  for (final employee in [false, true]) {
    test('leave multipart includes person, date range, reason and document (employee=$employee)', () async {
      final api = CoordinatorAttendanceApi('test', '1', client: MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, employee ? '/api/EmployeeLeave' : '/api/StudentLeave/AddLeave');
        expect(request.headers['content-type'], contains('multipart/form-data'));
        final body = request.body;
        expect(body, contains(employee ? 'name="employeeId"' : 'name="studentId"'));
        expect(body, contains('name="from"'));
        expect(body, contains('2026-12-10'));
        expect(body, contains('name="to"'));
        expect(body, contains('2026-12-20'));
        expect(body, contains('name="reason"'));
        expect(body, contains('medical leave'));
        expect(body, contains('name="attachmentFile"'));
        expect(body, contains('proof.pdf'));
        expect(body, contains('application/pdf'));
        if (employee) expect(body, contains('name="ministryEntityId"'));
        return http.Response('{}', 200);
      }));
      await api.saveLeave(employee: employee, person: 2, from: '2026-12-10',
        to: '2026-12-20', reason: 'medical leave',
        attachment: PlatformFile(name: 'proof.pdf', size: 4, bytes: Uint8List.fromList([80, 68, 70, 10])));
    });
  }

}
