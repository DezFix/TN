import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../src/app_model.dart';
import '../src/biz.dart';
import '../src/biz_widgets.dart';
import '../src/media.dart';
import '../src/models.dart';

/// New or edited sale / order / expense. Pops with the saved [Entry].
class BizFormScreen extends StatefulWidget {
  const BizFormScreen({
    super.key,
    required this.model,
    required this.chat,
    this.entry,
    this.kind = bizSale,
    this.draft,
    this.photos = const [],
  });

  final AppModel model;
  final Chat chat;
  final Entry? entry;
  final String kind;
  final BizDraft? draft;

  /// Photos already stored by the caller (a receipt just taken).
  final List<String> photos;

  @override
  State<BizFormScreen> createState() => _BizFormScreenState();
}

class _LineCtrl {
  _LineCtrl({String name = '', double qty = 1, int price = 0})
      : name = TextEditingController(text: name),
        qty = TextEditingController(text: fmtQty(qty)),
        price =
            TextEditingController(text: price == 0 ? '' : plainMoney(price));

  final TextEditingController name;
  final TextEditingController qty;
  final TextEditingController price;

  bool get isEmpty => name.text.trim().isEmpty && price.text.trim().isEmpty;

  /// Null when the numbers cannot be read.
  BizLine? read() {
    final q = parseQty(qty.text);
    final pr = price.text.trim().isEmpty ? 0 : parseMoney(price.text);
    if (q == null || pr == null) return null;
    return BizLine(name: name.text.trim(), qty: q, price: pr);
  }

  void dispose() {
    name.dispose();
    qty.dispose();
    price.dispose();
  }
}

class _BizFormScreenState extends State<BizFormScreen> {
  late String _kind;
  late final BizSettings _set = widget.chat.biz!;
  late final String _currency =
      widget.entry?.biz?.currency ?? _set.currency ?? 'RUB';
  final _title = TextEditingController();
  final _details = TextEditingController();
  final _client = TextEditingController();
  final _phone = TextEditingController();
  final _amount = TextEditingController(); // expense total
  final _pay = TextEditingController(); // partial payment / prepayment
  final _lines = <_LineCtrl>[];
  final _gone = <_LineCtrl>[];
  late String _method = _set.methodsOf(_tr).first;
  late String _category = _set.categoriesOf(_tr).first;
  String _payMode = 'full'; // full | part | debt
  final _photos = <String>[];
  final _added = <String>{}; // files created on this screen
  bool _dirty = false;
  bool _saving = false;

  Tr get _tr => widget.model.tr;
  bool get _editing => widget.entry != null;

  @override
  void initState() {
    super.initState();
    final r = widget.entry?.biz;
    _kind = r?.kind ?? widget.kind;
    if (r != null) {
      _title.text = r.title;
      _details.text = r.details;
      _client.text = r.client;
      _phone.text = r.phone;
      _photos.addAll(r.photos);
      if (r.isExpense) {
        _amount.text = plainMoney(r.total);
        _category = r.category;
      } else {
        for (final l in r.lines) {
          _lines.add(_LineCtrl(name: l.name, qty: l.qty, price: l.price));
        }
      }
    }
    _photos.addAll(widget.photos);
    _added.addAll(widget.photos);
    _dirty = widget.photos.isNotEmpty;
    final d = widget.draft;
    if (d != null) {
      _dirty = true;
      _client.text = d.client;
      _title.text = d.name;
      _amount.text = plainMoney((d.price * d.qty).round());
      _lines.add(_LineCtrl(name: d.name, qty: d.qty, price: d.price));
    }
    if (_lines.isEmpty) _lines.add(_LineCtrl());
  }

  @override
  void dispose() {
    for (final c in [_title, _details, _client, _phone, _amount, _pay]) {
      c.dispose();
    }
    for (final l in [..._lines, ..._gone]) {
      l.dispose();
    }
    super.dispose();
  }

  void _touch([String? _]) => setState(() => _dirty = true);

  int get _total {
    if (_kind == bizExpense) return parseMoney(_amount.text) ?? 0;
    return _lines.fold(0, (s, l) => s + (l.read()?.sum ?? 0));
  }

  // ---------------- photos ----------------

