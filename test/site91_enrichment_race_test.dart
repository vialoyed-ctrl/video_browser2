import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_browser/app/data/models/video_item.dart';
import 'package:video_browser/app/data/sources/video_source.dart';
import 'package:video_browser/app/data/sources/site91_source.dart';
import 'package:video_browser/app/data/sources/site91md_source.dart';

class _SequentialHtmlAdapter implements HttpClientAdapter {
  _SequentialHtmlAdapter(this.responses);

  final List<String> responses;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final idx = calls < responses.length ? calls : responses.length - 1;
    calls++;
    return ResponseBody.fromString(
      responses[idx],
      200,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'Site91 older background enrichment cannot overwrite refreshed detail cache',
    () async {
      final oldCompleter = Completer<VideoDetail>();
      var parseCalls = 0;
      final adapter = _SequentialHtmlAdapter([
        '<html><video id="video-play" data-src="https://cdn.example.com/old.m3u8"></video></html>',
        '<html><video id="video-play" data-src="https://cdn.example.com/new.m3u8"></video></html>',
      ]);
      final dio = Dio()..httpClientAdapter = adapter;
      final source = Site91Source(
        baseUrl: 'https://www.91porny.com',
        dio: dio,
        detailParser: (detailUrl, html, quickUrl) {
          parseCalls++;
          if (parseCalls == 1) return oldCompleter.future;
          return Future.value(
            VideoDetail(
              video: VideoItem(
                id: detailUrl,
                title: 'Fresh 91 Title',
                author: 'NewAuthor',
                hlsUrl: quickUrl ?? '',
                detailUrl: detailUrl,
              ),
              variants: [
                VideoVariant(label: '原画 (Auto)', url: quickUrl ?? ''),
              ],
            ),
          );
        },
      );
      const id = 'https://www.91porny.com/video/view/race91';

      final old = await source.fetchDetail(id);
      final oldEnrichment = source.waitForDetailEnrichment(id);
      expect(old!.video.hlsUrl, 'https://cdn.example.com/old.m3u8');

      final fresh = await source.fetchDetail(id, forceRefresh: true);
      expect(fresh!.video.hlsUrl, 'https://cdn.example.com/new.m3u8');
      final freshEnriched = await source.waitForDetailEnrichment(id);
      expect(freshEnriched!.video.title, 'Fresh 91 Title');

      oldCompleter.complete(
        VideoDetail(
          video: const VideoItem(
            id: id,
            title: 'Stale 91 Title',
            author: 'OldAuthor',
            hlsUrl: 'https://cdn.example.com/old.m3u8',
            detailUrl: id,
          ),
          variants: const [
            VideoVariant(
              label: '原画 (Auto)',
              url: 'https://cdn.example.com/old.m3u8',
            ),
          ],
        ),
      );
      expect(await oldEnrichment, isNull);
      expect(source.getCachedHlsUrl(id), 'https://cdn.example.com/new.m3u8');
      final cached = await source.fetchDetail(id);
      expect(cached!.video.hlsUrl, 'https://cdn.example.com/new.m3u8');
      expect(cached.video.title, 'Fresh 91 Title');
    },
  );

  test(
    'Site91Md older background enrichment cannot overwrite refreshed detail cache',
    () async {
      final oldCompleter =
          Completer<({Map<String, dynamic>? info, String? jsonError, String titleFromPage, List<VideoItem> relatedVideos, int matchedContainers})>();
      var parseCalls = 0;
      final adapter = _SequentialHtmlAdapter([
        '<html><script>var player_aaaa={"url":"https://cdn.example.com/md-old.m3u8","vod_data":{"vod_name":""}};</script></html>',
        '<html><script>var player_aaaa={"url":"https://cdn.example.com/md-new.m3u8","vod_data":{"vod_name":""}};</script></html>',
      ]);
      final dio = Dio()..httpClientAdapter = adapter;
      final source = Site91MdSource(
        baseUrl: 'https://www.91md.me',
        dio: dio,
        detailPageParser: (html, baseUrl) {
          parseCalls++;
          if (parseCalls == 1) return oldCompleter.future;
          return Future.value((
            info: null,
            titleFromPage: 'Fresh MD Title',
            relatedVideos: const <VideoItem>[],
            jsonError: null,
            matchedContainers: 0,
          ));
        },
      );
      const id = 'https://www.91md.me/vodplay/123-1-1.html';

      final old = await source.fetchDetail(id);
      final oldEnrichment = source.waitForDetailEnrichment(id);
      expect(old!.video.hlsUrl, 'https://cdn.example.com/md-old.m3u8');

      final fresh = await source.fetchDetail(id, forceRefresh: true);
      expect(fresh!.video.hlsUrl, 'https://cdn.example.com/md-new.m3u8');
      final freshEnriched = await source.waitForDetailEnrichment(id);
      expect(freshEnriched!.video.title, 'Fresh MD Title');

      oldCompleter.complete((
        info: null,
        titleFromPage: 'Stale MD Title',
        relatedVideos: const <VideoItem>[],
        jsonError: null,
        matchedContainers: 0,
      ));
      expect(await oldEnrichment, isNull);
      expect(source.getCachedHlsUrl(id), 'https://cdn.example.com/md-new.m3u8');
      final cached = await source.fetchDetail(id);
      expect(cached!.video.hlsUrl, 'https://cdn.example.com/md-new.m3u8');
      expect(cached.video.title, 'Fresh MD Title');
    },
  );
}
