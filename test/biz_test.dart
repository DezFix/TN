import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tn/screens/biz_archive_screen.dart';
import 'package:tn/screens/biz_chat_screen.dart' show voiceTitle;
import 'package:tn/screens/biz_order_sheet.dart';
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

  test('dictated text becomes a clean title', () {
    expect(voiceTitle('  работа с\n ноутбуком. '), 'Работа с ноутбуком');
    expect(voiceTitle(' ... '), '');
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
    expect([dec.income, dec.expense, dec.closed], [90000, 30000, 0]);
    list.first.biz!
      ..lines.add(BizLine(name: 'Плёнка', price: 5000, cost: true, ts: nov))
      ..lines.add(BizLine(name: 'Клей', price: 1000, cost: true))
      ..lines.add(BizLine(name: 'Дисплей', price: 20000, cost: true, ts: ms))
      ..closedAt = ms;
    final s = bizStats(list, 'RUB', ms, ms + 1);
    expect([s.closed, s.income, s.parts, s.earned], [1, 90000, 20000, 40000],
        reason: 'parts count on the day they were bought');
  });

  group('older orders keep the total and the debt', () {
    BizRecord load(Object lines, [Object? costs]) {
      final j = order(pays: [BizPay(amount: 50000, method: '', ts: 1)]).toJson()
        ..['lines'] = lines;
      if (costs != null) j['costs'] = costs;
      final r = BizRecord.fromJson(j);
      final again = BizRecord.fromJson(
          jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>);
      expect(again.toJson(), r.toJson());
      return r;
    }

    Map<String, Object> line(String name, int price, {bool work = false}) =>
        {'name': name, 'qty': 1, 'price': price, if (work) 'work': true};

    test('1.32.1', () {
      final r =
          load([line('Дисплей', 140000), line('Работа', 60000, work: true)]);
      expect([r.total, r.debt, r.spent, r.earned],
          [200000, 150000, 140000, 60000]);
    });

    test('1.32.2', () {
      final r = load(
          [line('Работа', 200000, work: true)], [line('Дисплей', 140000)]);
      expect([r.total, r.debt, r.spent, r.earned],
          [200000, 150000, 140000, 60000]);
      final loss = load(
          [line('Работа', 100000, work: true)], [line('Дисплей', 140000)]);
      expect([loss.total, loss.earned], [100000, -40000]);
      final noPrice = load(<Object>[], [line('Дисплей', 140000)]);
      expect([noPrice.total, noPrice.earned], [140000, 0]);
    });
  });

  testWidgets('the receipt lists everything, without signs', (t) async {
    final m = model([
      rec(order()
        ..lines = [
          BizLine(name: 'Доставка', price: 10000, cost: true),
          BizLine(name: 'Деталь', price: 25000, cost: true),
          BizLine(name: 'Ремонт', price: 25000),
        ]),
    ]);
    final r = m.state.entries.first.biz!;
    expect([r.total, r.spent, r.earned], [60000, 35000, 25000]);
    await t.pumpWidget(MaterialApp(
        home: BizReceiptScreen(
            model: m, chat: m.state.chats.first, entry: m.state.entries.first)));
    for (final s in ['Доставка', 'Деталь', 'Ремонт']) {
      expect(find.text(s), findsOneWidget);
    }
    expect(find.text(fmtMoney(60000, 'RUB')), findsWidgets);
    expect(find.textContaining('−'), findsNothing);
    expect(find.textContaining('+'), findsNothing);
    expect(find.text(m.tr('biz_earned')), findsNothing);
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

    Finder field(AppModel m, String key) =>
        find.widgetWithText(TextField, m.tr(key));

    testWidgets('order: type, fill in, close with debt, find in the archive',
        (t) async {
      final m = model();
      await open(t, ChatScreen(model: m, chatId: 'c1'));
      expect(find.text(m.tr('biz_sale')), findsNothing);
      expect(find.text(m.tr('biz_expense')), findsNothing);
      await t.enterText(find.byType(TextField), 'Работа с ноутбуком');
      await t.pump();
      await t.tap(find.byIcon(Icons.send));
      await t.pumpAndSettle();
      expect(find.byType(BizOrderSheet), findsOneWidget);
      await t.enterText(field(m, 'biz_part'), 'Клавиатура');
      await t.enterText(field(m, 'biz_price').first, '1400');
      await t.enterText(field(m, 'biz_price').last, '600');
      await t.pump();
      expect(find.textContaining('2 000'.replaceAll(' ', '\u00A0')),
          findsOneWidget);
      await t.ensureVisible(find.text(m.tr('tomorrow')));
      await t.tap(find.text(m.tr('tomorrow')));
      await t.pump();
      await t.tap(find.text(m.tr('biz_create_order')));
      await t.pumpAndSettle();
      final e = m.state.entries.single;
      final r = e.biz!;
      expect([r.kind, r.number, r.title], [bizOrder, 1, 'Работа с ноутбуком']);
      expect([r.total, r.spent, r.earned, r.debt],
          [200000, 140000, 60000, 200000]);
      expect([for (final l in r.lines) (l.name, l.cost)],
          [('Клавиатура', true), (m.tr('biz_work'), false)]);
      expect(DateTime.fromMillisecondsSinceEpoch(e.dueAt!).hour, 18);
      expect(find.byType(BizOrderSheet), findsNothing);

      await t.tap(find.text('Работа с ноутбуком'));
      await t.pumpAndSettle();
      expect(find.byType(BizRecordScreen), findsOneWidget);
      await t.tap(find.text(m.tr('biz_st_done')));
      await t.pumpAndSettle();
      await t.tap(find.text(m.tr('biz_close_debt')));
      await t.pumpAndSettle();
      expect(r.isClosed, isTrue);
      await t.tap(find.byIcon(Icons.arrow_back));
      await t.pumpAndSettle();
      expect(find.text('Работа с ноутбуком'), findsNothing);
      await t.tap(find.byTooltip(m.tr('biz_archive')));
      await t.pumpAndSettle();
      expect(find.text('Работа с ноутбуком'), findsOneWidget);
    });

    testWidgets('an order needs only a title', (t) async {
      final m = model();
      await open(t, ChatScreen(model: m, chatId: 'c1'));
      await t.enterText(find.byType(TextField), 'Чистка');
      await t.pump();
      await t.tap(find.byIcon(Icons.send));
      await t.pumpAndSettle();
      await t.tap(find.text(m.tr('biz_create_order')));
      await t.pumpAndSettle();
      expect(m.state.entries.single.biz!.total, 0);
      expect(m.state.entries.single.dueAt, isNull);
    });

    testWidgets('editing keeps money, number and older quantities', (t) async {
      final r = order(pays: [BizPay(amount: 50000, method: 'Карта', ts: ms)])
        ..lines = [
          BizLine(name: 'Винт', qty: 3, price: 1000),
          BizLine(name: 'Работа', price: 70000),
        ];
      final m = model([rec(r)]);
      await open(t, BizRecordScreen(model: m, entryId: 'e1'));
      await t.tap(find.byIcon(Icons.more_vert));
      await t.pumpAndSettle();
      await t.tap(find.text(m.tr('edit')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('biz-title')), 'Новое');
      await t.tap(find.text(m.tr('save')));
      await t.pumpAndSettle();
      final now = m.state.entries.single.biz!;
      expect([now.title, now.total, now.lines.length, now.paid, now.number],
          ['Новое', 73000, 2, 50000, 1]);
      expect(now.lines.first.qty, 3);
    });

    testWidgets('the sign button turns a cost into work', (t) async {
      final m = model([
        rec(order()
          ..lines = [BizLine(name: 'Доставка', price: 10000, cost: true)]),
      ]);
      await open(
          t,
          Scaffold(
              body: BizOrderSheet(
                  model: m,
                  chat: m.state.chats.first,
                  entry: m.state.entries.first)));
      await t.tap(find.byTooltip(m.tr('biz_sign_minus')));
      await t.pumpAndSettle();
      await t.tap(find.text(m.tr('biz_sign_plus')));
      await t.pumpAndSettle();
      await t.tap(find.text(m.tr('save')));
      await t.pumpAndSettle();
      final r = m.state.entries.single.biz!;
      expect([r.total, r.spent, r.earned], [10000, 0, 10000]);
    });

    testWidgets('a favour: free work, the part at own expense', (t) async {
      final m = model();
      await open(t, ChatScreen(model: m, chatId: 'c1'));
      await t.enterText(find.byType(TextField), 'Ноутбук другу');
      await t.pump();
      await t.tap(find.byIcon(Icons.send));
      await t.pumpAndSettle();
      await t.enterText(field(m, 'biz_price').first, '250');
      await t.enterText(field(m, 'biz_price').last, '0');
      await t.tap(find.byTooltip(m.tr('biz_sign_minus')));
      await t.pumpAndSettle();
      await t.tap(find.text(m.tr('biz_sign_own')));
      await t.pumpAndSettle();
      await t.tap(find.text(m.tr('biz_create_order')));
      await t.pumpAndSettle();
      final e = m.state.entries.single;
      final r = BizRecord.fromJson(
          jsonDecode(jsonEncode(e.biz!.toJson())) as Map<String, dynamic>);
      expect([r.total, r.debt, r.spent, r.earned], [0, 0, 25000, -25000]);
      expect([for (final l in r.lines) l.name],
          [m.tr('biz_part'), m.tr('biz_work')]);
      expect(find.text(fmtMoney(0, 'RUB')), findsWidgets);
      await open(
          t,
          BizReceiptScreen(
              model: m, chat: m.state.chats.first, entry: e));
      expect(find.text(m.tr('biz_part')), findsNothing);
      expect(find.text(m.tr('biz_work')), findsOneWidget);
    });

    testWidgets('both suggested lines can be removed', (t) async {
      final m = model();
      await open(t, ChatScreen(model: m, chatId: 'c1'));
      await t.enterText(find.byType(TextField), 'Осмотр');
      await t.pump();
      await t.tap(find.byIcon(Icons.send));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip(m.tr('delete')).first);
      await t.pump();
      await t.enterText(field(m, 'biz_price'), '300');
      await t.tap(find.text(m.tr('biz_create_order')));
      await t.pumpAndSettle();
      final r = m.state.entries.single.biz!;
      expect([r.lines.length, r.total, r.spent, r.earned],
          [1, 30000, 0, 30000]);
    });

    testWidgets('sales and expenses from 1.32 stay readable', (t) async {
      final m = model([
        rec(BizRecord(
            kind: bizExpense,
            currency: 'RUB',
            title: 'Дисплеи',
            lines: [BizLine(name: 'x', price: 100)])),
      ]);
      await open(t, ChatScreen(model: m, chatId: 'c1'));
      await t.tap(find.text('Дисплеи'));
      await t.pumpAndSettle();
      await t.tap(find.byIcon(Icons.more_vert));
      await t.pumpAndSettle();
      expect(find.text(m.tr('edit')), findsNothing);
      expect(find.text(m.tr('biz_delete_record')), findsOneWidget);
    });

    testWidgets('leaving a filled form asks first, the text is kept',
        (t) async {
      final m = model();
      await open(t, ChatScreen(model: m, chatId: 'c1'));
      await t.enterText(find.byType(TextField), 'Чистка');
      await t.pump();
      await t.tap(find.byIcon(Icons.send));
      await t.pumpAndSettle();
      await t.enterText(field(m, 'biz_price').last, '500');
      await t.pump();
      // Back button and a tap outside go the same way.
      await t.tapAt(const Offset(180, 8));
      await t.pumpAndSettle();
      expect(find.text(m.tr('biz_discard')), findsOneWidget);
      await t.tap(find.text(m.tr('biz_leave')));
      await t.pumpAndSettle();
      expect(find.byType(BizOrderSheet), findsNothing);
      expect(find.text('Чистка'), findsOneWidget);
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
      final eur = find.textContaining(m.tr('biz_cur_EUR'));
      await t.ensureVisible(eur);
      await t.tap(eur);
      await t.pump();
      await t.tap(find.byIcon(Icons.check).last);
      await t.pumpAndSettle();
      expect(res!.isBiz, isTrue);
      expect(res!.biz!.currency, 'EUR');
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
          Scaffold(
              body: BizOrderSheet(model: m, chat: c, photos: const ['x.jpg'])),
          Scaffold(
              body: BizOrderSheet(
                  model: m, chat: c, entry: m.state.entries.first)),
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
