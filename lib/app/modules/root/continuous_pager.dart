import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/app_theme.dart';
import '../../core/responsive_utils.dart';
import '../../shared/widgets/shimmer_skeleton.dart';
import '../../data/models/video_item.dart';
import '../../data/sources/hanime1_source.dart';
import '../../data/sources/pornhub_source.dart';
import '../../data/sources/video_source.dart';
import '../../services/download_service.dart';
import '../../services/hanime1_auth_service.dart';
import '../../widgets/app_toast.dart';
import '../feed/feed_controller.dart';
import '../feed/feed_view.dart';
import '../hanime1/hanime1_controller.dart';
import '../hanime1/views/hanime1_home_tab.dart';
import '../hanime1/views/hanime1_profile_tab.dart';
import '../hanime1/views/hanime1_ranking_tab.dart';
import '../hanime1/views/hanime1_subscriptions_tab.dart';
import '../home/home_controller.dart';
import '../home/home_feed.dart';
import '../home/site91md_category_bar.dart';
import '../pornhub/pornhub_controller.dart';
import '../pornhub/views/pornhub_mine_tab.dart';
import '../pornhub/views/pornhub_subscriptions_tab.dart';
import '../pornhub/views/pornhub_video_list_tab.dart';
import '../taiav/taiav_controller.dart';
import '../taiav/views/taiav_subpages.dart';
import 'root_controller.dart';

class ContinuousSlot {
  const ContinuousSlot({required this.id, required this.platform, required this.tabIndex, this.subGroup, this.subKey});
  final String id;
  final AppPlatform platform;
  final int tabIndex;
  final String? subGroup;
  final String? subKey;
}

class ContinuousFeedHost extends StatefulWidget {
  const ContinuousFeedHost({super.key, required this.rootCtrl});
  final RootController rootCtrl;
  @override
  State<ContinuousFeedHost> createState() => _ContinuousFeedHostState();
}

class _ContinuousFeedHostState extends State<ContinuousFeedHost> {
  late final PageController _pageCtrl = PageController(initialPage: 0);
  bool _syncingFromPage = false;
  String? _lastSlotId;
  String? _lastSubGroup;
  int _lastSlotCount = 0;
  final RxString _activeSlotId = 'site91:0'.obs;

  final ScrollController _phCreatorScroll = ScrollController();
  final Map<String, GlobalKey> _phChipKeys = <String, GlobalKey>{};
  bool _phExpanded = false;
  final ScrollController _feedAuthorScroll = ScrollController();
  final Map<String, GlobalKey> _feedAuthorKeys = <String, GlobalKey>{};
  final ScrollController _h1CreatorScroll = ScrollController();
  final Map<String, GlobalKey> _h1CreatorKeys = <String, GlobalKey>{};
  final ScrollController _h1ProfileTabScroll = ScrollController();
  final Map<int, GlobalKey> _h1ProfileTabKeys = <int, GlobalKey>{};

  RootController get _root => widget.rootCtrl;
  Hanime1Controller get _h1 => Get.isRegistered<Hanime1Controller>() ? Hanime1Controller.to : Get.put(Hanime1Controller(SourceRegistry.byId('hanime1')! as Hanime1Source), permanent: true);
  PornHubController get _ph => Get.isRegistered<PornHubController>() ? PornHubController.to : Get.put(PornHubController(SourceRegistry.byId('pornhub')! as PornHubSource), permanent: true);
  TaiavController get _taiav => Get.isRegistered<TaiavController>() ? TaiavController.to : Get.put(TaiavController(), permanent: true);
  FeedController get _feed => Get.isRegistered<FeedController>() ? Get.find<FeedController>() : Get.put(FeedController());
  HomeController? get _mdHome => Get.isRegistered<HomeController>(tag: 'site91md') ? Get.find<HomeController>(tag: 'site91md') : null;

  @override
  void dispose() {
    _pageCtrl.dispose();
    _phCreatorScroll.dispose();
    _feedAuthorScroll.dispose();
    _h1CreatorScroll.dispose();
    _h1ProfileTabScroll.dispose();
    super.dispose();
  }

