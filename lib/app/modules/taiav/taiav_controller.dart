/// TaiAV 独立模块控制器：管理 首页/分类、热门精选 (/hots) 与 我的 三标签状态。
library;

import 'dart:async';
import '../../services/disk_swr_cache.dart';

import 'package:get/get.dart';

import '../../core/app_logger.dart';
import '../../data/models/video_item.dart';
import '../../data/sources/taiav_pages_parser.dart';
import '../../data/sources/taiav_source.dart';
import '../../data/sources/video_source.dart';
import '../../routes/app_navigator.dart';
import '../../services/preload_service.dart';
import '../../services/smart_preload_service.dart';
import '../root/root_controller.dart';

class TaiavController extends GetxController {
  static TaiavController get to => Get.find<TaiavController>();

  TaiavController([TaiAvSource? source]) : _injectedSource = source;

  static const String sourceId = 'taiav';
  static const String hotPath = '/hots';
  static const int pageSize = 24;

  final TaiAvSource? _injectedSource;

  /// 当前底部导航选中索引 (0: 首页, 1: 热门, 2: 发现, 3: 我的)
  final RxInt currentTabIndex = 0.obs;

  TaiAvSource? get source => _resolveSource();

  // --- 1. 首页 (/cn) 结构化数据 ---
  final Rxn<TaiAvHomeData> homeData = Rxn<TaiAvHomeData>();
  final RxBool isLoadingHome = false.obs;
  final RxString homeError = ''.obs;

  // --- 2. 热门 (/hots) 周期分组 ---
  final RxList<TaiAvHotItem> hotItems = <TaiAvHotItem>[].obs;
  final RxString hotFilter = 'week'.obs;

  // --- 3. 发现 (/discover) 分组标签 ---
  final RxList<TaiAvDiscoverGroup> discoverGroups = <TaiAvDiscoverGroup>[].obs;
  final RxBool isDiscoverLoading = false.obs;

  // --- 分类状态 ---
  final RxList<VideoCategory> categories = <VideoCategory>[].obs;

  /// 当前选中的分类路径：null 表示全部最新 (`/cn`)，非空表示 `/cn/category/<name>` 或标签路径。
  final RxnString selectedCategory = RxnString();

  // --- 1. 首页/分类 (Home & Categories) 列表状态 ---
  final RxList<VideoItem> videos = <VideoItem>[].obs;
  final RxBool isLoading = false.obs;
  final RxBool isLoadingMore = false.obs;
  final RxString errorMsg = ''.obs;
  final RxInt currentPage = 1.obs;
  final RxInt maxPage = 1.obs;
  final RxBool hasMore = true.obs;

  // --- 2. 热门精选 (/hots) 列表状态 ---
  final RxList<VideoItem> hotVideos = <VideoItem>[].obs;
  final RxBool isHotLoading = false.obs;
  final RxBool isHotLoadingMore = false.obs;
  final RxString hotErrorMsg = ''.obs;
  final RxInt hotCurrentPage = 1.obs;
  final RxInt hotMaxPage = 1.obs;
  final RxBool hotHasMore = true.obs;

  final Set<String> _seenHomeIds = <String>{};
  final Set<String> _seenHotIds = <String>{};

  int _homeDataGeneration = 0;
  int _homeFeedGeneration = 0;
  int _hotGeneration = 0;
  int _discoverGeneration = 0;
  bool _hotVisited = false;

  bool get _isTaiavActive =>
      !Get.isRegistered<RootController>() ||
      RootController.to.platform.value == AppPlatform.taiav;

  TaiAvSource? _resolveSource() {
    if (_injectedSource != null) return _injectedSource;
    final raw = SourceRegistry.byId(sourceId);
    if (raw is TaiAvSource) return raw;
    return null;
  }

  @override
  void onInit() {
    super.onInit();
    loadInitial();
  }

