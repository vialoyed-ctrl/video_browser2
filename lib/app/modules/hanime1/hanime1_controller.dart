/// Hanime1 独立业务控制器。
///
/// 独立管理 Hanime1 专版：
/// 1. 首页多板块数据与 Hero 焦点（HomeTab）；
/// 2. 多周期排行榜单（RankingTab）；
/// 3. 订阅创作者与筛选列表（SubscriptionsTab）；
/// 4. 账户状态与云端收藏/历史同步（ProfileTab）。
library;

import 'dart:async';
import 'dart:convert';

import 'package:get/get.dart';

import '../../core/app_logger.dart';
import '../../core/paging/paged_list_state.dart';
import '../../data/models/hanime1_models.dart';
import '../../data/models/video_item.dart';
import '../../data/sources/hanime1_source.dart';
import '../../services/disk_swr_cache.dart';
import '../../services/hanime1_auth_service.dart';
import '../../services/preload_service.dart';
import '../../services/smart_preload_service.dart';
import '../root/root_controller.dart';

class Hanime1Controller extends GetxController {
  static Hanime1Controller get to => Get.find<Hanime1Controller>();

  Hanime1Controller(this._source);

  final Hanime1Source _source;

  /// 当前底部导航选中索引 (0: 主页, 1: 本日排行, 2: 订阅内容, 3: 我的 Hanime1)
  final RxInt currentTabIndex = 0.obs;

  // --- 1. 首页 (Home Tab) 状态 ---
  final Rxn<Hanime1HomeData> homeData = Rxn<Hanime1HomeData>();
  final RxBool isLoadingHome = true.obs;
  final RxnString homeError = RxnString();

  // --- 2. 排行榜 (Ranking Tab) 状态 ---
  final List<String> rankingTabs = const [
    '本日排行',
    '本週排行',
    '本月排行',
    '最新上市',
    '最新上傳',
  ];
  final RxInt currentRankTabIndex = 0.obs;
  final rankingPaging = PagedListState<VideoItem>();
  RxList<VideoItem> get rankingVideos => rankingPaging.items;
  RxBool get isLoadingRanking => rankingPaging.loadingFirst;
  RxBool get hasMoreRanking => rankingPaging.hasMore;
  RxInt get rankingPage => rankingPaging.page;
  RxInt get rankingTotalPages => rankingPaging.totalPages;
  RxnString get rankingError => rankingPaging.error;
  int _rankPage = 1;

  // --- 3. 订阅内容 (Subscriptions Tab) 状态 ---
  final Rxn<Hanime1SubscriptionData> subData = Rxn<Hanime1SubscriptionData>();
  final subscriptionsPaging = PagedListState<VideoItem>(
    initiallyHasMore: false,
  );
  RxBool get isLoadingSub => subscriptionsPaging.loadingFirst;
  final RxnString selectedCreator = RxnString();
  RxList<VideoItem> get subVideos => subscriptionsPaging.items;
  RxBool get hasMoreSub => subscriptionsPaging.hasMore;
  RxInt get subscriptionsPage => subscriptionsPaging.page;
  RxInt get subscriptionsTotalPages => subscriptionsPaging.totalPages;
  final RxString subscriptionGenre = ''.obs;
  final RxString subscriptionSort = ''.obs;
  final RxString subscriptionDate = ''.obs;
  final RxString subscriptionDuration = ''.obs;
  final RxList<String> subscriptionTags = <String>[].obs;
  final RxBool subscriptionBroad = false.obs;
  RxnString get subscriptionsError => subscriptionsPaging.error;
  int _subPage = 1;
  Worker? _subscriptionAccountWorker;

  @override
  void onInit() {
    super.onInit();
    if (!Get.isRegistered<Hanime1AuthService>()) return;
    final auth = Hanime1AuthService.to;
    bool identityKnown() =>
        auth.userId.value.isNotEmpty ||
        auth.userEmail.value.isNotEmpty ||
        auth.username.value.isNotEmpty;
    var previousIdentityKnown = identityKnown();
    _subscriptionAccountWorker = everAll(
      [auth.isLoggedIn, auth.userId, auth.userEmail, auth.username],
      (_) {
        final currentIdentityKnown = identityKnown();
        final knownAccount = previousIdentityKnown || currentIdentityKnown;
        previousIdentityKnown = currentIdentityKnown;
        // Revoke pending replies before notifying observers of the account reset.
        subscriptionsPaging.invalidateRequests();
        // Public results remain visible when only the login prompt changes.
        if (!knownAccount) {
          isLoadingSub.value = false;
          return;
        }
        _source.clearAccountCaches();
        _subPage = 1;
        subscriptionsPaging.recordSuccess(append: false);
        subVideos.clear();
        subData.value = null;
        selectedCreator.value = null;
        subscriptionsPage.value = 1;
        subscriptionsTotalPages.value = 1;
        hasMoreSub.value = false;
        subscriptionsError.value = null;
        isLoadingSub.value = false;
        if (currentTabIndex.value == 2) {
          unawaited(loadSubscriptions(forceRefresh: true));
        }

        // 同步「我的」页状态：登出或换号时清空旧资料；UID 延迟恢复时自动重拉。
        if (!auth.isLoggedIn.value) {
          clearUserProfile();
        } else if (auth.userId.value.isNotEmpty &&
            auth.userId.value != _userId) {
          clearUserProfile();
          if (currentTabIndex.value == 3) {
            unawaited(loadUserProfile(force: true));
          }
        }
      },
    );
  }

