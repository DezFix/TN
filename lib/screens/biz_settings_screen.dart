import 'package:flutter/material.dart';

import '../src/app_model.dart';
import '../src/biz.dart';
import '../src/biz_widgets.dart';
import '../src/models.dart';
import '../src/theme.dart';

/// Business notes options: the defaults for new chats ([chat] is null, from
/// Settings) or the options of one chat.
class BizSettingsScreen extends StatefulWidget {
  const BizSettingsScreen({super.key, required this.model, this.chat});
  final AppModel model;
  final Chat? chat;
  @override
  State<BizSettingsScreen> createState() => _BizSettingsScreenState();
}

class _BizSettingsScreenState extends State<BizSettingsScreen> {
  AppModel get _m => widget.model;
  // Looked up by id: a sync may replace the chat object while this is open.
  BizSettings get _s {
    final chat = widget.chat;
    if (chat == null) return _m.state.bizDefaults;
    return _m.state.chatById(chat.id)?.biz ?? chat.biz!;
  }

  Future<void> _apply(VoidCallback change) async {
    setState(change);
    await _m.save();
    _m.refresh();
  }

  Future<void> _currency() async {
    final tr = _m.tr;
    final auto = currencyForLang(_m.state.lang);
    final v = await bizPick<String>(
      context,
      _m.p,
      tr('biz_currency'),
      [
        if (widget.chat == null)
          ('', '${tr('biz_by_lang')} (${bizSymbol(auto)})'),
        for (final c in bizCurrencies)
          (c, '${tr('biz_cur_$c')} ${bizSymbol(c)}'),
      ],
      _s.currency ?? '',
    );
    if (v == null) return;
    await _apply(() => _s.currency = v.isEmpty ? null : v);
  }

  Future<void> _names(String title, List<String> now,
      void Function(List<String>) set) async {
    final res = await bizEditList(
      context,
      _m,
      title,
      [for (var i = 0; i < now.length; i++) BoardColumn(id: 'i$i', name: now[i])],
    );
    if (res == null) return;
    await _apply(() => set({for (final r in res) r.name}.toList()));
  }

  Future<void> _statuses() async {
    final res = await bizEditList(
        context, _m, _m.tr('biz_statuses'), _s.statusesOf(_m.tr),
        min: 2, hint: _m.tr('biz_statuses_hint'));
    if (res == null) return;
    await _apply(() => _s.statuses = res);
  }

