import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:meta/meta.dart';

import '../models/video_item.dart';
import '../../services/background_decode_transformer.dart';
import '../../services/disk_swr_cache.dart';
import 'taiav_pages_parser.dart';
import 'video_source.dart';

Future<TaiAvHomeData> _runParseTaiAvHomeData(String html, String baseUrl) =>
    Isolate.run(() => TaiAvPagesParser.parseHomeData(html, baseUrl: baseUrl));

Future<List<TaiAvHotItem>> _runParseTaiAvHotsGrouped(
  String html,
  String baseUrl,
) => Isolate.run(
  () => TaiAvPagesParser.parseHotsGrouped(html, baseUrl: baseUrl),
);

Future<List<TaiAvDiscoverGroup>> _runParseTaiAvDiscoverGroups(String html) =>
    Isolate.run(() => TaiAvPagesParser.parseDiscoverGroups(html));

Future<TaiAvDiscoverParseResult> _runParseTaiAvDiscoverHtml(String html) =>
    Isolate.run(() => TaiAvSource.parseDiscoverHtml(html));

Future<({TaiAvDetailParseResult detail, List<VideoItem> episodes})>
_runParseTaiAvDetailAndEpisodesHtml(
  String html,
  String videoId,
  String baseUrl,
) => Isolate.run(
  () => TaiAvSource.parseDetailAndEpisodesHtml(
    html,
    videoId: videoId,
    baseUrl: baseUrl,
  ),
);

Future<TaiAvPageParseResult> _runParseTaiAvCardsHtml(
  String html,
  String baseUrl,
) => Isolate.run(() => TaiAvSource.parseCardsHtml(html, baseUrl: baseUrl));

/// 列表页解析结果（供 Isolate 传输与单元测试使用）。
@immutable
class TaiAvPageParseResult {
  const TaiAvPageParseResult({
    required this.items,
    required this.maxPage,
  });

  final List<VideoItem> items;
  final int maxPage;
}

/// `/discover` 页面解析结果（分类 + 标签）。
@immutable
class TaiAvDiscoverParseResult {
  const TaiAvDiscoverParseResult({
    required this.categories,
    required this.tags,
  });

  final List<VideoCategory> categories;
  final List<String> tags;
}

/// 详情页 HTML 解析结果（JSON-LD 元数据 + 标签 + 相关推荐）。
@immutable
class TaiAvDetailParseResult {
  const TaiAvDetailParseResult({
    required this.video,
    required this.relatedVideos,
  });

  final VideoItem video;
  final List<VideoItem> relatedVideos;
}

@immutable
class _CachedDetailEntry {
  const _CachedDetailEntry({
    required this.detail,
    required this.cachedAt,
  });

  final VideoDetail detail;
  final DateTime cachedAt;
}

/// TaiAV (`https://m.taiav.com`) 内容源实现。
class TaiAvSource implements VideoSource {
  TaiAvSource({
    Dio? dio,
    String baseUrl = defaultBaseUrl,
  }) : _dio = dio ?? _createDefaultDio(baseUrl),
       _activeBaseUrl = baseUrl,
       _allowFailover = dio == null,
       baseUrl = baseUrl;

  static const String defaultBaseUrl = 'https://m.taiav.com';
  static const List<String> _mirrorDomains = <String>[
    'https://m.taiav.com',
    'https://taiav.com',
    'https://linlinverse.com',
    'https://storyofthepast.xyz',
    'https://louloufans.net',
  ];
  static const Duration _detailCacheTtl = Duration(minutes: 5);

