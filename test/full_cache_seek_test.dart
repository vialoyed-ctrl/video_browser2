import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_browser/app/data/models/video_item.dart';
import 'package:video_browser/app/services/hls_cache_proxy.dart';

void main() {
  test('full HLS cache survives seek and temporary playback pause', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('hls_full_cache_');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => dir.path);
    final start = Completer<void>();
    final release = Completer<void>();
    final requested = <int>[];
    final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final originSub = origin.listen((request) async {
      if (request.uri.path == '/index.m3u8') {
        request.response.write('#EXTM3U\n#EXT-X-TARGETDURATION:6\n');
        for (var i = 0; i < 24; i++) {
          request.response.write('#EXTINF:6,\n/$i.ts\n');
        }
        request.response.write('#EXT-X-ENDLIST\n');
      } else {
        final index = int.parse(request.uri.pathSegments.last.split('.').first);
        requested.add(index);
        if (requested.length >= 3 && !start.isCompleted) start.complete();
        if (index < 3) await release.future;
        request.response.add(List<int>.filled(2048, index));
      }
      try {
        await request.response.close();
      } catch (_) {}
    });
    final proxy = HlsCacheProxy.instance;
    var bufferedFromStart = Duration.zero;
    proxy.onProgressUpdate = (_, _, buffered) => bufferedFromStart = buffered;
    await proxy.init();
    final url = 'http://127.0.0.1:${origin.port}/index.m3u8';
    final item = VideoItem(
      id: 'full-cache-test',
      title: '',
      author: '',
      hlsUrl: url,
    );
    final client = HttpClient();
    try {
      final response = await (await client.getUrl(
        Uri.parse(proxy.getProxiedPlayUrl(url, item: item)),
      )).close();
      await utf8.decoder.bind(response).join();
      await start.future.timeout(const Duration(seconds: 5));
      proxy.setPlaybackPaused(true);
      proxy.prioritizeSeek(
        item.id,
        const Duration(seconds: 120),
        const Duration(seconds: 144),
      );
      release.complete();
      final deadline = DateTime.now().add(const Duration(seconds: 8));
      while (proxy.accelerationProgress.value < 1 &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(proxy.accelerationProgress.value, 1);
      expect(bufferedFromStart, const Duration(seconds: 144));
      expect(requested.toSet().length, 24);
      expect(
        requested.where((i) => i < 3).length,
        3,
        reason: 'seek must not cancel and restart the existing downloads',
      );
    } finally {
      if (!release.isCompleted) release.complete();
      proxy.stopCurrentAcceleration();
      proxy.onProgressUpdate = null;
      client.close(force: true);
      await originSub.cancel();
      await origin.close(force: true);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });
}
