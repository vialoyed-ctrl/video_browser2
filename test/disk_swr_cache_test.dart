import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_browser/app/data/models/video_item.dart';
import 'package:video_browser/app/data/sources/video_source.dart';
import 'package:video_browser/app/services/disk_swr_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DiskHtmlCache', () {
    late DiskHtmlCache cache;

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      cache = DiskHtmlCache(
        keyPrefix: 'test_html_v1_',
        shouldPersistToDisk: (key) => !key.contains('/random'),
      );
    });

    tearDown(() {
      cache.dispose();
    });

    test('persists to disk, restores cold cache immediately, and revalidates',
        () async {
      final initial = await cache.swrGet('/cn', () async => '<html>old</html>');
      expect(initial, '<html>old</html>');
      await cache.flushNow();

      final coldCache = DiskHtmlCache(keyPrefix: 'test_html_v1_');
      addTearDown(coldCache.dispose);

      final revalidated = Completer<String>();
      final restored = await coldCache.swrGet(
        '/cn',
        () async => '<html>fresh</html>',
        onRevalidated: (fresh) {
          if (!revalidated.isCompleted) revalidated.complete(fresh);
        },
      );
      expect(restored, '<html>old</html>');
      expect(await revalidated.future, '<html>fresh</html>');
    });

    test('skips disk write when shouldPersistToDisk returns false', () async {
      await cache.swrGet('/random', () async => '<html>rand</html>');
      await cache.flushNow();
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys().where((k) => k.startsWith('test_html_v1_')),
        isEmpty,
      );
    });

    test('deduplicates concurrent swrGet calls and clear invalidates', () async {
      var calls = 0;
      final gate = Completer<String>();
      final f1 = cache.swrGet('/hots', () {
        calls++;
        return gate.future;
      });
      final f2 = cache.swrGet('/hots', () {
        calls++;
        return gate.future;
      });
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);
      gate.complete('<html>hots</html>');
      expect(await Future.wait<String>([f1, f2]), [
        '<html>hots</html>',
        '<html>hots</html>',
      ]);

      await cache.clear();
      final afterClear = await cache.swrGet('/hots', () async => '<html>2</html>');
      expect(afterClear, '<html>2</html>');
    });
  });

  group('DiskVideoPageCache', () {
    late DiskVideoPageCache pageCache;

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      pageCache = DiskVideoPageCache(keyPrefix: 'test_page_v1_');
    });

    tearDown(() {
      pageCache.dispose();
    });

    test('round-trips VideoPage JSON through disk and skips empty pages',
        () async {
      final empty = await pageCache.swrGet(
        '/empty',
        () async => const VideoPage.empty(),
      );
      expect(empty.items, isEmpty);

      final sample = VideoPage(
        items: const [
          VideoItem(
            id: 'v1',
            title: 'Sample',
            author: 'Creator',
            authorUrl: '/model/creator',
            hlsUrl: '',
            detailUrl: '/view_video.php?viewkey=v1',
            thumbnailUrl: 'https://img.example/1.jpg',
            durationStr: '12:34',
            viewsStr: '1.2M',
            tags: ['HD'],
          ),
        ],
        page: 1,
        hasMore: true,
        totalPages: 5,
        totalItems: 120,
      );

      final first = await pageCache.swrGet('/recommended', () async => sample);
      expect(first.items.single.id, 'v1');
      await pageCache.flushNow();

      final cold = DiskVideoPageCache(keyPrefix: 'test_page_v1_');
      addTearDown(cold.dispose);

      final revalidated = Completer<VideoPage>();
      final restored = await cold.swrGet(
        '/recommended',
        () async => VideoPage(
          items: [sample.items.first.copyWith(title: 'Updated')],
          page: 1,
          hasMore: true,
          totalPages: 5,
          totalItems: 120,
        ),
        onRevalidated: (fresh) {
          if (!revalidated.isCompleted) revalidated.complete(fresh);
        },
      );

      expect(restored.items.single.title, 'Sample');
      expect(restored.items.single.authorUrl, '/model/creator');
      expect(restored.items.single.durationStr, '12:34');
      expect(restored.items.single.viewsStr, '1.2M');
      expect(restored.totalPages, 5);
      expect(restored.totalItems, 120);
      expect((await revalidated.future).items.single.title, 'Updated');

      final forced = await cold.swrGet(
        '/recommended',
        () async => VideoPage(
          items: [sample.items.first.copyWith(title: 'Forced')],
          page: 1,
          hasMore: false,
        ),
        forceRefresh: true,
      );
      expect(forced.items.single.title, 'Forced');
    });
  });
}
