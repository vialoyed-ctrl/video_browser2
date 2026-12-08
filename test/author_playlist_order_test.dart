import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:video_browser/app/data/models/video_item.dart';
import 'package:video_browser/app/data/sources/video_source.dart';
import 'package:video_browser/app/modules/player/player_controller.dart';

class FixtureSource implements VideoSource {
  @override
  String get id => 'fixture';
  final requests = <int>[];
  final pending = <Completer<VideoPage>>[];
  @override
  Future<VideoPage> search({
    required SearchQuery query,
    required int page,
    int pageSize = 12,
  }) {
    requests.add(page);
    final c = Completer<VideoPage>();
    pending.add(c);
    return c.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

VideoItem item(String id) =>
    VideoItem(id: id, title: id, author: 'fixture', hlsUrl: '');
VideoPage page(int number, {required bool more, required int total}) =>
    VideoPage(
      items: [item('$number-a'), item('$number-b')],
      page: number,
      hasMore: more,
      totalPages: total,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    Get.testMode = true;
    Get.reset();
  });
  tearDown(Get.reset);

  test('oldest finds real last page then appends towards newest without resetting on reopen', () async {
    final source = Get.put<VideoSource>(FixtureSource()) as FixtureSource;
    final controller = PlayerController();
    addTearDown(controller.onClose);
    controller.video.value = item('1-a');
    final first = controller.loadAuthorPlaylist();
    source.pending[0].complete(page(1, more: true, total: 2));
    await first;
    controller.setPlaylistSortOldestFirst(true);
    await Future<void>.delayed(Duration.zero);
    expect(source.requests, [1, 1]);
    source.pending[1].complete(page(1, more: true, total: 2));
    await Future<void>.delayed(Duration.zero);
    source.pending[2].complete(page(2, more: true, total: 3));
    await Future<void>.delayed(Duration.zero);
    source.pending[3].complete(page(3, more: false, total: 3));
    await Future<void>.delayed(Duration.zero);
    expect(source.requests, [1, 1, 2, 3]);
    expect(controller.drawerPlaylistItems.map((v) => v.id), ['3-b', '3-a']);
    expect(controller.authorPlaylistHasMore.value, isTrue);
    final next = controller.loadAuthorPlaylist(page: 2, append: true);
    source.pending[4].complete(page(2, more: true, total: 3));
    await next;
    expect(controller.drawerPlaylistItems.map((v) => v.id), [
      '3-b',
      '3-a',
      '2-b',
      '2-a',
    ]);
    controller.openPlaylistDrawer();
    await Future<void>.delayed(Duration.zero);
    expect(source.requests, [1, 1, 2, 3, 2]);
  });

  test('switch during append ignores stale result', () async {
    final source = Get.put<VideoSource>(FixtureSource()) as FixtureSource;
    final controller = PlayerController();
    addTearDown(controller.onClose);
    controller.video.value = item('1-a');
    final first = controller.loadAuthorPlaylist();
    source.pending[0].complete(page(1, more: true, total: 2));
    await first;
    final stale = controller.loadAuthorPlaylist(page: 2, append: true);
    controller.setPlaylistSortOldestFirst(true);
    await Future<void>.delayed(Duration.zero);
    source.pending[1].complete(page(2, more: false, total: 2));
    await stale;
    source.pending[2].complete(page(1, more: true, total: 2));
    await Future<void>.delayed(Duration.zero);
    source.pending[3].complete(page(2, more: false, total: 2));
    await Future<void>.delayed(Duration.zero);
    expect(controller.drawerPlaylistItems.map((v) => v.id), ['2-b', '2-a']);
    expect(controller.authorPlaylistLoading.value, isFalse);
  });

  test('failed reverse keeps previous data and exposes retry', () async {
    final source = Get.put<VideoSource>(FixtureSource()) as FixtureSource;
    final controller = PlayerController();
    addTearDown(controller.onClose);
    controller.video.value = item('1-a');
    final first = controller.loadAuthorPlaylist();
    source.pending[0].complete(page(1, more: true, total: 2));
    await first;
    controller.setPlaylistSortOldestFirst(true);
    await Future<void>.delayed(Duration.zero);
    source.pending[1].completeError(StateError('offline'));
    await Future<void>.delayed(Duration.zero);
    expect(controller.authorPlaylistError.value, isNotNull);
    expect(controller.authorPlaylistReplacementFailed.value, isTrue);
    expect(controller.authorPlaylistVideos.map((v) => v.id), ['1-a', '1-b']);
    final retry = controller.loadAuthorPlaylist();
    source.pending[2].complete(page(1, more: false, total: 1));
    await retry;
    expect(controller.authorPlaylistError.value, isNull);
    expect(controller.authorPlaylistReplacementFailed.value, isFalse);
  });
}
