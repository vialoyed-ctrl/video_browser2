import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:meta/meta.dart';

import '../models/video_item.dart';

/// 首页（`/cn`）单个分区模块（如「最新更新」「国产AV」「AI短剧」等）。
@immutable
class TaiAvHomeSection {
  const TaiAvHomeSection({
    required this.title,
    this.morePath,
    required this.items,
  });

  final String title;
  final String? morePath;
  final List<VideoItem> items;
}

/// 首页（`/cn`）完整结构化数据：顶部轮播 + 分区列表。
@immutable
class TaiAvHomeData {
  const TaiAvHomeData({
    required this.heroItems,
    required this.sections,
  });

  const TaiAvHomeData.empty()
      : heroItems = const <VideoItem>[],
        sections = const <TaiAvHomeSection>[];

  final List<VideoItem> heroItems;
  final List<TaiAvHomeSection> sections;
}

/// 热门页（`/hots`）带时间维度标签的视频条目。
@immutable
class TaiAvHotItem {
  const TaiAvHotItem({
    required this.video,
    this.dateBucket = 'week',
  });

  final VideoItem video;

  /// 时间维度：`'week'`（一周热门）、`'month'`（月度热门）、`'year'`（年度热门）。
  final String dateBucket;

  String get period => dateBucket;
}

/// 发现/分类页（`/discover`）中的单个分类或标签入口。
@immutable
class TaiAvDiscoverLink {
  const TaiAvDiscoverLink({
    required this.label,
    required this.path,
    required this.isCategory,
  });

  final String label;
  final String path;
  final bool isCategory;

  String get name => label;
}

/// 发现/分类页（`/discover`）按 `h3.uk-heading-bullet` 分组的导航区块。
@immutable
class TaiAvDiscoverGroup {
  const TaiAvDiscoverGroup({
    required this.title,
    required this.items,
  });

  final String title;
  final List<TaiAvDiscoverLink> items;

  List<TaiAvDiscoverLink> get links => items;
}

/// `m.taiav.com` 各子页面纯静态 HTML 解析器（无状态、无外部 IO，可直接传入 `Isolate.run`）。
abstract final class TaiAvPagesParser {
  static const String defaultBaseUrl = 'https://m.taiav.com';

  static final RegExp _validDetailPathRegex = RegExp(
    r'^/cn/(?:movie|play)/([a-fA-F0-9]{24})$',
  );
  static final RegExp _whitespaceRegex = RegExp(r'\s+');
  static final RegExp _trailingMoreRegex = RegExp(r'\s*更多\s*$');

  static const List<String> _adTitleKeywords = <String>[
    '廣告',
    '广告',
    '脫衣秀',
    '脱衣秀',
    'AI脱衣',
    'AI脫衣',
  ];

  static const Set<String> _validDateBuckets = <String>{
    'week',
    'month',
    'year',
  };

  /// 解析首页（`/cn`）：
  /// - 顶部轮播 `li.hots-card`（通常 8 条推荐）
  /// - 各 `h2.uk-heading-bullet, h3.uk-heading-bullet` 分区标题、`更多` 链接及 `.movie-card` 列表
  /// - 自动过滤广告卡片
  static TaiAvHomeData parseHomeData(
    String html, {
    String baseUrl = defaultBaseUrl,
  }) {
    final document = html_parser.parse(html);

    // 1. 提取顶部轮播 `li.hots-card`
    final heroItems = <VideoItem>[];
    final seenHeroIds = <String>{};
    for (final heroEl in document.querySelectorAll('li.hots-card')) {
      final item = _parseHeroCard(heroEl, baseUrl: baseUrl);
      if (item != null && seenHeroIds.add(item.id)) {
        heroItems.add(item);
      }
    }

    // 2. 遍历各分区标题 (`h2.uk-heading-bullet, h3.uk-heading-bullet`)
    final sections = <TaiAvHomeSection>[];
    final headings = document.querySelectorAll(
      'h2.uk-heading-bullet, h3.uk-heading-bullet',
    );

    for (final heading in headings) {
      final section = _parseHomeSectionFromHeading(
        heading,
        baseUrl: baseUrl,
      );
      if (section != null && section.items.isNotEmpty) {
        sections.add(section);
      }
    }

    return TaiAvHomeData(
      heroItems: heroItems,
      sections: sections,
    );
  }

