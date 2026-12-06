import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// 向下传递祖先 PageController 栈（从最近父级到最外层 Root PageView），
/// 使任意子板块 / 板块 PageView 滑到边缘时都能 1:1 无缝把跟手拖动交给上级 PageView。
class NestedPageControllerScope extends InheritedWidget {
  const NestedPageControllerScope({
    super.key,
    required this.ancestors,
    required super.child,
  });

  final List<PageController> ancestors;

  static List<PageController> of(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<NestedPageControllerScope>()
            ?.ancestors ??
        const <PageController>[];
  }

  @override
  bool updateShouldNotify(NestedPageControllerScope oldWidget) {
    if (ancestors.length != oldWidget.ancestors.length) return true;
    for (var i = 0; i < ancestors.length; i++) {
      if (ancestors[i] != oldWidget.ancestors[i]) return true;
    }
    return false;
  }
}

/// 支持 1:1 真实双页跟手滑动 + 边缘自动无缝接力给父级 PageView 的容器。
/// 放在顶部固定标签栏下方时，标签栏纹丝不动，只有下方视频内容区 1:1 左右滑动。
class NestedSwipePageView extends StatefulWidget {
  const NestedSwipePageView({
    super.key,
    required this.itemCount,
    required this.currentIndex,
    required this.onIndexChanged,
    required this.itemBuilder,
    this.provideScopeToChildren = false,
  });

  final int itemCount;
  final int currentIndex;
  final ValueChanged<int> onIndexChanged;
  final IndexedWidgetBuilder itemBuilder;
  final bool provideScopeToChildren;

  @override
  State<NestedSwipePageView> createState() => _NestedSwipePageViewState();
}

class _NestedSwipePageViewState extends State<NestedSwipePageView> {
  late final PageController _controller;
  bool _syncingFromExternal = false;
  Drag? _parentDrag;
  PageController? _parentDragOwner;

  int get _clampedIndex =>
      widget.itemCount <= 0 ? 0 : widget.currentIndex.clamp(0, widget.itemCount - 1);

  @override
  void initState() {
    super.initState();
    _controller = PageController(initialPage: _clampedIndex);
  }

  @override
  void didUpdateWidget(covariant NestedSwipePageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.itemCount <= 0) return;
    final target = _clampedIndex;
    if (!_controller.hasClients || _controller.positions.length != 1) return;
    final curPage = (_controller.page ?? _controller.initialPage.toDouble()).round();
    if (curPage != target && _parentDrag == null) {
      _syncingFromExternal = true;
      if ((curPage - target).abs() > 2 || oldWidget.itemCount != widget.itemCount) {
        _controller.jumpToPage(target);
        _syncingFromExternal = false;
      } else {
        _controller
            .animateToPage(
              target,
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() => _syncingFromExternal = false);
      }
    }
  }

  @override
  void dispose() {
    _cancelParentDrag();
    _controller.dispose();
    super.dispose();
  }

  void _cancelParentDrag() {
    final d = _parentDrag;
    _parentDrag = null;
    _parentDragOwner = null;
    d?.cancel();
  }

  void _endParentDrag([DragEndDetails? details]) {
    final d = _parentDrag;
    _parentDrag = null;
    _parentDragOwner = null;
    d?.end(details ?? DragEndDetails());
  }

  PageController? _pickAncestorForDirection(List<PageController> ancestors, double overscroll) {
    // overscroll > 0 表示手指左滑（想看下一页，需要增大 pixels）
    // overscroll < 0 表示手指右滑（想看上一页，需要减小 pixels）
    for (final pc in ancestors) {
      if (!pc.hasClients || pc.positions.length != 1) continue;
      final pos = pc.position;
      if (!pos.hasContentDimensions) continue;
      if (overscroll > 0 && pos.pixels < pos.maxScrollExtent - 0.5) {
        return pc;
      }
      if (overscroll < 0 && pos.pixels > pos.minScrollExtent + 0.5) {
        return pc;
      }
    }
    return null;
  }

  bool _handleScrollNotification(ScrollNotification notification, List<PageController> ancestors) {
    if (notification.depth != 0) return false;
    if (ancestors.isEmpty) return false;

    if (notification is OverscrollNotification) {
      final details = notification.dragDetails;
      if (details == null) return false;
      final os = notification.overscroll;
      if (os == 0) return false;

      if (_parentDrag == null) {
        final owner = _pickAncestorForDirection(ancestors, os);
        if (owner == null) return false;
        _parentDragOwner = owner;
        _parentDrag = owner.position.drag(
          DragStartDetails(
            globalPosition: details.globalPosition,
            localPosition: details.localPosition,
          ),
          () {
            _parentDrag = null;
            _parentDragOwner = null;
          },
        );
      }
      _parentDrag?.update(
        DragUpdateDetails(
          globalPosition: details.globalPosition,
          localPosition: details.localPosition,
          delta: Offset(-os, 0),
          primaryDelta: -os,
        ),
      );
      return true;
    }

    if (notification is ScrollUpdateNotification && _parentDrag != null) {
      final details = notification.dragDetails;
      if (details != null && details.primaryDelta != null) {
        final pd = details.primaryDelta!;
        // 如果用户把外层拖回来超过边缘，优先让外层跟手回来
        _parentDrag?.update(details);
        final owner = _parentDragOwner;
        if (owner != null && owner.hasClients && owner.positions.length == 1) {
          final p = owner.position;
          if ((pd > 0 && p.pixels <= p.minScrollExtent + 0.5) ||
              (pd < 0 && p.pixels >= p.maxScrollExtent - 0.5)) {
            // 保持自然跟手
          }
        }
        return true;
      }
    }

    if (notification is ScrollEndNotification && _parentDrag != null) {
      _endParentDrag(notification.dragDetails);
      return true;
    }

    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.itemCount <= 0) return const SizedBox.shrink();
    final ancestors = NestedPageControllerScope.of(context);

    Widget pv = NotificationListener<ScrollNotification>(
      onNotification: (n) => _handleScrollNotification(n, ancestors),
      child: PageView.builder(
        controller: _controller,
        physics: const ClampingScrollPhysics(),
        itemCount: widget.itemCount,
        onPageChanged: (idx) {
          if (_syncingFromExternal) return;
          if (idx != widget.currentIndex) {
            widget.onIndexChanged(idx);
          }
        },
        itemBuilder: widget.itemBuilder,
      ),
    );

    if (widget.provideScopeToChildren) {
      pv = NestedPageControllerScope(
        ancestors: <PageController>[_controller, ...ancestors],
        child: pv,
      );
    }
    return pv;
  }
}

class KeepAlivePage extends StatefulWidget {
  const KeepAlivePage({super.key, required this.child});

  final Widget child;

  @override
  State<KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
