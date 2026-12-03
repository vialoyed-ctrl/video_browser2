import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_browser/app/core/app_theme.dart';
import 'package:video_browser/app/modules/root/root_controller.dart';
import 'package:video_browser/app/shared/widgets/source_switcher_pill.dart';

void main() {
  testWidgets(
    'SourceSwitcherPill survives multi-attached PageController and orientation switch',
    (tester) async {
      final pageController = PageController(initialPage: 0);
      addTearDown(pageController.dispose);

      Widget buildApp({required bool mountTwoPageViews, required double width}) {
        return MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: Column(
                  children: [
                    SourceSwitcherPill(
                      platforms: AppPlatform.values,
                      activePlatform: AppPlatform.site91,
                      pageController: pageController,
                      onSelected: (_) {},
                    ),
                    Expanded(
                      child: PageView.builder(
                        controller: pageController,
                        itemCount: AppPlatform.values.length,
                        itemBuilder: (_, i) => Text('Page $i'),
                      ),
                    ),
                    if (mountTwoPageViews)
                      Expanded(
                        child: PageView.builder(
                          controller: pageController,
                          itemCount: AppPlatform.values.length,
                          itemBuilder: (_, i) => Text('Dup $i'),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      }

      // 1. Zero-width transition frame should not throw.
      await tester.pumpWidget(
        buildApp(mountTwoPageViews: false, width: 0),
      );
      expect(tester.takeException(), isNull);

      // 2. Portrait mount.
      await tester.pumpWidget(
        buildApp(mountTwoPageViews: false, width: 400),
      );
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.broken_image_outlined), findsNothing);

      // 3. Simulated transient dual-PageView attachment during wide<->narrow reparenting.
      await tester.pumpWidget(
        buildApp(mountTwoPageViews: true, width: 800),
      );
      expect(pageController.positions.length, 2);
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.broken_image_outlined), findsNothing);

      // 4. Return to portrait single PageView after Player pop.
      await tester.pumpWidget(
        buildApp(mountTwoPageViews: false, width: 400),
      );
      expect(pageController.positions.length, 1);
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
    },
  );
}