  List<ContinuousSlot> _buildSlots() {
    final slots = <ContinuousSlot>[
      const ContinuousSlot(id: 'site91:0', platform: AppPlatform.site91, tabIndex: 0),
      const ContinuousSlot(id: 'site91:1:ALL', platform: AppPlatform.site91, tabIndex: 1, subGroup: 'site91_feed', subKey: 'ALL'),
      for (final a in _feed.subscriptions)
        ContinuousSlot(id: 'site91:1:$a', platform: AppPlatform.site91, tabIndex: 1, subGroup: 'site91_feed', subKey: a),
      const ContinuousSlot(id: 'site91md:0:__home__', platform: AppPlatform.site91md, tabIndex: 0, subGroup: 'site91md_cat', subKey: '__home__'),
      if (_mdHome != null)
        for (final c in _mdHome!.site91mdCategories)
          ContinuousSlot(id: 'site91md:0:${c.id}', platform: AppPlatform.site91md, tabIndex: 0, subGroup: 'site91md_cat', subKey: c.id),
      const ContinuousSlot(id: 'hanime1:0', platform: AppPlatform.hanime1, tabIndex: 0),
      for (var i = 0; i < _h1.rankingTabs.length; i++)
        ContinuousSlot(id: 'hanime1:1:$i', platform: AppPlatform.hanime1, tabIndex: 1, subGroup: 'hanime1_rank', subKey: '$i'),
    ];
    final h1Creators = _h1.subData.value?.creators ?? const [];
    if (h1Creators.isEmpty) {
      slots.add(const ContinuousSlot(id: 'hanime1:2:__all__', platform: AppPlatform.hanime1, tabIndex: 2, subGroup: 'hanime1_sub', subKey: '__all__'));
    } else {
      for (final c in h1Creators) {
        final k = c.name == '全部' ? '__all__' : c.name;
        slots.add(ContinuousSlot(id: 'hanime1:2:$k', platform: AppPlatform.hanime1, tabIndex: 2, subGroup: 'hanime1_sub', subKey: k));
      }
    }
    if (Hanime1AuthService.to.isLoggedIn.value) {
      for (var i = 0; i < Hanime1Controller.profileTabLabels.length; i++) {
        slots.add(ContinuousSlot(id: 'hanime1:3:$i', platform: AppPlatform.hanime1, tabIndex: 3, subGroup: 'hanime1_mine', subKey: '$i'));
      }
    } else {
      slots.add(const ContinuousSlot(id: 'hanime1:3:0', platform: AppPlatform.hanime1, tabIndex: 3));
    }
    slots.addAll([
      const ContinuousSlot(id: 'pornhub:0', platform: AppPlatform.pornHub, tabIndex: 0),
      for (final cat in PornHubController.sortCategories)
        ContinuousSlot(id: 'pornhub:1:${cat.path}', platform: AppPlatform.pornHub, tabIndex: 1, subGroup: 'pornhub_sort', subKey: cat.path),
      const ContinuousSlot(id: 'pornhub:2:${PornHubController.allSubs}', platform: AppPlatform.pornHub, tabIndex: 2, subGroup: 'pornhub_sub', subKey: PornHubController.allSubs),
      for (final s in _ph.subscriptions)
        ContinuousSlot(id: 'pornhub:2:${s.path}', platform: AppPlatform.pornHub, tabIndex: 2, subGroup: 'pornhub_sub', subKey: s.path),
      if (_ph.isLoggedIn) ...[
        const ContinuousSlot(id: 'pornhub:3:my_videos', platform: AppPlatform.pornHub, tabIndex: 3, subGroup: 'pornhub_mine', subKey: 'my_videos'),
        if (_ph.publicPlaylists.isEmpty)
          const ContinuousSlot(id: 'pornhub:3:pub___empty__', platform: AppPlatform.pornHub, tabIndex: 3, subGroup: 'pornhub_mine', subKey: 'pub___empty__')
        else
          for (final pl in _ph.publicPlaylists)
            ContinuousSlot(id: 'pornhub:3:pub_${pl.id}', platform: AppPlatform.pornHub, tabIndex: 3, subGroup: 'pornhub_mine', subKey: 'pub_${pl.id}'),
        if (_ph.myPlaylists.isEmpty)
          const ContinuousSlot(id: 'pornhub:3:sav___empty__', platform: AppPlatform.pornHub, tabIndex: 3, subGroup: 'pornhub_mine', subKey: 'sav___empty__')
        else
          for (final pl in _ph.myPlaylists)
            ContinuousSlot(id: 'pornhub:3:sav_${pl.id}', platform: AppPlatform.pornHub, tabIndex: 3, subGroup: 'pornhub_mine', subKey: 'sav_${pl.id}'),
        const ContinuousSlot(id: 'pornhub:3:history', platform: AppPlatform.pornHub, tabIndex: 3, subGroup: 'pornhub_mine', subKey: 'history'),
      ] else
        const ContinuousSlot(id: 'pornhub:3:login', platform: AppPlatform.pornHub, tabIndex: 3),
      const ContinuousSlot(id: 'taiav:0', platform: AppPlatform.taiav, tabIndex: 0),
      for (final p in const ['week', 'month', 'year'])
        ContinuousSlot(id: 'taiav:1:$p', platform: AppPlatform.taiav, tabIndex: 1, subGroup: 'taiav_hot', subKey: p),
      const ContinuousSlot(id: 'taiav:2', platform: AppPlatform.taiav, tabIndex: 2),
    ]);
    return slots;
  }

