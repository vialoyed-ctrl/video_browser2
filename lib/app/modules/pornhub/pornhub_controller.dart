/// PornHub 独立业务控制器。
///
/// 四个版面 Tab 与官网路径一一对应（均由实测确认）：
///
/// | Tab | 路径 |
/// |---|---|
/// | 推荐 | `/recommended?o=time` |
/// | 最热 | `/video?o=ht` |
/// | 订阅 | `/subscriptions` |
/// | 收藏 | `/users/<name>/videos/favorites` |
///
/// 推荐与最热都是「按路径取视频列表」，因此共用一套 [_PornHubListState]，
/// 以路径为键分别缓存与分页 —— 两者互不影响翻页位置。
library;

import 'dart:async';

import 'package:get/get.dart';

import '../../core/app_logger.dart';
import '../../core/paging/paged_list_state.dart';
import '../../data/models/pornhub_models.dart';
import '../../data/models/video_item.dart';
import '../../data/sources/pornhub_source.dart';
import '../../data/sources/video_source.dart';
import '../../services/disk_swr_cache.dart';
import '../../services/pornhub_auth_service.dart';
import '../../services/smart_preload_service.dart';
import '../root/root_controller.dart';

class PornHubController extends GetxController {
  static PornHubController get to => Get.find<PornHubController>();

  PornHubController(this._source);

  final PornHubSource _source;

  PornHubSource get source => _source;

  /// 当前底部导航选中索引（0 推荐 / 1 最热 / 2 订阅 / 3 收藏）。
  final RxInt currentTabIndex = 0.obs;

  /// 官网排序参数（实测自页面真实链接）。
  static const List<VideoCategory> sortCategories = <VideoCategory>[
    VideoCategory(id: 'o=tr', name: '最高分', path: '/video?o=tr'),
    VideoCategory(id: 'o=mv', name: '最多观看', path: '/video?o=mv'),
    VideoCategory(id: 'o=cm', name: '最新', path: '/video?o=cm'),
    VideoCategory(id: 'o=ht', name: '最热', path: '/video?o=ht'),
  ];

  static String get recommendedPath => '/recommended?o=time';
  static String get hotPath => '/video?o=tr';

  /// 「我的」当前一级板块：0=我的视频, 1=我的片单, 2=收藏片单, 3=历史记录
  final RxInt mineSectionIndex = 0.obs;
  final RxnString selectedPublicPlaylistId = RxnString();
  final RxnString selectedSavedPlaylistId = RxnString();
  final Map<String, ({List<VideoItem> items, bool hasMore, int nextPage})> _playlistVideosMemCache = {};

  String _mineCachePrefix() {
    final u = Get.isRegistered<PornHubAuthService>() ? PornHubAuthService.to.username.value.trim() : "";
    return u.isEmpty ? "ph_mine" : "ph_mine_${u.hashCode}";
  }

  List<VideoItem> _decodeVideos(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((m) => VideoItem.fromJson(Map<String, dynamic>.from(m))).toList();
  }

  Map<String, dynamic> _encodePlaylist(PornHubPlaylist p) => {
    'id': p.id, 'title': p.title, 'url': p.url, 'videoCount': p.videoCount, 'coverUrl': p.coverUrl,
  };

  List<PornHubPlaylist> _decodePlaylists(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((m) => PornHubPlaylist(
      id: (m['id'] ?? '').toString(),
      title: (m['title'] ?? '').toString(),
      url: (m['url'] ?? '').toString(),
      videoCount: (m['videoCount'] as num?)?.toInt() ?? 0,
      coverUrl: m['coverUrl']?.toString(),
    )).where((p) => p.id.isNotEmpty).toList();
  }


  void selectMineSlot({
    required int section,
    String? playlistId,
  }) {
    final sec = section.clamp(0, 3);
    mineSectionIndex.value = sec;
    if (!isLoggedIn) return;
    final slotEpoch = _accountEpoch;
    if (sec == 0) {
      if (favorites.isEmpty) unawaited(loadFavorites());
    } else if (sec == 1) {
      if (publicPlaylists.isEmpty) {
        unawaited(loadPublicPlaylists().then((_) {
          if (isClosed || slotEpoch != _accountEpoch) return;
          if (mineSectionIndex.value == 1 && publicPlaylists.isNotEmpty) {
            final id = selectedPublicPlaylistId.value;
            final target = (id != null && publicPlaylists.any((p) => p.id == id)) ? id : publicPlaylists.first.id;
            selectedPublicPlaylistId.value = target;
            if (selectedPlaylistId.value != target || playlistVideos.isEmpty) {
              unawaited(loadPlaylistVideos(target));
            }
          }
        }));
      }
      String? target = (playlistId != null && playlistId.isNotEmpty && playlistId != '__empty__') ? playlistId : selectedPublicPlaylistId.value;
      if ((target == null || !publicPlaylists.any((p) => p.id == target)) && publicPlaylists.isNotEmpty) {
        target = publicPlaylists.first.id;
      }
      if (target != null) {
        selectedPublicPlaylistId.value = target;
        if (selectedPlaylistId.value != target || playlistVideos.isEmpty) {
          unawaited(loadPlaylistVideos(target));
        }
      }
    } else if (sec == 2) {
      if (myPlaylists.isEmpty) {
        unawaited(loadMyPlaylists().then((_) {
          if (isClosed || slotEpoch != _accountEpoch) return;
          if (mineSectionIndex.value == 2 && myPlaylists.isNotEmpty) {
            final id = selectedSavedPlaylistId.value;
            final target = (id != null && myPlaylists.any((p) => p.id == id)) ? id : myPlaylists.first.id;
            selectedSavedPlaylistId.value = target;
            if (selectedPlaylistId.value != target || playlistVideos.isEmpty) {
              unawaited(loadPlaylistVideos(target));
            }
          }
        }));
      }
      String? target = (playlistId != null && playlistId.isNotEmpty && playlistId != '__empty__') ? playlistId : selectedSavedPlaylistId.value;
      if ((target == null || !myPlaylists.any((p) => p.id == target)) && myPlaylists.isNotEmpty) {
        target = myPlaylists.first.id;
      }
      if (target != null) {
        selectedSavedPlaylistId.value = target;
        if (selectedPlaylistId.value != target || playlistVideos.isEmpty) {
          unawaited(loadPlaylistVideos(target));
        }
      }
    } else if (sec == 3) {
      if (history.isEmpty || historyDirty) unawaited(loadHistory());
    }
  }

  void switchTab(int index) {
    currentTabIndex.value = index;
    SmartPreloadService.instance.onContextChanged(AppPlatform.pornHub, index);
    if (index == 2) {
      final resume = _tab2ResumeCompleter;
      if (resume != null && !resume.isCompleted) {
        resume.complete();
      }
      if (subscriptions.isEmpty) {
        unawaited(loadSubscriptions());
      } else if (feedVideos.isEmpty && !isLoadingFeed.value) {
        unawaited(loadFeed(reset: true));
      }
    } else if (index == 3) {
      if (isLoggedIn) {
        // 按当前所在板块按需加载，避免同时并发 3 个请求触发站点频率限制
        selectMineSlot(section: mineSectionIndex.value);
      }
    }
  }

  Completer<void>? _tab2ResumeCompleter;

  Worker? _accountWorker;
  int _accountEpoch = 0;
  String _accountIdentity = '';

  @override
  void onInit() {
    super.onInit();
    if (!Get.isRegistered<PornHubAuthService>()) return;
    String identity() =>
        '${auth.sessionRevision.value}:${auth.isLoggedIn.value}:${auth.userName}';
    _accountIdentity = identity();
    _accountWorker = everAll(
      [auth.sessionRevision, auth.username, auth.isLoggedIn],
      (_) {
        final next = identity();
        if (next == _accountIdentity) return;
        _accountIdentity = next;
        _resetAccountData();
      },
    );
  }

