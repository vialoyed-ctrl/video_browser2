/// 智能页面预加载调度器：
/// - 冷启动首帧稳定后，后台静默预热所有 5 个模块的主界面 SWR 缓存（P2）
/// - 根据当前所在模块与底部导航位置，优先预加载邻近底部 Tab 与相邻 ±1 模块主界面（P1）
/// - 严格控制并发（P1<=2、P2<=1、同站点<=1）与错峰调度（350ms），并在播放/滚动/滑动切页/后台时自动让路，防止卡顿。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/app_logger.dart';
import '../data/models/video_item.dart';
import '../data/sources/hanime1_source.dart';
import '../data/sources/pornhub_source.dart';
import '../data/sources/site91_source.dart';
import '../data/sources/site91md_source.dart';
import '../data/sources/taiav_source.dart';
import '../data/sources/video_source.dart';
import '../data/sources/watch_history.dart';
import '../modules/feed/feed_controller.dart';
import '../modules/hanime1/hanime1_controller.dart';
import '../modules/home/home_controller.dart';
import '../modules/pornhub/pornhub_controller.dart';
import '../modules/root/root_controller.dart';
import '../modules/taiav/taiav_controller.dart';
import 'hanime1_auth_service.dart';
import 'hanime_mp4_range_proxy.dart';
import 'hls_cache_proxy.dart';
import 'player_service.dart';
import 'preload_service.dart';
import 'user_service.dart';

enum SmartPreloadPriority { high, background }

class SmartPreloadTask {
  SmartPreloadTask({
    required this.key,
    required this.hostKey,
    required this.priority,
    required this.epoch,
    required this.run,
    this.ttl = const Duration(minutes: 3),
  });

  final String key;
  final String hostKey;
  final SmartPreloadPriority priority;
  final int epoch;
  final Duration ttl;
  final Future<void> Function() run;
}

class SmartPreloadService with WidgetsBindingObserver {
  SmartPreloadService({
    DateTime Function()? now,
    this.coldStartDelay = const Duration(milliseconds: 1200),
    this.staggerDelay = const Duration(milliseconds: 350),
    this.contextDebounce = const Duration(milliseconds: 250),
    this.scrollResumeDelay = const Duration(milliseconds: 400),
    this.useIdleScheduler = true,
    bool observeLifecycle = true,
    this.maxConcurrentP1 = 2,
    this.maxConcurrentP2 = 1,
  }) : _now = now ?? DateTime.now {
    if (observeLifecycle) {
      WidgetsBinding.instance.addObserver(this);
    }
  }

  static final SmartPreloadService instance = SmartPreloadService();
  static const String _prefSmartPreloadEnabled = 'prefs_smart_preload_enabled';

