import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import '../lib/emis_staff_dates.dart';

void main() {
  const formatter = EmisAppointmentDateInputFormatter();
  TextEditingValue value(String text, [int? offset]) => TextEditingValue(
      text: text, selection: TextSelection.collapsed(offset: offset ?? text.length));

  test('insert date separators immediately after fourth and sixth digit', () {
    var current = value('');
    final expected = ['2', '20', '200', '2005-', '2005-1', '2005-11-', '2005-11-0', '2005-11-07'];
    final digits = '20051107';
    for (var i = 0; i < digits.length; i++) {
      current = formatter.formatEditUpdate(current, value(current.text + digits[i]));
      expect(current.text, expected[i]);
      expect(current.selection.extentOffset, current.text.length);
    }
    expect(validStaffDate(current.text), '2005-11-07');
  });

  test('paste English Arabic and Persian digits into canonical date', () {
    for (final raw in ['20051107', '2005-11-07', '٢٠٠٥١١٠٧', '۲۰۰۵/۱۱/۰۷']) {
      final result = formatter.formatEditUpdate(value(''), value(raw));
      expect(result.text, '2005-11-07');
      expect(result.selection.extentOffset, 10);
    }
  });

  test('backspace over automatically inserted separator can delete year or month digit', () {
    expect(formatter.formatEditUpdate(value('2005-'), value('2005')).text, '200');
    expect(formatter.formatEditUpdate(value('2005-11-'), value('2005-11')).text, '2005-1');
  });

  test('editing a digit in the middle preserves cursor and rejects extra digits', () {
    final old = value('2005-11-07', 3);
    final edited = formatter.formatEditUpdate(old, value('2006-11-07', 5));
    expect(edited.text, '2006-11-07');
    expect(edited.selection.extentOffset, 5);
    expect(formatter.formatEditUpdate(old, value('20055-11-07')), old);
    expect(formatter.formatEditUpdate(old, value('abc')), old);
  });

  test('read official root value as captured in getemployee HAR', () {
    final record = <String,dynamic>{
      'dateOfStartWorking': '2005-11-07T00:00:00',
      'employmentRecord': {
        'employmentPositions': [{'initiateDate': '2005-11-07'}],
        'employmentStatuses': [{'initiateDate': '2026-10-04T00:00:00'}],
      },
    };
    expect(staffDate(record, StaffDateKind.appointment), '2005-11-07');
    expect(staffDate({'DateOfStartWorking':'2019-02-01'}, StaffDateKind.appointment), '2019-02-01');
  });
  test('null or missing official date never falls back to legacy values', () {
    for (final value in [null, '', '0001-01-01']) {
      final record = <String,dynamic>{
        'dateOfStartWorking': value, 'initiateDate': '2016-09-10',
        'employmentRecord': {'dateOfStartWorking': '2000-01-01'},
        'appointmentDate': '2001-01-01',
      };
      expect(staffDate(record, StaffDateKind.appointment), isNull);
    }
    expect(staffDate({'initiateDate':'2016-09-10'}, StaffDateKind.appointment), isNull);
  });
  test('write canonical DateOfStartWorking only, retain all other fields', () {
    final raw = <String,dynamic>{
      'id': 1, 'dateOfStartWorking':'2010-03-01',
      'initiateDate':'2015-06-01',
      'employmentRecord': {'employmentPositions':[{'initiateDate':'2011-06-02'}]},
      'address':{'town':''},
    };
    final payload = staffDatePayload(raw, StaffDateKind.appointment, '2010-04-02');
    expect(payload['DateOfStartWorking'], '2010-04-02');
    expect(payload.containsKey('dateOfStartWorking'), isFalse);
    expect(payload.containsKey('initiateDate'), isFalse);
    expect(payload['EmploymentRecord'], {
      'EmploymentPositions': [{'InitiateDate': '2011-06-02'}],
    });
    expect(payload['Address'], {'Town': ''});
    expect(raw['dateOfStartWorking'], '2010-03-01');
  });
  test('missing root can be filled without changing historical dates', () {
    final record = <String,dynamic>{'id':1,'initiateDate':'2010-01-01'};
    expect(staffDatePayload(record, StaffDateKind.appointment, '2011-01-01'),
      {'Id':1,'DateOfStartWorking':'2011-01-01'});
  });
  test('distinguish absent, empty and invalid appointment', () {
    expect(staffAppointmentReadState({}), contains('غائب'));
    expect(staffAppointmentReadState({'initiateDate':'2010-01-01'}), contains('InitiateDate'));
    expect(staffAppointmentReadState({'dateOfStartWorking':null}), 'غير مسجل');
    expect(staffAppointmentReadState({'dateOfStartWorking':'unexpected'}), contains('غير معروفة'));
  });
  test('GET read-only fields excluded and existing nested position date unchanged', () {
    final record = <String,dynamic>{
      'id':1,'isTeacher':true,'name':'test','user':{'id':99},
      'createdAt':'2026-10-04','dateOfStartWorking':null,
      'employmentRecord': {
        'id':2,'currentBelongToEntityId':5,'currentBelongToEntity':{'id':5},
        'employmentPositions':[{'id':3,'position':'teacher','initiateDate':'2010-01-01'}],
        'employmentStatuses':[{'id':4,'statusType':'active','reason':null}],
      },
    };
    final payload = staffDatePayload(record, StaffDateKind.appointment, '2005-11-07');
    expect(payload, {
      'Id':1,'IsTeacher':true,'Name':'test','DateOfStartWorking':'2005-11-07',
      'EmploymentRecord':{
        'CurrentBelongToEntityId':5,
        'EmploymentPositions':[{'Position':'teacher','InitiateDate':'2010-01-01'}],
        'EmploymentStatuses':[{'StatusType':'active','Reason':null}],
      },
    });
    expect(record['dateOfStartWorking'], isNull);
  });
  test('invalid calendar date is rejected', () {
    expect(validStaffDate('2025-02-29'), isNull);
    expect(validStaffDate('2024-02-29T00:00:00'), '2024-02-29');
  });
}
