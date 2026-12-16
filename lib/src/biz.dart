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
  BizLine(
      {required this.name,
      this.qty = 1,
      this.price = 0,
      this.cost = false,
      this.own = false,
      this.ts});

  String name;
  double qty;
  int price;

  /// Own money spent (a part, a delivery): minus for the owner, yet the
  /// client pays it back. Otherwise it is work, the owner's earnings.
  bool cost;

  /// A cost the client does not pay back: a favour for a friend, a mistake
  /// to fix. Not in the client's price and not in the receipt.
  bool own;

  /// Costs only: when the money was spent.
  int? ts;

  int get sum => (qty * price).round();
  int get charged => own ? 0 : sum;

  factory BizLine.fromJson(Map<String, dynamic> j) => BizLine(
        name: j['name'] as String? ?? '',
        qty: (j['qty'] as num?)?.toDouble() ?? 1,
        price: (j['price'] as num?)?.toInt() ?? 0,
        cost: j['cost'] as bool? ?? false,
        own: j['own'] as bool? ?? false,
        ts: (j['ts'] as num?)?.toInt(),
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'qty': qty,
        'price': price,
        if (cost) 'cost': true,
        if (own) 'own': true,
        if (ts != null) 'ts': ts,
      };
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

// New records are always orders. Sales and expenses could be added in 1.32
// and are still shown and counted.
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

  /// Parts and work. The client pays for all of them but [BizLine.own].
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

  int get total => lines.fold(0, (s, l) => s + l.charged);
  int get spent => lines.fold(0, (s, l) => s + (l.cost ? l.sum : 0));

  /// What is left after the costs; a cancelled order brings only what was
  /// actually paid.
  int get earned => (cancelled ? paid : total) - spent;
  int get paid => pays.fold(0, (s, p) => s + p.amount);

  /// What the client still has to pay.
  int get debt {
    if (isExpense || cancelled) return 0;
    final d = total - paid;
    return d > 0 ? d : 0;
  }

  factory BizRecord.fromJson(Map<String, dynamic> j) {
    final r = BizRecord._read(j);
    if (r.isOrder) _upgrade(r, j);
    return r;
  }

  /// Orders of 1.32.1 (work marked among the parts) and 1.32.2 (one price for
  /// the client, costs kept apart) become a single list. The client's total,
  /// and so the debt, stays the same.
  static void _upgrade(BizRecord r, Map<String, dynamic> j) {
    final raw = _list(j['lines'], (l) => l);
    final work = raw.indexWhere((l) => l['work'] == true);
    final costs = _list(j['costs'], BizLine.fromJson);
    for (final l in costs) {
      l.cost = true;
    }
    if (costs.isNotEmpty) {
      // No price yet: it is going to be the sum of the lines.
      if (r.lines.isEmpty && !r.isClosed) {
        r.lines = costs;
        return;
      }
      final rest = r.total - costs.fold<int>(0, (s, l) => s + l.sum);
      final name = work >= 0
          ? r.lines[work].name
          : r.lines.isEmpty
              ? r.title
              : r.lines.last.name;
      r.lines = [
        ...costs,
        // Negative when the job was done at a loss.
        if (rest != 0) BizLine(name: name, price: rest),
      ];
    } else if (work >= 0) {
      for (var i = 0; i < raw.length; i++) {
        r.lines[i].cost = raw[i]['work'] != true;
      }
    }
  }

  static BizRecord _read(Map<String, dynamic> j) => BizRecord(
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
    this.statuses,
    this.showTotals = true,
    this.archiveDays = 0,
    this.remindDays = 1,
    this.header = '',
    this.warrantyDays = 0,
    this.requireClient = false,
    this.lastNumber = 0,
  });

  /// Null = by the interface language (only meaningful for the defaults).
  String? currency;
  List<String>? methods;
  List<BoardColumn>? statuses;
  bool showTotals;

  /// Days a closed order stays in the feed before it moves to the archive.
  int archiveDays;

  /// Days until "the order was not picked up" reminder; 0 = off.
  int remindDays;
  String header;
  int warrantyDays;
  bool requireClient;
  int lastNumber;

  List<String> methodsOf(Tr tr) => (methods?.isNotEmpty ?? false)
      ? methods!
      : [tr('biz_cash'), tr('biz_card'), tr('biz_transfer')];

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
        statuses: j['statuses'] == null
            ? null
            : _list(j['statuses'], BoardColumn.fromJson),
        showTotals: j['showTotals'] as bool? ?? true,
        archiveDays: (j['archiveDays'] as num?)?.toInt() ?? 0,
        remindDays: (j['remindDays'] as num?)?.toInt() ?? 1,
        header: j['header'] as String? ?? '',
        warrantyDays: (j['warrantyDays'] as num?)?.toInt() ?? 0,
        requireClient: j['requireClient'] as bool? ?? false,
        lastNumber: (j['lastNumber'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        if (currency != null) 'currency': currency,
        if (methods != null) 'methods': methods,
        if (statuses != null)
          'statuses': statuses!.map((s) => s.toJson()).toList(),
        'showTotals': showTotals,
        'archiveDays': archiveDays,
        'remindDays': remindDays,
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

// ---------------- report ----------------

class BizStats {
  int income = 0;
  int expense = 0; // expense records of 1.32.0
  int parts = 0; // spent on orders
  int closed = 0; // orders handed over

  int get spent => expense + parts;
  int get earned => income - spent;
}

/// Money that actually moved in [from, to): payments count on the day they
/// were received and costs on the day they were spent.
BizStats bizStats(Iterable<Entry> entries, String currency, int from, int to) {
  final s = BizStats();
  bool inside(int ts) => ts >= from && ts < to;
  for (final e in entries) {
    final r = e.biz;
    if (r == null || r.currency != currency) continue;
    if (r.isExpense) {
      if (!inside(e.ts)) continue;
      s.expense += r.total;
      continue;
    }
    for (final p in r.pays) {
      if (!inside(p.ts)) continue;
      s.income += p.amount;
    }
    if (r.isOrder && r.isClosed && !r.cancelled && inside(r.closedAt!)) {
      s.closed++;
    }
    for (final l in r.lines.where((l) => l.cost)) {
      if (inside(l.ts ?? e.ts)) s.parts += l.sum;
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
      tr('biz_total'),
      tr('biz_paid'),
      tr('biz_debt'),
      tr('biz_costs'),
      tr('biz_net'),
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
      plainMoney(r.isExpense ? -r.total : r.total),
      r.isExpense ? '' : plainMoney(r.paid),
      r.isExpense ? '' : plainMoney(r.debt),
      r.isOrder ? plainMoney(r.spent) : '',
      r.isOrder ? plainMoney(r.earned) : '',
      r.currency,
    ]);
  }
  return '﻿${rows.map((r) => r.map(cell).join(';')).join('\r\n')}\r\n';
}
