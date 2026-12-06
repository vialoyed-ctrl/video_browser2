/// “动态”板块控制器：
/// 负责汇聚所有已关注 UP 主的作品，并支持：
/// 1. 按发布时间从新到旧严格排序；
/// 2. 每页 24 个视频，支持页码翻页；
/// 3. 顶部切换查看“全部关注”或单个 UP 主；
/// 4. 监听关注变动实时自动刷新。
library;

import 'dart:async';
import '../../services/disk_swr_cache.dart';

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/app_logger.dart';
import '../../data/models/video_item.dart';
import '../../data/sources/video_source.dart';
import '../../services/preload_service.dart';
import '../../services/user_service.dart';

class FeedController extends GetxController {
  static final _secondsAgoRe = RegExp(r'(\d+)\s*秒前');
  static final _minutesAgoRe = RegExp(r'(\d+)\s*分钟前');
  static final _hoursAgoRe = RegExp(r'(\d+)\s*小时前');
  static final _daysAgoRe = RegExp(r'(\d+)\s*天前');
  static final _weeksAgoRe = RegExp(r'(\d+)\s*(?:周|个星期)前');
  static final _monthsAgoRe = RegExp(r'(\d+)\s*(?:个?月)前');
  static final _yearsAgoRe = RegExp(r'(\d+)\s*年前');
  static final _absoluteDateRe = RegExp(r'(\d{4}-\d{1,2}-\d{1,2})');

  static const int pageSize = 24;

  final VideoSource _source =
      SourceRegistry.byId('site91') ?? Get.find<VideoSource>();
  final UserService _userSvc = Get.find<UserService>();

  final ScrollController scrollController = ScrollController();

  /// 当前选中的 UP 主（'ALL' 代表全部关注 UP 主聚合流）
  final RxString selectedAuthor = 'ALL'.obs;

  /// 加载状态与错误
  final RxBool isLoading = false.obs;
  final RxBool isLoadingMore = false.obs;
  final RxnString error = RxnString();
  final RxnString loadMoreError = RxnString();
  final RxInt replacementGeneration = 0.obs;
  bool lastLoadWasAppend = false;
  int _displayStartPage = 1;
  bool get hasMore => currentPage.value < totalPages.value;

  /// 分页信息
  final RxInt currentPage = 1.obs;
  final RxInt totalPages = 1.obs;
  final RxInt totalCount = 0.obs;

  /// 当前页展示的 24 个视频
  final RxList<VideoItem> displayVideos = <VideoItem>[].obs;

  /// 内存中已拉取聚合排序的全部视频池（按时间从新到旧排好）
  final List<VideoItem> _aggregatedPool = <VideoItem>[];
  final Set<String> _seenVideoIds = <String>{};
  final Map<String, DateTime> _publishedDateCache = <String, DateTime>{};

  /// 每个作者已拉取到的网站底层页码：author -> fetchedPage
  final Map<String, int> _authorFetchedPages = <String, int>{};
  final Map<String, int> _authorTotalPages = <String, int>{};
  final Map<String, int> _authorTotalItems = <String, int>{};
  final Map<String, bool> _authorHasMore = <String, bool>{};

  int _request = 0;
  Worker? _subscriptionsWorker;

  @override
  void onInit() {
    super.onInit();
    // 监听关注列表变动，发生变化时重置刷新
    _subscriptionsWorker = ever(_userSvc.subscriptions, (_) {
      if (!isClosed) {
        loadData(reset: true);
      }
    });
  }

  @override
  void onReady() {
    super.onReady();
    loadData(reset: true);
  }

  @override
  void onClose() {
    _request++;
    _subscriptionsWorker?.dispose();
    scrollController.dispose();
    super.onClose();
  }

  List<String> get subscriptions => _userSvc.latestSubscriptions;

  String _snapKey(String author) => 'site91_feed_$author';