  String _resolveTargetSlotId() {
    switch (_root.platform.value) {
      case AppPlatform.site91:
        return _root.site91TabIndex.value == 1 ? 'site91:1:${_feed.selectedAuthor.value}' : 'site91:0';
      case AppPlatform.site91md:
        final m = _mdHome;
        if (m != null && m.currentChannel.value != ChannelType.home && m.currentCategory.value != null) {
          return 'site91md:0:${m.currentCategory.value!.id}';
        }
        return 'site91md:0:__home__';
      case AppPlatform.hanime1:
        final t = _h1.currentTabIndex.value;
        if (t == 1) return 'hanime1:1:${_h1.currentRankTabIndex.value}';
        if (t == 2) {
          final s = _h1.selectedCreator.value;
          return 'hanime1:2:${(s == null || s.isEmpty) ? '__all__' : s}';
        }
        if (t == 3) {
          if (!Hanime1AuthService.to.isLoggedIn.value) return 'hanime1:3:0';
          return 'hanime1:3:${_h1.profileTabIndex.value.clamp(0, Hanime1Controller.profileTabLabels.length - 1)}';
        }
        return 'hanime1:0';
      case AppPlatform.pornHub:
        final t = _ph.currentTabIndex.value;
        if (t == 1) return 'pornhub:1:${_ph.hotPathSelected.value}';
        if (t == 2) return 'pornhub:2:${_ph.selectedCreator.value}';
        if (t == 3) {
          if (!_ph.isLoggedIn) return 'pornhub:3:login';
          final sec = _ph.mineSectionIndex.value;
          if (sec == 0) return 'pornhub:3:my_videos';
          if (sec == 1) {
            if (_ph.publicPlaylists.isEmpty) return 'pornhub:3:pub___empty__';
            final pid = _ph.selectedPublicPlaylistId.value;
            final matched = (pid != null && _ph.publicPlaylists.any((p) => p.id == pid)) ? pid : _ph.publicPlaylists.first.id;
            return 'pornhub:3:pub_$matched';
          }
          if (sec == 2) {
            if (_ph.myPlaylists.isEmpty) return 'pornhub:3:sav___empty__';
            final pid = _ph.selectedSavedPlaylistId.value;
            final matched = (pid != null && _ph.myPlaylists.any((p) => p.id == pid)) ? pid : _ph.myPlaylists.first.id;
            return 'pornhub:3:sav_$matched';
          }
          return 'pornhub:3:history';
        }
        return 'pornhub:0';
      case AppPlatform.taiav:
        final t = _taiav.currentTabIndex.value;
        if (t == 1) return 'taiav:1:${_taiav.hotFilter.value}';
        return t == 2 ? 'taiav:2' : 'taiav:0';
    }
  }

