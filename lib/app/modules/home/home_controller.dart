/// 首页模块：频道与分类切换 + 九色热搜 + 分页加载去重。
library;

import 'package:flutter/widgets.dart';
import '../../services/disk_swr_cache.dart';
import 'dart:async';
import 'package:get/get.dart';

import '../../core/paging/paged_list_state.dart';
import '../../data/models/video_item.dart';
import '../../data/sources/site91_source.dart';
import '../../data/sources/site91md_source.dart';
import '../../data/sources/video_source.dart';
import '../../routes/app_routes.dart';
import '../../services/preload_service.dart';
import '../root/root_controller.dart';
import '../search/search_controller.dart' as search_module;

class HomeController extends GetxController {
  HomeController(VideoSource initialSource) : _source = initialSource.obs;

  final Rx<VideoSource> _source;
  VideoSource get source => _source.value;

  static const int pageSize = 12;

  final paging = PagedListState<VideoItem>(initiallyLoading: true);
  RxList<VideoItem> get videos => paging.items;
  RxBool get loadingFirst => paging.loadingFirst;
  RxBool get loadingMore => paging.loadingPage;
  RxBool get hasMore => paging.hasMore;
  RxInt get currentPage => paging.page;
  int? _failedJumpPage;
  RxnString get error => paging.error;
  RxnString get loadMoreError => paging.pageError;
  final RxList<VideoCategory> site91mdCategories = <VideoCategory>[].obs;
  final RxBool loadingSite91mdCategories = false.obs;
  final RxnString site91mdCategoriesError = RxnString();
  int _navigationGeneration = 0;

  Future<void> loadSite91mdCategories({bool refresh = false}) async {
    final source = _source.value;
    final generation = ++_navigationGeneration;
    if (source is! Site91MdSource) {
      loadingSite91mdCategories.value = false;
      site91mdCategoriesError.value = null;
      return;
    }
    const catKey = 'site91md_categories_v1';
    if (site91mdCategories.isEmpty) {
      final snap = await DiskJsonSnapshotCache.instance.readJson(catKey);
      if (isClosed || generation != _navigationGeneration || !identical(source, _source.value)) return;
      if (snap != null && snap['cats'] is List) {
        final cached = (snap['cats'] as List)
            .whereType<Map>()
            .map((m) => VideoCategory(id: (m['id'] ?? '').toString(), name: (m['n'] ?? '').toString(), path: (m['p'] ?? '').toString()))
            .where((c) => c.id.isNotEmpty)
            .toList(growable: false);
        if (cached.isNotEmpty) site91mdCategories.assignAll(cached);
      }
    }
    loadingSite91mdCategories.value = site91mdCategories.isEmpty;
    site91mdCategoriesError.value = null;
    try {
      await source.fetchCategories(refresh: refresh);
      if (isClosed || generation != _navigationGeneration || !identical(source, _source.value)) return;
      final fresh = source.categoriesForChannel(ChannelType.video);
      site91mdCategories.assignAll(fresh);
      if (fresh.isNotEmpty) {
        unawaited(DiskJsonSnapshotCache.instance.writeJson(catKey, {
          'cats': fresh.map((c) => {'id': c.id, 'n': c.name, 'p': c.path}).toList(growable: false),
        }));
      }
    } catch (e) {
      if (!isClosed && generation == _navigationGeneration && site91mdCategories.isEmpty) {
        site91mdCategoriesError.value = '栏目加载失败：$e';
      }
    } finally {
      if (!isClosed && generation == _navigationGeneration) {
        loadingSite91mdCategories.value = false;
      }
    }
  }

  final ScrollController scroll = ScrollController();

  /// 当前选中的大频道（首页、视频、蝌蚪、精品）
  final Rx<ChannelType> currentChannel = ChannelType.home.obs;

  /// 当前选中的子分类 / 专区
  final Rxn<VideoCategory> currentCategory = Rxn<VideoCategory>();

