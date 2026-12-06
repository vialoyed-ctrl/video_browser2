import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_browser/app/data/sources/taiav_source.dart';

class _Adapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.path.startsWith('/api/')) {
      return ResponseBody.fromString('{"message":"failed"}', 200);
    }
    return ResponseBody.fromString('<html></html>', 200);
  }

  @override
  void close({bool force = false}) {}
}

class _PendingAdapter implements HttpClientAdapter {
  final requests = <Completer<ResponseBody>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    if (!options.uri.path.startsWith('/api/')) {
      return Future.value(ResponseBody.fromString('<html></html>', 200));
    }
    final pending = Completer<ResponseBody>();
    requests.add(pending);
    return pending.future;
  }

  @override
  void close({bool force = false}) {}
}

class _BothFailAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (!options.uri.path.startsWith('/api/')) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return ResponseBody.fromString('server error', 503);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'stream errors are delivered once and a later request can retry',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final dio = Dio(BaseOptions(baseUrl: 'https://m.taiav.com'))
        ..httpClientAdapter = _Adapter();
      final source = TaiAvSource(dio: dio);
      for (var i = 0; i < 2; i++) {
        await expectLater(
          source.fetchDetail('6af40a8b8fd1718c00281347'),
          throwsStateError,
        );
      }
      await Future<void>.delayed(Duration.zero);
    },
  );
  test('older request cannot remove a newer in-flight refresh', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final adapter = _PendingAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://m.taiav.com'))
      ..httpClientAdapter = adapter;
    final source = TaiAvSource(dio: dio);
    const id = '6af40a8b8fd1718c00281347';
    final first = expectLater(source.fetchDetail(id), throwsStateError);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final second = expectLater(
      source.fetchDetail(id, forceRefresh: true),
      throwsStateError,
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(adapter.requests, hasLength(2));
    adapter.requests.first.complete(
      ResponseBody.fromString('{"message":"old"}', 200),
    );
    await first;
    final third = expectLater(source.fetchDetail(id), throwsStateError);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(adapter.requests, hasLength(2));
    adapter.requests.last.complete(
      ResponseBody.fromString('{"message":"new"}', 200),
    );
    await Future.wait([second, third]);
  });
  test('both stream and detail page failures are handled', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final dio = Dio(BaseOptions(baseUrl: 'https://m.taiav.com'))
      ..httpClientAdapter = _BothFailAdapter();
    final source = TaiAvSource(dio: dio);
    await expectLater(
      source.fetchDetail('6af40a8b8fd1718c00281347', forceRefresh: true),
      throwsA(anything),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
}