  static const String _browserUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8 Pro) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  static const List<VideoCategory> _fallbackCategories = <VideoCategory>[
    VideoCategory(id: '国产AV', name: '国产AV', path: '/cn/category/国产AV'),
    VideoCategory(id: 'AI短剧', name: 'AI短剧', path: '/cn/category/AI短剧'),
    VideoCategory(id: '无码', name: '无码', path: '/cn/category/无码'),
    VideoCategory(id: '有码', name: '有码', path: '/cn/category/有码'),
    VideoCategory(id: '网红主播', name: '网红主播', path: '/cn/category/网红主播'),
  ];

  static const List<String> _fallbackTags = <String>[
    '黑絲',
    '絲襪',
    '過膝襪',
    '吊帶襪',
    '漁網',
    'Cosplay',
    '眼鏡娘',
    '迷你裙',
    '肉絲',
    '校服',
    '運動裝',
    '女僕',
    '旗袍',
    '兔女郎',
    '和服',
    '水着',
    '婚紗',
    '巨乳',
    '美腿',
    '苗條',
  ];

  final Dio _dio;
  final String baseUrl;
  String _activeBaseUrl;
  final bool _allowFailover;

  final Map<String, Future<dynamic>> _inFlightRequests =
      <String, Future<dynamic>>{};
  late final DiskHtmlCache _htmlCache = DiskHtmlCache(
    keyPrefix: 'taiav_html_cache_v1_',
    logTag: 'TaiAvSource',
    shouldPersistToDisk: _shouldPersistPath,
  );
  final Map<String, _CachedDetailEntry> _detailCache =
      <String, _CachedDetailEntry>{};
  final Map<String, Future<VideoDetail?>> _detailEnrichmentJobs =
      <String, Future<VideoDetail?>>{};
  final Map<String, List<VideoItem>> _episodesCache =
      <String, List<VideoItem>>{};

  /// 等待快速起播后的后台 HTML 详情解析完成（返回含相关推荐的完整详情）。
  Future<VideoDetail?> waitForDetailEnrichment(String videoIdOrUrl) async {
    final cleanId = _extractHexId(videoIdOrUrl);
    final job = _detailEnrichmentJobs[cleanId];
    if (job != null) return job;
    final cached = _detailCache[cleanId];
    if (cached != null && cached.detail.relatedVideos.isNotEmpty) {
      return cached.detail;
    }
    return null;
  }

  static bool _shouldPersistPath(String path) {
    if (path.contains('/random') ||
        path.contains('/search') ||
        path.contains('/play/') ||
        path.contains('/movie')) {
      return false;
    }
    return !path.contains('page=') || path.contains('page=1');
  }

  /// 获取已缓存的剧集选集列表（供详情页渲染第 1/2/3 集切换）。
  List<VideoItem> episodesFor(String videoId) {
    final cleanId = _extractHexId(videoId);
    return _episodesCache[cleanId] ?? const <VideoItem>[];
  }

  List<VideoCategory> _cachedCategories = _fallbackCategories;
  List<String> _cachedTags = _fallbackTags;
  bool _discoverLoaded = false;

  static Dio _createDefaultDio(String baseUrl) {
    final dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 15),
        sendTimeout: const Duration(seconds: 8),
        responseType: ResponseType.plain,
        followRedirects: true,
        maxRedirects: 5,
        validateStatus: (int? status) => status != null && status < 500,
        headers: <String, dynamic>{
          'User-Agent': _browserUserAgent,
          'Referer': '$baseUrl/',
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
        },
      ),
    );
    dio.transformer = BackgroundDecodeTransformer();
    return dio;
  }

  @override
  String get id => 'taiav';

  @override
  String get displayName => 'TaiAV';

  @override
  List<VideoCategory> categoriesForChannel(ChannelType channel) {
    switch (channel) {
      case ChannelType.home:
        return const <VideoCategory>[];
      case ChannelType.video:
      case ChannelType.kedou:
      case ChannelType.vod:
        return _cachedCategories;
    }
  }

  /// 抓取 `/discover` 提取全部分类（国产AV / AI短剧 / 无码 / 有码 / 网红主播等）与标签。
  Future<List<VideoCategory>> fetchCategories({
    bool forceRefresh = false,
  }) async {
    if (_discoverLoaded && !forceRefresh && _cachedCategories.isNotEmpty) {
      return _cachedCategories;
    }

    try {
      final html = await _getHtml('/discover');
      final parsed = await _runParseTaiAvDiscoverHtml(html);
      if (parsed.categories.isNotEmpty) {
        _cachedCategories = parsed.categories;
      }
      if (parsed.tags.isNotEmpty) {
        _cachedTags = parsed.tags;
      }
      _discoverLoaded = true;
    } catch (_) {
      if (_cachedCategories.isEmpty) {
        _cachedCategories = _fallbackCategories;
      }
      if (_cachedTags.isEmpty) {
        _cachedTags = _fallbackTags;
      }
    }
    return _cachedCategories;
  }

  @override
  Future<List<String>> fetchTags() async {
    if (!_discoverLoaded) {
      await fetchCategories();
    }
    return _cachedTags;
  }

  /// 拉取首页 (`/cn`) 结构化数据：轮播焦点 + 分区栏目。
  Future<TaiAvHomeData> fetchHomeData({
    bool forceRefresh = false,
    void Function(TaiAvHomeData fresh)? onRevalidated,
  }) async {
    final html = await _getHtml(
      '/cn',
      forceRefresh: forceRefresh,
      onRevalidated: onRevalidated == null
          ? null
          : (freshHtml) async {
              final fresh = await _runParseTaiAvHomeData(
                freshHtml,
                _activeBaseUrl,
              );
              onRevalidated(fresh);
            },
    );
    return _runParseTaiAvHomeData(html, _activeBaseUrl);
  }

  /// 拉取热门页 (`/hots`) 并按 `data-date` (`week`/`month`/`year`) 分组。
  Future<List<TaiAvHotItem>> fetchHotsGrouped({
    bool forceRefresh = false,
    void Function(List<TaiAvHotItem> fresh)? onRevalidated,
  }) async {
    final html = await _getHtml(
      '/hots',
      forceRefresh: forceRefresh,
      onRevalidated: onRevalidated == null
          ? null
          : (freshHtml) async {
              final fresh = await _runParseTaiAvHotsGrouped(
                freshHtml,
                _activeBaseUrl,
              );
              onRevalidated(fresh);
            },
    );
    return _runParseTaiAvHotsGrouped(html, _activeBaseUrl);
  }

  /// 拉取发现页 (`/discover`) 11 组分类与标签导航。
  Future<List<TaiAvDiscoverGroup>> fetchDiscoverGroups({
    bool forceRefresh = false,
    void Function(List<TaiAvDiscoverGroup> fresh)? onRevalidated,
  }) async {
    final html = await _getHtml(
      '/discover',
      forceRefresh: forceRefresh,
      onRevalidated: onRevalidated == null
          ? null
          : (freshHtml) async {
              final fresh = await _runParseTaiAvDiscoverGroups(freshHtml);
              onRevalidated(fresh);
            },
    );
    return _runParseTaiAvDiscoverGroups(html);
  }

  /// 拉取随机视频 (`/random`)，强制刷新不走缓存。
  Future<VideoPage> fetchRandom() =>
      _fetchListPage(path: '/random', page: 1, singlePage: true, forceRefresh: true);

  @override
  Future<List<String>> fetchHotKeywords() async {
    final tags = await fetchTags();
    return tags.take(12).toList(growable: false);
  }

  @override
  Future<VideoPage> fetchPage({required int page, int pageSize = 12}) {
    final safePage = page < 1 ? 1 : page;
    final path = safePage == 1 ? '/cn' : '/cn?page=$safePage';
    return _fetchListPage(path: path, page: safePage);
  }

  @override
  Future<VideoPage> fetchChannelPage({
    required ChannelType channel,
    String? categoryPath,
    required int page,
    int pageSize = 12,
  }) {
    final safePage = page < 1 ? 1 : page;
    final rawCat = (categoryPath ?? '').trim();
    if (rawCat.isEmpty) {
      return fetchPage(page: safePage, pageSize: pageSize);
    }
    final resolved = _buildCategoryOrTagPath(rawCat, safePage);
    return _fetchListPage(path: resolved, page: safePage);
  }

  @override
  Future<VideoPage> search({
    required SearchQuery query,
    required int page,
    int pageSize = 12,
  }) async {
    final safePage = page < 1 ? 1 : page;
    final kw = query.keyword.trim();

    // 纯标签筛选（无关键词）走 `/cn/tag/<tag>`
    if (kw.isEmpty && query.tags.isNotEmpty) {
      final tagPath = _buildCategoryOrTagPath(
        '/cn/tag/${query.tags.first.trim()}',
        safePage,
      );
      return _fetchListPage(
        path: tagPath,
        page: safePage,
        forceRefresh: true,
      );
    }

    if (kw.isEmpty) {
      return fetchPage(page: safePage, pageSize: pageSize);
    }

    final encodedKw = Uri.encodeComponent(kw);
    final path = '/cn/search?q=$encodedKw&page=$safePage';
    return _fetchListPage(
      path: path,
      page: safePage,
      forceRefresh: true,
    );
  }

  @override
  Future<VideoDetail?> fetchDetail(
    String videoId, {
    bool forceRefresh = false,
  }) async {
    final cleanId = _extractHexId(videoId);
    final now = DateTime.now();

    if (!forceRefresh) {
      final cached = _detailCache[cleanId];
      if (cached != null &&
          now.difference(cached.cachedAt) < _detailCacheTtl &&
          _isHlsUrlFresh(cached.detail.video.hlsUrl, now)) {
        return cached.detail;
      }
    }

    final detailPath = _resolveDetailPath(videoId, cleanId);
    final initialBase = _activeBaseUrl;
    final refererUrl = _resolveAbsoluteUrl(detailPath, initialBase);

    // 并发启动详情页 HTML 与轻接口拉流，但只等待轻接口 hlsUrl，拿到立刻起播
    final htmlFuture = _getHtml(detailPath, referer: '$initialBase/', forceRefresh: forceRefresh)
        .timeout(const Duration(seconds: 6), onTimeout: () => '');
    // The stream request can fail before the independently started page request.
    unawaited(htmlFuture.then<void>((_) {}, onError: (Object error, StackTrace stackTrace) {}));
    final hlsUrl = await _fetchMovieStream(
      cleanId: cleanId,
      referer: refererUrl,
      forceRefresh: forceRefresh,
    );

    if (hlsUrl.isNotEmpty) {
      final quickDetail = VideoDetail(
        video: VideoItem(
          id: cleanId,
          title: '',
          author: '',
          hlsUrl: hlsUrl,
          detailUrl: refererUrl,
        ),
        variants: <VideoVariant>[VideoVariant(label: '1280p', url: hlsUrl)],
      );
      final quickEntry = _CachedDetailEntry(detail: quickDetail, cachedAt: DateTime.now());
      _detailCache[cleanId] = quickEntry;
      late final Future<VideoDetail?> enrichmentJob;
      enrichmentJob = () async {
        try {
          final detailHtml = await htmlFuture;
          if (detailHtml.isEmpty) return null;
          final combined = await _runParseTaiAvDetailAndEpisodesHtml(detailHtml, cleanId, _activeBaseUrl);
          if (!identical(_detailCache[cleanId], quickEntry)) return null;
          if (combined.episodes.length > 1) {
            _episodesCache[cleanId] = combined.episodes;
          }
          final full = VideoDetail(
            video: combined.detail.video.copyWith(id: cleanId, hlsUrl: hlsUrl, detailUrl: refererUrl),
            variants: <VideoVariant>[VideoVariant(label: '1280p', url: hlsUrl)],
            relatedVideos: combined.detail.relatedVideos,
          );
          _detailCache[cleanId] = _CachedDetailEntry(detail: full, cachedAt: DateTime.now());
          return full;
        } catch (_) {
          return null;
        } finally {
          if (identical(_detailEnrichmentJobs[cleanId], enrichmentJob)) {
            _detailEnrichmentJobs.remove(cleanId);
          }
        }
      }();
      _detailEnrichmentJobs[cleanId] = enrichmentJob;
      unawaited(enrichmentJob);
      return quickDetail;
    }

    final detailHtml = await htmlFuture;
    final currentBase = _activeBaseUrl;
    final combined = await _runParseTaiAvDetailAndEpisodesHtml(detailHtml, cleanId, currentBase);
    final parsed = combined.detail;
    if (combined.episodes.length > 1) {
      _episodesCache[cleanId] = combined.episodes;
    }
    return VideoDetail(
      video: parsed.video.copyWith(id: cleanId, hlsUrl: hlsUrl, detailUrl: refererUrl),
      variants: const <VideoVariant>[],
      relatedVideos: parsed.relatedVideos,
    );
  }

  @override
  String? getCachedHlsUrl(String videoId) {
    final cleanId = _extractHexId(videoId);
    final cached = _detailCache[cleanId];
    if (cached == null) return null;

    final now = DateTime.now();
    if (now.difference(cached.cachedAt) >= _detailCacheTtl) {
      _detailCache.remove(cleanId);
      return null;
    }

    final url = cached.detail.video.hlsUrl;
    if (url.isEmpty || !_isHlsUrlFresh(url, now)) {
      _detailCache.remove(cleanId);
      return null;
    }

    return url;
  }

  // ---------------------------------------------------------------------------
  // Internal Network & Caching Helpers
  // ---------------------------------------------------------------------------

  Future<VideoPage> _fetchListPage({
    required String path,
    required int page,
    bool singlePage = false,
    bool forceRefresh = false,
  }) async {
    final html = await _getHtml(path, forceRefresh: forceRefresh);
    final currentBase = _activeBaseUrl;
    final parsed = await _runParseTaiAvCardsHtml(html, currentBase);

    final totalPages = singlePage ? 1 : (parsed.maxPage < 1 ? 1 : parsed.maxPage);
    final hasMore =
        !singlePage && parsed.items.isNotEmpty && page < totalPages;

    return VideoPage(
      items: parsed.items,
      page: page,
      hasMore: hasMore,
      totalPages: totalPages,
    );
  }

  Future<Response<String>> _getWithFailover(
    String path, {
    String? referer,
    Map<String, dynamic>? extraHeaders,
  }) async {
    final candidates = <String>[
      _activeBaseUrl,
      if (_allowFailover)
        ..._mirrorDomains.where((d) => d != _activeBaseUrl),
    ];

    Object? lastError;
    for (var i = 0; i < candidates.length; i++) {
      final candidate = candidates[i];
      final requestUrl =
          path.startsWith('http://') || path.startsWith('https://')
          ? path
          : '$candidate${path.startsWith('/') ? path : '/$path'}';
      String effectiveReferer = '$candidate/';
      if (referer != null && referer.isNotEmpty) {
        final refUri = Uri.tryParse(referer);
        if (refUri != null && refUri.hasAuthority) {
          effectiveReferer = referer.replaceFirst(refUri.origin, candidate);
        } else {
          effectiveReferer = referer;
        }
      }
      try {
        final response = await _dio.get<String>(
          requestUrl,
          options: Options(
            responseType: ResponseType.plain,
            headers: <String, dynamic>{
              'Referer': effectiveReferer,
              ...?extraHeaders,
            },
          ),
        );
        final status = response.statusCode ?? 0;
        final body = response.data ?? '';
        _throwIfBlockedOrError(status: status, body: body, url: path);
        if (candidate != _activeBaseUrl) {
          _activeBaseUrl = candidate;
          _htmlCache.evictExcept(path);
        }
        return response;
      } catch (e) {
        lastError = e;
        if (!_allowFailover || i == candidates.length - 1) rethrow;
      }
    }
    throw lastError!;
  }

  Future<String> _getHtml(
    String path, {
    String? referer,
    bool forceRefresh = false,
    void Function(String freshHtml)? onRevalidated,
  }) {
    return _htmlCache.swrGet(
      path,
      () async {
        final response = await _getWithFailover(path, referer: referer);
        return response.data ?? '';
      },
      forceRefresh: forceRefresh,
      persistToDisk: _shouldPersistPath(path),
      onRevalidated: onRevalidated,
    );
  }

  Future<String> _fetchMovieStream({
    required String cleanId,
    required String referer,
    bool forceRefresh = false,
  }) {
    final apiPath = '/api/getmovie?type=1280&id=$cleanId';
    final dedupKey = 'API:$apiPath';

    if (!forceRefresh && _inFlightRequests.containsKey(dedupKey)) {
      return _inFlightRequests[dedupKey]! as Future<String>;
    }

    final future = () async {
      final response = await _getWithFailover(
        apiPath,
        referer: referer,
        extraHeaders: const <String, dynamic>{
          'X-Requested-With': 'XMLHttpRequest',
          'Accept': 'application/json, text/javascript, */*; q=0.01',
        },
      );
      final body = response.data ?? '';

      final dynamic decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('TaiAV /api/getmovie returned non-JSON map');
      }

      final rawM3u8 = (decoded['m3u8'] ?? '').toString().trim();
      if (rawM3u8.isEmpty) {
        final msg = (decoded['message'] ?? '').toString().trim();
        throw StateError(
          msg.isNotEmpty ? msg : 'TaiAV /api/getmovie returned empty m3u8',
        );
      }

      return _resolveAbsoluteUrl(rawM3u8, _activeBaseUrl);
    }();

    late final Future<String> trackedFuture;
    trackedFuture = future.whenComplete(() {
      if (identical(_inFlightRequests[dedupKey], trackedFuture)) {
        _inFlightRequests.remove(dedupKey);
      }
    });
    _inFlightRequests[dedupKey] = trackedFuture;
    return trackedFuture;
  }

  void _throwIfBlockedOrError({
    required int status,
    required String body,
    required String url,
  }) {
    if (status >= 500) {
      throw StateError('TaiAV server error HTTP $status for $url');
    }
    if (status == 403 || status == 429) {
      throw StateError('TaiAV blocked request (HTTP $status) for $url');
    }
    if (_looksLikeCloudflareChallenge(body)) {
      throw StateError('TaiAV Cloudflare challenge triggered for $url');
    }
    if (status >= 400 || status == 0) {
      throw StateError('TaiAV HTTP $status for $url');
    }
  }

  static bool _looksLikeCloudflareChallenge(String body) {
    if (body.isEmpty) return false;
    // 正常页面嵌入的被动 cf-beacon/jsd 不会阻断内容；仅当整页是拦截挑战页时报错
    final isShortChallenge = body.length < 16384 &&
        (body.contains('cf-browser-verification') ||
            body.contains('Just a moment...') ||
            body.contains('_cf_chl_opt') ||
            body.contains('Enable JavaScript and cookies to continue'));
    return isShortChallenge;
  }

  static bool _isHlsUrlFresh(String url, DateTime now) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;

    final params = uri.queryParameters;
    // 检查常见签名/过期时间戳参数（timestamp / t / exp / expires / validtime）
    for (final key in const <String>[
      'timestamp',
      'exp',
      'expires',
      'validtime',
      't',
    ]) {
      final raw = params[key];
      if (raw == null || raw.isEmpty) continue;
      final numeric = int.tryParse(raw);
      if (numeric == null || numeric <= 0) continue;

      final epochMs = numeric < 100000000000 ? numeric * 1000 : numeric;
      final tsTime = DateTime.fromMillisecondsSinceEpoch(epochMs);

      if (key == 'exp' || key == 'expires' || key == 'validtime') {
        return now.isBefore(tsTime.subtract(const Duration(seconds: 30)));
      }

      // `timestamp` / `t` 既可能是签发时间也可能是过期时间：
      // 若在未来，按过期时间判定；若在过去，按签发后 5 分钟有效窗口判定。
      if (tsTime.isAfter(now)) {
        return now.isBefore(tsTime.subtract(const Duration(seconds: 30)));
      }
      return now.difference(tsTime) < _detailCacheTtl;
    }

    return true;
  }

  String _buildCategoryOrTagPath(String raw, int page) {
    String basePath;
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      final uri = Uri.parse(raw);
      basePath = uri.path;
    } else if (raw.startsWith('/cn/category/') || raw.startsWith('/cn/tag/')) {
      basePath = raw.split('?').first;
    } else if (raw.startsWith('/')) {
      basePath = raw.split('?').first;
    } else {
      basePath = '/cn/category/${Uri.encodeComponent(raw)}';
    }

    if (page <= 1) return basePath;
    return '$basePath?page=$page';
  }

  static String _extractHexId(String videoIdOrUrl) {
    final trimmed = videoIdOrUrl.replaceAll('"', '').trim();
    final match =
        RegExp(r'/(?:movie|play)/([a-fA-F0-9]{24})').firstMatch(trimmed);
    if (match != null) {
      return match.group(1)!;
    }
    final plainHex = RegExp(r'^([a-fA-F0-9]{24})$').firstMatch(trimmed);
    if (plainHex != null) {
      return plainHex.group(1)!;
    }
    return trimmed;
  }

  static String _resolveDetailPath(String rawVideoId, String cleanId) {
    final trimmed = rawVideoId.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri != null && uri.path.isNotEmpty) {
        return uri.path;
      }
    }
    if (trimmed.startsWith('/cn/movie/') || trimmed.startsWith('/cn/play/')) {
      return trimmed.split('?').first;
    }
    return '/cn/movie/$cleanId';
  }

  @visibleForTesting
  static String resolveM3u8Url(
    String rawUrl, {
    String baseUrl = defaultBaseUrl,
  }) =>
      _resolveAbsoluteUrl(rawUrl.replaceAll('&amp;', '&'), baseUrl);

  static String _resolveAbsoluteUrl(String rawUrl, String baseUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('//')) {
      return 'https:$trimmed';
    }
    final normalizedBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    if (trimmed.startsWith('/')) {
      return '$normalizedBase$trimmed';
    }
    return '$normalizedBase/$trimmed';
  }

  // ---------------------------------------------------------------------------
  // Pure Static Isolate Parsers (@visibleForTesting)
  // ---------------------------------------------------------------------------

  /// 解析列表页 HTML（支持 `.movie-card` 网格卡片与 `ul.uk-pagination` 分页器）。
  @visibleForTesting
  static TaiAvPageParseResult parseCardsHtml(
    String html, {
    String baseUrl = defaultBaseUrl,
  }) {
    final document = html_parser.parse(html);
    final items = <VideoItem>[];
    final seenIds = <String>{};

    final cards = document.querySelectorAll('div.movie-card');
    for (final card in cards) {
      final item = _parseMovieCardElement(card, baseUrl: baseUrl);
      if (item != null && seenIds.add(item.id)) {
        items.add(item);
      }
    }

    // 兜底：若页面仅含首页轮播 `li.hots-card` 而无 `.movie-card`
    if (items.isEmpty) {
      final heroCards = document.querySelectorAll('li.hots-card');
      for (final card in heroCards) {
        final item = _parseHeroCardElement(card, baseUrl: baseUrl);
        if (item != null && seenIds.add(item.id)) {
          items.add(item);
        }
      }
    }

    final maxPage = _parseMaxPage(document);
    return TaiAvPageParseResult(items: items, maxPage: maxPage);
  }

  /// 解析 `/discover` 页面中的分类 (`/cn/category/*`) 与标签 (`/cn/tag/*`)。
  @visibleForTesting
  static TaiAvDiscoverParseResult parseDiscoverHtml(String html) {
    final document = html_parser.parse(html);
    final categories = <VideoCategory>[];
    final tags = <String>[];
    final seenCategoryPaths = <String>{};
    final seenTags = <String>{};

    for (final anchor in document.querySelectorAll('a[href]')) {
      final href = (anchor.attributes['href'] ?? '').trim();
      if (href.isEmpty) continue;

      final uri = Uri.tryParse(href);
      final path = uri?.path ?? href.split('?').first;

      if (path.startsWith('/cn/category/')) {
        final rawSlug = path.substring('/cn/category/'.length);
        final decodedSlug = Uri.decodeComponent(rawSlug).trim();
        final textLabel = _cleanTitleText(anchor.text);
        final label = textLabel.isNotEmpty ? textLabel : decodedSlug;
        final normalizedPath = '/cn/category/$decodedSlug';

        if (label.isNotEmpty && seenCategoryPaths.add(normalizedPath)) {
          categories.add(
            VideoCategory(
              id: decodedSlug.isNotEmpty ? decodedSlug : label,
              name: label,
              path: normalizedPath,
            ),
          );
        }
      } else if (path.startsWith('/cn/tag/')) {
        final rawSlug = path.substring('/cn/tag/'.length);
        final decodedSlug = Uri.decodeComponent(rawSlug).trim();
        final textLabel = _cleanTitleText(anchor.text);
        final tag = textLabel.isNotEmpty ? textLabel : decodedSlug;

        if (tag.isNotEmpty && seenTags.add(tag)) {
          tags.add(tag);
        }
      }
    }

    return TaiAvDiscoverParseResult(
      categories: categories.isNotEmpty ? categories : _fallbackCategories,
      tags: tags.isNotEmpty ? tags : _fallbackTags,
    );
  }

  /// 在单次 DOM 解析中同时提取详情元数据与剧集列表（供 `fetchDetail` 后台 Isolate 使用）。
  @visibleForTesting
  static ({TaiAvDetailParseResult detail, List<VideoItem> episodes})
  parseDetailAndEpisodesHtml(
    String html, {
    required String videoId,
    String baseUrl = defaultBaseUrl,
  }) {
    final document = html_parser.parse(html);
    final detail = _parseDetailDocument(
      document,
      videoId: videoId,
      baseUrl: baseUrl,
    );
    final episodes = _parseEpisodesDocument(
      document,
      baseUrl: baseUrl,
      fallbackTitle: detail.video.title,
      fallbackThumb: detail.video.thumbnailUrl,
    );
    return (detail: detail, episodes: episodes);
  }

  /// 解析视频详情页 HTML（JSON-LD `VideoObject`、标签与相关 `.movie-card`）。
  @visibleForTesting
  static TaiAvDetailParseResult parseDetailHtml(
    String html, {
    required String videoId,
    String baseUrl = defaultBaseUrl,
  }) => _parseDetailDocument(
    html_parser.parse(html),
    videoId: videoId,
    baseUrl: baseUrl,
  );

  static TaiAvDetailParseResult _parseDetailDocument(
    dom.Document document, {
    required String videoId,
    String baseUrl = defaultBaseUrl,
  }) {
    final cleanId = _extractHexId(videoId);

    String title = '';
    String? description;
    String? thumbnailUrl;
    String? publishedAt;
    Duration? duration;
    String? durationStr;

    // 1. 解析 JSON-LD `VideoObject`
    for (final script in document.querySelectorAll(
      'script[type="application/ld+json"]',
    )) {
      final rawJson = script.text.trim();
      if (rawJson.isEmpty) continue;
      try {
        final dynamic decoded = jsonDecode(rawJson);
        final map = _findVideoObjectMap(decoded);
        if (map != null) {
          title = _cleanTitleText((map['name'] ?? '').toString());
          final rawDesc = _cleanTitleText((map['description'] ?? '').toString());
          if (rawDesc.isNotEmpty) {
            description = rawDesc;
          }
          final rawThumb = (map['thumbnailUrl'] ?? '').toString().trim();
          if (rawThumb.isNotEmpty) {
            thumbnailUrl = _resolveAbsoluteUrl(rawThumb, baseUrl);
          }
          final rawUploadDate = (map['uploadDate'] ?? '').toString().trim();
          if (rawUploadDate.isNotEmpty) {
            publishedAt = rawUploadDate.length >= 10
                ? rawUploadDate.substring(0, 10)
                : rawUploadDate;
          }
          final rawDuration = (map['duration'] ?? '').toString().trim();
          if (rawDuration.isNotEmpty) {
            duration = _parseIso8601Duration(rawDuration);
            if (duration != null) {
              durationStr = _formatDuration(duration);
            }
          }
          break;
        }
      } catch (_) {
        // 忽略非 VideoObject 或畸形 JSON-LD 脚本块
      }
    }

    // 标题兜底：<h1> 或 <title>
    if (title.isEmpty) {
      final h1 = document.querySelector('h1');
      if (h1 != null) {
        title = _cleanTitleText(h1.text);
      }
    }
    if (title.isEmpty) {
      final docTitle = document.querySelector('title')?.text ?? '';
      title = _cleanTitleText(docTitle.split('-').first);
    }

    // 2. 提取详情页标签 (`a[href^="/cn/tag/"], a[href^="/tag/"]`)
    final tags = <String>[];
    final seenTags = <String>{};
    for (final anchor in document.querySelectorAll(
      'a[href^="/cn/tag/"], a[href^="/tag/"]',
    )) {
      final tagText = _cleanTitleText(anchor.text);
      if (tagText.isNotEmpty && seenTags.add(tagText)) {
        tags.add(tagText);
      }
    }

    // 2.5 简介兜底：`.primary-background p`
    if (description == null || description.isEmpty) {
      for (final p in document.querySelectorAll('.primary-background p')) {
        final text = _cleanTitleText(p.text);
        if (text.isNotEmpty && text.length > 4) {
          description = text;
          break;
        }
      }
    }

    // 3. 提取相关推荐 (`div.movie-card`)
    final relatedVideos = <VideoItem>[];
    final seenRelatedIds = <String>{cleanId};
    for (final card in document.querySelectorAll('div.movie-card')) {
      final item = _parseMovieCardElement(card, baseUrl: baseUrl);
      if (item != null && seenRelatedIds.add(item.id)) {
        relatedVideos.add(item);
      }
    }

    final author = _extractAuthorFromTitle(title);
    final video = VideoItem(
      id: cleanId,
      title: title.isNotEmpty ? title : cleanId,
      author: author,
      hlsUrl: '',
      detailUrl: _resolveAbsoluteUrl('/cn/movie/$cleanId', baseUrl),
      thumbnailUrl: thumbnailUrl,
      duration: duration,
      durationStr: durationStr,
      publishedAt: publishedAt,
      tags: tags,
      description: description,
    );

    return TaiAvDetailParseResult(
      video: video,
      relatedVideos: relatedVideos,
    );
  }

  /// 解析 `/cn/play/<id>` 剧集选集列表（如 `1`、`2`、`3`）。
  @visibleForTesting
  static List<VideoItem> parseEpisodesHtml(
    String html, {
    String baseUrl = defaultBaseUrl,
    String fallbackTitle = '剧集',
    String? fallbackThumb,
  }) => _parseEpisodesDocument(
    html_parser.parse(html),
    baseUrl: baseUrl,
    fallbackTitle: fallbackTitle,
    fallbackThumb: fallbackThumb,
  );

  static List<VideoItem> _parseEpisodesDocument(
    dom.Document document, {
    String baseUrl = defaultBaseUrl,
    String fallbackTitle = '剧集',
    String? fallbackThumb,
  }) {
    final episodes = <VideoItem>[];
    final seenIds = <String>{};
    final epRegex = RegExp(r'^/(?:cn/)?play/([a-fA-F0-9]{24})$');

    for (final anchor in document.querySelectorAll('a[href*="/play/"]')) {
      final href = (anchor.attributes['href'] ?? '').trim();
      final uri = Uri.tryParse(href);
      final path = uri?.path ?? href.split('?').first;
      final match = epRegex.firstMatch(path);
      if (match == null) continue;

      final label = _cleanTitleText(anchor.text);
      if (label.isEmpty ||
          !RegExp(r'^(?:第?\s*\d+\s*集?|\d+)$').hasMatch(label)) {
        continue;
      }

      final epId = match.group(1)!;
      if (!seenIds.add(epId)) continue;

      final epNum = label.replaceAll(RegExp(r'[^\d]'), '');
      final epTitle = epNum.isNotEmpty
          ? '$fallbackTitle 第$epNum集'
          : '$fallbackTitle $label';

      episodes.add(
        VideoItem(
          id: epId,
          title: epTitle,
          author: 'TaiAV',
          hlsUrl: '',
          detailUrl: _resolveAbsoluteUrl('/cn/play/$epId', baseUrl),
          thumbnailUrl: fallbackThumb,
        ),
      );
    }
    return episodes;
  }

  static VideoItem? _parseMovieCardElement(
    dom.Element card, {
    required String baseUrl,
  }) {
    final link = card.querySelector('.uk-card-media-top > a[href]') ??
        card.querySelector('a[href*="/movie/"], a[href*="/play/"]');
    final href = (link?.attributes['href'] ?? '').trim();

    final rawDataId = (card.attributes['data-id'] ?? '').trim();
    String id = rawDataId.replaceAll('"', '').trim();
    if (id.isEmpty && href.isNotEmpty) {
      id = _extractHexId(href);
    }
    if (id.isEmpty) return null;

    final img = card.querySelector('.movie-poster > img') ??
        card.querySelector('img');
    final rawAlt = img?.attributes['alt'] ?? '';
    String title = _cleanTitleText(rawAlt);
    if (title.isEmpty) {
      final fallbackTitleEl = card.querySelector(
        '.uk-card-body a, .uk-card-title, h3, h5',
      );
      title = _cleanTitleText(fallbackTitleEl?.text ?? '');
    }
    if (title.isEmpty) return null;

    final rawThumb = (img?.attributes['src'] ??
            img?.attributes['data-src'] ??
            img?.attributes['data-original'] ??
            '')
        .trim();
    final thumbnailUrl =
        rawThumb.isNotEmpty ? _resolveAbsoluteUrl(rawThumb, baseUrl) : null;

    final detailPath = href.isNotEmpty ? href : '/cn/movie/$id';
    final detailUrl = _resolveAbsoluteUrl(detailPath, baseUrl);
    final author = _extractAuthorFromTitle(title);

    return VideoItem(
      id: id,
      title: title,
      author: author,
      hlsUrl: '',
      detailUrl: detailUrl,
      thumbnailUrl: thumbnailUrl,
    );
  }

  static VideoItem? _parseHeroCardElement(
    dom.Element card, {
    required String baseUrl,
  }) {
    final link = card.querySelector('a[href]');
    final href = (link?.attributes['href'] ?? '').trim();
    if (href.isEmpty) return null;

    final id = _extractHexId(href);
    if (id.isEmpty) return null;

    final img = card.querySelector('img');
    final title = _cleanTitleText(
      img?.attributes['alt'] ?? card.querySelector('h3')?.text ?? '',
    );
    if (title.isEmpty) return null;

    final rawThumb = (img?.attributes['src'] ?? '').trim();
    final thumbnailUrl =
        rawThumb.isNotEmpty ? _resolveAbsoluteUrl(rawThumb, baseUrl) : null;

    return VideoItem(
      id: id,
      title: title,
      author: _extractAuthorFromTitle(title),
      hlsUrl: '',
      detailUrl: _resolveAbsoluteUrl(href, baseUrl),
      thumbnailUrl: thumbnailUrl,
    );
  }

  static int _parseMaxPage(dom.Document document) {
    final pagination = document.querySelector('ul.uk-pagination');
    if (pagination == null) return 1;

    int maxPage = 1;
    final pageRegex = RegExp(r'[?&]page=(\d+)');

    for (final link in pagination.querySelectorAll('li a[href]')) {
      final href = (link.attributes['href'] ?? '').trim();
      final match = pageRegex.firstMatch(href);
      if (match != null) {
        final parsed = int.tryParse(match.group(1)!);
        if (parsed != null && parsed > maxPage) {
          maxPage = parsed;
        }
      }
      final labelNum = int.tryParse(link.text.trim());
      if (labelNum != null && labelNum > maxPage) {
        maxPage = labelNum;
      }
    }

    return maxPage;
  }

  static Map<String, dynamic>? _findVideoObjectMap(dynamic node) {
    if (node is Map<String, dynamic>) {
      if (node['@type'] == 'VideoObject') {
        return node;
      }
      final graph = node['@graph'];
      if (graph is List) {
        for (final item in graph) {
          final found = _findVideoObjectMap(item);
          if (found != null) return found;
        }
      }
    } else if (node is List) {
      for (final item in node) {
        final found = _findVideoObjectMap(item);
        if (found != null) return found;
      }
    }
    return null;
  }

  static Duration? _parseIso8601Duration(String iso) {
    final match = RegExp(
      r'^P(?:(\d+)D)?T?(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?$',
      caseSensitive: false,
    ).firstMatch(iso.trim());
    if (match == null) return null;

    final days = int.tryParse(match.group(1) ?? '0') ?? 0;
    final hours = int.tryParse(match.group(2) ?? '0') ?? 0;
    final minutes = int.tryParse(match.group(3) ?? '0') ?? 0;
    final seconds = int.tryParse(match.group(4) ?? '0') ?? 0;

    final totalSeconds = days * 86400 + hours * 3600 + minutes * 60 + seconds;
    if (totalSeconds <= 0) return null;
    return Duration(seconds: totalSeconds);
  }

  static String _formatDuration(Duration duration) {
    final totalSeconds = duration.inSeconds;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;

    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$mm:$ss';
    }
    return '$mm:$ss';
  }

  static String _cleanTitleText(String raw) {
    return raw
        .replaceAll('\u00a0', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _extractAuthorFromTitle(String title) {
    final idx = title.lastIndexOf(' - ');
    if (idx > 0 && idx + 3 < title.length) {
      final candidate = title.substring(idx + 3).trim();
      if (candidate.isNotEmpty && candidate.length <= 24) {
        return candidate;
      }
    }
    return 'TaiAV';
  }
}