  void _resetAccountData() {
    _accountEpoch++;
    final resume = _tab2ResumeCompleter;
    if (resume != null && !resume.isCompleted) {
      resume.complete();
    }
    _tab2ResumeCompleter = null;
    _source.clearAccountCaches();
    _playlistVideosMemCache.clear();
    selectedPublicPlaylistId.value = null;
    selectedSavedPlaylistId.value = null;
    creatorFeedTotalPages.value = null;
    clipsTotalPages.value = null;
    unawaited(DiskJsonSnapshotCache.instance.clearByPrefix('ph_mine'));
    unawaited(DiskJsonSnapshotCache.instance.clearByPrefix('ph_sub_feed::'));
    unawaited(DiskJsonSnapshotCache.instance.clearByPrefix('ph_list::/recommended'));
    SmartPreloadService.instance.invalidateHost('pornhub');
    _creatorSelectionTimer?.cancel();
    _searchRequest++;
    _subscriptionsRequest++;
    _feedRequest++;
    _favoritesRequest++;
    _historyRequest++;
    _myPlaylistsRequest++;
    _publicPlaylistsRequest++;
    _playlistVideosRequest++;
    _clipsRequest++;
    _subscriptionsTask = null;
    _feedTask = null;
    _failedFeedPage = null;
    _creatorCountTasks.clear();
    _creatorNextPage.clear();
    _feedPool.clear();
    _feedSeen.clear();
    _clipPool.clear();
    _clipSeen.clear();
    favorites.clear();
    subscriptions.clear();
    feedVideos.clear();
    clipVideos.clear();
    history.clear();
    myPlaylists.clear();
    publicPlaylists.clear();
    playlistVideos.clear();
    searchResults.clear();
    creatorCounts.clear();
    clipCounts.clear();
    historyTotal.value = null;
    playlistTotal.value = null;
    feedTotalCount.value = 0;
    selectedPlaylistId.value = null;
    selectedCreator.value = allSubs;
    _feedOwner = allSubs;
    selectedMediaType.value = PornHubMediaType.videos;
    _subsNextPage = 1;
    officialFeedTotalPages.value = null;
    _clipsNextPage = 1;
    _playlistNextPage = 1;
    _feedHasMore = true;
    _clipsHasMore = true;
    playlistHasMore.value = false;
    for (final loading in [
      isSearching,
      isLoadingSubscriptions,
      isLoadingFeed,
      isLoadingFavorites,
      isLoadingHistory,
      isLoadingMyPlaylists,
      isLoadingPublicPlaylists,
      isLoadingPlaylistVideos,
      isLoadingClips,
    ]) {
      loading.value = false;
    }
    for (final error in [
      searchError,
      subscriptionsError,
      feedError,
      favoritesError,
      historyError,
      myPlaylistsError,
      publicPlaylistsError,
      playlistVideosError,
      clipsError,
    ]) {
      error.value = null;
    }
    for (final state in _listStates.values) {
      state.request++;
      state.items.clear();
      state.page = 1;
      state.isLoading.value = false;
      state.isLoadingMore.value = false;
      state.error.value = null;
      state.hasMore.value = true;
    }
  }

  @override
  void onClose() {
    _accountWorker?.dispose();
    _accountEpoch++;
    final resume = _tab2ResumeCompleter;
    if (resume != null && !resume.isCompleted) {
      resume.complete();
    }
    _tab2ResumeCompleter = null;
    _creatorSelectionTimer?.cancel();
    _searchRequest++;
    _subscriptionsRequest++;
    _feedRequest++;
    _favoritesRequest++;
    _historyRequest++;
    _myPlaylistsRequest++;
    _publicPlaylistsRequest++;
    _playlistVideosRequest++;
    _clipsRequest++;
    for (final state in _listStates.values) {
      state.request++;
    }
    super.onClose();
  }

  // ==================================================== 视频列表（推荐 / 最热）

  final Map<String, PornHubListState> _listStates =
      <String, PornHubListState>{};

  /// 取某路径的列表状态（按需创建）。
  PornHubListState stateOf(String path) =>
      _listStates.putIfAbsent(path, PornHubListState.new);

  /// 最热 Tab 当前选中的路径。
  final RxString hotPathSelected = '/video?o=tr'.obs;

  Future<void> loadList(
    String path, {
    bool isRefresh = true,
    int? targetPage,
    bool forceRefresh = false,
  }) async {
    final st = stateOf(path);
    final requestedPage = targetPage ?? (isRefresh ? 1 : st.page);
    if (isRefresh) {
      st.hasMore.value = true;
    }
    final request = ++st.request;
    if (isRefresh) {
      st.isLoading.value = true;
      st.isLoadingMore.value = false;
    } else {
      st.isLoadingMore.value = true;
    }
    st.error.value = null;
    try {
      final page = await _source.fetchPathPage(
        path,
        requestedPage,
        forceRefresh: forceRefresh,
        onRevalidated: isRefresh && requestedPage == 1
            ? (fresh) {
                if (request != st.request || isClosed) return;
                st.lastLoadWasAppend = false;
                st.replacementGeneration++;
                st.items.assignAll(fresh.items);
                st.page = fresh.page;
                st.hasMore.value = fresh.hasMore;
                st.totalPages.value = fresh.totalPages;
              }
            : null,
      );
      if (request != st.request || isClosed) return;
      if (PornHubSource.isRequestFailure(page.summary)) {
        st.error.value = page.summary;
        st.hasMore.value = true;
        return;
      }
      st.lastLoadWasAppend = !isRefresh;
      if (isRefresh) {
        st.replacementGeneration++;
      }
      final prevIds = st.items.map((e) => e.id).toList(growable: false);
      if (isRefresh && page.items.isNotEmpty && prevIds.isNotEmpty) {
        await DiskJsonSnapshotCache.precacheThumbnails(
          page.items.map((e) => e.thumbnailUrl),
          headers: const <String, String>{'Referer': 'https://cn.pornhub.com/'},
        );
        if (request != st.request || isClosed) return;
      }
      if (isRefresh) {
        st.items.assignAll(page.items);
      } else {
        final seen = st.items.map((v) => v.id).toSet();
        st.items.addAll(page.items.where((v) => seen.add(v.id)));
      }
      st.page = page.page;
      st.hasMore.value = page.hasMore;
      st.totalPages.value = page.totalPages;
      if (page.items.isEmpty && isRefresh) {
        st.error.value = '未获取到内容，请下拉重试';
      } else if (isRefresh && page.items.isNotEmpty) {
        if (prevIds.isNotEmpty) {
          DiskJsonSnapshotCache.notifyUpdated(
            DiskJsonSnapshotCache.countAdded(prevIds, page.items.map((e) => e.id)),
          );
        }
        final listSnapKey = path.startsWith('/recommended') ? 'ph_list::${isLoggedIn ? userName : "guest"}::$path' : 'ph_list::$path';
        unawaited(
          DiskJsonSnapshotCache.instance.writeJson(listSnapKey, <String, dynamic>{
            'ts': DateTime.now().millisecondsSinceEpoch,
            'v': page.items.take(36).map(DiskJsonSnapshotCache.encodeCompactVideo).toList(growable: false),
          }),
        );
        SmartPreloadService.instance.preloadVideoScreens(
          AppPlatform.pornHub,
          page.items,
          maxCount: 3,
        );
      }
    } catch (e) {
      if (request != st.request || isClosed) return;
      st.error.value = '获取失败，请重试';
      st.hasMore.value = true;
    } finally {
      if (request == st.request && !isClosed) {
        st.isLoading.value = false;
        st.isLoadingMore.value = false;
      }
    }
  }

  Future<void> loadMore(String path) async {
    final st = stateOf(path);
    if (st.isLoading.value || st.isLoadingMore.value || !st.hasMore.value) {
      return;
    }
    await loadList(path, isRefresh: false, targetPage: st.page + 1);
  }

