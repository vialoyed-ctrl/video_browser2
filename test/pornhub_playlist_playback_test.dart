import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:video_browser/app/data/models/video_item.dart';
import 'package:video_browser/app/data/sources/pornhub_source.dart';
import 'package:video_browser/app/data/sources/video_source.dart';
import 'package:video_browser/app/modules/player/player_controller.dart';
import 'package:video_browser/app/modules/pornhub/pornhub_controller.dart';

class _FakePornHubSource extends PornHubSource {
  final List<(String id, int page)> guestPlaylistRequests = [];
  final List<(String id, int page)> personalPlaylistRequests = [];
  final List<(String path, int page)> creatorRequests = [];

  @override
  Future<VideoPage> fetchPlaylistVideos(String playlistId, {int page = 1}) async {
    guestPlaylistRequests.add((playlistId, page));
    if (page == 1) {
      return VideoPage(
        items: [
          _phVideo('ph1', author: 'Author A'),
          _phVideo('ph2', author: 'Author B'),
        ],
        page: 1,
        hasMore: true,
        totalPages: 3,
      );
    }
    if (page == 2) {
      return VideoPage(
        items: [
          _phVideo('ph3', author: 'Author C'),
        ],
        page: 2,
        hasMore: true,
        totalPages: 3,
      );
    }
    return VideoPage(
      items: [
        _phVideo('ph4', author: 'Author D'),
      ],
      page: 3,
      hasMore: false,
      totalPages: 3,
    );
  }

  @override
  Future<VideoPage> fetchPersonalPlaylistVideos(
    String playlistId, {
    int page = 1,
  }) async {
    personalPlaylistRequests.add((playlistId, page));
    throw StateError('Should not use authenticated personal playlist request');
  }

  @override
  Future<VideoPage> fetchCreatorVideos(String path, {int page = 1}) async {
    creatorRequests.add((path, page));
    throw StateError('Should not load creator playlist when opened from playlist');
  }
}