  Future<void> _buttons() async {
    final tr = _m.tr;
    final p = _m.p;
    final on = {..._s.buttons};
    await bizSheet<void>(
      context,
      p,
      (_) => StatefulBuilder(
        builder: (_, set) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            bizSheetTitle(tr('biz_buttons'), p),
            const SizedBox(height: 6),
            for (final k in const [bizSale, bizOrder, bizExpense])
              _Switch(
                label: tr('biz_$k'),
                p: p,
                value: on.contains(k),
                onChanged: (v) => set(() => v ? on.add(k) : on.remove(k)),
              ),
          ],
        ),
      ),
    );
    await _apply(() => _s.buttons = [
          for (final k in const [bizSale, bizOrder, bizExpense])
            if (on.contains(k)) k,
        ]);
  }

  @override
  Widget build(BuildContext context) {
    final p = _m.p;
    final tr = _m.tr;
    final s = _s;

    Widget row(String label, String value, VoidCallback onTap) => InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 50),
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: p.divider))),
            child: Row(
              children: [
                Flexible(
                  flex: 3,
                  fit: FlexFit.tight,
                  child: Text(label,
                      style: TextStyle(fontSize: 15, color: p.text)),
                ),
                const SizedBox(width: 10),
                Flexible(
                  flex: 4,
                  fit: FlexFit.tight,
                  child: Text(value,
                      maxLines: 2,
                      textAlign: TextAlign.right,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, color: p.textSoft)),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right, size: 20, color: p.textFaint),
              ],
            ),
          ),
        );
    Widget section(String key) => Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 2),
          child: Text(tr(key),
              style: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w600, color: p.link)),
        );

    final cur = s.currency;
    return Scaffold(
      backgroundColor: p.bg,
      appBar: bizBar(
        context,
        p,
        tr(widget.chat == null ? 'biz_settings' : 'biz_chat_settings'),
        subtitle: widget.chat?.name ?? tr('settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          Text(
              tr(widget.chat == null
                  ? 'biz_settings_hint'
                  : 'biz_settings_chat_hint'),
              style: TextStyle(fontSize: 13, height: 1.4, color: p.textSoft)),
          section('biz_money'),
          row(
              tr('biz_currency'),
              cur == null
                  ? tr('biz_by_lang_now',
                      [bizSymbol(currencyForLang(_m.state.lang))])
                  : '${tr('biz_cur_$cur')} ${bizSymbol(cur)}',
              _currency),
          row(
              tr('biz_methods'),
              s.methodsOf(tr).join(', '),
              () => _names(
                  tr('biz_methods'), s.methodsOf(tr), (v) => s.methods = v)),
          row(
              tr('biz_categories'),
              s.categoriesOf(tr).join(', '),
              () => _names(tr('biz_categories'), s.categoriesOf(tr),
                  (v) => s.categories = v)),
          _Switch(
              label: tr('biz_show_totals'),
              p: p,
              value: s.showTotals,
              onChanged: (v) => _apply(() => s.showTotals = v)),
          section('biz_orders'),
          row(
              tr('biz_statuses'),
              s.statusesOf(tr).map((x) => x.name).join(', '),
              _statuses),
          row(
              tr('biz_to_archive'),
              s.archiveDays == 0
                  ? tr('biz_at_once')
                  : tr('biz_after_days', ['${s.archiveDays}']), () async {
            final v = await bizPick<int>(
                context,
                p,
                tr('biz_to_archive'),
                [
                  (0, tr('biz_at_once')),
                  for (final d in const [1, 7, 30])
                    (d, tr('biz_after_days', ['$d'])),
                ],
                s.archiveDays);
            if (v != null) await _apply(() => s.archiveDays = v);
          }),
          row(
              tr('biz_remind_pick'),
              s.remindDays == 0
                  ? tr('biz_off')
                  : tr('biz_after_days', ['${s.remindDays}']), () async {
            final v = await bizPick<int>(
                context,
                p,
                tr('biz_remind_pick'),
                [
                  (0, tr('biz_off')),
                  for (final d in const [1, 2, 3, 7])
                    (d, tr('biz_after_days', ['$d'])),
                ],
                s.remindDays);
            if (v != null) await _apply(() => s.remindDays = v);
          }),
          section('biz_rec_and_receipt'),
          row(
              tr('biz_buttons'),
              s.buttons.isEmpty
                  ? tr('biz_off')
                  : s.buttons.map((k) => tr('biz_$k')).join(', '),
              _buttons),
          row(
              tr('biz_header'),
              s.header.isEmpty
                  ? tr('biz_not_set')
                  : s.header.split('\n').first, () async {
            final v = await bizEditText(context, _m, tr('biz_header'), s.header,
                hint: tr('biz_header_hint'), maxLines: 5);
            if (v != null) await _apply(() => s.header = v);
          }),
          row(
              tr('biz_warranty'),
              s.warrantyDays == 0
                  ? tr('biz_off')
                  : tr('biz_days', ['${s.warrantyDays}']), () async {
            final v = await bizEditText(context, _m, tr('biz_warranty_days'),
                s.warrantyDays == 0 ? '' : '${s.warrantyDays}',
                keyboard: TextInputType.number);
            if (v == null) return;
            final days = v.isEmpty ? 0 : int.tryParse(v);
            if (days != null && days >= 0 && days <= 3650) {
              await _apply(() => s.warrantyDays = days);
            }
          }),
          _Switch(
              label: tr('biz_require_client'),
              p: p,
              value: s.requireClient,
              onChanged: (v) => _apply(() => s.requireClient = v)),
          const SizedBox(height: 16),
          Text(tr('biz_currency_note'),
              style: TextStyle(fontSize: 13, height: 1.4, color: p.textSoft)),
        ],
      ),
    );
  }
}

class _Switch extends StatelessWidget {
  const _Switch({
    required this.label,
    required this.p,
    required this.value,
    required this.onChanged,
  });
  final String label;
  final Palette p;
  final bool value;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () => onChanged(!value),
        child: Container(
          constraints: const BoxConstraints(minHeight: 50),
          decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: p.divider))),
          child: Row(
            children: [
              Expanded(
                  child: Text(label,
                      style: TextStyle(fontSize: 15, color: p.text))),
              Switch(
                  value: value,
                  activeThumbColor: Colors.white,
                  activeTrackColor: p.accent,
                  onChanged: onChanged),
            ],
          ),
        ),
      );
}
