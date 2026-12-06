import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_browser/app/modules/hanime1/hanime1_controller.dart';
import 'package:video_browser/app/services/hanime1_auth_service.dart';

import 'support/hanime_list_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('subscription snapshot is not shared across accounts', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    Get.testMode = true;
    final auth = Get.put(Hanime1AuthService());
    auth.isLoggedIn.value = true;
    auth.userId.value = 'race-user-A';
    final source = HanimeListFixture();
    final controller = Get.put(Hanime1Controller(source));
    try {
      final first = controller.loadSubscriptions(forceRefresh: true);
      expect(source.subRequests, hasLength(1));
      source.subRequests[0].complete(fixtureSubscriptions('private-A', 1));
      await first;
      expect(controller.subVideos.first.id, 'private-A-0');
      auth.userId.value = 'race-user-B';
      final second = controller.loadSubscriptions();
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(
        controller.subVideos,
        isEmpty,
        reason: 'another account must never see the previous account snapshot',
      );
      expect(source.subRequests, hasLength(2));
      source.subRequests[1].complete(fixtureSubscriptions('private-B', 1));
      await second;
      expect(controller.subVideos.first.id, 'private-B-0');
    } finally {
      Get.reset();
    }
  });
}
