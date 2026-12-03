/// TaiAV 移动端多形态子页与标签页组件集：
///   - [TaiavHomeTab]     首页（16:9 轮播 + 快捷分类 + 最新更新双列 + 其余横向滑动）
///   - [TaiavHotTab]      热门榜（置顶周期筛选 + 金银铜排位徽章双列网格）
///   - [TaiavDiscoverTab] 分类与标签墙（置顶过滤搜索 + 分组折叠 Chip 墙）
///   - [TaiavFeedListPage] 通用列表/随机二级页（支持无限滚动与「换一批」FAB）
library;

import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:get/get.dart';

import '../../../core/app_theme.dart';
import '../../../core/responsive_utils.dart';
import '../../../data/models/video_item.dart';
import '../../../data/sources/taiav_pages_parser.dart';
import '../../../data/sources/taiav_source.dart';
import '../../../data/sources/video_source.dart';
import '../../../routes/app_navigator.dart';
import '../../../shared/widgets/shimmer_skeleton.dart';
import '../../../widgets/append_pagination_footer.dart';
import '../../../widgets/retained_page_sliver.dart';
import '../taiav_controller.dart';

// =============================================================================
// 1. TaiavHomeTab
// =============================================================================

class TaiavHomeTab extends StatefulWidget {
  const TaiavHomeTab({super.key, this.controller});

  final TaiavController? controller;

  @override
  State<TaiavHomeTab> createState() => _TaiavHomeTabState();
}

class _TaiavHomeTabState extends State<TaiavHomeTab>
    with AutomaticKeepAliveClientMixin {
  static const List<({String label, String path})> _quickCategories =
      <({String label, String path})>[
        (label: '国产AV', path: '/cn/category/%E5%9B%BD%E4%BA%A7AV'),
        (label: 'AI短剧', path: '/cn/category/AI%E7%9F%AD%E5%89%A7'),
        (label: '无码', path: '/cn/category/%E6%97%A0%E7%A0%81'),
        (label: '有码', path: '/cn/category/%E6%9C%89%E7%A0%81'),
        (label: '网红主播', path: '/cn/category/%E7%BD%91%E7%BA%A2%E4%B8%BB%E6%92%AD'),
      ];

  final PageController _heroController = PageController();
  int _heroIndex = 0;

  TaiavController get _ctrl => widget.controller ?? TaiavController.to;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    if (_ctrl.homeData.value == null && !_ctrl.isLoadingHome.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_ctrl.loadHomeData());
      });
    }
  }

  @override
  void dispose() {
    _heroController.dispose();
    super.dispose();
  }

  void _openFeed(String title, String path, {bool isRandom = false}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TaiavFeedListPage(
          title: title,
          path: path,
          source: _ctrl.source,
          isRandom: isRandom,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Obx(() {
      final data = _ctrl.homeData.value;
      final loading = _ctrl.isLoadingHome.value;
      final error = _ctrl.homeError.value;

      if (loading && (data == null || (data.heroItems.isEmpty && data.sections.isEmpty))) {
        return ShimmerVideoGrid(
          crossAxisCount: ResponsiveLayout.isWideScreen(context) ? 4 : 2,
        );
      }
      if (data == null || (data.heroItems.isEmpty && data.sections.isEmpty)) {
        return _CenteredMessage(
          icon: error.isNotEmpty
              ? Icons.cloud_off_rounded
              : Icons.video_library_outlined,
          message: error.isNotEmpty ? error : '暂无首页内容',
          actionLabel: '重新加载',
          onAction: () => _ctrl.loadHomeData(forceRefresh: true),
        );
      }

      return RefreshIndicator(
        onRefresh: () => _ctrl.loadHomeData(forceRefresh: true),
        child: CustomScrollView(
          scrollCacheExtent: const ScrollCacheExtent.pixels(300),
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: <Widget>[
            if (data.heroItems.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.md,
                    AppSpacing.md,
                    AppSpacing.sm,
                  ),
                  child: _HeroCarousel(
                    items: data.heroItems,
                    controller: _heroController,
                    currentIndex: _heroIndex,
                    onPageChanged: (int i) => setState(() => _heroIndex = i),
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: _QuickCategoryRow(
                items: _quickCategories,
                onTap: (String label, String path) => _openFeed(label, path),
              ),
            ),
            ..._buildSectionSlivers(context, data.sections),
            const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xl)),
          ],
        ),
      );
    });
  }

  List<Widget> _buildSectionSlivers(
    BuildContext context,
    List<TaiAvHomeSection> sections,
  ) {
    final slivers = <Widget>[];
    for (var i = 0; i < sections.length; i++) {
      final section = sections[i];
      if (section.items.isEmpty) continue;
      final isLatestGrid = i == 0 || section.title.contains('最新');
      final String? rawMorePath = section.morePath;
      final morePath = (rawMorePath != null && rawMorePath.trim().isNotEmpty)
          ? rawMorePath.trim()
          : (isLatestGrid
              ? '/cn/news'
              : '/cn/category/${Uri.encodeComponent(section.title)}');

      slivers.add(
        SliverToBoxAdapter(
          child: _SectionHeader(
            title: section.title,
            onMore: () => _openFeed(section.title, morePath),
          ),
        ),
      );

      if (isLatestGrid) {
        slivers.add(
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            sliver: SliverGrid(
              delegate: SliverChildBuilderDelegate(
                (BuildContext ctx, int idx) =>
                    _TaiavVideoCard(video: section.items[idx]),
                childCount: section.items.length,
              ),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: AppSpacing.sm,
                crossAxisSpacing: AppSpacing.sm,
                childAspectRatio: 1.24,
              ),
            ),
          ),
        );
      } else {
        slivers.add(
          SliverToBoxAdapter(
            child: SizedBox(
              height: 178,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                scrollDirection: Axis.horizontal,
                itemCount: section.items.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(width: AppSpacing.sm),
                itemBuilder: (BuildContext ctx, int idx) => SizedBox(
                  width: 196,
                  child: _TaiavVideoCard(video: section.items[idx]),
                ),
              ),
            ),
          ),
        );
      }
    }
    return slivers;
  }
}

