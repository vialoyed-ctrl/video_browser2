import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_browser/app/core/app_theme.dart';
import 'package:video_browser/app/shared/widgets/shimmer_skeleton.dart';

void main() {
  for (final (width, columns) in [(400.0, 2), (900.0, 4)]) {
    testWidgets('static black loading covers fit at width $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(
            extensions: <ThemeExtension<dynamic>>[AppColorTokens.dark()],
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ShimmerVideoGrid(itemCount: 4, crossAxisCount: columns),
            ),
          ),
        ),
      );
      final blackCovers = find.byWidgetPredicate(
        (widget) => widget is ColoredBox && widget.color == Colors.black,
      );
      expect(blackCovers, findsNWidgets(4));
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 2));
      expect(blackCovers, findsNWidgets(4));
      expect(tester.takeException(), isNull);
    });
  }
}
