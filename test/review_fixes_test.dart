import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tn/screens/agenda_screen.dart';
import 'package:tn/screens/chat_screen.dart';
import 'package:tn/src/app_model.dart';
import 'package:tn/src/backup.dart';
import 'package:tn/src/biz.dart';
import 'package:tn/src/chat_lock.dart';
import 'package:tn/src/dialogs.dart';
import 'package:tn/src/link_preview.dart';
import 'package:tn/src/models.dart';
import 'package:tn/src/reminder_engine.dart';
import 'package:tn/src/reminders.dart';
import 'package:tn/src/rss.dart';
import 'package:tn/src/state.dart';
import 'package:tn/src/undo.dart';

int get _now => DateTime.now().millisecondsSinceEpoch;
const _day = 24 * 60 * 60 * 1000;

Entry _todo(String text, {String id = 'e1', int? dueAt, String? recurrence}) =>
    Entry(
      id: id,
      chatId: 'c1',
      type: 'todo',
      ts: 1,
      items: [TodoItem(id: 't1', text: text)],
      dueAt: dueAt,
      recurrence: recurrence,
    );

AppModel _model({String kind = 'note', List<Entry> entries = const []}) {
  final s = AppState()..lang = 'ru';
  s.chats.add(Chat(id: 'c1', name: 'Чат', color: '#2AABEE')..kind = kind);
  s.entries.addAll(entries);
  return AppModel(state: s);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('pruneBackups looks at file names, not at the folder path', () async {
    final root = await Directory.systemTemp.createTemp('tn-backup-dir');
    addTearDown(() => root.delete(recursive: true));
    final sep = Platform.pathSeparator;
    for (final n in ['photos.zip', 'work.zip', 'tn-backup-1.zip']) {
      await File('${root.path}$sep$n').writeAsString('x');
    }
    await File('${root.path}${sep}tn-backup-1.zip')
        .setLastModified(DateTime(2020));
    await BackupService.pruneBackups(root.path, max: 1);
    final left = root.listSync().map((f) => f.path.split(sep).last).toSet();
    expect(left, {'photos.zip', 'work.zip', 'tn-backup-1.zip'});
  });

  group('undo', () {
    test('restoring tells the open screens about it', () async {
      final e = Entry(id: 'a', chatId: 'c1', type: 'text', ts: 1, text: 'x');
      final m = _model(entries: [e]);
      await UndoService.deleteEntries(m, [e]);
      var notified = 0;
      m.addListener(() => notified++);
      await UndoService.restoreEntries(m, [e]);
      expect(notified, greaterThan(0));
    });

    test('a deleted task takes its snooze along, undo returns both', () async {
      final e = _todo('x', dueAt: _now, recurrence: 'daily');
      final m = _model(entries: [e]);
      final when = _now + 3600000;
      m.state.reminders.add(Reminder(id: 'e1', chatId: 'c1', when: when));
      await UndoService.deleteEntries(m, [e]);
      expect(m.state.reminders, isEmpty);
      await UndoService.restoreEntries(m, [e]);
      expect(m.state.reminders.single.when, when);
    });
  });

  group('merge', () {
    test('notes of a chat deleted for good do not come back', () {
      final remote = AppState()
        ..chats.add(Chat(id: 'c1', name: 'x', color: '#FFFFFF'))
        ..entries.add(Entry(
            id: 'new', chatId: 'c1', type: 'text', ts: 1, text: 'x'));
      final local = AppState()..markDeleted(['c1']);
      local.mergeFromJson(remote.toJson());
      expect(local.chats, isEmpty);
      expect(local.entries, isEmpty);
    });

    test('snooze of a deleted task is not taken over', () {
      final remote = AppState()
        ..chats.add(Chat(id: 'c1', name: 'x', color: '#FFFFFF'))
        ..reminders.add(
            Reminder(id: 'e1', chatId: 'c1', when: _now + 3600000));
      final local = AppState()..markDeleted(['e1']);
      local.mergeFromJson(remote.toJson());
      expect(local.reminders, isEmpty);
    });
  });

  test('"done" on a business order silences its reminder on Windows', () async {
    final e = Entry(
        id: 'e1',
        chatId: 'c1',
        type: 'biz',
        ts: 1,
        dueAt: 1000,
        biz: BizRecord(kind: bizOrder, currency: 'RUB'));
    final m = _model(kind: 'biz', entries: [e]);
    await ReminderEngine.completeDueItem(m, 'e1|1000');
    expect(e.dueAt, isNull);
  });

  test('"done" in a notification reopens a card in the first column',
      () async {
    final s = AppState()
      ..entries.add(_todo('x', dueAt: _now - 2 * _day, recurrence: 'daily')
        ..boardId = 'done');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(storageKey, s.toJson());
    await completeEntryFromJson('e1');
    final back = AppState()..loadFromJson(prefs.getString(storageKey)!);
    expect(back.entries.single.items!.single.done, isFalse);
    expect(back.entries.single.boardId, isNull);
  });

  group('link preview', () {
    final page = Uri.parse('https://site.ru/news/1');
    test('entities are decoded, relative image resolved', () {
      final d = LinkPreview.parse(
        '<meta property="og:title" content="Tom &amp; Jerry &quot;1&quot;">'
        '<meta property="og:image" content="/img/a.jpg?x=1&amp;y=2">',
        page,
      )!;
      expect(d.title, 'Tom & Jerry "1"');
      expect(d.imageUrl, 'https://site.ru/img/a.jpg?x=1&y=2');
    });

    test('page charset comes from the meta tag, else UTF-8', () {
      expect(RssService.decodeFeed(utf8.encode('Привет'), 'text/html'),
          'Привет');
      final cp1251 = [
        ...latin1.encode('<html><meta charset="windows-1251">'),
        0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2, //
      ];
      expect(RssService.decodeFeed(cp1251, 'text/html'), endsWith('Привет'));
    });
  });

  test('feed dates may be surrounded by whitespace', () {
    expect(RssService.parseDate('\n  Tue, 03 Jun 2008 15:00:00 +0300 \n'),
        RssService.parseDate('Tue, 03 Jun 2008 15:00:00 +0300'));
    expect(RssService.parseDate('\n 2024-05-01T10:00:00Z \n'), isNotNull);
  });

  test('Atom: the link to the article, not to the feed itself', () {
    const xml = '<feed><entry><title>t</title>'
        '<link rel="self" href="https://a/feed/1"/>'
        '<link rel="alternate" href="https://a/post"/></entry>'
        '<entry><title>u</title><link rel="self" href="https://a/2"/></entry>'
        '</feed>';
    expect(RssService.linksOf(xml), ['https://a/post', 'https://a/2']);
  });

  test('hashtags of a task come from its items', () {
    expect(
        itemTags([
          TodoItem(id: '1', text: 'купить #дом'),
          TodoItem(id: '2', text: '#работа #дом'),
        ]),
        ['дом', 'работа']);
  });

  group('chat screen', () {
    Future<void> open(WidgetTester t, AppModel m) async {
      t.view.physicalSize = const Size(500, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
          MaterialApp(home: ChatScreen(model: m, chatId: 'c1')));
      await t.pumpAndSettle();
    }

    testWidgets('#tag suggestions follow the typing', (t) async {
      // In another chat, so that the only place to see it is the suggestion.
      final m = _model()
        ..state.chats.add(Chat(id: 'c2', name: 'Дом', color: '#2AABEE'));
      m.state.entries.add(
        Entry(
            id: 'a',
            chatId: 'c2',
            type: 'text',
            ts: 1,
            text: 'x',
            tags: ['важно']),
      );
      await open(t, m);
      await t.enterText(find.byType(TextField), 'текст #ва');
      await t.pump();
      expect(find.text('#важно'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'текст ');
      await t.pump();
      expect(find.text('#важно'), findsNothing);
    });

    testWidgets('tags of a locked chat are not suggested', (t) async {
      final m = _model()
        ..state.chats.add(Chat(id: 'c2', name: 'Тайна', color: '#2AABEE'));
      m.state.entries.add(Entry(
          id: 'a',
          chatId: 'c2',
          type: 'text',
          ts: 1,
          text: 'x',
          tags: ['секрет']));
      await ChatLock.setChat('c2', true);
      addTearDown(ChatLock.clearAll);
      expect(ChatLock.isHidden('c2', null), isTrue);
      await open(t, m);
      await t.enterText(find.byType(TextField), '#се');
      await t.pump();
      expect(find.text('#секрет'), findsNothing);
    });

    testWidgets('undo of an overdue recurring task keeps its column',
        (t) async {
      final e = _todo('полить', dueAt: _now - _day, recurrence: 'daily')
        ..boardId = 'work';
      final m = _model(kind: 'tasks', entries: [e]);
      await t.pumpWidget(MaterialApp(home: AgendaScreen(model: m)));
      await t.pumpAndSettle();
      await t.tap(find.byType(AnimatedContainer).last);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(e.boardId, isNull);
      await t.tap(find.text(m.tr('undo')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(e.boardId, 'work');
      await t.pump(const Duration(seconds: 10));
    });
  });

  group('forms', () {
    Future<BuildContext> host(WidgetTester t) async {
      t.view.physicalSize = const Size(500, 1100);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(
          home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox.expand();
      }))));
      return ctx;
    }

    testWidgets('text typed in the task form is saved without "+"', (t) async {
      final ctx = await host(t);
      final m = _model();
      TodoEditorResult? res;
      unawaited(showTodoEditorDialog(ctx, m).then((r) => res = r));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, 'молоко');
      await t.tap(find.text(m.tr('todo_done')));
      await t.pumpAndSettle();
      expect(res?.items.single.text, 'молоко');
    });

    testWidgets('date picker opens for a deadline long past', (t) async {
      final ctx = await host(t);
      final m = _model();
      final old = DateTime.now().subtract(const Duration(days: 800));
      unawaited(showScheduleSheet(ctx, m,
          initialDueAt: old.millisecondsSinceEpoch));
      await t.pumpAndSettle();
      String two(int v) => v.toString().padLeft(2, '0');
      await t.tap(find.textContaining('${two(old.day)}.${two(old.month)}').first);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byType(DatePickerDialog), findsOneWidget);
    });
  });
}
