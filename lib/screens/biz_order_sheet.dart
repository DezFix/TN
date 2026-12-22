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

/// Order form, opened like the task sheet: the text is already typed, the
/// rest is filled in here. Returns the saved [Entry], null when cancelled.
Future<Entry?> showBizOrderSheet(
  BuildContext context,
  AppModel model,
  Chat chat, {
  Entry? entry,
  String title = '',
  List<String> photos = const [],
}) =>
    showModalBottomSheet<Entry>(
      context: context,
      // Not modalBg: in the dark theme input fields have that very colour.
      backgroundColor: model.p.bg,
      isScrollControlled: true,
      // Swiping down would close the sheet without asking about the input.
      enableDrag: false,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (_) => BizOrderSheet(
          model: model, chat: chat, entry: entry, title: title, photos: photos),
    );

class BizOrderSheet extends StatefulWidget {
  const BizOrderSheet({
    super.key,
    required this.model,
    required this.chat,
    this.entry,
    this.title = '',
    this.photos = const [],
  });

  final AppModel model;
  final Chat chat;
  final Entry? entry;
  final String title;

  /// Photos already stored by the caller.
  final List<String> photos;

  @override
  State<BizOrderSheet> createState() => _BizOrderSheetState();
}

class _LineCtrl {
  _LineCtrl({required this.cost, this.old, this.label = 'biz_line_name'})
      : own = old?.own ?? false,
        name = TextEditingController(text: old == null ? '' : _name(old)),
        price = TextEditingController(
            text: old == null || old.sum == 0 ? '' : plainMoney(old.sum));

  static String _name(BizLine l) =>
      l.qty == 1 ? l.name : '${l.name} × ${fmtQty(l.qty)}';

  /// The saved line; null for one added just now.
  final BizLine? old;
  final TextEditingController name;
  final TextEditingController price;

  /// Minus: money spent. Plus: money earned.
  bool cost;

  /// Minus that the client does not pay back.
  bool own;

  /// Text key of the name field.
  final String label;

  bool get isEmpty => name.text.trim().isEmpty && price.text.trim().isEmpty;

  /// The amount was not touched. Keeps sums that cannot be typed: an order
  /// of 1.32.2 done at a loss has a negative line.
  bool get _same => old != null && price.text == plainMoney(old!.sum);

  /// Null when the text is not an amount.
  int? get sum => _same
      ? old!.sum
      : price.text.trim().isEmpty
          ? 0
          : parseMoney(price.text);

  BizLine toLine(String fallback, int now, int created) {
    final ts = cost
        ? (old == null || !old!.cost ? now : old!.ts ?? created)
        : null;
    final text = name.text.trim();
    if (_same && text == _name(old!)) {
      return BizLine(
          name: old!.name,
          qty: old!.qty,
          price: old!.price,
          cost: cost,
          own: own,
          ts: ts);
    }
    return BizLine(
        name: text.isEmpty ? fallback : text,
        price: sum ?? 0,
        cost: cost,
        own: own,
        ts: ts);
  }

  void dispose() {
    name.dispose();
    price.dispose();
  }
}

class _BizOrderSheetState extends State<BizOrderSheet> {
  late final BizSettings _set = widget.chat.biz!;
  late final String _currency =
      widget.entry?.biz?.currency ?? _set.currency ?? 'RUB';
  late final _title = TextEditingController(text: widget.title);
  final _client = TextEditingController();
  final _phone = TextEditingController();
  final _prepay = TextEditingController();
  final _details = TextEditingController();
  final _lines = <_LineCtrl>[];
  final _gone = <_LineCtrl>[];
  late String _method = _set.methodsOf(_tr).first;
  DateTime? _due;
  final _photos = <String>[];
  final _added = <String>{}; // files created on this screen
  bool _more = false;
  bool _dirty = false;
  bool _saving = false;

  Tr get _tr => widget.model.tr;
  bool get _editing => widget.entry != null;

  @override
  void initState() {
    super.initState();
    final r = widget.entry?.biz;
    if (r != null) {
      _title.text = r.title;
      _client.text = r.client;
      _phone.text = r.phone;
      _details.text = r.details;
      _photos.addAll(r.photos);
      for (final l in r.lines) {
        _lines.add(_LineCtrl(cost: l.cost, old: l));
      }
      final due = widget.entry!.dueAt;
      if (due != null) _due = DateTime.fromMillisecondsSinceEpoch(due);
    }
    _photos.addAll(widget.photos);
    _added.addAll(widget.photos);
    _more = _photos.isNotEmpty || _details.text.isNotEmpty;
    _dirty = widget.photos.isNotEmpty;
    if (!_editing) {
      // Only a suggestion: any line can be removed or change its sign.
      _lines.addAll([
        _LineCtrl(cost: true, label: 'biz_part'),
        _LineCtrl(cost: false, label: 'biz_work'),
      ]);
    }
  }

