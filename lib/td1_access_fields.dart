/// Strict TD1 access-field parser. Never guess or try multiple OCR corrections.
/// Only checksummed access fields leave the parser.
class Td1AccessFields {
  const Td1AccessFields(this.document, this.birth, this.expiry);
  final String document;
  final String birth;
  final String expiry;

  static int _digit(String value) {
    const weights = [7, 3, 1];
    var sum = 0;
    for (var i = 0; i < value.length; i++) {
      final code = value.codeUnitAt(i);
      final v = code == 60
          ? 0
          : code >= 48 && code <= 57
              ? code - 48
              : code >= 65 && code <= 90
                  ? code - 55
                  : -1;
      if (v < 0) return -1;
      sum += v * weights[i % 3];
    }
    return sum % 10;
  }

  static bool _check(String value, String digit) =>
      int.tryParse(digit) == _digit(value);

  static bool _date(String value) {
    if (!RegExp(r'^[0-9]{6}$').hasMatch(value)) return false;
    final year = 2000 + int.parse(value.substring(0, 2));
    final month = int.parse(value.substring(2, 4));
    final day = int.parse(value.substring(4, 6));
    if (month < 1 || month > 12 || day < 1 || day > 31) return false;
    final date = DateTime.utc(year, month, day);
    return date.month == month && date.day == day;
  }

  static Td1AccessFields? parse(String text) {
    final lines = text.toUpperCase().split(RegExp(r'[\r\n]+')).map((line) {
      return line.replaceAll(RegExp(r'\s+'), '')
          .replaceAll('‹', '<').replaceAll('〈', '<').replaceAll('＜', '<')
          .replaceAll('«', '<<');
    }).where((line) => line.isNotEmpty).toList();

    Td1AccessFields? found;
    for (var i = 0; i + 1 < lines.length; i++) {
      final a = lines[i];
      final b = lines[i + 1];
      // Accept standard Iraqi TD1 documents with a nine-character document number.
      // Require complete rows; a partial/ambiguous OCR result needs another capture.
      if (a.length != 30 || b.length != 30 ||
          !RegExp(r'^I[A-Z<]IRQ[A-Z0-9<]{25}$').hasMatch(a) ||
          !RegExp(r'^[0-9]{7}[MFX<][0-9]{7}[A-Z<]{3}[A-Z0-9<]{11}[0-9]$').hasMatch(b)) {
        continue;
      }
      final doc = a.substring(5, 14);
      final birth = b.substring(0, 6);
      final expiry = b.substring(8, 14);
      final composite = a.substring(5, 30) + b.substring(0, 7) +
          b.substring(8, 15) + b.substring(18, 29);
      if (!_check(doc, a[14]) || !_check(birth, b[6]) ||
          !_check(expiry, b[14]) || !_check(composite, b[29]) ||
          !_date(birth) || !_date(expiry) || !RegExp(r'[A-Z0-9]').hasMatch(doc)) {
        continue;
      }
      if (found != null && (found.document != doc ||
          found.birth != birth || found.expiry != expiry)) {
        return null;
      }
      found = Td1AccessFields(doc, birth, expiry);
    }
    return found;
  }
}