VideoItem _phVideo(String id, {String author = '', String? authorUrl}) =>
    VideoItem(
      id: id,
      title: id,
      author: author,
      authorUrl: authorUrl,
      detailUrl: 'https://cn.pornhub.com/view_video.php?viewkey=$id',
      hlsUrl: '',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    Get.testMode = true;
    Get.reset();
  });

  tearDown(() {
    Get.reset();
  });

  test('PlayerController auto-continues loading all PornHub playlist pages anonymously', () async {
    final source = _FakePornHubSource();
    SourceRegistry.register(source);
    Get.put<VideoSource>(source);

    final controller = PlayerController(pornHubPlaylistId: '98765')
      ..pornHubPlaylistAutoLoadDelay = const Duration(milliseconds: 10);
    addTearDown(controller.onClose);

    // Even with empty author/authorUrl, playlist mode loads page 1 and continuously loads pages 2 & 3 anonymously.
    controller.video.value = _phVideo('ph1');
    await controller.loadAuthorPlaylist(page: 1, append: false);

    // Wait for background auto-continuation to finish remaining pages.
    for (var i = 0; i < 20 && controller.authorPlaylistHasMore.value; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    expect(source.guestPlaylistRequests, [
      ('98765', 1),
      ('98765', 2),
      ('98765', 3),
    ]);
    expect(source.personalPlaylistRequests, isEmpty);
    expect(source.creatorRequests, isEmpty);
    expect(controller.drawerPlaylistItems.map((v) => v.id), ['ph1', 'ph2', 'ph3', 'ph4']);
    expect(controller.authorPlaylistHasMore.value, isFalse);

    // Switching to another video by a different author keeps the same playlist without reloading.
    controller.video.value = _phVideo('ph2', author: 'Author B', authorUrl: '/model/author-b');
    controller.openPlaylistDrawer();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(source.guestPlaylistRequests, [
      ('98765', 1),
      ('98765', 2),
      ('98765', 3),
    ]);
    expect(source.creatorRequests, isEmpty);
    expect(controller.prevPlaylistVideo?.id, 'ph1');
    expect(controller.nextPlaylistVideo?.id, 'ph3');
  });

  test('PornHubController loads mine playlist videos anonymously', () async {
    final source = _FakePornHubSource();
    SourceRegistry.register(source);
    final ctrl = PornHubController(source);
    addTearDown(ctrl.onClose);

    await ctrl.loadPlaylistVideos('54321', force: true);
    expect(source.guestPlaylistRequests, [('54321', 1)]);
    expect(source.personalPlaylistRequests, isEmpty);
    expect(ctrl.playlistVideos.map((v) => v.id), ['ph1', 'ph2']);

    await ctrl.loadMorePlaylistVideos();
    expect(source.guestPlaylistRequests, [('54321', 1), ('54321', 2)]);
    expect(source.personalPlaylistRequests, isEmpty);
    expect(ctrl.playlistVideos.map((v) => v.id), ['ph1', 'ph2', 'ph3']);
  });

  test('PlayerController reverse-loads PornHub playlist from real last page backwards when estimated tail is empty', () async {
    final source = _EmptyTailPornHubSource();
    SourceRegistry.register(source);
    Get.put<VideoSource>(source);

    final controller = PlayerController(pornHubPlaylistId: '77777')
      ..pornHubPlaylistAutoLoadDelay = const Duration(milliseconds: 10);
    addTearDown(controller.onClose);

    controller.video.value = _phVideo('p1-a');
    controller.setPlaylistSortOldestFirst(true);
    await controller.loadAuthorPlaylist(page: 1, append: false);

    for (var i = 0; i < 20 && controller.authorPlaylistHasMore.value; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    // Page 1 reported totalPages=3, page 3 was empty -> stepped back to page 2 -> auto-loaded page 1.
    expect(source.guestPlaylistRequests, [
      ('77777', 1),
      ('77777', 3),
      ('77777', 2),
      ('77777', 1),
    ]);
    expect(controller.drawerPlaylistItems.map((v) => v.id), [
      'p2-b',
      'p2-a',
      'p1-b',
      'p1-a',
    ]);
    expect(controller.authorPlaylistHasMore.value, isFalse);
    expect(controller.authorPlaylistError.value, isNull);
  });

  test('PlayerController reverse-loads PornHub creator playlist from last page backwards', () async {
    final source = _CreatorPornHubSource();
    SourceRegistry.register(source);
    Get.put<VideoSource>(source);

    final controller = PlayerController();
    addTearDown(controller.onClose);

    controller.video.value = _phVideo(
      'c1-a',
      author: 'CreatorX',
      authorUrl: '/model/creator-x',
    );
    controller.setPlaylistSortOldestFirst(true);
    await controller.loadAuthorPlaylist(page: 1, append: false);

    expect(source.creatorRequests, [('/model/creator-x', 1), ('/model/creator-x', 2)]);
    expect(controller.drawerPlaylistItems.map((v) => v.id), ['c2-b', 'c2-a']);
    expect(controller.authorPlaylistHasMore.value, isTrue);

    await controller.loadAuthorPlaylist(page: 1, append: true);
    expect(controller.drawerPlaylistItems.map((v) => v.id), [
      'c2-b',
      'c2-a',
      'c1-b',
      'c1-a',
    ]);
    expect(controller.authorPlaylistHasMore.value, isFalse);
  });
}

class _EmptyTailPornHubSource extends PornHubSource {
  final List<(String id, int page)> guestPlaylistRequests = [];

  @override
  Future<VideoPage> fetchPlaylistVideos(String playlistId, {int page = 1}) async {
    guestPlaylistRequests.add((playlistId, page));
    if (page == 1) {
      return VideoPage(
        items: [_phVideo('p1-a'), _phVideo('p1-b')],
        page: 1,
        hasMore: true,
        totalPages: 3,
      );
    }
    if (page == 2) {
      return VideoPage(
        items: [_phVideo('p2-a'), _phVideo('p2-b')],
        page: 2,
        hasMore: true,
        totalPages: 3,
      );
    }
    return const VideoPage(items: [], page: 3, hasMore: false, totalPages: 3);
  }
}

class _CreatorPornHubSource extends PornHubSource {
  final List<(String path, int page)> creatorRequests = [];

  @override
  Future<VideoPage> fetchCreatorVideos(String path, {int page = 1}) async {
    creatorRequests.add((path, page));
    if (page == 1) {
      return VideoPage(
        items: [_phVideo('c1-a', author: 'CreatorX'), _phVideo('c1-b', author: 'CreatorX')],
        page: 1,
        hasMore: true,
        totalPages: 2,
      );
    }
    return VideoPage(
      items: [_phVideo('c2-a', author: 'CreatorX'), _phVideo('c2-b', author: 'CreatorX')],
      page: 2,
      hasMore: false,
      totalPages: 2,
    );
  }
}
