import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_browser/app/core/app_theme.dart';
import 'package:video_browser/app/shared/widgets/shimmer_skeleton.dart';

void main() {
  Future<void> pumpShimmerAtWidth(
    WidgetTester tester, {
    required double width,
    required int crossAxisCount,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(
          extensions: <ThemeExtension<dynamic>>[AppColorTokens.dark()],
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ShimmerVideoGrid(
              itemCount: 4,
              crossAxisCount: crossAxisCount,
            ),
          ),
        ),
      ),
    );

    Alignment? firstBegin;
    Alignment? midBegin;
    final alignmentsSeen = <Alignment>{};

    for (final step in const <int>[0, 350, 350, 700, 700, 700]) {
      if (step > 0) {
        await tester.pump(Duration(milliseconds: step));
      }
      final box = tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .firstWhere(
            (b) =>
                b.decoration is BoxDecoration &&
                (b.decoration as BoxDecoration).gradient is LinearGradient,
          );
      final gradient =
          (box.decoration as BoxDecoration).gradient! as LinearGradient;
      final begin = gradient.begin as Alignment;
      firstBegin ??= begin;
      if (step == 350 && midBegin == null) {
        midBegin = begin;
      }
      alignmentsSeen.add(begin);
    }

    expect(midBegin, isNotNull);
    expect(midBegin, isNot(equals(firstBegin)));
    expect(alignmentsSeen.length, greaterThanOrEqualTo(3));
    expect(tester.takeException(), isNull);
  }

  testWidgets('ShimmerVideoGrid loops continuously without overflow at 400px', (
    tester,
  ) async {
    await pumpShimmerAtWidth(tester, width: 400, crossAxisCount: 2);
  });

  testWidgets('ShimmerVideoGrid loops continuously without overflow at 900px', (
    tester,
  ) async {
    await pumpShimmerAtWidth(tester, width: 900, crossAxisCount: 4);
  });
}