  Future<void> _addPhoto() async {
    final p = widget.model.p;
    var camera = false;
    if (Platform.isAndroid || Platform.isIOS) {
      final pick = await bizPick<String>(context, p, _tr('attach_photo'),
          [('camera', _tr('photo_take')), ('gallery', _tr('attach_photo'))], '');
      if (pick == null) return;
      camera = pick == 'camera';
    }
    try {
      final f = await ImagePicker().pickImage(
          source: camera ? ImageSource.camera : ImageSource.gallery);
      if (f == null) return;
      final name = await MediaStore().saveImage(f.path);
      _added.add(name);
      if (!mounted) {
        await MediaStore().remove(name);
        return;
      }
      setState(() {
        _photos.add(name);
        _dirty = true;
      });
    } catch (_) {
      if (mounted) bizToast(context, _tr('photo_error'));
    }
  }

  // ---------------- saving ----------------

  Future<void> _save() async {
    if (_saving) return;
    void fail(String key) => bizToast(context, _tr(key));

    final expense = _kind == bizExpense;
    final lines = <BizLine>[];
    if (expense) {
      final v = parseMoney(_amount.text);
      if (v == null || v == 0) return fail('biz_need_amount');
      lines.add(BizLine(
          name: _title.text.trim().isEmpty ? _category : _title.text.trim(),
          price: v));
    } else {
      for (final l in _lines) {
        if (l.isEmpty) continue;
        final line = l.read();
        if (line == null) return fail('biz_bad_amount');
        if (line.name.isEmpty) return fail('biz_need_amount');
        lines.add(line);
      }
    }
    if (_kind == bizSale && lines.fold(0, (s, l) => s + l.sum) == 0) {
      return fail('biz_need_amount');
    }
    if (_kind == bizOrder && _title.text.trim().isEmpty && lines.isEmpty) {
      return fail('biz_need_title');
    }
    if (!expense && _set.requireClient && _client.text.trim().isEmpty) {
      return fail('biz_need_client');
    }
    final total = lines.fold(0, (s, l) => s + l.sum);

    // Money taken right now (only for a new record: later payments are
    // managed on the record's own screen).
    var payNow = 0;
    if (!_editing && !expense) {
      if (_kind == bizSale && _payMode == 'full') {
        payNow = total;
      } else if (_kind == bizOrder || _payMode == 'part') {
        if (_pay.text.trim().isNotEmpty) {
          final v = parseMoney(_pay.text);
          if (v == null) return fail('biz_bad_amount');
          payNow = v;
        }
      }
    }

    _saving = true;
    HapticFeedback.lightImpact();
    final state = widget.model.state;
    final now = DateTime.now();
    final ms = now.millisecondsSinceEpoch;
    // The database may have been reloaded while the form was open (widget,
    // notification button): write into the live record, not the old copy.
    final live = _editing
        ? state.entries.firstWhere((x) => x.id == widget.entry!.id,
            orElse: () => widget.entry!)
        : null;
    final old = live?.biz;
    final r = old ??
        BizRecord(
          kind: _kind,
          currency: _currency,
          warrantyDays: _kind == bizOrder ? _set.warrantyDays : 0,
        );
    final dropped =
        (old?.photos ?? const <String>[]).where((f) => !_photos.contains(f));
    final toRemove = dropped.toList();
    r
      ..title = _kind == bizSale ? '' : _title.text.trim()
      ..details = _details.text.trim()
      ..client = expense ? '' : _client.text.trim()
      ..phone = _kind == bizOrder ? _phone.text.trim() : r.phone
      ..category = expense ? _category : ''
      ..lines = lines
      ..photos = List.of(_photos);

    Entry e;
    if (_editing) {
      e = live!..editedAt = ms;
    } else {
      if (_kind == bizOrder) {
        final first = _set.statusesOf(_tr).first;
        r
          ..number =
              nextOrderNumber(_set, state.ownEntriesFor(widget.chat.id))
          ..statusId = first.id
          ..steps.add(BizStep(name: first.name, ts: ms));
        (state.chatById(widget.chat.id)?.biz ?? _set).lastNumber = r.number!;
      }
      if (payNow > 0) {
        r.pays.add(BizPay(amount: payNow, method: _method, ts: ms));
      }
      e = Entry(
          id: uid('e'), chatId: widget.chat.id, type: 'biz', ts: ms, biz: r);
      state.entries.add(e);
    }
    await saveBizEntry(widget.model, e);
    for (final f in toRemove) {
      await MediaStore().removeIfUnreferenced(f, state.entries);
    }
    // Photos taken here and removed again before saving.
    for (final f in _added.where((f) => !_photos.contains(f))) {
      await MediaStore().removeIfUnreferenced(f, state.entries);
    }
    if (!mounted) return;
    _dirty = false;
    Navigator.pop(context, e);
  }

