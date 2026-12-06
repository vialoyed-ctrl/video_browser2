import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_browser/app/data/sources/taiav_source.dart';

class DelayedDetailAdapter implements HttpClientAdapter {
  final oldHtml = Completer<ResponseBody>();
  int streams = 0;
  int pages = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    if (options.uri.path.startsWith('/api/')) {
      streams++;
      return Future.value(
        ResponseBody.fromString(
          '{"m3u8":"https://cdn.example.com/$streams.m3u8"}',
          200,
        ),
      );
    }
    pages++;
    if (pages == 1) return oldHtml.future;
    return Future.value(
      ResponseBody.fromString('<html><title>New</title></html>', 200),
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'older background parsing cannot replace refreshed stream cache',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final adapter = DelayedDetailAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://m.taiav.com'))
        ..httpClientAdapter = adapter;
      final source = TaiAvSource(dio: dio);
      const id = '6af40a8b8fd1718c00281347';
      final old = await source.fetchDetail(id);
      final oldEnrichment = source.waitForDetailEnrichment(id);
      expect(old!.video.hlsUrl, 'https://cdn.example.com/1.m3u8');
      final fresh = await source.fetchDetail(id, forceRefresh: true);
      expect(fresh!.video.hlsUrl, 'https://cdn.example.com/2.m3u8');
      await source.waitForDetailEnrichment(id);
      adapter.oldHtml.complete(
        ResponseBody.fromString('<html><title>Old</title></html>', 200),
      );
      expect(await oldEnrichment, isNull, reason: 'superseded enrichment must not update its waiting caller');
      expect(source.getCachedHlsUrl(id), 'https://cdn.example.com/2.m3u8');
      expect(
        (await source.fetchDetail(id))!.video.hlsUrl,
        'https://cdn.example.com/2.m3u8',
      );
    },
  );
}