  void selectAuthor(String author) {
    if (selectedAuthor.value == author) return;
    selectedAuthor.value = author;
    _displayStartPage = 1;
    lastLoadWasAppend = false;
    replacementGeneration.value++;
    loadMoreError.value = null;
    final mem = DiskJsonSnapshotCache.instance.peekMemory(_snapKey(author));
    if (mem != null && mem['items'] is List && (mem['items'] as List).isNotEmpty) {
      final cached = (mem['items'] as List)
          .whereType<Map>()
          .map((e) => DiskJsonSnapshotCache.decodeCompactVideo(Map<String, dynamic>.from(e)))
          .toList(growable: false);
      displayVideos.assignAll(cached.take(pageSize));
      totalCount.value = cached.length;
      totalPages.value = max(1, (cached.length / pageSize).ceil());
      currentPage.value = 1;
    } else {
      displayVideos.clear();
    }
    loadData(reset: true);
  }

  /// 重新加载或初次加载
  Future<void> loadData({bool reset = false}) async {
    if (isClosed || (!reset && isLoading.value)) return;
    final request = ++_request;
    if (subscriptions.isEmpty) {
      isLoading.value = false;
      isLoadingMore.value = false;
      error.value = null;
      displayVideos.clear();
      _aggregatedPool.clear();
      _seenVideoIds.clear();
      _publishedDateCache.clear();
      totalPages.value = 1;
      totalCount.value = 0;
      currentPage.value = 1;
      _displayStartPage = 1;
      lastLoadWasAppend = false;
      replacementGeneration.value++;
      loadMoreError.value = null;
      return;
    }

    if (reset) {
      isLoadingMore.value = false;
      currentPage.value = 1;
      _displayStartPage = 1;
      lastLoadWasAppend = false;
      replacementGeneration.value++;
      loadMoreError.value = null;
      _aggregatedPool.clear();
      _seenVideoIds.clear();
      _publishedDateCache.clear();
      _authorFetchedPages.clear();
      _authorTotalPages.clear();
      _authorTotalItems.clear();
      _authorHasMore.clear();
    }

    final currentTargetAuthor = selectedAuthor.value;
    final sKey = _snapKey(currentTargetAuthor);
    var oldIds = displayVideos.map((e) => e.id).toList(growable: false);
    if (reset && displayVideos.isEmpty) {
      final snap = await DiskJsonSnapshotCache.instance.readJson(sKey);
      if (!isClosed && request == _request && snap != null && snap['items'] is List) {
        final cached = (snap['items'] as List)
            .whereType<Map>()
            .map((e) => DiskJsonSnapshotCache.decodeCompactVideo(Map<String, dynamic>.from(e)))
            .toList(growable: false);
        if (cached.isNotEmpty) {
          displayVideos.assignAll(cached.take(pageSize));
          totalCount.value = cached.length;
          totalPages.value = max(1, (cached.length / pageSize).ceil());
          oldIds = cached.map((e) => e.id).toList(growable: false);
        }
      }
    }
    isLoading.value = displayVideos.isEmpty;
    error.value = null;

    try {
      if (currentTargetAuthor != 'ALL') {
        await _fetchSingleAuthorMore(currentTargetAuthor, request);
      } else {
        await _fetchAggregatedMore(request);
      }
      if (isClosed || request != _request) return;
      if (_aggregatedPool.isNotEmpty) {
        final added = DiskJsonSnapshotCache.countAdded(oldIds, _aggregatedPool.map((e) => e.id));
        unawaited(DiskJsonSnapshotCache.instance.writeJson(sKey, {
          'items': _aggregatedPool.take(48).map(DiskJsonSnapshotCache.encodeCompactVideo).toList(growable: false),
        }));
        lastLoadWasAppend = false;
        replacementGeneration.value++;
        _updateDisplayPage();
        if (oldIds.isNotEmpty) DiskJsonSnapshotCache.notifyUpdated(added);
      } else if (displayVideos.isEmpty) {
        _updateDisplayPage();
      }
    } catch (e, stack) {
      if (isClosed || request != _request) return;
      AppLogger.e('FeedController', '加载动态视频失败: $e', e, stack);
      error.value = '加载动态失败: $e';
    } finally {
      if (!isClosed && request == _request) isLoading.value = false;
    }
  }

  /// 上一页
  void previousPage() {
    if (isClosed || isLoading.value) return;
    final request = _request;
    if (currentPage.value > 1) {
      currentPage.value--;
      _displayStartPage = currentPage.value;
      lastLoadWasAppend = false;
      replacementGeneration.value++;
      if (isClosed || request != _request) return;
      _updateDisplayPage();
      _scrollToTop();
    }
  }