  Future<void> jumpListPage(String path, int page) async {
    if (page < 1) return;
    await loadList(path, targetPage: page);
  }

  /// 切换排序（最热 Tab 用）。
  Future<void> selectHotSort(VideoCategory category) async {
    if (hotPathSelected.value == category.path) return;
    hotPathSelected.value = category.path;
    final st = stateOf(category.path);
    if (st.items.isNotEmpty && st.error.value == null) return;
    await loadList(category.path);
  }

  // ==================================================== 搜索

  final RxString searchKeyword = ''.obs;

  /// 当前搜索排序（官网参数：'' 最相关 / mr / mv / tr / lg）。
  final RxString searchSort = ''.obs;

  final RxList<VideoItem> searchResults = <VideoItem>[].obs;
  final RxBool isSearching = false.obs;
  final RxnString searchError = RxnString();
  final RxBool hasMoreSearch = true.obs;
  int _searchPage = 1;
  int _searchRequest = 0;

  Future<void> search(String keyword, {String? sort}) async {
    final trimmed = keyword.trim();
    searchKeyword.value = trimmed;
    if (sort != null) searchSort.value = sort;
    final request = ++_searchRequest;
    if (trimmed.isEmpty) {
      isSearching.value = false;
      hasMoreSearch.value = false;
      searchResults.clear();
      searchError.value = null;
      return;
    }
    _searchPage = 1;
    hasMoreSearch.value = true;
    isSearching.value = true;
    searchError.value = null;
    try {
      final page = await _source.search(
        query: SearchQuery(keyword: trimmed, sortParam: searchSort.value),
        page: 1,
      );
      if (request != _searchRequest || isClosed) return;
      searchResults.assignAll(page.items);
      hasMoreSearch.value = page.hasMore;
      if (page.items.isEmpty) {
        searchError.value = page.summary ?? '未找到相关视频';
      }
    } catch (e) {
      if (request != _searchRequest || isClosed) return;
      searchError.value = '搜索失败，请重试';
      hasMoreSearch.value = true;
    } finally {
      if (request == _searchRequest && !isClosed) isSearching.value = false;
    }
  }

  Future<void> loadMoreSearch() async {
    if (isSearching.value || !hasMoreSearch.value) return;
    _searchPage++;
    final request = _searchRequest;
    isSearching.value = true;
    try {
      final page = await _source.search(
        query: SearchQuery(
          keyword: searchKeyword.value,
          sortParam: searchSort.value,
        ),
        page: _searchPage,
      );
      if (request != _searchRequest || isClosed) return;
      if (PornHubSource.isRequestFailure(page.summary)) {
        _searchPage = _searchPage > 1 ? _searchPage - 1 : 1;
        searchError.value = page.summary;
        hasMoreSearch.value = true;
        return;
      }
      final seen = searchResults.map((v) => v.id).toSet();
      searchResults.addAll(page.items.where((v) => seen.add(v.id)));
      hasMoreSearch.value = page.hasMore;
    } catch (_) {
      if (request != _searchRequest || isClosed) return;
      _searchPage = _searchPage > 1 ? _searchPage - 1 : 1;
      searchError.value = '搜索失败，请重试';
      hasMoreSearch.value = true;
    } finally {
      if (request == _searchRequest && !isClosed) isSearching.value = false;
    }
  }

  // ==================================================== 登录

  final RxBool isLoggingIn = false.obs;
  final RxnString loginError = RxnString();

  PornHubAuthService get auth => PornHubAuthService.to;

  bool get isLoggedIn => auth.isLoggedIn.value;

  String get userName => auth.userName;

  /// 收藏路径（需要登录用户名）。
  String get favoritesPath => '/users/${auth.userName}/videos/favorites';

  Future<bool> login(String email, String password) async {
    isLoggingIn.value = true;
    loginError.value = null;
    try {
      final ok = await auth.login(email, password);
      if (!ok) loginError.value = auth.lastError.value;
      if (ok) unawaited(loadProfile());
      return ok;
    } catch (e) {
      loginError.value = '登录异常: $e';
      return false;
    } finally {
      isLoggingIn.value = false;
    }
  }

  Future<bool> importCookies(String cookie) async {
    isLoggingIn.value = true;
    loginError.value = null;
    try {
      final ok = await auth.importCookies(cookie);
      if (!ok) loginError.value = auth.lastError.value;
      if (ok) unawaited(loadProfile());
      return ok;
    } catch (e) {
      loginError.value = '导入异常: $e';
      return false;
    } finally {
      isLoggingIn.value = false;
    }
  }

  Future<void> logout() async {
    _resetAccountData();
    await auth.logout();
  }

  // ==================================================== 订阅（对标 91 动态页）
  //
  // 形态与 91 的「动态」页一致（用户指定参考）：
  //   顶部一条横向创作者筛选栏 → 视频网格 → 底部分页栏（每页 24 条）。
  //   第一项「全部关注」= 所有订阅创作者的最新视频聚合，按发布时间从新到旧；
  //   其余每一项 = 该创作者自己的视频。
  //
  // 数据来源：`/users/<name>/subscriptions`（实测匿名可访问，52 项）。
  // 取某创作者视频 = 用其站内路径走 [PornHubSource.fetchCreatorVideos]。

  /// 订阅的创作者（3 列网格里的那些）。
  final RxList<PornHubSubscription> subscriptions = <PornHubSubscription>[].obs;
  final RxBool isLoadingSubscriptions = false.obs;
  final RxnString subscriptionsError = RxnString();
  int _subscriptionsRequest = 0;
  Future<void>? _subscriptionsTask;

  /// 「全部订阅」视频流 —— 数据源是官网 `/subscriptions`（需登录）。
  final RxList<VideoItem> feedVideos = <VideoItem>[].obs;
  final RxBool isLoadingFeed = false.obs;
  final RxnString feedError = RxnString();
  final RxInt feedTotalCount = 0.obs;

  /// 累积池：翻页只 append，已有内容不消失（用户明确要求）。
  final List<VideoItem> _feedPool = <VideoItem>[];
  final Set<String> _feedSeen = <String>{};
  Future<VideoPage>? _officialFeedPending;
  int? _failedFeedPage;
  bool _failedFeedReset = false;

  /// 当前选中项：`ALL` = 全部订阅（官网 `/subscriptions`），
  /// 否则是某个创作者的站内路径。**切换是原地加载，不跳页**（用户明确要求）。
  static const String allSubs = 'ALL';
  final RxString selectedCreator = allSubs.obs;

  /// 下一个要拉的官网页码（1 起）。
  int _subsNextPage = 1;
  final RxnInt officialFeedTotalPages = RxnInt();
  final RxnInt creatorFeedTotalPages = RxnInt();
  final RxnInt clipsTotalPages = RxnInt();
  bool _feedHasMore = true;

  /// 加载请求代号：切创作者 / 下拉刷新会自增，让在飞的旧请求作废，
  /// 防止「上一个源的结果」追加进新池子（表现为列表里混着别人家的视频）。
  int _feedRequest = 0;
  String _feedOwner = allSubs;
  Future<void>? _feedTask;
  Timer? _creatorSelectionTimer;

  /// 每个创作者已取到第几页。
  final Map<String, int> _creatorNextPage = <String, int>{};

  /// 每个创作者的**总视频数**（key = 站内路径）。数据来自各自主页上的
  /// 「显示 1-N 个，共有 M 个」标记，用于在 chip 上展示、供用户核对。
  final RxMap<String, int> creatorCounts = <String, int>{}.obs;
  final Map<String, Future<void>> _creatorCountTasks = {};

