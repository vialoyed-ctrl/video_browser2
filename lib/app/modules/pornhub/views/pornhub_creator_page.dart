import '../../../widgets/retained_page_sliver.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:get/get.dart';
import 'dart:async';

import '../../../data/models/pornhub_models.dart';
import '../../../data/models/video_item.dart';
import '../../../data/sources/pornhub_source.dart';
import '../../../data/sources/video_source.dart';
import '../../../widgets/app_toast.dart';
import '../pornhub_creator_controller.dart';
import '../pornhub_controller.dart';
import '../widgets/pornhub_actions.dart';
import '../widgets/pornhub_video_grid.dart';

class PornHubCreatorPage extends StatefulWidget {
  const PornHubCreatorPage({super.key, required this.name, required this.path});
  final String name;
  final String path;
  @override
  State<PornHubCreatorPage> createState() => _PornHubCreatorPageState();
}

class _PornHubCreatorPageState extends State<PornHubCreatorPage> {
  final _scroll = ScrollController();
  late final PornHubCreatorController _controller;
  bool _subBusy = false;
  bool? _subscriptionState;
  List<VideoItem> _resultSnapshot = const [];
  int? _resultPage, _resultGeneration;
  bool? _resultClips;
  Widget? _cachedResults;
  List<VideoItem> get _items => _controller.items;
  PornHubCreatorProfile? get _profile => _controller.profile;
  bool get _clips => _controller.clips;
  bool get _loading => _controller.loading;
  bool get _hasMore => _controller.hasMore;
  String? get _error => _controller.error;
  String? get _profileError => _controller.profileError;
  int get _page => _controller.nextPage;
  String? get _sitePath => _clips
      ? PornHubSource.clipsPathOf(widget.path)
      : PornHubSource.creatorVideoCandidates(widget.path).firstOrNull;
  void _onChanged() {
    if (!mounted) return;
    setState(() {
      if (_items.isEmpty) {
        _cachedResults = null;
        _resultSnapshot = const [];
      }
    });
  }

