/// PornHub「我的」Tab：**收藏 / 片单 / 历史** 三个板块。
///
/// 版面（用户最终确认）：
///   ┌ 第一行：三个板块 chip（收藏 · N / 片单 · N / 历史 · N），**固定不随内容滚动**。
///   ├ 第二行（随板块变化）：
///   │   收藏 → 「我的视频」「我的片单」两个 chip，各占整行 50%、文字居中；
///   │   片单 → 「展开」按钮 + 片单 chip（左封面小方块 + 名称·数量），
///   │          展开后变两列封面卡片，原位切换「展开 / 收起」；
///   │   历史 → 无第二行。
///   └ 内容区：视频网格 / 片单列表 / 选中片单的视频。
///
/// 账号（头像 / 用户名 / 刷新 / 退出）按用户要求**移到抽屉**，本页不再显示。
/// 板块切换按需加载：已有数据不重复请求，下拉刷新才重抓。
library;

import '../../../widgets/retained_page_sliver.dart';

import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../widgets/adaptive_card_grid.dart';

import 'package:get/get.dart';

import '../../../data/models/pornhub_models.dart';
import '../../../services/pornhub_auth_service.dart';
import '../../../data/models/video_item.dart';
import '../pornhub_controller.dart';
import '../widgets/pornhub_actions.dart';
import '../widgets/pornhub_login_form.dart';
import '../widgets/pornhub_video_grid.dart';

/// 「我的」页里的三个板块。
enum PornHubMineSection { myVideos, myPlaylists, savedPlaylists, history }

class PornHubMineTab extends StatefulWidget {
  const PornHubMineTab({super.key, this.headerOnly = false, this.bodyOnly = false});
  final bool headerOnly;
  final bool bodyOnly;

  @override
  State<PornHubMineTab> createState() => _PornHubMineTabState();
}

class _PornHubMineTabState extends State<PornHubMineTab> {
  PornHubMineSection get _section {
    final idx = _ctrl.mineSectionIndex.value;
    if (idx == 1) return PornHubMineSection.myPlaylists;
    if (idx == 2) return PornHubMineSection.savedPlaylists;
    if (idx == 3) return PornHubMineSection.history;
    return PornHubMineSection.myVideos;
  }

  bool _playlistsExpanded = false;
  PornHubMineSection? _lastScrolledSection;
  Worker? _accountWorker;
  Worker? _scrollWorker;

  final ScrollController _publicPlScroll = ScrollController();
  final Map<String, GlobalKey> _publicPlKeys = <String, GlobalKey>{};
  final ScrollController _savedPlScroll = ScrollController();
  final Map<String, GlobalKey> _savedPlKeys = <String, GlobalKey>{};

  PornHubController get _ctrl => PornHubController.to;

