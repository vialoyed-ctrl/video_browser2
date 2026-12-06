import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_browser/app/data/models/video_item.dart';
import 'package:video_browser/app/data/sources/site91_source.dart';
import 'package:video_browser/app/data/sources/site91md_source.dart';
import 'package:video_browser/app/data/sources/taiav_source.dart';
import 'package:video_browser/app/data/sources/video_source.dart';
import 'package:video_browser/app/modules/player/player_controller.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final FutureOr<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async =>
      await handler(options);

  @override
  void close({bool force = false}) {}
}

VideoItem _item(String id, {String? detailUrl, String? publishedAt}) => VideoItem(
  id: id,
  title: 'Video $id',
  author: 'Author',
  hlsUrl: 'https://cdn.example.com/$id.m3u8',
  detailUrl: detailUrl,
  publishedAt: publishedAt,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    Get.testMode = true;
    Get.reset();
    SourceRegistry.register(Site91Source());
    SourceRegistry.register(Site91MdSource(baseUrl: 'https://91md.me'));
    SourceRegistry.register(TaiAvSource(baseUrl: 'https://m.taiav.com'));
  });

  tearDown(() {
    Get.reset();
  });

  test('setPlaylistSortOldestFirst reverses nextPlaylistVideo and resets stale preload target', () {
    final controller = PlayerController();
    final v0 = _item('v0', detailUrl: 'https://91porny.com/video/view/v0');
    final v1 = _item('v1', detailUrl: 'https://91porny.com/video/view/v1');
    final v2 = _item('v2', detailUrl: 'https://91porny.com/video/view/v2');

    controller.video.value = v1;
    controller.authorPlaylistVideos.assignAll(<VideoItem>[v0, v1, v2]);
    controller.nextPreloadVideoId.value = v2.id;
    controller.nextPreloadProgress.value = 1.0;

    expect(controller.playlistSortOldestFirst.value, isFalse);
    expect(controller.drawerPlaylistItems.map((e) => e.id).toList(), <String>['v0', 'v1', 'v2']);
    expect(controller.nextPlaylistVideo?.id, equals('v2'));
    expect(controller.prevPlaylistVideo?.id, equals('v0'));

    controller.setPlaylistSortOldestFirst(true);

    expect(controller.playlistSortOldestFirst.value, isTrue);
    expect(controller.drawerPlaylistItems.map((e) => e.id).toList(), <String>['v2', 'v1', 'v0']);
    expect(controller.nextPlaylistVideo?.id, equals('v0'));
    expect(controller.prevPlaylistVideo?.id, equals('v2'));
    expect(controller.nextPreloadVideoId.value, isEmpty);
    expect(controller.nextPreloadProgress.value, 0.0);

    controller.onClose();
  });

  test('drawerPlaylistItems sorts all loaded items globally by publishedAt with null fallback', () {
    final controller = PlayerController();
    final mid = _item('mid', publishedAt: '2026-05-10');
    final oldest = _item('oldest', publishedAt: '2026-01-02');
    final newest = _item('newest', publishedAt: '2026-11-20');
    final undated1 = _item('u1');
    final undated2 = _item('u2');

    controller.video.value = mid;
    controller.authorPlaylistVideos.assignAll(<VideoItem>[mid, undated1, oldest, newest, undated2]);

    expect(
      controller.drawerPlaylistItems.map((e) => e.id).toList(),
      <String>['newest', 'mid', 'oldest', 'u1', 'u2'],
    );

    controller.setPlaylistSortOldestFirst(true);
    expect(
      controller.drawerPlaylistItems.map((e) => e.id).toList(),
      <String>['oldest', 'mid', 'newest', 'u2', 'u1'],
    );

    controller.onClose();
  });

  test('TaiAvSource waitForDetailEnrichment delivers parsed relatedVideos after quickDetail', () async {
    const cleanId = '6af40a8b8fd1718c00281347';
    const relatedId = '7bc51b9c9fe2829d11392458';
    const html = '''
<!DOCTYPE html>
<html>
<head><title>测试影片 - TaiAV</title></head>
<body>
  <div class="uk-grid movie-list">
    <div class="movie-card" data-id='"$relatedId"'>
      <a href="/cn/movie/$relatedId">
        <img src="/uploads/thumbs/rel.jpg" alt="推荐影片1" />
      </a>
      <span class="duration">08:20</span>
    </div>
  </div>
</body>
</html>
''';
    final dio = Dio(BaseOptions(baseUrl: 'https://m.taiav.com'));
    dio.httpClientAdapter = _StubAdapter((options) async {
      if (options.uri.path.contains('/api/')) {
        return ResponseBody.fromString(
          '{"m3u8":"https://cdn.taiav.com/stream/$cleanId.m3u8"}',
          200,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>['application/json'],
          },
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return ResponseBody.fromString(
        html,
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
        },
      );
    });

    final source = TaiAvSource(dio: dio, baseUrl: 'https://m.taiav.com');
    final quick = await source.fetchDetail('https://m.taiav.com/cn/movie/$cleanId');
    expect(quick, isNotNull);
    expect(quick!.video.hlsUrl, contains(cleanId));
    expect(quick.relatedVideos, isEmpty);

    final enriched = await source.waitForDetailEnrichment('https://m.taiav.com/cn/movie/$cleanId');
    expect(enriched, isNotNull);
    expect(enriched!.relatedVideos.map((v) => v.id).toList(), <String>[relatedId]);
  });

  test('Site91MdSource waitForDetailEnrichment delivers parsed relatedVideos after quickDetail', () async {
    const detailPath = '/index.php/vod/play/id/40636/sid/1/nid/1.html';
    const html = '''
<!DOCTYPE html>
<html>
<body>
  <script>var player_aaaa={"flag":"play","encrypt":0,"url":"https://cdn.91md.me/40636/index.m3u8","vod_data":{"vod_name":"91麻豆测试"}};</script>
  <span class="title">91麻豆测试</span>
  <div class="sugetVideo">
    <ul>
      <li>
        <p class="img"><img src="/cover101.jpg" alt="麻豆推荐1"><a href="/index.php/vod/play/id/101/sid/1/nid/1.html"></a></p>
        <p>麻豆推荐1</p>
        <p><i>10-05</i><strong>638观看</strong></p>
      </li>
      <li>
        <p class="img"><img src="/cover102.jpg" alt="麻豆推荐2"><a href="/index.php/vod/play/id/102/sid/1/nid/1.html"></a></p>
        <p>麻豆推荐2</p>
        <p><i>10-06</i><strong>999观看</strong></p>
      </li>
    </ul>
  </div>
</body>
</html>
''';
    final dio = Dio(BaseOptions(baseUrl: 'https://91md.me'));
    dio.httpClientAdapter = _StubAdapter((options) async {
      return ResponseBody.fromString(
        html,
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
        },
      );
    });

    final source = Site91MdSource(baseUrl: 'https://91md.me', dio: dio);
    await source.restoreSelectedDomain();
    final quick = await source.fetchDetail('https://91md.me$detailPath');
    expect(quick, isNotNull);
    expect(quick!.video.hlsUrl, equals('https://cdn.91md.me/40636/index.m3u8'));
    expect(quick.relatedVideos, isEmpty);

    final enriched = await source.waitForDetailEnrichment('https://91md.me$detailPath');
    expect(enriched, isNotNull);
    expect(enriched!.relatedVideos.length, equals(2));
    expect(enriched.relatedVideos.first.title, equals('麻豆推荐1'));
  });

  test('PlayerController locks TaiAV and 91md recommendations into playlist and keeps it across next video', () {
    for (final domain in <String>['https://m.taiav.com/cn/movie', 'https://91md.me/index.php/vod/play/id']) {
      final controller = PlayerController();
      final owner = _item('100', detailUrl: '$domain/100');
      final relA = _item('101', detailUrl: '$domain/101');
      final relB = _item('102', detailUrl: '$domain/102');
      final relC = _item('103', detailUrl: '$domain/103');

      controller.video.value = owner;
      controller.applyRelatedForTest(owner, <VideoItem>[relA, relB, relC]);

      expect(
        controller.lockedRelatedPlaylist.map((v) => v.id).toList(),
        <String>['100', '101', '102', '103'],
      );
      expect(
        controller.drawerPlaylistItems.map((v) => v.id).toList(),
        <String>['100', '101', '102', '103'],
      );
      expect(
        controller.relatedVideos.map((v) => v.id).toList(),
        <String>['101', '102', '103'],
      );
      expect(controller.nextPlaylistVideo?.id, equals('101'));

      // 模拟点击下一个视频 relA 后，新的详情返回了不同的推荐列表
      controller.video.value = relA;
      final otherX = _item('999', detailUrl: '$domain/999');
      controller.applyRelatedForTest(relA, <VideoItem>[otherX]);

      expect(
        controller.lockedRelatedPlaylist.map((v) => v.id).toList(),
        <String>['100', '101', '102', '103'],
      );
      expect(
        controller.drawerPlaylistItems.map((v) => v.id).toList(),
        <String>['100', '101', '102', '103'],
      );
      expect(
        controller.relatedVideos.map((v) => v.id).toList(),
        <String>['100', '102', '103'],
      );
      expect(controller.nextPlaylistVideo?.id, equals('102'));
      expect(controller.prevPlaylistVideo?.id, equals('100'));

      controller.onClose();
    }
  });
}