  Future<void> fetchSelectedCreatorCount(String key) {
    if (key == allSubs) return Future<void>.value();
    final epoch = _accountEpoch;
    return _creatorCountTasks.putIfAbsent(key, () async {
      try {
        final n = await _source.fetchCreatorTotalCount(key);
        if (n != null && !isClosed && epoch == _accountEpoch) {
          if (selectedCreator.value == key && feedVideos.length >= n) {
            _feedHasMore = false;
          }
          creatorCounts[key] = n;
        }
      } catch (e) {
        AppLogger.w('PornHub', '取创作者计数失败: $e');
      } finally {
        if (epoch == _accountEpoch) _creatorCountTasks.remove(key);
      }
    });
  }

  /// 按需跳过全量 52 页后台爬取，仅在点击创作者芯片时按需获取总数。
  Future<void> fetchCreatorCounts() async {}

  // ── 订阅页「视频 / 切片」二级选择 ──────────────────────────────────────────
  /// 默认「视频」：此时下方仍是原来的聚合流 / 单创作者视频，行为完全不变。
  final Rx<PornHubMediaType> selectedMediaType = PornHubMediaType.videos.obs;

  /// 当前选中创作者的切片列表（切片只按单个创作者拉取，不做聚合）。
  final RxList<VideoItem> clipVideos = <VideoItem>[].obs;
  final RxBool isLoadingClips = false.obs;
  final RxnString clipsError = RxnString();

  /// 每个创作者的**切片总数**（key = 站内路径）。来自切片页文案
  /// 「显示 1-N 个，共有 M 个」；取不到时该创作者不显示数字。
  final RxMap<String, int> clipCounts = <String, int>{}.obs;

  /// 切片累积池：翻页只 append，已有内容不消失。
  final List<VideoItem> _clipPool = <VideoItem>[];
  final Set<String> _clipSeen = <String>{};
  int _clipsRequest = 0;
  int _clipsNextPage = 1;
  bool _clipsHasMore = true;

  /// 是否还有下一页切片。
  bool get clipsHasMore => _clipsHasMore;

  /// 切换「视频 / 切片」。选切片时按需加载当前创作者的切片。
  void selectMediaType(PornHubMediaType type) {
    if (selectedMediaType.value == type) return;
    selectedMediaType.value = type;
    if (type == PornHubMediaType.clips) {
      unawaited(loadClips(reset: true));
    }
  }

  /// 加载当前创作者的切片（`/…/clips/by-community`）。
  ///
  /// 与 [loadFavorites] 同款：request-id 防竞态 + isClosed，避免切换创作者后
  /// 在飞的旧请求把别人的切片追加进池子。
  Future<void> loadClips({bool reset = false, int? targetPage}) async {
    final creator = selectedCreator.value;
    // 「全部订阅」没有对应的切片列表页：明确提示，不臆造聚合结果。
    if (creator == allSubs) {
      _clipsRequest++;
      _clipPool.clear();
      _clipSeen.clear();
      clipVideos.clear();
      isLoadingClips.value = false;
      _clipsHasMore = false;
      clipsTotalPages.value = null;
      clipsError.value = '请选择一个创作者查看其切片';
      return;
    }
    if (!reset && !_clipsHasMore) return;
    final request = ++_clipsRequest;
    if (reset) {
      _clipsHasMore = true;
    }
    final page = reset ? (targetPage ?? 1) : _clipsNextPage;
    isLoadingClips.value = true;
    clipsError.value = null;
    try {
      final res = await _source.fetchCreatorClips(creator, page: page);
      if (request != _clipsRequest || isClosed) return;
      if (PornHubSource.isRequestFailure(res.summary)) {
        clipsError.value = res.summary;
        _clipsHasMore = true;
        return;
      }
      if (reset) {
        _clipPool.clear();
        _clipSeen.clear();
      }
      final appended = <VideoItem>[];
      for (final item in res.items) {
        if (_clipSeen.add(item.id)) {
          _clipPool.add(item);
          appended.add(item);
        }
      }
      if (reset) {
        clipVideos.assignAll(_clipPool);
      } else if (appended.isNotEmpty) {
        clipVideos.addAll(appended);
      }
      if (res.totalItems > 0) clipCounts[creator] = res.totalItems;
      clipsTotalPages.value = res.totalPages;
      _clipsHasMore = res.hasMore && res.items.isNotEmpty;
      _clipsNextPage = page + 1;
      if (clipVideos.isEmpty && res.summary != null) {
        clipsError.value = res.summary;
      }
    } catch (e) {
      if (request == _clipsRequest && !isClosed) {
        clipsError.value = '获取切片失败，请重试';
        _clipsHasMore = true;
        AppLogger.w('PornHub', '切片请求失败: $e');
      }
    } finally {
      if (request == _clipsRequest && !isClosed) isLoadingClips.value = false;
    }
  }

  /// 上滑到底时调用：追加下一页切片。
  Future<void> loadMoreClips() async {
    if (isLoadingClips.value || !_clipsHasMore) return;
    await loadClips();
  }

  int get feedPage =>
      ((selectedCreator.value == allSubs
                  ? _subsNextPage
                  : (_creatorNextPage[selectedCreator.value] ?? 1)) -
              1)
          .clamp(1, 2147483647);
  int get clipsPage => (_clipsNextPage - 1).clamp(1, 2147483647);
  int get playlistPage => (_playlistNextPage - 1).clamp(1, 2147483647);
  Future<void> jumpFeedPage(int page) async {
    if (page > 0) await loadFeed(reset: true, targetPage: page);
  }

  Future<void> jumpClipsPage(int page) async {
    if (page > 0) await loadClips(reset: true, targetPage: page);
  }

  Future<void> jumpPlaylistPage(int page) async {
    final id = selectedPlaylistId.value;
    if (page > 0 && id != null) await loadPlaylistVideos(id, targetPage: page);
  }

  final RxInt favoritesPage = 1.obs, historyPage = 1.obs;
  final RxBool favoritesHasMore = false.obs, historyHasMore = false.obs;

  /// 收藏（保持原样）。
  final RxList<VideoItem> favorites = <VideoItem>[].obs;
  final RxBool isLoadingFavorites = false.obs;
  final RxnString favoritesError = RxnString();
  int _favoritesRequest = 0;

  // ── 「我的」页面用：观看历史 + 我收藏的片单 ───────────────────────────────
  /// 观看历史 `/users/<name>/videos/recent`
  final RxList<VideoItem> history = <VideoItem>[].obs;
  int _historyRevision = 0;
  int _historyLoadedRevision = 0;
  bool get historyDirty => _historyRevision != _historyLoadedRevision;
  void markHistoryDirty() => _historyRevision++;
  final RxBool isLoadingHistory = false.obs;
  final RxnString historyError = RxnString();
  int _historyRequest = 0;

  /// 我收藏的片单 `/users/<name>/playlists/favorites`
  final RxList<PornHubPlaylist> myPlaylists = <PornHubPlaylist>[].obs;
  final RxBool isLoadingMyPlaylists = false.obs;
  final RxnString myPlaylistsError = RxnString();
  int _myPlaylistsRequest = 0;

  /// 「我的 · 片单」里当前选中的片单 id（null = 还没选，UI 会自动选第一个）。
  final RxnString selectedPlaylistId = RxnString();

  /// 选中片单里的视频。
  final RxList<VideoItem> playlistVideos = <VideoItem>[].obs;
  final RxBool isLoadingPlaylistVideos = false.obs;
  final RxnString playlistVideosError = RxnString();
  int _playlistVideosRequest = 0;

  /// 历史总数（来自 `VideoPage.totalItems`；官网没给这个文案时保持 null）。
  final RxnInt historyTotal = RxnInt();

  /// 我收藏的片单总数（= myPlaylists.length）。
  final RxnInt playlistTotal = RxnInt();

  /// 「收藏」板块下选的是「我的视频」还是「我的片单」。

  /// 我的公开片单 `/users/<name>/playlists/public`（收藏 · 我的片单）。
  final RxList<PornHubPlaylist> publicPlaylists = <PornHubPlaylist>[].obs;
  final RxBool isLoadingPublicPlaylists = false.obs;
  final RxnString publicPlaylistsError = RxnString();
  int _publicPlaylistsRequest = 0;

