import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_browser/app/services/task_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late Directory source;
  late Directory target;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('download-migration-');
    source = await Directory(p.join(temp.path, 'source')).create();
    target = await Directory(p.join(temp.path, 'target')).create();
    SharedPreferences.setMockInitialValues({
      'custom_download_path': source.path,
    });
    StoragePaths.clearRootCache();
  });

  tearDown(() async {
    StoragePaths.clearRootCache();
    await temp.delete(recursive: true);
  });

  test('rejects nested directories before moving anything', () async {
    final original = File(p.join(source.path, 'video.mp4'));
    await original.writeAsString('original');
    await expectLater(
      StoragePaths.migrateTo(p.join(source.path, 'nested')),
      throwsStateError,
    );
    expect(await original.readAsString(), 'original');
    expect(await Directory(p.join(source.path, 'nested')).exists(), isFalse);
    await expectLater(StoragePaths.migrateTo(temp.path), throwsStateError);
    expect(await original.readAsString(), 'original');
  });

  test('rejects existing destination files before moving anything', () async {
    final original = File(p.join(source.path, 'video.mp4'));
    final existing = File(p.join(target.path, 'video.mp4'));
    await original.writeAsString('original');
    await existing.writeAsString('existing');
    await expectLater(StoragePaths.migrateTo(target.path), throwsStateError);
    expect(await original.readAsString(), 'original');
    expect(await existing.readAsString(), 'existing');
    expect(await StoragePaths.getCustomPath(), source.path);
  });

  test(
    'rejects ts conversion target collision before moving anything',
    () async {
      final original = File(p.join(source.path, 'video.ts'));
      final existing = File(p.join(target.path, 'video.mp4'));
      await original.writeAsString('original');
      await existing.writeAsString('existing');
      await expectLater(StoragePaths.migrateTo(target.path), throwsStateError);
      expect(await original.readAsString(), 'original');
      expect(await existing.readAsString(), 'existing');
    },
  );

  test('keeps ts extension when remux is unavailable', () async {
    final original = File(p.join(source.path, 'video.ts'));
    await original.writeAsString('original');
    await StoragePaths.migrateTo(target.path);
    expect(
      await File(p.join(target.path, 'video.ts')).readAsString(),
      'original',
    );
    expect(await File(p.join(target.path, 'video.mp4')).exists(), isFalse);
  });
}