  @override
  void onClose() {
    _homeDataGeneration++;
    _homeFeedGeneration++;
    _hotGeneration++;
    _discoverGeneration++;
    super.onClose();
  }

  /// 切换底部标签：0 = 首页，1 = 热门，2 = 发现，3 = 我的。
  void switchTab(int index) {
    if (index < 0 || index > 3) return;
    currentTabIndex.value = index;
    SmartPreloadService.instance.onContextChanged(AppPlatform.taiav, index);
    if (index == 1 && !_hotVisited && hotItems.isEmpty && !isHotLoading.value) {
      _hotVisited = true;
      loadHot();
    } else if (index == 2 && discoverGroups.isEmpty && !isDiscoverLoading.value) {
      loadDiscover();
    }
  }

  /// 初始化加载首屏数据。
  Future<void> loadInitial() async {
    final src = _resolveSource();
    if (src == null) {
      homeError.value = 'TaiAV 内容源未注册，请重启应用后重试';
      errorMsg.value = homeError.value;
      return;
    }

    final videoCats = src.categoriesForChannel(ChannelType.video);
    final resolvedCats = videoCats.isNotEmpty
        ? videoCats
        : src.categoriesForChannel(ChannelType.home);
    categories.assignAll(resolvedCats);

    await loadHomeData();
  }

  /// 加载首页 (`/cn`) 结构化轮播与分区列表。
  Future<void> loadHomeData({bool forceRefresh = false}) async {
    final src = _resolveSource();
    if (src == null) {
      homeError.value = 'TaiAV 内容源未注册，请重启应用后重试';
      return;
    }
    if (isLoadingHome.value && !forceRefresh) return;

    final gen = ++_homeDataGeneration;
    const homeSnapKey = 'taiav_home_v1';
    if (homeData.value == null) {
      final snap = await DiskJsonSnapshotCache.instance.readJson(homeSnapKey);
      if (!isClosed && snap != null && snap['sections'] is List) {
        final heroes = (snap['hero'] is List)
            ? (snap['hero'] as List).whereType<Map>().map((e) => DiskJsonSnapshotCache.decodeCompactVideo(Map<String, dynamic>.from(e))).toList(growable: false)
            : const <VideoItem>[];
        final secs = (snap['sections'] as List)
            .whereType<Map>()
            .map((m) => TaiAvHomeSection(
                  title: (m['t'] ?? '').toString(),
                  morePath: m['m']?.toString(),
                  items: (m['items'] is List)
                      ? (m['items'] as List).whereType<Map>().map((e) => DiskJsonSnapshotCache.decodeCompactVideo(Map<String, dynamic>.from(e))).toList(growable: false)
                      : const <VideoItem>[],
                ))
            .toList(growable: false);
        if (heroes.isNotEmpty || secs.isNotEmpty) {
          homeData.value = TaiAvHomeData(heroItems: heroes, sections: secs);
        }
      }
    }
    isLoadingHome.value = homeData.value == null;
    homeError.value = '';
    try {
      final data = await src.fetchHomeData(
        forceRefresh: forceRefresh,
        onRevalidated: (fresh) {
          if (isClosed ||
              gen != _homeDataGeneration ||
              (fresh.heroItems.isEmpty && fresh.sections.isEmpty)) {
            return;
          }
          homeData.value = fresh;
        },
      );
      if (isClosed || gen != _homeDataGeneration) return;
      if (data.heroItems.isEmpty && data.sections.isEmpty) {
        if (homeData.value == null) {
          homeError.value = '首页暂无可用内容，请点击重试';
        }
        return;
      }
      homeData.value = data;
      if (data.heroItems.isNotEmpty || data.sections.isNotEmpty) {
        unawaited(DiskJsonSnapshotCache.instance.writeJson(homeSnapKey, {
          'hero': data.heroItems.take(8).map(DiskJsonSnapshotCache.encodeCompactVideo).toList(growable: false),
          'sections': data.sections
              .map((sec) => {
                    't': sec.title,
                    if (sec.morePath != null) 'm': sec.morePath,
                    'items': sec.items.take(12).map(DiskJsonSnapshotCache.encodeCompactVideo).toList(growable: false),
                  })
              .toList(growable: false),
        }));
      }
      if (data.heroItems.isNotEmpty && _isTaiavActive) {
        PreloadService.instance.preloadList(data.heroItems, isNewPage: true);
      }
    } catch (e) {
      if (isClosed || gen != _homeDataGeneration) return;
      AppLogger.i('TaiAV', 'loadHomeData failed: $e');
      homeError.value = _formatError(e, fallback: '首页加载失败，请稍后重试');
    } finally {
      if (!isClosed && gen == _homeDataGeneration) {
        isLoadingHome.value = false;
      }
    }
  }