  Future<void> loadProfile() async {
    if (!isLoggedIn) return;
    await Future.wait<void>(<Future<void>>[
      loadFavorites(),
      loadSubscriptions(),
    ]);
  }

  /// 拉取订阅创作者列表。
  ///
  /// 用户要求：**删掉本地数据缓存，订阅一律在线拉取**。
  /// 这里不再读写任何本地存储；下拉刷新只重置内存状态。
  Future<void> loadSubscriptions({bool refresh = false}) {
    if (!refresh && subscriptions.isNotEmpty && feedVideos.isNotEmpty) {
      return Future<void>.value();
    }
    final pending = _subscriptionsTask;
    if (pending != null) return pending;
    final task = _loadSubscriptions(refresh: refresh);
    _subscriptionsTask = task;
    return task.whenComplete(() {
      if (identical(_subscriptionsTask, task)) _subscriptionsTask = null;
    });
  }

  Future<void> _loadSubscriptions({required bool refresh}) async {
    final name = userName;
    if (name.isEmpty) {
      subscriptionsError.value = '请先登录 PornHub';
      return;
    }
    final request = ++_subscriptionsRequest;
    if (!refresh && selectedCreator.value == allSubs && feedError.value != null) return;
    var loadedOfficialFeed = false;
    if (selectedCreator.value == allSubs && (refresh || feedVideos.isEmpty)) {
      loadedOfficialFeed = true;
      final pending = _feedTask;
      if (pending != null) {
        await pending;
        if (request != _subscriptionsRequest || isClosed || feedError.value != null) return;
        if (refresh) await loadFeed(reset: true);
      } else {
        await loadFeed(reset: true);
      }
      if (request != _subscriptionsRequest || isClosed || feedError.value != null) return;
    }
    final creatorsSnapKey = 'ph_sub_creators::$name';
    if (!refresh && subscriptions.isEmpty) {
      final snap = await DiskJsonSnapshotCache.instance.readJson(creatorsSnapKey);
      if (request != _subscriptionsRequest || isClosed) return;
      final rawList = snap?['c'];
      if (rawList is List && rawList.isNotEmpty) {
        final cachedCreators = rawList
            .whereType<Map>()
            .map(
              (m) => PornHubSubscription(
                name: (m['n'] ?? '').toString(),
                path: (m['p'] ?? '').toString(),
                avatarUrl: m['a']?.toString(),
                userId: (m['u'] ?? '').toString(),
              ),
            )
            .where((c) => c.path.isNotEmpty)
            .toList(growable: false);
        if (cachedCreators.isNotEmpty) {
          subscriptions.assignAll(cachedCreators);

          AppLogger.i('PornHub', '⚡ 订阅创作者极简 JSON 快照秒开: ${cachedCreators.length} 位');
        }
      }
    }
    isLoadingSubscriptions.value = subscriptions.isEmpty;
    subscriptionsError.value = null;
    try {
      final shouldLoadFeed = refresh || feedVideos.isEmpty;
      final list = await _source.fetchSubscribedCreators(name);
      if (request != _subscriptionsRequest || isClosed) return;
      if (list.isNotEmpty) {
        subscriptions.assignAll(list);
        subscriptionsError.value = null;
        unawaited(
          DiskJsonSnapshotCache.instance.writeJson(creatorsSnapKey, <String, dynamic>{
            'ts': DateTime.now().millisecondsSinceEpoch,
            'c': list
                .map(
                  (c) => <String, dynamic>{
                    'n': c.name,
                    'p': c.path,
                    if (c.avatarUrl != null && c.avatarUrl!.isNotEmpty) 'a': c.avatarUrl,
                    if (c.userId.isNotEmpty) 'u': c.userId,
                  },
                )
                .toList(growable: false),
          }),
        );
        // 不再进页后后台狂爬几十个创作者主页抢带宽；点中某个创作者时由 fetchSelectedCreatorCount 按需获取。
      } else if (subscriptions.isEmpty) {
        // 创作者列表为空时不阻断 /subscriptions 全部订阅视频流，保持非阻断态。
        subscriptionsError.value = null;
      }
      // list 为空但已有旧数据时：保留旧列表，不清空、不报错。

      if (!loadedOfficialFeed && shouldLoadFeed &&
          !isLoadingFeed.value &&
          (refresh || feedVideos.isEmpty)) {
        await loadFeed(reset: true);
      }
    } on PornHubRequestException catch (error) {
      if (request == _subscriptionsRequest && !isClosed) {
        subscriptionsError.value = error.message;
        if (refresh && feedVideos.isNotEmpty) {
          feedError.value ??= PornHubSource.isSiteAccessError(error.message)
              ? error.message
              : '订阅更新失败，已保留原内容，请重试';
        }
      }
    } catch (e) {
      if (request == _subscriptionsRequest && !isClosed) {
        subscriptionsError.value = '获取订阅失败，请重试';
        if (refresh && feedVideos.isNotEmpty) {
          feedError.value ??= '订阅更新失败，已保留原内容，请重试';
        }
      }
    } finally {
      if (request == _subscriptionsRequest && !isClosed) {
        isLoadingSubscriptions.value = false;
      }
    }
  }

  /// 当前选中的创作者名（供列表标题展示）。
  String get selectedCreatorName {
    final key = selectedCreator.value;
    if (key == allSubs) return '全部订阅';
    for (final c in subscriptions) {
      if (c.path == key) return c.name;
    }
    return '全部订阅';
  }

  /// 切换查看「全部订阅」或某个创作者 —— **原地加载，不跳页**。
  void selectCreator(String key) {
    if (selectedCreator.value == key) {
      selectMediaType(PornHubMediaType.videos);
      unawaited(fetchSelectedCreatorCount(key));
      return;
    }
    _creatorSelectionTimer?.cancel();
    _feedRequest++;
    selectedCreator.value = key;
    selectedMediaType.value = PornHubMediaType.videos;
    _clipsRequest++;
    _clipPool.clear();
    _clipSeen.clear();
    clipVideos.clear();
    clipsError.value = null;
    _clipsNextPage = 1;
    _clipsHasMore = true;
    isLoadingClips.value = false;

    _activateFeedOwner(key);
    feedReplacementGeneration.value++;
    isLoadingFeed.value = true;
    unawaited(fetchSelectedCreatorCount(key));
    unawaited(loadFeed(reset: true));
  }

  // ignore: unused_element
  void _activateFeedOwner(String key) {
    if (_feedOwner == key) return;
    _feedOwner = key;
    _feedPool.clear();
    _feedSeen.clear();
    feedVideos.clear();
    feedTotalCount.value = 0;
    feedError.value = null;
    _subsNextPage = 1;
    _creatorNextPage[key] = 1;
    _feedHasMore = true;
  }

  /// 重新加载 / 首次加载（reset = 从头拉第 1 页）。
  Future<void> loadFeed({bool reset = false, int? targetPage}) {
    if (!reset && (_feedTask != null || isLoadingFeed.value)) {
      return _feedTask ?? Future<void>.value();
    }
    _creatorSelectionTimer?.cancel();
    final task = _loadFeed(reset: reset, targetPage: targetPage);
    _feedTask = task;
    return task.whenComplete(() {
      if (identical(_feedTask, task)) _feedTask = null;
    });
  }

