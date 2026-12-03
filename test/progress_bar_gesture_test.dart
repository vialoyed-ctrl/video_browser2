import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_browser/app/modules/player/widgets/frame_scrub_bar.dart';

void main() {
  testWidgets('small finger drift remains a single progress tap', (
    tester,
  ) async {
    final starts = <Duration>[];
    final updates = <Duration>[];
    final ends = <Duration>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              child: FrameScrubBar(
                progress: Duration.zero,
                total: const Duration(minutes: 2),
                onScrubStart: starts.add,
                onScrubUpdate: updates.add,
                onScrubEnd: ends.add,
              ),
            ),
          ),
        ),
      ),
    );
    final pointer = await tester.startGesture(
      tester.getCenter(find.byType(FrameScrubBar)),
    );
    await tester.pump();
    await pointer.moveBy(const Offset(2, 0));
    await tester.pump();
    await pointer.up();
    await tester.pump();
    expect(starts, hasLength(1));
    expect(
      updates,
      isEmpty,
      reason: 'Tap jitter must not start native scrubbing and pause playback',
    );
    expect(ends, [starts.single]);
  });

  testWidgets(
    'drag crossing touch slop previews before release and follows back',
    (tester) async {
      final updates = <Duration>[];
      final ends = <Duration>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: FrameScrubBar(
                  progress: Duration.zero,
                  total: const Duration(minutes: 2),
                  onScrubUpdate: updates.add,
                  onScrubEnd: ends.add,
                ),
              ),
            ),
          ),
        ),
      );
      final pointer = await tester.startGesture(
        tester.getCenter(find.byType(FrameScrubBar)),
      );
      await pointer.moveBy(const Offset(kTouchSlop + 2, 0));
      await tester.pump();
      expect(updates, hasLength(1));
      expect(ends, isEmpty);
      final first = updates.single;
      await pointer.moveBy(const Offset(-19, 0));
      await tester.pump();
      expect(updates, hasLength(2));
      expect(updates.last, lessThan(first));
      await pointer.up();
      await tester.pump();
      expect(ends, [updates.last]);
    },
  );
}