  /// 下一页（累积追加在底部）
  Future<void> nextPage() async {
    if (isClosed || isLoading.value || isLoadingMore.value) return;
    final request = _request;
    if (currentPage.value < totalPages.value) {
      final targetPage = currentPage.value + 1;
      final neededCount = targetPage * pageSize;
      isLoadingMore.value = true;
      loadMoreError.value = null;
      try {
        if (_aggregatedPool.length < neededCount) {
          for (var round = 0; round < 10 && _aggregatedPool.length < neededCount; round++) {
            final beforeLen = _aggregatedPool.length;
            if (selectedAuthor.value == 'ALL') {
              await _fetchAggregatedMore(request);
            } else {
              await _fetchSingleAuthorMore(selectedAuthor.value, request);
            }
            if (isClosed || request != _request) return;
            if (_aggregatedPool.length == beforeLen) break;
          }
        }
        if (isClosed || request != _request) return;
        currentPage.value = targetPage;
        lastLoadWasAppend = true;
        _updateDisplayPage();
      } catch (_) {
        if (!isClosed && request == _request) {
          loadMoreError.value = '加载下一页失败，点击重试';
        }
      } finally {
        if (!isClosed && request == _request) isLoadingMore.value = false;
      }
    }
  }

  /// 跳转至指定页（重置从目标页开始）
  Future<void> goToPage(int target) async {
    if (isClosed || isLoading.value || isLoadingMore.value) return;
    final request = _request;
    if (target < 1 ||
        target > totalPages.value ||
        target == currentPage.value) {
      return;
    }
    final neededCount = target * pageSize;
    isLoadingMore.value = true;
    loadMoreError.value = null;
    try {
      if (_aggregatedPool.length < neededCount) {
        for (var round = 0; round < 10 && _aggregatedPool.length < neededCount; round++) {
          final beforeLen = _aggregatedPool.length;
          if (selectedAuthor.value == 'ALL') {
            await _fetchAggregatedMore(request);
          } else {
            await _fetchSingleAuthorMore(selectedAuthor.value, request);
          }
          if (isClosed || request != _request) return;
          if (_aggregatedPool.length == beforeLen) break;
        }
      }
      if (isClosed || request != _request) return;
      _displayStartPage = target;
      currentPage.value = target;
      lastLoadWasAppend = false;
      replacementGeneration.value++;
      _updateDisplayPage();
      _scrollToTop();
    } catch (_) {
      if (!isClosed && request == _request) {
        loadMoreError.value = '跳转页码失败，点击重试';
      }
    } finally {
      if (!isClosed && request == _request) isLoadingMore.value = false;
    }
  }

