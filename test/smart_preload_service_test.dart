import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:video_browser/app/services/smart_preload_service.dart';

void main() {
  test('P1 preempts P2 and enforces per-host concurrency <= 1', () async {
    final service = SmartPreloadService(
      staggerDelay: Duration.zero,
      useIdleScheduler: false,
      observeLifecycle: false,
    );
    addTearDown(service.disposeForTest);

    final started = <String>[];
    final gates = <String, Completer<void>>{};

    service.enqueue(
      SmartPreloadTask(
        key: 'hostA:p2',
        hostKey: 'hostA',
        priority: SmartPreloadPriority.background,
        epoch: 0,
        run: () {
          started.add('hostA:p2');
          return (gates['hostA:p2'] = Completer<void>()).future;
        },
      ),
    );
    service.enqueue(
      SmartPreloadTask(
        key: 'hostA:p1',
        hostKey: 'hostA',
        priority: SmartPreloadPriority.high,
        epoch: 0,
        run: () {
          started.add('hostA:p1');
          return (gates['hostA:p1'] = Completer<void>()).future;
        },
      ),
    );
    service.enqueue(
      SmartPreloadTask(
        key: 'hostB:p1',
        hostKey: 'hostB',
        priority: SmartPreloadPriority.high,
        epoch: 0,
        run: () {
          started.add('hostB:p1');
          return (gates['hostB:p1'] = Completer<void>()).future;
        },
      ),
    );

    await Future<void>.delayed(Duration.zero);
    // P1 tasks run first; hostA:p2 waits for P1 + hostA lock.
    expect(started, equals(<String>['hostA:p1', 'hostB:p1']));
    expect(service.activeCount, 2);

    gates['hostA:p1']!.complete();
    gates['hostB:p1']!.complete();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(started, equals(<String>['hostA:p1', 'hostB:p1', 'hostA:p2']));
    gates['hostA:p2']!.complete();
    await Future<void>.delayed(Duration.zero);
  });

  test('pause reasons halt dispatch until all reasons clear and TTL deduplicates', () async {
    var now = DateTime(2026, 12, 3, 1, 0);
    final service = SmartPreloadService(
      now: () => now,
      staggerDelay: Duration.zero,
      useIdleScheduler: false,
      observeLifecycle: false,
    );
    addTearDown(service.disposeForTest);

    var runs = 0;
    service.setPaused(true, 'playback');
    service.setPaused(true, 'scroll');

    service.enqueue(
      SmartPreloadTask(
        key: 'site91:home',
        hostKey: 'site91',
        priority: SmartPreloadPriority.high,
        epoch: 0,
        run: () async {
          runs++;
        },
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(runs, 0);

    service.setPaused(false, 'playback');
    await Future<void>.delayed(Duration.zero);
    expect(runs, 0, reason: 'still paused by scroll');

    service.setPaused(false, 'scroll');
    await Future<void>.delayed(Duration.zero);
    expect(runs, 1);

    // Within TTL -> skipped
    service.enqueue(
      SmartPreloadTask(
        key: 'site91:home',
        hostKey: 'site91',
        priority: SmartPreloadPriority.high,
        epoch: 0,
        run: () async {
          runs++;
        },
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(runs, 1);

    // After TTL -> runs again
    now = now.add(const Duration(minutes: 4));
    service.enqueue(
      SmartPreloadTask(
        key: 'site91:home',
        hostKey: 'site91',
        priority: SmartPreloadPriority.high,
        epoch: 0,
        run: () async {
          runs++;
        },
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(runs, 2);
  });

  test('site91 and pornhub tasks are enabled and not hardcoded skipped', () async {
    final service = SmartPreloadService(
      staggerDelay: Duration.zero,
      useIdleScheduler: false,
      observeLifecycle: false,
    );
    addTearDown(service.disposeForTest);

    final executed = <String>[];
    service.enqueue(
      SmartPreloadTask(
        key: 'site91:home',
        hostKey: 'site91',
        priority: SmartPreloadPriority.high,
        epoch: 0,
        run: () async => executed.add('site91'),
      ),
    );
    service.enqueue(
      SmartPreloadTask(
        key: 'pornhub:home',
        hostKey: 'pornhub',
        priority: SmartPreloadPriority.high,
        epoch: 0,
        run: () async => executed.add('pornhub'),
      ),
    );

    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(executed, containsAll(<String>['site91', 'pornhub']));
  });
}