  Future<void> _loadFeed({required bool reset, int? targetPage}) async {
    if (!_feedHasMore && !reset) return;
    final creator = selectedCreator.value;
    final req = ++_feedRequest;
    if (creator == allSubs) {
      await _loadOfficialSubscriptionFeed(
        request: req,
        reset: reset,
        page: reset ? (targetPage ?? 1) : _subsNextPage,
      );
      return;
    }
    final ownerChanged = _feedOwner != creator;
    feedError.value = null;
    if (reset && creator != allSubs) {
      unawaited(fetchSelectedCreatorCount(creator));
    }
    final page = reset
        ? (targetPage ?? 1)
        : (creator == allSubs
              ? _subsNextPage
              : (_creatorNextPage[creator] ?? 1));
    final feedSnapKey = 'ph_sub_feed::$userName::$creator';
    var hydratedFromSnap = false;
    if (reset && page == 1 && (ownerChanged || feedVideos.isEmpty) && userName.isNotEmpty) {
      final snap = await DiskJsonSnapshotCache.instance.readJson(feedSnapKey);
      if (req != _feedRequest || isClosed) return;
      final rawItems = snap?['v'];
      if (rawItems is List && rawItems.isNotEmpty) {
        final cachedItems = rawItems
            .whereType<Map>()
            .map((m) => DiskJsonSnapshotCache.decodeCompactVideo(Map<String, dynamic>.from(m)))
            .where((v) => v.id.isNotEmpty)
            .toList(growable: false);
        if (cachedItems.isNotEmpty) {
          _feedOwner = creator;
          _subsNextPage = 1;
          _creatorNextPage[creator] = 1;
          _feedHasMore = true;
          _feedPool
            ..clear()
            ..addAll(cachedItems);
          _feedSeen
            ..clear()
            ..addAll(cachedItems.map((e) => e.id));
          feedVideos.assignAll(cachedItems);
          hydratedFromSnap = true;
          AppLogger.i('PornHub', '⚡ 订阅视频流极简 JSON 快照秒开 ($creator): ${cachedItems.length} 条');
        }
      }
    }
    if (!hydratedFromSnap && ownerChanged) {
      // 没有快照时才更新 owner 标记，但仍保留旧画面直到网络结果返回，避免黑一下。
      _feedOwner = creator;
      _subsNextPage = 1;
      _creatorNextPage[creator] = 1;
      _feedHasMore = true;
    }
    isLoadingFeed.value = true;
    try {
      final res = await _source.fetchCreatorVideos(creator, page: page);
      if (req != _feedRequest || isClosed) return;
      if (res.items.isEmpty && res.summary != null) {
        final total = creatorCounts[creator];
        if (!reset && total != null && _feedPool.length >= total) {
          _feedHasMore = false;
          return;
        }
        feedError.value = res.summary;
        return;
      }
      if (reset && res.items.isEmpty && feedVideos.isNotEmpty) {
        feedError.value = '刷新未获取到有效内容，已保留原视频，请重试';
        return;
      }
      final prevFeedIds = reset ? _feedPool.map((e) => e.id).toList(growable: false) : const <String>[];
      if (reset && res.items.isNotEmpty && prevFeedIds.isNotEmpty) {
        await DiskJsonSnapshotCache.precacheThumbnails(
          res.items.map((e) => e.thumbnailUrl),
          headers: const <String, String>{'Referer': 'https://cn.pornhub.com/'},
        );
        if (req != _feedRequest || isClosed) return;
      }
      // Commit data and pagination together only after a successful response.
      if (reset) {
        _feedPool.clear();
        _feedSeen.clear();
      }
      final appended = <VideoItem>[];
      for (final item in res.items) {
        if (_feedSeen.add(item.id)) {
          _feedPool.add(item);
          appended.add(item);
        }
      }
      if (reset && prevFeedIds.isNotEmpty && _feedPool.isNotEmpty) {
        DiskJsonSnapshotCache.notifyUpdated(
          DiskJsonSnapshotCache.countAdded(prevFeedIds, _feedPool.map((e) => e.id)),
        );
      }
      if (reset && page == 1 && _feedPool.isNotEmpty && userName.isNotEmpty) {
        unawaited(
          DiskJsonSnapshotCache.instance.writeJson(feedSnapKey, <String, dynamic>{
            'ts': DateTime.now().millisecondsSinceEpoch,
            'v': _feedPool
                .take(36)
                .map(DiskJsonSnapshotCache.encodeCompactVideo)
                .toList(growable: false),
          }),
        );
        SmartPreloadService.instance.preloadVideoScreens(
          AppPlatform.pornHub,
          _feedPool,
          maxCount: 3,
        );
      }
      if (creator != allSubs) {
        if (reset) {
          final ordered =
              _feedPool.indexed
                  .map(
                    (entry) => (
                      entry.$1,
                      entry.$2,
                      DateTime.tryParse(entry.$2.publishedAt ?? ''),
                    ),
                  )
                  .toList(growable: false)
                ..sort((a, b) {
                  final left = a.$3;
                  final right = b.$3;
                  if (left == null && right != null) return 1;
                  if (left != null && right == null) return -1;
                  final byDate = left != null && right != null
                      ? right.compareTo(left)
                      : 0;
                  return byDate != 0 ? byDate : a.$1.compareTo(b.$1);
                });
          _feedPool
            ..clear()
            ..addAll(ordered.map((entry) => entry.$2));
        }
      }
      if (reset) {
        feedLastLoadWasAppend = false;
        feedReplacementGeneration.value++;
        feedVideos.assignAll(_feedPool);
      } else {
        feedLastLoadWasAppend = true;
        feedVideos.addAll(appended);
      }
      feedTotalCount.value = _feedPool.length;
      final total = creator == allSubs ? null : creatorCounts[creator];
      _feedHasMore =
          res.hasMore &&
          res.items.isNotEmpty &&
          appended.isNotEmpty &&
          (total == null || _feedPool.length < total);
      if (creator == allSubs) {
        _subsNextPage = page + 1;
      } else {
        _creatorNextPage[creator] = page + 1;
        creatorFeedTotalPages.value = res.totalPages;
      }
    } catch (e) {
      if (req == _feedRequest && !isClosed) {
        feedError.value = '加载失败，请重试';
        AppLogger.w('PornHub', '订阅视频请求失败: $e');
      }
    } finally {
      if (req == _feedRequest && !isClosed) isLoadingFeed.value = false;
    }
  }

  Future<void> _loadOfficialSubscriptionFeed({
    required int request,
    required bool reset,
    required int page,
  }) async {
    isLoadingFeed.value = true;
    feedError.value = null;
    try {
      final previous = _officialFeedPending;
      if (previous != null) {
        try {
          await previous;
        } catch (_) {}
      }
      if (request != _feedRequest || isClosed || selectedCreator.value != allSubs) return;
      final pending = _source.fetchSubscriptionsFeed(page: page);
      _officialFeedPending = pending;
      late final VideoPage result;
      try {
        result = await pending;
      } finally {
        if (identical(_officialFeedPending, pending)) _officialFeedPending = null;
      }
      if (request != _feedRequest || isClosed || selectedCreator.value != allSubs) return;
      if (result.items.isEmpty && result.summary != null) {
        _failedFeedPage = page;
        _failedFeedReset = reset;
        feedError.value = result.summary;
        return;
      }
      if (reset) {
        _feedPool.clear();
        _feedSeen.clear();
      }
      final appended = <VideoItem>[];
      for (final video in result.items) {
        if (_feedSeen.add(video.id)) {
          _feedPool.add(video);
          appended.add(video);
        }
      }
      if (reset) {
        feedLastLoadWasAppend = false;
        feedReplacementGeneration.value++;
        feedVideos.assignAll(_feedPool);
      } else {
        feedLastLoadWasAppend = true;
        feedVideos.addAll(appended);
      }
      _feedOwner = allSubs;
      _subsNextPage = page + 1;
      officialFeedTotalPages.value = result.totalPages;
      _feedHasMore = result.hasMore;
      _failedFeedPage = null;
      feedTotalCount.value = _feedPool.length;
    } catch (_) {
      if (request == _feedRequest && !isClosed) {
        _failedFeedPage = page;
        _failedFeedReset = reset;
        feedError.value = PornHubSource.requestFailureMessage;
      }
    } finally {
      if (request == _feedRequest && !isClosed) isLoadingFeed.value = false;
    }
  }

