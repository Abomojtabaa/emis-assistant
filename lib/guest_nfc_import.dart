import 'emis_page_design.dart';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'national_id_form_import.dart';
import 'national_id_nfc_test_screen.dart';

/// Guest-only selection. Simulation never calls Android NFC or an EMIS API.
class GuestNfcResult {
  const GuestNfcResult({this.identity, this.father, required this.simulated});
  final NationalIdFormImport? identity;
  final FatherNationalIdImport? father;
  final bool simulated;

  static Map<String, String> sampleFields(String kind, bool female) {
    final student = kind == 'student';
    return {
      'name': female ? 'نور التجريبية' : 'أحمد التجريبي',
      'fatherName': 'محمد',
      'grandFatherName': 'حسن',
      'surName': 'مثال',
      'motherName': 'مريم',
      'mothersFatherName': 'عبد الله',
      'nationalId': student ? (female ? '000000000002' : '000000000001')
          : kind == 'teacher' ? (female ? '000000000004' : '000000000003')
          : (female ? '000000000006' : '000000000005'),
      'gender': female ? 'FEMALE' : 'MALE',
      'dateOfBirth': student ? '2014-05-11' : '1985-05-11',
      'nationality': 'IRQ',
      'homeTown': 'مدينة افتراضية',
    };
  }
}

Future<Uint8List> _samplePortrait(bool female) async {
  // Draw a fictional icon, not a photo of a real person.
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(const Rect.fromLTWH(0, 0, 240, 280),
    Paint()..color = const Color(0xFFE2E8F0));
  final color = female ? const Color(0xFF7C3AED) : const Color(0xFF2563EB);
  canvas.drawCircle(const Offset(120, 88), 43, Paint()..color = color);
  canvas.drawRRect(RRect.fromRectAndRadius(
    const Rect.fromLTWH(44, 144, 152, 104), const Radius.circular(48)),
    Paint()..color = color);
  final picture = recorder.endRecording();
  final image = await picture.toImage(240, 280);
  try {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) throw StateError('sample image unavailable');
    return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

Future<GuestNfcResult?> openGuestNfc(BuildContext context, {
  required String kind, bool father = false,
  String fatherName = '', String grandfatherName = '',
}) async {
  final mode = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(father ? 'قراءة هوية الأب — وضع الضيف' : 'قراءة البطاقة — وضع الضيف'),
      content: const Text('تتيح المحاكاة تجربة التعبئة دون بطاقة أو كاميرا أو NFC. جميع بيانات المحاكاة افتراضية. في القراءة الفعلية تُقرأ البطاقة محلياً، وقد تحفظ بياناتها وصورتها على هذا الجهاز عند حفظ السجل التجريبي. لا تُرسل إلى EMIS. استخدم بطاقة مصرحاً لك بقراءتها فقط؛ يوصى للمراجعين بالمحاكاة.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        if (Platform.isAndroid)
          OutlinedButton(onPressed: () => Navigator.pop(ctx, 'real'),
            child: const Text('قراءة فعلية')),
        FilledButton(onPressed: () => Navigator.pop(ctx, 'sample'),
          child: const Text('محاكاة ببيانات افتراضية')),
      ],
    ),
  );
  if (!context.mounted || mode == null) return null;
  if (mode == 'real') {
    if (father) {
      final result = await Navigator.of(context).push<FatherNationalIdImport>(
        MaterialPageRoute(builder: (_) => NationalIdNfcTestScreen(
          forImport: true, forFather: true, guestLocalOnly: true, studentFatherName: fatherName,
          studentGrandfatherName: grandfatherName)),
      );
      return result == null ? null : GuestNfcResult(father: result, simulated: false);
    }
    final result = await Navigator.of(context).push<NationalIdFormImport>(
      MaterialPageRoute(builder: (_) => const NationalIdNfcTestScreen(forImport: true, guestLocalOnly: true)),
    );
    return result == null ? null : GuestNfcResult(identity: result, simulated: false);
  }
  return Navigator.of(context).push<GuestNfcResult>(
    MaterialPageRoute(builder: (_) => _GuestNfcSimulation(kind: kind, father: father)),
  );
}

class _GuestNfcSimulation extends StatefulWidget {
  const _GuestNfcSimulation({required this.kind, required this.father});
  final String kind;
  final bool father;
  @override
  State<_GuestNfcSimulation> createState() => _GuestNfcSimulationState();
}
class _GuestNfcSimulationState extends State<_GuestNfcSimulation> {
  bool _female = false;
  bool _running = false;
  double _progress = 0;

  Future<void> _run() async {
    if (_running) return;
    setState(() => _running = true);
    try {
      for (int i = 1; i <= 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (!mounted) return;
        setState(() => _progress = i / 10);
      }
      final GuestNfcResult result;
      if (widget.father) {
        result = const GuestNfcResult(
          father: FatherNationalIdImport('000000000007', 'علي'), simulated: true);
      } else {
        final portrait = await _samplePortrait(_female);
        result = GuestNfcResult(
          identity: NationalIdFormImport(GuestNfcResult.sampleFields(widget.kind, _female), portrait),
          simulated: true);
      }
      if (mounted) Navigator.pop(context, result);
    } catch (_) {
      if (mounted) setState(() { _running = false; _progress = 0; });
    }
  }

  @override
  Widget build(BuildContext context) => EmisPageScaffold(
    appBar: EmisPageAppBar(icon: Icons.nfc_rounded, title: const Text('محاكاة NFC — ليست قراءة فعلية')),
    body: Center(child: Padding(padding: const EdgeInsets.all(24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.science_outlined, size: 72),
        const SizedBox(height: 16),
        const Text('بطاقة افتراضية للاختبار فقط؛ لا تُستخدم الكاميرا أو شريحة NFC.'),
        if (!widget.father)
          SwitchListTile(title: const Text('تجربة بيانات أنثى'), value: _female,
            onChanged: _running ? null : (v) => setState(() => _female = v)),
        if (_running) ...[
          Text('${(_progress * 100).round()}% — تقدم المحاكاة'),
          LinearProgressIndicator(value: _progress),
        ] else FilledButton(onPressed: _run, child: const Text('بدء المحاكاة')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
      ]),
    )),
  );
}
