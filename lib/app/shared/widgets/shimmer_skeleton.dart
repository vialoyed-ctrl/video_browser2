import 'package:flutter/material.dart';

import '../../core/app_theme.dart';

/// 主题感知的流光骨架屏网格：在首页/搜索首屏加载时替代空白转圈，消除布局跳动。
class ShimmerVideoGrid extends StatefulWidget {
  const ShimmerVideoGrid({
    super.key,
    this.itemCount = 6,
    this.crossAxisCount = 2,
    this.padding = const EdgeInsets.fromLTRB(12, 8, 12, 24),
  });

  final int itemCount;
  final int crossAxisCount;
  final EdgeInsetsGeometry padding;

  @override
  State<ShimmerVideoGrid> createState() => _ShimmerVideoGridState();
}

class _ShimmerVideoGridState extends State<ShimmerVideoGrid>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return GridView.builder(
      padding: widget.padding,
      physics: const NeverScrollableScrollPhysics(),
      shrinkWrap: true,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: widget.crossAxisCount,
        mainAxisSpacing: 12,
        crossAxisSpacing: 10,
        childAspectRatio: 0.94,
      ),
      itemCount: widget.itemCount,
      itemBuilder: (context, index) => RepaintBoundary(
        child: _SkeletonCard(
          base: tokens.shimmerBase,
          highlight: tokens.shimmerHighlight,
          animation: _controller,
        ),
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard({
    required this.base,
    required this.highlight,
    required this.animation,
  });

  final Color base;
  final Color highlight;
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.circular(AppRadius.lg);
    return Container(
      decoration: BoxDecoration(
        color: context.cSurface,
        borderRadius: borderRadius,
        border: Border.all(color: context.cCardBorder, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, _) {
          final slide = animation.value * 3.0 - 1.5;
          final gradient = LinearGradient(
            begin: Alignment(-1.0 + slide, -0.25),
            end: Alignment(1.0 + slide, 0.25),
            colors: [base, highlight, base],
            stops: const [0.0, 0.5, 1.0],
            tileMode: TileMode.clamp,
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: 16 / 10,
                child: DecoratedBox(
                  decoration: BoxDecoration(gradient: gradient),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        height: 11,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          gradient: gradient,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Container(
                        height: 11,
                        width: 110,
                        decoration: BoxDecoration(
                          gradient: gradient,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 7),
                      Container(
                        height: 9,
                        width: 72,
                        decoration: BoxDecoration(
                          gradient: gradient,
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