  /// 加载发现页 (`/discover`) 11 组分类与标签。
  Future<void> loadDiscover({bool forceRefresh = false}) async {
    final src = _resolveSource();
    if (src == null || (isDiscoverLoading.value && !forceRefresh)) return;
    final gen = ++_discoverGeneration;
    isDiscoverLoading.value = true;
    try {
      final groups = await src.fetchDiscoverGroups(
        forceRefresh: forceRefresh,
        onRevalidated: (fresh) {
          if (isClosed || gen != _discoverGeneration || fresh.isEmpty) return;
          discoverGroups.assignAll(fresh);
        },
      );
      if (!isClosed && gen == _discoverGeneration && groups.isNotEmpty) {
        discoverGroups.assignAll(groups);
      }
    } catch (e) {
      AppLogger.i('TaiAV', 'loadDiscover failed: $e');
    } finally {
      if (!isClosed && gen == _discoverGeneration) {
        isDiscoverLoading.value = false;
      }
    }
  }

  /// 切换分类（null = 全部最新 `/cn`，非空 = `/cn/category/<name>` 或标签路径）。
  Future<void> selectCategory(String? cat) async {
    final normalized = (cat == null || cat.trim().isEmpty) ? null : cat.trim();
    if (selectedCategory.value == normalized &&
        videos.isNotEmpty &&
        errorMsg.value.isEmpty) {
      return;
    }
    selectedCategory.value = normalized;
    await refreshHome();
  }

  /// 刷新首页或当前选中分类的第 1 页。
  Future<void> refreshHome() async {
    if (isClosed) return;
    final source = _resolveSource();
    if (source == null) {
      errorMsg.value = 'TaiAV 内容源未注册，请重启应用后重试';
      return;
    }

    final gen = ++_homeFeedGeneration;
    final categoryPath = selectedCategory.value;
    final channel =
        categoryPath == null ? ChannelType.home : ChannelType.video;

    isLoading.value = true;
    isLoadingMore.value = false;
    errorMsg.value = '';

    try {
      final result = await source.fetchChannelPage(
        channel: channel,
        categoryPath: categoryPath,
        page: 1,
        pageSize: pageSize,
      );
      if (isClosed || gen != _homeFeedGeneration) return;

      _seenHomeIds.clear();
      final fresh = result.items
          .where((item) => _seenHomeIds.add(item.id))
          .toList(growable: false);
      videos.assignAll(fresh);
      currentPage.value = 1;
      hasMore.value = result.hasMore;
      maxPage.value = result.hasMore ? 2 : 1;
      if (fresh.isNotEmpty && _isTaiavActive) {
        PreloadService.instance.preloadList(fresh, isNewPage: true);
      }
    } catch (e) {
      if (isClosed || gen != _homeFeedGeneration) return;
      AppLogger.i('TaiAV', 'refreshHome failed ($categoryPath): $e');
      errorMsg.value = _formatError(e, fallback: '视频列表加载失败，请下拉重试');
    } finally {
      if (!isClosed && gen == _homeFeedGeneration) {
        isLoading.value = false;
      }
    }
  }

