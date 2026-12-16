import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tn/screens/agenda_screen.dart';
import 'package:tn/screens/chat_screen.dart';
import 'package:tn/screens/list_screen.dart';
import 'package:tn/screens/tags_screen.dart';
import 'package:tn/src/app_model.dart';
import 'package:tn/src/chat_lock.dart';
import 'package:tn/src/i18n.dart';
import 'package:tn/src/models.dart';
import 'package:tn/src/state.dart';
import 'package:tn/src/widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.now().millisecondsSinceEpoch;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ChatLock.init();
  });

  AppModel model({List<Chat>? chats, List<Entry>? entries}) {
    final s = AppState();
    s.chats.addAll(chats ?? [Chat(id: 'c1', name: 'Первый', color: '#2AABEE')]);
    s.entries.addAll(entries ?? []);
    return AppModel(state: s);
  }

  Entry text(String chatId, String t) =>
      Entry(id: 'e-$chatId', chatId: chatId, type: 'text', ts: now, text: t);

  testWidgets('locked chat hides its text in the list and in search',
      (tester) async {
    await ChatLock.setChat('c1', true);
    final m = model(entries: [text('c1', 'секрет')]);
    await tester.pumpWidget(MaterialApp(home: ListScreen(model: m)));
    expect(find.text('Первый'), findsOneWidget);
    expect(find.textContaining('секрет'), findsNothing);
    expect(find.text(m.tr('chat_locked_preview')), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'секрет');
    await tester.pump();
    expect(find.byType(SearchResultRow), findsNothing);
  });

  test('locked chat is absent from agenda, tags and notification text',
      () async {
    final task = Entry(
      id: 't',
      chatId: 'c1',
      type: 'todo',
      ts: now,
      dueAt: now + 60000,
      tags: ['тег'],
      items: [TodoItem(id: 'i', text: 'секрет')],
    );
    final m = model(entries: [task]);
    expect(AgendaScreen.groupByDay(m.state, DateTime.now()), isNotEmpty);
    expect(m.notifBodyFor(task, m.state.chats.single), contains('секрет'));

    await ChatLock.setChat('c1', true);
    expect(AgendaScreen.groupByDay(m.state, DateTime.now()), isEmpty);
    expect(TagsScreen.collectTags(m.state), isEmpty);
    expect(m.notifBodyFor(task, m.state.chats.single), m.tr('remind_body'));

    ChatLock.markSessionUnlocked('c1', null);
    expect(AgendaScreen.groupByDay(m.state, DateTime.now()), isNotEmpty);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(ChatLock.widgetKey), contains('c1'));
  });

  testWidgets('select all skips archived chats; back clears the selection',
      (tester) async {
    final m = model(chats: [
      Chat(id: 'a', name: 'Видимый', color: '#2AABEE'),
      Chat(id: 'b', name: 'Второй', color: '#2AABEE'),
      Chat(id: 'z', name: 'Архивный', color: '#2AABEE', archived: true),
    ]);
    await tester.pumpWidget(MaterialApp(home: ListScreen(model: m)));
    await tester.longPress(find.text('Видимый'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.select_all));
    await tester.pumpAndSettle();
    expect(find.text(m.tr('selected', ['2'])), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(m.tr('selected', ['2'])), findsNothing);
    expect(find.byType(ListScreen), findsOneWidget);
  });

  testWidgets('photo caption can be edited', (tester) async {
    final photo = Entry(
      id: 'p',
      chatId: 'c1',
      type: 'image',
      ts: now,
      media: 'x.jpg',
      mediaName: 'x.jpg',
      text: 'старая',
    );
    final m = model(entries: [photo]);
    await tester.pumpWidget(
        MaterialApp(home: ChatScreen(model: m, chatId: 'c1')));
    await tester.pump();
    await tester.longPress(find.text('старая'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text(m.tr('edit_caption')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField).first, 'новая');
    await tester.tap(find.text(m.tr('save')));
    await tester.pumpAndSettle();
    expect(photo.text, 'новая');
  });

  testWidgets('a task can be sent without a date', (tester) async {
    final m = model(chats: [
      Chat(id: 'c1', name: 'Дела', color: '#2AABEE', kind: 'tasks'),
    ]);
    await tester.pumpWidget(
        MaterialApp(home: ChatScreen(model: m, chatId: 'c1')));
    await tester.enterText(find.byType(TextField), 'купить хлеб');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    await tester.tap(find.text(m.tr('sched_no_date')));
    await tester.pumpAndSettle();
    expect(m.state.entries.single.dueAt, isNull);
    expect(m.state.entries.single.items!.single.text, 'купить хлеб');
  });

  test('chat list shows a date for older entries', () {
    final tr = makeTranslator('ru');
    final today = DateTime.now();
    int at(int days) =>
        DateTime(today.year, today.month, today.day - days, 9, 5)
            .millisecondsSinceEpoch;
    expect(fmtListTime(at(0), tr), '09:05');
    expect(fmtListTime(at(1), tr), 'Вчера');
    expect(fmtListTime(DateTime(2020, 3, 7).millisecondsSinceEpoch, tr),
        '07.03.20');
  });
}
