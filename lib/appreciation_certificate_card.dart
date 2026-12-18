import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// القالب الثاني لشهادة الشكر والتقدير (كحلي وذهبي).
class AppreciationCertificateCard extends StatelessWidget {
  final String schoolName, studentName, gradeAndSection, reason, principalName, date;
  final ImageProvider? schoolLogo, studentPhoto, principalSignature, schoolStamp;
  final GlobalKey? repaintKey;

  const AppreciationCertificateCard({
    super.key,
    required this.schoolName,
    required this.studentName,
    required this.gradeAndSection,
    required this.reason,
    required this.principalName,
    required this.date,
    this.schoolLogo,
    this.studentPhoto,
    this.principalSignature,
    this.schoolStamp,
    this.repaintKey,
  });

  static const navyDark = Color(0xFF0A1D3B);
  static const navyPrimary = Color(0xFF13315C);
  static const goldPrimary = Color(0xFFD4AF37);
  static const goldLight = Color(0xFFF3E5AB);
  static const bgLightBlue = Color(0xFFEAF2FA);
  static const bgSoftWhite = Color(0xFFF8FBFF);

  TextStyle _style({Color color = Colors.black87, double size = 13, FontWeight weight = FontWeight.w600}) =>
      GoogleFonts.tajawal(color: color, fontSize: size, fontWeight: weight);

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: RepaintBoundary(
        key: repaintKey,
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: Container(
            decoration: BoxDecoration(
              color: bgSoftWhite,
              borderRadius: BorderRadius.circular(18),
              boxShadow: [BoxShadow(color: navyDark.withOpacity(.16), blurRadius: 18, offset: const Offset(0, 8))],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Stack(
                children: [
                  const Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Colors.white, bgLightBlue, Color(0xFFF4F7FC)],
                    ),
                  ))),
                  Positioned.fill(child: CustomPaint(painter: CertificateFramePainter())),
                  Column(
                    children: [
                      Container(
                        height: 78,
                        padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 10),
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.centerRight,
                            end: Alignment.centerLeft,
                            colors: [navyDark, navyPrimary, Color(0xFF244B79)],
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 48,
                              height: 48,
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: goldPrimary, width: 1.5)),
                              child: ClipOval(
                                child: schoolLogo == null
                                    ? const Icon(Icons.school_rounded, color: navyPrimary, size: 27)
                                    : Image(image: schoolLogo as ImageProvider, fit: BoxFit.contain),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(schoolName, maxLines: 1, overflow: TextOverflow.ellipsis,
                                    style: _style(color: goldLight, size: 15, weight: FontWeight.w800)),
                                  Text('تقديراً للتميز والجهود المبذولة',
                                    style: _style(color: Colors.white70, size: 10.5, weight: FontWeight.w500)),
                                ],
                              ),
                            ),
                            const SizedBox(width: 14),
                            Text('شهادة شكر وتقدير',
                              style: _style(color: Colors.white, size: 23, weight: FontWeight.w900)),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(32, 17, 32, 13),
                          child: Row(
                            children: [
                              if (studentPhoto != null) ...[
                                Container(
                                  width: 112,
                                  height: 138,
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: goldPrimary, width: 1.6),
                                    boxShadow: [BoxShadow(color: navyDark.withOpacity(.10), blurRadius: 9, offset: const Offset(0, 3))],
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image(image: studentPhoto as ImageProvider, fit: BoxFit.cover),
                                  ),
                                ),
                                const SizedBox(width: 22),
                              ],
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text('تُمنح هذه الشهادة إلى الطالب',
                                      style: _style(color: const Color(0xFF64748B), size: 13, weight: FontWeight.w600)),
                                    const SizedBox(height: 7),
                                    SizedBox(
                                      width: double.infinity,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(studentName, textAlign: TextAlign.center,
                                          style: _style(color: navyDark, size: 27, weight: FontWeight.w900)),
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFE5EEF8),
                                        borderRadius: BorderRadius.circular(18),
                                      ),
                                      child: Text(gradeAndSection,
                                        style: _style(color: navyPrimary, size: 12, weight: FontWeight.w800)),
                                    ),
                                    const SizedBox(height: 13),
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withOpacity(.88),
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(color: goldPrimary.withOpacity(.5)),
                                      ),
                                      child: Text(reason.isEmpty ? 'تقديراً لجهوده وتميزه' : reason,
                                        textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis,
                                        style: _style(color: const Color(0xFF334155), size: 14, weight: FontWeight.w700)),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Container(
                        height: 72,
                        padding: const EdgeInsets.fromLTRB(38, 7, 38, 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEAF0F7),
                          border: Border(top: BorderSide(color: goldPrimary.withOpacity(.65), width: 1)),
                        ),
                        child: Row(
                          children: [
                            Expanded(child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SizedBox(height: 27, child: principalSignature == null
                                  ? const CustomPaint(size: Size(90, 25), painter: DefaultSignaturePainter())
                                  : Image(image: principalSignature as ImageProvider, fit: BoxFit.contain)),
                                SizedBox(
                                  width: double.infinity,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text('مدير المدرسة ${principalName.isEmpty ? '' : '/ $principalName'}',
                                      style: _style(color: navyDark, size: 10.5, weight: FontWeight.w800)),
                                  ),
                                ),
                              ],
                            )),
                            Expanded(child: Text('تاريخ التكريم: $date',
                              textAlign: TextAlign.center,
                              style: _style(color: navyPrimary, size: 11, weight: FontWeight.w700))),
                            Expanded(child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (schoolStamp != null)
                                  SizedBox(height: 48, child: Image(image: schoolStamp as ImageProvider, fit: BoxFit.contain))
                                else ...[
                                  const Icon(Icons.verified_rounded, color: goldPrimary, size: 24),
                                  Text('الختم الرسمي', style: _style(color: navyDark, size: 9.5, weight: FontWeight.w700)),
                                ],
                              ],
                            )),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class CertificateFramePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final outer = RRect.fromRectAndRadius(
      Rect.fromLTWH(5, 5, size.width - 10, size.height - 10),
      const Radius.circular(15),
    );
    canvas.drawRRect(outer, Paint()
      ..color = AppreciationCertificateCard.navyDark
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5);
    final inner = RRect.fromRectAndRadius(
      Rect.fromLTWH(12, 12, size.width - 24, size.height - 24),
      const Radius.circular(10),
    );
    canvas.drawRRect(inner, Paint()
      ..color = AppreciationCertificateCard.goldPrimary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3);

    final ornament = Paint()
      ..color = AppreciationCertificateCard.goldPrimary.withOpacity(.8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    for (final right in [false, true]) {
      for (final bottom in [false, true]) {
        canvas.save();
        canvas.translate(right ? size.width - 17 : 17, bottom ? size.height - 17 : 17);
        canvas.scale(right ? -1.0 : 1.0, bottom ? -1.0 : 1.0);
        final path = Path()
          ..moveTo(0, 28)
          ..quadraticBezierTo(0, 0, 28, 0)
          ..moveTo(5, 21)
          ..quadraticBezierTo(7, 7, 21, 5);
        canvas.drawPath(path, ornament);
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class DefaultSignaturePainter extends CustomPainter {
  const DefaultSignaturePainter();
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFF1A2A4A)..style = PaintingStyle.stroke..strokeWidth = 1.6..strokeCap = StrokeCap.round;
    final path = Path()
      ..moveTo(size.width * .15, size.height * .65)
      ..quadraticBezierTo(size.width * .35, size.height * .2, size.width * .5, size.height * .6)
      ..quadraticBezierTo(size.width * .65, size.height * .85, size.width * .85, size.height * .35)
      ..moveTo(size.width * .2, size.height * .8)..lineTo(size.width * .8, size.height * .72);
    canvas.drawPath(path, paint);
  }
  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