  // --- 4. 我的 Hanime1 (Profile Tab) 状态 ---
  //
  // 对齐官网 `/user/{uid}`：头部资料 + 4 个视频横排（觀看紀錄 / 稍後觀看 /
  // 讚好的影片 / 播放清單）。这些数据只能从服务端渲染的 HTML 里拿，
  // 所以由 [Hanime1Source.fetchUserProfile] 抓取并解析。
  final Rxn<Hanime1UserProfile> userProfile = Rxn<Hanime1UserProfile>();
  final RxBool isLoadingProfile = false.obs;
  final RxnString profileError = RxnString();

  // --- 4b. 「我的」页**单个 Tab 的独立分页**状态 ---
  //
  // 官网点 Tab 是跳独立分页（`/user/{uid}/saves` 等，每页 60 条 + 数字分页器），
  // 不是复用首屏那 12 条预览。所以这里按 tabKey 分别缓存与分页，
  // tabKey ∈ {histories, saves, likes, playlists}（由 URL 尾段得来，不受文案变化影响）。
  final RxMap<String, Hanime1UserTabPage> userTabPages =
      <String, Hanime1UserTabPage>{}.obs;

  /// 正在**首次加载**的 tabKey（空串 = 无）。用于显示整页 loading。
  final RxString loadingUserTab = ''.obs;

  /// 正在加载**下一页**的 tabKey（空串 = 无）。用于列表底部 loading。
  final RxString loadingMoreUserTab = ''.obs;

  int _homeRequest = 0, _profileRequest = 0, _userEpoch = 0;
  String _userId = '';
  final Set<String> _inFlightUserTabs = <String>{};
  final Map<String, int> _userTabRequests = <String, int>{};

  bool _currentUser(String uid, int epoch) =>
      !isClosed &&
      epoch == _userEpoch &&
      Hanime1AuthService.to.isLoggedIn.value &&
      Hanime1AuthService.to.userId.value == uid;

  void _ensureUser(String uid) {
    if (_userId == uid) return;
    clearUserProfile();
    _userId = uid;
  }

  Timer? _creatorDebounce;

  @override
  void onClose() {
    _creatorDebounce?.cancel();
    _subscriptionAccountWorker?.dispose();
    _homeRequest++;
    _profileRequest++;
    rankingPaging.invalidateRequests();
    subscriptionsPaging.invalidateRequests();
    _userEpoch++;
    _inFlightUserTabs.clear();
    _userTabRequests.clear();
    super.onClose();
  }

  final RxInt profileTabIndex = 0.obs;
  static const List<String> profileTabLabels = <String>['觀看紀錄', '稍後觀看', '讚好的影片', '播放清單'];
  static const List<String> profileTabKeys = <String>['histories', 'saves', 'likes', 'playlists'];

  void selectProfileTab(int index) {
    final idx = index.clamp(0, profileTabLabels.length - 1);
    profileTabIndex.value = idx;
    if (userProfile.value == null && !isLoadingProfile.value) {
      loadUserProfile();
    }
    final key = profileTabKeys[idx];
    if (key.isNotEmpty) {
      loadUserTab(key);
    }
  }

  void switchTab(int index) {
    currentTabIndex.value = index;
    SmartPreloadService.instance.onContextChanged(AppPlatform.hanime1, index);
    if (index == 1 && rankingVideos.isEmpty) {
      loadRanking(rankingTabs[currentRankTabIndex.value]);
    } else if (index == 2 && subData.value == null) {
      loadSubscriptions();
    } else if (index == 3) {
      if (userProfile.value == null && !isLoadingProfile.value) {
        loadUserProfile();
      }
      final k = profileTabKeys[profileTabIndex.value.clamp(0, profileTabKeys.length - 1)];
      if (k.isNotEmpty) loadUserTab(k);
    }
  }

