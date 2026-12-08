import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_browser/app/data/models/hanime1_models.dart';
import 'package:video_browser/app/data/models/video_item.dart';
import 'package:video_browser/app/data/sources/hanime1_source.dart';
import 'package:video_browser/app/data/sources/pornhub_source.dart';
import 'package:video_browser/app/data/sources/video_source.dart';
import 'package:video_browser/app/modules/hanime1/hanime1_controller.dart';
import 'package:video_browser/app/modules/player/player_controller.dart';
import 'package:video_browser/app/modules/pornhub/pornhub_controller.dart';
import 'package:video_browser/app/services/hanime1_auth_service.dart';
import 'package:video_browser/app/services/hanime1_web_session.dart';
import 'package:video_browser/app/services/pornhub_auth_service.dart';

VideoItem item(String id) =>
    VideoItem(id: id, title: id, author: '', hlsUrl: '');

class HanimeHistorySource extends Hanime1Source {
  int calls = 0;
  final forced = <bool>[];
  @override
  Future<Hanime1UserTabPage> fetchUserTabPage(
    String uid,
    String tabKey, {
    int page = 1,
    String sort = 'latest',
    bool forceRefresh = false,
  }) async {
    calls++;
    forced.add(forceRefresh);
    return Hanime1UserTabPage(
      items: [item('video-$calls')],
      page: 1,
      hasMore: false,
    );
  }
}

class PornHistorySource extends PornHubSource {
  int calls = 0;
  @override
  Future<VideoPage> fetchHistory({int page = 1}) async {
    calls++;
    return VideoPage(items: [item('video-$calls')], page: 1, hasMore: false);
  }
}

class HanimeAuthFixture extends Hanime1AuthService {
  @override
  String get cookieHeader => 'session=fixture-session';
}

class BrowserAuthFixture extends Hanime1AuthService {
  final calls = <Uri>[];
  @override
  bool get usesBrowserSession => true;
  @override
  Future<Hanime1AccountPage> fetchBrowserWatchPage(Uri uri) async {
    calls.add(uri);
    return (status: 200, path: '/watch', html: 'ok');
  }
}

class HistoryAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancel,
  ) async {
    requests.add(options);
    return ResponseBody.fromString('ok', 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
  });
  tearDown(Get.reset);

  test(
    'Hanime history refreshes when newly watched and retains cache otherwise',
    () async {
      final auth = Get.put(Hanime1AuthService());
      auth.isLoggedIn.value = true;
      auth.userId.value = 'fixture-history-user';
      final source = HanimeHistorySource();
      final controller = Get.put(Hanime1Controller(source));
      await controller.loadUserTab('histories');
      await controller.loadUserTab('histories');
      expect(source.calls, 1);
      controller.markHistoryDirty();
      await controller.loadUserTab('histories');
      expect(source.calls, 2);
      expect(source.forced, [false, true]);
      expect(controller.userTabPages['histories']!.items.single.id, 'video-2');
    },
  );

  test(
    'PornHub history refreshes when newly watched and retains cache otherwise',
    () async {
      final auth = Get.put(PornHubAuthService());
      auth.isLoggedIn.value = true;
      auth.username.value = 'fixture-history-user';
      final source = PornHistorySource();
      final controller = Get.put(PornHubController(source));
      await controller.loadHistory();
      await controller.loadHistory();
      expect(source.calls, 1);
      controller.markHistoryDirty();
      await controller.loadHistory();
      expect(source.calls, 2);
      expect(controller.history.single.id, 'video-2');
    },
  );

  test('Hanime history report uses the logged-in session', () async {
    final auth = Get.put<Hanime1AuthService>(HanimeAuthFixture());
    auth.isLoggedIn.value = true;
    final adapter = HistoryAdapter();
    final source = Hanime1Source(dio: Dio()..httpClientAdapter = adapter);
    await source.markWatched('https://hanime1.me/watch?v=fixture');
    expect(adapter.requests.single.uri.queryParameters['v'], 'fixture');
    expect(
      '${adapter.requests.single.headers['Cookie'] ?? adapter.requests.single.headers['cookie']}',
      contains('fixture-session'),
    );
  });

  test('Hanime browser login reports through browser session', () async {
    final auth =
        Get.put<Hanime1AuthService>(BrowserAuthFixture()) as BrowserAuthFixture;
    auth.isLoggedIn.value = true;
    final adapter = HistoryAdapter();
    final source = Hanime1Source(dio: Dio()..httpClientAdapter = adapter);
    await source.markWatched('https://hanime1.me/watch?v=fixture');
    expect(auth.calls.single.queryParameters['v'], 'fixture');
    expect(adapter.requests, isEmpty);
  });

  test('forced Hanime history reload bypasses the source cache', () async {
    final auth = Get.put<Hanime1AuthService>(HanimeAuthFixture());
    auth.isLoggedIn.value = true;
    final adapter = HistoryAdapter();
    final source = Hanime1Source(dio: Dio()..httpClientAdapter = adapter);
    await source.fetchUserTabPage('123', 'histories');
    await source.fetchUserTabPage('123', 'histories');
    expect(adapter.requests.length, 1);
    await source.fetchUserTabPage('123', 'histories', forceRefresh: true);
    expect(adapter.requests.length, 2);
  });

  test('returning from player refreshes an already visible history', () async {
    final auth = Get.put(PornHubAuthService());
    auth.isLoggedIn.value = true;
    auth.username.value = 'fixture-visible-history';
    final source = PornHistorySource();
    final controller = Get.put(PornHubController(source));
    await controller.loadHistory();
    controller.currentTabIndex.value = 3;
    controller.mineSectionIndex.value = 3;
    controller.markHistoryDirty();
    PlayerController().onClose();
    for (var i = 0; i < 50 && controller.historyDirty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(source.calls, 2);
    expect(controller.history.single.id, 'video-2');
  });
}
