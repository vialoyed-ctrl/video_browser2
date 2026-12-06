/// “我的”个人中心视图（对齐 PiliPlus 风格）。
/// 包含：离线缓存、观看记录、我的订阅、稍后再看、自建收藏夹管理与详情展示。
library;

import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/app_theme.dart';

import '../../widgets/app_toast.dart';

import 'package:get/get.dart';

import '../../data/models/video_item.dart';
import '../../modules/downloads/downloads_view.dart';
import '../../routes/app_navigator.dart';
import '../../services/hls_cache_proxy.dart';
import '../../services/app_update_service.dart';
import '../../services/preload_service.dart';
import '../../services/smart_preload_service.dart';
import '../../services/task_repository.dart';
import '../../services/user_service.dart';
import '../../widgets/bili_video_card.dart';
import '../../widgets/download_dir_migrator.dart';
import '../../widgets/grid_layout_settings_tile.dart';
import '../../widgets/adaptive_card_grid.dart';

class MineView extends StatelessWidget {
  const MineView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final userSvc = Get.find<UserService>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('我的'),
        actions: [
          IconButton(
            tooltip: '新建收藏夹',
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: () => _showCreateFolderDialog(context),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 10),
        children: [
          // 1. 用户简要信息卡片（本地单机模式）
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: context.cCardBorder, width: 0.8),
            ),
            child: Row(
              children: [
                Container(
                  width: 56,
                  height: 56,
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
                  child: Icon(
                    Icons.person_rounded,
                    size: 32,
                    color: theme.colorScheme.onPrimary,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '本地用户',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '所有收藏夹与记录均保存在本地存储',
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 4),
          const _AppUpdateCard(),

          const SizedBox(height: 12),

          // 2. 顶部四格快捷入口（离线缓存、观看记录、我的订阅、稍后再看）
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _buildTopShortcut(
                  context: context,
                  icon: Icons.download_for_offline_outlined,
                  label: '离线缓存',
                  onTap: () => Get.to<void>(() => const DownloadsView()),
                ),
                Obx(
                  () => _buildTopShortcut(
                    context: context,
                    icon: Icons.history,
                    label: '观看记录',
                    badgeCount: userSvc.history.length,
                    onTap: () => Get.to<void>(() => const HistoryListView()),
                  ),
                ),
                Obx(
                  () => _buildTopShortcut(
                    context: context,
                    icon: Icons.subscriptions_outlined,
                    label: '我的订阅',
                    badgeCount: userSvc.subscriptions.length,
                    onTap: () =>
                        Get.to<void>(() => const SubscriptionsListView()),
                  ),
                ),
                Obx(
                  () => _buildTopShortcut(
                    context: context,
                    icon: Icons.watch_later_outlined,
                    label: '稍后再看',
                    badgeCount: userSvc.watchLater.length,
                    onTap: () => Get.to<void>(() => const WatchLaterListView()),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),
          const Divider(height: 1),
          const SizedBox(height: 14),

          // 3. “我的收藏 25 >” 标题区
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Obx(
                  () => Text(
                    '我的收藏 ${userSvc.totalFavoriteCount}',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.arrow_forward_ios,
                  size: 14,
                  color: theme.colorScheme.outline,
                ),
                const Spacer(),
                IconButton(
                  tooltip: '新建收藏夹',
                  icon: const Icon(Icons.add_circle_outline, size: 22),
                  onPressed: () => _showCreateFolderDialog(context),
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // 4. 自建收藏夹横向滚动卡片列表（对齐参考截图）
          SizedBox(
            height: 175,
            child: Obx(() {
              final folders = userSvc.favorites.keys.toList();
              if (folders.isEmpty) {
                return const Center(child: Text('暂无收藏夹'));
              }

              return ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                itemCount: folders.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, index) {
                  final folderName = folders[index];
                  final list = userSvc.favorites[folderName] ?? <VideoItem>[];
                  final coverUrl = list.isNotEmpty
                      ? list.first.thumbnailUrl
                      : null;

                  return _buildFolderCard(
                    context: context,
                    folderName: folderName,
                    count: list.length,
                    coverUrl: coverUrl,
                    onTap: () => Get.to<void>(
                      () => FavoriteFolderDetailView(folderName: folderName),
                    ),
                    onLongPress: () =>
                        _showFolderActionDialog(context, folderName),
                  );
                },
              );
            }),
          ),

          const SizedBox(height: 20),
          const Divider(height: 1),

          // 5. 辅助快捷列表项
          const GridLayoutSettingsTile(),
          ListTile(
            leading: const Icon(Icons.playlist_play_rounded),
            title: const Text('所有收藏夹管理'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _showManageFoldersSheet(context),
          ),
          const _MoveDownloadFolderTile(),
          Obx(() {
            final fullSpeed = HlsCacheProxy.instance.isFullSpeedEnabled.value;
            return SwitchListTile(
              secondary: Icon(Icons.bolt_rounded, color: theme.colorScheme.primary),
              title: const Text('全片极速加载'),
              subtitle: const Text('播放时后台不限大小缓存整片，冷启动时自动清理', style: TextStyle(fontSize: 12)),
              value: fullSpeed,
              onChanged: (v) => unawaited(PreloadService.instance.setFullSpeedEnabled(v)),
            );
          }),
          Obx(() {
            final smart = SmartPreloadService.instance.enabled.value;
            return SwitchListTile(
              secondary: const Icon(Icons.auto_awesome_outlined),
              title: const Text('智能预加载'),
              subtitle: const Text('空闲时预热邻近页面与视频详情，滚动和起播自动让路', style: TextStyle(fontSize: 12)),
              value: smart,
              onChanged: (v) => unawaited(SmartPreloadService.instance.setEnabled(v)),
            );
          }),
          ListTile(
            leading: const Icon(Icons.cleaning_services_outlined),
            title: const Text('清空视频与图片缓存'),
            subtitle: Obx(() {
              final usedMb = (PreloadService.instance.currentCacheSizeBytes.value / 1024 / 1024).toStringAsFixed(1);
              return Text('当前缓存约 $usedMb MB（冷启动将自动清理）', style: const TextStyle(fontSize: 12));
            }),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await PreloadService.instance.clearCache();
              AppToast.show('视频与图片缓存已彻底清空');
            },
          ),
          ListTile(
            leading: const Icon(Icons.delete_sweep_outlined),
            title: const Text('清空观看历史'),
            onTap: () {
              userSvc.clearHistory();
              AppToast.show('观看历史已清除');
            },
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------- 顶部四格按钮
  Widget _buildTopShortcut({
    required BuildContext context,
    required IconData icon,
    required String label,
    int? badgeCount,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Badge(
              isLabelVisible: badgeCount != null && badgeCount > 0,
              label: Text('$badgeCount'),
              backgroundColor: theme.colorScheme.primary,
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: context.cAccentSoft,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 22, color: theme.colorScheme.primary),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------- 收藏夹横向卡片
  Widget _buildFolderCard({
    required BuildContext context,
    required String folderName,
    required int count,
    String? coverUrl,
    required VoidCallback onTap,
    required VoidCallback onLongPress,
  }) {
    final theme = Theme.of(context);

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: SizedBox(
        width: 170,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 封面卡片 (16:10)
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: AspectRatio(
                aspectRatio: 16 / 10,
                child: coverUrl != null && coverUrl.isNotEmpty
                    ? CachedNetworkImage(key: ValueKey(coverUrl), imageUrl: coverUrl, memCacheWidth: 400, fit: BoxFit.cover, httpHeaders: const {
                          'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
                          'Referer': 'https://91porny.com/',
                        }, fadeInDuration: const Duration(milliseconds: 280), fadeInCurve: Curves.easeOut, fadeOutDuration: Duration.zero, placeholder: (_, _) => const ColoredBox(color: Colors.black), errorWidget: (_, _, _) => const ColoredBox(color: Colors.black))
                    : _defaultCover(theme),
              ),
            ),
            const SizedBox(height: 6),
            // 收藏夹标题
            Text(
              folderName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 2),
            // 数量角标
            Text(
              '共$count条视频 · 公开',
              style: TextStyle(
                fontSize: 11,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _defaultCover(ThemeData theme) {
    return Container(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Center(
        child: Icon(
          Icons.folder_special,
          size: 38,
          color: theme.colorScheme.primary.withValues(alpha: 0.6),
        ),
      ),
    );
  }

  // ------------------------------------------------------------- 对话框
  void _showCreateFolderDialog(BuildContext context) {
    final controller = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建收藏夹'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '输入收藏夹名称（如：精选、剧情等）'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final name = controller.text.trim();
              if (name.isNotEmpty) {
                final success = Get.find<UserService>().createFolder(name);
                if (success) {
                  Navigator.of(ctx).pop();
                  AppToast.show('已创建收藏夹：$name');
                } else {
                  AppToast.show('收藏夹已存在或名称无效');
                }
              }
            },
            child: const Text('创建'),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  void _showFolderActionDialog(BuildContext context, String folderName) {
    if (folderName == UserService.defaultFolderName) return;

    showDialog<void>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(folderName),
        children: [
          SimpleDialogOption(
            onPressed: () {
              Navigator.of(ctx).pop();
              Get.find<UserService>().deleteFolder(folderName);
              AppToast.show('操作成功');
            },
            child: Row(
              children: [
                Icon(Icons.delete_outline, color: context.cError),
                SizedBox(width: 8),
                Text('删除此收藏夹', style: TextStyle(color: context.cError)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showManageFoldersSheet(BuildContext context) {
    final userSvc = Get.find<UserService>();
    final theme = Theme.of(context);

    showModalBottomSheet<void>(
      context: context,
      constraints: const BoxConstraints(maxWidth: 640),
      backgroundColor: theme.colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Obx(() {
          final folders = userSvc.favorites.keys.toList();
          return ListView.builder(
            shrinkWrap: true,
            itemCount: folders.length,
            itemBuilder: (context, i) {
              final name = folders[i];
              final count = userSvc.favorites[name]?.length ?? 0;
              return ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(name),
                subtitle: Text('共 $count 个视频'),
                trailing: name != UserService.defaultFolderName
                    ? IconButton(
                        icon: Icon(Icons.delete_outline, color: context.cError),
                        onPressed: () {
                          userSvc.deleteFolder(name);
                        },
                      )
                    : null,
                onTap: () {
                  Navigator.of(ctx).pop();
                  Get.to<void>(
                    () => FavoriteFolderDetailView(folderName: name),
                  );
                },
              );
            },
          );
        }),
      ),
    );
  }

}

class _AppUpdateCard extends StatelessWidget {
  const _AppUpdateCard();

  @override
  Widget build(BuildContext context) {
    final service = Get.find<AppUpdateService>();
    final theme = Theme.of(context);

    return Obx(() {
      final update = service.availableUpdate.value;
      final isBusy = service.checking.value || service.downloading.value;
      return Card(
        margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: Icon(
                update == null
                    ? Icons.system_update_alt_outlined
                    : Icons.new_releases_outlined,
                color: theme.colorScheme.primary,
              ),
              title: Text(
                update == null ? '应用更新' : '发现新版本 v${update.version}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                '当前版本 v${service.currentVersion.value.isEmpty ? '…' : service.currentVersion.value}\n${service.status.value}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              isThreeLine: true,
              trailing: IconButton(
                tooltip: '手动检查更新',
                onPressed: isBusy
                    ? null
                    : () => unawaited(
                        service.checkForUpdate().catchError((Object _) {}),
                      ),
                icon: service.checking.value
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
              ),
            ),
            if (update != null) ...[
              if (update.notes.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    update.notes,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: FilledButton.icon(
                  onPressed: service.downloading.value
                      ? null
                      : service.downloadAndInstall,
                  icon: service.downloading.value
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_rounded),
                  label: Text(
                    service.downloading.value
                        ? '正在下载…'
                        : service.downloadedPath.value.isEmpty
                        ? '下载并安装'
                        : '继续安装',
                  ),
                ),
              ),
            ],
            if (service.downloading.value)
              LinearProgressIndicator(
                value: service.downloadProgress.value > 0
                    ? service.downloadProgress.value.clamp(0.0, 1.0).toDouble()
                    : null,
                minHeight: 3,
              ),
          ],
        ),
      );
    });
  }
}

// ------------------------------------------------------------- 收藏夹详情页
class FavoriteFolderDetailView extends StatelessWidget {
  const FavoriteFolderDetailView({super.key, required this.folderName});

  final String folderName;

  @override
  Widget build(BuildContext context) {
    final userSvc = Get.find<UserService>();

    return Scaffold(
      appBar: AppBar(title: Text(folderName)),
      body: Obx(() {
        final list = userSvc.favorites[folderName] ?? <VideoItem>[];
        if (list.isEmpty) {
          return const Center(child: Text('该收藏夹内暂无视频，请在播放时点击【收藏】添加'));
        }
        PreloadService.instance.preloadList(list, isNewPage: true);

        return AdaptiveCardGrid(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          itemCount: list.length,
          itemBuilder: (context, index) {
            final video = list[index];
            return Dismissible(
              key: ValueKey('${folderName}_${video.id}'),
              direction: DismissDirection.endToStart,
              background: Container(
                color: context.cError,
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: 20),
                child: const Icon(Icons.delete, color: Colors.white),
              ),
              onDismissed: (_) {
                userSvc.removeVideoFromFolder(folderName, video.id);
                AppToast.show('已从 $folderName 移出');
              },
              child: BiliVideoCardV(
                video: video,
                onTap: () => AppNavigator.toPlayer(video),
              ),
            );
          },
        );
      }),
    );
  }
}

// ------------------------------------------------------------- 观看记录页面
class HistoryListView extends StatelessWidget {
  const HistoryListView({super.key});

  @override
  Widget build(BuildContext context) {
    final userSvc = Get.find<UserService>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('观看记录'),
        actions: [
          IconButton(
            tooltip: '清空历史',
            icon: const Icon(Icons.delete_outline),
            onPressed: () {
              userSvc.clearHistory();
              AppToast.show('观看记录已清除');
            },
          ),
        ],
      ),
      body: Obx(() {
        final list = userSvc.history;
        if (list.isEmpty) {
          return const Center(child: Text('暂无观看历史'));
        }

        return AdaptiveCardGrid(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          itemCount: list.length,
          itemBuilder: (context, index) {
            final item = list[index];
            final percent = (item.progressPercent * 100).toInt();
            return Dismissible(
              key: ValueKey('hist_${item.video.id}'),
              direction: DismissDirection.endToStart,
              background: Container(
                color: context.cError,
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: 20),
                child: const Icon(Icons.delete, color: Colors.white),
              ),
              onDismissed: (_) => userSvc.removeHistory(item.video.id),
              child: BiliVideoCardV(
                video: item.video.copyWith(
                  viewsStr: percent > 0 ? '看到 $percent%' : '刚开始观看',
                ),
                onTap: () => AppNavigator.toPlayer(item.video),
              ),
            );
          },
        );
      }),
    );
  }
}

// ------------------------------------------------------------- 稍后再看页面
class WatchLaterListView extends StatelessWidget {
  const WatchLaterListView({super.key});

  @override
  Widget build(BuildContext context) {
    final userSvc = Get.find<UserService>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('稍后再看'),
        actions: [
          IconButton(
            tooltip: '清空列表',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: () {
              userSvc.clearWatchLater();
              AppToast.show('稍后再看列表已清空');
            },
          ),
        ],
      ),
      body: Obx(() {
        final list = userSvc.watchLater;
        if (list.isEmpty) {
          return const Center(child: Text('暂无稍后再看视频'));
        }
        PreloadService.instance.preloadList(list, isNewPage: true);

        return AdaptiveCardGrid(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          itemCount: list.length,
          itemBuilder: (context, index) {
            final video = list[index];
            return Dismissible(
              key: ValueKey('wl_${video.id}'),
              direction: DismissDirection.endToStart,
              background: Container(
                color: context.cError,
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: 20),
                child: const Icon(Icons.delete, color: Colors.white),
              ),
              onDismissed: (_) => userSvc.removeFromWatchLater(video.id),
              child: BiliVideoCardV(
                video: video,
                onTap: () => AppNavigator.toPlayer(video),
              ),
            );
          },
        );
      }),
    );
  }
}

// ------------------------------------------------------------- 我的订阅页面
class SubscriptionsListView extends StatelessWidget {
  const SubscriptionsListView({super.key});

  @override
  Widget build(BuildContext context) {
    final userSvc = Get.find<UserService>();
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('我的订阅')),
      body: Obx(() {
        final list = userSvc.latestSubscriptions;
        if (list.isEmpty) {
          return const Center(child: Text('暂无关注的 UP 主，在视频页点击【关注】即可订阅'));
        }

        return ListView.separated(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: list.length,
          separatorBuilder: (_, _) =>
              const Divider(height: 1, indent: 14, endIndent: 14),
          itemBuilder: (context, index) {
            final author = list[index];
            return ListTile(
              leading: CircleAvatar(
                backgroundColor: theme.colorScheme.primaryContainer,
                child: Text(
                  author.isNotEmpty ? author[0].toUpperCase() : 'U',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
              title: Text(
                author,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: const Text('已关注 UP 主'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton(
                    onPressed: () => AppNavigator.toAuthor(author),
                    child: const Text('TA的作品'),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    icon: Icon(
                      Icons.remove_circle_outline,
                      color: context.cTextSub,
                    ),
                    tooltip: '取消关注',
                    onPressed: () => userSvc.toggleSubscription(author),
                  ),
                ],
              ),
            );
          },
        );
      }),
    );
  }
}

class _MoveDownloadFolderTile extends StatefulWidget {
  const _MoveDownloadFolderTile();

  @override
  State<_MoveDownloadFolderTile> createState() =>
      _MoveDownloadFolderTileState();
}

class _MoveDownloadFolderTileState extends State<_MoveDownloadFolderTile> {
  late Future<String?> _pathFuture;

  @override
  void initState() {
    super.initState();
    _pathFuture = StoragePaths.getCustomPath();
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.drive_file_move_outlined),
      title: const Text('移动下载文件夹'),
      subtitle: FutureBuilder<String?>(
        future: _pathFuture,
        builder: (context, snapshot) {
          final path = snapshot.data;
          return Text(
            path != null && path.isNotEmpty ? path : '系统默认目录',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12),
          );
        },
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        await DownloadDirMigrator.selectAndMigrate(
          context,
          onDone: () {
            if (!mounted) return;
            setState(() {
              _pathFuture = StoragePaths.getCustomPath();
            });
          },
        );
      },
    );
  }
}
