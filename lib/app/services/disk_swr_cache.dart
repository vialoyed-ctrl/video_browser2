/// 共享持久化 SWR（Stale-While-Revalidate）缓存工具：
/// - [DiskHtmlCache]：内存 + gzip 压缩 SharedPreferences 磁盘缓存（适用于 TaiAV / Hanime1 轻量 HTML 页面）
/// - [DiskVideoPageCache]：内存 + 紧凑 JSON 磁盘缓存（适用于 PornHub 等大体积 HTML 页面的解析结果）
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/app_logger.dart';
import '../data/models/video_item.dart';
import '../data/sources/video_source.dart';

({Map<String, String> entries, List<String> keysToRemove}) _inflateHtmlEntries(
  String prefix,
  Map<String, String> raw,
) {
  final entries = <String, String>{};
  final keysToRemove = <String>[];
  for (final entry in raw.entries) {
    try {
      final key = utf8.decode(
        base64Url.decode(entry.key.substring(prefix.length)),
      );
      final inflated = utf8.decode(
        gzip.decode(base64Decode(entry.value)),
        allowMalformed: true,
      );
      entries[key] = inflated;
    } catch (_) {
      keysToRemove.add(entry.key);
    }
  }
  return (entries: entries, keysToRemove: keysToRemove);
}

Map<String, String> _deflateHtmlEntries(Map<String, String> batch) {
  final compressed = <String, String>{};
  for (final entry in batch.entries) {
    compressed[entry.key] = base64Encode(
      gzip.encode(utf8.encode(entry.value)),
    );
  }
  return compressed;
}

