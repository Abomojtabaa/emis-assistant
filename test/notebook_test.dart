import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:iraq_emis/emis_webview_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('The direct official login can also return with a query or trailing slash', () {
    expect(NotebookPage.isLoginUrl(NotebookPage.login.url), isTrue);
    expect(NotebookPage.isLoginUrl('https://edustd.ur.gov.iq/login?ReturnUrl=%2Fstudentssch'), isTrue);
    expect(NotebookPage.isLoginUrl('https://edustd.ur.gov.iq/login/'), isTrue);
    expect(NotebookPage.isLoginUrl(NotebookPage.students.url), isFalse);
    expect(NotebookPage.isLoginUrl('http://edustd.ur.gov.iq/login'), isFalse);
    expect(NotebookPage.isLoginUrl('https://example.org/login'), isFalse);
  });

  test('A redirect alone never confirms authentication', () {
    for (final value in ['verify', 'login-page', 'waiting', '/', 'auth:/login']) {
      expect(NotebookPage.authenticatedProbe(value), isFalse);
    }
    expect(NotebookPage.authenticatedProbe('auth:/studentssch'), isTrue);
    expect(NotebookPage.authenticatedProbe('auth:/teachers'), isTrue);
    expect(NotebookPage.diagnosticEvents.contains('authenticated'), isTrue);
    expect(NotebookPage.diagnosticEvents.contains('001234'), isFalse);
  });

  test('Use the direct HTTPS login and upgrade only the official landing', () {
    expect(NotebookPage.login.url, 'https://edustd.ur.gov.iq/login');
    expect(NotebookPage.secureLanding('http://edustd.ur.gov.iq/').toString(),
        'https://edustd.ur.gov.iq/');
    expect(NotebookPage.secureLanding('http://edustd.ur.gov.iq/login?ReturnUrl=%2Fstudentssch').toString(),
        'https://edustd.ur.gov.iq/login?ReturnUrl=%2Fstudentssch');
    for (final url in [
      'http://edustd.ur.gov.iq/login?ReturnUrl=https%3A%2F%2Fexample.org',
      'http://edustd.ur.gov.iq/login?ReturnUrl=%2Fstudentssch&x=1',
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
    expect(NotebookScreen.gradeOf('السادس الابتدائي'), 6);
    expect(NotebookScreen.gradeOf('السادس الأدبي'), 6);
    expect(NotebookScreen.gradeOf('الثالث الصناعي'), 3);
    expect(NotebookScreen.gradeOf('الثالث الزراعي'), 3);
    expect(NotebookScreen.gradeOf('الثالث التجاري'), 3);
    expect(NotebookScreen.gradeOf('الخامس فنون جميلة'), 5);
    expect(NotebookScreen.gradeOf('المرحلة الخامسة', schoolName: 'معهد الفنون الجميلة'), 5);
    expect(NotebookScreen.gradeOf('الثالث الابتدائي'), 0);
    expect(NotebookScreen.gradeOf('الثاني متوسط'), 0);
  });

  test('Only registration fields leave the app, with birth year only', () {
    expect(NotebookScreen.studentRow({
      'name': ' أ ', 'fatherName': 'ب', 'grandFatherName': 'ج',
      'fathersGrandFatherName': 'د', 'motherName': 'هـ',
      'mothersFatherName': 'و', 'dateOfBirth': '2010-01-02',
      '_classRoomName': 'ز', 'id': 123, 'address': 'private',
    }, 'الثالث متوسط'), ['أ', 'ب', 'ج', 'د', 'هـ', 'و', '2010', 'الثالث متوسط', 'ز', '', '', '', '']);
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