  Future<void> _leave() async {
    if (!await bizConfirm(context, widget.model.p, _tr, _tr('biz_discard'),
        _tr('biz_leave'))) {
      return;
    }
    for (final f in _added) {
      unawaited(MediaStore().remove(f));
    }
    if (!mounted) return;
    setState(() => _dirty = false);
    Navigator.pop(context);
  }

  // ---------------- clients ----------------

  /// Earlier clients of this chat, newest first, matching what is typed.
  List<(String, String)> _clients() {
    final q = _client.text.trim().toLowerCase();
    final seen = <String, String>{};
    final list = widget.model.state.ownEntriesFor(widget.chat.id)
      ..sort((a, b) => b.ts.compareTo(a.ts));
    for (final e in list) {
      final name = e.biz?.client ?? '';
      if (name.isEmpty || name.toLowerCase() == q) continue;
      if (q.isNotEmpty && !name.toLowerCase().contains(q)) continue;
      final phone = e.biz!.phone;
      if (!seen.containsKey(name) || seen[name]!.isEmpty) seen[name] = phone;
      if (seen.length >= 5) break;
    }
    return [for (final e in seen.entries) (e.key, e.value)];
  }

  // ---------------- build ----------------

  @override
  Widget build(BuildContext context) {
    final p = widget.model.p;
    final tr = _tr;
    final expense = _kind == bizExpense;
    final order = _kind == bizOrder;
    final kinds = [
      for (final k in const [bizSale, bizOrder, bizExpense])
        if (_set.buttons.contains(k) || k == _kind) k,
    ];
    final clients = expense ? const <(String, String)>[] : _clients();

    Widget gap(Widget child) =>
        Padding(padding: const EdgeInsets.only(bottom: 16), child: child);
    Widget field(TextEditingController c, String label,
            {TextInputType? keyboard, int maxLines = 1, int? maxLength}) =>
        TextField(
          controller: c,
          keyboardType: keyboard,
          minLines: 1,
          maxLines: maxLines,
          maxLength: maxLength,
          textCapitalization: keyboard == null
              ? TextCapitalization.sentences
              : TextCapitalization.none,
          style: TextStyle(fontSize: 15, color: p.text),
          decoration: bizInput(p, label: label),
          onChanged: _touch,
        );

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        backgroundColor: p.bg,
        appBar: bizBar(
            context, p, tr(_editing ? 'biz_edit_record' : 'biz_new_record'),
            leading: Icons.close),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
          children: [
            if (!_editing && kinds.length > 1)
              gap(BizChips(children: [
                for (final k in kinds)
                  BizChip(
                      label: tr('biz_$k'),
                      p: p,
                      selected: k == _kind,
                      onTap: () => setState(() => _kind = k)),
              ])),
            if (expense) ...[
              gap(TextField(
                key: const ValueKey('biz-amount'),
                controller: _amount,
                autofocus: !_editing && widget.draft == null,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [amountFormatter],
                style: TextStyle(
                    fontSize: 22, fontWeight: FontWeight.w700, color: p.text),
                decoration: bizInput(p, label: tr('biz_amount')).copyWith(
                    suffixText: bizSymbol(_currency),
                    suffixStyle: TextStyle(fontSize: 18, color: p.textSoft)),
                onChanged: _touch,
              )),
              gap(field(_title, tr('biz_what'), maxLength: 120)),
              gap(Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BizLabel(tr('biz_category'), p: p),
                  BizChips(children: [
                    for (final c in {
                      ..._set.categoriesOf(tr),
                      if (_category.isNotEmpty) _category,
                    })
                      BizChip(
                          label: c,
                          p: p,
                          selected: c == _category,
                          onTap: () => setState(() {
                                _category = c;
                                _dirty = true;
                              })),
                  ]),
                ],
              )),
            ] else ...[
              if (order)
                gap(field(_title, tr('biz_order_what'),
                    maxLines: 3, maxLength: 160)),
              gap(Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  field(_client, tr('biz_client'), maxLength: 80),
                  if (clients.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final (name, phone) in clients)
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: BizChip(
                                    label: name,
                                    p: p,
                                    onTap: () => setState(() {
                                          _client.text = name;
                                          if (phone.isNotEmpty) {
                                            _phone.text = phone;
                                          }
                                          _dirty = true;
                                        })),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              )),
              if (order)
                gap(field(_phone, tr('biz_phone'),
                    keyboard: TextInputType.phone, maxLength: 30)),
              gap(Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BizLabel(tr('biz_lines'), p: p),
                  for (var i = 0; i < _lines.length; i++) _lineRow(i),
                  TextButton.icon(
                    onPressed: () => setState(() => _lines.add(_LineCtrl())),
                    icon: Icon(Icons.add, size: 19, color: p.link),
                    label: Text(tr('biz_add_line'),
                        style: TextStyle(
                            color: p.link, fontWeight: FontWeight.w600)),
                  ),
                ],
              )),
              if (!_editing) gap(_payBlock(order)),
            ],
            gap(field(_details, tr('biz_details'),
                maxLines: 5, maxLength: 1000)),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final f in _photos)
                  BizPhoto(
                      key: ValueKey(f),
                      name: f,
                      p: p,
                      onRemove: () => setState(() {
                            _photos.remove(f);
                            _dirty = true;
                          })),
                SizedBox(
                  width: 84,
                  height: 84,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: EdgeInsets.zero,
                      side: BorderSide(color: p.textFaint),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: _addPhoto,
                    child: Icon(Icons.add_a_photo_outlined,
                        color: p.textSoft, semanticLabel: tr('attach_photo')),
                  ),
                ),
              ],
            ),
          ],
        ),
        bottomNavigationBar: Padding(
          padding:
              EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: BizFooter(
            p: p,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('biz_total'),
                          style: TextStyle(fontSize: 12, color: p.textSoft)),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(fmtMoney(_total, _currency),
                            style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                color: p.text)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: BizButton(
                      label: tr('save'),
                      p: p,
                      icon: Icons.check,
                      onTap: _save),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _lineRow(int i) {
    final p = widget.model.p;
    final l = _lines[i];
    const number = TextInputType.numberWithOptions(decimal: true);
    Widget cell(TextEditingController c, String label,
            {TextInputType? keyboard}) =>
        TextField(
          controller: c,
          keyboardType: keyboard,
          inputFormatters: keyboard == null ? null : [amountFormatter],
          textCapitalization: keyboard == null
              ? TextCapitalization.sentences
              : TextCapitalization.none,
          style: TextStyle(fontSize: 15, color: p.text),
          decoration: bizInput(p, label: label),
          onChanged: _touch,
        );
    return Padding(
      key: ObjectKey(l),
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(flex: 5, child: cell(l.name, _tr('biz_line_name'))),
          const SizedBox(width: 6),
          Expanded(
              flex: 2, child: cell(l.qty, _tr('biz_qty'), keyboard: number)),
          const SizedBox(width: 6),
          Expanded(
              flex: 3,
              child: cell(l.price, _tr('biz_price'), keyboard: number)),
          if (_lines.length > 1)
            SizedBox(
              width: 36,
              child: IconButton(
                padding: EdgeInsets.zero,
                tooltip: _tr('delete'),
                onPressed: () => setState(() {
                  _gone.add(_lines.removeAt(i));
                  _dirty = true;
                }),
                icon: Icon(Icons.close, size: 19, color: p.textSoft),
              ),
            ),
        ],
      ),
    );
  }

  Widget _payBlock(bool order) {
    final p = widget.model.p;
    final tr = _tr;
    final showAmount = order || _payMode == 'part';
    final showMethod = order ? _pay.text.trim().isNotEmpty : _payMode != 'debt';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!order) ...[
          BizLabel(tr('biz_payment'), p: p),
          BizChips(children: [
            for (final (v, key) in const [
              ('full', 'biz_paid'),
              ('part', 'biz_partial'),
              ('debt', 'biz_on_credit'),
            ])
              BizChip(
                  label: tr(key),
                  p: p,
                  selected: _payMode == v,
                  onTap: () => setState(() => _payMode = v)),
          ]),
        ],
        if (showAmount) ...[
          if (!order) const SizedBox(height: 10),
          TextField(
            controller: _pay,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [amountFormatter],
            style: TextStyle(fontSize: 15, color: p.text),
            decoration:
                bizInput(p, label: tr(order ? 'biz_prepay' : 'biz_amount'))
                    .copyWith(suffixText: bizSymbol(_currency)),
            onChanged: _touch,
          ),
        ],
        if (showMethod) ...[
          const SizedBox(height: 12),
          BizLabel(tr('biz_method'), p: p),
          BizChips(children: [
            for (final m in _set.methodsOf(tr))
              BizChip(
                  label: m,
                  p: p,
                  selected: m == _method,
                  onTap: () => setState(() => _method = m)),
          ]),
        ],
      ],
    );
  }
}
