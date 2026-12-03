/// TaiAV 独立版面主视图：首页 / 热门 / 发现 / 我的 四标签 Material 3 壳层。
library;

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../core/responsive_utils.dart';
import '../../../shared/widgets/source_switcher_pill.dart';
import '../../../widgets/adaptive_site_navigation.dart';
import '../../../widgets/app_drawer.dart';
import '../../mine/mine_view.dart';
import '../../root/root_controller.dart';
import '../taiav_controller.dart';
import 'taiav_subpages.dart';

class TaiavMainView extends StatefulWidget {
  const TaiavMainView({super.key, this.embedded = false});

  final bool embedded;

  @override
  State<TaiavMainView> createState() => _TaiavMainViewState();
}

class _TaiavMainViewState extends State<TaiavMainView> {
  late final TaiavController _ctrl;

  static const List<NavigationDestination> _destinations =
      <NavigationDestination>[
        NavigationDestination(
          icon: Icon(Icons.home_outlined),
          selectedIcon: Icon(Icons.home_rounded),
          label: '首页',
        ),
        NavigationDestination(
          icon: Icon(Icons.local_fire_department_outlined),
          selectedIcon: Icon(Icons.local_fire_department_rounded),
          label: '热门',
        ),
        NavigationDestination(
          icon: Icon(Icons.explore_outlined),
          selectedIcon: Icon(Icons.explore_rounded),
          label: '发现',
        ),
        NavigationDestination(
          icon: Icon(Icons.person_outline_rounded),
          selectedIcon: Icon(Icons.person_rounded),
          label: '我的',
        ),
      ];

  @override
  void initState() {
    super.initState();
    _ctrl = Get.isRegistered<TaiavController>()
        ? Get.find<TaiavController>()
        : Get.put<TaiavController>(TaiavController(), permanent: true);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      return Obx(() {
        final currentIdx = _ctrl.currentTabIndex.value;
        return IndexedStack(
          index: currentIdx,
          children: const <Widget>[
            TaiavHomeTab(),
            TaiavHotTab(),
            TaiavDiscoverTab(),
            MineView(),
          ],
        );
      });
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isWide = ResponsiveLayout.isWideScreen(context);
    final hasRootCtrl = Get.isRegistered<RootController>();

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
                  colors: <Color>[scheme.primary, scheme.tertiary],
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'T',
                style: TextStyle(
                  color: scheme.onPrimary,
                  fontWeight: FontWeight.w900,
                  fontSize: 16,
                  height: 1.1,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              'TaiAV',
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
            onPressed: () => _ctrl.search(''),
          ),
          IconButton(
            tooltip: '试试手气',
            icon: const Icon(Icons.casino_outlined),
            onPressed: () => Get.to<void>(
              () => TaiavFeedListPage(
                title: '试试手气',
                path: '/random',
                isRandom: true,
                source: _ctrl.source,
              ),
            ),
          ),
          IconButton(
            tooltip: '我的',
            icon: const Icon(Icons.account_circle_outlined),
            onPressed: () => _ctrl.switchTab(3),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (hasRootCtrl)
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
            child: Obx(
              () => IndexedStack(
                index: _ctrl.currentTabIndex.value,
                children: const <Widget>[
                  TaiavHomeTab(),
                  TaiavHotTab(),
                  TaiavDiscoverTab(),
                  MineView(),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: isWide
          ? null
          : Obx(
              () => NavigationBar(
                selectedIndex: _ctrl.currentTabIndex.value,
                onDestinationSelected: _ctrl.switchTab,
                destinations: _destinations,
              ),
            ),
    );
    if (!isWide) return scaffold;
    return Obx(
      () => AdaptiveSiteNavigation(
        destinations: _destinations,
        selectedIndex: _ctrl.currentTabIndex.value,
        onSelected: _ctrl.switchTab,
        child: scaffold,
      ),
    );
  }
}
