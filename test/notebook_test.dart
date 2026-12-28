import 'package:flutter_test/flutter_test.dart';
import 'package:iraq_emis/emis_webview_screen.dart';

void main() {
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
}
