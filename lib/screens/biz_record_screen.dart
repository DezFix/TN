import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../src/app_model.dart';
import '../src/biz.dart';
import '../src/biz_widgets.dart';
import '../src/dialogs.dart';
import '../src/models.dart';
import '../src/theme.dart';
import '../src/undo.dart';
import '../src/undo_toast.dart';
import 'biz_order_sheet.dart';
import 'biz_receipt_screen.dart';

/// Deletes a record with the usual "Deleted · Undo" toast.
Future<void> deleteBizEntry(
    BuildContext context, AppModel model, Entry e) async {
  HapticFeedback.mediumImpact();
  // Shown first: the calling screen may already be closing.
  UndoToast.show(
    context,
    message: model.tr('deleted'),
    actionLabel: model.tr('undo'),
    p: model.p,
    onUndo: () async {
      await UndoService.restoreEntries(model, [e]);
      model.refresh();
    },
  );
  await UndoService.deleteEntries(model, [e], ownerChatId: e.chatId);
  model.refresh();
}

/// One sale, order or expense with everything that can be done to it.
class BizRecordScreen extends StatefulWidget {
  const BizRecordScreen({super.key, required this.model, required this.entryId});

  final AppModel model;
  final String entryId;

  @override
  State<BizRecordScreen> createState() => _BizRecordScreenState();
}

class _BizRecordScreenState extends State<BizRecordScreen> {
  AppModel get _m => widget.model;
  Tr get _tr => _m.tr;

  @override
  void initState() {
    super.initState();
    _m.addListener(_onModel);
  }

  @override
  void dispose() {
    _m.removeListener(_onModel);
    super.dispose();
  }

  void _onModel() {
    if (mounted) setState(() {});
  }

  Entry? get _entry {
    for (final e in _m.state.entries) {
      if (e.id == widget.entryId) return e;
    }
    return null;
  }

  Future<void> _commit(Entry e) async {
    HapticFeedback.lightImpact();
    await saveBizEntry(_m, e);
  }

  Future<void> _edit(Entry e, Chat chat) =>
      showBizOrderSheet(context, _m, chat, entry: e);

  Future<void> _takePayment(Entry e, BizSettings s) async {
    final res = await showPaySheet(context, _m, s, e.biz!);
    // The database may have been reloaded while the sheet was open.
    final live = _entry;
    if (res?.pay == null || live == null) return;
    live.biz!.pays.add(res!.pay!);
    await _commit(live);
  }

  Future<void> _close(Entry e, BizSettings s) async {
    BizPay? pay;
    if (e.biz!.debt > 0) {
      final res = await showPaySheet(context, _m, s, e.biz!, closing: true);
      if (res == null) return;
      pay = res.pay;
      final live = _entry;
      if (live == null) return;
      e = live;
    }
    final now = DateTime.now();
    closeOrder(e, s.statusesOf(_tr), now, pay: pay);
    await _commit(e);
    if (mounted && isBizArchived(e.biz!, s, now)) {
      bizToast(context, _tr('biz_archive_hint'));
    }
  }

  Future<void> _setStatus(Entry e, BizSettings s, int index) async {
    final statuses = s.statusesOf(_tr);
    if (e.biz!.isClosed || index == statusIndex(e.biz!, statuses)) return;
    if (index == statuses.length - 1) return _close(e, s);
    setOrderStatus(e, statuses[index], statuses, s, DateTime.now());
    await _commit(e);
  }

