import 'emis_performance_engine.dart';
import 'dart:async';
import 'dart:math' as math;

/// In-memory cooperative control. Pausing or cancelling never aborts an
/// already dispatched write: its result is still checked before proceeding.
class EmisBatchControl {
  bool _cancelled = false;
  Completer<void>? _pause;
  bool get cancelled => _cancelled;
  bool get paused => _pause != null;
  void pause() {
    if (!_cancelled) _pause ??= Completer<void>();
  }
  void resume() {
    final current = _pause;
    _pause = null;
    current?.complete();
  }
  void cancel() {
    _cancelled = true;
    resume();
  }
  Future<bool> checkpoint({bool Function()? externalCancel}) async {
    while (paused && !_cancelled && !(externalCancel?.call() ?? false)) {
      await Future.any<void>([_pause!.future,
        Future<void>.delayed(const Duration(milliseconds: 200))]);
    }
    return !_cancelled && !(externalCancel?.call() ?? false);
  }
}

/// Bounded read-only workers; caller owns failure classification and any
/// verification. The order of results can be preserved using the index.
Future<void> runEmisBatch({
  required int count,
  required Future<void> Function(int index) task,
  required bool Function() cancelled,
  required void Function(int completed, int total) onProgress,
  int concurrency = 3,
  Duration pace = const Duration(milliseconds: 100),
  EmisBatchControl? control,
}) async {
  if (count < 0 || concurrency < 1) throw ArgumentError('Invalid batch size');
  var next = 0, done = 0;
  Object? failure;
  StackTrace? failureStack;
  Future<void> worker() async {
    while (!cancelled() && failure == null) {
      if (control != null &&
          !await control.checkpoint(externalCancel: cancelled)) return;
      if (cancelled() || failure != null || next >= count) return;
      final index = next++;
      try {
        await task(index);
      } catch (error, stack) {
        failure ??= error;
        failureStack ??= stack;
        return;
      }
      if (cancelled() || (control?.cancelled ?? false)) return;
      onProgress(++done, count);
      if (pace > Duration.zero) {
        await Future<void>.delayed(pace);
      } else {
        await EmisPerformanceEngine.yieldToUi();
      }
    }
  }
  await Future.wait(List.generate(math.min(count, concurrency.clamp(1, 5).toInt()), (_) => worker()));
  final error = failure;
  if (error != null) Error.throwWithStackTrace(error, failureStack!);
}

/// A mutation job owns its fresh read, one-time write and verification.
/// The scheduler never replays a task. In-flight writes finish before it
/// returns, including when cancellation prevents further scheduling.
Future<void> runEmisMutationBatch({
  required int count,
  required Future<void> Function(int index) task,
  required bool Function() cancelled,
  required void Function(int completed, int total) onProgress,
  int concurrency = 1,
  Duration pace = const Duration(milliseconds: 100),
  EmisBatchControl? control,
}) => runEmisBatch(count: count, task: task, cancelled: cancelled,
    onProgress: onProgress, concurrency: concurrency, pace: pace, control: control);

/// Ordered bounded read-only mapping; never return a partial document.
Future<List<T>> readEmisBatch<T>({
  required int count,
  required Future<T> Function(int index) read,
  required bool Function() cancelled,
  required void Function(int completed, int total) onProgress,
  int concurrency = 3,
  Duration pace = Duration.zero,
  EmisBatchControl? control,
}) async {
  if (count < 0) throw ArgumentError('Invalid batch size');
  final values = List<T?>.filled(count, null);
  final completed = List<bool>.filled(count, false);
  await runEmisBatch(count: count, task: (index) async {
    values[index] = await read(index);
    completed[index] = true;
  }, cancelled: cancelled, onProgress: onProgress, concurrency: concurrency,
    pace: pace, control: control);
  if (cancelled() || (control?.cancelled ?? false) || completed.any((v) => !v)) {
    throw StateError('لم يكتمل استيراد التفاصيل');
  }
  return values.cast<T>();
}