  /// 解析热门页（`/hots`）所有带 `data-date`（`week` / `month` / `year`）的 `.movie-card` 并过滤广告。
  static List<TaiAvHotItem> parseHotsGrouped(
    String html, {
    String baseUrl = defaultBaseUrl,
  }) {
    final document = html_parser.parse(html);
    final results = <TaiAvHotItem>[];
    final seenIds = <String>{};

    for (final card in document.querySelectorAll('.movie-card')) {
      final video = _parseMovieCard(card, baseUrl: baseUrl);
      if (video == null || !seenIds.add(video.id)) {
        continue;
      }
      final bucket = _resolveDateBucket(card);
      results.add(
        TaiAvHotItem(
          video: video,
          dateBucket: bucket,
        ),
      );
    }

    return results;
  }

  /// 解析发现页（`/discover`）各 `h3.uk-heading-bullet` 分组及下属 `.uk-grid-small a.uk-button-small` 链接。
  static List<TaiAvDiscoverGroup> parseDiscoverGroups(String html) {
    final document = html_parser.parse(html);
    final groups = <TaiAvDiscoverGroup>[];

    var headings = document.querySelectorAll('h3.uk-heading-bullet');
    if (headings.isEmpty) {
      headings = document.querySelectorAll('h2.uk-heading-bullet');
    }

    for (final heading in headings) {
      final title = _extractHeadingTitle(heading);
      if (title.isEmpty) continue;

      final linkElements = _collectGroupLinks(heading);
      final links = <TaiAvDiscoverLink>[];
      final seenPaths = <String>{};

      for (final anchor in linkElements) {
        final link = _parseDiscoverAnchor(anchor);
        if (link != null && seenPaths.add(link.path)) {
          links.add(link);
        }
      }

      if (links.isNotEmpty) {
        groups.add(
          TaiAvDiscoverGroup(
            title: title,
            items: links,
          ),
        );
      }
    }

    return groups;
  }

  // ---------------------------------------------------------------------------
  // Home Section Traversal Helpers
  // ---------------------------------------------------------------------------

  static TaiAvHomeSection? _parseHomeSectionFromHeading(
    dom.Element heading, {
    required String baseUrl,
  }) {
    final title = _extractHeadingTitle(heading);
    if (title.isEmpty) return null;

    String? morePath = _findMorePathInElement(heading);
    final cardElements = <dom.Element>[];

    // 优先查找仅包含当前单一标题且包含 `.movie-card` 的独立分区容器
    final isolatedWrapper = _findSingleHeadingContainer(
      heading,
      requireCards: true,
    );

    if (isolatedWrapper != null) {
      morePath ??= _findMorePathInElement(isolatedWrapper);
      cardElements.addAll(
        isolatedWrapper.querySelectorAll('.movie-card'),
      );
    } else {
      // 扁平兄妹结构：定位标题所在的头部栏（若存在），向后遍历同级兄弟节点直至下一个标题
      final headerBlock = _findHeaderBarElement(heading);
      morePath ??= _findMorePathInElement(headerBlock);

      dom.Element? cursor = headerBlock.nextElementSibling;
      while (cursor != null) {
        if (_containsHeadingBullet(cursor)) {
          break;
        }
        morePath ??= _findMorePathInElement(cursor);
        if (cursor.classes.contains('movie-card')) {
          cardElements.add(cursor);
        }
        cardElements.addAll(
          cursor.querySelectorAll('div.movie-card, .movie-card'),
        );
        cursor = cursor.nextElementSibling;
      }
    }

    final items = <VideoItem>[];
    final seenIds = <String>{};
    for (final card in cardElements) {
      final video = _parseMovieCard(card, baseUrl: baseUrl);
      if (video != null && seenIds.add(video.id)) {
        items.add(video);
      }
    }

    return TaiAvHomeSection(
      title: title,
      morePath: morePath,
      items: items,
    );
  }

  static dom.Element? _findSingleHeadingContainer(
    dom.Element heading, {
    bool requireCards = false,
    bool requireDiscoverLinks = false,
  }) {
    dom.Element? current = heading.parent;
    while (current != null &&
        current.localName != 'body' &&
        current.localName != 'html') {
      final headingCount = current
          .querySelectorAll('h2.uk-heading-bullet, h3.uk-heading-bullet')
          .length;
      if (headingCount > 1) {
        break;
      }
      if (headingCount == 1) {
        if (requireCards &&
            current.querySelector('.movie-card') != null) {
          return current;
        }
        if (requireDiscoverLinks &&
            current.querySelector(
                  'a[href*="/cn/category/"], a[href*="/cn/tag/"]',
                ) !=
                null) {
          return current;
        }
      }
      current = current.parent;
    }
    return null;
  }

