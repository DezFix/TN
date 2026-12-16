import 'models.dart';

/// Business chat: sales, orders and expenses. Pure data and maths, no UI.
/// Every amount is an integer in minor units (kopecks, cents).

typedef Tr = String Function(String, [List<String>?]);

const bizCurrencies = ['RUB', 'UAH', 'EUR', 'USD'];

String bizSymbol(String currency) => switch (currency) {
      'UAH' => '₴',
      'EUR' => '€',
      'USD' => r'$',
      _ => '₽',
    };

/// Default currency of an interface language.
String currencyForLang(String lang) => switch (lang) {
      'uk' => 'UAH',
      'de' || 'es' || 'fr' => 'EUR',
      'en' => 'USD',
      _ => 'RUB',
    };

String fmtMoney(int minor, String currency) {
  final abs = minor.abs();
  final usd = currency == 'USD';
  final digits = '${abs ~/ 100}';
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buf.write(usd ? ',' : ' ');
    buf.write(digits[i]);
  }
  final cents = abs % 100;
  if (cents > 0) {
    buf.write('${usd ? '.' : ','}${cents.toString().padLeft(2, '0')}');
  }
  final sign = minor < 0 ? '−' : '';
  final sym = bizSymbol(currency);
  return usd ? '$sign$sym$buf' : '$sign$buf $sym';
}

/// Amount without grouping or symbol, for input fields and tables.
String plainMoney(int minor) {
  final abs = minor.abs();
  final cents = abs % 100;
  return '${minor < 0 ? '-' : ''}${abs ~/ 100}'
      '${cents > 0 ? '.${cents.toString().padLeft(2, '0')}' : ''}';
}

/// "1 400,50" -> 140050; null when [text] is not an amount.
int? parseMoney(String text) {
  final t = text.replaceAll(RegExp(r'[\s ₽₴€$]'), '').replaceAll(',', '.');
  if (!RegExp(r'^\d{1,10}(\.\d{0,2})?$').hasMatch(t)) return null;
  return (double.parse(t) * 100).round();
}

double? parseQty(String text) {
  final t = text.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d{1,6}(\.\d{0,3})?$').hasMatch(t)) return null;
  final v = double.parse(t);
  return v > 0 ? v : null;
}

String fmtQty(double q) {
  if (q == q.roundToDouble()) return '${q.toInt()}';
  return q.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');
}

class BizLine {
  BizLine({required this.name, this.qty = 1, this.price = 0});

  String name;
  double qty;
  int price;

  int get sum => (qty * price).round();