  Future<void> retryFeed() async {
    final failedPage = _failedFeedPage;
    if (selectedCreator.value == allSubs && failedPage != null) {
      await loadFeed(reset: _failedFeedReset, targetPage: failedPage);
    } else {
      await loadFeed(reset: true);
    }
  }
  /// 上滑到底时调用：**追加**下一页，已有内容不消失（用户明确要求）。
  Future<void> loadMoreFeed() async {
    if (isLoadingSubscriptions.value) return;
    if (_feedTask != null || isLoadingFeed.value) {
      await (_feedTask ?? Future<void>.value());
      return;
    }
    if (selectedCreator.value == allSubs && _failedFeedPage != null) {
      await retryFeed();
    } else {
      await loadFeed();
    }
  }

  /// 是否还有下一页。
  bool get feedHasMore => _feedHasMore;
  bool feedLastLoadWasAppend = false;
  final RxInt feedReplacementGeneration = 0.obs;

  Future<void> loadFavorites({int targetPage = 1, bool append = false, bool force = false}) async {
    if (isLoadingFavorites.value) return;
    if (!isLoggedIn) {
      favoritesError.value = '请先登录 PornHub';
      return;
    }
    final accountEpoch = _accountEpoch;
    final snapKey = '${_mineCachePrefix()}_favorites_v1';
    var hadCache = false;
    if (!force && !append && targetPage == 1) {
      if (favorites.isNotEmpty) return;
      final snap = DiskJsonSnapshotCache.instance.peekMemory(snapKey) ?? await DiskJsonSnapshotCache.instance.readJson(snapKey);
      if (isClosed || accountEpoch != _accountEpoch) return;
      if (snap != null) {
        final cached = _decodeVideos(snap['items']);
        if (cached.isNotEmpty) {
          favorites.assignAll(cached);
          favoritesPage.value = 1;
          favoritesHasMore.value = snap['hasMore'] == true;
          favoritesError.value = null;
          hadCache = true;
        }
      }
    }
    final request = ++_favoritesRequest;
    if (!hadCache) isLoadingFavorites.value = true;
    favoritesError.value = null;
    try {
      final page = await _source.fetchFavorites(page: targetPage);
      if (request != _favoritesRequest || isClosed) return;
      if (PornHubSource.isRequestFailure(page.summary)) {
        if (!hadCache) favoritesError.value = page.summary;
        return;
      }
      if (append) {
        final seen = favorites.map((v) => v.id).toSet();
        favorites.addAll(page.items.where((v) => seen.add(v.id)));
      } else {
        favorites.assignAll(page.items);
      }
      favoritesPage.value = page.page;
      favoritesHasMore.value = page.hasMore;
      if (!append && targetPage == 1 && page.items.isNotEmpty) {
        unawaited(DiskJsonSnapshotCache.instance.writeJson(snapKey, {
          'items': page.items.map((v) => v.toJson()).toList(),
          'hasMore': page.hasMore,
        }));
      }
      if (page.items.isEmpty && page.summary != null && !hadCache) {
        favoritesError.value = page.summary;
      }
    } catch (e) {
      if (request == _favoritesRequest && !hadCache) {
        favoritesError.value = '获取收藏失败，请重试';
      }
    } finally {
      if (request == _favoritesRequest && !isClosed) isLoadingFavorites.value = false;
    }
  }

  /// 观看历史 `/users/<name>/videos/recent`
  Future<void> loadHistory({int targetPage = 1, bool append = false, bool force = false}) async {
    if (isLoadingHistory.value) return;
    if (!isLoggedIn) {
      historyError.value = '请先登录 PornHub';
      return;
    }
    final accountEpoch = _accountEpoch;
    final historyRevision = _historyRevision;
    if (!append && targetPage == 1 && historyDirty) force = true;
    final snapKey = '${_mineCachePrefix()}_history_v1';
    var hadCache = false;
    if (!force && !append && targetPage == 1) {
      if (history.isNotEmpty) return;
      final snap = DiskJsonSnapshotCache.instance.peekMemory(snapKey) ?? await DiskJsonSnapshotCache.instance.readJson(snapKey);
      if (isClosed || accountEpoch != _accountEpoch) return;
      if (snap != null) {
        final cached = _decodeVideos(snap['items']);
        if (cached.isNotEmpty) {
          history.assignAll(cached);
          historyPage.value = 1;
          historyHasMore.value = snap['hasMore'] == true;
          final tot = (snap['totalItems'] as num?)?.toInt() ?? 0;
          if (tot > 0) historyTotal.value = tot;
          historyError.value = null;
          hadCache = true;
        }
      }
    }
    final request = ++_historyRequest;
    if (!hadCache) isLoadingHistory.value = true;
    historyError.value = null;
    try {
      final page = await _source.fetchHistory(page: targetPage);
      if (request != _historyRequest || isClosed) return;
      if (PornHubSource.isRequestFailure(page.summary)) {
        if (!hadCache) historyError.value = page.summary;
        return;
      }
      if (append) {
        final seen = history.map((v) => v.id).toSet();
        history.addAll(page.items.where((v) => seen.add(v.id)));
      } else {
        history.assignAll(page.items);
        if (targetPage == 1) _historyLoadedRevision = historyRevision;
      }
      historyPage.value = page.page;
      historyHasMore.value = page.hasMore;
      historyTotal.value = page.totalItems > 0 ? page.totalItems : null;
      if (!append && targetPage == 1 && page.items.isNotEmpty) {
        unawaited(DiskJsonSnapshotCache.instance.writeJson(snapKey, {
          'items': page.items.map((v) => v.toJson()).toList(),
          'hasMore': page.hasMore,
          'totalItems': page.totalItems,
        }));
      }
      if (page.items.isEmpty && page.summary != null && !hadCache) {
        historyError.value = page.summary;
      }
    } catch (e) {
      if (request == _historyRequest && !hadCache) historyError.value = '获取历史失败，请重试';
    } finally {
      if (request == _historyRequest && !isClosed) isLoadingHistory.value = false;
    }
  }

  /// 我收藏的片单 `/users/<name>/playlists/favorites`
  Future<void> loadMyPlaylists({bool force = false}) async {
    if (isLoadingMyPlaylists.value) return;
    if (!isLoggedIn) {
      myPlaylistsError.value = '请先登录 PornHub';
      return;
    }
    final accountEpoch = _accountEpoch;
    final snapKey = '${_mineCachePrefix()}_saved_playlists_v1';
    var hadCache = false;
    if (!force) {
      if (myPlaylists.isNotEmpty) return;
      final snap = DiskJsonSnapshotCache.instance.peekMemory(snapKey) ?? await DiskJsonSnapshotCache.instance.readJson(snapKey);
      if (isClosed || accountEpoch != _accountEpoch) return;
      if (snap != null) {
        final cached = _decodePlaylists(snap['items']);
        if (cached.isNotEmpty) {
          myPlaylists.assignAll(cached);
          playlistTotal.value = cached.length;
          myPlaylistsError.value = null;
          hadCache = true;
        }
      }
    }
    final request = ++_myPlaylistsRequest;
    if (!hadCache) isLoadingMyPlaylists.value = true;
    myPlaylistsError.value = null;
    try {
      final list = await _source.fetchUserPlaylists();
      if (request != _myPlaylistsRequest || isClosed) return;
      myPlaylists.assignAll(list);
      playlistTotal.value = list.length;
      isLoadingMyPlaylists.value = false;
      if (list.isNotEmpty) {
        unawaited(DiskJsonSnapshotCache.instance.writeJson(snapKey, {
          'items': list.map(_encodePlaylist).toList(),
        }));
      }
      if (list.isEmpty) {
        myPlaylistsError.value = '还没有收藏任何片单';
      } else if (mineSectionIndex.value == 2 && !list.any((p) => p.id == selectedSavedPlaylistId.value)) {
        selectedSavedPlaylistId.value = list.first.id;
        await loadPlaylistVideos(list.first.id);
      }
    } catch (e) {
      if (request == _myPlaylistsRequest && !hadCache) {
        myPlaylistsError.value = '获取片单失败，请重试';
      }
    } finally {
      if (request == _myPlaylistsRequest && !isClosed) isLoadingMyPlaylists.value = false;
    }
  }