  PornHubSource get _source => SourceRegistry.byId('pornhub') as PornHubSource;
  @override
  void initState() {
    super.initState();
    _controller = PornHubCreatorController(_source, path: widget.path)
      ..addListener(_onChanged);
    _scroll.addListener(() {
      if (_scroll.hasClients &&
          _scroll.position.userScrollDirection == ScrollDirection.idle) {
        return;
      }
      if (_scroll.hasClients &&
          _scroll.position.extentAfter < 500 &&
          !_loading &&
          _hasMore &&
          _error == null) {
        _load(reset: false);
      }
    });
    _loadProfile();
    _load(reset: true);
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadProfile() => _controller.loadProfile();

  Future<void> _subscribe() async {
    if (_profile == null || _subBusy) return;
    if (!_source.isLoggedIn) {
      AppToast.show('请先登录 PornHub');
      return;
    }
    final account = _source.accountStamp;
    setState(() => _subBusy = true);
    try {
      final profile = await _source.fetchAccountCreatorProfile(widget.path);
      if (!mounted || account != _source.accountStamp) return;
      final action = profile.isSubscribed ? profile.unsubscribeUrl : profile.subscribeUrl;
      final result = await _source.setCreatorSubscription(action);
      if (!mounted || account != _source.accountStamp) return;
      if (result.ok) {
        setState(() => _subscriptionState = !profile.isSubscribed);
        if (Get.isRegistered<PornHubController>()) {
          final subscriptions = PornHubController.to.subscriptions;
          subscriptions.removeWhere((item) => item.path == profile.path);
          if (!profile.isSubscribed) {
            subscriptions.add(PornHubSubscription(
              name: profile.name.isNotEmpty ? profile.name : widget.name,
              path: profile.path,
              avatarUrl: profile.avatarUrl,
            ));
          }
        }
      }
      AppToast.show(result.message);
    } catch (_) {
      if (mounted) AppToast.show('获取订阅状态失败，请重试');
    } finally {
      if (mounted) setState(() => _subBusy = false);
    }
  }

  Future<void> _load({required bool reset, int? targetPage}) =>
      _controller.load(reset: reset, targetPage: targetPage);

  void _select(bool clips) {
    if (_clips == clips) return;
    _controller.selectClips(clips);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _load(reset: true);
  }

  late final Widget _footer = AnimatedBuilder(
    animation: _controller,
    builder: (context, _) => PornHubListFooter(
      currentPage: (_page - 1).clamp(1, 2147483647),
      onJump: (page) => _load(reset: true, targetPage: page),
      isLoadingMore: _loading,
      hasMore: _hasMore,
      errorText: _error,
      sitePath: _sitePath,
      isEmpty: _items.isEmpty,
      emptyHint: _clips ? '暂无切片' : '暂无视频',
      onLoadMore: () => _load(reset: false),
    ),
  );

  Widget _buildResults() {
    if (_cachedResults != null &&
        _resultPage == _page &&
        _resultGeneration == _controller.replacementGeneration &&
        _resultClips == _clips &&
        listEquals(_resultSnapshot, _items)) {
      return _cachedResults!;
    }
    _resultPage = _page;
    _resultGeneration = _controller.replacementGeneration;
    _resultClips = _clips;
    _resultSnapshot = List<VideoItem>.of(_items);
    return _cachedResults = RetainedPageSliver(
      items: _resultSnapshot,
      page: (_page - 1).clamp(1, 2147483647),
      preserveEmptyAppend: _controller.lastLoadWasAppend,
      replacementGeneration: _controller.replacementGeneration,
      footer: _footer,
      gridBuilder: (pageItems) => SliverPornHubGrid(
        videos: pageItems,
        onDownload: enqueuePornHubDownload,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final profile = _profile;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          profile?.name.isNotEmpty == true ? profile!.name : widget.name,
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 64,
                    height: 64,
                    child: profile?.avatarUrl != null
                        ? CachedNetworkImage(key: ValueKey(profile!.avatarUrl!), imageUrl: profile.avatarUrl!, memCacheWidth: 192, fit: BoxFit.cover, httpHeaders: const {
                              'Referer': 'https://cn.pornhub.com/',
                            }, fadeInDuration: const Duration(milliseconds: 280), fadeInCurve: Curves.easeOut, fadeOutDuration: Duration.zero, placeholder: (_, _) => const ColoredBox(color: Colors.black), errorWidget: (_, _, _) => const ColoredBox(color: Colors.black))
                        : const Icon(Icons.person, size: 40),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        profile?.videoCount == null
                            ? '创作者主页'
                            : '共 ${profile!.videoCount} 个视频',
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                FilledButton(
                  onPressed: profile == null || _subBusy ? null : _subscribe,
                  child: Text(
                    _subBusy
                        ? '处理中'
                        : _subscriptionState == true
                        ? '已订阅'
                        : _subscriptionState == false
                        ? '订阅'
                        : '订阅管理',
                  ),
                ),
              ],
            ),
          ),
          if (_profileError != null)
            TextButton(onPressed: _loadProfile, child: Text(_profileError!)),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: () => _select(false),
                  child: Text(
                    '视频',
                    style: TextStyle(
                      fontWeight: !_clips ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: TextButton(
                  onPressed: () => _select(true),
                  child: Text(
                    '切片',
                    style: TextStyle(
                      fontWeight: _clips ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 1),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                await Future.wait([_loadProfile(), _load(reset: true)]);
              },
              child: CustomScrollView(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: [
                  if (_loading && _items.isEmpty)
                    const SliverFillRemaining(
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_error != null && _items.isEmpty)
                    SliverFillRemaining(
                      child: PornHubErrorBlock(
                        message: _error!,
                        sitePath: _sitePath,
                        onRetry: () {
                          _loadProfile();
                          _load(reset: true);
                        },
                      ),
                    )
                  else ...[
                    _buildResults(),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
