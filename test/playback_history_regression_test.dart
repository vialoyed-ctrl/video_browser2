import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:video_browser/app/data/models/video_item.dart';
import 'package:video_browser/app/data/sources/hanime1_source.dart';
import 'package:video_browser/app/data/sources/pornhub_source.dart';
import 'package:video_browser/app/data/sources/video_source.dart';
import 'package:video_browser/app/modules/player/player_controller.dart';
import 'package:video_browser/app/services/preload_service.dart';
import 'package:video_browser/app/services/player_service.dart';
import 'package:video_browser/app/services/user_service.dart';

import 'active_player_release_contract_test.dart'
    show ActiveNativePlayers, ReleaseSource, until;

class HistoryHanime extends Hanime1Source {
  final watched = <String>[];
  @override
  Future<void> markWatched(String videoId) async {
    watched.add(videoId);
  }
}

class HistoryPorn extends PornHubSource {
  final watched = <String>[];
  @override
  Future<void> markWatched(String videoId) async {
    watched.add(videoId);
  }
}

class FixtureUser extends UserService {
  final entries = <String>[];
  @override
  void recordHistory(
    VideoItem video, {
    int positionMs = 0,
    int durationMs = 0,
  }) {
    entries.add(video.id);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final isHanime in [true, false]) {
    test(
      'playing ${isHanime ? "Hanime" : "PornHub"} reports to its own source after playback starts',
      () async {
        final previous = VideoPlayerPlatform.instance;
        final native = ActiveNativePlayers();
        VideoPlayerPlatform.instance = native;
        Get.testMode = true;
        final currentSource = Get.put<VideoSource>(ReleaseSource());
        final source = isHanime ? HistoryHanime() : HistoryPorn();
        final watched = isHanime
            ? (source as HistoryHanime).watched
            : (source as HistoryPorn).watched;
        SourceRegistry.register(source);
        final user = Get.put<UserService>(FixtureUser()) as FixtureUser;
        PreloadService.instance.preloadCount.value = 0;
        PlayerService.instance.clearPreplay();
        final c = PlayerController();
        final item = VideoItem(
          id: 'fixture',
          title: 'fixture',
          author: '',
          detailUrl: isHanime
              ? 'https://hanime1.me/watch?v=fixture'
              : 'https://www.pornhub.com/view_video.php?viewkey=fixture',
          hlsUrl: 'https://example.invalid/video.mp4',
        );
        try {
          await c.switchVideo(item);
          await until(() => c.isInitialized.value);
          expect(user.entries, contains('fixture'));
          expect(watched, isEmpty);
          final player = c.videoPlayerController!;
          player.value = player.value.copyWith(
            position: const Duration(seconds: 1),
          );
          expect(watched, isEmpty, reason: 'history must not delay playback');
          await Future<void>.delayed(const Duration(milliseconds: 2200));
          expect(watched, [item.detailUrl]);
          expect(currentSource.id, isNot(isHanime ? 'hanime1' : 'pornhub'));
        } finally {
          c.onClose();
          await until(() => native.active.isEmpty);
          for (final s in native.events.values) {
            await s.close();
          }
          Get.reset();
          VideoPlayerPlatform.instance = previous;
        }
      },
    );
  }
}
