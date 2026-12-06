import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_browser/app/data/sources/site91_source.dart';
import 'package:video_browser/app/data/sources/video_source.dart';
import 'package:video_browser/app/modules/home/home_controller.dart';

class _Source extends Site91Source {
  final requested = <String?>[];
  final responses = <Completer<VideoPage>>[];
  @override
  Future<VideoPage> fetchChannelPage({
    required ChannelType channel,
    String? categoryPath,
    required int page,
    int pageSize = 12,
  }) {
    requested.add(categoryPath);
    final pending = Completer<VideoPage>();
    responses.add(pending);
    return pending.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'a superseded snapshot read never starts an outdated page request',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final source = _Source();
      final controller = HomeController(source);
      final old = controller.loadFirstPage();
      controller.switchChannel(
        ChannelType.video,
        const VideoCategory(id: 'new', name: 'New', path: '/new'),
      );
      await old;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(source.requested, <String?>['/new']);
      source.responses.single.complete(
        VideoPage(items: const [], page: 1, hasMore: false),
      );
      await Future<void>.delayed(Duration.zero);
      controller.onClose();
    },
  );
}
