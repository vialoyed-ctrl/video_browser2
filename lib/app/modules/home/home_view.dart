/// 首页视图：浏览列表 + 触底分页 + 官方侧边栏 + 九色热搜 + 分类标签栏。
library;

import 'package:flutter/material.dart';
import '../../shared/widgets/sliding_sub_viewport.dart';

import 'package:get/get.dart';

import '../../data/models/video_item.dart';
import '../../data/sources/site91_source.dart';
import '../../data/sources/site91md_source.dart';
import '../../data/sources/video_source.dart';
import '../../routes/app_navigator.dart';
import '../../services/download_service.dart';
import '../../shared/widgets/source_switcher_pill.dart';
import '../root/root_controller.dart';
import '../../widgets/app_drawer.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/domain_picker.dart';
import '../../widgets/log_viewer_dialog.dart';
import '../../widgets/site91md_domain_picker.dart';
import '../downloads/downloads_view.dart';
import 'home_controller.dart';
import 'home_feed.dart';
import 'site91md_category_bar.dart';

class HomeView extends StatelessWidget {
  const HomeView({
    super.key,
    this.controllerTag,
    this.embedded = false,
  });

  final String? controllerTag;
  final bool embedded;

  HomeController get controller => Get.find<HomeController>(tag: controllerTag);

  Widget _buildFeedBody() {
    if (!Get.isRegistered<HomeController>(tag: controllerTag)) {
      return const SizedBox.shrink();
    }
    return Obx(() {
      if (controller.source is Site91MdSource) {
        return Column(
          children: [
            Obx(
              () => Site91MdCategoryBar(
                categories: controller.site91mdCategories.toList(),
                selectedId: controller.currentChannel.value == ChannelType.home
                    ? null
                    : controller.currentCategory.value?.id,
                loading: controller.loadingSite91mdCategories.value,
                error: controller.site91mdCategoriesError.value,
                onRetry: () => controller.loadSite91mdCategories(refresh: true),
                onSelect: (category) => controller.switchChannel(
                  category == null ? ChannelType.home : ChannelType.video,
                  category,
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Obx(() {
                final cats = controller.site91mdCategories;
                final total = cats.length + 1;
                final curCat = controller.currentCategory.value;
                final curIdx =
                    controller.currentChannel.value == ChannelType.home ||
                            curCat == null
                        ? 0
                        : (cats.indexWhere((c) => c.id == curCat.id) + 1);
                final safeIdx = curIdx.clamp(0, total - 1);
                return NestedSwipePageView(
                  itemCount: total,
                  currentIndex: safeIdx,
                  onIndexChanged: (i) {
                    if (i == 0) {
                      controller.switchChannel(ChannelType.home);
                    } else if (i - 1 < cats.length) {
                      controller.switchChannel(ChannelType.video, cats[i - 1]);
                    }
                  },
                  itemBuilder: (ctx, pageIdx) => pageIdx == safeIdx
                      ? HomeFeed(
                          controller: controller,
                          onDownload: _enqueue,
                        )
                      : const Center(child: CircularProgressIndicator()),
                );
              }),
            ),
          ],
        );
      }
      return HomeFeed(controller: controller, onDownload: _enqueue);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (embedded) {
      return _buildFeedBody();
    }
    final theme = Theme.of(context);
    return Scaffold(
      drawer: const AppDrawer(),
      appBar: AppBar(
        toolbarHeight: 56,
        leading: Builder(
          builder: (ctx) => IconButton(
            tooltip: '打开侧边栏菜单',
            icon: const Icon(Icons.menu_rounded),
            onPressed: () => Scaffold.of(ctx).openDrawer(),
          ),
        ),
        title: Obx(() {
          final isMd = controller.source is Site91MdSource;
          final badgeText = isMd ? 'MD' : '91';
          final label = isMd ? controller.currentTitle : controller.sourceName;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      theme.colorScheme.primary,
                      theme.colorScheme.tertiary,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  badgeText,
                  style: TextStyle(
                    color: theme.colorScheme.onPrimary,
                    fontWeight: FontWeight.w900,
                    fontSize: 16,
                    height: 1.1,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      theme.appBarTheme.titleTextStyle ??
                      theme.textTheme.titleMedium,
                ),
              ),
            ],
          );
        }),
        actions: <Widget>[
          IconButton(
            tooltip: '搜索视频',
            icon: const Icon(Icons.search_rounded),
            onPressed: () => AppNavigator.toSearch(),
          ),
          IconButton(
            tooltip: '下载管理',
            onPressed: () => Get.to<void>(() => const DownloadsView()),
            icon: Obx(() {
              final active = Get.find<DownloadService>().activeTaskCount.value;
              return Badge(
                isLabelVisible: active > 0,
                label: Text('$active'),
                child: const Icon(Icons.download_for_offline_outlined),
              );
            }),
          ),
          Obx(() {
            final hasDomainPicker =
                controller.source is Site91Source ||
                controller.source is Site91MdSource;
            return PopupMenuButton<String>(
              tooltip: '更多操作',
              icon: const Icon(Icons.more_vert_rounded),
              onSelected: (value) {
                switch (value) {
                  case 'refresh':
                    controller.loadFirstPage(supersede: true);
                  case 'domain':
                    if (controller.source is Site91Source) {
                      _showDomainDialog(context);
                    } else if (controller.source is Site91MdSource) {
                      _showSite91MdDomainDialog(context);
                    }
                  case 'logs':
                    LogViewerDialog.show(context);
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'refresh',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.refresh_rounded, size: 20),
                    title: Text('刷新列表'),
                  ),
                ),
                if (hasDomainPicker)
                  const PopupMenuItem(
                    value: 'domain',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.language_rounded, size: 20),
                      title: Text('切换内容域名'),
                    ),
                  ),
                const PopupMenuItem(
                  value: 'logs',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.terminal_rounded, size: 20),
                    title: Text('运行日志'),
                  ),
                ),
              ],
            );
          }),
        ],
      ),
      body: Column(
        children: [
          if (Get.isRegistered<RootController>())
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: Obx(() {
                return SourceSwitcherPill(
                  platforms: AppPlatform.values,
                  activePlatform: RootController.to.platform.value,
                  onSelected: RootController.to.switchTo,
                );
              }),
            ),
          Expanded(
            child: _buildFeedBody(),
          ),
        ],
      ),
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
      _toast('「${video.title}」已在下载队列中');
      return;
    }
    service.enqueue(video);
    _toast('已加入下载队列：${video.title}');
  }

  void _toast(String message) {
    AppToast.show(message);
  }

  /// 打开内容域名选择对话框。
  ///
  /// 对话框本身见 [showDomainPicker] —— 首页入口与首次启动引导共用同一份实现，
  /// 避免「首次引导」和「手动切换」两套 UI 行为不一致。
  Future<void> _showDomainDialog(BuildContext context) async {
    final ok = await showDomainPicker(context);
    if (!ok) return;
    _toast('域名已更新，正在刷新...');
    controller.loadFirstPage(supersede: true);
  }

  /// 打开 91麻豆 自己的内容域名对话框。
  ///
  /// 与 91 的对话框完全独立（[showSite91MdDomainPicker]），这样新增源不会
  /// 反过来要求改动 91 的对话框实现。
  Future<void> _showSite91MdDomainDialog(BuildContext context) async {
    final ok = await showSite91MdDomainPicker(context);
    if (!ok) return;
    _toast('域名已更新，正在刷新...');
    controller.loadSite91mdCategories(refresh: true);
    controller.loadFirstPage(supersede: true);
  }
}
