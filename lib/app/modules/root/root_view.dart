/// 导航外壳（Scheme 1）：统一固定 AppBar + 源切换胶囊 + 横向跟手 PageView + 底部/侧边导航栏。
library;

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/app_theme.dart';
import '../../core/responsive_utils.dart';
import '../../data/sources/site91_source.dart';
import '../../data/sources/site91md_source.dart';
import '../../data/sources/video_source.dart';
import '../../routes/app_navigator.dart';
import '../../services/download_service.dart';
import '../../services/smart_preload_service.dart';
import '../../shared/widgets/source_switcher_pill.dart';
import '../../widgets/app_drawer.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/domain_picker.dart';
import '../../widgets/log_viewer_dialog.dart';
import '../../widgets/site91md_domain_picker.dart';
import '../downloads/downloads_view.dart';
import '../feed/feed_view.dart';
import '../hanime1/hanime1_controller.dart';
import '../hanime1/views/hanime1_main_view.dart';
import '../home/home_controller.dart';
import '../home/home_view.dart';
import '../mine/mine_view.dart';
import '../pornhub/pornhub_controller.dart';
import '../pornhub/views/pornhub_main_view.dart';
import '../taiav/taiav_controller.dart';
import '../taiav/views/taiav_main_view.dart';
import 'root_controller.dart';

class RootView extends StatefulWidget {
  const RootView({super.key});

  @override
  State<RootView> createState() => _RootViewState();
}

