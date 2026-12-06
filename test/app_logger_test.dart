import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_browser/app/core/app_logger.dart';

void main() {
  setUp(AppLogger.clear);

  test('redacts private credentials from exported diagnostics', () {
    AppLogger.i(
      'Auth',
      'login user@example.com stream https://media.example/video.mp4?secure=secret123&quality=720',
    );
    AppLogger.e(
      'Request',
      'request failed',
      'Authorization: Bearer bearer-secret',
    );

    final exported = AppLogger.exportAll();
    expect(exported, contains('[email]'));
    expect(exported, contains('secure=[redacted]'));
    expect(exported, contains('quality=720'));
    expect(exported, isNot(contains('user@example.com')));
    expect(exported, isNot(contains('secret123')));
    expect(exported, isNot(contains('bearer-secret')));
  });

  test('recovers cleanly when application.log.jsonl contains malformed UTF-8', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final tempDir = await Directory.systemTemp.createTemp('app_logger_utf8_');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getApplicationSupportDirectory') {
        return tempDir.path;
      }
      return null;
    });
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    });

    final logFile = File('${tempDir.path}${Platform.pathSeparator}application.log.jsonl');
    final validLine = '${jsonEncode(LogEntry(time: DateTime.now(), level: LogLevel.info, tag: 'Test', message: 'ok').toJson())}\n';
    await logFile.writeAsBytes(<int>[
      ...utf8.encode(validLine),
      0xFF, 0xFE, 0xC3, 0x28, 0x0A,
    ]);

    await AppLogger.initialize();
    expect(AppLogger.logs.any((e) => e.message == 'ok'), isTrue);
  });
}