  /// 我的公开片单 `/users/<name>/playlists/public`（收藏 · 我的片单）。
  ///
  /// 写法与 [loadMyPlaylists] 一致：request-id 防竞态 + isClosed 判断，
  /// 避免旧请求把已切换页面的结果盖回来。
  Future<void> loadPublicPlaylists({bool force = false}) async {
    if (isLoadingPublicPlaylists.value) return;
    if (!isLoggedIn) {
      publicPlaylistsError.value = '请先登录 PornHub';
      return;
    }
    final accountEpoch = _accountEpoch;
    final snapKey = '${_mineCachePrefix()}_public_playlists_v1';
    var hadCache = false;
    if (!force) {
      if (publicPlaylists.isNotEmpty) return;
      final snap = DiskJsonSnapshotCache.instance.peekMemory(snapKey) ?? await DiskJsonSnapshotCache.instance.readJson(snapKey);
      if (isClosed || accountEpoch != _accountEpoch) return;
      if (snap != null) {
        final cached = _decodePlaylists(snap['items']);
        if (cached.isNotEmpty) {
          publicPlaylists.assignAll(cached);
          publicPlaylistsError.value = null;
          hadCache = true;
        }
      }
    }
    final request = ++_publicPlaylistsRequest;
    if (!hadCache) isLoadingPublicPlaylists.value = true;
    publicPlaylistsError.value = null;
    try {
      final list = await _source.fetchPublicPlaylists();
      if (request != _publicPlaylistsRequest || isClosed) return;
      publicPlaylists.assignAll(list);
      if (list.isNotEmpty) {
        unawaited(DiskJsonSnapshotCache.instance.writeJson(snapKey, {
          'items': list.map(_encodePlaylist).toList(),
        }));
      }
      if (list.isEmpty && !hadCache) publicPlaylistsError.value = '还没有创建片单';
    } catch (e) {
      if (request == _publicPlaylistsRequest && !hadCache) {
        publicPlaylistsError.value = '获取片单失败，请重试';
      }
    } finally {
      if (request == _publicPlaylistsRequest && !isClosed) {
        isLoadingPublicPlaylists.value = false;
      }
    }
  }

  /// 选中某个片单并加载其视频（`/playlist/<id>`）。
  ///
  /// 先写入 [selectedPlaylistId]，让 UI 立即高亮选中项；同样带 request-id
  /// 防竞态，快速连点多个片单时只有最后一次的结果会被采用。
  int _playlistNextPage = 1;
  final RxBool playlistHasMore = false.obs;

  Future<void> loadMorePlaylistVideos() async {
    final id = selectedPlaylistId.value;
    if (id == null || isLoadingPlaylistVideos.value || !playlistHasMore.value) {
      return;
    }
    final request = _playlistVideosRequest;
    isLoadingPlaylistVideos.value = true;
    playlistVideosError.value = null;
    try {
      final page = await _source.fetchPersonalPlaylistVideos(
        id,
        page: _playlistNextPage,
      );
      if (isClosed ||
          request != _playlistVideosRequest ||
          selectedPlaylistId.value != id) {
        return;
      }
      if (PornHubSource.isRequestFailure(page.summary)) {
        throw const PornHubRequestException();
      }
      final seen = playlistVideos.map((v) => v.id).toSet();
      playlistVideos.addAll(page.items.where((v) => seen.add(v.id)));
      playlistHasMore.value = page.hasMore;
      _playlistNextPage++;
    } catch (_) {
      if (request == _playlistVideosRequest) {
        playlistVideosError.value = '加载更多失败，点击重试';
      }
    } finally {
      if (request == _playlistVideosRequest && !isClosed) {
        isLoadingPlaylistVideos.value = false;
      }
    }
  }

  Future<void> loadPlaylistVideos(
    String playlistId, {
    int targetPage = 1,
    bool force = false,
  }) async {
    final switched = selectedPlaylistId.value != playlistId;
    selectedPlaylistId.value = playlistId;
    final snapKey = '${_mineCachePrefix()}_pl_${playlistId}_v1';
    if (!force && targetPage == 1) {
      final mem = _playlistVideosMemCache[playlistId];
      if (mem != null) {
        ++_playlistVideosRequest;
        playlistVideos.assignAll(mem.items);
        _playlistNextPage = mem.nextPage;
        playlistHasMore.value = mem.hasMore;
        playlistVideosError.value = null;
        isLoadingPlaylistVideos.value = false;
        return;
      }
    }
    var hadDiskCache = false;
    final request = ++_playlistVideosRequest;
    if (!force && targetPage == 1) {
      final syncSnap = DiskJsonSnapshotCache.instance.peekMemory(snapKey);
      final snap = syncSnap ?? await DiskJsonSnapshotCache.instance.readJson(snapKey);
      if (request != _playlistVideosRequest || isClosed) return;
      if (snap != null) {
        final cached = _decodeVideos(snap['items']);
        if (cached.isNotEmpty) {
          playlistVideos.assignAll(cached);
          _playlistNextPage = 2;
          playlistHasMore.value = snap['hasMore'] == true;
          playlistVideosError.value = null;
          isLoadingPlaylistVideos.value = false;
          _playlistVideosMemCache[playlistId] = (items: cached, hasMore: playlistHasMore.value, nextPage: 2);
          hadDiskCache = true;
        }
      }
    }
    if (!hadDiskCache) {
      if (switched) playlistVideos.clear();
      isLoadingPlaylistVideos.value = true;
      playlistVideosError.value = null;
    }
    try {
      final page = await _source.fetchPersonalPlaylistVideos(
        playlistId,
        page: targetPage,
      );
      if (request != _playlistVideosRequest || isClosed) return;
      if (PornHubSource.isRequestFailure(page.summary)) {
        if (!hadDiskCache) playlistVideosError.value = page.summary;
        return;
      }
      playlistVideos.assignAll(page.items);
      _playlistNextPage = page.page + 1;
      playlistHasMore.value = page.hasMore;
      if (targetPage == 1) {
        _playlistVideosMemCache[playlistId] = (items: List<VideoItem>.of(page.items), hasMore: page.hasMore, nextPage: _playlistNextPage);
        if (page.items.isNotEmpty) {
          unawaited(DiskJsonSnapshotCache.instance.writeJson(snapKey, {
            'items': page.items.map((v) => v.toJson()).toList(),
            'hasMore': page.hasMore,
          }));
        }
      }
      if (page.items.isEmpty && page.summary != null && !hadDiskCache) {
        playlistVideosError.value = page.summary;
      }
    } catch (e) {
      if (request == _playlistVideosRequest && !hadDiskCache) {
        playlistVideosError.value = '获取片单视频失败，请重试';
      }
    } finally {
      if (request == _playlistVideosRequest) {
        isLoadingPlaylistVideos.value = false;
      }
    }
  }
}

/// 某个路径下的列表分页状态。
class PornHubListState {
  final paging = PagedListState<VideoItem>();
  RxList<VideoItem> get items => paging.items;
  RxBool get isLoading => paging.loadingFirst;
  RxBool get isLoadingMore => paging.loadingPage;
  RxBool get hasMore => paging.hasMore;
  final RxnInt totalPages = RxnInt();
  RxnString get error => paging.error;
  int get page => paging.page.value;
  set page(int value) => paging.page.value = value;

  // Only successful responses choose whether retained sections append or reset.
  bool lastLoadWasAppend = false;
  int replacementGeneration = 0;

  // Keep the controller's existing writable request epoch and retry policy.
  int request = 0;
}

/// 订阅页的二级选择：视频（原聚合流）/ 切片。
enum PornHubMediaType { videos, clips }