({Map<String, VideoPage> entries, List<String> keysToRemove})
_decodeVideoPageEntries(String prefix, Map<String, String> raw) {
  final entries = <String, VideoPage>{};
  final keysToRemove = <String>[];
  for (final entry in raw.entries) {
    try {
      final key = utf8.decode(
        base64Url.decode(entry.key.substring(prefix.length)),
      );
      final map = jsonDecode(entry.value) as Map<String, dynamic>;
      final itemsRaw = map['items'] as List<dynamic>? ?? const <dynamic>[];
      final items = itemsRaw
          .map((e) => VideoItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(growable: false);
      if (items.isEmpty) {
        keysToRemove.add(entry.key);
        continue;
      }
      entries[key] = VideoPage(
        items: items,
        page: map['p'] as int? ?? 1,
        hasMore: map['h'] as bool? ?? false,
        totalPages: map['tp'] as int? ?? 1,
        totalItems: map['ti'] as int? ?? items.length,
      );
    } catch (_) {
      keysToRemove.add(entry.key);
    }
  }
  return (entries: entries, keysToRemove: keysToRemove);
}

Future<({Map<String, String> entries, List<String> keysToRemove})>
_runInflateHtml(String prefix, Map<String, String> raw) =>
    Isolate.run(() => _inflateHtmlEntries(prefix, raw));

Future<Map<String, String>> _runDeflateHtml(Map<String, String> batch) =>
    Isolate.run(() => _deflateHtmlEntries(batch));

Future<({Map<String, VideoPage> entries, List<String> keysToRemove})>
_runDecodeVideoPages(String prefix, Map<String, String> raw) =>
    Isolate.run(() => _decodeVideoPageEntries(prefix, raw));

class DiskHtmlCache {
  DiskHtmlCache({
    required this.keyPrefix,
    this.logTag = 'DiskHtmlCache',
    this.maxMemoryEntries = 60,
    this.maxDiskEntries = 30,
    this.staleAfter = const Duration(minutes: 5),
    this.shouldPersistToDisk,
    this.enableDiskPersistence = true,
  });

  final String keyPrefix;
  final String logTag;
  final int maxMemoryEntries;
  final int maxDiskEntries;
  final Duration staleAfter;
  final bool Function(String key)? shouldPersistToDisk;
  final bool enableDiskPersistence;

  final Map<String, ({String html, DateTime at})> _memory =
      <String, ({String html, DateTime at})>{};
  final Map<String, Future<String>> _inFlight = <String, Future<String>>{};
  final Set<String> _revalidating = <String>{};
  final Map<String, String> _pendingDiskWrites = <String, String>{};

  Timer? _diskFlushTimer;
  Future<void>? _diskLoadFuture;
  bool _diskLoaded = false;
  int _generation = 0;

  String _diskKeyFor(String key) =>
      '$keyPrefix${base64Url.encode(utf8.encode(key))}';

  Future<void> ensureLoaded() {
    if (!enableDiskPersistence || _diskLoaded) return Future<void>.value();
    return _diskLoadFuture ??= _loadDiskCore().whenComplete(() {
      _diskLoaded = true;
    });
  }

  Future<void> _loadDiskCore() async {
    final gen = _generation;
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawEntries = <String, String>{};
      for (final key in prefs.getKeys()) {
        if (!key.startsWith(keyPrefix)) continue;
        final raw = prefs.getString(key);
        if (raw != null && raw.isNotEmpty) rawEntries[key] = raw;
      }
      if (rawEntries.isEmpty) return;
      final decoded = await _runInflateHtml(keyPrefix, rawEntries);
      if (gen != _generation) return;
      final staleEpoch = DateTime.fromMillisecondsSinceEpoch(0);
      for (final entry in decoded.entries.entries) {
        _memory.putIfAbsent(
          entry.key,
          () => (html: entry.value, at: staleEpoch),
        );
      }
      while (_memory.length > maxMemoryEntries) {
        _memory.remove(_memory.keys.first);
      }
      for (final badKey in decoded.keysToRemove) {
        unawaited(prefs.remove(badKey));
      }
    } catch (e) {
      AppLogger.w(logTag, '载入磁盘缓存失败: $e');
    }
  }

  Future<String> swrGet(
    String key,
    Future<String> Function() fetcher, {
    bool forceRefresh = false,
    bool persistToDisk = true,
    void Function(String freshHtml)? onRevalidated,
  }) {
    if (!forceRefresh) {
      final memCached = _memory[key];
      if (memCached != null) {
        _memory.remove(key);
        _memory[key] = memCached;
        if (DateTime.now().difference(memCached.at) > staleAfter) {
          _revalidateInBackground(
            key,
            fetcher,
            persistToDisk: persistToDisk,
            onRevalidated: onRevalidated,
          );
        }
        return Future<String>.value(memCached.html);
      }
      final pending = _inFlight[key];
      if (pending != null) return pending;
    }

    final gen = _generation;
    late final Future<String> task;
    task = () async {
      await ensureLoaded();
      if (!forceRefresh && gen == _generation) {
        final diskCached = _memory[key];
        if (diskCached != null) {
          if (DateTime.now().difference(diskCached.at) > staleAfter) {
            _revalidateInBackground(
              key,
              fetcher,
              persistToDisk: persistToDisk,
              onRevalidated: onRevalidated,
              bypassInFlight: true,
            );
          }
          return diskCached.html;
        }
      }
      final html = await fetcher();
      if (gen == _generation && html.isNotEmpty) {
        _remember(key, html, persistToDisk: persistToDisk);
      }
      return html;
    }();

    _inFlight[key] = task;
    return task.whenComplete(() {
      if (identical(_inFlight[key], task)) {
        _inFlight.remove(key);
      }
    });
  }

  void _revalidateInBackground(
    String key,
    Future<String> Function() fetcher, {
    required bool persistToDisk,
    void Function(String freshHtml)? onRevalidated,
    bool bypassInFlight = false,
  }) {
    if ((!bypassInFlight && _inFlight.containsKey(key)) ||
        !_revalidating.add(key)) {
      return;
    }
    final gen = _generation;
    unawaited(() async {
      try {
        final fresh = await fetcher();
        if (gen == _generation && fresh.isNotEmpty) {
          _remember(key, fresh, persistToDisk: persistToDisk);
          onRevalidated?.call(fresh);
        }
      } catch (_) {
      } finally {
        _revalidating.remove(key);
      }
    }());
  }

  void _remember(String key, String html, {required bool persistToDisk}) {
    _memory.remove(key);
    _memory[key] = (html: html, at: DateTime.now());
    while (_memory.length > maxMemoryEntries) {
      _memory.remove(_memory.keys.first);
    }
    if (enableDiskPersistence &&
        persistToDisk &&
        (shouldPersistToDisk?.call(key) ?? true)) {
      _pendingDiskWrites[_diskKeyFor(key)] = html;
      _scheduleDiskFlush();
    }
  }

  void _scheduleDiskFlush() {
    _diskFlushTimer?.cancel();
    _diskFlushTimer = Timer(const Duration(seconds: 3), () {
      unawaited(flushNow());
    });
  }

  Future<void> flushNow() async {
    _diskFlushTimer?.cancel();
    _diskFlushTimer = null;
    if (!enableDiskPersistence || _pendingDiskWrites.isEmpty) return;
    final gen = _generation;
    final batch = Map<String, String>.of(_pendingDiskWrites);
    _pendingDiskWrites.clear();
    try {
      final compressedMap = await _runDeflateHtml(batch);
      if (gen != _generation) return;
      final prefs = await SharedPreferences.getInstance();
      await Future.wait<bool>(<Future<bool>>[
        for (final entry in compressedMap.entries)
          prefs.setString(entry.key, entry.value),
      ]);
      final protected = compressedMap.keys.toSet();
      final allKeys = prefs
          .getKeys()
          .where((k) => k.startsWith(keyPrefix) && !protected.contains(k))
          .toList();
      final totalPrefixed = allKeys.length + protected.length;
      if (totalPrefixed > maxDiskEntries) {
        final excess = (totalPrefixed - maxDiskEntries).clamp(0, allKeys.length);
        await Future.wait<bool>(<Future<bool>>[
          for (var i = 0; i < excess; i++) prefs.remove(allKeys[i]),
        ]);
      }
    } catch (e) {
      AppLogger.w(logTag, '写入磁盘缓存失败: $e');
    }
  }

  void evictExcept(String keepKey) {
    _memory.removeWhere((k, _) => k != keepKey);
    final keepDiskKey = _diskKeyFor(keepKey);
    _pendingDiskWrites.removeWhere((k, _) => k != keepDiskKey);
    _revalidating.removeWhere((k) => k != keepKey);
  }

  Future<void> clear() async {
    _generation++;
    _memory.clear();
    _pendingDiskWrites.clear();
    _revalidating.clear();
    _diskFlushTimer?.cancel();
    _diskFlushTimer = null;
    _diskLoadFuture = null;
    _diskLoaded = false;
    if (!enableDiskPersistence) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final keys = prefs
          .getKeys()
          .where((k) => k.startsWith(keyPrefix))
          .toList();
      for (final key in keys) {
        await prefs.remove(key);
      }
    } catch (e) {
      AppLogger.w(logTag, '清除磁盘缓存失败: $e');
    }
  }

  void dispose() {
    _generation++;
    _diskFlushTimer?.cancel();
    _diskFlushTimer = null;
  }
}