  void _scrollToTop() {
    if (scrollController.hasClients) {
      scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  /// 根据当前 currentPage 更新 displayVideos
  void _updateDisplayPage() {
    final poolPages = max(1, (_aggregatedPool.length / pageSize).ceil());
    var computedTotalCount = _aggregatedPool.length;
    var computedTotalPages = poolPages;
    final author = selectedAuthor.value;
    if (author != 'ALL') {
      final serverItems = _authorTotalItems[author] ?? 0;
      final serverPages = _authorTotalPages[author] ?? 0;
      final hasMore = _authorHasMore[author] ?? false;
      if (serverItems > computedTotalCount) {
        computedTotalCount = serverItems;
      }
      final byItems = serverItems > 0 ? (serverItems / pageSize).ceil() : 0;
      computedTotalPages = max(poolPages, max(serverPages, byItems));
      if (hasMore && computedTotalPages <= poolPages) {
        computedTotalPages = poolPages + 1;
      }
    } else if (subscriptions.isNotEmpty) {
      var sumItems = 0;
      var anyMore = false;
      for (final a in subscriptions) {
        final ti = _authorTotalItems[a] ?? 0;
        if (ti > 0) sumItems += ti;
        if (_authorHasMore[a] ?? false) anyMore = true;
      }
      if (sumItems > computedTotalCount) {
        computedTotalCount = sumItems;
      }
      final bySum = sumItems > 0 ? (sumItems / pageSize).ceil() : 0;
      computedTotalPages = max(poolPages, bySum);
      if (anyMore && computedTotalPages <= poolPages) {
        computedTotalPages = poolPages + 1;
      }
    }
    totalCount.value = computedTotalCount;
    totalPages.value = computedTotalPages;

    if (_displayStartPage > totalPages.value) {
      _displayStartPage = totalPages.value;
    }
    if (currentPage.value > totalPages.value) {
      currentPage.value = totalPages.value;
    }
    if (currentPage.value < _displayStartPage) {
      currentPage.value = _displayStartPage;
    }

    final start = (_displayStartPage - 1) * pageSize;
    if (start >= _aggregatedPool.length) {
      displayVideos.clear();
      return;
    }
    final end = min(currentPage.value * pageSize, _aggregatedPool.length);
    final pageItems = _aggregatedPool.sublist(start, end);
    displayVideos.assignAll(pageItems);
    final latestStart = max(start, (currentPage.value - 1) * pageSize);
    if (latestStart < end) {
      PreloadService.instance.preloadList(_aggregatedPool.sublist(latestStart, end));
    }
  }

  /// 拉取全部关注作者的一批视频并合并排序（限流并发，避免打满连接池触发风控）
  Future<void> _fetchAggregatedMore(int request) async {
    final authors = subscriptions;
    if (authors.isEmpty) return;

    const int maxConcurrent = 4;
    final results = List<VideoPage?>.filled(authors.length, null);
    var cursor = 0;

    Future<void> worker() async {
      while (true) {
        if (isClosed || request != _request) return;
        final index = cursor++;
        if (index >= authors.length) return;
        final author = authors[index];
        if (_authorHasMore[author] == false) continue;
        final nextPage = (_authorFetchedPages[author] ?? 0) + 1;
        results[index] = await _fetchAuthorPage(author, nextPage);
      }
    }

    final workerCount = min(maxConcurrent, authors.length);
    await Future.wait<void>(
      List<Future<void>>.generate(workerCount, (_) => worker()),
    );
    if (isClosed || request != _request) return;

    final batch = <VideoItem>[];
    for (int i = 0; i < authors.length; i++) {
      final author = authors[i];
      final res = results[i];
      if (res == null) continue;
      if (res.totalPages > 0) _authorTotalPages[author] = res.totalPages;
      if (res.totalItems > 0) _authorTotalItems[author] = res.totalItems;
      _authorHasMore[author] = res.hasMore && res.items.isNotEmpty;
      if (res.items.isNotEmpty) {
        _authorFetchedPages[author] = (_authorFetchedPages[author] ?? 0) + 1;
        for (final item in res.items) {
          if (_seenVideoIds.add(item.id)) {
            batch.add(item);
          }
        }
      }
    }
    final now = DateTime.now();
    for (final item in batch) {
      _publishedDateCache.putIfAbsent(item.id, () => parsePublishedDate(item.publishedAt, reference: now));
    }
    batch.sort((a, b) => _publishedDateCache[b.id]!.compareTo(_publishedDateCache[a.id]!));
    _aggregatedPool.addAll(batch);
  }

  /// 拉取单个作者的视频（并发拉取连续 2 页以凑足 24 个视频）
  Future<void> _fetchSingleAuthorMore(String author, int request) async {
    final basePage = _authorFetchedPages[author] ?? 0;
    final pages = await Future.wait<VideoPage>(<Future<VideoPage>>[
      _fetchAuthorPage(author, basePage + 1),
      _fetchAuthorPage(author, basePage + 2),
    ]);
    if (isClosed || request != _request) return;

    for (int k = 0; k < pages.length; k++) {
      final res = pages[k];
      if (res.totalPages > 0) _authorTotalPages[author] = res.totalPages;
      if (res.totalItems > 0) _authorTotalItems[author] = res.totalItems;
      _authorHasMore[author] = res.hasMore && res.items.isNotEmpty;
      if (res.items.isEmpty) break;
      _authorFetchedPages[author] = basePage + k + 1;
      for (final item in res.items) {
        if (_seenVideoIds.add(item.id)) {
          _aggregatedPool.add(item);
        }
      }
    }

    _sortAggregatedPool();
  }

  void _sortAggregatedPool() {
    final now = DateTime.now();
    for (final item in _aggregatedPool) {
      _publishedDateCache.putIfAbsent(
        item.id,
        () => parsePublishedDate(item.publishedAt, reference: now),
      );
    }
    _aggregatedPool.sort(
      (a, b) => _publishedDateCache[b.id]!.compareTo(_publishedDateCache[a.id]!),
    );
  }

  Future<VideoPage> _fetchAuthorPage(String author, int page) async {
    final clean = author.trim();
    if (clean.isEmpty) {
      return VideoPage(items: const <VideoItem>[], page: page, hasMore: false);
    }
    try {
      final res = await _source.search(
        query: SearchQuery(keyword: clean, searchType: SearchType.authorId),
        page: page,
        pageSize: pageSize,
      );
      if (res.items.isNotEmpty || page > 1) return res;
      final kwRes = await _source.search(
        query: SearchQuery(keyword: clean, searchType: SearchType.videoName),
        page: page,
        pageSize: pageSize,
      );
      if (kwRes.items.isEmpty) return kwRes;
      final lower = clean.toLowerCase();
      final exact = kwRes.items
          .where((v) => v.author.trim().toLowerCase() == lower || v.author.toLowerCase().contains(lower))
          .toList(growable: false);
      return VideoPage(
        items: exact.isNotEmpty ? exact : kwRes.items,
        page: kwRes.page,
        totalPages: kwRes.totalPages,
        totalItems: kwRes.totalItems,
        hasMore: kwRes.hasMore,
      );
    } catch (e) {
      AppLogger.w('FeedController', '拉取作者 [$clean] 第 $page 页失败: $e');
      return VideoPage(items: const <VideoItem>[], page: page, hasMore: false);
    }
  }

  /// 智能解析相对时间/绝对日期格式，返回 DateTime 以便精确排序（新的在前）
  static DateTime parsePublishedDate(String? raw, {DateTime? reference}) {
    if (raw == null || raw.trim().isEmpty) {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
    final str = raw.trim();
    final now = reference ?? DateTime.now();

    if (str.contains('刚刚')) return now;

    // 秒前
    final secMatch = _secondsAgoRe.firstMatch(str);
    if (secMatch != null) {
      final s = int.tryParse(secMatch.group(1)!) ?? 0;
      return now.subtract(Duration(seconds: s));
    }

    // 分钟前
    final minMatch = _minutesAgoRe.firstMatch(str);
    if (minMatch != null) {
      final m = int.tryParse(minMatch.group(1)!) ?? 0;
      return now.subtract(Duration(minutes: m));
    }

    // 小时前
    final hrMatch = _hoursAgoRe.firstMatch(str);
    if (hrMatch != null) {
      final h = int.tryParse(hrMatch.group(1)!) ?? 0;
      return now.subtract(Duration(hours: h));
    }

    // 昨天 / 前天
    if (str.contains('昨天')) {
      return now.subtract(const Duration(days: 1));
    }
    if (str.contains('前天')) {
      return now.subtract(const Duration(days: 2));
    }

    // 天前
    final dayMatch = _daysAgoRe.firstMatch(str);
    if (dayMatch != null) {
      final d = int.tryParse(dayMatch.group(1)!) ?? 0;
      return now.subtract(Duration(days: d));
    }

    // 周前
    final wkMatch = _weeksAgoRe.firstMatch(str);
    if (wkMatch != null) {
      final w = int.tryParse(wkMatch.group(1)!) ?? 0;
      return now.subtract(Duration(days: w * 7));
    }

    // 月前
    final moMatch = _monthsAgoRe.firstMatch(str);
    if (moMatch != null) {
      final mo = int.tryParse(moMatch.group(1)!) ?? 0;
      return now.subtract(Duration(days: mo * 30));
    }

    // 年前
    final yrMatch = _yearsAgoRe.firstMatch(str);
    if (yrMatch != null) {
      final y = int.tryParse(yrMatch.group(1)!) ?? 0;
      return now.subtract(Duration(days: y * 365));
    }

    // 绝对日期：2026-03-14 或 2026/03/14 或 2026.03.14
    final cleanDate = str.replaceAll('/', '-').replaceAll('.', '-');
    final parsed = DateTime.tryParse(cleanDate);
    if (parsed != null) return parsed;

    final dateMatch = _absoluteDateRe.firstMatch(cleanDate);
    if (dateMatch != null) {
      final subParsed = DateTime.tryParse(dateMatch.group(1)!);
      if (subParsed != null) return subParsed;
    }

    return DateTime.fromMillisecondsSinceEpoch(0);
  }
}