  /// 首页/分类触底加载下一页。
  Future<void> loadMoreHome() async {
    if (isClosed ||
        isLoading.value ||
        isLoadingMore.value ||
        !hasMore.value) {
      return;
    }
    final source = _resolveSource();
    if (source == null) {
      errorMsg.value = 'TaiAV 内容源未注册，请重启应用后重试';
      return;
    }

    final gen = _homeFeedGeneration;
    final nextPage = currentPage.value + 1;
    final categoryPath = selectedCategory.value;
    final channel =
        categoryPath == null ? ChannelType.home : ChannelType.video;

    isLoadingMore.value = true;
    errorMsg.value = '';

    try {
      final result = await source.fetchChannelPage(
        channel: channel,
        categoryPath: categoryPath,
        page: nextPage,
        pageSize: pageSize,
      );
      if (isClosed || gen != _homeFeedGeneration) return;

      final fresh = result.items
          .where((item) => _seenHomeIds.add(item.id))
          .toList(growable: false);
      if (fresh.isNotEmpty) {
        videos.addAll(fresh);
        if (_isTaiavActive) {
          PreloadService.instance.preloadList(fresh, isNewPage: false);
        }
      }
      currentPage.value = nextPage;
      hasMore.value = result.hasMore && fresh.isNotEmpty;
      maxPage.value = hasMore.value ? nextPage + 1 : nextPage;
    } catch (e) {
      if (isClosed || gen != _homeFeedGeneration) return;
      AppLogger.i('TaiAV', 'loadMoreHome page=$nextPage failed: $e');
      errorMsg.value = _formatError(e, fallback: '第 $nextPage 页加载失败，请稍后重试');
    } finally {
      if (!isClosed && gen == _homeFeedGeneration) {
        isLoadingMore.value = false;
      }
    }
  }

  /// 加载或刷新热门精选 (`/hots`) 第 1 页。
  Future<void> loadHot({bool forceRefresh = false}) async {
    if (isClosed) return;
    final source = _resolveSource();
    if (source == null) {
      hotErrorMsg.value = 'TaiAV 内容源未注册，请重启应用后重试';
      return;
    }

    final gen = ++_hotGeneration;
    const hotSnapKey = 'taiav_hot_v1';
    if (hotItems.isEmpty) {
      final snap = await DiskJsonSnapshotCache.instance.readJson(hotSnapKey);
      if (!isClosed && gen == _hotGeneration && snap != null && snap['items'] is List) {
        final cached = (snap['items'] as List)
            .whereType<Map>()
            .map((m) => TaiAvHotItem(
                  dateBucket: (m['p'] ?? 'week').toString(),
                  video: DiskJsonSnapshotCache.decodeCompactVideo(Map<String, dynamic>.from(m['v'] as Map)),
                ))
            .toList(growable: false);
        if (cached.isNotEmpty) {
          hotItems.assignAll(cached);
          hotVideos.assignAll(cached.map((e) => e.video));
        }
      }
    }
    isHotLoading.value = hotItems.isEmpty;
    isHotLoadingMore.value = false;
    hotErrorMsg.value = '';

    try {
      final grouped = await source.fetchHotsGrouped(
        forceRefresh: forceRefresh,
        onRevalidated: (freshGrouped) {
          if (isClosed || gen != _hotGeneration || freshGrouped.isEmpty) {
            return;
          }
          _seenHotIds.clear();
          hotItems.assignAll(freshGrouped);
          final fresh = freshGrouped
              .map((e) => e.video)
              .where((item) => _seenHotIds.add(item.id))
              .toList(growable: false);
          hotVideos.assignAll(fresh);
        },
      );
      if (isClosed || gen != _hotGeneration) return;

      if (grouped.isNotEmpty) {
        _hotVisited = true;
      }
      if (grouped.isNotEmpty) {
        unawaited(DiskJsonSnapshotCache.instance.writeJson(hotSnapKey, {
          'items': grouped
              .map((e) => {'p': e.period, 'v': DiskJsonSnapshotCache.encodeCompactVideo(e.video)})
              .toList(growable: false),
        }));
      }
      _seenHotIds.clear();
      hotItems.assignAll(grouped);
      final fresh = grouped
          .map((e) => e.video)
          .where((item) => _seenHotIds.add(item.id))
          .toList(growable: false);
      hotVideos.assignAll(fresh);
      hotCurrentPage.value = 1;
      hotHasMore.value = false;
      hotMaxPage.value = 1;
      if (fresh.isNotEmpty && _isTaiavActive) {
        PreloadService.instance.preloadList(fresh, isNewPage: true);
      }
    } catch (e) {
      if (isClosed || gen != _hotGeneration) return;
      AppLogger.i('TaiAV', 'loadHot failed: $e');
      hotErrorMsg.value = _formatError(e, fallback: '热门精选加载失败，请下拉重试');
    } finally {
      if (!isClosed && gen == _hotGeneration) {
        isHotLoading.value = false;
      }
    }
  }

