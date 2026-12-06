import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_browser/app/data/models/hanime1_models.dart';
import 'package:video_browser/app/data/models/video_item.dart';
import 'package:video_browser/app/data/sources/hanime1_source.dart';
import 'package:video_browser/app/data/sources/video_source.dart';
import 'package:video_browser/app/modules/hanime1/hanime1_controller.dart';
import 'package:video_browser/app/modules/search/search_controller.dart';
import 'package:video_browser/app/services/hanime1_auth_service.dart';
import 'package:video_browser/app/services/preload_service.dart';

class DelayedHanimeSource extends Hanime1Source {
  final tabs = <String, Completer<Hanime1UserTabPage>>{};
  final homes = <Completer<Hanime1HomeData?>>[];
  final searches = <String, Completer<VideoPage>>{};
  @override
  Future<Hanime1UserTabPage> fetchUserTabPage(
    String uid,
    String key, {
    int page = 1,
    String sort = 'latest',
    bool forceRefresh = false,
  }) => (tabs['$uid:$key:$page'] = Completer<Hanime1UserTabPage>()).future;
  @override
  Future<Hanime1HomeData?> fetchHomeStructured({
    bool forceRefresh = false,
    void Function(Hanime1HomeData)? onRevalidated,
  }) {
    final result = Completer<Hanime1HomeData?>();
    homes.add(result);
    return result.future;
  }

  @override
  Future<VideoPage> search({
    required SearchQuery query,
    required int page,
    int pageSize = 12,
  }) => (searches[query.keyword] = Completer<VideoPage>()).future;
}

VideoItem item(String id) =>
    VideoItem(id: id, title: id, author: '', hlsUrl: '');
Hanime1UserTabPage page(String id, {int index = 1, bool more = false}) =>
    Hanime1UserTabPage(items: [item(id)], page: index, hasMore: more);
Future<void> waitFor(bool Function() ready) async {
  for (var i = 0; i < 100 && !ready(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(ready(), isTrue, reason: 'Request did not start');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Hanime1AuthService auth;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PreloadService.instance.preloadCount.value = 0;
    Get.testMode = true;
    auth = Get.put(
      Hanime1AuthService()
        ..isLoggedIn.value = true
        ..userId.value = 'old',
    );
  });
  tearDown(Get.reset);

  test('old account response cannot enter the new account cache', () async {
    final source = DelayedHanimeSource();
    final controller = Hanime1Controller(source);
    final old = controller.loadUserTab('likes');
    await waitFor(() => source.tabs.containsKey('old:likes:1'));
    auth.userId.value = 'new';
    final current = controller.loadUserTab('likes');
    await waitFor(() => source.tabs.containsKey('new:likes:1'));
    source.tabs['new:likes:1']!.complete(page('new'));
    await current;
    source.tabs['old:likes:1']!.complete(page('old'));
    await old;
    expect(controller.userTabPages['likes']!.items.single.id, 'new');
    expect(controller.loadingUserTab.value, '');
    controller.onClose();
  });

  test('refresh supersedes an in-flight append of the previous page', () async {
    final source = DelayedHanimeSource();
    final ctrl = Hanime1Controller(source);
    final first = ctrl.loadUserTab('likes');
    await waitFor(() => source.tabs.containsKey('old:likes:1'));
    source.tabs['old:likes:1']!.complete(page('first', more: true));
    await first;
    final next = ctrl.loadMoreUserTab('likes');
    await waitFor(() => source.tabs.containsKey('old:likes:2'));
    final previous = source.tabs['old:likes:1'];
    final refresh = ctrl.loadUserTab('likes', force: true);
    await waitFor(() => source.tabs['old:likes:1'] != previous);
    source.tabs['old:likes:1']!.complete(page('refreshed', more: true));
    await refresh;
    source.tabs['old:likes:2']!.complete(page('stale page', index: 2));
    await next;
    expect(ctrl.userTabPages['likes']!.items.map((v) => v.id), ['refreshed']);
    ctrl.onClose();
  });

  test('closing the controller prevents late home and search writes', () async {
    final source = DelayedHanimeSource();
    final home = Hanime1Controller(source);
    final pending = home.loadHomeData();
    await waitFor(() => source.homes.isNotEmpty);
    home.onClose();
    source.homes.single.complete(
      const Hanime1HomeData(
        genreTabs: [],
        hero: null,
        sections: [Hanime1Section(title: 'stale', morePath: '', items: [])],
      ),
    );
    await pending;
    expect(home.homeData.value, isNull);
    final search = SearchController(source)..keyword.value = 'pending';
    final query = search.runSearch();
    await waitFor(() => source.searches.containsKey('pending'));
    search.onClose();
    source.searches['pending']!.complete(
      VideoPage(items: [item('late')], page: 1, hasMore: false),
    );
    await query;
    expect(search.results, isEmpty);
  });
}
