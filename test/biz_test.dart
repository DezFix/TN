import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tn/screens/biz_archive_screen.dart';
import 'package:tn/screens/biz_form_screen.dart';
import 'package:tn/screens/biz_receipt_screen.dart';
import 'package:tn/screens/biz_record_screen.dart';
import 'package:tn/screens/biz_report_screen.dart';
import 'package:tn/screens/biz_settings_screen.dart';
import 'package:tn/screens/chat_edit_screen.dart';
import 'package:tn/screens/chat_screen.dart';
import 'package:tn/src/app_model.dart';
import 'package:tn/src/biz.dart';
import 'package:tn/src/biz_i18n.dart';
import 'package:tn/src/biz_widgets.dart';
import 'package:tn/src/i18n.dart';
import 'package:tn/src/models.dart';
import 'package:tn/src/state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final tr = makeTranslator('ru');
  final now = DateTime(2026, 12, 16, 15);
  final ms = now.millisecondsSinceEpoch;

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Entry rec(BizRecord r, {String id = 'e1', int? ts}) =>
      Entry(id: id, chatId: 'c1', type: 'biz', ts: ts ?? ms, biz: r)
        ..text = bizText(r, tr);

  BizRecord order({int price = 140000, List<BizPay>? pays, int number = 1}) =>
      BizRecord(
        kind: bizOrder,
        currency: 'RUB',
        number: number,
        title: 'iPhone 11, экран',
        client: 'Иван',
        phone: '+7 921 555-01-01',
        statusId: 'new',
        lines: [BizLine(name: 'Дисплей', price: price)],
        pays: pays,
      );

  AppModel model([List<Entry> entries = const []]) {
    final s = AppState()..lang = 'ru';
    s.chats.add(Chat(id: 'c1', name: 'Мастерская', color: '#2AABEE')
      ..kind = 'biz'
      ..biz = BizSettings().forNewChat('ru'));
    s.entries.addAll(entries);
    return AppModel(state: s);
  }

  group('money', () {
    test('parse and format', () {
      expect(parseMoney('1 400,50'), 140050);
      expect(parseMoney('0.1'), 10);
      expect(parseMoney('1.005'), isNull);
      expect(parseMoney('abc'), isNull);
      expect(parseMoney(''), isNull);
      expect(fmtMoney(140050, 'RUB').replaceAll('\u00A0', ' '), '1 400,50 ₽');
      expect(fmtMoney(-140000, 'USD'), '−\$1,400');
      expect(parseMoney(plainMoney(1234567)), 1234567);
      expect(parseMoney(fmtMoney(123456789, 'UAH')), 123456789);
    });

    test('quantity keeps trailing zeros of whole numbers', () {
      expect(fmtQty(10), '10');
      expect(fmtQty(0.5), '0.5');
      expect(parseQty('1,25'), 1.25);
      expect(parseQty('0'), isNull);
    });

    test('currency follows the interface language', () {
      expect(currencyForLang('uk'), 'UAH');
      expect(currencyForLang('de'), 'EUR');
      expect(BizSettings().forNewChat('en').currency, 'USD');
      expect(
          (BizSettings()..currency = 'EUR').forNewChat('ru').currency, 'EUR');
    });
  });

  test('quick entry', () {
    final a = parseQuick('чехол 2 по 500 Иван')!;
    expect([a.name, a.qty, a.price, a.client], ['чехол', 2.0, 50000, 'Иван']);
    final b = parseQuick('стекло 400')!;
    expect([b.name, b.price, b.expense], ['стекло', 40000, false]);
    final c = parseQuick('-3200 дисплеи')!;
    expect([c.name, c.price, c.expense], ['дисплеи', 320000, true]);
    expect(parseQuick('ремонт экрана 1 400 ₽')!.price, 140000);
    expect(parseQuick('позвонить Ивану'), isNull);
    expect(parseQuick('позвонить +7 921 555-01-01'), isNull);
    expect(parseQuick('встреча в 15:30'), isNull);
  });

  group('orders', () {
    final s = BizSettings();
    final st = s.statusesOf(tr);

    test('ready arms the pick-up reminder, closing clears it', () {
      final e = rec(order());
      e.dueAt = 5;
      setOrderStatus(e, st[1], st, s, now);
      expect(e.dueAt, 5, reason: 'own reminder survives');
      setOrderStatus(e, st[2], st, s, now);
      expect(DateTime.fromMillisecondsSinceEpoch(e.dueAt!),
          DateTime(2026, 12, 17, 10));
      closeOrder(e, st, now,
          pay: BizPay(amount: 40000, method: 'Карта', ts: ms));
      expect(e.dueAt, isNull);
      expect(e.biz!.debt, 100000);
      expect(statusIndex(e.biz!, st), 3);
      expect(isBizArchived(e.biz!, s, now), isTrue);
      reopenOrder(e, st, now);
      expect(e.biz!.isClosed, isFalse);
      expect(statusIndex(e.biz!, st), 2);
    });

    test('cancel with and without refund', () {
      final pay = BizPay(amount: 50000, method: 'Нал', ts: ms);
      final kept = rec(order(pays: [pay]));
      cancelOrder(kept, now, 'x');
      expect([kept.biz!.paid, kept.biz!.debt], [50000, 0]);
      final back = rec(order(pays: [pay]));
      cancelOrder(back, now, 'x', refund: true);
      expect(back.biz!.paid, 0);
    });

    test('archive delay counts calendar days', () {
      final r = order()..closedAt = ms;
      final week = BizSettings(archiveDays: 7);
      expect(isBizArchived(r, week, DateTime(2026, 12, 22, 23)), isFalse);
      expect(isBizArchived(r, week, DateTime(2026, 12, 23)), isTrue);
    });

    test('numbers never repeat after a deletion', () {
      expect(nextOrderNumber(BizSettings(lastNumber: 8), [rec(order())]), 9);
      expect(nextOrderNumber(BizSettings(), [rec(order(number: 12))]), 13);
    });
  });

  test('report counts money on the day it was received', () {
    final nov = DateTime(2026, 11, 5).millisecondsSinceEpoch;
    final list = [
      rec(order(pays: [
        BizPay(amount: 50000, method: '', ts: nov),
        BizPay(amount: 90000, method: '', ts: ms),
      ]), ts: nov),
      rec(
          BizRecord(
              kind: bizExpense,
              currency: 'RUB',
              category: 'Аренда',
              lines: [BizLine(name: 'x', price: 30000)]),
          id: 'e2'),
      rec(BizRecord(kind: bizExpense, currency: 'USD', lines: [
        BizLine(name: 'x', price: 999),
      ]), id: 'e3'),
    ];
    final dec = bizStats(
        list,
        'RUB',
        DateTime(2026, 12).millisecondsSinceEpoch,
        DateTime(2027).millisecondsSinceEpoch);
    expect([dec.income, dec.expense, dec.profit], [90000, 30000, 60000]);
    expect(dec.expenseBy, {'Аренда': 30000});
  });

  test('csv is safe to open in a spreadsheet', () {
    final r = order()..client = '=HYPERLINK("x")';
    final csv = bizCsv([rec(r)], tr);
    expect(csv.codeUnitAt(0), 0xFEFF);
    expect(csv, contains("\"'=HYPERLINK(\"\"x\"\")\""));
    expect(csv.trim().split('\r\n').length, 2);
  });

  test('records and options survive saving; older devices cannot wipe them',
      () {
    final m = model([
      rec(order(pays: [BizPay(amount: 1, method: 'Карта', ts: 2)])
        ..photos = ['a.jpg']),
    ]);
    m.state.bizDefaults.currency = 'EUR';
    m.state.chats.first.biz!
      ..lastNumber = 5
      ..header = 'Мастер';
    final raw = m.state.toJson();
    final s = AppState()..loadFromJson(raw);
    expect(s.toJson().contains('"a.jpg"'), isTrue);
    expect(s.bizDefaults.currency, 'EUR');
    expect(s.entries.first.mediaFiles, contains('a.jpg'));
    expect(jsonEncode(s.entries.first.biz!.toJson()),
        jsonEncode(m.state.entries.first.biz!.toJson()));

    final old = jsonDecode(raw) as Map<String, dynamic>;
    ((old['chats'] as List).first as Map).remove('biz');
    s.mergeFromJson(jsonEncode(old));
    expect(s.chats.first.biz!.header, 'Мастер');
    expect(s.chats.first.biz!.lastNumber, 5);
  });

  test('every text is translated and keeps its placeholders', () {
    final ph = RegExp(r'\{\d\}|%\w|\{\w+\}');
    for (final e in bizStrings.entries) {
      expect(e.value.length, bizLangs.length, reason: e.key);
      final want = ph.allMatches(e.value.first).length;
      for (final v in e.value) {
        expect(v.trim(), isNotEmpty, reason: e.key);
        expect(ph.allMatches(v).length, want, reason: e.key);
      }
    }
    for (final l in bizLangs) {
      for (final c in bizCurrencies) {
        expect(makeTranslator(l)('biz_cur_$c'), isNot('biz_cur_$c'));
      }
    }
  });

  test('receipt pdf has valid offsets', () {
    final pdf = latin1.decode(
        jpegToPdf(Uint8List.fromList([1, 2, 3]), 100, 200));
    expect(pdf, startsWith('%PDF-1.4'));
    final xref = int.parse(RegExp(r'startxref\n(\d+)').firstMatch(pdf)![1]!);
    expect(pdf.substring(xref), startsWith('xref'));
    final offs = RegExp(r'(\d{10}) 00000 n').allMatches(pdf).toList();
    expect(offs.length, 5);
    for (var i = 0; i < 5; i++) {
      expect(pdf.substring(int.parse(offs[i][1]!)), startsWith('${i + 1} 0 obj'));
    }
  });

  group('screens', () {
    void phone(WidgetTester t) {
      t.view.physicalSize = const Size(360, 740);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
    }

    Future<void> open(WidgetTester t, Widget w) async {
      phone(t);
      await t.pumpWidget(MaterialApp(home: w));
      await t.pumpAndSettle();
    }

    testWidgets('quick text opens a filled sale and saves it', (t) async {
      final m = model();
      await open(t, ChatScreen(model: m, chatId: 'c1'));
      await t.enterText(find.byType(TextField), 'чехол 2 по 500 Иван');
      await t.pump();
      await t.tap(find.byIcon(Icons.send));
      await t.pumpAndSettle();
      expect(find.byType(BizFormScreen), findsOneWidget);
      await t.tap(find.text(m.tr('save')));
      await t.pumpAndSettle();
      final r = m.state.entries.single.biz!;
      expect([r.kind, r.total, r.paid, r.client], [bizSale, 100000, 100000, 'Иван']);
      expect(find.byType(BizFormScreen), findsNothing);
      expect(find.text('чехол × 2'), findsOneWidget);
    });

    testWidgets('plain words stay a note', (t) async {
      final m = model();
      await open(t, ChatScreen(model: m, chatId: 'c1'));
      await t.enterText(find.byType(TextField), 'позвонить Ивану');
      await t.pump();
      await t.tap(find.byIcon(Icons.send));
      await t.pumpAndSettle();
      expect(m.state.entries.single.type, 'text');
      expect(find.text('позвонить Ивану'), findsOneWidget);
    });

    testWidgets('order: create, close with debt, find in the archive',
        (t) async {
      final m = model();
      await open(t, ChatScreen(model: m, chatId: 'c1'));
      await t.tap(find.text(m.tr('biz_order')));
      await t.pumpAndSettle();
      await t.tap(find.text(m.tr('save')));
      await t.pump();
      expect(m.state.entries, isEmpty, reason: 'empty order is refused');
      await t.enterText(find.byType(TextField).first, 'Замена экрана');
      await t.enterText(
          find.widgetWithText(TextField, m.tr('biz_line_name')), 'Дисплей');
      await t.enterText(
          find.widgetWithText(TextField, m.tr('biz_price')), '1400');
      await t.tap(find.text(m.tr('save')));
      await t.pumpAndSettle();
      final e = m.state.entries.single;
      expect([e.biz!.number, e.biz!.debt], [1, 140000]);

      await t.tap(find.text('Замена экрана'));
      await t.pumpAndSettle();
      expect(find.byType(BizRecordScreen), findsOneWidget);
      await t.tap(find.text(m.tr('biz_st_done')));
      await t.pumpAndSettle();
      await t.tap(find.text(m.tr('biz_close_debt')));
      await t.pumpAndSettle();
      expect(e.biz!.isClosed, isTrue);
      expect(e.biz!.debt, 140000);
      await t.tap(find.byIcon(Icons.arrow_back));
      await t.pumpAndSettle();
      expect(find.text('Замена экрана'), findsNothing);
      await t.tap(find.byTooltip(m.tr('biz_archive')));
      await t.pumpAndSettle();
      expect(find.byType(BizArchiveScreen), findsOneWidget);
      expect(find.text('Замена экрана'), findsOneWidget);
    });

    testWidgets('leaving a filled form asks first', (t) async {
      final m = model();
      await open(t, ChatScreen(model: m, chatId: 'c1'));
      await t.tap(find.text(m.tr('biz_sale')));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, 'Иван');
      await t.pump();
      await t.tap(find.byIcon(Icons.close).first);
      await t.pumpAndSettle();
      expect(find.text(m.tr('biz_discard')), findsOneWidget);
      await t.tap(find.text(m.tr('biz_leave')));
      await t.pumpAndSettle();
      expect(find.byType(BizFormScreen), findsNothing);
      expect(m.state.entries, isEmpty);
    });

    testWidgets('delete can be undone', (t) async {
      final m = model([rec(order())]);
      await open(t, ChatScreen(model: m, chatId: 'c1'));
      await t.longPress(find.text('iPhone 11, экран'));
      await t.pumpAndSettle();
      await t.tap(find.text(m.tr('delete')));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(m.state.entries, isEmpty);
      await t.tap(find.text(m.tr('undo')));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(m.state.entries.single.biz!.total, 140000);
      await t.pumpAndSettle(const Duration(seconds: 8));
    });

    testWidgets('new business chat takes the chosen options', (t) async {
      final m = AppModel(state: AppState()..lang = 'ru');
      phone(t);
      Chat? res;
      await t.pumpWidget(MaterialApp(
          home: Builder(
              builder: (c) => TextButton(
                  onPressed: () async => res = await Navigator.push<Chat>(
                      c,
                      MaterialPageRoute(
                          builder: (_) => ChatEditScreen(model: m))),
                  child: const Text('go')))));
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, 'Лавка');
      final kind = find.textContaining(m.tr('kind_biz'));
      await t.ensureVisible(kind.first);
      await t.tap(kind.first);
      await t.pumpAndSettle();
      await t.ensureVisible(find.text(m.tr('biz_tpl_sales')));
      await t.tap(find.text(m.tr('biz_tpl_sales')));
      await t.pump();
      final eur = find.textContaining(m.tr('biz_cur_EUR'));
      await t.ensureVisible(eur);
      await t.tap(eur);
      await t.pump();
      await t.tap(find.byIcon(Icons.check).last);
      await t.pumpAndSettle();
      expect(res!.isBiz, isTrue);
      expect(res!.biz!.currency, 'EUR');
      expect(res!.biz!.buttons, [bizSale, bizExpense]);
    });

    for (final lang in ['ru', 'de']) {
      testWidgets('nothing overflows on a small phone, $lang', (t) async {
        final m = model([
          rec(order(pays: [BizPay(amount: 50000, method: 'Карта', ts: ms)])
            ..warrantyDays = 30
            ..title = 'Очень длинное описание заказа с подробностями ' * 3),
          rec(order(price: 99999999999, number: 2)..closedAt = ms, id: 'e2'),
          rec(
              BizRecord(
                  kind: bizExpense,
                  currency: 'RUB',
                  category: 'Закупка',
                  title: 'Дисплеи',
                  lines: [BizLine(name: 'Дисплеи', price: 320000)]),
              id: 'e3'),
        ]);
        m.state.lang = lang;
        final c = m.state.chats.first;
        for (final w in [
          ChatScreen(model: m, chatId: 'c1'),
          for (final id in ['e1', 'e2', 'e3'])
            BizRecordScreen(model: m, entryId: id),
          for (final k in [bizSale, bizOrder, bizExpense])
            BizFormScreen(model: m, chat: c, kind: k),
          BizFormScreen(model: m, chat: c, entry: m.state.entries.first),
          BizReceiptScreen(model: m, chat: c, entry: m.state.entries[1]),
          BizReportScreen(model: m, chat: c),
          BizArchiveScreen(model: m, chat: c),
          BizArchiveScreen(model: m, chat: c, all: true),
          BizSettingsScreen(model: m, chat: c),
          BizSettingsScreen(model: m),
        ]) {
          t.view.physicalSize = const Size(320, 640);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.reset);
          await t.pumpWidget(MaterialApp(key: UniqueKey(), home: w));
          await t.pumpAndSettle();
          expect(t.takeException(), isNull, reason: '${w.runtimeType}');
        }
      });
    }

    testWidgets('settings: renamed status keeps its orders', (t) async {
      final m = model([rec(order()..statusId = 'work')]);
      final c = m.state.chats.first;
      await open(t, BizSettingsScreen(model: m, chat: c));
      await t.tap(find.text(m.tr('biz_statuses')));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).at(1), 'Чиним');
      final save = find.widgetWithText(BizButton, m.tr('save'));
      await t.ensureVisible(save);
      await t.tap(save);
      await t.pumpAndSettle();
      expect(c.biz!.statuses![1].id, 'work');
      expect(c.biz!.statuses![1].name, 'Чиним');
      expect(statusIndex(m.state.entries.first.biz!, c.biz!.statuses!), 1);
    });
  });
}
