import 'package:iraq_emis/emis_api_client.dart';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iraq_emis/emis_webview_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Notebook form uses a fresh verification token and preserves leading zeros', () {
    const page = '<input name="_handler" type="hidden" value="LoginForm">'
        '<input type="hidden" name="__RequestVerificationToken" value="fresh">';
    final body = EmisApiClient.notebookForm(page, '0123', '001234');
    expect(body['Model.PSchCode'], '0123');
    expect(body['Model.Password'], '001234');
    expect(body['__RequestVerificationToken'], 'fresh');
    expect(() => EmisApiClient.notebookForm('', '0123', '001234'), throwsFormatException);
  });

  test('Use the direct HTTPS login and upgrade only the official landing', () {
    expect(NotebookPage.login.url, 'https://edustd.ur.gov.iq/login');
    expect(NotebookPage.secureLanding('http://edustd.ur.gov.iq/').toString(),
        'https://edustd.ur.gov.iq/');
    for (final url in [
      'http://edustd.ur.gov.iq/login',
      'http://edustd.ur.gov.iq.example.org/',
      'http://edustd.ur.gov.iq:8080/',
      'http://edustd.ur.gov.iq/?next=other',
      'http://user@edustd.ur.gov.iq/',
    ]) {
      expect(NotebookPage.secureLanding(url), isNull);
    }
  });

  test('Decode Android and WebView2 results without reading form fields', () {
    const response = {'value': '/login'};
    expect(NotebookPage.decodeResult(response), '/login');
    expect(NotebookPage.decodeResult(jsonEncode(response)), '/login');
    expect(NotebookPage.decodeResult(jsonEncode(jsonEncode(response))), '/login');
    expect(() => NotebookPage.decodeResult('null'), throwsFormatException);
    expect(() => NotebookPage.decodeResult(''), throwsFormatException);
    expect(() => NotebookPage.decodeResult({'value': 1}), throwsFormatException);
  });

  test('Opening the phone browser sends no URL, student data or session tokens', () async {
    const channel = MethodChannel('emis.notebook');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(await NotebookPage.openBrowser(), isTrue);
    expect(calls.single.method, 'openLogin');
    expect(calls.single.arguments, isNull);
    messenger.setMockMethodCallHandler(channel, (_) async => false);
    expect(await NotebookPage.openBrowser(), isFalse);
    messenger.setMockMethodCallHandler(channel, null);
    expect(await NotebookPage.openBrowser(), isFalse);
  });

  test('Notebook permits official HTTPS navigation only', () {
    for (final page in NotebookPage.values) {
      expect(NotebookPage.allows(page.url), isTrue);
    }
    for (final url in [
      'http://edustd.ur.gov.iq/login',
      'https://edustd.ur.gov.iq.example.org/studentssch',
      'https://edustd.ur.gov.iq@other.invalid/',
      'https://emis.moedu.gov.iq:8080/',
      'javascript:void(0)',
    ]) {
      expect(NotebookPage.allows(url), isFalse);
    }
  });
  test('Only supported notebook stages match the live catalog', () {
    expect(NotebookScreen.gradeOf('الصف الثالث المتوسط'), 3);
    expect(NotebookScreen.gradeOf('السادس الإعدادي العلمي'), 6);
    expect(NotebookScreen.gradeOf('السادس الابتدائي'), 0);
    expect(NotebookScreen.gradeOf('السادس الأدبي'), 0);
    expect(NotebookScreen.gradeOf('الثاني متوسط'), 0);
  });

  test('Only registration fields leave the app, with birth year only', () {
    expect(NotebookScreen.studentRow({
      'name': ' أ ', 'fatherName': 'ب', 'grandFatherName': 'ج',
      'fathersGrandFatherName': 'د', 'motherName': 'هـ',
      'mothersFatherName': 'و', 'dateOfBirth': '2010-01-02',
      '_classRoomName': 'ز', 'id': 123, 'address': 'private',
    }, 3), ['أ', 'ب', 'ج', 'د', 'هـ', 'و', '2010', 'الثالث متوسط', 'ز']);
  });
  test('Picker retains the actual school stage IDs and labels', () {
    final options = NotebookScreen.supportedStages([
      {'value': 15, 'displayName': 'الثالث المتوسط'},
      {'value': 18, 'displayName': 'الثالث الابتدائي'},
      {'value': 27, 'displayName': 'السادس العلمي'},
    ]);
    expect(options.map((item) => item['value']), [15, 27]);
    expect(options.last['displayName'], 'السادس العلمي');
    expect(NotebookScreen.supportedStages([]), isEmpty);
  });
}