  /// 首页热搜词列表与折叠状态
  final RxList<String> hotKeywords = <String>[].obs;
  final RxBool hotKeywordsExpanded = false.obs;
  final RxBool loadingKeywords = false.obs;

  /// 严格去重集合，确保下拉触底加载绝无重复视频
  final Set<String> _seenVideoIds = <String>{};

  int _page = 0;
  bool _inFlight = false;
  int _keywordGeneration = 0;

  String get sourceName => _source.value.displayName;

  /// 当前频道的子分类集合
  List<VideoCategory> get currentCategories =>
      _source.value.categoriesForChannel(currentChannel.value);

  String get currentTitle {
    if (_source.value.id == 'hanime1') {
      switch (currentChannel.value) {
        case ChannelType.home:
          return 'Hanime1 动漫';
        case ChannelType.video:
          return '番剧 · ${currentCategory.value?.name ?? "精选"}';
        case ChannelType.kedou:
          return '榜单 · ${currentCategory.value?.name ?? "排行"}';
        case ChannelType.vod:
          return '我的 · ${currentCategory.value?.name ?? "专区"}';
      }
    }
    if (_source.value.id == 'site91md') {
      return currentCategory.value?.name ?? _source.value.displayName;
    }
    switch (currentChannel.value) {
      case ChannelType.home:
        // 91麻豆 的首页标题用它自己的展示名，避免串成 91 的「九色」。
        return _source.value.id == 'site91md'
            ? _source.value.displayName
            : '91PORNY 九色';
      case ChannelType.video:
        return '视频 · ${currentCategory.value?.name ?? "精选"}';
      case ChannelType.kedou:
        return '蝌蚪 · ${currentCategory.value?.name ?? "精选"}';
      case ChannelType.vod:
        return '精品 · ${currentCategory.value?.name ?? "全部"}';
    }
  }

  VideoCategory? defaultCategoryFor(ChannelType channel) {
    final list = _source.value.categoriesForChannel(channel);
    if (channel == ChannelType.home) return null;
    return list.isNotEmpty ? list.first : null;
  }

  /// 动态切换数据源
  void switchSource(VideoSource newSource) {
    if (_source.value.id == newSource.id) return;
    _source.value = newSource;
    SourceRegistry.setActiveSource(newSource);
    Get.replace<VideoSource>(newSource);
    currentChannel.value = ChannelType.home;
    currentCategory.value = null;
    videos.clear();
    _seenVideoIds.clear();
    _page = 0;
    hotKeywords.clear();
    site91mdCategories.clear();
    loadSite91mdCategories();
    loadFirstPage(supersede: true);
    if (newSource.id != 'site91md') {
      loadHotKeywords();
    }
  }

  @override
  void onInit() {
    super.onInit();
    scroll.addListener(_onScroll);
    loadSite91mdCategories();
    loadFirstPage();
    if (_source.value.id != 'site91md') {
      loadHotKeywords();
    }
  }

  @override
  void onClose() {
    _navigationGeneration++;
    paging.invalidateRequests();
    _keywordGeneration++;
    scroll.dispose();
    super.onClose();
  }

  /// 切换大频道（可传入具体分类，若未传则使用默认分类）
  String _homeSnapKey() =>
      'home_${_source.value.id}_${currentChannel.value.name}_${currentCategory.value?.path ?? ''}';

  void switchChannel(ChannelType channel, [VideoCategory? category]) {
    currentChannel.value = channel;
    currentCategory.value = category ?? defaultCategoryFor(channel);
    _seenVideoIds.clear();
    _page = 1;
    currentPage.value = 1;
    paging.recordSuccess(append: false);
    final mem = DiskJsonSnapshotCache.instance.peekMemory(_homeSnapKey());
    if (mem != null && mem['items'] is List && (mem['items'] as List).isNotEmpty) {
      final cached = (mem['items'] as List)
          .whereType<Map>()
          .map((e) => DiskJsonSnapshotCache.decodeCompactVideo(Map<String, dynamic>.from(e)))
          .toList(growable: false);
      _seenVideoIds.addAll(cached.map((v) => v.id));
      videos.assignAll(cached);
    } else {
      videos.clear();
    }
    loadFirstPage(supersede: true);
  }