  @override
  void dispose() {
    for (final c in [_title, _client, _phone, _prepay, _details]) {
      c.dispose();
    }
    for (final l in [..._lines, ..._gone]) {
      l.dispose();
    }
    super.dispose();
  }

  void _touch([String? _]) => setState(() => _dirty = true);

  /// Name of a line left without one.
  String _lineName(_LineCtrl l) => _tr(l.label != 'biz_line_name'
      ? l.label
      : l.cost
          ? 'biz_part'
          : 'biz_work');

  int get _total => _lines.fold(0, (s, l) => s + (l.own ? 0 : l.sum ?? 0));
  int get _earned =>
      _total - _lines.fold(0, (s, l) => s + (l.cost ? l.sum ?? 0 : 0));

  Future<void> _pickSign(_LineCtrl l) async {
    final v = await bizPick<int>(
        context,
        widget.model.p,
        _tr('biz_sign'),
        [
          (0, _tr('biz_sign_plus')),
          (1, _tr('biz_sign_minus')),
          (2, _tr('biz_sign_own')),
        ],
        l.own ? 2 : (l.cost ? 1 : 0));
    if (v == null || !mounted) return;
    setState(() {
      l.cost = v > 0;
      l.own = v == 2;
      _dirty = true;
    });
  }

  // ---------------- due date ----------------

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  DateTime _evening(DateTime day) {
    final now = DateTime.now();
    final at = DateTime(day.year, day.month, day.day, 18);
    if (at.isAfter(now)) return at;
    // Today after 18:00: an hour from now, still today.
    final later = now.add(const Duration(hours: 1));
    return _sameDay(later, day)
        ? DateTime(day.year, day.month, day.day, later.hour, later.minute)
        : DateTime(day.year, day.month, day.day, 23, 59);
  }

