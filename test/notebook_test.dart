import 'package:flutter_test/flutter_test.dart';
import 'package:iraq_emis/emis_webview_screen.dart';

void main() {
  test('Notebook login returns to students and upgrades only the official landing', () {
    expect(Uri.parse(NotebookPage.login.url).queryParameters['ReturnUrl'], '/studentssch');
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