class _RootViewState extends State<RootView> {
  /// 内容域名是否已就绪。
  bool _domainReady = false;
  final GlobalKey _contentKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _prepareDomain());
  }

  /// 恢复上次选择的域名；从未选过则强制引导用户选一个。
  ///
  /// 只有 91（91porny）需要首次显式选择域名（无默认），因此这里仍写死 [Site91Source]。
  /// 91麻豆 主站固定，恢复时会自动回退主站，不在此处弹窗打断。
  void _markDomainReady() {
    if (!mounted) return;
    setState(() => _domainReady = true);
    if (Get.isRegistered<RootController>()) {
      final rootCtrl = RootController.to;
      SmartPreloadService.instance.scheduleColdStart(
        rootCtrl.platform.value,
        rootCtrl.currentIndex.value,
      );
    }
  }

  Future<void> _prepareDomain() async {
    final source = SourceRegistry.byId('site91');
    if (source is! Site91Source) {
      _markDomainReady();
      return;
    }
    if (await source.restoreSelectedDomain()) {
      _markDomainReady();
      return;
    }
    if (!mounted) return;
    await showDomainPicker(context, force: true);
    _markDomainReady();
  }

  HomeController? _homeCtrl(String tag) =>
      Get.isRegistered<HomeController>(tag: tag)
          ? Get.find<HomeController>(tag: tag)
          : null;

  Hanime1Controller _hanime1Ctrl() => Hanime1Controller.to;

  PornHubController _pornHubCtrl() => PornHubController.to;

  TaiavController _taiavCtrl() => Get.isRegistered<TaiavController>()
      ? TaiavController.to
      : Get.put(TaiavController(), permanent: true);

  @override
  Widget build(BuildContext context) {
    if (!_domainReady) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final rootCtrl = Get.find<RootController>();
    final isWide = ResponsiveLayout.isWideScreen(context);

    final contentColumn = Column(
      key: _contentKey,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Obx(
            () => SourceSwitcherPill(
              platforms: AppPlatform.values,
              activePlatform: rootCtrl.platform.value,
              pageController: rootCtrl.pageController,
              onSelected: rootCtrl.switchTo,
            ),
          ),
        ),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification is ScrollStartNotification) {
                SmartPreloadService.instance.notifyScrollStart();
              } else if (notification is ScrollEndNotification) {
                SmartPreloadService.instance.notifyScrollEnd();
              }
              return false;
            },
            child: PageView.builder(
              controller: rootCtrl.pageController,
              physics: const ClampingScrollPhysics(),
              itemCount: AppPlatform.values.length,
              onPageChanged: rootCtrl.onPageChanged,
              itemBuilder: (ctx, idx) => _KeepAlivePage(
                child: _buildPlatformPage(AppPlatform.values[idx], rootCtrl),
              ),
            ),
          ),
        ),
      ],
    );

    return Scaffold(
      drawer: const AppDrawer(),
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(56),
        child: Obx(() => _buildAppBar(context, rootCtrl)),
      ),
      body: isWide
          ? Row(
              children: [
                Obx(() => _buildNavigationRail(context, rootCtrl)),
                VerticalDivider(
                  thickness: 0.8,
                  width: 0.8,
                  color: context.cCardBorder,
                ),
                Expanded(child: contentColumn),
              ],
            )
          : contentColumn,
      bottomNavigationBar: isWide
          ? null
          : Obx(() => _buildBottomNavigationBar(rootCtrl)),
    );
  }

  Widget _buildPlatformPage(AppPlatform slot, RootController rootCtrl) {
    return switch (slot) {
      AppPlatform.site91 => Obx(
        () => IndexedStack(
          index: rootCtrl.currentIndex.value.clamp(0, 2),
          children: const [
            HomeView(controllerTag: 'site91', embedded: true),
            FeedView(),
            MineView(),
          ],
        ),
      ),
      AppPlatform.site91md => Obx(
        () => IndexedStack(
          index: rootCtrl.currentIndex.value.clamp(0, 1),
          children: const [
            HomeView(controllerTag: 'site91md', embedded: true),
            MineView(),
          ],
        ),
      ),
      AppPlatform.hanime1 => Hanime1MainView(
        onSwitchTo91: rootCtrl.switchTo91,
        embedded: true,
      ),
      AppPlatform.pornHub => const PornHubMainView(embedded: true),
      AppPlatform.taiav => const TaiavMainView(embedded: true),
    };
  }

  PreferredSizeWidget _buildAppBar(
    BuildContext context,
    RootController rootCtrl,
  ) {
    final theme = Theme.of(context);
    final platform = rootCtrl.platform.value;

    final (badgeText, badgeColors, badgeFg) = switch (platform) {
      AppPlatform.site91 => (
        '91',
        [theme.colorScheme.primary, theme.colorScheme.tertiary],
        theme.colorScheme.onPrimary,
      ),
      AppPlatform.site91md => (
        'MD',
        [theme.colorScheme.primary, theme.colorScheme.tertiary],
        theme.colorScheme.onPrimary,
      ),
      AppPlatform.hanime1 => (
        'H',
        const [Color(0xFFE53935), Color(0xFFFF4081)],
        Colors.white,
      ),
      AppPlatform.pornHub => (
        'P',
        const [Color(0xFFFF9000), Color(0xFFFFB300)],
        Colors.black,
      ),
      AppPlatform.taiav => (
        'T',
        const [Color(0xFF00BFA5), Color(0xFF00ACC1)],
        Colors.white,
      ),
    };

    return AppBar(
      toolbarHeight: 56,
      leading: Builder(
        builder: (ctx) => IconButton(
          tooltip: '打开侧边栏菜单',
          icon: const Icon(Icons.menu_rounded),
          onPressed: () => Scaffold.of(ctx).openDrawer(),
        ),
      ),
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: badgeColors),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              badgeText,
              style: TextStyle(
                color: badgeFg,
                fontWeight: FontWeight.w900,
                fontSize: 16,
                height: 1.1,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(child: _buildAppBarTitle(theme, platform, rootCtrl)),
        ],
      ),
      actions: _buildAppBarActions(context, platform),
    );
  }

  Widget _buildAppBarTitle(
    ThemeData theme,
    AppPlatform platform,
    RootController rootCtrl,
  ) {
    final style =
        theme.appBarTheme.titleTextStyle ?? theme.textTheme.titleMedium;
    if (platform == AppPlatform.site91 || platform == AppPlatform.site91md) {
      return Obx(() {
        final active = rootCtrl.platform.value;
        final ctrl = _homeCtrl(active.id);
        final label = ctrl == null
            ? active.label
            : (active == AppPlatform.site91md
                ? ctrl.currentTitle
                : ctrl.sourceName);
        return Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
      });
    }
    return Text(
      platform.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }

  List<Widget> _buildAppBarActions(BuildContext context, AppPlatform platform) {
    final searchAction = IconButton(
      tooltip: '搜索视频',
      icon: const Icon(Icons.search_rounded),
      onPressed: () => AppNavigator.toSearch(),
    );

    return switch (platform) {
      AppPlatform.site91 || AppPlatform.site91md => [
        searchAction,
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
        _build91MoreMenu(context, platform),
      ],
      AppPlatform.hanime1 => [
        searchAction,
        IconButton(
          tooltip: '投屏',
          icon: const Icon(Icons.cast_rounded),
          onPressed: () => AppToast.show('请在视频播放页使用投屏'),
        ),
        IconButton(
          tooltip: '我的 Hanime1',
          icon: const Icon(Icons.account_circle_outlined),
          onPressed: () => _hanime1Ctrl().switchTab(3),
        ),
      ],
      AppPlatform.pornHub => [
        searchAction,
        PopupMenuButton<String>(
          tooltip: '更多操作',
          icon: const Icon(Icons.more_vert_rounded),
          onSelected: (value) {
            switch (value) {
              case 'downloads':
                Get.to<void>(() => const DownloadsView());
              case 'logs':
                LogViewerDialog.show(context);
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(
              value: 'downloads',
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.download_for_offline_outlined, size: 20),
                title: Text('下载管理'),
              ),
            ),
            PopupMenuItem(
              value: 'logs',
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.terminal_rounded, size: 20),
                title: Text('运行日志'),
              ),
            ),
          ],
        ),
      ],
      AppPlatform.taiav => [
        searchAction,
        IconButton(
          tooltip: '随机推荐',
          icon: const Icon(Icons.casino_outlined),
          onPressed: () => Get.toNamed<void>('/random'),
        ),
        IconButton(
          tooltip: '我的',
          icon: const Icon(Icons.account_circle_outlined),
          onPressed: () => _taiavCtrl().switchTab(2),
        ),
      ],
    };
  }

  Widget _build91MoreMenu(BuildContext context, AppPlatform platform) {
    final homeCtrl = _homeCtrl(platform.id);
    final source = homeCtrl?.source ?? SourceRegistry.byId(platform.id);
    final hasDomainPicker =
        source is Site91Source || source is Site91MdSource;

    return PopupMenuButton<String>(
      tooltip: '更多操作',
      icon: const Icon(Icons.more_vert_rounded),
      onSelected: (value) async {
        switch (value) {
          case 'refresh':
            homeCtrl?.loadFirstPage();
          case 'domain':
            if (source is Site91Source) {
              await showDomainPicker(context);
              if (mounted) homeCtrl?.loadFirstPage();
            } else if (source is Site91MdSource) {
              await showSite91MdDomainPicker(context);
              if (mounted) homeCtrl?.loadFirstPage();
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
  }

  _PlatformNavConfig _resolveNavConfig(RootController rootCtrl) {
    return switch (rootCtrl.platform.value) {
      AppPlatform.site91 => _PlatformNavConfig(
        selectedIndex: rootCtrl.currentIndex.value,
        onSelected: rootCtrl.switchTab,
        items: const [
          _NavTabItem(
            icon: Icons.video_library_outlined,
            selectedIcon: Icons.video_library,
            label: '浏览',
          ),
          _NavTabItem(
            icon: Icons.dynamic_feed_outlined,
            selectedIcon: Icons.dynamic_feed,
            label: '动态',
          ),
          _NavTabItem(
            icon: Icons.person_outline,
            selectedIcon: Icons.person,
            label: '我的',
          ),
        ],
      ),
      AppPlatform.site91md => _PlatformNavConfig(
        selectedIndex: rootCtrl.currentIndex.value,
        onSelected: rootCtrl.switchTab,
        items: const [
          _NavTabItem(
            icon: Icons.video_library_outlined,
            selectedIcon: Icons.video_library,
            label: '浏览',
          ),
          _NavTabItem(
            icon: Icons.person_outline,
            selectedIcon: Icons.person,
            label: '我的',
          ),
        ],
      ),
      AppPlatform.hanime1 => () {
        final ctrl = _hanime1Ctrl();
        return _PlatformNavConfig(
          selectedIndex: ctrl.currentTabIndex.value,
          onSelected: ctrl.switchTab,
          items: const [
            _NavTabItem(
              icon: Icons.home_outlined,
              selectedIcon: Icons.home_rounded,
              label: '主页',
            ),
            _NavTabItem(
              icon: Icons.local_fire_department_outlined,
              selectedIcon: Icons.local_fire_department_rounded,
              label: '本日排行',
            ),
            _NavTabItem(
              icon: Icons.subscriptions_outlined,
              selectedIcon: Icons.subscriptions_rounded,
              label: '订阅',
            ),
            _NavTabItem(
              icon: Icons.person_outline_rounded,
              selectedIcon: Icons.person_rounded,
              label: '我的',
            ),
          ],
        );
      }(),
      AppPlatform.pornHub => () {
        final ctrl = _pornHubCtrl();
        return _PlatformNavConfig(
          selectedIndex: ctrl.currentTabIndex.value,
          onSelected: ctrl.switchTab,
          items: const [
            _NavTabItem(
              icon: Icons.home_outlined,
              selectedIcon: Icons.home_rounded,
              label: '主页',
            ),
            _NavTabItem(
              icon: Icons.category_outlined,
              selectedIcon: Icons.category_rounded,
              label: '分类',
            ),
            _NavTabItem(
              icon: Icons.subscriptions_outlined,
              selectedIcon: Icons.subscriptions_rounded,
              label: '订阅',
            ),
            _NavTabItem(
              icon: Icons.person_outline_rounded,
              selectedIcon: Icons.person_rounded,
              label: '我的',
            ),
          ],
        );
      }(),
      AppPlatform.taiav => () {
        final ctrl = _taiavCtrl();
        return _PlatformNavConfig(
          selectedIndex: ctrl.currentTabIndex.value,
          onSelected: ctrl.switchTab,
          items: const [
            _NavTabItem(
              icon: Icons.home_outlined,
              selectedIcon: Icons.home_rounded,
              label: '首页',
            ),
            _NavTabItem(
              icon: Icons.local_fire_department_outlined,
              selectedIcon: Icons.local_fire_department_rounded,
              label: '热门',
            ),
            _NavTabItem(
              icon: Icons.explore_outlined,
              selectedIcon: Icons.explore_rounded,
              label: '发现',
            ),
            _NavTabItem(
              icon: Icons.person_outline_rounded,
              selectedIcon: Icons.person_rounded,
              label: '我的',
            ),
          ],
        );
      }(),
    };
  }

  Widget _buildBottomNavigationBar(RootController rootCtrl) {
    final config = _resolveNavConfig(rootCtrl);
    final selected = config.selectedIndex.clamp(0, config.items.length - 1);

    return NavigationBar(
      selectedIndex: selected,
      onDestinationSelected: config.onSelected,
      destinations: [
        for (final item in config.items)
          NavigationDestination(
            icon: Icon(item.icon),
            selectedIcon: Icon(item.selectedIcon),
            label: item.label,
          ),
      ],
    );
  }

  Widget _buildNavigationRail(BuildContext context, RootController rootCtrl) {
    final config = _resolveNavConfig(rootCtrl);
    final selected = config.selectedIndex.clamp(0, config.items.length - 1);

    return NavigationRail(
      selectedIndex: selected,
      onDestinationSelected: config.onSelected,
      labelType: NavigationRailLabelType.all,
      minWidth: 72,
      leading: Padding(
        padding: const EdgeInsets.fromLTRB(0, 16, 0, 16),
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.md),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Theme.of(context).colorScheme.primary,
                Theme.of(context).colorScheme.tertiary,
              ],
            ),
          ),
          child: Icon(
            Icons.play_arrow_rounded,
            color: Theme.of(context).colorScheme.onPrimary,
            size: 24,
          ),
        ),
      ),
      destinations: [
        for (final item in config.items)
          NavigationRailDestination(
            icon: Icon(item.icon),
            selectedIcon: Icon(item.selectedIcon),
            label: Text(item.label),
          ),
      ],
    );
  }
}

class _NavTabItem {
  const _NavTabItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

class _PlatformNavConfig {
  const _PlatformNavConfig({
    required this.selectedIndex,
    required this.onSelected,
    required this.items,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final List<_NavTabItem> items;
}

class _KeepAlivePage extends StatefulWidget {
  const _KeepAlivePage({required this.child});

  final Widget child;

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
