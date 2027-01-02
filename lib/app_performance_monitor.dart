import 'dart:async';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'emis_loading_log.dart';

/// Local, rate-limited responsiveness diagnostics. No student or session data.
class EmisPerformanceMonitor with WidgetsBindingObserver {
  EmisPerformanceMonitor._();
  static final _instance = EmisPerformanceMonitor._();
  static bool _started = false;
  final _clock = Stopwatch();
  Timer? _timer;
  int _lastTick = 0;
  int _lastReport = -60000;

  static void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(_instance);
    _instance._clock.start();
    if (WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      _instance._resume();
    }
    if (kDebugMode) SchedulerBinding.instance.addTimingsCallback(_onFrameTimings);
  }

  void _resume() {
    _timer?.cancel();
    _lastTick = _clock.elapsedMilliseconds;
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      final now = _clock.elapsedMilliseconds;
      final delay = now - _lastTick - 500;
      _lastTick = now;
      if (delay >= 1000 && now - _lastReport >= 60000) {
        _lastReport = now;
        unawaited(EmisLoadingLog.record('EMIS_PERF event_loop_delay_ms=$delay'));
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _resume();
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  static void _onFrameTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      if (timing.totalSpan <= const Duration(milliseconds: 50)) continue;
      debugPrint('[EMIS_PERF] slow_frame totalMs=${timing.totalSpan.inMilliseconds} '
          'buildMs=${timing.buildDuration.inMilliseconds} rasterMs=${timing.rasterDuration.inMilliseconds}');
    }
  }
}