  /// 全局总开关：同时控制页面预加载、视频界面预加载与视频首段预加载。
  final RxBool enabled = true.obs;


  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      enabled.value = prefs.getBool(_prefSmartPreloadEnabled) ?? true;
    } catch (e) {
      AppLogger.w('SmartPreload', '读取智能预加载开关失败，默认开启: $e');
    }
  }

  Future<void> setEnabled(bool value) async {
    enabled.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefSmartPreloadEnabled, value);
    } catch (e) {
      AppLogger.w('SmartPreload', '保存智能预加载开关失败: $e');
    }
    if (!value) {
      _queue.clear();
      _queuedKeys.clear();
      } else {
      _schedulePump();
    }
  }

  final DateTime Function() _now;
  final Duration coldStartDelay;
  final Duration staggerDelay;
  final Duration contextDebounce;
  final Duration scrollResumeDelay;
  final bool useIdleScheduler;
  final int maxConcurrentP1;
  final int maxConcurrentP2;

  final List<SmartPreloadTask> _queue = <SmartPreloadTask>[];
  final Set<String> _queuedKeys = <String>{};
  final Set<String> _inFlightKeys = <String>{};
  final Set<String> _activeHosts = <String>{};
  final Map<String, DateTime> _lastHostDispatchAt = <String, DateTime>{};
  final Map<String, DateTime> _completedAt = <String, DateTime>{};
  final Set<String> _pauseReasons = <String>{};
  VoidCallback? onAppBackgrounded;

  int _activeP1Count = 0;
  int _activeP2Count = 0;
  int _contextEpoch = 0;
  bool _coldStartScheduled = false;
  bool _pumpScheduled = false;
  DateTime? _lastDispatchAt;
  Timer? _coldStartTimer;
  Timer? _contextDebounceTimer;
  Timer? _scrollResumeTimer;
  Timer? _staggerTimer;
  Timer? _pumpTimer;

  @visibleForTesting
  int get queuedCount => _queue.length;

  @visibleForTesting
  int get activeCount => _activeP1Count + _activeP2Count;

  @visibleForTesting
  bool get isPaused => _pauseReasons.isNotEmpty;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final isBg = state != AppLifecycleState.resumed;
    setPaused(isBg, 'lifecycle');
    if (state == AppLifecycleState.resumed) {
      HlsCacheProxy.instance.setAppBackgrounded(false);
      HanimeMp4RangeProxy.instance.setAppBackgrounded(false);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      HlsCacheProxy.instance.setAppBackgrounded(true);
      HanimeMp4RangeProxy.instance.setAppBackgrounded(true);
      PlayerService.instance.clearPreplay();
      PaintingBinding.instance.imageCache.clearLiveImages();
      onAppBackgrounded?.call();
    }
  }

  /// 冷启动首帧稳定后触发：预加载当前邻近页面（P1）及所有模块主界面（P2）。
  void scheduleColdStart(AppPlatform activePlatform, int activeTab) {
    if (!enabled.value) return;
    if (_coldStartScheduled) return;
    _coldStartScheduled = true;
    _coldStartTimer?.cancel();
    _coldStartTimer = Timer(coldStartDelay, () {
      _coldStartTimer = null;
      _enqueueNeighborhood(activePlatform, activeTab, includeGlobalHomes: true);
    });
  }

  /// 当前模块或底部导航变化时更新邻近预加载队列，取消未开始的旧 P1 任务。
  void onContextChanged(AppPlatform platform, int tabIndex) {
    final epoch = ++_contextEpoch;
    if (!enabled.value) return;
    _queue.removeWhere((task) {
      final remove = task.priority == SmartPreloadPriority.high;
      if (remove) _queuedKeys.remove(task.key);
      return remove;
    });
    _contextDebounceTimer?.cancel();
    _contextDebounceTimer = Timer(contextDebounce, () {
      if (epoch != _contextEpoch) return;
      _enqueueNeighborhood(platform, tabIndex, includeGlobalHomes: false);
    });
  }

  void notifyScrollStart() {
    _scrollResumeTimer?.cancel();
    PreloadService.instance.setScrolling(true);
    PreloadService.instance.cancelTouchPrewarm();
    setPaused(true, 'scroll');
    // 兜底自动恢复：避免列表在滚动中途被销毁时永远卡在 scroll 暂停态。
    _scrollResumeTimer = Timer(const Duration(milliseconds: 2500), () {
      _scrollResumeTimer = null;
      PreloadService.instance.setScrolling(false);
      setPaused(false, 'scroll');
    });
  }

  void notifyScrollEnd() {
    _scrollResumeTimer?.cancel();
    _scrollResumeTimer = Timer(scrollResumeDelay, () {
      _scrollResumeTimer = null;
      PreloadService.instance.setScrolling(false);
      setPaused(false, 'scroll');
    });
  }

  void setPaused(bool paused, String reason) {
    final changed = paused
        ? _pauseReasons.add(reason)
        : _pauseReasons.remove(reason);
    if (!changed) return;
    if (!paused && _pauseReasons.isEmpty) {
      _schedulePump();
    }
  }

  /// 账号切换时清除对应站点的 TTL 记录与未执行队列。
  void invalidateHost(String hostKey) {
    _queue.removeWhere((task) {
      final match = task.hostKey == hostKey;
      if (match) _queuedKeys.remove(task.key);
      return match;
    });
    _completedAt.removeWhere((key, _) => key.startsWith('$hostKey:'));
  }

  @visibleForTesting
  void enqueue(SmartPreloadTask task) {
    if (!enabled.value) return;
    if (_inFlightKeys.contains(task.key) || _queuedKeys.contains(task.key)) {
      return;
    }
    final completed = _completedAt[task.key];
    if (completed != null && _now().difference(completed) < task.ttl) {
      return;
    }
    _queuedKeys.add(task.key);
    if (task.priority == SmartPreloadPriority.high) {
      final firstBgIdx = _queue.indexWhere(
        (t) => t.priority == SmartPreloadPriority.background,
      );
      if (firstBgIdx >= 0) {
        _queue.insert(firstBgIdx, task);
      } else {
        _queue.add(task);
      }
    } else {
      _queue.add(task);
    }
    _schedulePump();
  }

  void _enqueueNeighborhood(
    AppPlatform activePlatform,
    int activeTab, {
    required bool includeGlobalHomes,
  }) {
    final epoch = _contextEpoch;

    // 1. 当前模块的底部导航邻近 Tab（P1）
    _enqueueSiblingTabs(activePlatform, activeTab, epoch);

    // 2. 相邻 ±1 模块的主界面（P1）
    final platforms = AppPlatform.values;
    final activeIdx = activePlatform.index;
    final adjacentIndices = <int>{
      if (activeIdx - 1 >= 0) activeIdx - 1,
      if (activeIdx + 1 < platforms.length) activeIdx + 1,
    };
    for (final idx in adjacentIndices) {
      _enqueuePlatformHome(
        platforms[idx],
        priority: SmartPreloadPriority.high,
        epoch: epoch,
      );
    }

    // 3. 冷启动时补齐其余所有模块主界面（P2）
    if (includeGlobalHomes) {
      final remaining = <AppPlatform>[
        for (var i = 0; i < platforms.length; i++)
          if (i != activeIdx && !adjacentIndices.contains(i)) platforms[i],
      ]..sort(
          (a, b) =>
              (a.index - activeIdx).abs().compareTo((b.index - activeIdx).abs()),
        );
      for (final p in remaining) {
        _enqueuePlatformHome(
          p,
          priority: SmartPreloadPriority.background,
          epoch: epoch,
        );
      }
    }
  }

  void _enqueueSiblingTabs(
    AppPlatform platform,
    int activeTab,
    int epoch,
  ) {
    switch (platform) {
      case AppPlatform.site91:
        if (activeTab == 0) {
          if (Get.isRegistered<FeedController>() &&
              Get.isRegistered<UserService>() &&
              Get.find<UserService>().latestSubscriptions.isNotEmpty) {
            final feedCtrl = Get.find<FeedController>();
            if (feedCtrl.displayVideos.isEmpty && !feedCtrl.isLoading.value) {
              enqueue(
                SmartPreloadTask(
                  key: 'site91:tab:1',
                  hostKey: 'site91',
                  priority: SmartPreloadPriority.high,
                  epoch: epoch,
                  run: () async {
                    if (feedCtrl.isClosed ||
                        feedCtrl.displayVideos.isNotEmpty ||
                        feedCtrl.isLoading.value) {
                      return;
                    }
                    await feedCtrl.loadData(reset: true);
                  },
                ),
              );
            }
          }
        } else {
          if (Get.isRegistered<HomeController>(tag: 'site91')) {
            final homeCtrl = Get.find<HomeController>(tag: 'site91');
            if (homeCtrl.videos.isEmpty && !homeCtrl.loadingFirst.value) {
              enqueue(
                SmartPreloadTask(
                  key: 'site91:tab:0',
                  hostKey: 'site91',
                  priority: SmartPreloadPriority.high,
                  epoch: epoch,
                  run: () async {
                    if (homeCtrl.isClosed ||
                        homeCtrl.videos.isNotEmpty ||
                        homeCtrl.loadingFirst.value) {
                      return;
                    }
                    await homeCtrl.loadFirstPage();
                  },
                ),
              );
            }
          }
        }
        break;

      case AppPlatform.site91md:
        if (activeTab != 0 && Get.isRegistered<HomeController>(tag: 'site91md')) {
          final homeCtrl = Get.find<HomeController>(tag: 'site91md');
          if (homeCtrl.videos.isEmpty && !homeCtrl.loadingFirst.value) {
            enqueue(
              SmartPreloadTask(
                key: 'site91md:tab:0',
                hostKey: 'site91md',
                priority: SmartPreloadPriority.high,
                epoch: epoch,
                run: () async {
                  if (homeCtrl.isClosed ||
                      homeCtrl.videos.isNotEmpty ||
                      homeCtrl.loadingFirst.value) {
                    return;
                  }
                  await homeCtrl.loadFirstPage();
                },
              ),
            );
          }
        }
        break;

      case AppPlatform.hanime1:
        if (!Get.isRegistered<Hanime1Controller>()) break;
        final ctrl = Get.find<Hanime1Controller>();
        if (activeTab != 0 &&
            ctrl.homeData.value == null &&
            !ctrl.isLoadingHome.value) {
          enqueue(
            SmartPreloadTask(
              key: 'hanime1:tab:0',
              hostKey: 'hanime1',
              priority: SmartPreloadPriority.high,
              epoch: epoch,
              run: () async {
                if (ctrl.isClosed || ctrl.homeData.value != null) return;
                await ctrl.loadHomeData();
              },
            ),
          );
        }
        if (activeTab != 1 &&
            ctrl.rankingVideos.isEmpty &&
            !ctrl.isLoadingRanking.value) {
          final sortName =
              ctrl.rankingTabs[ctrl.currentRankTabIndex.value.clamp(0, ctrl.rankingTabs.length - 1)];
          enqueue(
            SmartPreloadTask(
              key: 'hanime1:tab:1:$sortName',
              hostKey: 'hanime1',
              priority: SmartPreloadPriority.high,
              epoch: epoch,
              run: () async {
                if (ctrl.isClosed || ctrl.rankingVideos.isNotEmpty) return;
                await ctrl.loadRanking(sortName);
              },
            ),
          );
        }
        final auth = Hanime1AuthService.maybeTo;
        if (auth != null && auth.isLoggedIn.value) {
          if (activeTab != 2 &&
              ctrl.subData.value == null &&
              !ctrl.isLoadingSub.value) {
            enqueue(
              SmartPreloadTask(
                key: 'hanime1:tab:2',
                hostKey: 'hanime1',
                priority: SmartPreloadPriority.background,
                epoch: epoch,
                run: () async {
                  if (ctrl.isClosed || ctrl.subData.value != null) return;
                  await ctrl.loadSubscriptions();
                },
              ),
            );
          }
          if (activeTab != 3 &&
              ctrl.userProfile.value == null &&
              !ctrl.isLoadingProfile.value) {
            enqueue(
              SmartPreloadTask(
                key: 'hanime1:tab:3',
                hostKey: 'hanime1',
                priority: SmartPreloadPriority.background,
                epoch: epoch,
                ttl: const Duration(minutes: 5),
                run: () async {
                  if (ctrl.isClosed || ctrl.userProfile.value != null) return;
                  await ctrl.loadUserProfile();
                },
              ),
            );
          }
        }
        break;

      case AppPlatform.pornHub:
        if (!Get.isRegistered<PornHubController>()) break;
        final ctrl = Get.find<PornHubController>();
        final recPath = PornHubController.recommendedPath;
        final recState = ctrl.stateOf(recPath);
        if (activeTab != 0 &&
            recState.items.isEmpty &&
            !recState.isLoading.value) {
          enqueue(
            SmartPreloadTask(
              key: 'pornhub:tab:0:$recPath',
              hostKey: 'pornhub',
              priority: SmartPreloadPriority.high,
              epoch: epoch,
              run: () async {
                if (ctrl.isClosed || ctrl.stateOf(recPath).items.isNotEmpty) {
                  return;
                }
                await ctrl.loadList(recPath);
              },
            ),
          );
        }
        final hotPath = ctrl.hotPathSelected.value;
        final hotState = ctrl.stateOf(hotPath);
        if (activeTab != 1 &&
            hotState.items.isEmpty &&
            !hotState.isLoading.value) {
          enqueue(
            SmartPreloadTask(
              key: 'pornhub:tab:1:$hotPath',
              hostKey: 'pornhub',
              priority: SmartPreloadPriority.high,
              epoch: epoch,
              run: () async {
                if (ctrl.isClosed || ctrl.stateOf(hotPath).items.isNotEmpty) {
                  return;
                }
                await ctrl.loadList(hotPath);
              },
            ),
          );
        }
        break;

      case AppPlatform.taiav:
        if (!Get.isRegistered<TaiavController>()) break;
        final ctrl = Get.find<TaiavController>();
        if (activeTab != 0 &&
            ctrl.homeData.value == null &&
            !ctrl.isLoadingHome.value) {
          enqueue(
            SmartPreloadTask(
              key: 'taiav:tab:0',
              hostKey: 'taiav',
              priority: SmartPreloadPriority.high,
              epoch: epoch,
              run: () async {
                if (ctrl.isClosed || ctrl.homeData.value != null) return;
                await ctrl.loadHomeData();
              },
            ),
          );
        }
        if (activeTab != 1 &&
            ctrl.hotItems.isEmpty &&
            !ctrl.isHotLoading.value) {
          enqueue(
            SmartPreloadTask(
              key: 'taiav:tab:1',
              hostKey: 'taiav',
              priority: SmartPreloadPriority.high,
              epoch: epoch,
              run: () async {
                if (ctrl.isClosed || ctrl.hotItems.isNotEmpty) return;
                await ctrl.loadHot();
              },
            ),
          );
        }
        if (activeTab != 2 &&
            ctrl.discoverGroups.isEmpty &&
            !ctrl.isDiscoverLoading.value) {
          enqueue(
            SmartPreloadTask(
              key: 'taiav:tab:2',
              hostKey: 'taiav',
              priority: SmartPreloadPriority.high,
              epoch: epoch,
              ttl: const Duration(minutes: 5),
              run: () async {
                if (ctrl.isClosed || ctrl.discoverGroups.isNotEmpty) return;
                await ctrl.loadDiscover();
              },
            ),
          );
        }
        break;
    }
  }

  void _enqueuePlatformHome(
    AppPlatform platform, {
    required SmartPreloadPriority priority,
    required int epoch,
  }) {
    switch (platform) {
      case AppPlatform.site91:
        final src = SourceRegistry.byId('site91');
        if (src is! Site91Source) return;
        enqueue(
          SmartPreloadTask(
            key: 'site91:home',
            hostKey: 'site91',
            priority: priority,
            epoch: epoch,
            run: () async {
              await src.fetchChannelPage(
                channel: ChannelType.home,
                page: 1,
                pageSize: HomeController.pageSize,
              );
            },
          ),
        );
        break;
      case AppPlatform.site91md:
        final src = SourceRegistry.byId('site91md');
        if (src is! Site91MdSource) return;
        enqueue(
          SmartPreloadTask(
            key: 'site91md:home',
            hostKey: 'site91md',
            priority: priority,
            epoch: epoch,
            run: () async {
              await src.fetchCategories();
              await src.fetchChannelPage(
                channel: ChannelType.home,
                page: 1,
                pageSize: HomeController.pageSize,
              );
            },
          ),
        );
        break;
      case AppPlatform.hanime1:
        final src = SourceRegistry.byId('hanime1');
        if (src is! Hanime1Source) return;
        enqueue(
          SmartPreloadTask(
            key: 'hanime1:home',
            hostKey: 'hanime1',
            priority: priority,
            epoch: epoch,
            run: () async {
              await src.fetchHomeStructured();
            },
          ),
        );
        break;
      case AppPlatform.pornHub:
        final src = SourceRegistry.byId('pornhub');
        if (src is! PornHubSource) return;
        enqueue(
          SmartPreloadTask(
            key: 'pornhub:home',
            hostKey: 'pornhub',
            priority: priority,
            epoch: epoch,
            run: () async {
              await src.fetchPathPage(PornHubController.recommendedPath, 1);
            },
          ),
        );
        break;
      case AppPlatform.taiav:
        final src = SourceRegistry.byId('taiav');
        if (src is! TaiAvSource) return;
        enqueue(
          SmartPreloadTask(
            key: 'taiav:home',
            hostKey: 'taiav',
            priority: priority,
            epoch: epoch,
            run: () async {
              await src.fetchHomeData();
            },
          ),
        );
        break;
    }
  }

  void _schedulePump() {
    if (_pumpScheduled || _pauseReasons.isNotEmpty || _queue.isEmpty) return;
    _pumpScheduled = true;
    if (useIdleScheduler) {
      _pumpTimer?.cancel();
      _pumpTimer = Timer(const Duration(milliseconds: 32), () {
        _pumpTimer = null;
        _pumpScheduled = false;
        _pump();
      });
    } else {
      scheduleMicrotask(() {
        _pumpScheduled = false;
        _pump();
      });
    }
  }

  void _pump() {
    if (_pauseReasons.isNotEmpty || _queue.isEmpty) return;

    final now = _now();
    if (_lastDispatchAt != null && staggerDelay > Duration.zero) {
      final elapsed = now.difference(_lastDispatchAt!);
      if (elapsed < staggerDelay) {
        _staggerTimer?.cancel();
        _staggerTimer = Timer(staggerDelay - elapsed, () {
          _staggerTimer = null;
          _pump();
        });
        return;
      }
    }

    Duration? earliestHostRetry;
    for (var i = 0; i < _queue.length; i++) {
      final task = _queue[i];
      if (_activeHosts.contains(task.hostKey)) continue;

      if (staggerDelay > Duration.zero) {
        final cooldown =
            (task.hostKey == 'site91' || task.hostKey == 'pornhub')
            ? const Duration(milliseconds: 1200)
            : staggerDelay;
        final lastHostAt = _lastHostDispatchAt[task.hostKey];
        if (lastHostAt != null) {
          final hostElapsed = now.difference(lastHostAt);
          if (hostElapsed < cooldown) {
            final wait = cooldown - hostElapsed;
            if (earliestHostRetry == null || wait < earliestHostRetry) {
              earliestHostRetry = wait;
            }
            continue;
          }
        }
      }

      if (task.priority == SmartPreloadPriority.high) {
        if (_activeP1Count >= maxConcurrentP1) continue;
      } else {
        final hasQueuedOrActiveP1 =
            _activeP1Count > 0 ||
            _queue.any((t) => t.priority == SmartPreloadPriority.high);
        if (hasQueuedOrActiveP1 || _activeP2Count >= maxConcurrentP2) {
          continue;
        }
      }

      _queue.removeAt(i);
      _queuedKeys.remove(task.key);
      if (task.priority == SmartPreloadPriority.high &&
          task.epoch != _contextEpoch) {
        continue;
      }
      _dispatch(task);
      if (_queue.isNotEmpty) {
        _schedulePump();
      }
      return;
    }
    if (earliestHostRetry != null) {
      _staggerTimer?.cancel();
      _staggerTimer = Timer(earliestHostRetry, () {
        _staggerTimer = null;
        _pump();
      });
    }
  }

  void _dispatch(SmartPreloadTask task) {
    final now = _now();
    _lastDispatchAt = now;
    _lastHostDispatchAt[task.hostKey] = now;
    _inFlightKeys.add(task.key);
    _activeHosts.add(task.hostKey);
    if (task.priority == SmartPreloadPriority.high) {
      _activeP1Count++;
    } else {
      _activeP2Count++;
    }

    unawaited(() async {
      final sw = Stopwatch()..start();
      try {
        AppLogger.i('SmartPreload', '开始预加载: ${task.key} (${task.priority.name})');
        await task.run();
        final doneAt = _now();
        _completedAt[task.key] = doneAt;
        if (_completedAt.length > 128) {
          _completedAt.removeWhere(
            (_, at) => doneAt.difference(at) >= const Duration(minutes: 5),
          );
        }
        AppLogger.i(
          'SmartPreload',
          '完成预加载: ${task.key} (${sw.elapsedMilliseconds}ms)',
        );
      } catch (e) {
        AppLogger.i('SmartPreload', '预加载跳过 (${task.key}): $e');
      } finally {
        _inFlightKeys.remove(task.key);
        _activeHosts.remove(task.hostKey);
        if (task.priority == SmartPreloadPriority.high) {
          _activeP1Count--;
        } else {
          _activeP2Count--;
        }
        _schedulePump();
      }
    }());
  }

  static String _hostKeyFor(AppPlatform platform) => switch (platform) {
    AppPlatform.site91 => 'site91',
    AppPlatform.site91md => 'site91md',
    AppPlatform.hanime1 => 'hanime1',
    AppPlatform.pornHub => 'pornhub',
    AppPlatform.taiav => 'taiav',
  };

  /// 第二层 + 第三层：空闲时预加载当前列表首屏前 N 条视频的详情界面与流地址，
  /// 并为支持原生首段缓存的源顺手预取首段视频数据。
  void preloadVideoScreens(
    AppPlatform platform,
    List<VideoItem> items, {
    int maxCount = 3,
  }) {
    if (!enabled.value || items.isEmpty) return;
    if (Get.isRegistered<RootController>() &&
        RootController.to.platform.value != platform) {
      return;
    }
    final hostKey = _hostKeyFor(platform);
    final source = SourceRegistry.byId(hostKey);
    if (source == null) return;
    final epoch = _contextEpoch;
    final effectiveMax =
        (platform == AppPlatform.site91 || platform == AppPlatform.pornHub)
        ? math.min(maxCount, 2)
        : maxCount;
    final targets = items.take(effectiveMax).toList(growable: false);
    for (final item in targets) {
      final targetUrl = item.detailUrl ?? item.id;
      if (targetUrl.isEmpty) continue;
      if (PreloadService.instance.getCachedHlsUrl(item) != null) continue;
      enqueue(
        SmartPreloadTask(
          key: '$hostKey:detail:${item.id}',
          hostKey: hostKey,
          priority: SmartPreloadPriority.background,
          epoch: epoch,
          ttl: const Duration(minutes: 4),
          run: () async {
            final detail = await source.fetchDetailAnonymously(targetUrl);
            if (detail != null && detail.video.hlsUrl.isNotEmpty) {
              PreloadService.instance.cacheResolvedUrl(
                item,
                detail.video.hlsUrl,
              );
              PreloadService.instance.scheduleNativePreload(
                item,
                detail.video.hlsUrl,
                full: false,
              );
            }
          },
        ),
      );
    }
  }

  @visibleForTesting
  void disposeForTest() {
    _coldStartTimer?.cancel();
    _contextDebounceTimer?.cancel();
    _scrollResumeTimer?.cancel();
    _staggerTimer?.cancel();
    _pumpTimer?.cancel();
    _queue.clear();
    _queuedKeys.clear();
    _inFlightKeys.clear();
    _activeHosts.clear();
    _completedAt.clear();
    _pauseReasons.clear();
  }
}
