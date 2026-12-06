import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../core/app_theme.dart';

class ElasticCapsuleItem {
  const ElasticCapsuleItem({
    required this.label,
    this.icon,
    this.selectedIcon,
  });

  final String label;
  final IconData? icon;
  final IconData? selectedIcon;
}

/// 纯深色实底弹性胶囊条（无高斯模糊）：
/// 按下微膨大 -> 拖动果冻拉伸 -> 滑过图标/文字实时放大高亮 + 轻震动 -> 松手弹簧回弹落位。
class ElasticCapsuleBar extends StatefulWidget {
  const ElasticCapsuleBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    this.pageController,
    this.height = 40,
    this.isBottomBar = false,
    this.enableDrag = true,
    this.accentColor,
  });

  final List<ElasticCapsuleItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final PageController? pageController;
  final double height;
  final bool isBottomBar;
  final bool enableDrag;
  final Color? accentColor;

  @override
  State<ElasticCapsuleBar> createState() => _ElasticCapsuleBarState();
}

class _ElasticCapsuleBarState extends State<ElasticCapsuleBar>
    with TickerProviderStateMixin {
  late final AnimationController _posCtrl;
  late final AnimationController _pressCtrl;
  late final AnimationController _stretchCtrl;

  bool _isDragging = false;
  int _lastHapticIndex = -1;
  double _lastDragPos = 0;
  double _barInnerWidth = 0;

  int get _maxIndex => math.max(0, widget.items.length - 1);

  @override
  void initState() {
    super.initState();
    final initial = widget.selectedIndex.clamp(0, _maxIndex).toDouble();
    _posCtrl = AnimationController.unbounded(vsync: this, value: initial);
    _pressCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 140),
      reverseDuration: const Duration(milliseconds: 220),
    );
    _stretchCtrl = AnimationController.unbounded(vsync: this, value: 0.0);
    _lastHapticIndex = widget.selectedIndex;
    widget.pageController?.addListener(_onExternalPageScroll);
  }

  @override
  void didUpdateWidget(covariant ElasticCapsuleBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageController != widget.pageController) {
      oldWidget.pageController?.removeListener(_onExternalPageScroll);
      widget.pageController?.addListener(_onExternalPageScroll);
    }
    final clampedTarget = widget.selectedIndex.clamp(0, _maxIndex).toDouble();
    if (!_isDragging && (oldWidget.selectedIndex != widget.selectedIndex || oldWidget.items.length != widget.items.length)) {
      if (oldWidget.items.length != widget.items.length) {
        _posCtrl.value = clampedTarget;
        _stretchCtrl.value = 0.0;
      } else {
        _animatePosTo(clampedTarget);
      }
      _lastHapticIndex = widget.selectedIndex;
    }
  }

  @override
  void dispose() {
    widget.pageController?.removeListener(_onExternalPageScroll);
    _posCtrl.dispose();
    _pressCtrl.dispose();
    _stretchCtrl.dispose();
    super.dispose();
  }

  void _onExternalPageScroll() {
    if (_isDragging) return;
    final pc = widget.pageController;
    if (pc == null || !pc.hasClients || pc.positions.length != 1) return;
    if (!pc.position.hasContentDimensions) return;
    final page = pc.page;
    if (page == null || !page.isFinite) return;
    final clamped = page.clamp(0.0, _maxIndex.toDouble());
    final delta = clamped - _posCtrl.value;
    _posCtrl.value = clamped;
    if (delta.abs() > 0.002) {
      _stretchCtrl.value = (delta * 5.0).clamp(-1.0, 1.0);
    } else if (_stretchCtrl.value.abs() > 0.01) {
      _decayStretch();
    }
  }

  void _animatePosTo(double target, {double velocity = 0.0}) {
    final start = _posCtrl.value;
    final dist = target - start;
    if (dist.abs() < 0.001 && velocity.abs() < 0.01) {
      _posCtrl.value = target;
      _decayStretch();
      return;
    }
    final spring = SpringDescription(mass: 1.0, stiffness: 390.0, damping: 24.0);
    final sim = SpringSimulation(spring, start, target, velocity.clamp(-12.0, 12.0));
    _posCtrl.animateWith(sim);

    final kick = (dist.sign * math.min(0.85, dist.abs() * 0.45)).clamp(-0.9, 0.9);
    _stretchCtrl.value = kick;
    _decayStretch();
  }

  void _decayStretch() {
    final spring = SpringDescription(mass: 1.0, stiffness: 280.0, damping: 18.0);
    _stretchCtrl.animateWith(SpringSimulation(spring, _stretchCtrl.value, 0.0, 0.0));
  }

  double _posFromLocalX(double localX) {
    if (_barInnerWidth <= 0 || widget.items.isEmpty) return 0.0;
    final slotW = _barInnerWidth / widget.items.length;
    return ((localX - 4.0) / slotW - 0.5).clamp(0.0, _maxIndex.toDouble());
  }

  void _handleDragStart(DragStartDetails d) {
    _isDragging = true;
    _pressCtrl.forward();
    final p = _posFromLocalX(d.localPosition.dx);
    _lastDragPos = p;
    _posCtrl.value = p;
    final idx = p.round().clamp(0, _maxIndex);
    if (idx != _lastHapticIndex) {
      _lastHapticIndex = idx;
      HapticFeedback.selectionClick();
    }
  }

  void _handleDragUpdate(DragUpdateDetails d) {
    if (!_isDragging) return;
    final p = _posFromLocalX(d.localPosition.dx);
    final delta = p - _lastDragPos;
    _lastDragPos = p;
    _posCtrl.value = p;
    final targetStretch = (delta * 7.5).clamp(-1.0, 1.0);
    _stretchCtrl.value = _stretchCtrl.value * 0.55 + targetStretch * 0.45;
    final idx = p.round().clamp(0, _maxIndex);
    if (idx != _lastHapticIndex) {
      _lastHapticIndex = idx;
      HapticFeedback.selectionClick();
    }
  }

  void _handleDragEnd(DragEndDetails d) {
    if (!_isDragging) return;
    _isDragging = false;
    _pressCtrl.reverse();
    final targetIdx = _posCtrl.value.round().clamp(0, _maxIndex);
    final vx = (d.primaryVelocity ?? 0.0) / math.max(120.0, _barInnerWidth);
    _animatePosTo(targetIdx.toDouble(), velocity: vx);
    if (targetIdx != widget.selectedIndex) {
      widget.onSelected(targetIdx);
    }
  }

  void _handleDragCancel() {
    if (!_isDragging) return;
    _isDragging = false;
    _pressCtrl.reverse();
    _animatePosTo(widget.selectedIndex.clamp(0, _maxIndex).toDouble());
  }

  void _handleTapItem(int index) {
    _pressCtrl.forward().then((_) {
      if (mounted && !_isDragging) _pressCtrl.reverse();
    });
    if (index == widget.selectedIndex) {
      _animatePosTo(index.toDouble());
      return;
    }
    HapticFeedback.selectionClick();
    _lastHapticIndex = index;
    _animatePosTo(index.toDouble());
    widget.onSelected(index);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final accent = widget.accentColor ?? scheme.primary;
    final textSub = context.cTextSub;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final barBg = isDark
        ? Color.alphaBlend(scheme.surfaceContainerHigh.withValues(alpha: 0.96), const Color(0xFF14161C))
        : scheme.surfaceContainerHigh;
    final pillBase = isDark ? const Color(0xFF2B2F3A) : scheme.surfaceContainerHighest;
    final innerPad = 4.0;

    return GestureDetector( 
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: widget.enableDrag ? _handleDragStart : null,
      onHorizontalDragUpdate: widget.enableDrag ? _handleDragUpdate : null,
      onHorizontalDragEnd: widget.enableDrag ? _handleDragEnd : null,
      onHorizontalDragCancel: widget.enableDrag ? _handleDragCancel : null,
      child: Container(
        height: widget.height,
        padding: EdgeInsets.all(innerPad),
        decoration: BoxDecoration(
          color: barBg,
          borderRadius: BorderRadius.circular(widget.height / 2),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.11)
                : context.cCardBorder,
            width: 0.9,
          ),
          boxShadow: widget.isBottomBar
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.12),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ]
              : null,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            final h = constraints.maxHeight;
            if (!w.isFinite || w <= 0 || !h.isFinite || h <= 0) {
              return const SizedBox.shrink();
            }
            _barInnerWidth = w;
            final slotW = w / widget.items.length;

            return AnimatedBuilder(
              animation: Listenable.merge([_posCtrl, _pressCtrl, _stretchCtrl]),
              builder: (context, _) {
                final pos = _posCtrl.value.clamp(-0.18, _maxIndex + 0.18);
                final pressT = Curves.easeOutCubic.transform(_pressCtrl.value);
                final stretch = _stretchCtrl.value.abs().clamp(0.0, 1.0);

                final pressScaleX = 1.0 + 0.065 * pressT;
                final pressScaleY = 1.0 + 0.045 * pressT;
                final pillW = (slotW * (1.0 + 0.15 * stretch) * pressScaleX)
                    .clamp(slotW * 0.85, w).toDouble();
                final pillH = (h * (1.0 - 0.07 * stretch) * pressScaleY)
                    .clamp(h * 0.78, h).toDouble();
                final centerX = (pos + 0.5) * slotW;
                final left = (centerX - pillW / 2).clamp(0.0, math.max(0.0, w - pillW)).toDouble();
                final top = (h - pillH) / 2;

                final pillColor = Color.lerp(
                  pillBase,
                  accent.withValues(alpha: isDark ? 0.24 : 0.18),
                  0.38 + 0.28 * pressT,
                )!;
                final pillBorder = Color.lerp(
                  accent.withValues(alpha: 0.36),
                  accent.withValues(alpha: 0.82),
                  pressT,
                )!;

                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: left,
                      top: top,
                      width: pillW,
                      height: pillH,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: pillColor,
                            borderRadius: BorderRadius.circular(pillH / 2),
                            border: Border.all(
                              color: pillBorder,
                              width: 0.9 + 0.3 * pressT,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Row(
                      children: List<Widget>.generate(widget.items.length, (i) {
                        final item = widget.items[i];
                        final prox = (1.0 - (pos - i).abs()).clamp(0.0, 1.0);
                        final fg = Color.lerp(textSub, accent, prox) ?? textSub;
                        final fw = FontWeight.lerp(FontWeight.w500, FontWeight.w700, prox) ?? FontWeight.w500;
                        final itemScale = 1.0 + 0.07 * prox + (prox > 0.6 ? 0.03 * pressT : 0.0);

                        return SizedBox(
                          width: slotW,
                          height: h,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapDown: (_) {
                              if (!_isDragging) _pressCtrl.forward();
                            },
                            onTapCancel: () {
                              if (!_isDragging) _pressCtrl.reverse();
                            },
                            onTap: () => _handleTapItem(i),
                            child: Transform.scale(
                              scale: itemScale,
                              child: widget.isBottomBar && item.icon != null
                                  ? Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Transform.translate(
                                          offset: Offset(0, -1.2 * prox),
                                          child: Icon(
                                            prox > 0.5
                                                ? (item.selectedIcon ?? item.icon)
                                                : item.icon,
                                            size: 21,
                                            color: fg,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          item.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            height: 1.05,
                                            fontWeight: fw,
                                            color: fg,
                                          ),
                                        ),
                                      ],
                                    )
                                  : Center(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 4),
                                        child: Text(
                                          item.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: fw,
                                            color: fg,
                                          ),
                                        ),
                                      ),
                                    ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}
