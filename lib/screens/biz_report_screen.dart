import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../src/app_log.dart';
import '../src/app_model.dart';
import '../src/biz.dart';
import '../src/biz_widgets.dart';
import '../src/models.dart';
import '../src/share_service.dart';
import 'biz_record_screen.dart';

/// Shares [entries] as a table; used by the report and the archive.
Future<void> shareBizCsv(BuildContext context, AppModel model, Chat chat,
    Iterable<Entry> entries) async {
  try {
    final dir = await getTemporaryDirectory();
    final d = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final name = '${ShareService.exportFileName(chat.name)}-'
        '${d.year}-${two(d.month)}-${two(d.day)}.csv';
    final f = File('${dir.path}${Platform.pathSeparator}$name');
    await f.writeAsString(bizCsv(entries, model.tr), flush: true);
    await Share.shareXFiles([XFile(f.path, mimeType: 'text/csv')]);
  } catch (e, st) {
    AppLog.error('biz.csv', e, st);
    if (context.mounted) bizToast(context, model.tr('biz_share_error'));
  }
}

class BizReportScreen extends StatefulWidget {
  const BizReportScreen({super.key, required this.model, required this.chat});
  final AppModel model;
  final Chat chat;
  @override
  State<BizReportScreen> createState() => _BizReportScreenState();
}

class _BizReportScreenState extends State<BizReportScreen> {
  String _span = 'month'; // day | week | month | period
  int _shift = 0; // whole spans back from now
  DateTimeRange? _custom;
  late String _currency = widget.chat.biz?.currency ?? 'RUB';

  @override
  void initState() {
    super.initState();
    widget.model.addListener(_onModel);
  }

  @override
  void dispose() {
    widget.model.removeListener(_onModel);
    super.dispose();
  }

  void _onModel() {
    if (mounted) setState(() {});
  }

  /// [from, to) in calendar days.
  (DateTime, DateTime) get _range {
    final n = DateTime.now();
    switch (_span) {
      case 'day':
        final a = DateTime(n.year, n.month, n.day + _shift);
        return (a, DateTime(a.year, a.month, a.day + 1));
      case 'week':
        final a = DateTime(n.year, n.month, n.day - n.weekday + 1 + _shift * 7);
        return (a, DateTime(a.year, a.month, a.day + 7));
      case 'period' when _custom != null:
        final e = _custom!.end;
        return (_custom!.start, DateTime(e.year, e.month, e.day + 1));
      default:
        final a = DateTime(n.year, n.month + _shift);
        return (a, DateTime(a.year, a.month + 1));
    }
  }

