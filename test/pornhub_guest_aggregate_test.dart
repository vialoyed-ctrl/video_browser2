import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:video_browser/app/data/models/pornhub_models.dart';
import 'package:video_browser/app/data/models/video_item.dart';
import 'package:video_browser/app/data/sources/pornhub_source.dart';
import 'package:video_browser/app/data/sources/video_source.dart';
import 'package:video_browser/app/modules/pornhub/pornhub_controller.dart';

class GuestFeedSource extends PornHubSource {
  final calls = <String>[];

  @override
  Future<VideoPage> fetchCreatorVideos(String creatorPath, {int page = 1}) async {
    calls.add('$creatorPath:$page');
    final isFirst = creatorPath == '/model/a';
    final id = isFirst ? 'a$page' : 'b$page';
    final date = isFirst ? '2026-01-01' : '2026-02-01';
    return VideoPage(
      items: [VideoItem(id: id, title: id, author: 'a', hlsUrl: '', publishedAt: date)],
      page: page,
      hasMore: page == 1,
    );
  }

  @override
  Future<VideoPage> fetchSubscriptionsFeed({int page = 1}) =>
      throw StateError('account feed must not be used');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('aggregate loads at most four creators before showing results', () async {
    Get.testMode = true;
    final source = GuestFeedSource();
    final controller = PornHubController(source);
    controller.subscriptions.assignAll([
      for (var i = 0; i < 6; i++)
        PornHubSubscription(name: 'creator $i', path: '/model/$i'),
    ]);
    addTearDown(() {
      controller.onClose();
      Get.reset();
    });

    await controller.loadFeed(reset: true);
    expect(source.calls, [
      '/model/0:1', '/model/1:1', '/model/2:1', '/model/3:1',
    ]);
    await controller.loadMoreFeed();
    expect(source.calls.skip(4), [
      '/model/4:1', '/model/5:1', '/model/0:2', '/model/1:2',
    ]);
  });

  test('all subscriptions aggregate guest creator pages and paginate', () async {
    Get.testMode = true;
    final source = GuestFeedSource();
    final controller = PornHubController(source);
    controller.subscriptions.assignAll(const [
      PornHubSubscription(name: 'a', path: '/model/a'),
      PornHubSubscription(name: 'b', path: '/model/b'),
    ]);
    addTearDown(() {
      controller.onClose();
      Get.reset();
    });

    await controller.loadFeed(reset: true);
    expect(controller.feedVideos.map((v) => v.id), ['b1', 'a1']);
    expect(controller.feedHasMore, isTrue);
    await controller.loadMoreFeed();
    expect(controller.feedVideos.map((v) => v.id), ['b1', 'b2', 'a1', 'a2']);
    expect(controller.feedHasMore, isFalse);
    expect(source.calls, ['/model/a:1', '/model/b:1', '/model/a:2', '/model/b:2']);
  });
}
