// ignore_for_file: avoid_relative_lib_imports

import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/app/data/models/video_item.dart';
import '../lib/app/data/sources/taiav_source.dart';
import '../lib/app/data/sources/video_source.dart';

const String _kBaseUrl = 'https://m.taiav.com';

const String _kMultiPageCardsHtml = '''
<!DOCTYPE html>
<html lang="zh-CN">
<body>
  <div class="uk-grid movie-list">
    <div class="movie-card" data-id='"6af40a8b8fd1718c00281347"'>
      <a href="/cn/movie/6af40a8b8fd1718c00281347">
        <img src="/uploads/thumbs/6af40a8b.jpg" alt="台北\u00A0夜景\u00A0精选" />
      </a>
      <span class="duration">06:00</span>
    </div>
    <div class="movie-card" data-id='"6af40a8b8fd1718c00281347"'>
      <a href="/cn/movie/6af40a8b8fd1718c00281347">
        <img src="/uploads/thumbs/6af40a8b.jpg" alt="重复条目应去重" />
      </a>
    </div>
    <div class="movie-card" data-id='"7bc51b9c9fe2829d11392458"'>
      <a href="/cn/play/7bc51b9c9fe2829d11392458">
        <img src="https://cdn.taiav.com/img/7bc51b9c.webp" alt="  海边\u00A0短片  " />
      </a>
      <span class="duration">12:34</span>
    </div>
  </div>
  <ul class="uk-pagination uk-flex-center">
    <li class="uk-active"><span>1</span></li>
    <li><a href="/cn/movies?page=2">2</a></li>
    <li><a href="/cn/movies?page=3">3</a></li>
    <li class="uk-disabled"><span>...</span></li>
    <li><a href="/cn/movies?page=18">18</a></li>
    <li><a href="/cn/movies?page=2"><span uk-pagination-next></span></a></li>
  </ul>
</body>
</html>
''';

const String _kHotsNoPaginationHtml = '''
<!DOCTYPE html>
<html lang="zh-CN">
<body>
  <section class="hots-list">
    <div class="movie-card" data-id='"aa11bb22cc33dd44ee55ff66"'>
      <a href="/cn/movie/aa11bb22cc33dd44ee55ff66">
        <img src="//img.taiav.com/hot/1.jpg" alt="热门榜\u00A0第一名" />
      </a>
    </div>
  </section>
</body>
</html>
''';

const String _kDiscoverHtml = '''
<!DOCTYPE html>
<html lang="zh-CN">
<body>
  <section class="discover-categories">
    <a href="/cn/category/domestic">国产精选</a>
    <a href="/cn/category/taiwan">台湾原创</a>
    <a href="/cn/category/domestic">国产精选</a>
    <a href="/cn/hots">热门排行</a>
  </section>
  <section class="discover-tags">
    <a href="/cn/tag/%E9%AB%98%E6%B8%85">高清</a>
    <a href="/cn/tag/%E5%89%A7%E6%83%85">剧情</a>
    <a href="/cn/tag/%E4%B8%AD%E6%96%87">中文</a>
    <a href="/cn/tag/%E9%AB%98%E6%B8%85">高清</a>
  </section>
</body>
</html>
''';

const String _kDetailHtml = '''
<!DOCTYPE html>
<html lang="zh-CN">
<head>
  <script type="application/ld+json">
  {
    "@context": "https://schema.org",
    "@type": "VideoObject",
    "name": "测试\u00A0详情标题",
    "description": "详情页简介内容",
    "thumbnailUrl": "https://cdn.taiav.com/posters/6af40a8b.jpg",
    "uploadDate": "2026-11-28T08:30:00+08:00",
    "duration": "PT6M"
  }
  </script>
</head>
<body>
  <h1>测试 详情标题</h1>
  <div class="video-tags">
    <a href="/cn/tag/%E5%8E%9F%E5%88%9B">原创</a>
    <a href="/cn/tag/4K">4K</a>
    <a href="/cn/tag/%E5%8E%9F%E5%88%9B">原创</a>
  </div>
  <section class="related-movies">
    <div class="movie-card" data-id='"11223344556677889900aabb"'>
      <a href="/cn/movie/11223344556677889900aabb">
        <img src="/uploads/thumbs/rel1.jpg" alt="相关推荐\u00A0一" />
      </a>
    </div>
    <div class="movie-card" data-id='"223344556677889900aabbcc"'>
      <a href="/cn/play/223344556677889900aabbcc">
        <img src="https://cdn.taiav.com/thumbs/rel2.jpg" alt="相关推荐二" />
      </a>
    </div>
  </section>
</body>
</html>
''';

