import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';

/// 磨砂玻璃胶囊徽标：用于视频时长、HD/4K、缓存状态等图片叠加标识。
class GlassPillBadge extends StatelessWidget {
  const GlassPillBadge({
    super.key,
    required this.label,
    this.icon,
    this.backgroundColor,
    this.foregroundColor,
    this.borderColor,
    this.padding = const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    this.blur = false,
  });

  final String label;
  final IconData? icon;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final Color? borderColor;
  final EdgeInsetsGeometry padding;
  final bool blur;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final fg = foregroundColor ?? tokens.onImage;
    final bg = backgroundColor ?? tokens.glassSurface;
    final border = borderColor ?? tokens.glassBorder;

    final content = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.xs + 2),
        border: Border.all(color: border, width: 0.7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: fg),
            const SizedBox(width: 3),
          ],
          Text(
            label,
            style: AppTypography.tabularDuration.copyWith(color: fg),
          ),
        ],
      ),
    );

    if (!blur) return content;

    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.xs + 2),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: content,
      ),
    );
  }
}
