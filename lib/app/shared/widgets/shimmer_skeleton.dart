import 'package:flutter/material.dart';

import '../../core/app_theme.dart';

/// 静止纯黑封面卡片网格：保留正常页面背景与卡片轮廓，仅封面区域为纯黑，无脉冲闪烁。
class ShimmerVideoGrid extends StatelessWidget {
  const ShimmerVideoGrid({
    super.key,
    this.crossAxisCount = 2,
    this.itemCount = 8,
    this.childAspectRatio = 1.18,
    this.padding = const EdgeInsets.fromLTRB(12, 10, 12, 16),
  });

  final int crossAxisCount;
  final int itemCount;
  final double childAspectRatio;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final cardBg = context.cSurface;
    final borderCol = context.cCardBorder;
    final titleBar = context.cSurfaceAlt;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: padding,
      itemCount: itemCount,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCount,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: childAspectRatio,
      ),
      itemBuilder: (_, _) => Container(
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: borderCol, width: 0.7),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Expanded(
              flex: 6,
              child: SizedBox.expand(
                child: ColoredBox(color: Colors.black),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 7, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 11,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: titleBar,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(height: 5),
                  FractionallySizedBox(
                    widthFactor: 0.62,
                    child: Container(
                      height: 9,
                      decoration: BoxDecoration(
                        color: titleBar,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
