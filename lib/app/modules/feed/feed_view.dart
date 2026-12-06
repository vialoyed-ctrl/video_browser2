/// “动态”板块视图：展示关注 UP 主视频、按时间最新排序、每页 24 条带分页控制。
library;

import 'package:flutter/material.dart';

import '../../widgets/append_pagination_footer.dart';
import '../../widgets/retained_page_sliver.dart';

import '../../core/app_theme.dart';

import 'package:get/get.dart';

import '../../widgets/video_grid_sliver.dart';
import '../../data/models/video_item.dart';
import '../../routes/app_navigator.dart';
import '../../services/download_service.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/bili_video_card.dart';
import '../mine/mine_view.dart';
import '../root/root_controller.dart';
import 'feed_controller.dart';

class FeedView extends StatelessWidget {
  const FeedView({super.key, this.hideAuthorBar = false});
  final bool hideAuthorBar;

  @override
  Widget build(BuildContext context) {
    final controller = Get.isRegistered<FeedController>()
        ? Get.find<FeedController>()
        : Get.put(FeedController());
    final theme = Theme.of(context);

    return Scaffold(
      appBar: hideAuthorBar ? null : AppBar(
        title: const Text(
          '动态',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: '管理关注的 UP 主',
            icon: const Icon(Icons.people_alt_outlined),
            onPressed: () => Get.to<void>(() => const SubscriptionsListView()),
          ),
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => controller.loadData(reset: true),
          ),
        ],
      ),
      body: Obx(() {
        final subs = controller.subscriptions;

        // 1. 未关注任何 UP 主的引导页面
        if (subs.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 80,
                    height: 80,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer.withValues(
                        alpha: 0.5,
                      ),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.subscriptions_outlined,
                      size: 40,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    '暂无关注的 UP 主',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '在浏览或播放页中点击「+ 关注」，UP 主的最新作品将按时间排序汇聚在这里。',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: theme.colorScheme.primary,
                      foregroundColor: context.scheme.onPrimary,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 10,
                      ),
                    ),
                    icon: const Icon(Icons.explore_outlined, size: 18),
                    label: const Text(
                      '去浏览视频',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    onPressed: () {
                      if (Get.isRegistered<RootController>()) {
                        Get.find<RootController>().switchTab(0);
                      }
                    },
                  ),
                ],
              ),
            ),
          );
        }

        // 2. 有关注 UP 主时的动态流
        return Column(
          children: [
            if (!hideAuthorBar) _buildAuthorFilterBar(context, controller),

            Expanded(
              child: Obx(() {
                if (controller.isLoading.value &&
                    controller.displayVideos.isEmpty) {
                  return const Center(child: CircularProgressIndicator());
                }

                if (controller.displayVideos.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.video_library_outlined,
                          size: 48,
                          color: context.cTextFaint,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          controller.error.value ?? '暂未获取到动态视频',
                          style: TextStyle(color: context.cTextSub),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton(
                          onPressed: () => controller.loadData(reset: true),
                          child: const Text('重试刷新'),
                        ),
                      ],
                    ),
                  );
                }

                return RefreshIndicator(
                  onRefresh: () => controller.loadData(reset: true),
                  child: CustomScrollView(
                    controller: controller.scrollController,
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    slivers: [
                      RetainedPageSliver(
                        key: ValueKey('feed:${controller.selectedAuthor.value}'),
                        items: List.of(controller.displayVideos),
                        page: controller.currentPage.value,
                        preserveEmptyAppend: controller.lastLoadWasAppend,
                        replacementGeneration: controller.replacementGeneration.value,
                        footer: Obx(
                          () => AppendPaginationFooter(
                            page: controller.currentPage.value,
                            totalPages: controller.totalPages.value,
                            hasMore: controller.hasMore,
                            loading: controller.isLoadingMore.value,
                            error: controller.loadMoreError.value,
                            onNext: controller.nextPage,
                            onJump: controller.goToPage,
                          ),
                        ),
                        gridBuilder: (pageItems) => VideoGridSliver(
                          items: pageItems,
                          availableWidth: MediaQuery.sizeOf(context).width,
                          padding: const EdgeInsets.all(6),
                          itemBuilder: (context, video) {
                            return BiliVideoCardV(
                              video: video,
                              onTap: () => AppNavigator.toPlayer(video),
                              onDownload: () => _enqueue(video),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ),
          ],
        );
      }),
    );
  }

  /// 顶部横向滚动作者筛选栏
  Widget _buildAuthorFilterBar(
    BuildContext context,
    FeedController controller,
  ) {
    final theme = Theme.of(context);

    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: context.cSurface,
        border: Border(bottom: BorderSide(color: context.cBorder, width: 0.8)),
      ),
      child: Obx(() {
        final subs = controller.subscriptions;
        final selected = controller.selectedAuthor.value;

        return ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          itemCount: subs.length + 1,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            if (index == 0) {
              final isAll = selected == 'ALL';
              return InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => controller.selectAuthor('ALL'),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: isAll
                        ? theme.colorScheme.primary
                        : (context.cSurfaceAlt),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isAll
                          ? theme.colorScheme.primary
                          : (context.cBorder),
                      width: 0.8,
                    ),
                  ),
                  child: Text(
                    '全部关注 (${subs.length})',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: isAll ? FontWeight.bold : FontWeight.normal,
                      color: isAll
                          ? theme.colorScheme.onPrimary
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              );
            }

            final author = subs[index - 1];
            final isSelected = selected == author;

            return InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => controller.selectAuthor(author),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isSelected
                      ? theme.colorScheme.primary
                      : (context.cSurfaceAlt),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: isSelected
                        ? theme.colorScheme.primary
                        : (context.cBorder),
                    width: 0.8,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: 8,
                      backgroundColor: isSelected
                          ? context.cTextFaint
                          : theme.colorScheme.primaryContainer,
                      child: Text(
                        author.isNotEmpty ? author[0].toUpperCase() : 'U',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                          color: isSelected
                              ? theme.colorScheme.onPrimary
                              : theme.colorScheme.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      author,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: isSelected
                            ? FontWeight.bold
                            : FontWeight.normal,
                        color: isSelected
                            ? theme.colorScheme.onPrimary
                            : theme.colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      }),
    );
  }

  void _enqueue(VideoItem video) {
    final service = Get.find<DownloadService>();

    DownloadTask? existing;
    for (final task in service.tasks) {
      if (task.id == video.id) {
        existing = task;
        break;
      }
    }

    if (existing != null && existing.isActive) {
      AppToast.show('「${video.title}」已在下载队列中');
      return;
    }
    service.enqueue(video);
    AppToast.show('已加入下载队列：${video.title}');
  }
}
