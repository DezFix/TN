import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tn/src/backup.dart';
import 'package:tn/src/media.dart';
import 'package:tn/src/models.dart';
import 'package:tn/src/state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory root;

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('tn-test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => root.path);
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  for (final password in ['', 'secret']) {
    test('media survives a backup on disk, password "$password"', () async {
      final bytes =
          Uint8List.fromList(List.generate(3000000, (i) => (i * 7919) % 251));
      final photo = File(await MediaStore().pathOf('фото 1.jpg'));
      await photo.parent.create(recursive: true);
      await photo.writeAsBytes(bytes);
      final state = AppState()
        ..chats.add(Chat(id: 'c1', name: 'Чат', color: '#2AABEE'));
      final out = await Directory('${root.path}/out').create();
      final path =
          await BackupService.export(state, dir: out.path, password: password);

      await photo.delete();
      final back = AppState();
      await BackupService.importFrom(File(path), back, password: password);
      expect(back.chats.single.name, 'Чат');
      expect(await photo.readAsBytes(), bytes);
      // Nothing keeps the file open and no temporary archive is left.
      await File(path).delete();
      expect(root.listSync().where((e) => e.path.contains('tn-zip')), isEmpty);
    });
  }
}