  // ================= 首页逻辑 =================
  Future<void> loadHomeData({bool forceRefresh = false}) async {
    if (isClosed) return;
    final request = ++_homeRequest;
    const homeSnapKey = 'hanime1_home_v1';
    if (homeData.value == null) {
      final snap = await DiskJsonSnapshotCache.instance.readJson(homeSnapKey);
      if (!isClosed && snap != null && snap['sections'] is List) {
        final secs = (snap['sections'] as List)
            .whereType<Map>()
            .map((m) => Hanime1Section(
                  title: (m['t'] ?? '').toString(),
                  morePath: (m['m'] ?? '').toString(),
                  items: (m['items'] is List)
                      ? (m['items'] as List)
                          .whereType<Map>()
                          .map((e) => DiskJsonSnapshotCache.decodeCompactVideo(Map<String, dynamic>.from(e)))
                          .toList(growable: false)
                      : const <VideoItem>[],
                ))
            .toList(growable: false);
        if (secs.isNotEmpty) {
          homeData.value = Hanime1HomeData(
            genreTabs: (snap['tabs'] is List) ? (snap['tabs'] as List).map((e) => e.toString()).toList(growable: false) : const <String>[],
            hero: null,
            sections: secs,
          );
        }
      }
    }
    isLoadingHome.value = homeData.value == null;
    homeError.value = null;
    try {
      final data = await _source.fetchHomeStructured(
        forceRefresh: forceRefresh,
        onRevalidated: (fresh) {
          if (isClosed || request != _homeRequest) return;
          homeData.value = fresh;
        },
      );
      if (isClosed || request != _homeRequest) return;
      if (data != null && (data.sections.isNotEmpty || data.hero != null)) {
        homeData.value = data;
      if (data.sections.isNotEmpty) {
        unawaited(DiskJsonSnapshotCache.instance.writeJson(homeSnapKey, {
          'tabs': data.genreTabs,
          'sections': data.sections
              .map((sec) => {
                    't': sec.title,
                    'm': sec.morePath,
                    'items': sec.items.take(16).map(DiskJsonSnapshotCache.encodeCompactVideo).toList(growable: false),
                  })
              .toList(growable: false),
        }));
      }
        final videos = <VideoItem>[
          if (data.hero != null) data.hero!.toVideoItem(),
          ...data.sections.expand((section) => section.items).take(4),
        ];
        if (videos.isNotEmpty && currentTabIndex.value == 0) {
          final sample = videos.take(2).toList(growable: false);
          Future<void>.delayed(const Duration(milliseconds: 1200), () {
            if (isClosed ||
                request != _homeRequest ||
                currentTabIndex.value != 0) {
              return;
            }
            if (Get.isRegistered<RootController>() &&
                !RootController.to.isHanime1) {
              return;
            }
            PreloadService.instance.preloadList(sample, isNewPage: true);
          });
        }
      } else {
        homeError.value = '首页数据获取为空，请下拉重试';
      }
    } catch (e) {
      if (!isClosed && request == _homeRequest) {
        homeError.value = '获取首页数据失败: $e';
      }
    } finally {
      if (!isClosed && request == _homeRequest) isLoadingHome.value = false;
    }
  }

  // ================= 排行榜逻辑 =================
  Future<void> selectRankingTab(int index) async {
    if (currentRankTabIndex.value == index && rankingVideos.isNotEmpty) return;
    currentRankTabIndex.value = index;
    await loadRanking(rankingTabs[index]);
  }