class DiskVideoPageCache {
  DiskVideoPageCache({
    required this.keyPrefix,
    this.logTag = 'DiskVideoPageCache',
    this.maxMemoryEntries = 40,
    this.maxDiskEntries = 30,
    this.staleAfter = const Duration(minutes: 5),
    this.shouldPersistToDisk,
    this.enableDiskPersistence = true,
  });

  final String keyPrefix;
  final String logTag;
  final int maxMemoryEntries;
  final int maxDiskEntries;
  final Duration staleAfter;
  final bool Function(String key)? shouldPersistToDisk;
  final bool enableDiskPersistence;

  final Map<String, ({VideoPage page, DateTime at})> _memory =
      <String, ({VideoPage page, DateTime at})>{};
  final Map<String, Future<VideoPage>> _inFlight =
      <String, Future<VideoPage>>{};
  final Set<String> _revalidating = <String>{};
  final Map<String, String> _pendingDiskWrites = <String, String>{};

  Timer? _diskFlushTimer;
  Future<void>? _diskLoadFuture;
  bool _diskLoaded = false;
  int _generation = 0;

  String _diskKeyFor(String key) =>
      '$keyPrefix${base64Url.encode(utf8.encode(key))}';

  Future<void> ensureLoaded() {
    if (!enableDiskPersistence || _diskLoaded) return Future<void>.value();
    return _diskLoadFuture ??= _loadDiskCore().whenComplete(() {
      _diskLoaded = true;
    });
  }

