import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tn/src/backup.dart';
import 'package:tn/src/models.dart';
import 'package:tn/src/state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('tn/backup');
  final calls = <MethodCall>[];
  final sizes = <int>[];

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    calls.clear();
    sizes.clear();
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      sizes.add(File((call.arguments as Map)['path'] as String).lengthSync());
      final name = (call.arguments as Map)['name'] as String;
      return 'Download/$name';
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('export on Android writes through the MediaStore channel', () async {
    final path = await BackupService.export(AppState());
    expect(path, startsWith('Download/tn-backup-'));
    final args = calls.single.arguments as Map;
    expect(calls.single.method, 'saveToDownloads');
    expect(args['name'], endsWith('.zip'));
    expect(sizes.single, greaterThan(0));
    // The temporary archive does not stay behind.
    expect(File(args['path'] as String).existsSync(), isFalse);
    expect(args['keepMax'], 3);
  });

  test('auto backup runs on Android without a chosen folder', () async {
    SharedPreferences.setMockInitialValues({'tn-backup-days': 1});
    final path = await BackupService.maybeAutoBackup(AppState()
      ..chats.add(Chat(id: 'c1', name: 'a', color: '#2AABEE')));
    expect(path, isNotNull);
    expect(calls.single.method, 'saveToDownloads');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('tn-backup-last'), isNotNull);
  });
}
