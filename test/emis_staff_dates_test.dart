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

  test('read root initiateDate from current GET, not historical status dates', () {
    final record = <String,dynamic>{
      'initiateDate': '2005-11-07T00:00:00',
      'dateOfStartWorking': '2010-01-01',
      'employmentStatuses': [{'initiateDate': '2026-10-04T00:00:00'}],
    };
    expect(staffDate(record, StaffDateKind.appointment), '2005-11-07');
    expect(staffDate({'InitiateDate':'2019-02-01'}, StaffDateKind.appointment), '2019-02-01');
  });
  test('missing and invalid root dates never use obsolete or historical dates', () {
    for (final value in [null, '', '0001-01-01']) {
      expect(staffDate({'initiateDate':value,'dateOfStartWorking':'2016-09-10',
        'employmentStatuses':[{'initiateDate':'2000-01-01'}]}, StaffDateKind.appointment), isNull);
    }
    expect(staffDate({'dateOfStartWorking':'2016-09-10'}, StaffDateKind.appointment), isNull);
    expect(staffAppointmentReadState({}), contains('غائب'));
    expect(staffAppointmentReadState({'initiateDate':null}), 'غير مسجل');
    expect(staffAppointmentReadState({'initiateDate':'unexpected'}), contains('غير معروفة'));
  });
  test('PUT matches observed root fields and strips obsolete history and metadata', () {
    final raw = <String,dynamic>{
      'id':1,'isTeacher':true,'name':'test','user':{'id':99},
      'createdAt':'2026-10-04','dateOfStartWorking':'2010-01-01',
      'initiateDate':'2015-06-01','employmentStage':null,'status':1,
      'isCurrentlyActive':true,'currentPosition':'مدرس',
      'currentEmploymentPosition':'مدرس اقدم اول','currentBelongToEntityId':5,
      'employmentStatuses':[{'id':4,'statusType':'مستمر',
        'initiateDate':'2026-10-04','reason':null,'currentBelongToEntityId':5}],
      'employmentPositions':[{'position':'teacher','initiateDate':'2010-01-01'}],
      'address':{'town':''},
    };
    final payload = staffDatePayload(raw, StaffDateKind.appointment, '2005-11-07');
    expect(payload, {
      'Id':1,'IsTeacher':true,'Name':'test','InitiateDate':'2005-11-07',
      'EmploymentStage':null,'Status':1,'IsCurrentlyActive':true,
      'CurrentPosition':'مدرس','CurrentEmploymentPosition':'مدرس اقدم اول',
      'CurrentBelongToEntityId':5,'EmploymentStatuses':[
        {'StatusType':'مستمر','Reason':null,'CurrentBelongToEntityId':5}],
      'Address':{'Town':''},
    });
    expect(raw['initiateDate'], '2015-06-01');
  });
  test('nested legacy employment properties become root properties', () {
    final payload = staffDatePayload({'id':1,'employmentRecord':{
      'employmentStatuses':[{'statusType':'مستمر','initiateDate':'2020-01-01'}],
      'currentBelongToEntityId':5,'currentPosition':'مدرس',
    }}, StaffDateKind.appointment, '2011-01-01');
    expect(payload, {'Id':1,'InitiateDate':'2011-01-01',
      'EmploymentStatuses':[{'StatusType':'مستمر'}],
      'CurrentBelongToEntityId':5,'CurrentPosition':'مدرس'});
  });
  test('unrelated edit retains appointment and does not conflate record status', () {
    final payload = staffUpdatePayload({'initiateDate':'2010-03-15T00:00:00',
      'status':2,'isCurrentlyActive':true,'employmentStatuses':[{'statusType':'مستمر'}]});
    expect(payload['InitiateDate'], '2010-03-15');
    expect(payload['Status'], 2);
    expect(payload['IsCurrentlyActive'], true);
    expect(payload['EmploymentStatuses'], [{'StatusType':'مستمر'}]);
  });
  test('validation errors report field names but not private response contents', () {
    final message = staffSaveError(400, '{"errors":{"InitiateDate":["private"]}}');
    expect(message, contains('InitiateDate'));
    expect(message, isNot(contains('private')));
    expect(staffSaveError(400, '<html>private</html>'), isNot(contains('private')));
  });
  test('invalid calendar date is rejected', () {
    expect(validStaffDate('2025-02-29'), isNull);
    expect(validStaffDate('2024-02-29T00:00:00'), '2024-02-29');
  });
}