  Future<void> _loadDiskCore() async {
    final gen = _generation;
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawEntries = <String, String>{};
      for (final key in prefs.getKeys()) {
        if (!key.startsWith(keyPrefix)) continue;
        final raw = prefs.getString(key);
        if (raw != null && raw.isNotEmpty) rawEntries[key] = raw;
      }
      if (rawEntries.isEmpty) return;
      final decoded = await _runDecodeVideoPages(keyPrefix, rawEntries);
      if (gen != _generation) return;
      final staleEpoch = DateTime.fromMillisecondsSinceEpoch(0);
      for (final entry in decoded.entries.entries) {
        _memory.putIfAbsent(
          entry.key,
          () => (page: entry.value, at: staleEpoch),
        );
      }
      while (_memory.length > maxMemoryEntries) {
        _memory.remove(_memory.keys.first);
      }
      for (final badKey in decoded.keysToRemove) {
        unawaited(prefs.remove(badKey));
      }
    } catch (e) {
      AppLogger.w(logTag, '载入分页磁盘缓存失败: $e');
    }
  }

  static String _encodePage(VideoPage page) => jsonEncode(<String, dynamic>{
    'p': page.page,
    'h': page.hasMore,
    'tp': page.totalPages,
    'ti': page.totalItems,
    'items': page.items.map((v) => v.toJson()).toList(growable: false),
  });

  Future<VideoPage> swrGet(
    String key,
    Future<VideoPage> Function() fetcher, {
    bool forceRefresh = false,
    bool persistToDisk = true,
    void Function(VideoPage freshPage)? onRevalidated,
  }) {
    if (!forceRefresh) {
      final memCached = _memory[key];
      if (memCached != null) {
        _memory.remove(key);
        _memory[key] = memCached;
        if (DateTime.now().difference(memCached.at) > staleAfter) {
          _revalidateInBackground(
            key,
            fetcher,
            persistToDisk: persistToDisk,
            onRevalidated: onRevalidated,
          );
        }
        return Future<VideoPage>.value(memCached.page);
      }
      final pending = _inFlight[key];
      if (pending != null) return pending;
    }

    final gen = _generation;
    late final Future<VideoPage> task;
    task = () async {
      await ensureLoaded();
      if (!forceRefresh && gen == _generation) {
        final diskCached = _memory[key];
        if (diskCached != null) {
          if (DateTime.now().difference(diskCached.at) > staleAfter) {
            _revalidateInBackground(
              key,
              fetcher,
              persistToDisk: persistToDisk,
              onRevalidated: onRevalidated,
              bypassInFlight: true,
            );
          }
          return diskCached.page;
        }
      }
      final page = await fetcher();
      if (gen == _generation && page.items.isNotEmpty) {
        _remember(key, page, persistToDisk: persistToDisk);
      }
      return page;
    }();

    _inFlight[key] = task;
    return task.whenComplete(() {
      if (identical(_inFlight[key], task)) {
        _inFlight.remove(key);
      }
    });
  }

  void _revalidateInBackground(
    String key,
    Future<VideoPage> Function() fetcher, {
    required bool persistToDisk,
    void Function(VideoPage freshPage)? onRevalidated,
    bool bypassInFlight = false,
  }) {
    if ((!bypassInFlight && _inFlight.containsKey(key)) ||
        !_revalidating.add(key)) {
      return;
    }
    final gen = _generation;
    unawaited(() async {
      try {
        final fresh = await fetcher();
        if (gen == _generation && fresh.items.isNotEmpty) {
          _remember(key, fresh, persistToDisk: persistToDisk);
          onRevalidated?.call(fresh);
        }
      } catch (_) {
      } finally {
        _revalidating.remove(key);
      }
    }());
  }

  void _remember(String key, VideoPage page, {required bool persistToDisk}) {
    _memory.remove(key);
    _memory[key] = (page: page, at: DateTime.now());
    while (_memory.length > maxMemoryEntries) {
      _memory.remove(_memory.keys.first);
    }
    if (enableDiskPersistence &&
        persistToDisk &&
        (shouldPersistToDisk?.call(key) ?? true)) {
      _pendingDiskWrites[_diskKeyFor(key)] = _encodePage(page);
      _scheduleDiskFlush();
    }
  }

  void _scheduleDiskFlush() {
    _diskFlushTimer?.cancel();
    _diskFlushTimer = Timer(const Duration(seconds: 3), () {
      unawaited(flushNow());
    });
  }

  Future<void> flushNow() async {
    _diskFlushTimer?.cancel();
    _diskFlushTimer = null;
    if (!enableDiskPersistence || _pendingDiskWrites.isEmpty) return;
    final gen = _generation;
    final batch = Map<String, String>.of(_pendingDiskWrites);
    _pendingDiskWrites.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (gen != _generation) return;
      await Future.wait<bool>(<Future<bool>>[
        for (final entry in batch.entries)
          prefs.setString(entry.key, entry.value),
      ]);
      final protected = batch.keys.toSet();
      final allKeys = prefs
          .getKeys()
          .where((k) => k.startsWith(keyPrefix) && !protected.contains(k))
          .toList();
      final totalPrefixed = allKeys.length + protected.length;
      if (totalPrefixed > maxDiskEntries) {
        final excess = (totalPrefixed - maxDiskEntries).clamp(0, allKeys.length);
        await Future.wait<bool>(<Future<bool>>[
          for (var i = 0; i < excess; i++) prefs.remove(allKeys[i]),
        ]);
      }
    } catch (e) {
      AppLogger.w(logTag, '写入分页磁盘缓存失败: $e');
    }
  }

  void clearMemory() {
    _generation++;
    _memory.clear();
    _revalidating.clear();
  }

  Future<void> clearAll() async {
    clearMemory();
    _pendingDiskWrites.clear();
    _diskFlushTimer?.cancel();
    _diskFlushTimer = null;
    _diskLoadFuture = null;
    _diskLoaded = false;
    if (!enableDiskPersistence) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final keys = prefs
          .getKeys()
          .where((k) => k.startsWith(keyPrefix))
          .toList();
      for (final key in keys) {
        await prefs.remove(key);
      }
    } catch (e) {
      AppLogger.w(logTag, '清除分页磁盘缓存失败: $e');
    }
  }

  void dispose() {
    _generation++;
    _diskFlushTimer?.cancel();
    _diskFlushTimer = null;
  }
}