  Future<void> _cancel(Entry e) async {
    final r = e.biz!;
    var refund = false;
    if (r.paid > 0) {
      final p = _m.p;
      final ans = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: p.modalBg,
          content: Text(
              _tr('biz_cancel_paid', [fmtMoney(r.paid, r.currency)]),
              style: TextStyle(fontSize: 15, color: p.text)),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child:
                    Text(_tr('biz_keep'), style: TextStyle(color: p.textSoft))),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(_tr('biz_refund'),
                    style: TextStyle(
                        color: p.link, fontWeight: FontWeight.w700))),
          ],
        ),
      );
      if (ans == null) return;
      refund = ans;
    } else if (!await bizConfirm(context, _m.p, _tr,
        '${_tr('biz_cancel_order')}?', _tr('biz_cancel_order'))) {
      return;
    }
    final live = _entry;
    if (live == null) return;
    cancelOrder(live, DateTime.now(), _tr('biz_cancelled'), refund: refund);
    await _commit(live);
  }

  Future<void> _remind(Entry e) async {
    final when = await showReminderPicker(context, _m);
    final live = _entry;
    if (when == null || live == null) return;
    live.dueAt = when.millisecondsSinceEpoch;
    await _commit(live);
  }

  Future<void> _call(String phone) async {
    try {
      await launchUrl(
          Uri(scheme: 'tel', path: phone.replaceAll(RegExp(r'[^\d+]'), '')));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final p = _m.p;
    final tr = _tr;
    final e = _entry;
    final chat = e == null ? null : _m.state.chatById(e.chatId);
    final s = chat?.biz;
    final r = e?.biz;
    if (e == null || r == null || chat == null || s == null) {
      return Scaffold(backgroundColor: p.bg, appBar: bizBar(context, p, ''));
    }
    final open = r.isOrder && !r.isClosed;
    return Scaffold(
      backgroundColor: p.bg,
      appBar: bizBar(
        context,
        p,
        bizKindLabel(r, tr),
        subtitle: r.isClosed
            ? tr('biz_closed_on', [bizDate(r.closedAt!, time: true)])
            : tr('biz_created_on', [bizDate(e.ts, time: true)]),
        actions: [
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, color: p.textSoft),
            color: p.modalBg,
            onSelected: (v) async {
              switch (v) {
                case 'edit':
                  await _edit(e, chat);
                case 'receipt':
                  await _receipt(e, chat);
                case 'cancel':
                  await _cancel(e);
                case 'delete':
                  final nav = Navigator.of(context);
                  await deleteBizEntry(context, _m, e);
                  if (mounted) nav.pop();
              }
            },
            itemBuilder: (_) => [
              if (r.isOrder) _item('edit', Icons.edit_outlined, 'edit', p),
              if (!r.isExpense)
                _item('receipt', Icons.receipt_long_outlined, 'biz_receipt', p),
              if (open)
                _item('cancel', Icons.block, 'biz_cancel_order', p),
              _item('delete', Icons.delete_outline, 'biz_delete_record', p,
                  color: p.moneyOut),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        children: [
          if (r.isOrder) _status(e, s),
          if (!r.isExpense && (r.client.isNotEmpty || r.phone.isNotEmpty))
            _clientCard(r),
          if (r.title.isNotEmpty || r.details.isNotEmpty || r.photos.isNotEmpty)
            BizCard(p: p, children: [
              if (r.title.isNotEmpty)
                Text(r.title,
                    style: TextStyle(
                        fontSize: 16,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: p.text)),
              if (r.details.isNotEmpty)
                Padding(
                  padding: EdgeInsets.only(top: r.title.isEmpty ? 0 : 6),
                  child: SelectableText(r.details,
                      style: TextStyle(
                          fontSize: 14, height: 1.4, color: p.textSoft)),
                ),
              if (r.photos.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final f in r.photos)
                      BizPhoto(key: ValueKey(f), name: f, p: p),
                  ]),
                ),
            ]),
          if (r.isOrder) _estimate(e, chat),
          _money(r),
          if (open) _reminder(e),
          if (r.isOrder && r.steps.isNotEmpty)
            BizCard(p: p, children: [
              BizLabel(tr('biz_history'), p: p),
              for (final st in r.steps)
                BizRow(st.name, bizDate(st.ts, time: true), p: p),
            ]),
          if (r.isOrder && r.warrantyDays > 0 && !r.cancelled)
            BizCard(p: p, children: [
              BizRow(
                  tr('biz_warranty'),
                  r.closedAt == null
                      ? tr('biz_days', ['${r.warrantyDays}'])
                      : tr('biz_until', [warrantyEnd(r)]),
                  p: p),
            ]),
        ],
      ),
      bottomNavigationBar: _footer(e, chat, s),
    );
  }

  PopupMenuItem<String> _item(
          String value, IconData icon, String key, Palette p, {Color? color}) =>
      PopupMenuItem(
        value: value,
        child: Row(
          children: [
            Icon(icon, size: 19, color: color ?? p.textSoft),
            const SizedBox(width: 10),
            Text(_tr(key), style: TextStyle(color: color ?? p.text)),
          ],
        ),
      );

  Future<void> _receipt(Entry e, Chat chat) => Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => BizReceiptScreen(model: _m, chat: chat, entry: e)),
      );

  Widget _status(Entry e, BizSettings s) {
    final p = _m.p;
    final r = e.biz!;
    if (r.isClosed) {
      final color = r.cancelled
          ? p.textSoft
          : r.debt > 0
              ? p.moneyDue
              : p.moneyIn;
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .13),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(r.cancelled ? Icons.block : Icons.check_circle_outline,
                color: color),
            const SizedBox(width: 11),
            Expanded(
              child: Text(
                _tr(r.cancelled
                    ? 'biz_cancelled'
                    : r.debt > 0
                        ? 'biz_closed_debt'
                        : 'biz_closed_paid'),
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w600, color: color),
              ),
            ),
          ],
        ),
      );
    }
    final statuses = s.statusesOf(_tr);
    final cur = statusIndex(r, statuses);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < statuses.length; i++)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == cur,
                child: InkWell(
                  onTap: () => _setStatus(e, s, i),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(2, 10, 2, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          height: 5,
                          decoration: BoxDecoration(
                            color: i <= cur ? p.accent : p.divider,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(statuses[i].name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: i == cur
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: i == cur ? p.link : p.textSoft)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _clientCard(BizRecord r) {
    final p = _m.p;
    return BizCard(p: p, children: [
      Row(
        children: [
          CircleAvatar(
              radius: 20,
              backgroundColor: p.bgChat,
              child: Icon(Icons.person_outline, color: p.textSoft)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (r.client.isNotEmpty)
                  Text(r.client,
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: p.text)),
                if (r.phone.isNotEmpty)
                  Text(r.phone,
                      style: TextStyle(fontSize: 13, color: p.textSoft)),
              ],
            ),
          ),
          if (r.phone.isNotEmpty)
            IconButton(
              tooltip: _tr('biz_call'),
              onPressed: () => _call(r.phone),
              style: IconButton.styleFrom(
                  backgroundColor: p.accent.withValues(alpha: .14)),
              icon: Icon(Icons.phone_outlined, color: p.link),
            ),
        ],
      ),
    ]);
  }

  Widget _money(BizRecord r) {
    final p = _m.p;
    final tr = _tr;
    String money(int v) => fmtMoney(v, r.currency);
    return BizCard(p: p, children: [
      if (r.isExpense)
        BizRow(tr('biz_category'), r.category, p: p)
      else if (!r.isOrder)
        for (final l in r.lines) BizRow(_lineName(r, l), money(l.sum), p: p),
      if (!r.isOrder) Divider(height: 17, color: p.divider),
      BizRow(tr(r.isOrder ? 'biz_client_pays' : 'biz_total'), money(r.isExpense ? -r.total : r.total),
          p: p, bold: true, color: r.isExpense ? p.moneyOut : null),
      for (final pay in r.pays)
        BizRow(
            [
              if (pay.amount < 0) tr('biz_returned'),
              pay.method,
              bizDate(pay.ts),
            ].where((x) => x.isNotEmpty).join(', '),
            money(pay.amount),
            p: p,
            color: pay.amount < 0 ? p.moneyOut : p.moneyIn),
      if (r.debt > 0)
        BizRow(tr('biz_left_label'), money(r.debt),
            p: p, bold: true, color: p.moneyDue),
    ]);
  }

  String _lineName(BizRecord r, BizLine l) => l.qty == 1
      ? l.name
      : '${l.name}\n${fmtQty(l.qty)} × ${fmtMoney(l.price, r.currency)}';

  /// The order through the owner's eyes: minus is spent, plus is earned.
  Widget _estimate(Entry e, Chat chat) {
    final p = _m.p;
    final r = e.biz!;
    String money(int v) => fmtMoney(v, r.currency);
    return BizCard(p: p, children: [
      BizLabel(_tr('biz_lines'), p: p),
      if (r.lines.isEmpty)
        Text(_tr('biz_no_price'),
            style: TextStyle(fontSize: 14, color: p.textSoft)),
      for (final l in r.lines)
        BizRow(
            l.own
                ? '${_lineName(r, l)}\n${_tr('biz_own')}'
                : _lineName(r, l),
            l.cost
                ? money(-l.sum)
                : '${l.sum > 0 ? '+' : ''}${money(l.sum)}',
            p: p,
            color: l.cost || l.sum < 0 ? p.moneyOut : p.moneyIn),
      if (!r.isClosed)
        TextButton.icon(
          style: TextButton.styleFrom(
              padding: EdgeInsets.zero, alignment: Alignment.centerLeft),
          onPressed: () => _edit(e, chat),
          icon: Icon(Icons.add, size: 19, color: p.link),
          label: Text(_tr('biz_add_line'), style: TextStyle(color: p.link)),
        ),
      if (r.lines.isNotEmpty) ...[
        Divider(height: 17, color: p.divider),
        BizRow(_tr('biz_earned'), money(r.earned),
            p: p, bold: true, color: r.earned < 0 ? p.moneyOut : p.moneyIn),
      ],
    ]);
  }

  Widget _reminder(Entry e) {
    final p = _m.p;
    final due = e.dueAt;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Expanded(
            child: TextButton.icon(
              style: TextButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: 4)),
              onPressed: () => _remind(e),
              icon: Icon(Icons.notifications_none, size: 20, color: p.link),
              label: Text(
                due == null
                    ? _tr('biz_remind_set')
                    : _tr('biz_due_at', [bizDate(due, time: true)]),
                style: TextStyle(fontSize: 14, color: p.textSoft),
              ),
            ),
          ),
          if (due != null)
            TextButton(
              onPressed: () {
                e.dueAt = null;
                unawaited(_commit(e));
              },
              child: Text(_tr('biz_remind_off'),
                  style: TextStyle(color: p.link)),
            ),
        ],
      ),
    );
  }

  Widget? _footer(Entry e, Chat chat, BizSettings s) {
    final r = e.biz!;
    final p = _m.p;
    final tr = _tr;
    if (r.isExpense) return null;
    final receipt = BizButton(
        label: tr('biz_receipt'),
        p: p,
        icon: Icons.receipt_long_outlined,
        primary: false,
        onTap: () => _receipt(e, chat));
    Widget two(Widget a, Widget b) => BizFooter(
          p: p,
          child: Row(children: [
            Expanded(flex: 2, child: a),
            const SizedBox(width: 8),
            Expanded(flex: 4, child: b),
          ]),
        );

    if (r.isOrder && !r.isClosed) {
      final statuses = s.statusesOf(tr);
      final cur = statusIndex(r, statuses);
      if (cur < statuses.length - 2) {
        return two(
            receipt,
            BizButton(
                label: tr('biz_set_status', [statuses[cur + 1].name]),
                p: p,
                onTap: () => _setStatus(e, s, cur + 1)));
      }
      return two(
          receipt,
          BizButton(
              label: r.debt > 0
                  ? tr('biz_take_close', [fmtMoney(r.debt, r.currency)])
                  : tr('biz_close'),
              p: p,
              onTap: () => _close(e, s)));
    }
    if (r.debt > 0) {
      return two(
          receipt,
          BizButton(
              label: tr('biz_take_payment'),
              p: p,
              icon: Icons.add,
              onTap: () => _takePayment(e, s)));
    }
    if (r.isOrder) {
      return two(
          receipt,
          BizButton(
              label: tr('biz_reopen'),
              p: p,
              icon: Icons.undo,
              primary: false,
              onTap: () {
                reopenOrder(e, s.statusesOf(tr), DateTime.now());
                unawaited(_commit(e));
              }));
    }
    return BizFooter(
        p: p, child: SizedBox(width: double.infinity, child: receipt));
  }
}

String warrantyEnd(BizRecord r) {
  final from =
      DateTime.fromMillisecondsSinceEpoch(r.closedAt ?? DateTime.now().millisecondsSinceEpoch);
  final end = DateTime(from.year, from.month, from.day + r.warrantyDays);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(end.day)}.${two(end.month)}.${end.year}';
}
