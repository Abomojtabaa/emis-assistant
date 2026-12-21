import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import '../lib/emis_batch_control.dart';

void main() {
  test('paused batch schedules no work until resumed', () async {
    final control = EmisBatchControl()..pause();
    final seen = <int>[];
    final future = runEmisBatch(count: 3, concurrency: 2,
      cancelled: () => false, control: control, pace: Duration.zero,
      onProgress: (_, __) {}, task: (i) async { seen.add(i); });
    await Future<void>.delayed(Duration.zero);
    expect(seen, isEmpty);
    control.resume();
    await future;
    expect(seen.toSet(), {0, 1, 2});
  });
  test('cancel while paused releases workers without dispatching tasks', () async {
    final control = EmisBatchControl()..pause();
    final future = runEmisBatch(count: 10, cancelled: () => false,
      control: control, onProgress: (_, __) {},
      task: (_) async { fail('Cancelled task was dispatched'); });
    control.cancel();
    await future;
  });
  test('bounds concurrency and visits each index exactly once', () async {
    var active = 0, peak = 0;
    final seen = <int>[];
    final progress = <int>[];
    await runEmisBatch(count: 10, concurrency: 3, pace: Duration.zero,
      cancelled: () => false, onProgress: (n, total) {
        expect(total, 10); progress.add(n);
      },
      task: (i) async {
        active++;
        if (active > peak) peak = active;
        await Future<void>.delayed(Duration.zero);
        seen.add(i);
        active--;
      });
    expect(peak, 3);
    expect(seen.toSet().length, 10);
    expect(progress, List.generate(10, (i) => i + 1));
  });
  test('cancel waits for already-started request without scheduling another', () async {
    final control = EmisBatchControl();
    final entered = Completer<void>();
    final release = Completer<void>();
    final seen = <int>[];
    final future = runEmisBatch(count: 5, concurrency: 1, pace: Duration.zero,
      control: control, cancelled: () => false, onProgress: (_, __) {},
      task: (i) async { seen.add(i); entered.complete(); await release.future; });
    await entered.future;
    control.cancel();
    release.complete();
    await future;
    expect(seen, [0]);
  });
}