  factory BizLine.fromJson(Map<String, dynamic> j) => BizLine(
        name: j['name'] as String? ?? '',
        qty: (j['qty'] as num?)?.toDouble() ?? 1,
        price: (j['price'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {'name': name, 'qty': qty, 'price': price};
}

/// Money received; negative when it was returned to the client.
class BizPay {
  BizPay({required this.amount, required this.method, required this.ts});

  final int amount;
  final String method;
  final int ts;

  factory BizPay.fromJson(Map<String, dynamic> j) => BizPay(
        amount: (j['amount'] as num?)?.toInt() ?? 0,
        method: j['method'] as String? ?? '',
        ts: (j['ts'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() =>
      {'amount': amount, 'method': method, 'ts': ts};
}

class BizStep {
  BizStep({required this.name, required this.ts});

  final String name;
  final int ts;

  factory BizStep.fromJson(Map<String, dynamic> j) => BizStep(
        name: j['name'] as String? ?? '',
        ts: (j['ts'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {'name': name, 'ts': ts};
}

const bizSale = 'sale';
const bizOrder = 'order';
const bizExpense = 'expense';

List<T> _list<T>(Object? raw, T Function(Map<String, dynamic>) f) =>
    raw is List ? raw.whereType<Map<String, dynamic>>().map(f).toList() : <T>[];

List<String> _strings(Object? raw) =>
    raw is List ? raw.whereType<String>().toList() : <String>[];

class BizRecord {
  BizRecord({
    required this.kind,
    required this.currency,
    this.number,
    this.title = '',
    this.details = '',
    this.client = '',
    this.phone = '',
    this.category = '',
    List<BizLine>? lines,
    List<BizPay>? pays,
    List<BizStep>? steps,
    List<String>? photos,
    this.statusId,
    this.closedAt,
    this.cancelled = false,
    this.warrantyDays = 0,
  })  : lines = lines ?? [],
        pays = pays ?? [],
        steps = steps ?? [],
        photos = photos ?? [];

  String kind;
  String currency;
  int? number; // orders only
  String title; // order: the job; expense: what was bought
  String details;
  String client;
  String phone;
  String category; // expenses only
  List<BizLine> lines;
  List<BizPay> pays;
  List<BizStep> steps;
  List<String> photos;
  String? statusId;
  int? closedAt;
  bool cancelled;
  int warrantyDays;

  bool get isOrder => kind == bizOrder;
  bool get isExpense => kind == bizExpense;
  bool get isClosed => closedAt != null;

  int get total => lines.fold(0, (s, l) => s + l.sum);
  int get paid => pays.fold(0, (s, p) => s + p.amount);

  /// What the client still has to pay.
  int get debt {
    if (isExpense || cancelled) return 0;
    final d = total - paid;
    return d > 0 ? d : 0;
  }

  factory BizRecord.fromJson(Map<String, dynamic> j) => BizRecord(
        kind: j['kind'] as String? ?? bizSale,
        currency: j['currency'] as String? ?? 'RUB',
        number: (j['number'] as num?)?.toInt(),
        title: j['title'] as String? ?? '',
        details: j['details'] as String? ?? '',
        client: j['client'] as String? ?? '',
        phone: j['phone'] as String? ?? '',
        category: j['category'] as String? ?? '',
        lines: _list(j['lines'], BizLine.fromJson),
        pays: _list(j['pays'], BizPay.fromJson),
        steps: _list(j['steps'], BizStep.fromJson),
        photos: _strings(j['photos']),
        statusId: j['statusId'] as String?,
        closedAt: (j['closedAt'] as num?)?.toInt(),
        cancelled: j['cancelled'] as bool? ?? false,
        warrantyDays: (j['warrantyDays'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'kind': kind,
        'currency': currency,
        if (number != null) 'number': number,
        if (title.isNotEmpty) 'title': title,
        if (details.isNotEmpty) 'details': details,
        if (client.isNotEmpty) 'client': client,
        if (phone.isNotEmpty) 'phone': phone,
        if (category.isNotEmpty) 'category': category,
        'lines': lines.map((l) => l.toJson()).toList(),
        if (pays.isNotEmpty) 'pays': pays.map((p) => p.toJson()).toList(),
        if (steps.isNotEmpty) 'steps': steps.map((s) => s.toJson()).toList(),
        if (photos.isNotEmpty) 'photos': photos,
        if (statusId != null) 'statusId': statusId,
        if (closedAt != null) 'closedAt': closedAt,
        if (cancelled) 'cancelled': true,
        if (warrantyDays > 0) 'warrantyDays': warrantyDays,
      };
}

/// Options of a business chat. The same class holds the defaults for new
/// chats (Settings); lists left null use the translated defaults.
class BizSettings {
  BizSettings({
    this.currency,
    this.methods,
    this.categories,
    this.statuses,
    this.showTotals = true,
    this.archiveDays = 0,
    this.remindDays = 1,
    List<String>? buttons,
    this.header = '',
    this.warrantyDays = 0,
    this.requireClient = false,
    this.lastNumber = 0,
  }) : buttons = buttons ?? const [bizSale, bizOrder, bizExpense];

  /// Null = by the interface language (only meaningful for the defaults).
  String? currency;
  List<String>? methods;
  List<String>? categories;
  List<BoardColumn>? statuses;
  bool showTotals;

  /// Days a closed order stays in the feed before it moves to the archive.
  int archiveDays;

  /// Days until "the order was not picked up" reminder; 0 = off.
  int remindDays;
  List<String> buttons;
  String header;
  int warrantyDays;
  bool requireClient;
  int lastNumber;

  List<String> methodsOf(Tr tr) => (methods?.isNotEmpty ?? false)
      ? methods!
      : [tr('biz_cash'), tr('biz_card'), tr('biz_transfer')];

  List<String> categoriesOf(Tr tr) => (categories?.isNotEmpty ?? false)
      ? categories!
      : [
          tr('biz_cat_goods'),
          tr('biz_cat_rent'),
          tr('biz_cat_delivery'),
          tr('biz_cat_other'),
        ];

  /// The last one closes the order, the one before it means "ready".
  List<BoardColumn> statusesOf(Tr tr) => (statuses?.length ?? 0) >= 2
      ? statuses!
      : [
          BoardColumn(id: 'new', name: tr('biz_st_new')),
          BoardColumn(id: 'work', name: tr('biz_st_work')),
          BoardColumn(id: 'ready', name: tr('biz_st_ready')),
          BoardColumn(id: 'done', name: tr('biz_st_done')),
        ];

  /// Settings of a new chat: a copy with the currency fixed.
  BizSettings forNewChat(String lang) => BizSettings.fromJson(toJson())
    ..currency = currency ?? currencyForLang(lang)
    ..lastNumber = 0;

  factory BizSettings.fromJson(Map<String, dynamic> j) => BizSettings(
        currency: j['currency'] as String?,
        methods: j['methods'] == null ? null : _strings(j['methods']),
        categories: j['categories'] == null ? null : _strings(j['categories']),
        statuses: j['statuses'] == null
            ? null
            : _list(j['statuses'], BoardColumn.fromJson),
        showTotals: j['showTotals'] as bool? ?? true,
        archiveDays: (j['archiveDays'] as num?)?.toInt() ?? 0,
        remindDays: (j['remindDays'] as num?)?.toInt() ?? 1,
        buttons: j['buttons'] == null ? null : _strings(j['buttons']),
        header: j['header'] as String? ?? '',
        warrantyDays: (j['warrantyDays'] as num?)?.toInt() ?? 0,
        requireClient: j['requireClient'] as bool? ?? false,
        lastNumber: (j['lastNumber'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        if (currency != null) 'currency': currency,
        if (methods != null) 'methods': methods,
        if (categories != null) 'categories': categories,
        if (statuses != null)
          'statuses': statuses!.map((s) => s.toJson()).toList(),
        'showTotals': showTotals,
        'archiveDays': archiveDays,
        'remindDays': remindDays,
        'buttons': buttons,
        if (header.isNotEmpty) 'header': header,
        'warrantyDays': warrantyDays,
        'requireClient': requireClient,
        if (lastNumber > 0) 'lastNumber': lastNumber,
      };
}

int statusIndex(BizRecord r, List<BoardColumn> statuses) {
  if (r.isClosed && !r.cancelled) return statuses.length - 1;
  final i = statuses.indexWhere((s) => s.id == r.statusId);
  // An open order never shows as handed over, even if columns were edited.
  return i < 0 ? 0 : (i > statuses.length - 2 ? statuses.length - 2 : i);
}

int nextOrderNumber(BizSettings s, Iterable<Entry> chatEntries) {
  var max = s.lastNumber;
  for (final e in chatEntries) {
    final n = e.biz?.number ?? 0;
    if (n > max) max = n;
  }
  return max + 1;
}

/// True when a closed order has already left the feed.
bool isBizArchived(BizRecord r, BizSettings s, DateTime now) {
  if (!r.isOrder || r.closedAt == null) return false;
  if (s.archiveDays <= 0) return true;
  final c = DateTime.fromMillisecondsSinceEpoch(r.closedAt!);
  final leaves = DateTime(c.year, c.month, c.day + s.archiveDays);
  return !now.isBefore(leaves);
}

/// Moves an open order to [status]; "ready" arms the pick-up reminder.
void setOrderStatus(
  Entry e,
  BoardColumn status,
  List<BoardColumn> statuses,
  BizSettings s,
  DateTime now,
) {
  final r = e.biz!;
  final was = r.statusId;
  r.statusId = status.id;
  r.steps.add(BizStep(name: status.name, ts: now.millisecondsSinceEpoch));
  final readyId = statuses[statuses.length - 2].id;
  if (status.id == readyId) {
    e.dueAt = s.remindDays > 0
        ? DateTime(now.year, now.month, now.day + s.remindDays, 10)
            .millisecondsSinceEpoch
        : null;
  } else if (was == readyId) {
    e.dueAt = null; // back to work: nothing to pick up yet
  }
}

/// Hands the order over. [pay] is the money taken at that moment.
void closeOrder(Entry e, List<BoardColumn> statuses, DateTime now,
    {BizPay? pay}) {
  final r = e.biz!;
  if (pay != null) r.pays.add(pay);
  r
    ..statusId = statuses.last.id
    ..closedAt = now.millisecondsSinceEpoch
    ..steps.add(BizStep(
        name: statuses.last.name, ts: now.millisecondsSinceEpoch));
  e.dueAt = null;
}

/// [refund] returns the prepayment, otherwise it stays as income.
void cancelOrder(Entry e, DateTime now, String label, {bool refund = false}) {
  final r = e.biz!;
  final ms = now.millisecondsSinceEpoch;
  if (refund && r.paid > 0) {
    r.pays.add(BizPay(amount: -r.paid, method: r.pays.last.method, ts: ms));
  }
  r
    ..cancelled = true
    ..closedAt = ms
    ..steps.add(BizStep(name: label, ts: ms));
  e.dueAt = null;
}

void reopenOrder(Entry e, List<BoardColumn> statuses, DateTime now) {
  final r = e.biz!;
  final status = statuses[statuses.length - 2];
  r
    ..closedAt = null
    ..cancelled = false
    ..statusId = status.id
    ..steps.add(BizStep(name: status.name, ts: now.millisecondsSinceEpoch));
}

/// One-line title of a record.
String bizTitle(BizRecord r) {
  if (r.title.trim().isNotEmpty) return r.title.trim();
  final names = r.lines.where((l) => l.name.trim().isNotEmpty).map(
        (l) => l.qty == 1 ? l.name.trim() : '${l.name.trim()} × ${fmtQty(l.qty)}',
      );
  return names.join(', ');
}

String bizKindLabel(BizRecord r, Tr tr) => r.isOrder
    ? tr('biz_order_n', ['${r.number ?? 0}'])
    : tr('biz_${r.kind}');

/// Text stored with the entry: the first line is the preview in the chat
/// list, the rest makes every field searchable.
String bizText(BizRecord r, Tr tr) {
  final first = [
    bizKindLabel(r, tr),
    bizTitle(r),
    if (r.client.isNotEmpty) r.client,
    fmtMoney(r.isExpense ? -r.total : r.total, r.currency),
  ].where((s) => s.isNotEmpty).join(' · ');
  final rest = [
    if (r.title.isNotEmpty) ...r.lines.map((l) => l.name),
    r.details,
    r.phone,
    r.category,
  ].where((s) => s.trim().isNotEmpty);
  return [first, ...rest].join('\n');
}

// ---------------- quick entry ----------------

class BizDraft {
  BizDraft({
    this.name = '',
    this.qty = 1,
    required this.price,
    this.client = '',
    this.expense = false,
  });

  final String name;
  final double qty;
  final int price;
  final String client;
  final bool expense;
}

const _num = r'(\d{1,3}(?:[  ]\d{3})+(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?)';
const _cur = r'(?:\s*(?:₽|₴|€|\$|руб(?:\.|лей|ля)?|грн\.?|евро|євро|eur|usd|р\.)(?=\s|$))?';
final _quickQty = RegExp(
  r'^(.+?)\s+(\d+(?:[.,]\d{1,3})?)\s*(?:по|x|х|×|\*|@|at|à|por|je|за)\s*' +
      _num +
      _cur +
      r'(?:\s+(.*))?$',
  caseSensitive: false,
);
final _quickOne = RegExp(
  r'^(.+?)\s+' + _num + _cur + r'(?:\s+(\D*))?$',
  caseSensitive: false,
);
final _quickMinus = RegExp(
  r'^[-−–]\s*' + _num + _cur + r'\s*(.*)$',
  caseSensitive: false,
);

/// "чехол 2 по 500 Иван", "стекло 400", "-3200 дисплеи". Null = no amount,
/// the text is a plain note.
BizDraft? parseQuick(String text) {
  final t = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  final minus = _quickMinus.firstMatch(t);
  if (minus != null) {
    final price = parseMoney(minus.group(1)!);
    if (price == null || price == 0) return null;
    return BizDraft(
        name: minus.group(2)!.trim(), price: price, expense: true);
  }
  final q = _quickQty.firstMatch(t);
  if (q != null) {
    final qty = parseQty(q.group(2)!);
    final price = parseMoney(q.group(3)!);
    if (qty != null && price != null) {
      return BizDraft(
        name: q.group(1)!.trim(),
        qty: qty,
        price: price,
        client: (q.group(4) ?? '').trim(),
      );
    }
  }
  final o = _quickOne.firstMatch(t);
  if (o != null) {
    final price = parseMoney(o.group(2)!);
    if (price != null && price > 0) {
      return BizDraft(
        name: o.group(1)!.trim(),
        price: price,
        client: (o.group(3) ?? '').trim(),
      );
    }
  }
  return null;
}

// ---------------- report ----------------

class BizStats {
  int income = 0;
  int expense = 0;

  /// Income by record kind, expenses by category.
  final Map<String, int> incomeBy = {};
  final Map<String, int> expenseBy = {};

  int get profit => income - expense;
}

/// Money that actually moved in [from, to): payments count on the day they
/// were received, so an order paid later lands in the right month.
BizStats bizStats(Iterable<Entry> entries, String currency, int from, int to) {
  final s = BizStats();
  bool inside(int ts) => ts >= from && ts < to;
  for (final e in entries) {
    final r = e.biz;
    if (r == null || r.currency != currency) continue;
    if (r.isExpense) {
      if (!inside(e.ts)) continue;
      s.expense += r.total;
      s.expenseBy[r.category] = (s.expenseBy[r.category] ?? 0) + r.total;
      continue;
    }
    for (final p in r.pays) {
      if (!inside(p.ts)) continue;
      s.income += p.amount;
      s.incomeBy[r.kind] = (s.incomeBy[r.kind] ?? 0) + p.amount;
    }
  }
  return s;
}

List<Entry> bizDebts(Iterable<Entry> entries, String currency) => entries
    .where((e) =>
        e.biz != null && e.biz!.currency == currency && e.biz!.debt > 0)
    .toList()
  ..sort((a, b) => b.ts.compareTo(a.ts));

/// Table for Excel / Google Sheets: UTF-8 with BOM, ';' separated.
String bizCsv(Iterable<Entry> entries, Tr tr) {
  String two(int v) => v.toString().padLeft(2, '0');
  String cell(String v) {
    // A leading = + - @ would be run as a formula by the spreadsheet.
    if (RegExp(r'^[=+\-@\t\r]').hasMatch(v) && double.tryParse(v) == null) {
      v = "'$v";
    }
    return RegExp(r'[;"\n\r]').hasMatch(v)
        ? '"${v.replaceAll('"', '""')}"'
        : v;
  }

  final rows = <List<String>>[
    [
      tr('biz_date'),
      tr('biz_type'),
      tr('biz_what'),
      tr('biz_client'),
      tr('biz_phone'),
      tr('biz_category'),
      tr('biz_total'),
      tr('biz_paid'),
      tr('biz_debt'),
      tr('biz_currency'),
    ],
  ];
  final sorted = entries.where((e) => e.biz != null).toList()
    ..sort((a, b) => a.ts.compareTo(b.ts));
  for (final e in sorted) {
    final r = e.biz!;
    final d = DateTime.fromMillisecondsSinceEpoch(e.ts);
    rows.add([
      '${two(d.day)}.${two(d.month)}.${d.year}',
      bizKindLabel(r, tr),
      bizTitle(r),
      r.client,
      r.phone,
      r.category,
      plainMoney(r.isExpense ? -r.total : r.total),
      r.isExpense ? '' : plainMoney(r.paid),
      r.isExpense ? '' : plainMoney(r.debt),
      r.currency,
    ]);
  }
  return '﻿${rows.map((r) => r.map(cell).join(';')).join('\r\n')}\r\n';
}
