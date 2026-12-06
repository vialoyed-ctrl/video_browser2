import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_browser/app/services/hanime_mp4_range_proxy.dart';
import 'package:video_browser/app/services/video_cache_key.dart';

void main() {
  group('HanimeMp4RangeProxy byte ranges', () {
    test('parses bounded and open-ended byte ranges', () {
      final bounded = HanimeMp4RangeProxy.parseByteRange('bytes=512-1023');
      expect(bounded?.start, 512);
      expect(bounded?.end, 1023);

      final openEnded = HanimeMp4RangeProxy.parseByteRange('bytes=1048576-');
      expect(openEnded?.start, 1048576);
      expect(openEnded?.end, isNull);
    });

    test('resolves suffix ranges when the file length is known', () {
      final suffix = HanimeMp4RangeProxy.parseByteRange(
        'bytes=-128',
        totalLength: 1000,
      );
      expect(suffix?.start, 872);
      expect(suffix?.end, 999);
    });

    test('rejects malformed, reversed, and out-of-file ranges', () {
      expect(HanimeMp4RangeProxy.parseByteRange('bytes=abc-4'), isNull);
      expect(HanimeMp4RangeProxy.parseByteRange('bytes=10-9'), isNull);
      expect(
        HanimeMp4RangeProxy.parseByteRange('bytes=1000-', totalLength: 1000),
        isNull,
      );
    });
  });

  test('recognizes direct MP4 URLs with query parameters', () {
    expect(
      HanimeMp4RangeProxy.isMp4Url(
        'https://vdownload.example/123-1080p.mp4?token=abc',
      ),
      isTrue,
    );
    expect(
      HanimeMp4RangeProxy.isMp4Url('https://cdn.example/live.m3u8'),
      isFalse,
    );
  });

  test(
    'serves seek ranges from cached MP4 bytes and deduplicates requests',
    () async {
      final proxy = HanimeMp4RangeProxy.instance;
      final cacheDirectory = await Directory.systemTemp.createTemp(
        'hanime-mp4-range-test-',
      );
      final bytes = Uint8List.fromList(
        List<int>.generate(
          3 * HanimeMp4RangeProxy.chunkSize + 12,
          (i) => i % 251,
        ),
      );
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = Dio();
      var upstreamRangeRequests = 0;
      var upstreamWithoutRange = 0;
      final originSubscription = origin.listen((request) {
        unawaited(() async {
          final range = request.headers.value(HttpHeaders.rangeHeader);
          final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range ?? '');
          if (match == null) {
            upstreamWithoutRange++;
            request.response.statusCode = HttpStatus.ok;
            request.response.contentLength = bytes.length;
            request.response.add(bytes);
            await request.response.close();
            return;
          }
          upstreamRangeRequests++;
          final start = int.parse(match.group(1)!);
          final end = math.min(int.parse(match.group(2)!), bytes.length - 1);
          await Future<void>.delayed(const Duration(milliseconds: 100));
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${bytes.length}',
          );
          request.response.headers.contentLength = end - start + 1;
          request.response.add(bytes.sublist(start, end + 1));
          await request.response.close();
        }());
      });

      try {
        proxy.setPrefetchEnabled(false);
        await proxy.init(cacheDirectory: cacheDirectory);
        final upstreamUrl = 'http://127.0.0.1:${origin.port}/sample.mp4';
        final localUrl = proxy.getProxiedUrl(
          url: upstreamUrl,
          videoId: 'range-test',
          referer: 'https://hanime1.me/watch?v=range-test',
        );
        final start = HanimeMp4RangeProxy.chunkSize + 17;
        final end = start + 31;

        Future<Response<List<int>>> fetch(int from, int to) => client.get(
          localUrl,
          options: Options(
            responseType: ResponseType.bytes,
            headers: <String, String>{'Range': 'bytes=$from-$to'},
          ),
        );

        final responses = await Future.wait(<Future<Response<List<int>>>>[
          fetch(start, end),
          fetch(start + 4, end + 4),
        ]);

        expect(upstreamRangeRequests, 1);
        expect(responses[0].statusCode, HttpStatus.partialContent);
        expect(
          responses[0].headers.value(HttpHeaders.contentRangeHeader),
          'bytes $start-$end/${bytes.length}',
        );
        expect(responses[0].data, bytes.sublist(start, end + 1));
        expect(responses[1].data, bytes.sublist(start + 4, end + 5));
        final crossStart = HanimeMp4RangeProxy.chunkSize - 100;
        final crossEnd = HanimeMp4RangeProxy.chunkSize + 100;
        final cross = await fetch(crossStart, crossEnd);
        expect(cross.headers.value(HttpHeaders.contentRangeHeader),
            'bytes $crossStart-$crossEnd/${bytes.length}');
        expect(cross.data, bytes.sublist(crossStart, crossEnd + 1));
        final full = await client.get<List<int>>(localUrl,
            options: Options(responseType: ResponseType.bytes));
        expect(full.statusCode, HttpStatus.ok);
        expect(full.data, bytes);
        expect(upstreamWithoutRange, 0,
            reason: 'an initial MP4 request should also populate the range cache');
      } finally {
        client.close(force: true);
        await proxy.close();
        await originSubscription.cancel();
        await origin.close(force: true);
        if (await cacheDirectory.exists()) {
          await cacheDirectory.delete(recursive: true);
        }
      }
    },
  );

  test('fills a small MP4 into the bounded cache in the background', () async {
    final proxy = HanimeMp4RangeProxy.instance;
    final cacheDirectory = await Directory.systemTemp.createTemp(
      'hanime-mp4-full-cache-test-',
    );
    final bytes = Uint8List.fromList(
      List<int>.generate(
        3 * HanimeMp4RangeProxy.chunkSize + 12,
        (index) => index % 251,
      ),
    );
    final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = Dio();
    var upstreamRangeRequests = 0;
    final originSubscription = origin.listen((request) {
      unawaited(() async {
        final match = RegExp(r'^bytes=(\d+)-(\d+)$')
            .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
        if (match == null) {
          request.response.statusCode = HttpStatus.badRequest;
          await request.response.close();
          return;
        }
        upstreamRangeRequests++;
        final start = int.parse(match.group(1)!);
        final end = math.min(int.parse(match.group(2)!), bytes.length - 1);
        request.response.statusCode = HttpStatus.partialContent;
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/${bytes.length}',
        );
        request.response.contentLength = end - start + 1;
        request.response.add(bytes.sublist(start, end + 1));
        await request.response.close();
      }());
    });

    try {
      proxy.setPrefetchEnabled(true);
      await proxy.init(cacheDirectory: cacheDirectory);
      final upstreamUrl = 'http://127.0.0.1:${origin.port}/small.mp4';
      final localUrl = proxy.getProxiedUrl(
        url: upstreamUrl,
        videoId: 'full-cache-test',
        referer: 'https://hanime1.me/watch?v=full-cache-test',
      );
      final chunkDirectory = Directory(
        '${cacheDirectory.path}/${videoCacheKey('full-cache-test\n$upstreamUrl')}',
      );
      await proxy.prefetchInitial(
        videoId: 'full-cache-test',
        url: upstreamUrl,
        referer: 'https://hanime1.me/watch?v=full-cache-test',
      );

      final deadline = DateTime.now().add(const Duration(seconds: 5));
      var cachedChunkCount = 0;
      while (cachedChunkCount < 4 && DateTime.now().isBefore(deadline)) {
        if (await chunkDirectory.exists()) {
          cachedChunkCount = await chunkDirectory
              .list()
              .where((entry) => entry is File && entry.path.endsWith('.bin'))
              .length;
        }
        if (cachedChunkCount >= 4) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(upstreamRangeRequests, 4);
      expect(cachedChunkCount, 4);

      final seekStart = 3 * HanimeMp4RangeProxy.chunkSize;
      final response = await client.get<List<int>>(
        localUrl,
        options: Options(
          responseType: ResponseType.bytes,
          headers: <String, String>{
            HttpHeaders.rangeHeader: 'bytes=$seekStart-',
          },
        ),
      );
      expect(response.statusCode, HttpStatus.partialContent);
      expect(response.data, bytes.sublist(seekStart));
      expect(
        upstreamRangeRequests,
        4,
        reason: 'A seek into a fully cached small video must stay local',
      );
    } finally {
      client.close(force: true);
      await proxy.close();
      proxy.setPrefetchEnabled(false);
      await originSubscription.cancel();
      await origin.close(force: true);
      if (await cacheDirectory.exists()) {
        await cacheDirectory.delete(recursive: true);
      }
    }
  });

  test('full MP4 cache continues through pause and seek', () async {
    const chunkCount = 14;
    final bytes = List<int>.generate(
      chunkCount * HanimeMp4RangeProxy.chunkSize,
      (index) => (index * 17) & 0xff,
    );
    final requestedChunks = <int>[];
    final inFlight = Completer<void>();
    final release = Completer<void>();
    var cachedFraction = 0.0;
    final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final originSub = origin.listen((request) async {
      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      final parsed = HanimeMp4RangeProxy.parseByteRange(
        rangeHeader,
        totalLength: bytes.length,
      )!;
      final end = parsed.end ?? (bytes.length - 1);
      final index = parsed.start ~/ HanimeMp4RangeProxy.chunkSize;
      requestedChunks.add(index);
      if (requestedChunks.contains(1) && requestedChunks.contains(2) &&
          !inFlight.isCompleted) {
        inFlight.complete();
      }
      if (index == 1 || index == 2) await release.future;
      request.response.statusCode = HttpStatus.partialContent;
      request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      request.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes ${parsed.start}-$end/${bytes.length}',
      );
      request.response.contentLength = end - parsed.start + 1;
      request.response.add(bytes.sublist(parsed.start, end + 1));
      await request.response.close();
    });

    final cacheDir = await Directory.systemTemp.createTemp('hanime_window_');
    final proxy = HanimeMp4RangeProxy.instance;
    try {
      await proxy.close();
      proxy.setPrefetchEnabled(true);
      proxy.setPlaybackPaused(false);
      proxy.setAppBackgrounded(false);
      await proxy.init(cacheDirectory: cacheDir);

      final upstreamUrl =
          'http://127.0.0.1:${origin.port}/watch/window-test.mp4';
      proxy.onProgressUpdate = (_, fraction) => cachedFraction = fraction;
      await proxy.prefetchInitial(
        videoId: 'window-test',
        url: upstreamUrl,
        referer: 'https://hanime1.me/watch?v=window-test',
      );
      await inFlight.future.timeout(const Duration(seconds: 5));
      // Warming the next item must not switch or cancel the active download.
      await proxy.prefetchInitial(
        videoId: 'next-video',
        url: 'http://127.0.0.1:${origin.port}/watch/next.mp4',
        referer: 'https://hanime1.me/watch?v=next-video',
        firstChunkOnly: true,
      );
      // Scrubbing pauses the player; the cache must still reach the end.
      proxy.setPlaybackPaused(true);
      proxy.prioritizeSeek(
        'window-test',
        const Duration(seconds: 110),
        const Duration(seconds: 140),
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(requestedChunks.contains(11), isFalse,
          reason: 'intermediate drag positions must not start speculative ranges');
      release.complete();
      final deadline = DateTime.now().add(const Duration(seconds: 8));
      while (cachedFraction < 1 && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(cachedFraction, 1);
      expect(requestedChunks.where((i) => i == 1).length, 1);
      expect(requestedChunks.where((i) => i == 2).length, 1);
    } finally {
      if (!release.isCompleted) release.complete();
      proxy.onProgressUpdate = null;
      proxy.setPlaybackPaused(false);
      proxy.setAppBackgrounded(false);
      await proxy.close();
      proxy.setPrefetchEnabled(false);
      await originSub.cancel();
      await origin.close(force: true);
      if (await cacheDir.exists()) {
        await cacheDir.delete(recursive: true);
      }
    }
  });
}