  /// 切换当前频道内的分类
  void selectCategory(VideoCategory category) {
    if (currentCategory.value?.id == category.id) return;
    currentCategory.value = category;
    final mem = DiskJsonSnapshotCache.instance.peekMemory(_homeSnapKey());
    if (mem != null && mem['items'] is List && (mem['items'] as List).isNotEmpty) {
      final cached = (mem['items'] as List)
          .whereType<Map>()
          .map((e) => DiskJsonSnapshotCache.decodeCompactVideo(Map<String, dynamic>.from(e)))
          .toList(growable: false);
      videos.assignAll(cached);
    } else {
      videos.clear();
    }
    loadFirstPage(supersede: true);
  }

  /// 加载首屏数据（清空历史去重记录）
  Future<void> loadFirstPage({bool supersede = false, int page = 1}) async {
    if (_inFlight && !supersede) return;
    final generation = paging.beginRequest();
    final source = _source.value;
    final channel = currentChannel.value;
    final categoryPath = currentCategory.value?.path;
    _inFlight = true;
    final snapKey = page == 1 ? _homeSnapKey() : null;
    if (snapKey != null && videos.isEmpty) {
      final snap = await DiskJsonSnapshotCache.instance.readJson(snapKey);
      if (isClosed || !paging.isCurrent(generation)) return;
      if (snap != null && snap['items'] is List) {
        final cached = (snap['items'] as List)
            .whereType<Map>()
            .map((e) => DiskJsonSnapshotCache.decodeCompactVideo(Map<String, dynamic>.from(e)))
            .toList(growable: false);
        if (cached.isNotEmpty) {
          videos.assignAll(cached);
        }
      }
    }
    loadingMore.value = false;
    loadingFirst.value = videos.isEmpty;
    error.value = null;
    loadMoreError.value = null;
    _failedJumpPage = null;

    try {
      final result = await source.fetchChannelPage(
        channel: channel,
        categoryPath: categoryPath,
        page: page,
        pageSize: pageSize,
      );

      if (!paging.isCurrent(generation)) return;
      paging.recordSuccess(append: false);
      _seenVideoIds.clear();
      final newItems = result.items
          .where((v) => _seenVideoIds.add(v.id))
          .toList();
      if (snapKey != null && newItems.isNotEmpty) {
        unawaited(DiskJsonSnapshotCache.instance.writeJson(snapKey, {
          'items': newItems.take(36).map(DiskJsonSnapshotCache.encodeCompactVideo).toList(growable: false),
        }));
      }
      videos.assignAll(newItems);
      _schedulePreload(newItems, isNewPage: true, generation: generation);
      _page = page;
      currentPage.value = page;
      hasMore.value = result.hasMore;

      if (scroll.hasClients &&
          scroll.positions.length == 1 &&
          scroll.position.hasContentDimensions) {
        scroll.jumpTo(0);
      }
    } catch (e) {
      if (paging.isCurrent(generation)) {
        if (videos.isEmpty) {
          error.value = '内容加载失败：$e';
        } else {
          loadMoreError.value = '第 $page 页加载失败，请重试';
          _failedJumpPage = page;
        }
      }
    } finally {
      if (paging.isCurrent(generation)) {
        loadingFirst.value = false;
        _inFlight = false;
      }
    }
  }