  void _applySlot(ContinuousSlot slot) {
    final enteringGroup = _lastSubGroup != slot.subGroup;
    _lastSubGroup = slot.subGroup;
    _syncingFromPage = true;
    try {
      if (_root.platform.value != slot.platform) {
        _root.switchTo(slot.platform, fromSwipe: true);
      }
      switch (slot.platform) {
        case AppPlatform.site91:
          if (_root.site91TabIndex.value != slot.tabIndex) _root.switchSite91Tab(slot.tabIndex);
          if (slot.tabIndex == 1 && slot.subKey != null) {
            if (_feed.selectedAuthor.value != slot.subKey) _feed.selectAuthor(slot.subKey!);
            _scrollFeedAuthorIntoView(slot.subKey!, instant: enteringGroup);
          }
        case AppPlatform.site91md:
          if (_root.site91mdTabIndex.value != 0) _root.switchSite91MdTab(0);
          final m = _mdHome;
          if (m != null) {
            if (slot.subKey == '__home__' || slot.subKey == null) {
              if (m.currentChannel.value != ChannelType.home) m.switchChannel(ChannelType.home);
            } else {
              final cat = m.site91mdCategories.firstWhereOrNull((c) => c.id == slot.subKey);
              if (cat != null && (m.currentChannel.value != ChannelType.video || m.currentCategory.value?.id != cat.id)) {
                m.switchChannel(ChannelType.video, cat);
              }
            }
          }
        case AppPlatform.hanime1:
          if (_h1.currentTabIndex.value != slot.tabIndex) _h1.switchTab(slot.tabIndex);
          if (slot.tabIndex == 1 && slot.subKey != null) {
            final r = int.tryParse(slot.subKey!) ?? 0;
            if (_h1.currentRankTabIndex.value != r) _h1.selectRankingTab(r);
          } else if (slot.tabIndex == 2) {
            final target = slot.subKey == '__all__' ? null : slot.subKey;
            if (_h1.selectedCreator.value != target) _h1.selectCreator(target);
            _ensureVisible(_h1CreatorKeys[slot.subKey ?? '__all__'], instant: enteringGroup);
          } else if (slot.tabIndex == 3) {
            final pIdx = int.tryParse(slot.subKey ?? '0') ?? 0;
            if (_h1.profileTabIndex.value != pIdx) _h1.selectProfileTab(pIdx);
            _ensureVisible(_h1ProfileTabKeys[pIdx], instant: enteringGroup);
          }
        case AppPlatform.pornHub:
          if (_ph.currentTabIndex.value != slot.tabIndex) _ph.switchTab(slot.tabIndex);
          if (slot.tabIndex == 1 && slot.subKey != null) {
            final cat = PornHubController.sortCategories.firstWhereOrNull((c) => c.path == slot.subKey);
            if (cat != null && _ph.hotPathSelected.value != cat.path) _ph.selectHotSort(cat);
          } else if (slot.tabIndex == 2 && slot.subKey != null) {
            if (_ph.selectedCreator.value != slot.subKey) _ph.selectCreator(slot.subKey!);
            _scrollPhCreatorIntoView(slot.subKey!, instant: enteringGroup);
          } else if (slot.tabIndex == 3) {
            final k = slot.subKey ?? '';
            if (k == 'my_videos') {
              _ph.selectMineSlot(section: 0);
            } else if (k.startsWith('pub_')) {
              _ph.selectMineSlot(section: 1, playlistId: k.substring(4));
            } else if (k.startsWith('sav_')) {
              _ph.selectMineSlot(section: 2, playlistId: k.substring(4));
            } else if (k == 'history') {
              _ph.selectMineSlot(section: 3);
            }
          }
        case AppPlatform.taiav:
          if (_taiav.currentTabIndex.value != slot.tabIndex) _taiav.switchTab(slot.tabIndex);
          if (slot.tabIndex == 1 && slot.subKey != null && _taiav.hotFilter.value != slot.subKey) {
            _taiav.hotFilter.value = slot.subKey!;
          }
      }
    } finally {
      _syncingFromPage = false;
    }
  }

