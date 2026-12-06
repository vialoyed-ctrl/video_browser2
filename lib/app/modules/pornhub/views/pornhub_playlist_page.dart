import '../../../widgets/retained_page_sliver.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../data/models/pornhub_models.dart';
import '../../../services/pornhub_auth_service.dart';
import '../../../data/models/video_item.dart';
import '../../../data/sources/pornhub_source.dart';
import '../../../data/sources/video_source.dart';
import '../../../widgets/app_toast.dart';
import '../pornhub_playlist_controller.dart';
import '../widgets/pornhub_video_grid.dart';

/// 官网片单详情、真实收藏状态与 viewChunked 分页。
class PornHubPlaylistPage extends StatefulWidget {
  const PornHubPlaylistPage({super.key, required this.id, this.title = ''});
  final String id, title;
  @override
  State<PornHubPlaylistPage> createState() => _PornHubPlaylistPageState();
}

class _PornHubPlaylistPageState extends State<PornHubPlaylistPage> {
  late final PornHubPlaylistController _controller;
  bool _busy = false;
  bool _favouriteKnown = false;
  List<VideoItem> _resultSnapshot = const [];
  int? _resultPage, _resultGeneration;
  Widget? _cachedResults;
  List<VideoItem> get _videos => _controller.videos;
  PornHubPlaylistDetails? get _detail => _controller.detail;
  bool get _loading => _controller.loading;
  bool get _hasMore => _controller.hasMore;
  bool get _favourite => _controller.favourite;
  int get _page => _controller.nextPage;
  String? get _error => _controller.error;
  void _onChanged() {
    if (!mounted) return;
    setState(() {
      if (_videos.isEmpty) {
        _cachedResults = null;
        _resultSnapshot = const [];
      }
    });
  }

  Worker? _accountWorker;
  PornHubSource get _source => SourceRegistry.byId('pornhub') as PornHubSource;

  @override
  void initState() {
    super.initState();
    _controller = PornHubPlaylistController(_source, id: widget.id)
      ..addListener(_onChanged);
    if (Get.isRegistered<PornHubAuthService>()) {
      final auth = PornHubAuthService.to;
      _accountWorker = everAll(
        [auth.sessionRevision, auth.username, auth.isLoggedIn],
        (_) {
          if (!mounted) return;
          _busy = false;
          _favouriteKnown = false;
          _controller.resetAccount();
          if (auth.isLoggedIn.value) _load(reset: true);
        },
      );
    }
    _load(reset: true);
  }

  @override
  void dispose() {
    _accountWorker?.dispose();
    _controller.removeListener(_onChanged);
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load({bool reset = false, int? targetPage}) =>
      _controller.load(reset: reset, targetPage: targetPage);

  Future<void> _toggleFavourite() async {
    if (_busy || _detail == null) return;
    if (!_source.isLoggedIn) {
      AppToast.show('请先登录 PornHub');
      return;
    }
    final stamp = _source.accountStamp;
    final request = _controller.requestRevision;
    setState(() => _busy = true);
    try {
      final account = await _source.fetchPersonalPlaylistDetails(
        widget.id,
        forceRefresh: true,
      );
      if (!mounted || request != _controller.requestRevision ||
          stamp != _source.accountStamp) return;
      final result = await _source.setPlaylistFavourite(
        widget.id,
        remove: account.isFavourite,
      );
      if (!mounted || request != _controller.requestRevision ||
          stamp != _source.accountStamp) return;
      if (result.ok) {
        _favouriteKnown = true;
        if (_controller.favourite != !account.isFavourite) {
          _controller.toggleFavourite();
        }
      }
      AppToast.show(result.message);
    } catch (_) {
      if (mounted) AppToast.show('收藏片单失败，请重试');
    } finally {
      if (mounted && request == _controller.requestRevision) {
        setState(() => _busy = false);
      }
    }
  }

  late final Widget _footer = AnimatedBuilder(
    animation: _controller,
    builder: (context, _) => PornHubListFooter(
      currentPage: (_page - 1).clamp(1, 2147483647),
      onJump: (page) => _load(reset: true, targetPage: page),
      isLoadingMore: _loading,
      hasMore: _hasMore,
      errorText: _error,
      isEmpty: !_loading && _error == null && _videos.isEmpty,
      emptyHint: '片单中暂时没有可用视频',
      onLoadMore: () => _load(reset: _videos.isEmpty),
    ),
  );

  Widget _buildResults() {
    if (_cachedResults != null &&
        _resultPage == _page &&
        _resultGeneration == _controller.replacementGeneration &&
        listEquals(_resultSnapshot, _videos)) {
      return _cachedResults!;
    }
    _resultPage = _page;
    _resultGeneration = _controller.replacementGeneration;
    _resultSnapshot = List<VideoItem>.of(_videos);
    return _cachedResults = RetainedPageSliver(
      items: _resultSnapshot,
      page: (_page - 1).clamp(1, 2147483647),
      preserveEmptyAppend: _controller.lastLoadWasAppend,
      replacementGeneration: _controller.replacementGeneration,
      footer: _footer,
      gridBuilder: (pageItems) => SliverPornHubGrid(videos: pageItems),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        _detail?.playlist.title.isNotEmpty == true
            ? _detail!.playlist.title
            : widget.title,
      ),
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${_detail?.playlist.videoCount ?? 0} 个视频 · 已加载 ${_videos.length}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: _busy || _detail == null ? null : _toggleFavourite,
                icon: Icon(
                  _favourite ? Icons.favorite : Icons.favorite_border,
                  size: 18,
                ),
                label: Text(
                  _busy
                      ? '保存中…'
                      : !_favouriteKnown
                      ? '收藏管理'
                      : _favourite
                      ? '已收藏'
                      : '收藏片单',
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => _load(reset: true),
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n is ScrollUpdateNotification &&
                    n.dragDetails != null &&
                    n.metrics.extentAfter < 600) {
                  _load();
                }
                return false;
              },
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: [_buildResults()],
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
