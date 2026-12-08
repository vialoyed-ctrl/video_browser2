/// PornHub 模块内共用的视频网格与列表尾部。
///
/// 与 91 版面（`home_view.dart` 的 `_grid`）保持同一套几何参数：
/// 列数走 [ResponsiveLayout.gridColumnCount]，比例走 [ResponsiveLayout.cardAspectRatio]，
/// 卡片直接用 [BiliVideoCardV] —— 这样三个版面的观感完全一致。
library;

import '../../../widgets/append_pagination_footer.dart';

import 'package:flutter/material.dart';

import '../../../widgets/video_grid_sliver.dart';
import '../../../data/models/video_item.dart';
import '../../../data/sources/pornhub_source.dart';
import '../../../widgets/retained_page_sliver.dart';
import '../views/pornhub_site_view.dart';
import '../../../routes/app_navigator.dart';
import '../../../widgets/bili_video_card.dart';

/// 视频网格 sliver。
class SliverPornHubGrid extends StatelessWidget {
  const SliverPornHubGrid({
    super.key,
    required this.videos,
    this.onDownload,
    this.playlistId,
    this.padding = const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
  });

  final List<VideoItem> videos;
  final void Function(VideoItem video)? onDownload;
  final String? playlistId;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    if (videos.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return SliverLayoutBuilder(
      builder: (context, constraints) => VideoGridSliver(
        items: videos,
        availableWidth: constraints.crossAxisExtent,
        padding: padding,
        itemBuilder: (context, video) {
          return BiliVideoCardV(
            key: ValueKey('${video.id}_${video.thumbnailUrl ?? ''}'),
            video: video,
            onTap: () => AppNavigator.toPlayer(
              video,
              pornHubPlaylistId: playlistId,
            ),
            onAuthorTap: () => AppNavigator.toPornHubAuthor(
              video.author,
              path: video.authorUrl,
            ),
            onDownload: onDownload == null ? null : () => onDownload!(video),
          );
        },
      ),
    );
  }
}

/// 列表尾部：加载中 / 加载更多 / 没有更多。
class PornHubListFooter extends StatelessWidget {
  const PornHubListFooter({
    super.key,
    required this.isLoadingMore,
    required this.hasMore,
    this.onLoadMore,
    this.errorText,
    this.emptyHint,
    this.isEmpty = false,
    this.currentPage = 1,
    this.totalPages,
    this.onJump,
    this.sitePath,
  });

  final bool isLoadingMore;
  final bool hasMore;
  final VoidCallback? onLoadMore;
  final String? errorText;
  final String? emptyHint;
  final bool isEmpty;
  final int currentPage;
  final int? totalPages;
  final ValueChanged<int>? onJump;
  final String? sitePath;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Center(
          child: Text(
            emptyHint ?? '暂无内容',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    final footer = AppendPaginationFooter(
      page: currentPage,
      totalPages: totalPages,
      hasMore: hasMore,
      loading: isLoadingMore,
      error: errorText,
      onJump: onJump,
      onNext: onLoadMore,
    );
    if (isLoadingMore ||
        !PornHubSource.isSiteAccessError(errorText) ||
        !(PageFooterScope.of(context)?.active ?? true)) {
      return footer;
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        footer,
        PornHubSiteButton(sitePath: sitePath, onRetry: onLoadMore),
      ],
    );
  }
}

/// 错误 / 空态提示块。
class PornHubErrorBlock extends StatelessWidget {
  const PornHubErrorBlock({
    super.key,
    required this.message,
    this.onRetry,
    this.sitePath,
  });
  final String message;
  final VoidCallback? onRetry;
  final String? sitePath;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
        child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            Icons.cloud_off_rounded,
            size: 40,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (onRetry != null) ...<Widget>[
            const SizedBox(height: 14),
            FilledButton.tonal(onPressed: onRetry, child: const Text('重试')),
          ],
          if (PornHubSource.isSiteAccessError(message))
            PornHubSiteButton(sitePath: sitePath, onRetry: onRetry),
        ],
        ),
      ),
    );
  }
}

class PornHubSiteButton extends StatelessWidget {
  const PornHubSiteButton({
    super.key,
    required this.sitePath,
    required this.onRetry,
  });

  final String? sitePath;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      icon: const Icon(Icons.language),
      label: const Text('打开站点网页'),
      onPressed: () async {
        final home = Uri.parse(PornHubSource.baseUrl);
        final page = sitePath == null ? home : home.resolve(sitePath!);
        final retry = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => PornHubSiteView(
              url: PornHubSource.isAllowedPageUrl(page.toString()) ? page : home,
              canRetry: onRetry != null,
            ),
          ),
        );
        if (retry == true && context.mounted) onRetry?.call();
      },
    );
  }
}