  static dom.Element _findHeaderBarElement(dom.Element heading) {
    final parent = heading.parent;
    if (parent != null &&
        parent.localName != 'body' &&
        parent.localName != 'html') {
      final headingCount = parent
          .querySelectorAll('h2.uk-heading-bullet, h3.uk-heading-bullet')
          .length;
      final hasCards = parent.querySelector('.movie-card') != null;
      final hasDiscoverGrid = parent.querySelector('.uk-grid-small') != null;
      if (headingCount == 1 && !hasCards && !hasDiscoverGrid) {
        return parent;
      }
    }
    return heading;
  }

  static bool _containsHeadingBullet(dom.Element el) {
    if ((el.localName == 'h2' || el.localName == 'h3') &&
        el.classes.contains('uk-heading-bullet')) {
      return true;
    }
    return el.querySelector('h2.uk-heading-bullet, h3.uk-heading-bullet') !=
        null;
  }

  static String? _findMorePathInElement(dom.Element scope) {
    for (final anchor in scope.querySelectorAll('a[href]')) {
      final rawHref = (anchor.attributes['href'] ?? '').trim();
      if (rawHref.isEmpty || rawHref == '#') continue;

      final normalizedPath = _normalizeInternalPath(rawHref);
      if (normalizedPath == '/cn/news' ||
          normalizedPath.startsWith('/cn/category/') ||
          normalizedPath.startsWith('/cn/tag/')) {
        return normalizedPath;
      }

      final text = _cleanText(anchor.text);
      if (text.contains('更多') && normalizedPath.startsWith('/')) {
        return normalizedPath;
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Discover Group Helpers
  // ---------------------------------------------------------------------------

  static List<dom.Element> _collectGroupLinks(dom.Element heading) {
    final links = <dom.Element>[];

    final isolatedWrapper = _findSingleHeadingContainer(
      heading,
      requireDiscoverLinks: true,
    );

    if (isolatedWrapper != null) {
      final preferred = isolatedWrapper.querySelectorAll(
        '.uk-grid-small a.uk-button-small',
      );
      if (preferred.isNotEmpty) {
        links.addAll(preferred);
      } else {
        links.addAll(
          isolatedWrapper.querySelectorAll(
            'a[href*="/cn/category/"], a[href*="/cn/tag/"]',
          ),
        );
      }
      return links;
    }

    final headerBlock = _findHeaderBarElement(heading);
    dom.Element? cursor = headerBlock.nextElementSibling;
    while (cursor != null) {
      if (_containsHeadingBullet(cursor)) {
        break;
      }
      final preferred = cursor.querySelectorAll(
        '.uk-grid-small a.uk-button-small',
      );
      if (preferred.isNotEmpty) {
        links.addAll(preferred);
      } else if (cursor.classes.contains('uk-grid-small')) {
        links.addAll(cursor.querySelectorAll('a.uk-button-small, a[href]'));
      } else {
        links.addAll(
          cursor.querySelectorAll(
            'a[href*="/cn/category/"], a[href*="/cn/tag/"]',
          ),
        );
      }
      cursor = cursor.nextElementSibling;
    }

    return links;
  }

  static TaiAvDiscoverLink? _parseDiscoverAnchor(dom.Element anchor) {
    final rawHref = (anchor.attributes['href'] ?? '').trim();
    if (rawHref.isEmpty) return null;

    final path = _normalizeInternalPath(rawHref);
    final isCategory = path.startsWith('/cn/category/');
    final isTag = path.startsWith('/cn/tag/');
    if (!isCategory && !isTag) {
      return null;
    }

    final label = _cleanText(anchor.text);
    if (label.isEmpty) return null;

    return TaiAvDiscoverLink(
      label: label,
      path: path,
      isCategory: isCategory,
    );
  }

  // ---------------------------------------------------------------------------
  // Card Parsing & Ad Filtering
  // ---------------------------------------------------------------------------

  static VideoItem? _parseHeroCard(
    dom.Element card, {
    required String baseUrl,
  }) {
    final anchor = card.querySelector('a[href]');
    final rawHref = (anchor?.attributes['href'] ?? '').trim();
    final path = _normalizeInternalPath(rawHref);
    final idMatch = _validDetailPathRegex.firstMatch(path);
    if (idMatch == null) {
      return null;
    }
    final id = idMatch.group(1)!;

    final img = card.querySelector('img');
    final title = _cleanText(
      img?.attributes['alt'] ?? card.querySelector('h3')?.text ?? '',
    );
    if (title.isEmpty || _isAdTitle(title)) {
      return null;
    }

    final rawThumb = _extractImageSrc(img);
    final thumbnailUrl =
        rawThumb.isNotEmpty ? _resolveAbsoluteUrl(rawThumb, baseUrl) : null;

    return VideoItem(
      id: id,
      title: title,
      author: _extractAuthorFromTitle(title),
      hlsUrl: '',
      detailUrl: _resolveAbsoluteUrl(path, baseUrl),
      thumbnailUrl: thumbnailUrl,
    );
  }

  static VideoItem? _parseMovieCard(
    dom.Element card, {
    required String baseUrl,
  }) {
    final anchor = card.querySelector('.uk-card-media-top > a[href]') ??
        card.querySelector('a[href]');
    final rawHref = (anchor?.attributes['href'] ?? '').trim();
    final path = _normalizeInternalPath(rawHref);

    // 严格校验 `/cn/(movie|play)/[a-fA-F0-9]{24}`，非标准路径一律视为广告或外链跳过
    final idMatch = _validDetailPathRegex.firstMatch(path);
    if (idMatch == null) {
      return null;
    }
    final id = idMatch.group(1)!;

    final img =
        card.querySelector('.movie-poster > img') ?? card.querySelector('img');
    var title = _cleanText(img?.attributes['alt'] ?? '');
    if (title.isEmpty) {
      final fallbackTitleEl = card.querySelector(
        '.uk-card-body a, .uk-card-title, h3, h5',
      );
      title = _cleanText(fallbackTitleEl?.text ?? '');
    }

    if (title.isEmpty || _isAdTitle(title)) {
      return null;
    }

    final rawThumb = _extractImageSrc(img);
    final thumbnailUrl =
        rawThumb.isNotEmpty ? _resolveAbsoluteUrl(rawThumb, baseUrl) : null;

    return VideoItem(
      id: id,
      title: title,
      author: _extractAuthorFromTitle(title),
      hlsUrl: '',
      detailUrl: _resolveAbsoluteUrl(path, baseUrl),
      thumbnailUrl: thumbnailUrl,
    );
  }

  static bool _isAdTitle(String title) {
    final upper = title.toUpperCase();
    for (final keyword in _adTitleKeywords) {
      if (upper.contains(keyword)) {
        return true;
      }
    }
    return false;
  }

  static String _resolveDateBucket(dom.Element card) {
    dom.Element? current = card;
    while (current != null) {
      final raw = (current.attributes['data-date'] ?? '').trim().toLowerCase();
      if (_validDateBuckets.contains(raw)) {
        return raw;
      }
      current = current.parent;
    }
    return 'week';
  }

  // ---------------------------------------------------------------------------
  // String & URL Normalization Utilities
  // ---------------------------------------------------------------------------

  static String _extractHeadingTitle(dom.Element heading) {
    final clone = heading.clone(true);
    for (final anchor in clone.querySelectorAll('a')) {
      final text = _cleanText(anchor.text);
      if (text == '更多' || text == '>' || text == '»') {
        anchor.remove();
      }
    }
    return _cleanText(clone.text).replaceFirst(_trailingMoreRegex, '').trim();
  }

  static String _extractImageSrc(dom.Element? img) {
    if (img == null) return '';
    return (img.attributes['src'] ??
            img.attributes['data-src'] ??
            img.attributes['data-original'] ??
            '')
        .trim();
  }

  static String _normalizeInternalPath(String rawHref) {
    if (rawHref.isEmpty) return '';
    final uri = Uri.tryParse(rawHref);
    final rawPath = (uri?.path ?? rawHref.split('?').first).trim();
    if (rawPath.isEmpty) return '';
    try {
      return Uri.decodeComponent(rawPath);
    } catch (_) {
      return rawPath;
    }
  }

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

  static String _cleanText(String raw) {
    return raw
        .replaceAll('\u00a0', ' ')
        .replaceAll(_whitespaceRegex, ' ')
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