  /// 热门精选触底加载下一页。
  Future<void> loadMoreHot() async {
    if (isClosed ||
        isHotLoading.value ||
        isHotLoadingMore.value ||
        !hotHasMore.value) {
      return;
    }
    final source = _resolveSource();
    if (source == null) {
      hotErrorMsg.value = 'TaiAV 内容源未注册，请重启应用后重试';
      return;
    }

    final gen = _hotGeneration;
    final nextPage = hotCurrentPage.value + 1;
    isHotLoadingMore.value = true;
    hotErrorMsg.value = '';

    try {
      final result = await source.fetchChannelPage(
        channel: ChannelType.video,
        categoryPath: hotPath,
        page: nextPage,
        pageSize: pageSize,
      );
      if (isClosed || gen != _hotGeneration) return;

      final fresh = result.items
          .where((item) => _seenHotIds.add(item.id))
          .toList(growable: false);
      if (fresh.isNotEmpty) {
        hotVideos.addAll(fresh);
        PreloadService.instance.preloadList(fresh, isNewPage: false);
      }
      hotCurrentPage.value = nextPage;
      hotHasMore.value = result.hasMore && fresh.isNotEmpty;
      hotMaxPage.value = hotHasMore.value ? nextPage + 1 : nextPage;
    } catch (e) {
      if (isClosed || gen != _hotGeneration) return;
      AppLogger.i('TaiAV', 'loadMoreHot page=$nextPage failed: $e');
      hotErrorMsg.value = _formatError(e, fallback: '热门第 $nextPage 页加载失败，请重试');
    } finally {
      if (!isClosed && gen == _hotGeneration) {
        isHotLoadingMore.value = false;
      }
    }
  }

  /// 跳转全局搜索页。
  void search(String kw) {
    final clean = kw.trim();
    AppNavigator.toSearch(keyword: clean.isEmpty ? null : clean);
  }

  String _formatError(Object error, {required String fallback}) {
    if (error is TimeoutException) {
      return '请求超时，请检查网络或代理设置后重试';
    }
    final text = error.toString().toLowerCase();
    if (text.contains('handshake')) {
      return 'TLS 握手失败，请开启代理全局模式或将 taiav.com 加入代理规则后重试';
    }
    if (text.contains('socket') ||
        text.contains('connection') ||
        text.contains('failed host lookup')) {
      return '网络连接失败，请检查网络或代理设置';
    }
    if (text.contains('403') || text.contains('cloudflare')) {
      return '站点访问受限 (403)，请稍后重试或切换网络节点';
    }
    if (text.contains('502') || text.contains('503') || text.contains('504')) {
      return '站点服务暂时不可用，请稍后重试';
    }
    return fallback;
  }
}
