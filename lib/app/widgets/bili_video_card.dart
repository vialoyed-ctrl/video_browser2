import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../core/app_theme.dart';

import 'package:get/get.dart';

import '../core/formatters.dart';
import '../data/models/video_item.dart';
import '../data/sources/video_source.dart';
import '../routes/app_navigator.dart';
import '../services/player_service.dart';
import '../services/preload_service.dart';
import '../services/user_service.dart';
import '../shared/widgets/glass_pill_badge.dart';
import 'app_toast.dart';

/// 点击 UP 主名称：直接进入搜索页检索该作者的作品。
///
/// 匿名与聚合占位作者（`匿名` / `官方精选`）没有可检索的主页，直接忽略。
void _searchAuthor(
  String author, {
  VideoItem? video,
  VoidCallback? onAuthorTap,
}) {
  if (author.isEmpty ||
      author == '匿名' ||
      author == '官方精选' ||
      author == '91麻豆') {
    return;
  }
  if (onAuthorTap != null) {
    onAuthorTap();
    return;
  }
  AppNavigator.toAuthor(author, video: video);
}

/// 哔哩哔哩移动端风格 - 竖向视频卡片（用于双列网格瀑布流）
/// 严格学习并对齐 PiliPlus/lib/common/widgets/video_card/video_card_v.dart
/// 缩略图防盗链 Referer：按条目所属站点选择。
///
/// 三个源各自的图床都校验 Referer，用错会被 403，封面就变成占位色块。
/// 判断依据是 `detailUrl` 的 host（各源注册在 `_ownedUrlMarkers` 里的域名）。
const String _thumbUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

const Map<String, String> _hanime1ThumbHeaders = <String, String>{
  'User-Agent': _thumbUserAgent,
  'Referer': 'https://hanime1.me/',
};

const Map<String, String> _pornhubThumbHeaders = <String, String>{
  'User-Agent': _thumbUserAgent,
  'Referer': 'https://cn.pornhub.com/',
};

const Map<String, String> _site91ThumbHeaders = <String, String>{
  'User-Agent': _thumbUserAgent,
  'Referer': 'https://91porny.com/',
};

String _thumbRefererFor(VideoItem video) {
  final host = Uri.tryParse(video.detailUrl ?? '')?.host ?? '';
  if (host.contains('hanime1.me')) return 'https://hanime1.me/';
  if (host.contains('pornhub')) return 'https://cn.pornhub.com/';
  // 91麻豆（MacCMS）的封面与页面同源，用条目自己的 host 作 Referer；
  // 命中不了（含用户自加镜像）时退回原 91 默认值，不改动既有行为。
  if (SourceRegistry.isSite91MdVideo(video)) {
    final uri = Uri.tryParse(video.detailUrl ?? video.id);
    if (uri != null && uri.hasAuthority) return '${uri.origin}/';
  }
  return 'https://91porny.com/';
}

Map<String, String> _thumbHeadersFor(VideoItem video) {
  final referer = _thumbRefererFor(video);
  switch (referer) {
    case 'https://hanime1.me/':
      return _hanime1ThumbHeaders;
    case 'https://cn.pornhub.com/':
      return _pornhubThumbHeaders;
    case 'https://91porny.com/':
      return _site91ThumbHeaders;
    default:
      return <String, String>{
        'User-Agent': _thumbUserAgent,
        'Referer': referer,
      };
  }
}

class BiliVideoCardV extends StatelessWidget {
  const BiliVideoCardV({
    super.key,
    required this.video,
    this.onTap,
    this.onDownload,
    this.onAuthorTap,
  });