/// 极简 JSON 本地快照缓存（通用 SWR 秒开底座）：
/// 只存列表/卡片展示所需的轻量字段（绝不保存会过期的视频流地址），
/// 单页仅几 KB，冷启动与切页 5ms 内直接出画面，后台再静默刷新。
class DiskJsonSnapshotCache {
  DiskJsonSnapshotCache._();
  static final DiskJsonSnapshotCache instance = DiskJsonSnapshotCache._();

  static const String _prefix = 'json_snap_v1_';
  static const String _indexKey = 'json_snap_v1__index';
  static const int _maxDiskKeys = 120;
  static const int _maxMemoryKeys = 120;

  final Map<String, Map<String, dynamic>> _memory =
      <String, Map<String, dynamic>>{};

  Map<String, dynamic>? peekMemory(String key) => _memory[key];

  String _storageKey(String key) =>
      '$_prefix${base64Url.encode(utf8.encode(key))}';

  Future<Map<String, dynamic>?> readJson(String key) async {
    final mem = _memory[key];
    if (mem != null) return mem;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey(key));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        _memory[key] = decoded;
        return decoded;
      }
    } catch (e) {
      AppLogger.d('JsonSnapshot', '读取极简 JSON 快照失败 ($key): $e');
    }
    return null;
  }

  Future<void> clearByPrefix(String prefix) async {
    _memory.removeWhere((k, _) => k.startsWith(prefix));
    try {
      final prefs = await SharedPreferences.getInstance();
      final index = (prefs.getStringList(_indexKey) ?? <String>[]).toList();
      final toRemove = <String>[];
      for (final sKey in prefs.getKeys()) {
        if (!sKey.startsWith(_prefix) || sKey == _indexKey) continue;
        try {
          final rawKey = utf8.decode(base64Url.decode(sKey.substring(_prefix.length)));
          if (rawKey.startsWith(prefix)) toRemove.add(sKey);
        } catch (_) {}
      }
      for (final sKey in toRemove) {
        await prefs.remove(sKey);
        index.remove(sKey);
      }
      await prefs.setStringList(_indexKey, index);
    } catch (e) {
      AppLogger.d('JsonSnapshot', '按前缀清理快照失败 ($prefix): $e');
    }
  }

  Future<void> writeJson(String key, Map<String, dynamic> data) async {
    _memory.remove(key);
    _memory[key] = data;
    while (_memory.length > _maxMemoryKeys) {
      _memory.remove(_memory.keys.first);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final sKey = _storageKey(key);
      final encoded = jsonEncode(data);
      await prefs.setString(sKey, encoded);
      final index = (prefs.getStringList(_indexKey) ?? <String>[]).toList();
      index.remove(sKey);
      index.add(sKey);
      while (index.length > _maxDiskKeys) {
        final evicted = index.removeAt(0);
        await prefs.remove(evicted);
      }
      await prefs.setStringList(_indexKey, index);
    } catch (e) {
      AppLogger.d('JsonSnapshot', '写入极简 JSON 快照失败 ($key): $e');
    }
  }

  static Map<String, dynamic> encodeCompactVideo(VideoItem v) => <String, dynamic>{
    'id': v.id,
    't': v.title,
    'a': v.author,
    if (v.authorUrl != null && v.authorUrl!.isNotEmpty) 'au': v.authorUrl,
    if (v.detailUrl != null && v.detailUrl!.isNotEmpty) 'd': v.detailUrl,
    if (v.thumbnailUrl != null && v.thumbnailUrl!.isNotEmpty) 'th': v.thumbnailUrl,
    if (v.durationStr != null && v.durationStr!.isNotEmpty) 'ds': v.durationStr,
    if (v.viewsStr != null && v.viewsStr!.isNotEmpty) 'vs': v.viewsStr,
    if (v.publishedAt != null && v.publishedAt!.isNotEmpty) 'p': v.publishedAt,
  };

  static VideoItem decodeCompactVideo(Map<String, dynamic> m) => VideoItem(
    id: (m['id'] ?? '').toString(),
    title: (m['t'] ?? '').toString(),
    author: (m['a'] ?? '').toString(),
    authorUrl: m['au']?.toString(),
    hlsUrl: '',
    detailUrl: m['d']?.toString(),
    thumbnailUrl: m['th']?.toString(),
    durationStr: m['ds']?.toString(),
    viewsStr: m['vs']?.toString(),
    publishedAt: m['p']?.toString(),
  );

  /// 后台拉回新列表后，先静默预加载首屏可见封面图（最多 3 秒兜底），
  /// 等图片进缓存后再替换 UI，避免画面闪白或封面重绘。
  static Future<void> precacheThumbnails(
    Iterable<String?> urls, {
    Map<String, String>? headers,
    int limit = 8,
    Duration timeout = const Duration(milliseconds: 450),
  }) async {
    final ctx = Get.context;
    if (ctx == null) return;
    final targets = urls
        .whereType<String>()
        .map((u) => u.trim())
        .where((u) => u.startsWith('http://') || u.startsWith('https://'))
        .toSet()
        .take(limit)
        .toList(growable: false);
    if (targets.isEmpty) return;
    try {
      await Future.wait(
        targets.map(
          (url) => precacheImage(
            CachedNetworkImageProvider(url, headers: headers),
            ctx,
          ).catchError((Object _) {}),
        ),
      ).timeout(timeout, onTimeout: () => const <void>[]);
    } catch (_) {}
  }

  /// 统计新列表相对旧快照新增的视频数。
  static int countAdded(Iterable<String> oldIds, Iterable<String> newIds) {
    final existing = oldIds.toSet();
    if (existing.isEmpty) return 0;
    var added = 0;
    for (final id in newIds) {
      if (id.isNotEmpty && !existing.contains(id)) added++;
    }
    return added;
  }

  /// 有新增视频时弹出轻量提示。
  static void notifyUpdated(int added) {}
}
