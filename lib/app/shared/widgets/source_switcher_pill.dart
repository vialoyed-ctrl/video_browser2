import 'package:flutter/material.dart';

import '../../modules/root/root_controller.dart';
import 'elastic_capsule_bar.dart';

/// 多源无缝切换胶囊条：纯深色实底 + 按下微膨大 + 拖动果冻拉伸 + 弹簧落位 + PageView 实时联动。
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
    final activeIndex =
        platforms.indexOf(activePlatform).clamp(0, platforms.length - 1);
    return ElasticCapsuleBar(
      height: 40,
      isBottomBar: false,
      pageController: pageController,
      selectedIndex: activeIndex,
      items: [for (final p in platforms) ElasticCapsuleItem(label: p.label)],
      onSelected: (idx) {
        final target = platforms[idx.clamp(0, platforms.length - 1)];
        if (target != activePlatform) {
          onSelected(target);
        }
      },
    );
  }
}
