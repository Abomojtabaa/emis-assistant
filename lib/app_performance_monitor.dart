import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter/scheduler.dart';

/// Lightweight debug-only frame diagnostics.
///
/// This monitor has no release-mode runtime cost and does not alter rendering.
/// It reports frames whose complete build-to-raster span exceeds one 60 Hz
/// frame budget, helping identify jank on real devices during profiling.
class EmisPerformanceMonitor {
  EmisPerformanceMonitor._();

  static bool _started = false;

  static void start() {
    if (_started || !kDebugMode) return;
    _started = true;
    SchedulerBinding.instance.addTimingsCallback(_onFrameTimings);
  }

  static void _onFrameTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      final total = timing.totalSpan;
      if (total <= const Duration(milliseconds: 16)) continue;

      debugPrint(
        '[EMIS_PERF] slow_frame '
        'totalMs=${total.inMicroseconds / 1000.0} '
        'buildMs=${timing.buildDuration.inMicroseconds / 1000.0} '
        'rasterMs=${timing.rasterDuration.inMicroseconds / 1000.0}',
      );
    }
  }
}