  void _ensureVisible(GlobalKey? key, {bool instant = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = key?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.35,
          duration: instant ? Duration.zero : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  void _scrollFeedAuthorIntoView(String key, {bool instant = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _feedAuthorKeys[key]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.35,
          duration: instant ? Duration.zero : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
        return;
      }
      if (!_feedAuthorScroll.hasClients) return;
      final subs = _feed.subscriptions;
      final idx = key == 'ALL' ? 0 : (subs.indexOf(key) + 1);
      if (idx < 0) return;
      final maxExt = _feedAuthorScroll.position.maxScrollExtent;
      final ratio = subs.isEmpty ? 0.0 : (idx / subs.length).clamp(0.0, 1.0);
      final target = (maxExt * ratio).clamp(0.0, maxExt);
      if (instant) {
        _feedAuthorScroll.jumpTo(target);
      } else {
        _feedAuthorScroll.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
      }
    });
  }

  void _scrollPhCreatorIntoView(String key, {bool instant = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _phExpanded) return;
      final ctx = _phChipKeys[key]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.35,
          duration: instant ? Duration.zero : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
        return;
      }
      if (!_phCreatorScroll.hasClients) return;
      final subs = _ph.subscriptions;
      final idx = key == PornHubController.allSubs ? 0 : (subs.indexWhere((s) => s.path == key) + 1);
      if (idx < 0) return;
      final maxExt = _phCreatorScroll.position.maxScrollExtent;
      final ratio = subs.isEmpty ? 0.0 : (idx / subs.length).clamp(0.0, 1.0);
      final target = (maxExt * ratio).clamp(0.0, maxExt);
      // 跨板块切入（如 TaiAV -> PornHub 末尾博主）直接定位，彻底避免动画过冲剧烈回弹
      if (instant) {
        _phCreatorScroll.jumpTo(target);
      } else {
        _phCreatorScroll.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
      }
    });
  }

  void _syncPageControllerTo(int targetIndex, String slotId, int totalCount) {
    if (_syncingFromPage) return;
    final changed = _lastSlotId != slotId || _lastSlotCount != totalCount;
    _lastSlotId = slotId;
    _lastSlotCount = totalCount;
    if (!changed) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageCtrl.hasClients || _pageCtrl.positions.length != 1) return;
      final cur = (_pageCtrl.page ?? _pageCtrl.initialPage.toDouble()).round();
      if (cur == targetIndex) return;
      if ((cur - targetIndex).abs() > 2) {
        _pageCtrl.jumpToPage(targetIndex);
      } else {
        _pageCtrl.animateToPage(targetIndex, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic);
      }
    });
  }

  Widget _buildFixedSubBar(BuildContext context, ContinuousSlot slot) {
    final theme = Theme.of(context);
    switch (slot.subGroup) {
      case 'site91_feed':
        final subs = _feed.subscriptions;
        if (subs.isEmpty) return const SizedBox.shrink();
        final sel = _feed.selectedAuthor.value;
        return Container(
          height: 48,
          decoration: BoxDecoration(color: context.cSurface, border: Border(bottom: BorderSide(color: context.cBorder, width: 0.8))),
          child: ListView.separated(
            controller: _feedAuthorScroll,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            itemCount: subs.length + 1,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (ctx, i) {
              final k = i == 0 ? 'ALL' : subs[i - 1];
              final isSel = sel == k;
              final gk = _feedAuthorKeys.putIfAbsent(k, GlobalKey.new);
              return KeyedSubtree(
                key: gk,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () { _feed.selectAuthor(k); _ensureVisible(gk); },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isSel ? theme.colorScheme.primary : context.cSurfaceAlt,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: isSel ? theme.colorScheme.primary : context.cBorder, width: 0.8),
                    ),
                    child: Text(i == 0 ? '全部关注 (${subs.length})' : subs[i - 1], style: TextStyle(fontSize: 12, fontWeight: isSel ? FontWeight.bold : FontWeight.normal, color: isSel ? theme.colorScheme.onPrimary : theme.colorScheme.onSurface)),
                  ),
                ),
              );
            },
          ),
        );
      case 'site91md_cat':
        final m = _mdHome;
        if (m == null) return const SizedBox.shrink();
        return Column(mainAxisSize: MainAxisSize.min, children: [
          Site91MdCategoryBar(
            categories: m.site91mdCategories.toList(),
            selectedId: m.currentChannel.value == ChannelType.home ? null : m.currentCategory.value?.id,
            loading: m.loadingSite91mdCategories.value,
            error: m.site91mdCategoriesError.value,
            onRetry: () => m.loadSite91mdCategories(refresh: true),
            onSelect: (c) => m.switchChannel(c == null ? ChannelType.home : ChannelType.video, c),
          ),
          const Divider(height: 1),
        ]);
      case 'hanime1_rank':
        final cur = _h1.currentRankTabIndex.value;
        return Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            height: 44,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              itemCount: _h1.rankingTabs.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (ctx, i) {
                final isSel = cur == i;
                return InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => _h1.selectRankingTab(i),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isSel ? context.cAccent : context.cSurfaceAlt,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: isSel ? context.cAccent : context.cBorder, width: 0.8),
                    ),
                    child: Text(_h1.rankingTabs[i], style: TextStyle(fontSize: 12.5, fontWeight: isSel ? FontWeight.bold : FontWeight.w500, color: isSel ? context.scheme.onPrimary : context.cTextMain)),
                  ),
                );
              },
            ),
          ),
          const Divider(height: 1, thickness: 0.6),
        ]);
      case 'hanime1_sub':
        final creators = _h1.subData.value?.creators ?? const [];
        if (creators.isEmpty) return const SizedBox.shrink();
        final sel = _h1.selectedCreator.value;
        return SizedBox(
          height: 86,
          child: ListView.separated(
            controller: _h1CreatorScroll,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            itemCount: creators.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (ctx, i) {
              final c = creators[i];
              final isAll = c.name == '全部';
              final k = isAll ? '__all__' : c.name;
              final isSel = isAll ? (sel == null || sel.isEmpty) : sel == c.name;
              final gk = _h1CreatorKeys.putIfAbsent(k, GlobalKey.new);
              return KeyedSubtree(
                key: gk,
                child: InkWell(
                  borderRadius: BorderRadius.circular(30),
                  onTap: () { _h1.selectCreator(isAll ? null : c.name); _ensureVisible(gk); },
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Container(
                      width: 48, height: 48,
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: isSel ? context.cAccent : context.cBorder, width: isSel ? 2.2 : 1.0)),
                      child: ClipOval(
                        child: isAll
                            ? Container(color: context.cSurfaceAlt, alignment: Alignment.center, child: Text('全部', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: context.cAccent)))
                            : ((c.avatarUrl ?? '').isNotEmpty ? CachedNetworkImage(key: ValueKey(c.avatarUrl!), imageUrl: c.avatarUrl!, fit: BoxFit.cover, memCacheWidth: 120, fadeInDuration: const Duration(milliseconds: 280), fadeInCurve: Curves.easeOut, fadeOutDuration: Duration.zero, placeholder: (_, _) => const ColoredBox(color: Colors.black), errorWidget: (_, _, _) => const ColoredBox(color: Colors.black)) : Container(color: context.cSurfaceAlt, alignment: Alignment.center, child: Text(c.name.isNotEmpty ? c.name[0] : '?'))),
                      ),
                    ),
                    const SizedBox(height: 4),
                    SizedBox(width: 56, child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: TextStyle(fontSize: 10.5, fontWeight: isSel ? FontWeight.bold : FontWeight.normal, color: isSel ? context.cAccent : context.cTextSub))),
                  ]),
                ),
              );
            },
          ),
        );
      case 'pornhub_sort':
        final cur = _ph.hotPathSelected.value;
        return SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            itemCount: PornHubController.sortCategories.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (ctx, i) {
              final c = PornHubController.sortCategories[i];
              final isSel = c.path == cur;
              return ChoiceChip(label: Text(c.name), selected: isSel, onSelected: (_) => _ph.selectHotSort(c), visualDensity: VisualDensity.compact);
            },
          ),
        );
      case 'pornhub_sub':
        if (!_ph.isLoggedIn || _ph.subscriptions.isEmpty) return const SizedBox.shrink();
        final subs = _ph.subscriptions;
        final sel = _ph.selectedCreator.value;
        return Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            height: 50,
            child: Row(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: () => setState(() => _phExpanded = !_phExpanded),
                  child: Container(
                    height: 34, padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(color: theme.colorScheme.primaryContainer, borderRadius: BorderRadius.circular(18), border: Border.all(color: theme.colorScheme.primary, width: 0.8)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(_phExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down, size: 16, color: theme.colorScheme.onPrimaryContainer),
                      Text(_phExpanded ? '收起' : '展开', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: theme.colorScheme.onPrimaryContainer)),
                    ]),
                  ),
                ),
              ),
              Expanded(
                child: _phExpanded
                    ? Text('订阅创作者 · ${subs.length}', style: theme.textTheme.titleSmall)
                    : ListView.separated(
                        controller: _phCreatorScroll,
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                        itemCount: subs.length + 1,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (ctx, i) {
                          final isAll = i == 0;
                          final k = isAll ? PornHubController.allSubs : subs[i - 1].path;
                          final isSel = sel == k;
                          final gk = _phChipKeys.putIfAbsent(k, GlobalKey.new);
                          return KeyedSubtree(
                            key: gk,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(16),
                              onTap: () { _ph.selectCreator(k); _scrollPhCreatorIntoView(k); },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: isSel ? theme.colorScheme.primary : theme.colorScheme.surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: isSel ? theme.colorScheme.primary : theme.colorScheme.outlineVariant, width: 0.8),
                                ),
                                child: Text(isAll ? '全部 (${subs.length})' : subs[i - 1].name, style: TextStyle(fontSize: 12, fontWeight: isSel ? FontWeight.bold : FontWeight.normal, color: isSel ? theme.colorScheme.onPrimary : theme.colorScheme.onSurface)),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ]),
          ),
          if (_phExpanded)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.26),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  for (var i = 0; i <= subs.length; i++)
                    ChoiceChip(
                      label: Text(i == 0 ? '全部订阅' : subs[i - 1].name),
                      selected: sel == (i == 0 ? PornHubController.allSubs : subs[i - 1].path),
                      onSelected: (_) {
                        final k = i == 0 ? PornHubController.allSubs : subs[i - 1].path;
                        _ph.selectCreator(k);
                        setState(() => _phExpanded = false);
                        _scrollPhCreatorIntoView(k);
                      },
                    ),
                ]),
              ),
            ),
          const Divider(height: 1),
        ]);
      case 'hanime1_mine':
        if (!Hanime1AuthService.to.isLoggedIn.value) return const SizedBox.shrink();
        final activeIdx = _h1.profileTabIndex.value;
        return Container(
          height: 46,
          decoration: BoxDecoration(
            color: context.cSurface,
            border: Border(bottom: BorderSide(color: context.cBorder, width: 0.8)),
          ),
          child: SingleChildScrollView(
            controller: _h1ProfileTabScroll,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 15),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                for (var i = 0; i < Hanime1Controller.profileTabLabels.length; i++)
                  Padding(
                    padding: EdgeInsets.only(right: i == Hanime1Controller.profileTabLabels.length - 1 ? 0 : 24),
                    child: KeyedSubtree(
                      key: _h1ProfileTabKeys.putIfAbsent(i, GlobalKey.new),
                      child: InkWell(
                        onTap: () {
                          _h1.selectProfileTab(i);
                          _ensureVisible(_h1ProfileTabKeys[i]);
                        },
                        child: Stack(
                          alignment: Alignment.center,
                          children: <Widget>[
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              child: Text(
                                Hanime1Controller.profileTabLabels[i],
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: i == activeIdx ? context.cAccent : context.cTextSub,
                                ),
                              ),
                            ),
                            if (i == activeIdx)
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                height: 3,
                                child: ColoredBox(color: context.cAccent),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      case 'pornhub_mine':
        return const PornHubMineTab(headerOnly: true);
      case 'taiav_hot':
        final active = _taiav.hotFilter.value;
        const fs = [(k: 'week', l: '一周热门'), (k: 'month', l: '月度热门'), (k: 'year', l: '年度热门')];
        return Container(
          height: 52, color: theme.colorScheme.surface,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          alignment: Alignment.centerLeft,
          child: Row(children: [
            for (final f in fs)
              Padding(padding: const EdgeInsets.only(right: AppSpacing.sm), child: ChoiceChip(label: Text(f.l), selected: f.k == active, showCheckmark: false, onSelected: (_) => _taiav.hotFilter.value = f.k)),
          ]),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  void _enqueueDownload(VideoItem video) {
    if (Get.isRegistered<DownloadService>()) {
      Get.find<DownloadService>().enqueue(video);
    } else {
      AppToast.show('下载服务未就绪');
    }
  }

  Widget _buildSlotBody(BuildContext context, ContinuousSlot slot) {
    final cols = ResponsiveLayout.isWideScreen(context) ? 4 : 2;
    final placeholder = ShimmerVideoGrid(crossAxisCount: cols);
    Widget whenActive(Widget child) => Obx(
      () => _activeSlotId.value == slot.id ? child : placeholder,
    );
    switch (slot.platform) {
      case AppPlatform.site91:
        if (slot.tabIndex == 0) {
          return Get.isRegistered<HomeController>(tag: 'site91')
              ? HomeFeed(controller: Get.find<HomeController>(tag: 'site91'), onDownload: _enqueueDownload)
              : placeholder;
        }
        return whenActive(const FeedView(hideAuthorBar: true));
      case AppPlatform.site91md:
        final m = _mdHome;
        return m != null
            ? whenActive(HomeFeed(controller: m, onDownload: _enqueueDownload))
            : placeholder;
      case AppPlatform.hanime1:
        if (slot.tabIndex == 0) return const Hanime1HomeTab();
        if (slot.tabIndex == 1) return whenActive(const Hanime1RankingTab(hideTabBar: true));
        if (slot.tabIndex == 2) return whenActive(const Hanime1SubscriptionsTab(hideCreatorsBar: true));
        if (!Hanime1AuthService.to.isLoggedIn.value) {
          return Hanime1ProfileTab(onSwitchTo91: _root.switchTo91, hideTabBar: true, hideProfileHeader: true);
        }
        return whenActive(Hanime1ProfileTab(onSwitchTo91: _root.switchTo91, hideTabBar: true, hideProfileHeader: true));
      case AppPlatform.pornHub:
        if (slot.tabIndex == 0) return const PornHubVideoListTab(path: '/recommended?o=time');
        if (slot.tabIndex == 1) {
          return PornHubVideoListTab(key: ValueKey('ph_sort_${slot.subKey}'), path: slot.subKey ?? PornHubController.hotPath, showSortBar: false);
        }
        if (slot.tabIndex == 2) return whenActive(const PornHubSubscriptionsTab(hideCreatorBar: true));
        if (!_ph.isLoggedIn) return const PornHubMineTab();
        return whenActive(const PornHubMineTab(bodyOnly: true));
      case AppPlatform.taiav:
        if (slot.tabIndex == 0) return const TaiavHomeTab();
        if (slot.tabIndex == 1) return TaiavHotTab(fixedPeriod: slot.subKey);
        return const TaiavDiscoverTab();
    }
  }

  ContinuousSlot _resolveSlotFor(List<ContinuousSlot> slots) {
    final platform = _root.platform.value;
    final targetId = _resolveTargetSlotId();
    var targetIdx = slots.indexWhere((s) => s.id == targetId);
    if (targetIdx < 0) targetIdx = slots.indexWhere((s) => s.platform == platform);
    if (targetIdx < 0) targetIdx = 0;
    return slots[targetIdx];
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Obx(() {
          final _ = Hanime1AuthService.to.isLoggedIn.value;
          final slots = _buildSlots();
          final activeSlot = _resolveSlotFor(slots);
          final targetIdx = slots.indexOf(activeSlot);
          if (_activeSlotId.value != activeSlot.id) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _activeSlotId.value = activeSlot.id;
            });
          }
          _syncPageControllerTo(targetIdx, activeSlot.id, slots.length);
          return _buildFixedSubBar(context, activeSlot);
        }),
        Expanded(
          child: Obx(() {
            final _ = Hanime1AuthService.to.isLoggedIn.value;
            final slots = _buildSlots();
            return PageView.builder(
              controller: _pageCtrl,
              physics: const PageScrollPhysics(),
              itemCount: slots.length,
              onPageChanged: (idx) {
                if (idx < 0 || idx >= slots.length) return;
                final next = slots[idx];
                _lastSlotId = next.id;
                _lastSlotCount = slots.length;
                _activeSlotId.value = next.id;
                _applySlot(next);
              },
              itemBuilder: (ctx, idx) => _buildSlotBody(ctx, slots[idx]),
            );
          }),
        ),
      ],
    );
  }
}