  Future<void> loadRanking(
    String sortName, {
    bool isRefresh = true,
    int? page,
    bool append = false,
    bool forceRefresh = false,
  }) async {
    if (isClosed) return;
    final requestedPage = page ?? (isRefresh ? 1 : _rankPage);
    final request = rankingPaging.beginRequest();
    rankingError.value = null;
    if (requestedPage == 1 && !append && !forceRefresh) {
      final snap = await DiskJsonSnapshotCache.instance.readJson('h1_rank::$sortName');
      if (isClosed || !rankingPaging.isCurrent(request)) return;
      final rawItems = snap?['v'];
      if (rawItems is List && rawItems.isNotEmpty) {
        final cached = rawItems
            .whereType<Map>()
            .map((m) => DiskJsonSnapshotCache.decodeCompactVideo(Map<String, dynamic>.from(m)))
            .where((v) => v.id.isNotEmpty)
            .toList(growable: false);
        if (cached.isNotEmpty) {
          rankingVideos.assignAll(cached);
          AppLogger.i('Hanime1', '⚡ 排行页极简 JSON 快照秒开 ($sortName): ${cached.length} 条');
        }
      }
    }
    isLoadingRanking.value = append || rankingVideos.isEmpty;
    try {
      final pageData = await _source.fetchRankingList(
        sortName,
        page: requestedPage,
        forceRefresh: forceRefresh,
        onRevalidated: requestedPage == 1 && !append
            ? (fresh) {
                if (isClosed || !rankingPaging.isCurrent(request)) return;
                rankingPaging.recordSuccess(append: false);
                rankingVideos.assignAll(fresh.items);
                rankingPage.value = fresh.page;
                rankingTotalPages.value = fresh.totalPages;
                hasMoreRanking.value = fresh.hasMore;
              }
            : null,
      );
      if (isClosed || !rankingPaging.isCurrent(request)) return;
      rankingPaging.recordSuccess(append: append);
      final prevRankIds = !append ? rankingVideos.map((e) => e.id).toList(growable: false) : const <String>[];
      if (!append && pageData.items.isNotEmpty && prevRankIds.isNotEmpty) {
        await DiskJsonSnapshotCache.precacheThumbnails(
          pageData.items.map((e) => e.thumbnailUrl),
          headers: const <String, String>{'Referer': 'https://hanime1.me/'},
        );
        if (isClosed || !rankingPaging.isCurrent(request)) return;
      }
      if (append) {
        rankingVideos.addAll(pageData.items);
      } else {
        rankingVideos.assignAll(pageData.items);
        if (prevRankIds.isNotEmpty) {
          DiskJsonSnapshotCache.notifyUpdated(
            DiskJsonSnapshotCache.countAdded(prevRankIds, pageData.items.map((e) => e.id)),
          );
        }
        if (requestedPage == 1 && pageData.items.isNotEmpty) {
          unawaited(
            DiskJsonSnapshotCache.instance.writeJson('h1_rank::$sortName', <String, dynamic>{
              'ts': DateTime.now().millisecondsSinceEpoch,
              'v': pageData.items.take(36).map(DiskJsonSnapshotCache.encodeCompactVideo).toList(growable: false),
            }),
          );
        }
      }
      _rankPage = pageData.page;
      if (pageData.items.isNotEmpty && currentTabIndex.value == 1) {
        final sample = pageData.items
            .take(2)
            .toList(growable: false);
        Future<void>.delayed(const Duration(milliseconds: 1200), () {
          if (isClosed ||
              !rankingPaging.isCurrent(request) ||
              currentTabIndex.value != 1) {
            return;
          }
          PreloadService.instance.preloadList(
            sample,
            isNewPage: requestedPage == 1,
          );
        });
      }
      rankingPage.value = pageData.page;
      rankingTotalPages.value = pageData.totalPages;
      hasMoreRanking.value = pageData.hasMore;
    } catch (_) {
      if (isClosed || !rankingPaging.isCurrent(request)) return;
      rankingError.value = '排行加载失败，请重试';
    } finally {
      if (!isClosed && rankingPaging.isCurrent(request)) {
        isLoadingRanking.value = false;
      }
    }
  }

  Future<void> loadMoreRanking() async {
    if (isLoadingRanking.value || !hasMoreRanking.value) return;
    await loadRanking(
      rankingTabs[currentRankTabIndex.value],
      isRefresh: false,
      page: _rankPage + 1,
      append: true,
    );
  }

