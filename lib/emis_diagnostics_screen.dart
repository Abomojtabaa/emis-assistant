import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'emis_api_client.dart';
import 'emis_data_engine.dart';

/// Local-only metadata. No account, token, URL, response body or record ID.
class EmisDiagnosticsScreen extends StatefulWidget {
  const EmisDiagnosticsScreen({super.key});
  @override
  State<EmisDiagnosticsScreen> createState() => _EmisDiagnosticsScreenState();
}

class _EmisDiagnosticsScreenState extends State<EmisDiagnosticsScreen> {
  String _version = '—';
  @override
  void initState() {
    super.initState();
    _loadVersion();
  }
  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) setState(() => _version = info.version);
    } catch (_) {}
  }
  @override
  Widget build(BuildContext context) {
    final data = EmisApiClient.shared.diagnostics;
    final rows = <String, String>{
      'إصدار التطبيق': _version,
      'طلبات المحرك الموحد': '${data['requests']}',
      'طلبات مكررة تم دمجها': '${data['coalesced']}',
      'إعادات المحاولة': '${data['retries']}',
      'اختبارات الجلسة': '${data['sessionChecks']}',
      'تجديدات الجلسة الناجحة': '${data['sessionRefreshes']}',
      'تعذر تجديد الجلسة': '${data['sessionRefreshFailures']}',
      'قراءات إدارة الشعب المعزولة': '${data['classroomReads']}',
      'إعادات توجيه الشعب الآمنة': '${data['classroomRedirects']}',
      'إعادات توجيه الشعب المرفوضة': '${data['classroomBlockedRedirects']}',
      'طلبات واجهت أخطاء': '${data['failures']}',
      'إعادة استخدام بيانات القوائم': '${data['dataHits']}',
      'تحميل القوائم من الخادم': '${data['dataMisses']}',
      'دمج طلبات البيانات': '${data['dataMerged']}',
      'صلاحية القوائم (دقيقة)': '${EmisDataEngine.lifetime.inMinutes}',
      'صلاحية مؤشرات العرض (دقيقة)': '${EmisDataEngine.displayHintLifetime.inMinutes}',
      'مدخلات الذاكرة المؤقتة': '${data['cachedEntries']}',
      'مراجعة البيانات': '${data['dataRevision']}',
      'آخر حالة HTTP': '${data['lastStatus'] ?? '—'}',
      'زمن آخر طلب (مللي ثانية)': '${data['lastDurationMs'] ?? '—'}',
      'سياسة الاتصال للمحرك': 'HTTPS — نطاق EMIS فقط',
    };
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('تشخيص التطبيق'), actions: [
          IconButton(tooltip: 'تحديث', icon: const Icon(Icons.refresh),
              onPressed: () => setState(() {})),
        ]),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          const Text('إحصائيات محلية لطلبات HTTP عبر المحرك المركزي خلال الجلسة الحالية. لا تشمل اتصالات المتصفح المضمّن أو العمليات المحلية.'),
          const SizedBox(height: 12),
          for (final row in rows.entries)
            ListTile(title: Text(row.key), trailing: Text(row.value)),
          const SizedBox(height: 12),
          FilledButton.icon(icon: const Icon(Icons.copy),
            label: const Text('نسخ تقرير التشخيص'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(
                text: rows.entries.map((e) => '${e.key}: ${e.value}').join('\n')));
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('تم نسخ التقرير المحلي')));
            }),
        ]),
      ),
    );
  }
}
