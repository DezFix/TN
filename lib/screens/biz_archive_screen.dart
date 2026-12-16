import 'package:flutter/material.dart';

import '../src/app_model.dart';
import '../src/biz.dart';
import '../src/biz_widgets.dart';
import '../src/models.dart';
import '../src/theme.dart';
import 'biz_record_screen.dart';
import 'biz_report_screen.dart';

/// Closed orders by month; with [all] it is the search over every record.
class BizArchiveScreen extends StatefulWidget {
  const BizArchiveScreen({
    super.key,
    required this.model,
    required this.chat,
    this.all = false,
  });
  final AppModel model;
  final Chat chat;
  final bool all;
  @override
  State<BizArchiveScreen> createState() => _BizArchiveScreenState();
}

class _BizArchiveScreenState extends State<BizArchiveScreen> {
  final _query = TextEditingController();
  String _filter = 'all'; // all | paid | debt | cancelled

  @override
  void initState() {
    super.initState();
    widget.model.addListener(_onModel);
  }

  @override
  void dispose() {
    widget.model.removeListener(_onModel);
    _query.dispose();
    super.dispose();
  }

  void _onModel() {
    if (mounted) setState(() {});
  }

  int _when(Entry e) => e.biz?.closedAt ?? e.ts;

  @override
  Widget build(BuildContext context) {
    final p = widget.model.p;
    final tr = widget.model.tr;
    final base = widget.model.state
        .ownEntriesFor(widget.chat.id)
        .where((e) =>
            widget.all || ((e.biz?.isOrder ?? false) && e.biz!.isClosed))
        .toList()
      ..sort((a, b) => _when(b).compareTo(_when(a)));
    final words = _query.text
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final shown = base.where((e) {
      final r = e.biz;
      final ok = switch (_filter) {
        'paid' => r != null && !r.cancelled && r.debt == 0,
        'debt' => r != null && r.debt > 0,
        'cancelled' => r?.cancelled ?? false,
        _ => true,
      };
      final text = e.text.toLowerCase();
      return ok && words.every(text.contains);
    }).toList();

    final children = <Widget>[];
    String? month;
    for (final e in shown) {
      final d = DateTime.fromMillisecondsSinceEpoch(_when(e));
      final m = '${d.month.toString().padLeft(2, '0')}.${d.year}';
      if (m != month) {
        month = m;
        final count = shown.where((x) {
          final xd = DateTime.fromMillisecondsSinceEpoch(_when(x));
          return xd.month == d.month && xd.year == d.year;
        }).length;
        children.add(Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 2),
          child: Row(
            children: [
              Expanded(
                child: Text(m,
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: p.text)),
              ),
              Text('$count', style: TextStyle(fontSize: 13, color: p.textSoft)),
            ],
          ),
        ));
      }
      children.add(_row(e));
    }

    return Scaffold(
      backgroundColor: p.bg,
      appBar: bizBar(
        context,
        p,
        tr(widget.all ? 'biz_search' : 'biz_archive'),
        subtitle: '${widget.chat.name} · ${base.length}',
        actions: [
          if (shown.isNotEmpty)
            IconButton(
              tooltip: tr('biz_export'),
              onPressed: () =>
                  shareBizCsv(context, widget.model, widget.chat, shown),
              icon: Icon(Icons.ios_share, color: p.link),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: TextField(
              controller: _query,
              autofocus: widget.all,
              style: TextStyle(fontSize: 15, color: p.text),
              decoration: bizInput(p, hint: tr('biz_archive_search')).copyWith(
                prefixIcon: Icon(Icons.search, size: 20, color: p.textSoft),
                suffixIcon: _query.text.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () => setState(_query.clear),
                        icon: Icon(Icons.close, size: 19, color: p.textSoft)),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          SizedBox(
            height: 58,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              children: [
                for (final (v, key) in const [
                  ('all', 'biz_all'),
                  ('paid', 'biz_f_paid'),
                  ('debt', 'biz_f_debt'),
                  ('cancelled', 'biz_f_cancelled'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: BizChip(
                        label: tr(key),
                        p: p,
                        selected: _filter == v,
                        onTap: () => setState(() => _filter = v)),
                  ),
              ],
            ),
          ),
          Expanded(
            child: shown.isEmpty
                ? SingleChildScrollView(
                    child: tnEmptyState(
                      p: p,
                      icon: Icons.inventory_2_outlined,
                      title: tr(base.isEmpty && !widget.all
                          ? 'biz_archive_empty'
                          : 'biz_nothing_found'),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    itemCount: children.length,
                    itemBuilder: (_, i) => children[i],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _row(Entry e) {
    final p = widget.model.p;
    final tr = widget.model.tr;
    final r = e.biz;
    final Widget? badge = r == null || r.isExpense
        ? null
        : r.cancelled
            ? BizBadge(tr('biz_cancelled'), p.textSoft)
            : r.debt > 0
                ? BizBadge(tr('biz_debt_n', [fmtMoney(r.debt, r.currency)]),
                    p.moneyDue)
                : BizBadge(tr('biz_paid_badge'), p.moneyIn);
    return InkWell(
      onTap: r == null
          ? null
          : () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                    builder: (_) =>
                        BizRecordScreen(model: widget.model, entryId: e.id)),
              ),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: p.divider))),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(r == null ? e.text : bizTitle(r),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: p.text)),
                ),
                if (r != null) ...[
                  const SizedBox(width: 10),
                  Text(fmtMoney(r.isExpense ? -r.total : r.total, r.currency),
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: r.isExpense ? p.moneyOut : p.text)),
                ],
              ],
            ),
            const SizedBox(height: 5),
            Row(
              children: [
                Expanded(
                  child: Text(
                    [
                      if (r != null) bizKindLabel(r, tr),
                      if (r != null && r.client.isNotEmpty) r.client,
                      bizDate(_when(e)),
                    ].join(', '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: p.textSoft),
                  ),
                ),
                if (badge != null) ...[const SizedBox(width: 8), badge],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