  Future<void> _pickPeriod() async {
    final now = DateTime.now();
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange: _custom,
    );
    if (r == null) return;
    setState(() {
      _custom = r;
      _span = 'period';
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.model.p;
    final tr = widget.model.tr;
    final own = widget.model.state.ownEntriesFor(widget.chat.id);
    final (from, to) = _range;
    final a = from.millisecondsSinceEpoch;
    final b = to.millisecondsSinceEpoch;
    final st = bizStats(own, _currency, a, b);
    final debts = bizDebts(own, _currency);
    final currencies = {
      widget.chat.biz?.currency ?? 'RUB',
      for (final e in own)
        if (e.biz != null) e.biz!.currency,
    };
    String money(int v) => fmtMoney(v, _currency);
    final last = DateTime(to.year, to.month, to.day - 1);
    String two(int v) => v.toString().padLeft(2, '0');
    String date(DateTime d) => '${two(d.day)}.${two(d.month)}.${d.year}';
    final label = from == last ? date(from) : '${date(from)} – ${date(last)}';

    Widget section(String title, Map<String, int> by, Color color,
        String Function(String) name) {
      final max = by.values.fold(0, math.max);
      final rows = by.entries.toList()
        ..sort((x, y) => y.value.compareTo(x.value));
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 20),
          Text(title,
              style: TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w600, color: p.text)),
          const SizedBox(height: 6),
          for (final r in rows) ...[
            BizRow(name(r.key), money(r.value), p: p),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: max <= 0 ? 0 : (r.value / max).clamp(0.0, 1.0),
                minHeight: 7,
                color: color,
                backgroundColor: p.bgChat,
              ),
            ),
            const SizedBox(height: 6),
          ],
        ],
      );
    }

    Widget stat(String key, int v, Color c) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr(key), style: TextStyle(fontSize: 13, color: p.textSoft)),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(money(v),
                    style: TextStyle(
                        fontSize: 19, fontWeight: FontWeight.w700, color: c)),
              ),
            ],
          ),
        );

    return Scaffold(
      backgroundColor: p.bg,
      appBar: bizBar(
        context,
        p,
        tr('biz_report'),
        subtitle: widget.chat.name,
        actions: [
          IconButton(
            tooltip: tr('biz_export'),
            onPressed: () => shareBizCsv(context, widget.model, widget.chat,
                own.where((e) => e.ts >= a && e.ts < b)),
            icon: Icon(Icons.ios_share, color: p.link),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
        children: [
          BizChips(children: [
            for (final v in const ['day', 'week', 'month'])
              BizChip(
                  label: tr('biz_$v'),
                  p: p,
                  selected: _span == v,
                  onTap: () => setState(() {
                        _span = v;
                        _shift = 0;
                      })),
            BizChip(
                label: tr('biz_period'),
                p: p,
                selected: _span == 'period',
                onTap: _pickPeriod),
          ]),
          if (currencies.length > 1) ...[
            const SizedBox(height: 6),
            BizChips(children: [
              for (final c in currencies)
                BizChip(
                    label: bizSymbol(c),
                    p: p,
                    selected: _currency == c,
                    onTap: () => setState(() => _currency = c)),
            ]),
          ],
          Row(
            children: [
              if (_span != 'period')
                IconButton(
                  onPressed: () => setState(() => _shift--),
                  icon: Icon(Icons.chevron_left, color: p.textSoft),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(label,
                      textAlign: _span == 'period'
                          ? TextAlign.start
                          : TextAlign.center,
                      style: TextStyle(fontSize: 14, color: p.textSoft)),
                ),
              ),
              if (_span != 'period')
                IconButton(
                  onPressed:
                      _shift >= 0 ? null : () => setState(() => _shift++),
                  icon: Icon(Icons.chevron_right,
                      color: _shift >= 0 ? p.divider : p.textSoft),
                ),
            ],
          ),
          Text(tr('biz_profit'),
              style: TextStyle(fontSize: 14, color: p.textSoft)),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(money(st.profit),
                style: TextStyle(
                    fontSize: 36,
                    fontWeight: FontWeight.w700,
                    color: st.profit < 0 ? p.moneyOut : p.text)),
          ),
          const SizedBox(height: 12),
          Row(children: [
            stat('biz_income', st.income, p.moneyIn),
            const SizedBox(width: 20),
            stat('biz_expense', st.expense, p.moneyOut),
          ]),
          if (st.incomeBy.isEmpty && st.expenseBy.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 20),
              child: Text(tr('biz_no_moves'),
                  style: TextStyle(fontSize: 14, color: p.textSoft)),
            ),
          if (st.incomeBy.isNotEmpty)
            section(tr('biz_from_where'), st.incomeBy, p.accent,
                (k) => tr(k == bizOrder ? 'biz_orders' : 'biz_sales')),
          if (st.expenseBy.isNotEmpty)
            section(tr('biz_where_to'), st.expenseBy, p.textFaint,
                (k) => k.isEmpty ? tr('biz_cat_other') : k),
          if (debts.isNotEmpty) ...[
            const SizedBox(height: 22),
            Text(
                '${tr('biz_owed')}: '
                '${money(debts.fold(0, (s, e) => s + e.biz!.debt))}',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: p.text)),
            for (final e in debts)
              InkWell(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                      builder: (_) => BizRecordScreen(
                          model: widget.model, entryId: e.id)),
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: p.divider))),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                                e.biz!.client.isEmpty
                                    ? bizTitle(e.biz!)
                                    : e.biz!.client,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                    color: p.text)),
                            Text('${bizKindLabel(e.biz!, tr)}, ${bizDate(e.ts)}',
                                style: TextStyle(
                                    fontSize: 13, color: p.textSoft)),
                          ],
                        ),
                      ),
                      Text(money(e.biz!.debt),
                          style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: p.moneyDue)),
                      Icon(Icons.chevron_right, size: 20, color: p.textFaint),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
