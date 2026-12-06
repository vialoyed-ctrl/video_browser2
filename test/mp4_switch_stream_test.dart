import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_browser/app/services/hanime_mp4_range_proxy.dart';

void main() {
  test('an old MP4 response cannot reclaim a newly selected video', () async {
    final size = 3 * HanimeMp4RangeProxy.chunkSize;
    final body = Uint8List(HanimeMp4RangeProxy.chunkSize);
    final oldSecondStarted = Completer<void>();
    final releaseOld = Completer<void>();
    final oldBlocks = <int>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      final range = HanimeMp4RangeProxy.parseByteRange(
        request.headers.value(HttpHeaders.rangeHeader),
        totalLength: size,
      )!;
      final end = math.min(range.end ?? (size - 1), size - 1);
      final index = range.start ~/ HanimeMp4RangeProxy.chunkSize;
      if (request.uri.path == '/old.mp4') {
        oldBlocks.add(index);
        if (index == 1) {
          if (!oldSecondStarted.isCompleted) oldSecondStarted.complete();
          await releaseOld.future;
        }
      }
      try {
        request.response.statusCode = HttpStatus.partialContent;
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes ${range.start}-$end/$size',
        );
        request.response.contentLength = end - range.start + 1;
        request.response.add(body.sublist(0, end - range.start + 1));
        await request.response.close();
      } catch (_) {}
    });
    final dir = await Directory.systemTemp.createTemp('mp4_switch_');
    final proxy = HanimeMp4RangeProxy.instance;
    final client = Dio();
    try {
      await proxy.close();
      proxy.setPrefetchEnabled(false);
      await proxy.init(cacheDirectory: dir);
      String local(String id) => proxy.getProxiedUrl(
        videoId: id,
        url: 'http://127.0.0.1:${server.port}/$id.mp4',
        referer: 'https://example.test/',
      );
      final old = await client.get<ResponseBody>(
        local('old'),
        options: Options(
          responseType: ResponseType.stream,
          headers: {'Range': 'bytes=0-'},
        ),
      );
      final oldReading = old.data!.stream.drain<void>().catchError((_) {});
      await oldSecondStarted.future.timeout(const Duration(seconds: 5));
      final current = await client.get<List<int>>(
        local('new'),
        options: Options(
          responseType: ResponseType.bytes,
          headers: {'Range': 'bytes=0-0'},
        ),
      );
      expect(current.data, hasLength(1));
      releaseOld.complete();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(
        oldBlocks,
        isNot(contains(2)),
        reason: 'the old response must stop when another video takes ownership',
      );
      await oldReading.timeout(const Duration(seconds: 2), onTimeout: () {});
    } finally {
      if (!releaseOld.isCompleted) releaseOld.complete();
      client.close(force: true);
      await proxy.close();
      await subscription.cancel();
      await server.close(force: true);
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });
}
