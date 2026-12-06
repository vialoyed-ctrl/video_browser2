import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:video_browser/app/data/models/video_item.dart';
import 'package:video_browser/app/data/sources/pornhub_source.dart';
import 'package:video_browser/app/data/sources/video_source.dart';
import 'package:video_browser/app/modules/pornhub/pornhub_controller.dart';
import 'package:video_browser/app/services/pornhub_auth_service.dart';

class FeedSource extends PornHubSource {
  final calls = <String>[];
  @override
  Future<VideoPage> fetchSubscriptionsFeed({int page = 1}) async {
    calls.add('official:$page');
    return VideoPage(
      items: [
        VideoItem(
          id: 'official$page',
          title: 'official',
          author: '',
          hlsUrl: '',
        ),
      ],
      page: page,
      hasMore: page == 1,
    );
  }

  @override
  Future<VideoPage> fetchCreatorVideos(String path, {int page = 1}) async {
    calls.add('$path:$page');
    return VideoPage(
      items: [
        VideoItem(id: 'creator$page', title: 'creator', author: '', hlsUrl: ''),
      ],
      page: page,
      hasMore: false,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('all subscriptions uses only official account pages', () async {
    Get.testMode = true;
    final source = FeedSource();
    final controller = PornHubController(source);
    await controller.loadFeed(reset: true);
    expect(source.calls, ['official:1']);
    await controller.loadMoreFeed();
    expect(source.calls, ['official:1', 'official:2']);
    expect(controller.feedVideos.map((v) => v.id), ['official1', 'official2']);
    expect(controller.feedHasMore, false);
    controller.onClose();
    Get.reset();
  });
  test('logged-out account feed does not start a request', () async {
    Get.testMode = true;
    final auth = Get.put(PornHubAuthService());
    expect(auth.isLoggedIn.value, false);
    final result = await PornHubSource().fetchSubscriptionsFeed();
    expect(result.summary, PornHubSource.loginRequiredMessage);
    Get.reset();
  });
}