  /// 触底加载下一页（全量过滤重复条目，若全重叠则自动翻下一页）
  Future<void> loadMore({int emptyOverlapHops = 0}) async {
    if (_inFlight || !hasMore.value || loadingFirst.value) return;
    _inFlight = true;
    final generation = paging.requestGeneration;
    final source = _source.value;
    final channel = currentChannel.value;
    final categoryPath = currentCategory.value?.path;
    loadingMore.value = true;
    loadMoreError.value = null;

    try {
      int targetPage = _page + 1;
      final result = await source.fetchChannelPage(
        channel: channel,
        categoryPath: categoryPath,
        page: targetPage,
        pageSize: pageSize,
      );

      if (!paging.isCurrent(generation)) return;
      paging.recordSuccess(append: true);
      final newItems = result.items
          .where((v) => _seenVideoIds.add(v.id))
          .toList();
      if (newItems.isNotEmpty) {
        videos.addAll(newItems);
        _page = targetPage;
        currentPage.value = targetPage;
        hasMore.value = result.hasMore;
        _schedulePreload(newItems, isNewPage: false, generation: generation);
      } else {
        // 如果拉到了条目但全部已存在于界面中（如官网分类交集），尝试再探一页（最多连续 3 页）
        if (result.hasMore && emptyOverlapHops < 3 && targetPage < 50) {
          _page = targetPage;
          currentPage.value = targetPage;
          _inFlight = false;
          loadingMore.value = false;
          await loadMore(emptyOverlapHops: emptyOverlapHops + 1);
          return;
        } else {
          hasMore.value = false;
        }
      }
    } catch (e) {
      if (paging.isCurrent(generation)) {
        loadMoreError.value = '下一页加载失败，请重试';
      }
    } finally {
      if (paging.isCurrent(generation)) {
        loadingMore.value = false;
        _inFlight = false;
      }
    }
  }

  void _schedulePreload(
    List<VideoItem> items, {
    required bool isNewPage,
    required int generation,
  }) {
    if (items.isEmpty || !PreloadService.instance.isPreloadEnabled) return;
    final sample = items.take(4).toList(growable: false);
    Future<void>.delayed(const Duration(milliseconds: 1200), () {
      if (isClosed || !paging.isCurrent(generation)) return;
      if (Get.isRegistered<RootController>() &&
          RootController.to.platform.value.id != _source.value.id) {
        return;
      }
      PreloadService.instance.preloadList(sample, isNewPage: isNewPage);
    });
  }

  Future<void> retryOrLoadMore() async {
    final target = _failedJumpPage;
    if (target != null) {
      await loadFirstPage(page: target);
    } else {
      await loadMore();
    }
  }

  Future<void> jumpToPage(int page) async {
    if (page < 1 || loadingFirst.value || loadingMore.value) return;
    await loadFirstPage(page: page);
  }

  /// 加载首页热搜词
  Future<void> loadHotKeywords() async {
    final generation = ++_keywordGeneration;
    final source = _source.value;
    loadingKeywords.value = true;
    try {
      final kws = await source.fetchHotKeywords();
      if (isClosed || generation != _keywordGeneration) return;
      hotKeywords.assignAll(kws);
    } catch (_) {
      if (isClosed || generation != _keywordGeneration) return;
      hotKeywords.assignAll(Site91Source.defaultHotKeywords);
    } finally {
      if (!isClosed && generation == _keywordGeneration) loadingKeywords.value = false;
    }
  }

  void toggleHotKeywordsExpand() {
    hotKeywordsExpanded.value = !hotKeywordsExpanded.value;
  }

  /// 点击热搜词直达搜索
  void searchKeyword(String kw) {
    final cleanKw = kw.trim();
    if (cleanKw.isEmpty) return;

    if (Get.isRegistered<search_module.SearchController>()) {
      final sCtrl = Get.find<search_module.SearchController>();
      sCtrl.searchWithKeyword(cleanKw);
    }

    Get.toNamed<dynamic>(AppRoutes.search, arguments: cleanKw);
  }

  void _onScroll() {
    if (!scroll.hasClients ||
        _inFlight ||
        !hasMore.value ||
        loadingFirst.value ||
        loadMoreError.value != null) {
      return;
    }
    final position = scroll.position;
    if (!position.hasContentDimensions ||
        position.maxScrollExtent <= 0 ||
        position.pixels <= 0) {
      return;
    }
    if (position.pixels >= position.maxScrollExtent - 1000) {
      loadMore();
    }
  }
}