  void _setDue(DateTime? v) => setState(() {
        _due = v;
        _dirty = true;
      });

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final due = _due ?? now;
    // An old order may be due outside the usual range: the picker would throw.
    final first = DateTime(now.year - 1);
    final last = DateTime(now.year + 2, 12, 31);
    final d = await showDatePicker(
      context: context,
      initialDate: due,
      firstDate: due.isBefore(first) ? due : first,
      lastDate: due.isAfter(last) ? due : last,
    );
    if (d == null || !mounted) return;
    final t = _due;
    _setDue(t == null
        ? _evening(d)
        : DateTime(d.year, d.month, d.day, t.hour, t.minute));
  }

  Future<void> _pickTime() async {
    final d = _due!;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(d),
      initialEntryMode: TimePickerEntryMode.input,
    );
    if (t == null || !mounted) return;
    _setDue(DateTime(d.year, d.month, d.day, t.hour, t.minute));
  }

  // ---------------- photos ----------------

  Future<void> _addPhoto() async {
    var camera = false;
    if (Platform.isAndroid || Platform.isIOS) {
      final pick = await bizPick<String>(
          context,
          widget.model.p,
          _tr('attach_photo'),
          [('camera', _tr('photo_take')), ('gallery', _tr('attach_photo'))],
          '');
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
      if (mounted) setState(() => _error = _tr('photo_error'));
    }
  }

  // ---------------- saving ----------------

  String? _error;

  Future<void> _save() async {
    if (_saving) return;
    void fail(String key) => setState(() => _error = _tr(key));

    final title = _title.text.trim();
    if (title.isEmpty) return fail('biz_need_title');
    final ms = DateTime.now().millisecondsSinceEpoch;
    final lines = <BizLine>[];
    for (final l in _lines) {
      if (l.isEmpty) continue;
      if (l.sum == null) return fail('biz_bad_amount');
      lines.add(l.toLine(_lineName(l), ms, widget.entry?.ts ?? ms));
    }
    if (_set.requireClient && _client.text.trim().isEmpty) {
      return fail('biz_need_client');
    }
    // Later payments are managed on the order's own screen.
    var prepay = 0;
    if (!_editing && _prepay.text.trim().isNotEmpty) {
      final v = parseMoney(_prepay.text);
      if (v == null) return fail('biz_bad_amount');
      prepay = v;
    }

    _saving = true;
    HapticFeedback.lightImpact();
    final state = widget.model.state;
    // The database may have been reloaded while the form was open (widget,
    // notification button): write into the live record, not the old copy.
    final live = _editing
        ? state.entries.firstWhere((x) => x.id == widget.entry!.id,
            orElse: () => widget.entry!)
        : null;
    final r = live?.biz ??
        BizRecord(
            kind: bizOrder,
            currency: _currency,
            warrantyDays: _set.warrantyDays);
    final dropped = r.photos.where((f) => !_photos.contains(f)).toList();
    r
      ..title = title
      ..details = _details.text.trim()
      ..client = _client.text.trim()
      ..phone = _phone.text.trim()
      ..lines = lines
      ..photos = List.of(_photos);

    Entry e;
    if (live != null) {
      e = live..editedAt = ms;
    } else {
      final first = _set.statusesOf(_tr).first;
      r
        ..number = nextOrderNumber(_set, state.ownEntriesFor(widget.chat.id))
        ..statusId = first.id
        ..steps.add(BizStep(name: first.name, ts: ms));
      (state.chatById(widget.chat.id)?.biz ?? _set).lastNumber = r.number!;
      if (prepay > 0) {
        r.pays.add(BizPay(amount: prepay, method: _method, ts: ms));
      }
      e = Entry(
          id: uid('e'), chatId: widget.chat.id, type: 'biz', ts: ms, biz: r);
      state.entries.add(e);
    }
    e.dueAt = _due?.millisecondsSinceEpoch;
    await saveBizEntry(widget.model, e);
    for (final f in {...dropped, ..._added.where((f) => !_photos.contains(f))}) {
      await MediaStore().removeIfUnreferenced(f, state.entries);
    }
    if (!mounted) return;
    Navigator.pop(context, e);
  }

  Future<void> _leave() async {
    if (_dirty &&
        !await bizConfirm(context, widget.model.p, _tr, _tr('biz_discard'),
            _tr('biz_leave'))) {
      return;
    }
    for (final f in _added) {
      unawaited(MediaStore().remove(f));
    }
    if (mounted) Navigator.pop(context);
  }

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
    const number = TextInputType.numberWithOptions(decimal: true);

    Widget field(TextEditingController c, String label,
            {TextInputType? keyboard,
            int maxLines = 1,
            int? maxLength,
            bool money = false,
            Key? key}) =>
        TextField(
          key: key,
          controller: c,
          keyboardType: money ? number : keyboard,
          inputFormatters: money ? [amountFormatter] : null,
          minLines: 1,
          maxLines: maxLines,
          maxLength: maxLength,
          textCapitalization: keyboard == null && !money
              ? TextCapitalization.sentences
              : TextCapitalization.none,
          style: TextStyle(fontSize: 15, color: p.text),
          decoration: bizInput(p, label: label)
              .copyWith(suffixText: money ? bizSymbol(_currency) : null),
          onChanged: _touch,
        );
    const gap = SizedBox(height: 14);
    final clients = _clients();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 6, 0),
              child: Row(
                children: [
                  Expanded(
                    child: bizSheetTitle(
                        tr(_editing ? 'biz_edit_order' : 'biz_new_order'), p),
                  ),
                  IconButton(
                    tooltip: tr('close'),
                    onPressed: _leave,
                    icon: Icon(Icons.close, color: p.textSoft),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    field(_title, tr('biz_order_what'),
                        maxLines: 3,
                        maxLength: 160,
                        key: const ValueKey('biz-title')),
                    gap,
                    BizLabel(tr('biz_lines'), p: p),
                    for (var i = 0; i < _lines.length; i++) _lineRow(i, field),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => setState(
                            () => _lines.add(_LineCtrl(cost: true))),
                        icon: Icon(Icons.add, size: 19, color: p.link),
                        label: Text(tr('biz_add_line'),
                            style: TextStyle(
                                color: p.link, fontWeight: FontWeight.w600)),
                      ),
                    ),
                    ..._dueBlock(),
                    gap,
                    Row(
                      children: [
                        Expanded(
                            child: field(_client, tr('biz_client'),
                                maxLength: 80)),
                        const SizedBox(width: 8),
                        Expanded(
                            child: field(_phone, tr('biz_phone'),
                                keyboard: TextInputType.phone, maxLength: 30)),
                      ],
                    ),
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
                    const SizedBox(height: 6),
                    if (!_more)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => setState(() => _more = true),
                          icon:
                              Icon(Icons.expand_more, size: 20, color: p.link),
                          label: Text(
                              tr(_editing ? 'biz_more_edit' : 'biz_more'),
                              style: TextStyle(color: p.link)),
                        ),
                      )
                    else
                      ..._moreBlock(field),
                  ],
                ),
              ),
            ),
            BizFooter(
              p: p,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(_error!,
                          style: TextStyle(fontSize: 13, color: p.moneyOut)),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(tr('biz_client_pays'),
                                style:
                                    TextStyle(fontSize: 12, color: p.textSoft)),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(fmtMoney(_total, _currency),
                                  style: TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700,
                                      color: p.text)),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                  '${tr('biz_earned')}: '
                                  '${fmtMoney(_earned, _currency)}',
                                  style: TextStyle(
                                      fontSize: 13,
                                      color: _earned < 0
                                          ? p.moneyOut
                                          : p.moneyIn)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: BizButton(
                            label: tr(_editing ? 'save' : 'biz_create_order'),
                            p: p,
                            icon: Icons.check,
                            onTap: _save),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _lineRow(
      int i,
      Widget Function(TextEditingController, String, {bool money, int? maxLength})
          field) {
    final p = widget.model.p;
    final l = _lines[i];
    final color = l.cost ? p.moneyOut : p.moneyIn;
    return Padding(
      key: ObjectKey(l),
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          IconButton(
            style: IconButton.styleFrom(
                backgroundColor: color.withValues(alpha: .14),
                foregroundColor: color,
                minimumSize: const Size(44, 44)),
            tooltip: _tr(l.own
                ? 'biz_sign_own'
                : l.cost
                    ? 'biz_sign_minus'
                    : 'biz_sign_plus'),
            onPressed: () => _pickSign(l),
            icon: Icon(
                l.own
                    ? Icons.money_off
                    : l.cost
                        ? Icons.remove
                        : Icons.add,
                size: 22),
          ),
          const SizedBox(width: 8),
          Expanded(
              flex: 4, child: field(l.name, _tr(l.label), maxLength: 80)),
          const SizedBox(width: 8),
          Expanded(flex: 3, child: field(l.price, _tr('biz_price'), money: true)),
          SizedBox(
            width: 32,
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

  List<Widget> _dueBlock() {
    final p = widget.model.p;
    final tr = _tr;
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final d = _due;
    final today = d != null && _sameDay(d, now);
    final next = d != null && _sameDay(d, tomorrow);
    final other = d != null && !today && !next;
    String two(int v) => v.toString().padLeft(2, '0');
    return [
      BizLabel(tr('biz_due'), p: p),
      BizChips(children: [
        BizChip(
            label: tr('sched_no_date'),
            p: p,
            selected: d == null,
            onTap: () => _setDue(null)),
        BizChip(
            label: tr('today'),
            p: p,
            selected: today,
            onTap: () => _setDue(_evening(now))),
        BizChip(
            label: tr('tomorrow'),
            p: p,
            selected: next,
            onTap: () => _setDue(_evening(tomorrow))),
        BizChip(
            label: other ? '${two(d.day)}.${two(d.month)}' : tr('biz_date'),
            p: p,
            selected: other,
            onTap: _pickDate),
        if (d != null)
          BizChip(
              label: '${two(d.hour)}:${two(d.minute)}',
              p: p,
              onTap: _pickTime),
      ]),
    ];
  }

  List<Widget> _moreBlock(
      Widget Function(TextEditingController, String,
              {bool money, int maxLines, int? maxLength})
          field) {
    final p = widget.model.p;
    final tr = _tr;
    return [
      if (!_editing) ...[
        field(_prepay, tr('biz_prepay'), money: true),
        if (_prepay.text.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          BizChips(children: [
            for (final m in _set.methodsOf(tr))
              BizChip(
                  label: m,
                  p: p,
                  selected: m == _method,
                  onTap: () => setState(() => _method = m)),
          ]),
        ],
        const SizedBox(height: 14),
      ],
      field(_details, tr('biz_details'), maxLines: 5, maxLength: 1000),
      const SizedBox(height: 14),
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
    ];
  }
}
