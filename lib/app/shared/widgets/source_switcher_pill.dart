import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_theme.dart';
import '../../modules/root/root_controller.dart';

/// 多源无缝切换胶囊条，带平滑滑动指示器、PageView 实时跟手联动与触觉反馈。
class SourceSwitcherPill extends StatelessWidget {
  const SourceSwitcherPill({
    super.key,
    required this.platforms,
    required this.activePlatform,
    required this.onSelected,
    this.pageController,
  });

  final List<AppPlatform> platforms;
  final AppPlatform activePlatform;
  final ValueChanged<AppPlatform> onSelected;
  final PageController? pageController;

  @override
  Widget build(BuildContext context) {
    if (platforms.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final textSub = context.cTextSub;
    final activeIndex =
        platforms.indexOf(activePlatform).clamp(0, platforms.length - 1);
    final maxPage = (platforms.length - 1).toDouble();

    final indicator = Container(
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(
          color: scheme.primary.withValues(alpha: 0.45),
          width: 0.9,
        ),
      ),
    );

    Widget buildLabelRow(double itemWidth, double currentPage) {
      return Row(
        children: List<Widget>.generate(platforms.length, (index) {
          final platform = platforms[index];
          final t = (1.0 - (currentPage - index).abs()).clamp(0.0, 1.0);
          final color = Color.lerp(textSub, scheme.primary, t) ?? textSub;
          final fontWeight =
              FontWeight.lerp(FontWeight.w500, FontWeight.w700, t) ??
                  FontWeight.w500;

          return SizedBox(
            width: itemWidth,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (platform == activePlatform) return;
                HapticFeedback.selectionClick();
                onSelected(platform);
              },
              child: Center(
                child: Text(
                  platform.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: fontWeight,
                    color: color,
                  ),
                ),
              ),
            ),
          );
        }),
      );
    }

    return Container(
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: context.cCardBorder, width: 0.8),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (!constraints.hasBoundedWidth ||
              !constraints.maxWidth.isFinite ||
              constraints.maxWidth <= 0) {
            return const SizedBox.shrink();
          }
          final itemWidth = constraints.maxWidth / platforms.length;
          if (!itemWidth.isFinite || itemWidth <= 0) {
            return const SizedBox.shrink();
          }

          if (pageController != null) {
            final ctrl = pageController!;
            return AnimatedBuilder(
              animation: ctrl,
              child: indicator,
              builder: (context, pillChild) {
                final canReadPage = ctrl.hasClients &&
                    ctrl.positions.length == 1 &&
                    ctrl.position.hasContentDimensions;
                final rawPage = canReadPage
                    ? (ctrl.page ?? activeIndex.toDouble())
                    : activeIndex.toDouble();
                final page = (rawPage.isFinite
                        ? rawPage
                        : activeIndex.toDouble())
                    .clamp(0.0, maxPage)
                    .toDouble();

                return Stack(
                  children: [
                    Positioned(
                      left: page * itemWidth,
                      top: 0,
                      bottom: 0,
                      width: itemWidth,
                      child: pillChild!,
                    ),
                    buildLabelRow(itemWidth, page),
                  ],
                );
              },
            );
          }

          return Stack(
            children: [
              AnimatedPositioned(
                duration: AppMotion.normal,
                curve: AppMotion.curve,
                left: activeIndex * itemWidth,
                top: 0,
                bottom: 0,
                width: itemWidth,
                child: indicator,
              ),
              buildLabelRow(itemWidth, activeIndex.toDouble()),
            ],
          );
        },
      ),
    );
  }
}
