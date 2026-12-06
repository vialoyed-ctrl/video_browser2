/// Hanime1 专属移动端主框架视图。
library;

import 'package:flutter/material.dart';
import '../../../shared/widgets/sliding_sub_viewport.dart';
import 'package:get/get.dart';

import '../../../routes/app_navigator.dart';
import '../../../shared/widgets/source_switcher_pill.dart';
import '../../../widgets/app_drawer.dart';
import '../../../widgets/adaptive_site_navigation.dart';
import '../../../core/responsive_utils.dart';
import '../../root/root_controller.dart';
import '../hanime1_controller.dart';
import 'hanime1_home_tab.dart';
import 'hanime1_profile_tab.dart';
import 'hanime1_ranking_tab.dart';
import 'hanime1_subscriptions_tab.dart';

class Hanime1MainView extends StatelessWidget {
  const Hanime1MainView({
    super.key,
    required this.onSwitchTo91,
    this.embedded = false,
  });

  final VoidCallback onSwitchTo91;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final ctrl = Hanime1Controller.to;
    if (embedded) {
      return _LazyHanime1Tabs(ctrl: ctrl, onSwitchTo91: onSwitchTo91);
    }
    final theme = Theme.of(context);

    final destinations = const <NavigationDestination>[
      NavigationDestination(
        icon: Icon(Icons.home_outlined),
        selectedIcon: Icon(Icons.home_rounded),
        label: '主页',
      ),
      NavigationDestination(
        icon: Icon(Icons.ondemand_video_outlined),
        selectedIcon: Icon(Icons.ondemand_video_rounded),
        label: '本日排行',
      ),
      NavigationDestination(
        icon: Icon(Icons.video_library_outlined),
        selectedIcon: Icon(Icons.video_library_rounded),
        label: '订阅内容',
      ),
      NavigationDestination(
        icon: Icon(Icons.person_outline_rounded),
        selectedIcon: Icon(Icons.person_rounded),
        label: '我的 Hanime1',
      ),
    ];
    final isWide = ResponsiveLayout.isWideScreen(context);
    final scaffold = Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      drawer: const AppDrawer(),
          appBar: AppBar(
            toolbarHeight: 56,
            leading: Builder(
              builder: (ctx) => IconButton(
                tooltip: '打开功能与版面抽屉',
                icon: const Icon(Icons.menu_rounded),
                onPressed: () => Scaffold.of(ctx).openDrawer(),
              ),
            ),
            title: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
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
                    'H',
                    style: TextStyle(
                      // 徽标底是 colorScheme.primary，文字必须用 onPrimary ——
                      // 莫奈取色下 primary 可能是浅色，写死白色会看不清。
                      color: theme.colorScheme.onPrimary,
                      fontWeight: FontWeight.w900,
                      fontSize: 16,
                      height: 1.1,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'Hanime1',
                  style:
                      theme.appBarTheme.titleTextStyle ??
                      theme.textTheme.titleMedium,
                ),
              ],
            ),
            actions: <Widget>[
              IconButton(
                tooltip: '搜索视频',
                icon: const Icon(Icons.search_rounded),
                onPressed: () => AppNavigator.toSearch(),
              ),
              IconButton(
                tooltip: '新番預告',
                icon: const Icon(Icons.cast_rounded),
                onPressed: () => AppNavigator.toSearch(category: '新番預告'),
              ),
              IconButton(
                tooltip: '我的 Hanime1',
                icon: const Icon(Icons.account_circle_outlined),
                onPressed: () => ctrl.switchTab(3),
              ),
            ],
          ),
          body: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: Obx(() {
                  final rootCtrl = RootController.to;
                  return SourceSwitcherPill(
                    platforms: AppPlatform.values,
                    activePlatform: rootCtrl.platform.value,
                    onSelected: rootCtrl.switchTo,
                  );
                }),
              ),
              Expanded(
                child: _LazyHanime1Tabs(ctrl: ctrl, onSwitchTo91: onSwitchTo91),
              ),
            ],
          ),
          // 91 与 Hanime1 版面共用应用主题定义的 Material 3 导航样式。
          bottomNavigationBar: isWide
              ? null
              : Obx(
                  () => NavigationBar(
                    selectedIndex: ctrl.currentTabIndex.value,
                    onDestinationSelected: ctrl.switchTab,
                    destinations: destinations,
                  ),
                ),
        );
    return Obx(
      () => AdaptiveSiteNavigation(
        destinations: destinations,
        selectedIndex: ctrl.currentTabIndex.value,
        onSelected: ctrl.switchTab,
        child: scaffold,
      ),
    );
  }
}

/// 懒挂载 Hanime1 四个子 Tab，避免冷启动时一次性实例化全部未访问页面。
class _LazyHanime1Tabs extends StatefulWidget {
  const _LazyHanime1Tabs({required this.ctrl, required this.onSwitchTo91});

  final Hanime1Controller ctrl;
  final VoidCallback onSwitchTo91;

  @override
  State<_LazyHanime1Tabs> createState() => _LazyHanime1TabsState();
}

class _LazyHanime1TabsState extends State<_LazyHanime1Tabs> {
  final List<bool> _visited = <bool>[true, false, false, false];

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final currentIdx = widget.ctrl.currentTabIndex.value;
      if (currentIdx >= 0 && currentIdx < _visited.length) {
        _visited[currentIdx] = true;
      }
      return NestedSwipePageView(
        provideScopeToChildren: true,
        itemCount: 4,
        currentIndex: currentIdx.clamp(0, 3),
        onIndexChanged: widget.ctrl.switchTab,
        itemBuilder: (ctx, idx) => KeepAlivePage(
          child: switch (idx) {
            0 => const Hanime1HomeTab(),
            1 => const Hanime1RankingTab(),
            2 => const Hanime1SubscriptionsTab(),
            _ => Hanime1ProfileTab(onSwitchTo91: widget.onSwitchTo91),
          },
        ),
      );
    });
  }
}