const String _kDetailLongDurationHtml = '''
<!DOCTYPE html>
<html>
<head>
  <script type="application/ld+json">
  {
    "@context": "https://schema.org",
    "@type": "VideoObject",
    "name": "长视频",
    "uploadDate": "2026-12-01",
    "duration": "PT1H2M5S"
  }
  </script>
</head>
<body></body>
</html>
''';

typedef _StubReply = ({
  int statusCode,
  String body,
  Map<String, List<String>>? headers,
});

class _StubHttpAdapter implements HttpClientAdapter {
  _StubHttpAdapter(this._handler);

  final _StubReply Function(RequestOptions options) _handler;
  final List<Uri> requestedUris = <Uri>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestedUris.add(options.uri);
    final reply = _handler(options);
    return ResponseBody.fromString(
      reply.body,
      reply.statusCode,
      headers: reply.headers ??
          <String, List<String>>{
            Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
          },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('TaiAvSource.parseCardsHtml', () {
    test('parses quoted data-id, normalizes NBSP alt, resolves hrefs & thumbs, deduplicates, and extracts maxPage', () {
      final parsed = TaiAvSource.parseCardsHtml(
        _kMultiPageCardsHtml,
        baseUrl: _kBaseUrl,
      );

      expect(parsed.items, hasLength(2));
      expect(parsed.maxPage, 18);

      final first = parsed.items[0];
      expect(first.id, contains('6af40a8b8fd1718c00281347'));
      expect(first.id.contains('"'), isFalse);
      expect(first.title, '台北 夜景 精选');
      expect(first.title.contains('\u00A0'), isFalse);
      expect(first.detailUrl, '$_kBaseUrl/cn/movie/6af40a8b8fd1718c00281347');
      expect(first.thumbnailUrl, '$_kBaseUrl/uploads/thumbs/6af40a8b.jpg');
      expect(first.hlsUrl, isEmpty);

      final second = parsed.items[1];
      expect(second.id, contains('7bc51b9c9fe2829d11392458'));
      expect(second.title, '海边 短片');
      expect(second.detailUrl, '$_kBaseUrl/cn/play/7bc51b9c9fe2829d11392458');
      expect(second.thumbnailUrl, 'https://cdn.taiav.com/img/7bc51b9c.webp');
    });

    test('handles /hots fixture with no ul.uk-pagination and protocol-relative thumbnail', () {
      final parsed = TaiAvSource.parseCardsHtml(
        _kHotsNoPaginationHtml,
        baseUrl: _kBaseUrl,
      );

      expect(parsed.items, hasLength(1));
      expect(parsed.maxPage, 1);
      expect(parsed.items.single.title, '热门榜 第一名');
      expect(parsed.items.single.thumbnailUrl, 'https://img.taiav.com/hot/1.jpg');
      expect(
        parsed.items.single.detailUrl,
        '$_kBaseUrl/cn/movie/aa11bb22cc33dd44ee55ff66',
      );
    });
  });

  group('TaiAvSource.parseDiscoverHtml', () {
    test('extracts deduplicated categories and tags from /discover fixture', () {
      final parsed = TaiAvSource.parseDiscoverHtml(_kDiscoverHtml);

      expect(parsed.categories.map((VideoCategory c) => c.name), containsAllInOrder(<String>[
        '国产精选',
        '台湾原创',
      ]));
      expect(
        parsed.categories.where((VideoCategory c) => c.path == '/cn/category/domestic'),
        hasLength(1),
      );
      expect(
        parsed.categories.every((VideoCategory c) => c.channel == ChannelType.video),
        isTrue,
      );
      expect(parsed.tags, orderedEquals(<String>['高清', '剧情', '中文']));
    });
  });

  group('TaiAvSource.parseDetailHtml', () {
    test('extracts JSON-LD VideoObject (PT6M -> 06:00, uploadDate), tags, and related videos', () {
      final parsed = TaiAvSource.parseDetailHtml(
        _kDetailHtml,
        videoId: '6af40a8b8fd1718c00281347',
        baseUrl: _kBaseUrl,
      );

      expect(parsed.video.title, '测试 详情标题');
      expect(parsed.video.duration, const Duration(minutes: 6));
      expect(parsed.video.durationStr, '06:00');
      expect(parsed.video.publishedAt, startsWith('2026-11-28'));
      expect(parsed.video.thumbnailUrl, 'https://cdn.taiav.com/posters/6af40a8b.jpg');
      expect(parsed.video.tags, orderedEquals(<String>['原创', '4K']));

      expect(parsed.relatedVideos, hasLength(2));
      expect(parsed.relatedVideos[0].title, '相关推荐 一');
      expect(
        parsed.relatedVideos[0].detailUrl,
        '$_kBaseUrl/cn/movie/11223344556677889900aabb',
      );
      expect(
        parsed.relatedVideos[1].detailUrl,
        '$_kBaseUrl/cn/play/223344556677889900aabbcc',
      );
    });

    test('formats hour-level ISO-8601 duration PT1H2M5S -> 01:02:05', () {
      final parsed = TaiAvSource.parseDetailHtml(
        _kDetailLongDurationHtml,
        videoId: '6af40a8b8fd1718c00281347',
        baseUrl: _kBaseUrl,
      );

      expect(parsed.video.duration, const Duration(hours: 1, minutes: 2, seconds: 5));
      expect(parsed.video.durationStr, '1:02:05');
      expect(parsed.video.publishedAt, '2026-12-01');
    });
  });

  group('TaiAvSource.resolveM3u8Url', () {
    test('resolves relative /videos/.../index.m3u8 against https://m.taiav.com', () {
      const relative =
          '/videos/6af40a8b8fd1718c00281347/index.m3u8?timestamp=1764660000&amp;sign=xyz';
      final resolved = TaiAvSource.resolveM3u8Url(relative, baseUrl: _kBaseUrl);

      expect(
        resolved,
        'https://m.taiav.com/videos/6af40a8b8fd1718c00281347/index.m3u8?timestamp=1764660000&sign=xyz',
      );
    });

    test('preserves absolute https/http URLs and upgrades protocol-relative URLs', () {
      const absHttps =
          'https://cdn.taiav.com/videos/abc/index.m3u8?timestamp=1764660000';
      const absHttp = 'http://edge.taiav.com/live/index.m3u8';
      const protoRelative = '//cdn2.taiav.com/videos/abc/index.m3u8';

      expect(TaiAvSource.resolveM3u8Url(absHttps, baseUrl: _kBaseUrl), absHttps);
      expect(TaiAvSource.resolveM3u8Url(absHttp, baseUrl: _kBaseUrl), absHttp);
      expect(
        TaiAvSource.resolveM3u8Url(protoRelative, baseUrl: _kBaseUrl),
        'https://cdn2.taiav.com/videos/abc/index.m3u8',
      );
    });
  });

  group('TaiAvSource Dio integration', () {
    late Dio dio;
    late _StubHttpAdapter adapter;
    late TaiAvSource source;

    setUp(() {
      adapter = _StubHttpAdapter((RequestOptions options) {
        final path = options.uri.path;
        if (path.contains('/hots')) {
          return (statusCode: 200, body: _kHotsNoPaginationHtml, headers: null);
        }
        if (path.contains('/discover')) {
          return (statusCode: 200, body: _kDiscoverHtml, headers: null);
        }
        return (statusCode: 200, body: _kMultiPageCardsHtml, headers: null);
      });
      dio = Dio()..httpClientAdapter = adapter;
      source = TaiAvSource(baseUrl: _kBaseUrl, dio: dio);
    });

    test('fetchPage returns multi-page VideoPage with hasMore=true', () async {
      final page = await source.fetchPage(page: 1);

      expect(page.items, hasLength(2));
      expect(page.totalPages, 18);
      expect(page.hasMore, isTrue);
      expect(adapter.requestedUris, isNotEmpty);
    });

    test('fetchChannelPage on /hots sets hasMore=false when pagination absent', () async {
      final page = await source.fetchChannelPage(
        channel: ChannelType.video,
        categoryPath: '/cn/hots',
        page: 1,
      );

      expect(page.items, hasLength(1));
      expect(page.totalPages, 1);
      expect(page.hasMore, isFalse);
    });

    test('fetchTags loads /discover tags', () async {
      final tags = await source.fetchTags();
      expect(tags, containsAll(<String>['高清', '剧情', '中文']));
    });

    test('fetchHomeData, fetchHotsGrouped, and fetchDiscoverGroups work via top-level Isolate.run', () async {
      const structuredHomeHtml = '''
<!DOCTYPE html>
<html lang="zh-CN">
<body>
  <ul class="uk-slider-items">
    <li class="hots-card" data-id='"6af40a8b8fd1718c00281347"'>
      <a href="/cn/movie/6af40a8b8fd1718c00281347">
        <img src="/uploads/thumbs/6af40a8b.jpg" alt="焦点精选" />
      </a>
    </li>
  </ul>
  <h2 class="uk-heading-bullet">最新更新</h2>
  <div class="uk-grid movie-list">
    <div class="movie-card" data-id='"7bc51b9c9fe2829d11392458"'>
      <a href="/cn/play/7bc51b9c9fe2829d11392458">
        <img src="https://cdn.taiav.com/img/7bc51b9c.webp" alt="海边短片" />
      </a>
    </div>
  </div>
</body>
</html>
''';
      const structuredHotsHtml = '''
<!DOCTYPE html>
<html lang="zh-CN">
<body>
  <section class="hots-list">
    <div class="movie-card" data-id='"aa11bb22cc33dd44ee55ff66"' data-date="week">
      <a href="/cn/movie/aa11bb22cc33dd44ee55ff66">
        <img src="//img.taiav.com/hot/1.jpg" alt="热门榜第一名" />
      </a>
    </div>
  </section>
</body>
</html>
''';
      const structuredDiscoverHtml = '''
<!DOCTYPE html>
<html lang="zh-CN">
<body>
  <h3 class="uk-heading-bullet">热门分类</h3>
  <div>
    <a href="/cn/category/国产AV">国产AV</a>
    <a href="/cn/tag/黑絲">黑絲</a>
  </div>
</body>
</html>
''';
      final structuredAdapter = _StubHttpAdapter((RequestOptions options) {
        final path = options.uri.path;
        if (path.contains('/hots')) {
          return (statusCode: 200, body: structuredHotsHtml, headers: null);
        }
        if (path.contains('/discover')) {
          return (statusCode: 200, body: structuredDiscoverHtml, headers: null);
        }
        return (statusCode: 200, body: structuredHomeHtml, headers: null);
      });
      final structuredSource = TaiAvSource(
        baseUrl: _kBaseUrl,
        dio: Dio()..httpClientAdapter = structuredAdapter,
      );

      final home = await structuredSource.fetchHomeData(onRevalidated: (_) {});
      final hots = await structuredSource.fetchHotsGrouped(onRevalidated: (_) {});
      final discover = await structuredSource.fetchDiscoverGroups(onRevalidated: (_) {});

      expect(home.heroItems, hasLength(1));
      expect(home.sections, hasLength(1));
      expect(hots, isNotEmpty);
      expect(discover, isNotEmpty);
    });
  });

  group('VideoItem serialization for TaiAV', () {
    test('toJson/fromJson round-trip preserves all fields and sanitizes downloadBaseName', () {
      const original = VideoItem(
        id: 'https://m.taiav.com/cn/movie/6af40a8b8fd1718c00281347',
        title: '台北/夜景:精选*HD',
        author: 'TaiAV',
        authorUrl: 'https://m.taiav.com/cn/discover',
        hlsUrl:
            'https://m.taiav.com/videos/6af40a8b8fd1718c00281347/index.m3u8?timestamp=1764660000',
        detailUrl: 'https://m.taiav.com/cn/movie/6af40a8b8fd1718c00281347',
        thumbnailUrl: 'https://cdn.taiav.com/posters/6af40a8b.jpg',
        duration: Duration(minutes: 6),
        durationStr: '06:00',
        publishedAt: '2026-11-28',
        tags: <String>['原创', '4K'],
        views: 12500,
        viewsStr: '1.25万',
        description: '详情页简介内容',
      );

      final json = original.toJson();
      final restored = VideoItem.fromJson(json);

      expect(restored.id, original.id);
      expect(restored.title, original.title);
      expect(restored.author, original.author);
      expect(restored.authorUrl, original.authorUrl);
      expect(restored.hlsUrl, original.hlsUrl);
      expect(restored.detailUrl, original.detailUrl);
      expect(restored.thumbnailUrl, original.thumbnailUrl);
      expect(restored.duration, const Duration(minutes: 6));
      expect(restored.durationStr, '06:00');
      expect(restored.publishedAt, '2026-11-28');
      expect(restored.tags, orderedEquals(<String>['原创', '4K']));
      expect(restored.views, 12500);
      expect(restored.viewsStr, '1.25万');
      expect(restored.description, '详情页简介内容');
      expect(restored.downloadBaseName, '2026-11-28_台北_夜景_精选_HD');
    });
  });
}
