/// 导航外壳（Scheme 1）：统一固定 AppBar + 源切换胶囊 + 横向跟手 PageView + 底部/侧边导航栏。
library;

import 'package:flutter/material.dart';
import '../pornhub/views/pornhub_more_page.dart';
import '../../services/hanime1_auth_service.dart';
import '../hanime1/views/hanime1_web_login_view.dart';
import '../mine/mine_view.dart';
import '../../shared/widgets/elastic_capsule_bar.dart';
import 'package:get/get.dart';

import '../../core/app_theme.dart';
import '../../core/responsive_utils.dart';
import '../../data/sources/site91_source.dart';
import '../../data/sources/video_source.dart';
import '../../routes/app_navigator.dart';
import '../../services/smart_preload_service.dart';
import '../../shared/widgets/source_switcher_pill.dart';
import '../../widgets/app_drawer.dart';
import '../../widgets/domain_picker.dart';
import '../../widgets/log_viewer_dialog.dart';
import '../../widgets/site91md_domain_picker.dart';
import '../downloads/downloads_view.dart';
import '../hanime1/hanime1_controller.dart';
import '../home/home_controller.dart';
import '../pornhub/pornhub_controller.dart';
import '../taiav/taiav_controller.dart';
import 'continuous_pager.dart';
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

  Future<void> _openHanime1AccountMenu(BuildContext context) async {
    final auth = Hanime1AuthService.to;
    final ctrl = _hanime1Ctrl();
    if (!auth.isLoggedIn.value) {
      final ok = await Get.to<bool>(() => Hanime1WebLoginView(verifyPage: (html) => ctrl.loginFromBrowserAndRefresh(html)));
      if (ok == true) {
        await ctrl.loadUserProfile(force: true);
        ctrl.switchTab(3);
      }
      return;
    }
    final profile = ctrl.userProfile.value;
    final displayName = (profile?.displayName.isNotEmpty == true)
        ? profile!.displayName
        : (auth.username.value.isNotEmpty ? auth.username.value : "Hanime1 用戶");
    final subId = (profile?.subStatsIdText.isNotEmpty == true)
        ? profile!.subStatsIdText
        : (auth.userId.value.isNotEmpty ? "@ ${auth.userId.value}" : "");
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.person_rounded)),
              title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: subId.isNotEmpty ? Text(subId) : null,
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.video_library_outlined),
              title: const Text("我的 Hanime1"),
              onTap: () { Navigator.pop(ctx); ctrl.switchTab(3); },
            ),
            ListTile(
              leading: const Icon(Icons.swap_horiz_rounded),
              title: const Text("重新登入 / 切换账号"),
              onTap: () async {
                Navigator.pop(ctx);
                final ok = await Get.to<bool>(() => Hanime1WebLoginView(verifyPage: (html) => ctrl.loginFromBrowserAndRefresh(html)));
                if (ok == true) await ctrl.loadUserProfile(force: true);
              },
            ),
            ListTile(
              leading: const Icon(Icons.folder_special_outlined),
              title: const Text("本地我的（收藏与下载）"),
              onTap: () { Navigator.pop(ctx); Get.to<void>(() => const MineView()); },
            ),
            ListTile(
              leading: const Icon(Icons.logout_rounded, color: Colors.redAccent),
              title: const Text("退出登入 Hanime1", style: TextStyle(color: Colors.redAccent)),
              onTap: () async {
                Navigator.pop(ctx);
                await auth.logout();
                ctrl.userProfile.value = null;
                ctrl.userTabPages.clear();
              },
            ),
          ],
        ),
      ),
    );
  }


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
            child: ContinuousFeedHost(rootCtrl: rootCtrl),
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
    final scheme = Theme.of(context).colorScheme;
    final searchAction = IconButton(
      tooltip: '搜索视频',
      icon: const Icon(Icons.search_rounded),
      onPressed: () {
        if (platform == AppPlatform.taiav) {
          _taiavCtrl().search('');
        } else {
          AppNavigator.toSearch();
        }
      },
    );

    final userAction = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: IconButton(
        tooltip: '我的',
        onPressed: () {
          if (platform == AppPlatform.hanime1) {
            _openHanime1AccountMenu(context);
          } else if (platform == AppPlatform.pornHub) {
            _pornHubCtrl().switchTab(3);
          } else {
            Get.to<void>(() => const MineView());
          }
        },
        icon: CircleAvatar(
          radius: 14,
          backgroundColor: scheme.primaryContainer,
          child: Icon(
            Icons.person_rounded,
            size: 17,
            color: scheme.onPrimaryContainer,
          ),
        ),
      ),
    );

    final moreAction = PopupMenuButton<String>(
      tooltip: '更多',
      icon: const Icon(Icons.more_vert_rounded),
      onSelected: (value) {
        switch (value) {
          case 'downloads':
            Get.to<void>(() => const DownloadsView());
          case 'domain':
            if (platform == AppPlatform.site91md) {
              showSite91MdDomainPicker(context);
            } else {
              showDomainPicker(context);
            }
          case 'ph_cats':
            Get.to<void>(() => const PornHubMorePage(initialIndex: 0));
          case 'ph_lists':
            Get.to<void>(() => const PornHubMorePage(initialIndex: 1));
          case 'ph_stars':
            Get.to<void>(() => const PornHubMorePage(initialIndex: 2));
          case 'h1_preview':
            AppNavigator.toSearch(category: '新番預告');
          case 'taiav_random':
            Get.toNamed<void>('/random');
          case 'logs':
            LogViewerDialog.show(context);
        }
      },
      itemBuilder: (_) => <PopupMenuEntry<String>>[
        const PopupMenuItem(
          value: 'downloads',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.download_for_offline_outlined, size: 20),
            title: Text('下载管理'),
          ),
        ),
        if (platform == AppPlatform.site91 || platform == AppPlatform.site91md)
          const PopupMenuItem(
            value: 'domain',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.dns_outlined, size: 20),
              title: Text('切换线路/域名'),
            ),
          ),
        if (platform == AppPlatform.hanime1)
          const PopupMenuItem(
            value: 'h1_preview',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.upcoming_outlined, size: 20),
              title: Text('新番預告'),
            ),
          ),
        if (platform == AppPlatform.pornHub) ...const [
          PopupMenuItem(
            value: 'ph_cats',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.category_outlined, size: 20),
              title: Text('全部分类'),
            ),
          ),
          PopupMenuItem(
            value: 'ph_lists',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.playlist_play_rounded, size: 20),
              title: Text('热门片单'),
            ),
          ),
          PopupMenuItem(
            value: 'ph_stars',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.star_outline_rounded, size: 20),
              title: Text('人气明星'),
            ),
          ),
        ],
        if (platform == AppPlatform.taiav)
          const PopupMenuItem(
            value: 'taiav_random',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.casino_outlined, size: 20),
              title: Text('试试手气'),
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

    return <Widget>[searchAction, userAction, moreAction];
  }



  _PlatformNavConfig _resolveNavConfig(RootController rootCtrl) {
    return switch (rootCtrl.platform.value) {
      AppPlatform.site91 => _PlatformNavConfig(
        selectedIndex: rootCtrl.site91TabIndex.value.clamp(0, 1),
        onSelected: rootCtrl.switchSite91Tab,
        items: const [
          _NavTabItem(icon: Icons.explore_outlined, selectedIcon: Icons.explore_rounded, label: '浏览'),
          _NavTabItem(icon: Icons.subscriptions_outlined, selectedIcon: Icons.subscriptions_rounded, label: '动态'),
        ],
      ),
      AppPlatform.site91md => _PlatformNavConfig(
        selectedIndex: 0,
        onSelected: rootCtrl.switchSite91MdTab,
        items: const <_NavTabItem>[],
      ),
      AppPlatform.hanime1 => () {
        final ctrl = _hanime1Ctrl();
        return _PlatformNavConfig(
          selectedIndex: ctrl.currentTabIndex.value,
          onSelected: ctrl.switchTab,
          items: const [
            _NavTabItem(icon: Icons.home_outlined, selectedIcon: Icons.home_rounded, label: '主页'),
            _NavTabItem(icon: Icons.ondemand_video_outlined, selectedIcon: Icons.ondemand_video_rounded, label: '本日排行'),
            _NavTabItem(icon: Icons.video_library_outlined, selectedIcon: Icons.video_library_rounded, label: '订阅'),
            _NavTabItem(icon: Icons.person_outline_rounded, selectedIcon: Icons.person_rounded, label: '我的'),
          ],
        );
      }(),
      AppPlatform.pornHub => () {
        final ctrl = _pornHubCtrl();
        return _PlatformNavConfig(
          selectedIndex: ctrl.currentTabIndex.value,
          onSelected: ctrl.switchTab,
          items: const [
            _NavTabItem(icon: Icons.home_outlined, selectedIcon: Icons.home_rounded, label: '主页'),
            _NavTabItem(icon: Icons.category_outlined, selectedIcon: Icons.category_rounded, label: '分类'),
            _NavTabItem(icon: Icons.subscriptions_outlined, selectedIcon: Icons.subscriptions_rounded, label: '订阅'),
            _NavTabItem(icon: Icons.person_outline_rounded, selectedIcon: Icons.person_rounded, label: '我的'),
          ],
        );
      }(),
      AppPlatform.taiav => () {
        final ctrl = _taiavCtrl();
        return _PlatformNavConfig(
          selectedIndex: ctrl.currentTabIndex.value.clamp(0, 2),
          onSelected: ctrl.switchTab,
          items: const [
            _NavTabItem(icon: Icons.home_outlined, selectedIcon: Icons.home_rounded, label: '首页'),
            _NavTabItem(icon: Icons.local_fire_department_outlined, selectedIcon: Icons.local_fire_department_rounded, label: '热门'),
            _NavTabItem(icon: Icons.explore_outlined, selectedIcon: Icons.explore_rounded, label: '发现'),
          ],
        );
      }(),
    };
  }

  Widget _buildBottomNavigationBar(RootController rootCtrl) {
    final config = _resolveNavConfig(rootCtrl);
    if (config.items.isEmpty) return const SizedBox.shrink();
    final selected = config.selectedIndex.clamp(0, config.items.length - 1);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
        child: ElasticCapsuleBar(
          height: 60,
          isBottomBar: true,
          enableDrag: true,
          selectedIndex: selected,
          onSelected: config.onSelected,
          items: [
            for (final item in config.items)
              ElasticCapsuleItem(
                label: item.label,
                icon: item.icon,
                selectedIcon: item.selectedIcon,
              ),
          ],
        ),
      ),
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