  // ================= 订阅页逻辑 =================
  Future<void> loadSubscriptions({
    String? creatorQuery,
    bool isRefresh = true,
    int? page,
    bool append = false,
    bool forceRefresh = false,
  }) async {
    if (isClosed) return;
    final requestedPage = page ?? (isRefresh ? 1 : _subPage);
    final request = subscriptionsPaging.beginRequest();
    if (isRefresh) {
      selectedCreator.value = creatorQuery;
    }
    subscriptionsError.value = null;
    final uid = Get.isRegistered<Hanime1AuthService>() && Hanime1AuthService.to.isLoggedIn.value
        ? Hanime1AuthService.to.userId.value.trim()
        : '';
    final subSnapKey = uid.isEmpty
        ? null
        : 'h1_subs_v2::${jsonEncode([
            uid,
            selectedCreator.value,
            subscriptionGenre.value,
            subscriptionSort.value,
            subscriptionDate.value,
            subscriptionDuration.value,
            subscriptionTags.toList(growable: false),
            subscriptionBroad.value,
          ])}';
    if (subSnapKey != null && requestedPage == 1 && !append && !forceRefresh) {
      final snap = await DiskJsonSnapshotCache.instance.readJson(subSnapKey);
      if (isClosed || !subscriptionsPaging.isCurrent(request)) return;
      final rawItems = snap?['v'];
      final rawCreators = snap?['c'];
      if (rawItems is List && rawItems.isNotEmpty) {
        final cachedItems = rawItems
            .whereType<Map>()
            .map((m) => DiskJsonSnapshotCache.decodeCompactVideo(Map<String, dynamic>.from(m)))
            .where((v) => v.id.isNotEmpty)
            .toList(growable: false);
        final cachedCreators = rawCreators is List
            ? rawCreators
                .whereType<Map>()
                .map(
                  (m) => Hanime1Creator(
                    name: (m['n'] ?? '').toString(),
                    queryPath: (m['q'] ?? '').toString(),
                    avatarUrl: m['a']?.toString(),
                  ),
                )
                .where((c) => c.name.isNotEmpty)
                .toList(growable: false)
            : (subData.value?.creators ?? const <Hanime1Creator>[]);
        if (cachedItems.isNotEmpty) {
          subData.value = Hanime1SubscriptionData(
            creators: cachedCreators,
            filters: subData.value?.filters ?? const <String>[],
            items: cachedItems,
            page: 1,
            hasMore: true,
            totalPages: 1,
          );
          subVideos.assignAll(cachedItems);
          AppLogger.i('Hanime1', '⚡ 订阅页极简 JSON 快照秒开: ${cachedItems.length} 条');
        }
      }
    }
    isLoadingSub.value = append || subVideos.isEmpty;

    try {
      final data = await _source.fetchSubscriptionsData(
        page: requestedPage,
        query: selectedCreator.value,
        genre: subscriptionGenre.value,
        sort: subscriptionSort.value,
        date: subscriptionDate.value,
        duration: subscriptionDuration.value,
        tags: subscriptionTags.toList(growable: false),
        broad: subscriptionBroad.value,
        forceRefresh: forceRefresh,
      );
      if (isClosed || !subscriptionsPaging.isCurrent(request)) return;
      final prevSubIds = !append ? subVideos.map((e) => e.id).toList(growable: false) : const <String>[];
      if (!append && data.items.isNotEmpty && prevSubIds.isNotEmpty) {
        await DiskJsonSnapshotCache.precacheThumbnails(
          data.items.map((e) => e.thumbnailUrl),
          headers: const <String, String>{'Referer': 'https://hanime1.me/'},
        );
        if (isClosed || !subscriptionsPaging.isCurrent(request)) return;
      }
      subData.value = data;
      subscriptionsPaging.recordSuccess(append: append);
      if (append) {
        subVideos.addAll(data.items);
      } else {
        subVideos.assignAll(data.items);
        if (prevSubIds.isNotEmpty) {
          DiskJsonSnapshotCache.notifyUpdated(
            DiskJsonSnapshotCache.countAdded(prevSubIds, data.items.map((e) => e.id)),
          );
        }
        if (requestedPage == 1 && data.items.isNotEmpty && subSnapKey != null) {
          unawaited(
            DiskJsonSnapshotCache.instance.writeJson(subSnapKey, <String, dynamic>{
              'ts': DateTime.now().millisecondsSinceEpoch,
              'c': data.creators
                  .map(
                    (c) => <String, dynamic>{
                      'n': c.name,
                      'q': c.queryPath,
                      if (c.avatarUrl != null && c.avatarUrl!.isNotEmpty) 'a': c.avatarUrl,
                    },
                  )
                  .toList(growable: false),
              'v': data.items.take(36).map(DiskJsonSnapshotCache.encodeCompactVideo).toList(growable: false),
            }),
          );
        }
      }
      _subPage = data.page;
      subscriptionsPage.value = data.page;
      subscriptionsTotalPages.value = data.totalPages;
      hasMoreSub.value = data.hasMore;
    } catch (_) {
      if (isClosed || !subscriptionsPaging.isCurrent(request)) return;
      subscriptionsError.value = '订阅加载失败，请重试';
    } finally {
      if (!isClosed && subscriptionsPaging.isCurrent(request)) {
        isLoadingSub.value = false;
      }
    }
  }

  Future<void> loadMoreSubscriptions() async {
    if (isLoadingSub.value || !hasMoreSub.value) return;
    await loadSubscriptions(
      creatorQuery: selectedCreator.value,
      isRefresh: false,
      page: _subPage + 1,
      append: true,
    );
  }

  void selectCreator(String? creatorName) {
    if (selectedCreator.value == creatorName) return;
    selectedCreator.value = creatorName;
    _subPage = 1;
    _creatorDebounce?.cancel();
    subscriptionsPaging.replacementGeneration.value++;
    final snapKey = 'hanime1_sub_${creatorName ?? 'ALL'}';
    final mem = DiskJsonSnapshotCache.instance.peekMemory(snapKey);
    if (mem != null && mem['items'] is List && (mem['items'] as List).isNotEmpty) {
      final cached = (mem['items'] as List)
          .whereType<Map>()
          .map((e) => DiskJsonSnapshotCache.decodeCompactVideo(Map<String, dynamic>.from(e)))
          .toList(growable: false);
      subVideos.assignAll(cached);
    } else {
      subVideos.clear();
      isLoadingSub.value = true;
    }
    unawaited(loadSubscriptions(creatorQuery: creatorName));
  }

  void setSubscriptionFilter(String type, String value) {
    switch (type) {
      case 'genre':
        subscriptionGenre.value = value;
      case 'sort':
        subscriptionSort.value = value;
      case 'date':
        subscriptionDate.value = value;
      case 'duration':
        subscriptionDuration.value = value;
      default:
        return;
    }
    loadSubscriptions(creatorQuery: selectedCreator.value);
  }

  void setSubscriptionTags(List<String> tags, {required bool broad}) {
    subscriptionTags.assignAll(tags);
    subscriptionBroad.value = broad;
    loadSubscriptions(creatorQuery: selectedCreator.value);
  }

  // ================= 我的 Hanime1 逻辑 =================

  Future<String> _resolveUidOrRecover() async {
    if (!Get.isRegistered<Hanime1AuthService>()) return '';
    final auth = Hanime1AuthService.to;
    if (!auth.isLoggedIn.value) return '';
    final existing = auth.userId.value.trim();
    if (existing.isNotEmpty) return existing;
    return (await auth.ensureUserId()).trim();
  }

  /// 拉取官网 `/user/{uid}`。
  ///
  /// 未登录时直接清空 —— 官网未登录访问底栏第 4 项会跳 `/login`，
  /// 这里对应「资料区显示未登录 + 不请求」。
  Future<void> loadUserProfile({bool force = false}) async {
    if (isClosed || !Get.isRegistered<Hanime1AuthService>()) return;
    final auth = Hanime1AuthService.to;

    if (!auth.isLoggedIn.value) {
      clearUserProfile();
      return;
    }

    if (isLoadingProfile.value) return;

    var uid = auth.userId.value.trim();
    if (uid.isEmpty) {
      isLoadingProfile.value = true;
      profileError.value = null;
      uid = (await auth.ensureUserId(force: force)).trim();
      if (isClosed) return;
      if (!auth.isLoggedIn.value) {
        clearUserProfile();
        isLoadingProfile.value = false;
        return;
      }
      if (uid.isEmpty) {
        clearUserProfile();
        profileError.value = '登录会话缺少 UID，请重新登录';
        isLoadingProfile.value = false;
        return;
      }
    }

    _ensureUser(uid);
    if (!force && userProfile.value != null) {
      isLoadingProfile.value = false;
      return;
    }

    final epoch = _userEpoch, request = ++_profileRequest;
    final profSnapKey = 'h1_profile::$uid';
    if (!force && userProfile.value == null) {
      final snap = await DiskJsonSnapshotCache.instance.readJson(profSnapKey);
      if (!_currentUser(uid, epoch) || request != _profileRequest) return;
      if (snap != null) {
        final rowsRaw = snap['rows'];
        final rows = rowsRaw is List
            ? rowsRaw.whereType<Map>().map((r) {
                final vRaw = r['items'];
                final items = vRaw is List
                    ? vRaw.whereType<Map>().map((m) => DiskJsonSnapshotCache.decodeCompactVideo(Map<String, dynamic>.from(m))).toList(growable: false)
                    : const <VideoItem>[];
                return Hanime1UserRow(
                  title: (r['title'] ?? '').toString(),
                  path: (r['path'] ?? '').toString(),
                  tabKey: (r['tabKey'] ?? '').toString(),
                  items: items,
                );
              }).toList(growable: false)
            : const <Hanime1UserRow>[];
        final cachedProf = Hanime1UserProfile(
          displayName: (snap['dn'] ?? '').toString(),
          userId: (snap['uid'] ?? uid).toString(),
          avatarUrl: (snap['av'] ?? '').toString(),
          subStatsIdText: (snap['sid'] ?? '').toString(),
          subStatsLineText: (snap['sl'] ?? '').toString(),
          rows: rows,
        );
        if (cachedProf.hasAnything) {
          userProfile.value = cachedProf;
          AppLogger.i('Hanime1', '⚡ 「我的」页极简 JSON 快照秒开: ${rows.length} 个分区');
        }
      }
    }
    isLoadingProfile.value = userProfile.value == null;
    profileError.value = null;
    try {
      final profile = await _source.fetchUserProfile(uid, forceRefresh: force);
      if (!_currentUser(uid, epoch) || request != _profileRequest) return;
      if (profile == null || !profile.hasAnything) {
        if (userProfile.value == null) {
          profileError.value = '未能获取「我的」页数据，请稍后重试';
        }
      } else {
        final oldIds = userProfile.value?.rows.expand((r) => r.items).map((v) => v.id).toList(growable: false) ?? const <String>[];
        final newIds = profile.rows.expand((r) => r.items).map((v) => v.id).toList(growable: false);
        if (oldIds.isNotEmpty) {
          await DiskJsonSnapshotCache.precacheThumbnails(
            profile.rows.expand((r) => r.items).map((v) => v.thumbnailUrl),
            headers: const <String, String>{'Referer': 'https://hanime1.me/'},
          );
          if (!_currentUser(uid, epoch) || request != _profileRequest) return;
        }
        userProfile.value = profile;
        if (oldIds.isNotEmpty) {
          DiskJsonSnapshotCache.notifyUpdated(DiskJsonSnapshotCache.countAdded(oldIds, newIds));
        }
        unawaited(
          DiskJsonSnapshotCache.instance.writeJson(profSnapKey, <String, dynamic>{
            'ts': DateTime.now().millisecondsSinceEpoch,
            'dn': profile.displayName,
            'uid': profile.userId,
            'av': profile.avatarUrl,
            'sid': profile.subStatsIdText,
            'sl': profile.subStatsLineText,
            'rows': profile.rows
                .map(
                  (r) => <String, dynamic>{
                    'title': r.title,
                    'path': r.path,
                    'tabKey': r.tabKey,
                    'items': r.items.take(12).map(DiskJsonSnapshotCache.encodeCompactVideo).toList(growable: false),
                  },
                )
                .toList(growable: false),
          }),
        );
      }
    } catch (e) {
      if (_currentUser(uid, epoch) && request == _profileRequest) {
        profileError.value = '获取「我的」页失败：$e';
      }
    } finally {
      if (_currentUser(uid, epoch) && request == _profileRequest) {
        isLoadingProfile.value = false;
      }
    }
  }

  /// 快捷登录后联动刷新
  Future<bool> loginAndRefresh(String email, String password) async {
    final ok = await Hanime1AuthService.to.login(email, password);
    if (ok && !isClosed) {
      _refreshAfterLogin();
    }
    return ok;
  }

  /// WebView / Cookie 导入登录后联动刷新
  Future<bool> loginWithCookiesAndRefresh(
    String rawCookie, {
    String email = '',
  }) async {
    final ok = await Hanime1AuthService.to.loginWithCookies(
      rawCookie,
      email: email,
    );
    if (ok && !isClosed) {
      _refreshAfterLogin();
    }
    return ok;
  }

  Future<bool> loginFromBrowserAndRefresh(String html, {String email = ''}) async {
    final ok = await Hanime1AuthService.to.loginFromBrowser(html, email: email);
    if (ok && !isClosed) {
      if (currentTabIndex.value == 2) loadSubscriptions();
      loadUserProfile(force: true);
      loadHomeData();
    }
    return ok;
  }

  void _refreshAfterLogin() {
    clearUserProfile();
    if (currentTabIndex.value == 2) {
      loadSubscriptions();
    }
    loadUserProfile(force: true);
    loadHomeData();
  }

  // ================= 我的 Hanime1：单个 Tab 分页 =================

  /// 拉取/刷新某个 Tab 的第一页。
  ///
  /// [tabKey] 取 URL 尾段：`histories` / `saves` / `likes` / `playlists`。
  /// 已有缓存且非 force 时直接返回，避免来回切 Tab 重复请求。
  Future<void> loadUserTab(
    String tabKey, {
    bool force = false,
    String sort = 'latest',
  }) async {
    final key = tabKey.trim();
    if (isClosed || key.isEmpty) return;

    final uid = await _resolveUidOrRecover();
    if (isClosed || uid.isEmpty) return;
    _ensureUser(uid);
    final epoch = _userEpoch;

    final cached = userTabPages[key];
    if (!force &&
        cached != null &&
        cached.items.isNotEmpty &&
        cached.sort == sort) {
      return;
    }
    if (!force && _inFlightUserTabs.contains(key)) return;

    final snapKey = 'hanime1_user_tab_v1_${uid}_$key';
    var hadDiskCache = false;
    if (!force && sort == 'latest') {
      final snap = DiskJsonSnapshotCache.instance.peekMemory(snapKey) ?? await DiskJsonSnapshotCache.instance.readJson(snapKey);
      if (_currentUser(uid, epoch) && snap != null && snap["items"] is List) {
        final cachedItems = (snap["items"] as List).whereType<Map>().map((m) => VideoItem.fromJson(Map<String, dynamic>.from(m))).toList();
        if (cachedItems.isNotEmpty) {
          userTabPages[key] = Hanime1UserTabPage(
            items: cachedItems,
            page: (snap["page"] as num?)?.toInt() ?? 1,
            hasMore: snap["hasMore"] == true,
            sort: 'latest',
            totalPages: (snap["totalPages"] as num?)?.toInt() ?? 1,
          );
          hadDiskCache = true;
        }
      }
    }
    final request = (_userTabRequests[key] ?? 0) + 1;
    _userTabRequests[key] = request;
    _inFlightUserTabs.add(key);
    if (!hadDiskCache) loadingUserTab.value = key;
    try {
      final data = await _source.fetchUserTabPage(
        uid,
        key,
        page: 1,
        sort: sort,
      );
      if (_currentUser(uid, epoch) && _userTabRequests[key] == request) {
        userTabPages[key] = data;
        if (sort == 'latest' && data.items.isNotEmpty) {
          unawaited(DiskJsonSnapshotCache.instance.writeJson(snapKey, {
            'items': data.items.map((v) => v.toJson()).toList(),
            'page': data.page,
            'hasMore': data.hasMore,
            'totalPages': data.totalPages,
          }));
        }
      }
    } catch (error) {
      if (_currentUser(uid, epoch) && _userTabRequests[key] == request) {
        AppLogger.w('Hanime1', '用户列表加载失败: $error', error);
      }
    } finally {
      if (_userTabRequests[key] == request) {
        _inFlightUserTabs.remove(key);
        if (_currentUser(uid, epoch) && loadingUserTab.value == key) {
          loadingUserTab.value = '';
        }
      }
    }
  }

  /// 拉取某个 Tab 的下一页（列表滚到底触发）。
  Future<void> loadMoreUserTab(String tabKey) async {
    final key = tabKey.trim();
    if (isClosed || key.isEmpty) return;
    final uid = await _resolveUidOrRecover();
    if (isClosed || uid.isEmpty) return;
    _ensureUser(uid);
    final epoch = _userEpoch;

    if (loadingMoreUserTab.value == key || _inFlightUserTabs.contains(key)) {
      return;
    }

    final current = userTabPages[key];
    if (current == null || !current.hasMore) return;

    final request = (_userTabRequests[key] ?? 0) + 1;
    _userTabRequests[key] = request;
    loadingMoreUserTab.value = key;
    try {
      final next = await _source.fetchUserTabPage(
        uid,
        key,
        page: current.page + 1,
        sort: current.sort,
      );

      if (!_currentUser(uid, epoch) ||
          _userTabRequests[key] != request ||
          !identical(userTabPages[key], current)) {
        return;
      }
      if (next.items.isEmpty) {
        // 空页但分页器还在 → 认为到底，避免无限重试。
        userTabPages[key] = Hanime1UserTabPage(
          items: current.items,
          page: current.page,
          hasMore: false,
          sort: current.sort,
          totalPages: current.totalPages,
        );
        return;
      }

      // 分页边界可能重复上页最后一条，按 id 去重后追加。
      final seen = current.items.map((e) => e.id).toSet();
      userTabPages[key] = Hanime1UserTabPage(
        items: <VideoItem>[
          ...current.items,
          ...next.items.where((e) => seen.add(e.id)),
        ],
        page: next.page,
        hasMore: next.hasMore,
        sort: next.sort,
        totalPages: next.totalPages,
      );
    } catch (error) {
      if (_currentUser(uid, epoch) && _userTabRequests[key] == request) {
        AppLogger.w('Hanime1', '用户列表加载失败: $error', error);
      }
    } finally {
      if (_currentUser(uid, epoch) &&
          _userTabRequests[key] == request &&
          loadingMoreUserTab.value == key) {
        loadingMoreUserTab.value = '';
      }
    }
  }

  /// Replace the visible results with one site page, preserving the active sort.
  Future<void> goToUserTabPage(String tabKey, int page) async {
    final key = tabKey.trim();
    if (isClosed || key.isEmpty || page < 1) return;
    final uid = await _resolveUidOrRecover();
    if (isClosed || uid.isEmpty) return;
    _ensureUser(uid);
    final epoch = _userEpoch;
    final current = userTabPages[key];
    if (current == null ||
        current.page == page ||
        loadingMoreUserTab.value == key ||
        _inFlightUserTabs.contains(key)) {
      return;
    }
    final request = (_userTabRequests[key] ?? 0) + 1;
    _userTabRequests[key] = request;
    loadingMoreUserTab.value = key;
    try {
      final result = await _source.fetchUserTabPage(
        uid,
        key,
        page: page,
        sort: current.sort,
      );
      if (_currentUser(uid, epoch) &&
          _userTabRequests[key] == request &&
          identical(userTabPages[key], current)) {
        userTabPages[key] = result;
      }
    } catch (error) {
      if (_currentUser(uid, epoch) && _userTabRequests[key] == request) {
        AppLogger.w('Hanime1', '用户列表加载失败: $error', error);
      }
    } finally {
      if (_currentUser(uid, epoch) &&
          _userTabRequests[key] == request &&
          loadingMoreUserTab.value == key) {
        loadingMoreUserTab.value = '';
      }
    }
  }

  /// 退出登录后清空用户页缓存。
  void clearUserProfile() {
    _userEpoch++;
    _profileRequest++;
    _userId = '';
    _inFlightUserTabs.clear();
    _userTabRequests.clear();
    isLoadingProfile.value = false;
    userProfile.value = null;
    profileError.value = null;
    userTabPages.clear();
    loadingUserTab.value = '';
    loadingMoreUserTab.value = '';
  }
}
