import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// القالب الثالث: تصميم الموجات الزرقاء والأبيض، مع شعار المدرسة بدلاً من الشارة.
class AppreciationWaveCertificateCard extends StatelessWidget {
  final String studentName;
  final String reason;
  final String principalName;
  final String date;
  final ImageProvider? schoolLogo;
  final ImageProvider? signature;

  const AppreciationWaveCertificateCard({
    super.key,
    required this.studentName,
    required this.reason,
    required this.principalName,
    required this.date,
    this.schoolLogo,
    this.signature,
  });

  static const double cardWidth = 640;
  static const double cardHeight = 452;
  static const Color blue = Color(0xFF416FC4);
  static const Color deepBlue = Color(0xFF174E9B);
  static const Color ink = Color(0xFF111111);

  TextStyle _arabic(double size, {FontWeight weight = FontWeight.w600, Color color = ink}) =>
      GoogleFonts.tajawal(fontSize: size, fontWeight: weight, color: color);

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: SizedBox(
        width: cardWidth,
        height: cardHeight,
        child: ClipRect(
          child: Stack(
            children: [
              const Positioned.fill(child: CustomPaint(painter: _WaveCertificatePainter())),
              // موضع الشارة في المرجع مخصص هنا لشعار المدرسة المرفوع من المستخدم.
              Positioned(
                left: 44,
                top: 34,
                child: Container(
                  width: 108,
                  height: 108,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(color: const Color(0xFF416FC4), width: 4),
                    boxShadow: [BoxShadow(color: Colors.black.withOpacity(.10), blurRadius: 8, offset: const Offset(0, 3))],
                  ),
                  child: ClipOval(
                    child: schoolLogo == null
                        ? const Icon(Icons.school_rounded, color: blue, size: 54)
                        : Image(image: schoolLogo as ImageProvider, fit: BoxFit.contain),
                  ),
                ),
              ),
              Positioned(
                right: 48,
                top: 43,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.star_outline_rounded, size: 31, color: blue.withOpacity(.9)),
                    Icon(Icons.star_rounded, size: 58, color: blue.withOpacity(.9)),
                    Icon(Icons.star_outline_rounded, size: 31, color: blue.withOpacity(.9)),
                  ],
                ),
              ),
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(158, 22, 158, 20),
                  child: Column(
                    children: [
                      Text('شكر وتقدير', textAlign: TextAlign.center,
                        style: _arabic(42, weight: FontWeight.w900)),
                      const SizedBox(height: 1),
                      Text('Certification of Appreciation', textAlign: TextAlign.center,
                        textDirection: TextDirection.ltr,
                        style: GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.w500, color: ink)),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 22,
                        child: Row(children: [
                          Expanded(child: Container(height: 1.4, color: deepBlue)),
                          Container(
                            width: 27, height: 27,
                            decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white, border: Border.all(color: blue, width: 1.2)),
                            child: const Icon(Icons.star, color: blue, size: 17),
                          ),
                          Expanded(child: Container(height: 1.4, color: deepBlue)),
                        ]),
                      ),
                      const SizedBox(height: 18),
                      Text('شكراً لك على عطائك', textAlign: TextAlign.center,
                        style: _arabic(23, weight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      Text('إلى الطالب/ة', textAlign: TextAlign.center,
                        style: _arabic(22, weight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      SizedBox(
                        width: double.infinity,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            studentName,
                            textAlign: TextAlign.center,
                            softWrap: false,
                            overflow: TextOverflow.visible,
                            style: _arabic(36, weight: FontWeight.w900),
                          ),
                        ),
                      ),
                      const SizedBox(height: 9),
                      Expanded(
                        child: Center(
                          child: Text(
                            reason.trim().isEmpty
                                ? 'نُقدم بخالص الشكر والتقدير لجهودكم المتميزة،\nونثمن عطاءكم ومساهمتكم القيّمة.'
                                : reason,
                            textAlign: TextAlign.center,
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style: _arabic(19, weight: FontWeight.w600),
                          ),
                        ),
                      ),
                      Text('مدير المدرسة', style: _arabic(15, weight: FontWeight.w700, color: const Color(0xFF27364D))),
                      SizedBox(
                        width: double.infinity,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(principalName.isEmpty ? ' ' : principalName,
                            style: _arabic(15, weight: FontWeight.w700, color: const Color(0xFF27364D))),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(date, style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w600, color: const Color(0xFF27364D))),
                      SizedBox(
                        height: 54,
                        child: signature == null
                            ? const SizedBox.shrink()
                            : Image(image: signature as ImageProvider, fit: BoxFit.contain),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WaveCertificatePainter extends CustomPainter {
  const _WaveCertificatePainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(Colors.white, BlendMode.src);
    final pale = Paint()..color = const Color(0xFFF1F1F1);
    final lightBlue = Paint()..color = const Color(0xFF4A78CE);
    final darkBlue = Paint()..color = const Color(0xFF34578E);

    final paleWave = Path()
      ..moveTo(0, size.height * .76)
      ..cubicTo(size.width * .17, size.height * 1.04, size.width * .36, size.height * .98, size.width * .55, size.height * .88)
      ..cubicTo(size.width * .76, size.height * .77, size.width * .88, size.height * .66, size.width, size.height * .55)
      ..lineTo(size.width, size.height * .70)
      ..cubicTo(size.width * .78, size.height * .91, size.width * .56, size.height * 1.02, size.width * .34, size.height * 1.01)
      ..cubicTo(size.width * .18, size.height * 1.00, size.width * .07, size.height * .91, 0, size.height * .85)
      ..close();
    canvas.drawPath(paleWave, pale);

    final leftWave = Path()
      ..moveTo(0, size.height * .72)
      ..cubicTo(size.width * .16, size.height * .96, size.width * .31, size.height * 1.01, size.width * .49, size.height * .97)
      ..cubicTo(size.width * .68, size.height * .94, size.width * .82, size.height * .81, size.width, size.height * .62)
      ..lineTo(size.width, size.height * .76)
      ..cubicTo(size.width * .79, size.height * .95, size.width * .60, size.height * 1.04, size.width * .40, size.height * 1.04)
      ..cubicTo(size.width * .21, size.height * 1.04, size.width * .08, size.height * .95, 0, size.height * .86)
      ..close();
    canvas.drawPath(leftWave, lightBlue);

    final rightSweep = Path()
      ..moveTo(size.width, size.height * .30)
      ..cubicTo(size.width * .92, size.height * .48, size.width * .85, size.height * .65, size.width * .73, size.height * .79)
      ..cubicTo(size.width * .86, size.height * .71, size.width * .95, size.height * .64, size.width, size.height * .56)
      ..close();
    canvas.drawPath(rightSweep, lightBlue);

    final darkSweep = Path()
      ..moveTo(size.width, size.height * .61)
      ..cubicTo(size.width * .86, size.height * .78, size.width * .69, size.height * .86, size.width * .52, size.height * .91)
      ..cubicTo(size.width * .72, size.height * .89, size.width * .88, size.height * .83, size.width, size.height * .75)
      ..close();
    canvas.drawPath(darkSweep, darkBlue);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
