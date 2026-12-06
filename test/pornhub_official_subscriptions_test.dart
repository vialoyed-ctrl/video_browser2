import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:video_browser/app/data/models/video_item.dart';
import 'package:video_browser/app/data/models/pornhub_models.dart';
import 'package:video_browser/app/data/sources/pornhub_source.dart';
import 'package:video_browser/app/data/sources/video_source.dart';
import 'package:video_browser/app/modules/pornhub/pornhub_controller.dart';
import 'package:video_browser/app/services/pornhub_auth_service.dart';

VideoItem item(String id) =>
    VideoItem(id: id, title: id, author: '', hlsUrl: '');
VideoPage page(
  int number,
  List<String> ids, {
  bool more = true,
  String? error,
}) => VideoPage(
  items: ids.map(item).toList(),
  page: number,
  hasMore: more,
  totalPages: more ? number + 1 : number,
  summary: error,
);

class FeedFixture extends PornHubSource {
  final requests = <({int page, Completer<VideoPage> result})>[];
  @override
  Future<VideoPage> fetchSubscriptionsFeed({int page = 1}) {
    final pending = Completer<VideoPage>();
    requests.add((page: page, result: pending));
    return pending.future;
  }

  @override
  Future<VideoPage> fetchCreatorVideos(String creatorPath, {int page = 1}) =>
      throw StateError('all-subscriptions must use the account page');
}

class FixtureAuth extends PornHubAuthService {
  @override
  String get cookieHeader => 'session=fixture-only';
}

class FixtureAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final n = int.tryParse(options.uri.queryParameters['page'] ?? '') ?? 1;
    final html =
        '<ul><li class="pcVideoListItem" data-video-vkey="v$n"><a title="Video $n" href="/view_video.php?viewkey=v$n">Video $n</a></li></ul>${n == 1 ? '<a href="/subscriptions?page=2">2</a>' : '<a href="/video?page=3">unrelated</a>'}';
    return ResponseBody.fromString(
      html,
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class SubscriptionFixture extends FeedFixture {
  int creatorRequests = 0;
  @override
  Future<List<PornHubSubscription>> fetchSubscribedCreators(
    String userName,
  ) async {
    creatorRequests++;
    throw const PornHubRequestException();
  }
}

class StatusAdapter implements HttpClientAdapter {
  StatusAdapter(this.status, {this.body = '', this.location});
  final int status;
  final String body;
  final String? location;
  int calls = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        if (location != null) 'location': [location!],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    Get.testMode = true;
    final auth = FixtureAuth()
      ..isLoggedIn.value = true
      ..username.value = 'fixture';
    Get.put<PornHubAuthService>(auth);
  });
  tearDown(Get.reset);
  test('account page uses cookies and official page parameter', () async {
    final adapter = FixtureAdapter();
    final source = PornHubSource(dio: Dio()..httpClientAdapter = adapter);
    final first = await source.fetchSubscriptionsFeed();
    final second = await source.fetchSubscriptionsFeed(page: 2);
    expect(adapter.requests.map((r) => r.uri.path), [
      '/subscriptions',
      '/subscriptions',
    ]);
    expect(
      adapter.requests.first.headers['Cookie'],
      contains('session=fixture-only'),
    );
    expect(adapter.requests.last.uri.queryParameters['page'], '2');
    expect(first.items.single.id, 'v1');
    expect(first.hasMore, isTrue);
    expect(second.items.single.id, 'v2');
    expect(second.hasMore, isFalse);
  });
  test(
    'official pages append in website order and jump to requested page',
    () async {
      final source = FeedFixture();
      final c = PornHubController(source);
      final a = c.loadFeed(reset: true);
      expect(source.requests.map((e) => e.page), [1]);
      source.requests[0].result.complete(page(1, ['old', 'new']));
      await a;
      expect(c.feedVideos.map((e) => e.id), ['old', 'new']);
      final b = c.loadMoreFeed();
      source.requests[1].result.complete(page(2, ['new', 'next']));
      await b;
      expect(c.feedVideos.map((e) => e.id), ['old', 'new', 'next']);
      expect(c.feedPage, 2);
      final jump = c.jumpFeedPage(5);
      expect(source.requests.last.page, 5);
      source.requests.last.result.complete(page(5, ['five'], more: false));
      await jump;
      expect(c.feedVideos.map((e) => e.id), ['five']);
      expect(c.feedPage, 5);
      expect(c.feedHasMore, false);
      c.onClose();
    },
  );
  test(
    'failed page keeps old content and retry requests the same page',
    () async {
      final source = FeedFixture();
      final c = PornHubController(source);
      final first = c.loadFeed(reset: true);
      source.requests.last.result.complete(page(1, ['old']));
      await first;
      final more = c.loadMoreFeed();
      source.requests.last.result.complete(
        page(2, [], error: PornHubSource.forbiddenFailureMessage),
      );
      await more;
      expect(c.feedVideos.single.id, 'old');
      expect(c.feedError.value, PornHubSource.forbiddenFailureMessage);
      expect(c.feedPage, 1);
      final retry = c.loadMoreFeed();
      expect(source.requests.last.page, 2);
      source.requests.last.result.complete(page(2, ['new'], more: false));
      await retry;
      expect(c.feedVideos.map((e) => e.id), ['old', 'new']);
      c.onClose();
    },
  );
  test(
    'login redirect, rate limit, and verification stop after one request',
    () async {
      for (final scenario in [
        (
          StatusAdapter(302, location: '/login'),
          PornHubSource.loginRequiredMessage,
        ),
        (StatusAdapter(429), PornHubSource.rateLimitFailureMessage),
        (StatusAdapter(403), PornHubSource.forbiddenFailureMessage),
        (StatusAdapter(401), PornHubSource.loginRequiredMessage),
        (
          StatusAdapter(200, body: 'leastFactor document.cookie'),
          PornHubSource.verificationFailureMessage,
        ),
      ]) {
        final source = PornHubSource(
          dio: Dio()..httpClientAdapter = scenario.$1,
        );
        final result = await source.fetchSubscriptionsFeed();
        expect(result.summary, scenario.$2);
        expect(scenario.$1.calls, 1);
      }
    },
  );

  test('rapid jumps serialize requests and skip superseded pages', () async {
    final source = FeedFixture();
    final c = PornHubController(source);
    final first = c.loadFeed(reset: true);
    final oldJump = c.jumpFeedPage(2);
    final latestJump = c.jumpFeedPage(3);
    expect(source.requests.map((e) => e.page), [1]);
    source.requests.first.result.complete(page(1, ['stale']));
    await Future<void>.delayed(Duration.zero);
    expect(source.requests.map((e) => e.page), [1, 3]);
    source.requests.last.result.complete(page(3, ['latest'], more: false));
    await Future.wait([first, oldJump, latestJump]);
    expect(c.feedVideos.single.id, 'latest');
    expect(c.feedPage, 3);
    c.onClose();
  });

  test('failed jump retries the requested page', () async {
    final source = FeedFixture();
    final c = PornHubController(source);
    final first = c.loadFeed(reset: true);
    source.requests.last.result.complete(page(1, ['old']));
    await first;
    final jump = c.jumpFeedPage(4);
    source.requests.last.result.complete(
      page(4, [], error: PornHubSource.rateLimitFailureMessage),
    );
    await jump;
    expect(c.feedVideos.single.id, 'old');
    final retry = c.retryFeed();
    expect(source.requests.last.page, 4);
    source.requests.last.result.complete(page(4, ['new'], more: false));
    await retry;
    expect(c.feedPage, 4);
    c.onClose();
  });
  test('official feed loads even if creator sidebar fails', () async {
    final source = SubscriptionFixture();
    final c = PornHubController(source);
    final task = c.loadSubscriptions();
    expect(source.requests.map((e) => e.page), [1]);
    source.requests.single.result.complete(page(1, ['official']));
    await task;
    expect(c.feedVideos.single.id, 'official');
    expect(source.creatorRequests, 1);
    c.onClose();
  });
  test('rate-limited official feed does not start sidebar request', () async {
    final source = SubscriptionFixture();
    final c = PornHubController(source);
    final task = c.loadSubscriptions();
    expect(source.requests.map((e) => e.page), [1]);
    source.requests.single.result.complete(
      page(1, [], error: PornHubSource.rateLimitFailureMessage),
    );
    await task;
    expect(source.creatorRequests, 0);
    expect(c.feedError.value, PornHubSource.rateLimitFailureMessage);
    c.onClose();
  });
  test('manual refresh waits for current page then reloads page one', () async {
    final source = SubscriptionFixture();
    final c = PornHubController(source);
    final first = c.loadFeed(reset: true);
    source.requests.last.result.complete(page(1, ['old']));
    await first;
    final more = c.loadMoreFeed();
    final refresh = c.loadSubscriptions(refresh: true);
    expect(source.requests.map((e) => e.page), [1, 2]);
    source.requests.last.result.complete(page(2, ['second']));
    await more;
    await Future<void>.delayed(Duration.zero);
    expect(source.requests.map((e) => e.page), [1, 2, 1]);
    source.requests.last.result.complete(page(1, ['fresh'], more: false));
    await refresh;
    expect(c.feedVideos.single.id, 'fresh');
    c.onClose();
  });

  test('automatic entry after a rate limit does not request sidebar', () async {
    final source = SubscriptionFixture();
    final c = PornHubController(source);
    final initial = c.loadFeed(reset: true);
    source.requests.last.result.complete(page(1, ['old']));
    await initial;
    final more = c.loadMoreFeed();
    source.requests.last.result.complete(
      page(2, [], error: PornHubSource.rateLimitFailureMessage),
    );
    await more;
    await c.loadSubscriptions();
    expect(source.creatorRequests, 0);
    expect(source.requests.length, 2);
    c.onClose();
  });
}
