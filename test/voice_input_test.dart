import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tn/screens/biz_order_sheet.dart';
import 'package:tn/screens/chat_screen.dart';
import 'package:tn/src/app_model.dart';
import 'package:tn/src/biz.dart';
import 'package:tn/src/models.dart';
import 'package:tn/src/state.dart';
import 'package:tn/src/voice_input.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => VoiceInput.fakeText = null);

  test('dictated text is cleaned up', () {
    expect(voiceTitle('  работа с\n ноутбуком. '), 'Работа с ноутбуком');
    expect(voiceTitle(' ... '), '');
    expect(voiceText(' купить хлеб.\n И молоко. '), 'Купить хлеб. И молоко.');
    expect(voiceText(' . '), '');
  });

  Future<AppModel> open(WidgetTester t, String kind) async {
    t.view.physicalSize = const Size(500, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = AppState()..lang = 'ru';
    final chat = Chat(id: 'c1', name: 'Чат', color: '#2AABEE')..kind = kind;
    if (kind == 'biz') chat.biz = BizSettings().forNewChat('ru');
    s.chats.add(chat);
    final m = AppModel(state: s);
    await t.pumpWidget(MaterialApp(home: ChatScreen(model: m, chatId: 'c1')));
    await t.pumpAndSettle();
    return m;
  }

  Future<void> dictate(WidgetTester t, String text, {bool ok = true}) async {
    VoiceInput.fakeText = text;
    await t.tap(find.byIcon(Icons.mic));
    await t.pumpAndSettle();
    expect(find.byType(VoiceBar), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await t.tap(find.byIcon(ok ? Icons.check : Icons.close));
    await t.pumpAndSettle();
    expect(find.byType(VoiceBar), findsNothing);
  }

  for (final kind in ['note', 'kanban']) {
    testWidgets('$kind: the text waits in the field', (t) async {
      final m = await open(t, kind);
      await dictate(t, ' купить хлеб.');
      expect(m.state.entries, isEmpty);
      expect(
          find.text(kind == 'note' ? 'Купить хлеб.' : 'Купить хлеб'),
          findsOneWidget);
      await t.tap(find.byIcon(Icons.send));
      await t.pumpAndSettle();
      expect(m.state.entries.length, 1);
    });
  }

  testWidgets('tasks: the form opens with the text', (t) async {
    final m = await open(t, 'tasks');
    await dictate(t, 'купить хлеб.');
    expect(m.state.entries, isEmpty);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(BottomSheet), matching: find.text('Купить хлеб')),
        findsOneWidget);
    await t.enterText(
        find.descendant(
            of: find.byType(BottomSheet), matching: find.byType(TextField)),
        'Купить молоко');
    await t.tap(find.text(m.tr('sched_no_date')));
    await t.pumpAndSettle();
    final e = m.state.entries.single;
    expect([e.type, e.items!.single.text], ['todo', 'Купить молоко']);
  });

  testWidgets('business: the order form opens', (t) async {
    await open(t, 'biz');
    await dictate(t, 'ремонт ноутбука.');
    expect(find.byType(BizOrderSheet), findsOneWidget);
    expect(find.text('Ремонт ноутбука'), findsWidgets);
  });

  for (final kind in ['note', 'kanban', 'tasks', 'biz']) {
    testWidgets('$kind: hold, speak, let go gives text, not audio', (t) async {
      final m = await open(t, kind);
      VoiceInput.fakeText = 'ремонт ноутбука';
      final g = await t.startGesture(t.getCenter(find.byIcon(Icons.mic)));
      await t.pump(const Duration(milliseconds: 600));
      await t.pump();
      expect(find.byType(VoiceBar), findsOneWidget);
      await g.up();
      await t.pumpAndSettle();
      expect(find.byType(VoiceBar), findsNothing);
      expect(find.text('Ремонт ноутбука'), findsWidgets);
      expect(m.state.entries, isEmpty);
    });
  }

  testWidgets('cancel and silence leave nothing behind', (t) async {
    final m = await open(t, 'note');
    await dictate(t, 'лишнее', ok: false);
    expect(find.text('Лишнее'), findsNothing);
    await dictate(t, ' ... ');
    expect(find.text(m.tr('transcribe_failed')), findsOneWidget);
    expect(m.state.entries, isEmpty);
    await t.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('closing the chat with the form open is safe', (t) async {
    await open(t, 'tasks');
    await dictate(t, 'купить хлеб.');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
