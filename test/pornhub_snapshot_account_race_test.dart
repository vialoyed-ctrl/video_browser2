import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_browser/app/data/models/pornhub_models.dart';
import 'package:video_browser/app/data/sources/pornhub_source.dart';
import 'package:video_browser/app/data/sources/video_source.dart';
import 'package:video_browser/app/modules/pornhub/pornhub_controller.dart';
import 'package:video_browser/app/services/pornhub_auth_service.dart';

class _Source extends PornHubSource {
  int requests = 0;
  @override
  Future<VideoPage> fetchFavorites({int page = 1}) async {
    requests++;
    return const VideoPage.empty();
  }

  @override
  Future<VideoPage> fetchHistory({int page = 1}) async {
    requests++;
    return const VideoPage.empty();
  }

  @override
  Future<List<PornHubPlaylist>> fetchUserPlaylists({int page = 1}) async {
    requests++;
    return [];
  }

  @override
  Future<List<PornHubPlaylist>> fetchPublicPlaylists({
    int page = 1,
    bool forceRefresh = false,
  }) async {
    requests++;
    return [];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final section in ['favorites', 'history', 'saved', 'public']) {
    test('switching account cancels $section snapshot loading', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      Get.testMode = true;
      final auth = Get.put(PornHubAuthService());
      auth.isLoggedIn.value = true;
      auth.username.value = 'old-user-$section';
      final source = _Source();
      final controller = Get.put(PornHubController(source));
      try {
        final operation = switch (section) {
          'favorites' => controller.loadFavorites(),
          'history' => controller.loadHistory(),
          'saved' => controller.loadMyPlaylists(),
          _ => controller.loadPublicPlaylists(),
        };
        auth.username.value = 'new-user-$section';
        await operation;
        expect(
          source.requests,
          0,
          reason: 'old account operation must not resume after account switch',
        );
      } finally {
        Get.reset();
      }
    });
  }
}