class _HeroCarousel extends StatelessWidget {
  const _HeroCarousel({
    required this.items,
    required this.controller,
    required this.currentIndex,
    required this.onPageChanged,
  });

  final List<VideoItem> items;
  final PageController controller;
  final int currentIndex;
  final ValueChanged<int> onPageChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<AppColorTokens>();
    final onImage = tokens?.onImage ?? Colors.white;
    final safeIndex = currentIndex.clamp(0, items.length - 1);

    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            PageView.builder(
              controller: controller,
              itemCount: items.length,
              onPageChanged: onPageChanged,
              itemBuilder: (BuildContext ctx, int idx) {
                final video = items[idx];
                return GestureDetector(
                  onTap: () => AppNavigator.toPlayer(video),
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      _TaiavCoverImage(url: video.thumbnailUrl, isHero: true),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: <double>[0.35, 1.0],
                            colors: <Color>[
                              Colors.transparent,
                              Color(0xD9000000),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        left: AppSpacing.md,
                        top: AppSpacing.md,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: AppSpacing.xs,
                          ),
                          decoration: BoxDecoration(
                            color: cs.primary,
                            borderRadius: BorderRadius.circular(AppRadius.pill),
                          ),
                          child: Text(
                            '推荐',
                            style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                              color: cs.onPrimary,
                              fontWeight: FontWeight.w700,
                              height: 1.0,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: AppSpacing.md,
                        right: AppSpacing.md,
                        bottom: AppSpacing.xl,
                        child: Text(
                          video.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                            color: onImage,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                            shadows: const <Shadow>[
                              Shadow(blurRadius: 6, color: Colors.black54),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            if (items.length > 1)
              Positioned(
                left: 0,
                right: 0,
                bottom: AppSpacing.sm,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List<Widget>.generate(items.length, (int i) {
                    final active = i == safeIndex;
                    return AnimatedContainer(
                      duration: AppMotion.fast,
                      curve: AppMotion.curve,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: active ? 18 : 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: active
                            ? cs.primary
                            : onImage.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                    );
                  }),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _QuickCategoryRow extends StatelessWidget {
  const _QuickCategoryRow({required this.items, required this.onTap});

  final List<({String label, String path})> items;
  final void Function(String label, String path) onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 52,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
        itemBuilder: (BuildContext ctx, int index) {
          final item = items[index];
          return ActionChip(
            label: Text(item.label),
            labelStyle: Theme.of(ctx).textTheme.labelMedium?.copyWith(
              color: cs.onSurface,
              fontWeight: FontWeight.w600,
            ),
            backgroundColor: context.cSurface,
            side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            visualDensity: VisualDensity.compact,
            onPressed: () => onTap(item.label, item.path),
          );
        },
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.onMore});

  final String title;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.sm,
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 4,
            height: 16,
            margin: const EdgeInsets.only(right: AppSpacing.sm),
            decoration: BoxDecoration(
              color: cs.primary,
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
          ),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          TextButton(
            onPressed: onMore,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '更多',
                  style: tt.labelMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: cs.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// 2. TaiavHotTab
// =============================================================================

class TaiavHotTab extends StatefulWidget {
  const TaiavHotTab({super.key, this.controller});

  final TaiavController? controller;

  @override
  State<TaiavHotTab> createState() => _TaiavHotTabState();
}

class _TaiavHotTabState extends State<TaiavHotTab>
    with AutomaticKeepAliveClientMixin {
  static const List<({String key, String label})> _filters =
      <({String key, String label})>[
        (key: 'week', label: '一周热门'),
        (key: 'month', label: '月度热门'),
        (key: 'year', label: '年度热门'),
      ];

  TaiavController get _ctrl => widget.controller ?? TaiavController.to;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    if (_ctrl.hotItems.isEmpty && !_ctrl.isHotLoading.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_ctrl.loadHot());
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;

    return Obx(() {
      final activeFilter = _ctrl.hotFilter.value;
      final loading = _ctrl.isHotLoading.value;
      final error = _ctrl.hotErrorMsg.value;
      final allItems = _ctrl.hotItems;
      final filtered = allItems
          .where((TaiAvHotItem item) => item.period == activeFilter)
          .toList(growable: false);

      return RefreshIndicator(
        onRefresh: () => _ctrl.loadHot(forceRefresh: true),
        child: CustomScrollView(
          scrollCacheExtent: const ScrollCacheExtent.pixels(300),
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: <Widget>[
            SliverPersistentHeader(
              pinned: true,
              delegate: _StickyHeaderDelegate(
                height: 56,
                child: Container(
                  color: cs.surface,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.sm,
                  ),
                  alignment: Alignment.centerLeft,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: _filters.map((({String key, String label}) f) {
                        final selected = f.key == activeFilter;
                        return Padding(
                          padding: const EdgeInsets.only(right: AppSpacing.sm),
                          child: ChoiceChip(
                            label: Text(f.label),
                            selected: selected,
                            showCheckmark: false,
                            selectedColor: cs.primaryContainer,
                            backgroundColor: context.cSurface,
                            labelStyle: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  color: selected
                                      ? cs.onPrimaryContainer
                                      : cs.onSurfaceVariant,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                            side: BorderSide(
                              color: selected
                                  ? cs.primary.withValues(alpha: 0.4)
                                  : cs.outlineVariant.withValues(alpha: 0.5),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                AppRadius.pill,
                              ),
                            ),
                            onSelected: (_) => _ctrl.hotFilter.value = f.key,
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ),
            ),
            if (loading && allItems.isEmpty)
              SliverToBoxAdapter(
                child: ShimmerVideoGrid(
                  crossAxisCount: ResponsiveLayout.isWideScreen(context) ? 4 : 2,
                ),
              )
            else if (error.isNotEmpty && allItems.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _CenteredMessage(
                  icon: Icons.local_fire_department_outlined,
                  message: error,
                  actionLabel: '重试',
                  onAction: _ctrl.loadHot,
                ),
              )
            else if (filtered.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _CenteredMessage(
                  icon: Icons.hourglass_empty_rounded,
                  message: '当前周期暂无热门视频',
                  actionLabel: '刷新榜单',
                  onAction: _ctrl.loadHot,
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.xs,
                  AppSpacing.md,
                  AppSpacing.xl,
                ),
                sliver: SliverGrid(
                  delegate: SliverChildBuilderDelegate(
                    (BuildContext ctx, int index) {
                      final entry = filtered[index];
                      final rank = index + 1;
                      return _TaiavVideoCard(video: entry.video, rank: rank);
                    },
                    childCount: filtered.length,
                  ),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: AppSpacing.sm,
                    crossAxisSpacing: AppSpacing.sm,
                    childAspectRatio: 1.24,
                  ),
                ),
              ),
          ],
        ),
      );
    });
  }
}

// =============================================================================
// 3. TaiavDiscoverTab
// =============================================================================

class TaiavDiscoverTab extends StatefulWidget {
  const TaiavDiscoverTab({super.key, this.controller});

  final TaiavController? controller;

  @override
  State<TaiavDiscoverTab> createState() => _TaiavDiscoverTabState();
}

class _TaiavDiscoverTabState extends State<TaiavDiscoverTab>
    with AutomaticKeepAliveClientMixin {
  static const int _collapseThreshold = 15;

  final TextEditingController _filterController = TextEditingController();
  final Set<String> _expandedGroups = <String>{};
  String _query = '';

  TaiavController get _ctrl => widget.controller ?? TaiavController.to;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    if (_ctrl.discoverGroups.isEmpty && !_ctrl.isDiscoverLoading.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_ctrl.loadDiscover());
      });
    }
  }

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  void _openLink(TaiAvDiscoverLink link) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TaiavFeedListPage(
          title: link.name,
          path: link.path,
          source: _ctrl.source,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Obx(() {
      final groups = _ctrl.discoverGroups;
      final loading = _ctrl.isDiscoverLoading.value;
      final normalizedQuery = _query.trim().toLowerCase();

      final filteredGroups =
          <({String title, List<TaiAvDiscoverLink> links})>[];
      for (final group in groups) {
        final groupMatched =
            normalizedQuery.isNotEmpty &&
            group.title.toLowerCase().contains(normalizedQuery);
        final matched = (normalizedQuery.isEmpty || groupMatched)
            ? group.links
            : group.links
                .where(
                  (TaiAvDiscoverLink l) =>
                      l.name.toLowerCase().contains(normalizedQuery),
                )
                .toList(growable: false);
        if (matched.isNotEmpty) {
          filteredGroups.add((title: group.title, links: matched));
        }
      }

      return RefreshIndicator(
        onRefresh: () => _ctrl.loadDiscover(forceRefresh: true),
        child: CustomScrollView(
          scrollCacheExtent: const ScrollCacheExtent.pixels(300),
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: <Widget>[
            SliverPersistentHeader(
              pinned: true,
              delegate: _StickyHeaderDelegate(
                height: 64,
                child: Container(
                  color: cs.surface,
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.sm,
                    AppSpacing.md,
                    AppSpacing.sm,
                  ),
                  child: TextField(
                    controller: _filterController,
                    onChanged: (String v) => setState(() => _query = v),
                    textInputAction: TextInputAction.search,
                    style: tt.bodyMedium,
                    decoration: InputDecoration(
                      hintText: '筛选分类、标签或女优...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                              tooltip: '清空',
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: () {
                                _filterController.clear();
                                setState(() => _query = '');
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: context.cSurface,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                        vertical: AppSpacing.sm,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                        borderSide: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.6),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                        borderSide: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (loading && groups.isEmpty)
              SliverToBoxAdapter(
                child: ShimmerVideoGrid(
                  crossAxisCount: ResponsiveLayout.isWideScreen(context) ? 4 : 2,
                ),
              )
            else if (filteredGroups.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _CenteredMessage(
                  icon: Icons.label_off_outlined,
                  message: normalizedQuery.isNotEmpty
                      ? '未找到匹配「$_query」的标签'
                      : '暂无分类与标签数据',
                  actionLabel: normalizedQuery.isNotEmpty ? '清除筛选' : '重新加载',
                  onAction: normalizedQuery.isNotEmpty
                      ? () {
                          _filterController.clear();
                          setState(() => _query = '');
                        }
                      : _ctrl.loadDiscover,
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.xs,
                  AppSpacing.md,
                  AppSpacing.xl,
                ),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (BuildContext ctx, int idx) {
                      final g = filteredGroups[idx];
                      final collapsible =
                          normalizedQuery.isEmpty &&
                          g.links.length > _collapseThreshold;
                      final expanded =
                          !collapsible || _expandedGroups.contains(g.title);
                      final visible = expanded
                          ? g.links
                          : g.links.take(_collapseThreshold).toList();

                      return Container(
                        margin: const EdgeInsets.only(bottom: AppSpacing.md),
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: context.cSurface,
                          borderRadius: BorderRadius.circular(AppRadius.lg),
                          border: Border.all(
                            color: cs.outlineVariant.withValues(alpha: 0.45),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Container(
                                  width: 4,
                                  height: 15,
                                  margin: const EdgeInsets.only(
                                    right: AppSpacing.sm,
                                  ),
                                  decoration: BoxDecoration(
                                    color: cs.primary,
                                    borderRadius: BorderRadius.circular(
                                      AppRadius.pill,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    '${g.title} (${g.links.length})',
                                    style: tt.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                if (collapsible)
                                  TextButton(
                                    onPressed: () {
                                      setState(() {
                                        if (expanded) {
                                          _expandedGroups.remove(g.title);
                                        } else {
                                          _expandedGroups.add(g.title);
                                        }
                                      });
                                    },
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: AppSpacing.sm,
                                      ),
                                      minimumSize: const Size(0, 28),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    child: Text(
                                      expanded ? '收起' : '展开全部',
                                      style: tt.labelMedium?.copyWith(
                                        color: cs.primary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            Wrap(
                              spacing: AppSpacing.sm,
                              runSpacing: AppSpacing.xs,
                              children: visible
                                  .map(
                                    (TaiAvDiscoverLink link) => ActionChip(
                                      label: Text(link.name),
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      backgroundColor: cs.surface,
                                      side: BorderSide(
                                        color: cs.outlineVariant.withValues(
                                          alpha: 0.5,
                                        ),
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(
                                          AppRadius.sm,
                                        ),
                                      ),
                                      onPressed: () => _openLink(link),
                                    ),
                                  )
                                  .toList(growable: false),
                            ),
                          ],
                        ),
                      );
                    },
                    childCount: filteredGroups.length,
                  ),
                ),
              ),
          ],
        ),
      );
    });
  }
}

// =============================================================================
// 4. TaiavFeedListPage
// =============================================================================

class TaiavFeedListPage extends StatefulWidget {
  const TaiavFeedListPage({
    super.key,
    required this.title,
    required this.path,
    this.source,
    this.isRandom = false,
  });

  final String title;
  final String path;
  final TaiAvSource? source;
  final bool isRandom;

  @override
  State<TaiavFeedListPage> createState() => _TaiavFeedListPageState();
}

class _TaiavFeedListPageState extends State<TaiavFeedListPage> {
  final ScrollController _scrollController = ScrollController();
  final List<VideoItem> _items = <VideoItem>[];
  final Set<String> _seenIds = <String>{};

  bool _isLoading = false;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  int _page = 1;
  int _totalPages = 1;
  String _error = '';
  String? _loadMoreError;
  bool _lastLoadWasAppend = false;
  int _replacementGeneration = 0;
  int _generation = 0;

  TaiAvSource? get _source =>
      widget.source ??
      (Get.isRegistered<TaiavController>() ? TaiavController.to.source : null);

  @override
  void initState() {
    super.initState();
    if (!widget.isRandom) {
      _scrollController.addListener(_onScroll);
    }
    unawaited(_loadFirstPage());
  }

  @override
  void dispose() {
    _generation++;
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (widget.isRandom ||
        _isLoading ||
        _isLoadingMore ||
        !_hasMore ||
        _loadMoreError != null) {
      return;
    }
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 1000) {
      unawaited(_loadNextPage());
    }
  }

  Future<void> _loadFirstPage({bool scrollToTop = false}) async {
    final gen = ++_generation;
    setState(() {
      _isLoading = true;
      _isLoadingMore = false;
      _error = '';
      _loadMoreError = null;
      _page = 1;
      _hasMore = !widget.isRandom;
    });

    try {
      final VideoPage result = await _fetchPage(1);
      if (!mounted || gen != _generation) return;

      _seenIds.clear();
      final fresh = <VideoItem>[];
      for (final item in result.items) {
        if (_seenIds.add(item.id)) fresh.add(item);
      }

      setState(() {
        _lastLoadWasAppend = false;
        _replacementGeneration++;
        _items
          ..clear()
          ..addAll(fresh);
        _page = result.page;
        _totalPages = result.totalPages > 0 ? result.totalPages : 1;
        _hasMore = widget.isRandom ? false : result.hasMore;
        _isLoading = false;
      });

      if (scrollToTop && _scrollController.hasClients) {
        unawaited(
          _scrollController.animateTo(
            0,
            duration: AppMotion.normal,
            curve: AppMotion.curve,
          ),
        );
      }
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _error = '加载失败：$e';
        _isLoading = false;
      });
    }
  }

  Future<void> _loadNextPage() async {
    if (widget.isRandom || _isLoadingMore || !_hasMore) return;
    final gen = _generation;
    final nextPage = _page + 1;
    setState(() {
      _isLoadingMore = true;
      _loadMoreError = null;
    });

    final src = _source;
    if (src == null) return;
    try {
      final VideoPage result = await src.fetchChannelPage(
        channel: ChannelType.video,
        categoryPath: widget.path,
        page: nextPage,
        pageSize: TaiavController.pageSize,
      );
      if (!mounted || gen != _generation) return;

      final added = <VideoItem>[];
      for (final item in result.items) {
        if (_seenIds.add(item.id)) added.add(item);
      }

      setState(() {
        _lastLoadWasAppend = true;
        _items.addAll(added);
        _page = result.page;
        _totalPages = result.totalPages > 0 ? result.totalPages : _totalPages;
        _hasMore = result.hasMore && added.isNotEmpty;
        _isLoadingMore = false;
      });
    } catch (_) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loadMoreError = '下一页加载失败，请重试';
        _isLoadingMore = false;
      });
    }
  }

  Future<void> _jumpToPage(int targetPage) async {
    if (widget.isRandom || targetPage < 1 || targetPage == _page) return;
    final gen = ++_generation;
    setState(() {
      _isLoading = true;
      _loadMoreError = null;
      _error = '';
    });
    try {
      final result = await _fetchPage(targetPage);
      if (!mounted || gen != _generation) return;
      setState(() {
        _lastLoadWasAppend = false;
        _replacementGeneration++;
        _seenIds.clear();
        for (final item in result.items) {
          _seenIds.add(item.id);
        }
        _items
          ..clear()
          ..addAll(result.items);
        _page = targetPage;
        _totalPages = result.totalPages > 0 ? result.totalPages : _totalPages;
        _hasMore = result.hasMore;
        _isLoading = false;
      });
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _error = '第 $targetPage 页加载失败，请重试';
        _isLoading = false;
      });
    }
  }

  Future<VideoPage> _fetchPage(int page) {
    final src = _source;
    if (src == null) {
      return Future<VideoPage>.error(StateError('TaiAV 内容源未就绪'));
    }
    if (widget.isRandom) {
      return src.fetchRandom();
    }
    return src.fetchChannelPage(
      channel: ChannelType.video,
      categoryPath: widget.path,
      page: page,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: <Widget>[
          if (widget.isRandom)
            IconButton(
              tooltip: '换一批',
              icon: const Icon(Icons.shuffle_rounded),
              onPressed: _isLoading
                  ? null
                  : () => _loadFirstPage(scrollToTop: true),
            ),
        ],
      ),
      floatingActionButton: widget.isRandom
          ? FloatingActionButton.extended(
              onPressed: _isLoading
                  ? null
                  : () => _loadFirstPage(scrollToTop: true),
              icon: const Icon(Icons.shuffle_rounded),
              label: const Text('换一批'),
            )
          : null,
      body: _buildBody(cs, tt),
    );
  }

  Widget _buildBody(ColorScheme cs, TextTheme tt) {
    if (_isLoading && _items.isEmpty) {
      return ShimmerVideoGrid(
        crossAxisCount: ResponsiveLayout.isWideScreen(context) ? 4 : 2,
      );
    }
    if (_error.isNotEmpty && _items.isEmpty) {
      return _CenteredMessage(
        icon: Icons.error_outline_rounded,
        message: _error,
        actionLabel: '重试',
        onAction: _loadFirstPage,
      );
    }
    if (_items.isEmpty) {
      return _CenteredMessage(
        icon: Icons.movie_filter_outlined,
        message: '暂无相关视频',
        actionLabel: widget.isRandom ? '换一批' : '刷新',
        onAction: _loadFirstPage,
      );
    }

    return RefreshIndicator(
      onRefresh: _loadFirstPage,
      child: CustomScrollView(
        controller: _scrollController,
        scrollCacheExtent: const ScrollCacheExtent.pixels(300),
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: <Widget>[
          if (widget.isRandom)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.md,
                AppSpacing.md,
                88,
              ),
              sliver: SliverGrid(
                delegate: SliverChildBuilderDelegate(
                  (BuildContext ctx, int idx) =>
                      _TaiavVideoCard(video: _items[idx]),
                  childCount: _items.length,
                ),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: AppSpacing.sm,
                  crossAxisSpacing: AppSpacing.sm,
                  childAspectRatio: 1.24,
                ),
              ),
            )
          else
            RetainedPageSliver(
              key: ValueKey('taiav-feed:${widget.path}'),
              items: List<VideoItem>.of(_items, growable: false),
              page: _page,
              preserveEmptyAppend: _lastLoadWasAppend,
              replacementGeneration: _replacementGeneration,
              footer: AppendPaginationFooter(
                page: _page,
                totalPages: _totalPages > 1 ? _totalPages : null,
                hasMore: _hasMore,
                loading: _isLoadingMore || _isLoading,
                error: _loadMoreError,
                onJump: _jumpToPage,
                onNext: _loadNextPage,
              ),
              gridBuilder: (List<VideoItem> pageItems) => SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.md,
                  AppSpacing.md,
                  AppSpacing.sm,
                ),
                sliver: SliverGrid(
                  delegate: SliverChildBuilderDelegate(
                    (BuildContext ctx, int idx) =>
                        _TaiavVideoCard(video: pageItems[idx]),
                    childCount: pageItems.length,
                  ),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: AppSpacing.sm,
                    crossAxisSpacing: AppSpacing.sm,
                    childAspectRatio: 1.24,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// =============================================================================
// Shared Private Components
// =============================================================================

class _TaiavVideoCard extends StatelessWidget {
  const _TaiavVideoCard({required this.video, this.rank});

  final VideoItem video;
  final int? rank;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final tokens = Theme.of(context).extension<AppColorTokens>();
    final onImage = tokens?.onImage ?? Colors.white;
    final durationStr = video.durationStr;

    return Material(
      color: context.cSurface,
      borderRadius: BorderRadius.circular(AppRadius.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => AppNavigator.toPlayer(video),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: cs.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    _TaiavCoverImage(url: video.thumbnailUrl),
                    if (rank != null)
                      Positioned(
                        left: AppSpacing.xs + 2,
                        top: AppSpacing.xs + 2,
                        child: _RankBadge(rank: rank!),
                      ),
                    if (durationStr != null && durationStr.isNotEmpty)
                      Positioned(
                        right: AppSpacing.xs + 2,
                        bottom: AppSpacing.xs + 2,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.xs + 2,
                            vertical: AppSpacing.xxs,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(AppRadius.xs),
                          ),
                          child: Text(
                            durationStr,
                            style: AppTypography.tabularDuration.copyWith(
                              color: onImage,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.sm,
                    6,
                    AppSpacing.sm,
                    6,
                  ),
                  child: Text(
                    video.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodySmall?.copyWith(
                      color: cs.onSurface,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RankBadge extends StatelessWidget {
  const _RankBadge({required this.rank});

  final int rank;

  @override
  Widget build(BuildContext context) {
    final (Color bg, Color fg) = switch (rank) {
      1 => (const Color(0xFFFFC107), const Color(0xFF1F1600)),
      2 => (const Color(0xFFC5CCD6), const Color(0xFF1A1F24)),
      3 => (const Color(0xFFCD7F32), Colors.white),
      _ => (Colors.black.withValues(alpha: 0.72), Colors.white),
    };

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs + 3,
        vertical: AppSpacing.xxs + 1,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.xs),
        boxShadow: rank <= 3
            ? const <BoxShadow>[
                BoxShadow(
                  color: Colors.black38,
                  blurRadius: 4,
                  offset: Offset(0, 1),
                ),
              ]
            : null,
      ),
      child: Text(
        '#$rank',
        style: AppTypography.tabularDuration.copyWith(
          color: fg,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _TaiavCoverImage extends StatelessWidget {
  const _TaiavCoverImage({required this.url, this.isHero = false});

  final String? url;
  final bool isHero;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final clean = url?.trim() ?? '';
    if (clean.isEmpty) {
      return ColoredBox(
        color: cs.surfaceContainerHighest,
        child: Icon(
          Icons.movie_outlined,
          color: cs.onSurfaceVariant.withValues(alpha: 0.5),
        ),
      );
    }

    return CachedNetworkImage(
      imageUrl: clean,
      fit: BoxFit.cover,
      memCacheWidth: isHero ? 720 : 360,
      fadeInDuration: const Duration(milliseconds: 120),
      placeholder: (_, _) => ColoredBox(color: cs.surfaceContainerHighest),
      errorWidget: (_, _, _) => ColoredBox(
        color: cs.surfaceContainerHighest,
        child: Icon(
          Icons.broken_image_outlined,
          color: cs.onSurfaceVariant.withValues(alpha: 0.5),
        ),
      ),
    );
  }
}

class _StickyHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _StickyHeaderDelegate({required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Material(
      elevation: overlapsContent ? 1 : 0,
      color: Colors.transparent,
      child: child,
    );
  }

  @override
  bool shouldRebuild(covariant _StickyHeaderDelegate oldDelegate) {
    return oldDelegate.height != height || oldDelegate.child != child;
  }
}

class _CenteredMessage extends StatelessWidget {
  const _CenteredMessage({
    required this.icon,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 42, color: cs.onSurfaceVariant),
            const SizedBox(height: AppSpacing.md),
            Text(
              message,
              textAlign: TextAlign.center,
              style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.md),
            FilledButton.tonal(
              onPressed: onAction,
              child: Text(actionLabel),
            ),
          ],
        ),
      ),
    );
  }
}
