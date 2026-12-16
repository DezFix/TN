import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:tn/src/backup.dart';
import 'package:tn/src/cloud.dart';
import 'package:tn/src/media.dart';
import 'package:tn/src/models.dart';
import 'package:tn/src/reminders.dart';
import 'package:tn/src/rss.dart';
import 'package:tn/src/safety_copy.dart';
import 'package:tn/src/share_service.dart';
import 'package:tn/src/state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('tn-safety');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tmp.path,
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Map<String, dynamic> note(String id, {int ts = 1}) =>
      {'id': id, 'chatId': 'c1', 'type': 'text', 'ts': ts, 'text': id};
  Map<String, dynamic> chat(String id) => {'id': id, 'name': id};

  group('photo size', () {
    test('keeps proportions', () {
      expect(storedImageSize(4000, 3000), (1600, 1200));
      expect(storedImageSize(3000, 4000), (1200, 1600));
      expect(storedImageSize(1500, 3000), (800, 1600));
      expect(storedImageSize(1200, 900), (1200, 900));
    });

    test('long receipts stay readable', () {
      final (w, h) = storedImageSize(1080, 6000);
      expect(w, 800);
      expect(h / w, closeTo(6000 / 1080, .01));
    });
  });

  test('Nextcloud listing with a namespace prefix is read, oldest first', () {
    String item(String name, String date) => '''
<d:response><d:href>/remote.php/dav/files/u/TN/$name</d:href><d:propstat><d:prop>
<d:getlastmodified>$date</d:getlastmodified></d:prop></d:propstat></d:response>''';
    final xml = '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:">'
        '${item('tn-backup-2.zip', 'Tue, 02 Jan 2024 10:00:00 GMT')}'
        '${item('tn-backup-1.zip', 'Mon, 01 Jan 2024 10:00:00 GMT')}'
        '${item('photo.zip', 'Mon, 01 Jan 2024 10:00:00 GMT')}'
        '</d:multistatus>';
    expect(NextcloudClient.parseBackupListing(xml),
        ['tn-backup-1.zip', 'tn-backup-2.zip']);
  });

  test('notification action works on fresh data, not on a cached copy',
      () async {
    AppState state(List<String> ids) {
      final s = AppState();
      for (final id in ids) {
        s.entries.add(Entry(
          id: id,
          chatId: 'c1',
          type: 'todo',
          ts: 0,
          dueAt: 1000,
          items: [TodoItem(id: 'i-$id', text: id)],
        ));
      }
      return s;
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(storageKey, state(['old']).toJson());
    // Another engine (the app itself) writes a newer database: this isolate
    // keeps its cache until it reloads.
    await SharedPreferencesStorePlatform.instance.setValue(
        'String', 'flutter.$storageKey', state(['old', 'new']).toJson());
    for (final action in [notifDoneAction, notifPostponeAction]) {
      expect(
        await handleSnoozeResponse(NotificationResponse(
          id: 1,
          actionId: action,
          payload: 'old|1000',
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
        )),
        isTrue,
      );
      final after = AppState()..loadFromJson(prefs.getString(storageKey)!);
      expect(after.entries.map((e) => e.id), ['old', 'new']);
    }
  });

  group('damaged database', () {
    test('one bad note does not take the others down', () async {
      final raw = jsonEncode({
        'chats': [chat('c1')],
        'entries': [note('a'), {'id': 5}, note('b')],
      });
      SharedPreferences.setMockInitialValues({storageKey: raw});
      final s = await AppState.load();
      expect(s.entries.map((e) => e.id), ['a', 'b']);
      expect(s.damaged, isTrue);
      expect(File(s.damagedCopy!).readAsStringSync(), raw);
    });

    test('unreadable text is kept aside before it can be overwritten',
        () async {
      SharedPreferences.setMockInitialValues({storageKey: '{"chats": [bro'});
      final s = await AppState.load();
      expect(s.damaged, isTrue);
      await s.save();
      expect(File(s.damagedCopy!).readAsStringSync(), '{"chats": [bro');
    });

    test('a healthy database is not reported', () async {
      SharedPreferences.setMockInitialValues({
        storageKey: jsonEncode({'chats': [chat('c1')], 'entries': [note('a')]}),
      });
      final s = await AppState.load();
      expect(s.damaged, isFalse);
      expect(await SafetyCopy.latest(SafetyCopy.damaged), isNull);
    });
  });

  group('restore', () {
    Future<void> import(AppState s, Object json) => BackupService.importFromBytes(
        utf8.encode(jsonEncode(json)), 'x.json', s);

    test('replaces, and can be undone', () async {
      final s = AppState()
        ..loadFromJson(jsonEncode({
          'chats': [chat('c1')],
          'entries': [note('mine')],
        }));
      await import(s, {
        'chats': [chat('c1')],
        'entries': [note('theirs')],
      });
      expect(s.entries.single.id, 'theirs');
      expect(await BackupService.undoRestore(s), isTrue);
      expect(s.entries.single.id, 'mine');
    });

    test('an unrelated JSON file is refused and wipes nothing', () async {
      final s = AppState()
        ..loadFromJson(jsonEncode({
          'chats': [chat('c1')],
          'entries': [note('mine')],
        }));
      await expectLater(import(s, {'hello': 1}), throwsFormatException);
      expect(s.entries.single.id, 'mine');
    });
  });

  test('a deleted folder does not come back from the cloud', () {
    final s = AppState()..markDeleted(['f1']);
    s.mergeFromJson(jsonEncode({
      'folders': [
        {'id': 'f1', 'name': 'x'},
      ],
      'chats': [
        {...chat('c1'), 'folderId': 'f1'},
      ],
    }));
    expect(s.folders, isEmpty);
    expect(s.chats.single.folderId, isNull);
  });

  group('rss text', () {
    const ru = '<rss>Привет, мир</rss>';
    test('utf-8 without a charset header', () {
      expect(RssService.decodeFeed(utf8.encode(ru), 'application/rss+xml'), ru);
    });

    test('windows-1251 from the prolog', () {
      const head = '<?xml version="1.0" encoding="windows-1251"?>';
      final bytes = [
        ...ascii.encode(head),
        0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2, 0x20, 0xB8, 0xA8, 0x97, 0xFF,
      ];
      expect(RssService.decodeFeed(bytes, null), '$head' 'Привет ёЁ—я');
    });

    test('html becomes plain text', () {
      expect(
        RssService.plainText(
            '<p>Раз&nbsp;&laquo;два&raquo;</p><p>a &lt; b<br>&#8212;</p>'),
        'Раз «два»\na < b\n—',
      );
      expect(RssService.plainText('5 < 7 и 8 > 3'), '5 < 7 и 8 > 3');
    });
  });

  test('export file name keeps Cyrillic', () {
    expect(ShareService.exportFileName('Ремонт: кухня/ванна'),
        'Ремонт кухняванна');
    expect(ShareService.exportFileName('???'), 'chat');
  });
}