  @override
  void initState() {
    super.initState();
    if (Get.isRegistered<PornHubAuthService>()) {
      final auth = PornHubAuthService.to;
      _accountWorker = everAll(
        [auth.sessionRevision, auth.username, auth.isLoggedIn],
        (_) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            setState(() => _playlistsExpanded = false);
            _ensureLoaded(_section);
          });
        },
      );
    }
    _scrollWorker = everAll(
      [
        _ctrl.mineSectionIndex,
        _ctrl.selectedPublicPlaylistId,
        _ctrl.selectedSavedPlaylistId,
        _ctrl.publicPlaylists,
        _ctrl.myPlaylists,
      ],
      (_) => _syncPlaylistBarScroll(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _ensureLoaded(_section);
        _syncPlaylistBarScroll(forceInstant: true);
      }
    });
  }

  @override
  void dispose() {
    _accountWorker?.dispose();
    _scrollWorker?.dispose();
    _publicPlScroll.dispose();
    _savedPlScroll.dispose();
    super.dispose();
  }

  void _syncPlaylistBarScroll({bool forceInstant = false}) {
    final sec = _section;
    final entering = forceInstant || _lastScrolledSection != sec;
    _lastScrolledSection = sec;
    if (_playlistsExpanded) return;
    if (sec == PornHubMineSection.myPlaylists) {
      final pid = _ctrl.selectedPublicPlaylistId.value;
      if (pid != null && pid.isNotEmpty) {
        _scrollBarTo(
          scroll: _publicPlScroll,
          keys: _publicPlKeys,
          playlists: _ctrl.publicPlaylists,
          pid: pid,
          instant: entering,
        );
      }
    } else if (sec == PornHubMineSection.savedPlaylists) {
      final pid = _ctrl.selectedSavedPlaylistId.value;
      if (pid != null && pid.isNotEmpty) {
        _scrollBarTo(
          scroll: _savedPlScroll,
          keys: _savedPlKeys,
          playlists: _ctrl.myPlaylists,
          pid: pid,
          instant: entering,
        );
      }
    }
  }

  void _scrollBarTo({
    required ScrollController scroll,
    required Map<String, GlobalKey> keys,
    required List<PornHubPlaylist> playlists,
    required String pid,
    required bool instant,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _playlistsExpanded) return;
      final ctx = keys[pid]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.35,
          duration: instant ? Duration.zero : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
        return;
      }
      if (!scroll.hasClients) return;
      final idx = playlists.indexWhere((e) => e.id == pid);
      if (idx < 0 || playlists.length <= 1) return;
      final maxExt = scroll.position.maxScrollExtent;
      if (maxExt <= 0) return;
      final ratio = (idx / (playlists.length - 1)).clamp(0.0, 1.0);
      final target = (maxExt * ratio).clamp(0.0, maxExt);
      if (instant) {
        scroll.jumpTo(target);
      } else {
        scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
        );
      }
      // Second-stage refinement once the target chip is built into viewport
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _playlistsExpanded) return;
        final ctx2 = keys[pid]?.currentContext;
        if (ctx2 != null) {
          Scrollable.ensureVisible(
            ctx2,
            alignment: 0.35,
            duration: instant ? Duration.zero : const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
          );
        }
      });
    });
  }

  void _ensureLoaded(PornHubMineSection s) {
    if (!_ctrl.isLoggedIn) return;
    switch (s) {
      case PornHubMineSection.myVideos:
        if (_ctrl.favorites.isEmpty) unawaited(_ctrl.loadFavorites());
      case PornHubMineSection.myPlaylists:
        _ctrl.selectMineSlot(section: 1);
      case PornHubMineSection.savedPlaylists:
        _ctrl.selectMineSlot(section: 2);
      case PornHubMineSection.history:
        if (_ctrl.history.isEmpty) unawaited(_ctrl.loadHistory());
    }
  }

  void _switchTo(PornHubMineSection s) {
    if (_section == s) return;
    if (_playlistsExpanded) setState(() => _playlistsExpanded = false);
    _ctrl.selectMineSlot(section: s.index);
  }

  void _selectPlaylist(String id, {required bool isPublic}) {
    _ctrl.selectMineSlot(section: isPublic ? 1 : 2, playlistId: id);
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (!_ctrl.isLoggedIn) {
        return widget.headerOnly ? const SizedBox.shrink() : const PornHubLoginForm();
      }
      final theme = Theme.of(context);
      if (widget.headerOnly) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _sectionBar(theme),
            _secondaryBar(theme),
            const Divider(height: 1),
          ],
        );
      }
      if (widget.bodyOnly) {
        return _body();
      }
      return Column(
        children: <Widget>[
          _sectionBar(theme),
          _secondaryBar(theme),
          Expanded(child: _body()),
        ],
      );
    });
  }

  /// 第一行：四栏等宽横排（我的视频 / 我的片单 / 收藏片单 / 历史记录），字号与内边距协调不折行。
  Widget _sectionBar(ThemeData theme) {
    final sec = _section;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      child: Row(
        children: <Widget>[
          Expanded(
            child: _topTabChip(
              theme,
              label: '我的视频',
              selected: sec == PornHubMineSection.myVideos,
              onTap: () => _switchTo(PornHubMineSection.myVideos),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: _topTabChip(
              theme,
              label: '我的片单',
              selected: sec == PornHubMineSection.myPlaylists,
              onTap: () => _switchTo(PornHubMineSection.myPlaylists),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: _topTabChip(
              theme,
              label: '收藏片单',
              selected: sec == PornHubMineSection.savedPlaylists,
              onTap: () => _switchTo(PornHubMineSection.savedPlaylists),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: _topTabChip(
              theme,
              label: '历史记录',
              selected: sec == PornHubMineSection.history,
              onTap: () => _switchTo(PornHubMineSection.history),
            ),
          ),
        ],
      ),
    );
  }

  Widget _secondaryBar(ThemeData theme) {
    switch (_section) {
      case PornHubMineSection.myVideos:
        return const SizedBox.shrink();
      case PornHubMineSection.myPlaylists:
        return _playlistsBar(
          theme,
          playlists: _ctrl.publicPlaylists,
          activeId: _ctrl.selectedPublicPlaylistId.value,
          isPublic: true,
          scrollCtrl: _publicPlScroll,
          keys: _publicPlKeys,
          expandedTitle: '我的片单 · ${_ctrl.publicPlaylists.length}',
        );
      case PornHubMineSection.savedPlaylists:
        return _playlistsBar(
          theme,
          playlists: _ctrl.myPlaylists,
          activeId: _ctrl.selectedSavedPlaylistId.value,
          isPublic: false,
          scrollCtrl: _savedPlScroll,
          keys: _savedPlKeys,
          expandedTitle: '收藏片单 · ${_ctrl.myPlaylists.length}',
        );
      case PornHubMineSection.history:
        return const SizedBox.shrink();
    }
  }

  Widget _playlistsBar(
    ThemeData theme, {
    required List<PornHubPlaylist> playlists,
    required String? activeId,
    required bool isPublic,
    required ScrollController scrollCtrl,
    required Map<String, GlobalKey> keys,
    required String expandedTitle,
  }) {
    if (playlists.isEmpty) return const SizedBox.shrink();
    final effectiveId = (activeId != null && playlists.any((p) => p.id == activeId))
        ? activeId
        : playlists.first.id;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 50,
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                child: _expandChip(theme),
              ),
              Expanded(
                child: _playlistsExpanded
                    ? Text(expandedTitle, style: theme.textTheme.titleSmall)
                    : ListView.separated(
                        key: ValueKey(isPublic ? 'ph_pub_pl_bar' : 'ph_sav_pl_bar'),
                        controller: scrollCtrl,
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                        itemCount: playlists.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, i) {
                          final pl = playlists[i];
                          return KeyedSubtree(
                            key: keys.putIfAbsent(pl.id, GlobalKey.new),
                            child: _playlistChip(theme, pl, selected: pl.id == effectiveId, isPublic: isPublic),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
        if (_playlistsExpanded)
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.26,
            child: AdaptiveCardGrid(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              childAspectRatio: 1.15,
              crossAxisSpacing: 6,
              mainAxisSpacing: 6,
              itemCount: playlists.length,
              itemBuilder: (_, i) => _playlistTile(
                theme,
                playlists[i],
                selected: playlists[i].id == effectiveId,
                isPublic: isPublic,
              ),
            ),
          ),
      ],
    );
  }

  Widget _topTabChip(
    ThemeData theme, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final colors = theme.colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? colors.primary : colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected ? colors.primary : colors.outlineVariant,
            width: 0.8,
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? colors.onPrimary : colors.onSurface,
            ),
          ),
        ),
      ),
    );
  }

  Widget _expandChip(ThemeData theme) {
    final colors = theme.colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => setState(() => _playlistsExpanded = !_playlistsExpanded),
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: colors.primaryContainer,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: colors.primary, width: 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _playlistsExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
              size: 16,
              color: colors.onPrimaryContainer,
            ),
            Text(
              _playlistsExpanded ? '收起' : '展开',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: colors.onPrimaryContainer,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _playlistChip(
    ThemeData theme,
    PornHubPlaylist p, {
    required bool selected,
    required bool isPublic,
  }) {
    final colors = theme.colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => _selectPlaylist(p.id, isPublic: isPublic),
      child: Container(
        padding: const EdgeInsets.fromLTRB(4, 3, 10, 3),
        decoration: BoxDecoration(
          color: selected ? colors.primary : colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? colors.primary : colors.outlineVariant,
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: _playlistCover(p, colors, 26),
            ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 140),
              child: Text(
                p.videoCount > 0 ? '${p.title} · ${p.videoCount}' : p.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  color: selected ? colors.onPrimary : colors.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _playlistTile(
    ThemeData theme,
    PornHubPlaylist p, {
    required bool selected,
    required bool isPublic,
  }) {
    final colors = theme.colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () {
        _selectPlaylist(p.id, isPublic: isPublic);
        setState(() => _playlistsExpanded = false);
      },
      child: Container(
        decoration: BoxDecoration(
          color: selected ? colors.primaryContainer : colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? colors.primary : colors.outlineVariant,
            width: selected ? 1.5 : 0.8,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _playlistCover(p, colors, 120)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
              child: Text(
                p.videoCount > 0 ? '${p.title} (${p.videoCount})' : p.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                  color: selected ? colors.onPrimaryContainer : colors.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    switch (_section) {
      case PornHubMineSection.myVideos:
        return _VideoPane(
          currentPage: _ctrl.favoritesPage.value,
          onJump: (page) => _ctrl.loadFavorites(targetPage: page),
          hasMore: _ctrl.favoritesHasMore.value,
          onLoadMore: () => _ctrl.loadFavorites(
            targetPage: _ctrl.favoritesPage.value + 1,
            append: true,
          ),
          items: _ctrl.favorites,
          loading: _ctrl.isLoadingFavorites.value,
          error: _ctrl.favoritesError.value,
          emptyHint: '还没有收藏任何视频',
          onRetry: () => _ctrl.loadFavorites(force: true),
        );
      case PornHubMineSection.myPlaylists:
        return _VideoPane(
          currentPage: _ctrl.playlistPage,
          onJump: _ctrl.jumpPlaylistPage,
          items: _ctrl.playlistVideos,
          loading: _ctrl.isLoadingPublicPlaylists.value || _ctrl.isLoadingPlaylistVideos.value,
          error: _ctrl.publicPlaylistsError.value ?? _ctrl.playlistVideosError.value,
          emptyHint: _ctrl.publicPlaylists.isEmpty ? '还没有公开片单' : '该片单还没有视频',
          hasMore: _ctrl.playlistHasMore.value,
          onLoadMore: _ctrl.loadMorePlaylistVideos,
          onRetry: () {
            final id = _ctrl.selectedPublicPlaylistId.value;
            return id == null
                ? _ctrl.loadPublicPlaylists(force: true)
                : _ctrl.loadPlaylistVideos(id, force: true);
          },
        );
      case PornHubMineSection.savedPlaylists:
        return _VideoPane(
          currentPage: _ctrl.playlistPage,
          onJump: _ctrl.jumpPlaylistPage,
          items: _ctrl.playlistVideos,
          loading: _ctrl.isLoadingMyPlaylists.value || _ctrl.isLoadingPlaylistVideos.value,
          error: _ctrl.myPlaylistsError.value ?? _ctrl.playlistVideosError.value,
          emptyHint: _ctrl.myPlaylists.isEmpty ? '还没有收藏任何片单' : '该片单还没有视频',
          hasMore: _ctrl.playlistHasMore.value,
          onLoadMore: _ctrl.loadMorePlaylistVideos,
          onRetry: () {
            final id = _ctrl.selectedSavedPlaylistId.value;
            return id == null
                ? _ctrl.loadMyPlaylists(force: true)
                : _ctrl.loadPlaylistVideos(id, force: true);
          },
        );
      case PornHubMineSection.history:
        return _VideoPane(
          currentPage: _ctrl.historyPage.value,
          onJump: (page) => _ctrl.loadHistory(targetPage: page),
          hasMore: _ctrl.historyHasMore.value,
          onLoadMore: () => _ctrl.loadHistory(
            targetPage: _ctrl.historyPage.value + 1,
            append: true,
          ),
          items: _ctrl.history,
          loading: _ctrl.isLoadingHistory.value,
          error: _ctrl.historyError.value,
          emptyHint: '还没有观看记录',
          onRetry: () => _ctrl.loadHistory(force: true),
        );
    }
  }
}

/// 片单封面：有图用图（带 PH Referer），无图用纯色方块 + 名称首字母兜底。
///
/// 不用「无封面」来过滤空片单 —— 实测封面数在两次抓取间会变，不可靠；
/// 空片单仍显示，并以名称首字母作为封面。
Widget _playlistCover(PornHubPlaylist p, ColorScheme colors, double size) {
  final fallback = ColoredBox(
    color: colors.primaryContainer,
    child: Center(
      child: Text(
        p.title.isEmpty ? 'P' : p.title[0].toUpperCase(),
        style: TextStyle(
          fontSize: size * 0.4,
          fontWeight: FontWeight.bold,
          color: colors.onPrimaryContainer,
        ),
      ),
    ),
  );
  final url = p.coverUrl;
  if (url == null || url.isEmpty) return fallback;
  return CachedNetworkImage(key: ValueKey(url), imageUrl: url, httpHeaders: const <String, String>{'Referer': 'https://cn.pornhub.com/'}, width: size, height: size, fit: BoxFit.cover, memCacheWidth: (size * 3).round(), memCacheHeight: (size * 3).round(), fadeInDuration: const Duration(milliseconds: 280), fadeInCurve: Curves.easeOut, fadeOutDuration: Duration.zero, placeholder: (_, _) => const ColoredBox(color: Colors.black), errorWidget: (_, _, _) => const ColoredBox(color: Colors.black));
}

/// 视频网格面板（收藏视频 / 片单视频 / 历史共用）。
class _VideoPane extends StatelessWidget {
  const _VideoPane({
    required this.items,
    this.currentPage = 1,
    this.onJump,
    required this.loading,
    required this.error,
    required this.emptyHint,
    required this.onRetry,
    this.hasMore = false,
    this.onLoadMore,
  });

  final bool hasMore;
  final VoidCallback? onLoadMore;
  final List<VideoItem> items;
  final int currentPage;
  final ValueChanged<int>? onJump;
  final bool loading;
  final String? error;
  final String emptyHint;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRetry,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.depth == 0 &&
              notification is ScrollUpdateNotification &&
              notification.dragDetails != null &&
              (notification.scrollDelta ?? 0) > 0 &&
              notification.metrics.extentAfter < 500 &&
              !loading &&
              hasMore &&
              error == null) {
            onLoadMore?.call();
          }
          return false;
        },
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: <Widget>[
            if (loading && items.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else ...<Widget>[
              RetainedPageSliver(
                items: List.of(items),
                page: currentPage,
                footer: PornHubListFooter(
                  isLoadingMore: loading,
                  currentPage: currentPage,
                  onJump: onJump,
                  hasMore: hasMore,
                  onLoadMore: onLoadMore,
                  errorText: items.isNotEmpty ? error : null,
                  isEmpty: items.isEmpty,
                  emptyHint: error ?? emptyHint,
                ),
                gridBuilder: (pageItems) => SliverPornHubGrid(
                  videos: pageItems,
                  onDownload: enqueuePornHubDownload,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