  final VideoItem video;
  final VoidCallback? onTap;
  final VoidCallback? onDownload;
  final VoidCallback? onAuthorTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      decoration: BoxDecoration(
        color: context.cSurface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: context.cCardBorder, width: 0.8),
        boxShadow: context.cCardShadow,
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onTapDown: (_) {
            PreloadService.instance.touchDown(video);
            PlayerService.instance.preOpen(video);
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 封面区 (16:10 比例)
              AspectRatio(
                aspectRatio: 16 / 10,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _buildCover(),
                    // 底部渐变暗色阴影蒙层
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 54,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.transparent,
                              context.cImageScrim.withValues(alpha: 0.78),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // 封面左上角：HD 标识
                    if (video.tags.any((t) => t.toLowerCase().contains('hd')) ||
                        video.title.toLowerCase().contains('hd') ||
                        video.title.contains('1080'))
                      Positioned(
                        left: 7,
                        top: 7,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                theme.colorScheme.primary,
                                theme.colorScheme.tertiary,
                              ],
                            ),
                            borderRadius: BorderRadius.circular(AppRadius.xs),
                            boxShadow: [
                              BoxShadow(
                                color: theme.colorScheme.primary.withValues(
                                  alpha: 0.35,
                                ),
                                blurRadius: 6,
                              ),
                            ],
                          ),
                          child: Text(
                            'HD',
                            style: TextStyle(
                              fontSize: 9,
                              color: theme.colorScheme.onPrimary,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                      ),
                    // 封面左下角：播放量与好评率
                    Positioned(
                      left: 7,
                      bottom: 6,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.play_arrow_rounded,
                            size: 14,
                            color: context.cOnImage.withValues(alpha: 0.92),
                          ),
                          const SizedBox(width: 2),
                          Text(
                            video.viewsStr ??
                                (video.views > 0
                                    ? Formatters.count(video.views)
                                    : '1.2万'),
                            style: AppTypography.tabularDuration.copyWith(
                              color: context.cOnImage,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          if (video.description != null &&
                              video.description!.contains('好评')) ...[
                            const SizedBox(width: 5),
                            Text(
                              '• ${video.description!.replaceAll('好评: ', '👍 ')}',
                              style: const TextStyle(
                                fontSize: 10,
                                color: AppTheme.playerAccent,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    // 封面右下角：磨砂玻璃时长角标
                    if (video.author != '91麻豆' ||
                        video.durationStr != null ||
                        video.duration != null)
                      Positioned(
                        right: 7,
                        bottom: 6,
                        child: GlassPillBadge(
                          blur: false,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          label: video.durationStr ??
                              (video.duration != null
                                  ? Formatters.duration(video.duration)
                                  : '10:00'),
                        ),
                      ),
                  ],
                ),
              ),
              // 内容区
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 7, 10, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // 2行标题：高度自适应
                      Text(
                        video.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.28,
                          letterSpacing: -0.1,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                    // 底栏：UP主 / 作者 ID + 发布时间 + 快捷下载（紧贴底部，无多余空行）
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final downloadIconSize = (constraints.maxWidth - 8)
                            .clamp(0.0, 22.0);
                        final authorWidth =
                            constraints.maxWidth -
                            (onDownload != null ? downloadIconSize + 8 : 0);
                        return Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(4),
                                onTap: () => _searchAuthor(
                                  video.author,
                                  video: video,
                                  onAuthorTap: onAuthorTap,
                                ),
                                onLongPress: () => _showAuthorSheet(
                                  context,
                                  video.author,
                                  video: video,
                                  onAuthorTap: onAuthorTap,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (authorWidth >= 45) ...[
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                          vertical: 0.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: theme
                                              .colorScheme
                                              .primaryContainer,
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                        ),
                                        child: Text(
                                          'UP',
                                          style: TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w700,
                                            color: theme
                                                .colorScheme
                                                .onPrimaryContainer,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                    ],
                                    Expanded(
                                      child: Text(
                                        video.publishedAt != null &&
                                                video.publishedAt!.isNotEmpty
                                            ? '${video.author} · ${video.publishedAt}'
                                            : video.author,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: theme
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (onDownload != null)
                              InkWell(
                                onTap: onDownload,
                                borderRadius: BorderRadius.circular(16),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 2,
                                  ),
                                  child: Icon(
                                    Icons.download_for_offline_outlined,
                                    size: downloadIconSize,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildCover() {
    final url = video.thumbnailUrl;
    if (url != null && url.isNotEmpty) {
      return CachedNetworkImage(
        imageUrl: url,
        memCacheWidth: 400,
        maxWidthDiskCache: 600,
        httpHeaders: _thumbHeadersFor(video),
        fit: BoxFit.cover,
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        placeholder: (_, _) => _placeholder(),
        errorWidget: (_, _, _) => _placeholder(),
      );
    }
    return _placeholder();
  }

  Widget _placeholder() {
    final hue = (video.title.hashCode.abs() % 360).toDouble();
    final base = HSLColor.fromAHSL(1, hue, 0.35, 0.45).toColor();
    return ColoredBox(
      color: base,
      child: const Center(
        child: Icon(Icons.movie_outlined, size: 32, color: Colors.white70),
      ),
    );
  }

  static void _showAuthorSheet(
    BuildContext context,
    String author, {
    VideoItem? video,
    VoidCallback? onAuthorTap,
  }) {
    if (author.isEmpty ||
        author == '匿名' ||
        author == '官方精选' ||
        author == '91麻豆') {
      return;
    }
    final theme = Theme.of(context);
    final userSvc = Get.find<UserService>();

    showModalBottomSheet<void>(
      context: context,
      constraints: const BoxConstraints(maxWidth: 640),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.xl),
        ),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          theme.colorScheme.primary,
                          theme.colorScheme.tertiary,
                        ],
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      author[0].toUpperCase(),
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: theme.colorScheme.onPrimary,
                        fontSize: 18,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          author,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'UP 主快捷操作',
                          style: TextStyle(
                            fontSize: 11,
                            color: context.cTextSub,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Obx(() {
                    final isSub = userSvc.isSubscribed(author);
                    return FilledButton.icon(
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        backgroundColor: isSub
                            ? context.cSurfaceAlt
                            : theme.colorScheme.primary,
                        foregroundColor: isSub
                            ? theme.colorScheme.onSurfaceVariant
                            : theme.colorScheme.onPrimary,
                      ),
                      icon: Icon(isSub ? Icons.check : Icons.add, size: 15),
                      label: Text(
                        isSub ? '已关注' : '关注',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      onPressed: () {
                        userSvc.toggleSubscription(author);
                        AppToast.show(
                          userSvc.isSubscribed(author)
                              ? '已关注 UP 主「$author」'
                              : '已取消关注',
                        );
                      },
                    );
                  }),
                ],
              ),
              const SizedBox(height: 14),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.video_library_outlined),
                title: const Text('查看 TA 的全部作品'),
                trailing: const Icon(Icons.arrow_forward_ios, size: 14),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _searchAuthor(author, video: video, onAuthorTap: onAuthorTap);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 哔哩哔哩风格 - 横向推荐视频卡片（用于详情页下方的【相关推荐】）
class BiliVideoCardH extends StatelessWidget {
  const BiliVideoCardH({super.key, required this.video, this.onTap});

  final VideoItem video;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return InkWell(
      onTap: onTap,
      onTapDown: (_) {
        PreloadService.instance.touchDown(video);
        PlayerService.instance.preOpen(video);
      },
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 左侧封面 (固定宽 124, 高 76)
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 124,
                height: 76,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _buildCover(context),
                    // 右下角时长
                    if (video.author != '91麻豆' ||
                        video.durationStr != null ||
                        video.duration != null)
                      Positioned(
                        right: 4,
                        bottom: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: context.cImageScrim.withValues(alpha: 0.6),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            video.durationStr ?? '10:00',
                            style: const TextStyle(
                              fontSize: 9,
                              color: Colors.white,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            // 右侧信息
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(
                        Icons.person_outline,
                        size: 13,
                        color: theme.colorScheme.outline,
                      ),
                      const SizedBox(width: 3),
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(4),
                          onTap: () =>
                              _searchAuthor(video.author, video: video),
                          child: Text(
                            video.author,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        Icons.play_circle_outline,
                        size: 12,
                        color: theme.colorScheme.outline,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        video.viewsStr ?? '1.2万',
                        style: TextStyle(
                          fontSize: 11,
                          color: theme.colorScheme.outline,
                        ),
                      ),
                      if (video.publishedAt != null &&
                          video.publishedAt!.isNotEmpty) ...[
                        Text(
                          ' · ${video.publishedAt}',
                          style: TextStyle(
                            fontSize: 11,
                            color: theme.colorScheme.outline,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCover(BuildContext context) {
    final url = video.thumbnailUrl;
    if (url != null && url.isNotEmpty) {
      return CachedNetworkImage(
        imageUrl: url,
        memCacheWidth: 320,
        maxWidthDiskCache: 480,
        httpHeaders: _thumbHeadersFor(video),
        fit: BoxFit.cover,
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        placeholder: (_, _) => _placeholder(context),
        errorWidget: (_, _, _) => _placeholder(context),
      );
    }
    return _placeholder(context);
  }

  Widget _placeholder(BuildContext context) {
    final hue = (video.title.hashCode.abs() % 360).toDouble();
    final base = HSLColor.fromAHSL(1, hue, 0.35, 0.45).toColor();
    return ColoredBox(
      color: base,
      child: Center(
        // 图标压在这块由标题哈希生成的彩色底上 —— 「图片叠加」色族。
        child: Icon(
          Icons.movie_outlined,
          size: 24,
          color: context.cOnImage.withValues(alpha: 0.7),
        ),
      ),
    );
  }
}
