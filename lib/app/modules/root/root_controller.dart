/// 根视图控制器：管理底部 Tab 页签索引及 91 / Hanime1 / PornHub 三版面切换。
library;

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';

import '../../data/sources/video_source.dart';
import '../../services/preload_service.dart';
import '../../services/smart_preload_service.dart';
import '../../widgets/app_toast.dart';
import '../hanime1/hanime1_controller.dart';
import '../pornhub/pornhub_controller.dart';
import '../taiav/taiav_controller.dart';

/// 四个独立版面。
///
/// 统一列出可选版面，切换入口由 [RootController.switchTo] 管理。
/// `site91md`（91麻豆）与 `site91` 共用同一套「91 版面」（HomeView），
/// 区别只是数据源不同 —— 因此切换时要同步把 HomeController 的源换过去。
enum AppPlatform {
  site91('site91', '91 影视'),
  site91md('site91md', '91麻豆'),
  hanime1('hanime1', 'Hanime1'),
  pornHub('pornhub', 'PornHub'),
  taiav('taiav', 'TaiAV');

  const AppPlatform(this.id, this.label);

  final String id;
  final String label;
}

class RootController extends GetxController {
  static RootController get to => Get.find<RootController>();

  final RxInt currentIndex = 0.obs;
  final RxInt site91TabIndex = 0.obs;
  final RxInt site91mdTabIndex = 0.obs;

  /// 当前激活的版面。
  final Rx<AppPlatform> platform = AppPlatform.site91.obs;

  /// 兼容既有调用点（多处只判断「是不是 hanime1」）。
  final RxString activePlatform = 'site91'.obs;

  bool get isHanime => platform.value == AppPlatform.hanime1;
  bool get isHanime1 => isHanime;
  bool get isPornHub => platform.value == AppPlatform.pornHub;

  /// 是否为 91 影视版面。抽屉据此只在 91 下展示原来的频道菜单
  /// （PornHub 版面下那组菜单不再适用，改展示账号/登录块）。
  ///
  /// 注意：91麻豆是**独立版面**，`is91` 对它恒为 false —— 它有自己的菜单分支，
  /// 不会被误当成 91。
  bool get is91 => platform.value == AppPlatform.site91;

  /// 是否为 91麻豆版面。
  bool get is91md => platform.value == AppPlatform.site91md;

  /// 是否为 TaiAV 独立版面。
  bool get isTaiav => platform.value == AppPlatform.taiav;

  void switchSite91Tab(int index) {
    final safe = index.clamp(0, 2);
    site91TabIndex.value = safe;
    if (is91) currentIndex.value = safe;
    SmartPreloadService.instance.onContextChanged(AppPlatform.site91, safe);
  }

  void switchSite91MdTab(int index) {
    final safe = index.clamp(0, 1);
    site91mdTabIndex.value = safe;
    if (is91md) currentIndex.value = safe;
    SmartPreloadService.instance.onContextChanged(AppPlatform.site91md, safe);
  }

  void switchTab(int index) {
    if (is91) {
      switchSite91Tab(index);
    } else if (is91md) {
      switchSite91MdTab(index);
    } else {
      if (index < 0 || index > 1) return;
      currentIndex.value = index;
      SmartPreloadService.instance.onContextChanged(platform.value, index);
    }
  }

  int _activeTabFor(AppPlatform target) {
    return switch (target) {
      AppPlatform.site91 => site91TabIndex.value.clamp(0, 2),
      AppPlatform.site91md => site91mdTabIndex.value.clamp(0, 1),
      AppPlatform.hanime1 => Get.isRegistered<Hanime1Controller>()
          ? Get.find<Hanime1Controller>().currentTabIndex.value
          : 0,
      AppPlatform.pornHub => Get.isRegistered<PornHubController>()
          ? Get.find<PornHubController>().currentTabIndex.value
          : 0,
      AppPlatform.taiav => Get.isRegistered<TaiavController>()
          ? Get.find<TaiavController>().currentTabIndex.value
          : 0,
    };
  }

  /// 切到指定版面。所有版面切换都走这一个入口，避免各写一套造成状态不同步。
  late final PageController pageController = PageController(
    initialPage: platform.value.index,
  );
  bool _isAnimating = false;

  @override
  void onClose() {
    pageController.dispose();
    super.onClose();
  }

  void onPageChanged(int idx) {
    if (_isAnimating) return;
    if (idx < 0 || idx >= AppPlatform.values.length) return;
    switchTo(AppPlatform.values[idx], fromSwipe: true);
  }

  void switchTo(AppPlatform target, {bool fromSwipe = false}) {
    if (target == platform.value) return;
    final source = SourceRegistry.byId(target.id);
    if (source == null) {
      AppToast.show('未注册内容源：${target.id}');
      return;
    }
    final previousIndex = platform.value.index;
    platform.value = target;
    activePlatform.value = target.id;
    SourceRegistry.setActiveSource(source);
    Get.replace<VideoSource>(source);
    PreloadService.instance.cancelBackgroundResolves();
    if (target == AppPlatform.site91) {
      currentIndex.value = site91TabIndex.value;
    } else if (target == AppPlatform.site91md) {
      currentIndex.value = site91mdTabIndex.value;
    }

    // site91 与 site91md 现在各自拥有独立的 tagged HomeController，无需在此切换源。

    if (!fromSwipe &&
        pageController.hasClients &&
        pageController.positions.length == 1) {
      if ((target.index - previousIndex).abs() > 1) {
        _isAnimating = true;
        pageController.jumpToPage(target.index);
        _isAnimating = false;
      } else {
        _isAnimating = true;
        SmartPreloadService.instance.setPaused(true, 'swipe');
        pageController
            .animateToPage(
              target.index,
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
              _isAnimating = false;
              SmartPreloadService.instance.setPaused(false, 'swipe');
            });
      }
    }

    SmartPreloadService.instance.onContextChanged(
      target,
      _activeTabFor(target),
    );
  }

  /// 切回 91 影视版面
  void switchTo91() => switchTo(AppPlatform.site91);
}
