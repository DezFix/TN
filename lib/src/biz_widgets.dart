import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_model.dart';
import 'biz.dart';
import 'media.dart';
import 'models.dart';
import 'reminders.dart';
import 'theme.dart';

/// Shared look and small dialogs of the business screens.
extension BizPalette on Palette {
  Color get moneyIn =>
      isDark ? const Color(0xFF86D9A5) : const Color(0xFF17703F);
  Color get moneyOut =>
      isDark ? const Color(0xFFF5A3A3) : const Color(0xFFB03030);
  Color get moneyDue =>
      isDark ? const Color(0xFFF2C66D) : const Color(0xFF7A4F00);
  Color get link => isDark ? accentDk : accent;
}

const _amountFormat = r'[0-9.,\s ]';
final amountFormatter = FilteringTextInputFormatter.allow(
  RegExp(_amountFormat),
);

/// Refreshes the stored text, saves and re-arms the reminder of [e].
Future<void> saveBizEntry(AppModel model, Entry e) async {
  final r = e.biz!;
  e
    ..text = bizText(r, model.tr)
    ..tags = extractTags('${r.title} ${r.details}')
    ..updatedAt = DateTime.now().millisecondsSinceEpoch;
  await model.save();
  model.refresh();
  if (e.dueAt != null) {
    try {
      await RemindersService.instance.requestPermissions();
    } catch (_) {}
  }
  await model.rescheduleAlarms();
}

void bizToast(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        duration: const Duration(milliseconds: 2200),
      ),
    );
}

AppBar bizBar(
  BuildContext context,
  Palette p,
  String title, {
  String? subtitle,
  List<Widget>? actions,
  IconData? leading,
}) => AppBar(
  backgroundColor: p.bg,
  surfaceTintColor: Colors.transparent,
  foregroundColor: p.text,
  elevation: 0,
  titleSpacing: 0,
  leading: IconButton(
    icon: Icon(leading ?? Icons.arrow_back, color: p.textSoft),
    onPressed: () => Navigator.maybePop(context),
  ),
  title: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: p.text,
        ),
      ),
      if (subtitle != null)
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: p.textSoft),
        ),
    ],
  ),
  actions: actions,
);

class BizChip extends StatelessWidget {
  const BizChip({
    super.key,
    required this.label,
    required this.p,
    required this.onTap,
    this.selected = false,
  });

  final String label;
  final Palette p;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    child: Material(
      color: selected ? p.accent : p.bgChat,
      shape: StadiumBorder(
        side: BorderSide(color: selected ? p.accent : p.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 42),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: selected ? Colors.white : p.textSoft,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class BizChips extends StatelessWidget {
  const BizChips({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) =>
      Wrap(spacing: 6, runSpacing: 6, children: children);
}

class BizBadge extends StatelessWidget {
  const BizBadge(this.text, this.color, {super.key});
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .13),
      borderRadius: BorderRadius.circular(TNRadii.pill),
    ),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
    ),
  );
}

class BizRow extends StatelessWidget {
  const BizRow(
    this.label,
    this.value, {
    super.key,
    required this.p,
    this.color,
    this.bold = false,
  });
  final String label;
  final String value;
  final Palette p;
  final Color? color;
  final bool bold;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: LayoutBuilder(
      builder: (_, box) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                height: 1.35,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
                color: bold ? p.text : p.textSoft,
              ),
            ),
          ),
          const SizedBox(width: 12),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth * .62),
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 14,
                height: 1.35,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                color: color ?? p.text,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class BizCard extends StatelessWidget {
  const BizCard({super.key, required this.p, required this.children});
  final Palette p;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      border: Border.all(color: p.divider),
      borderRadius: BorderRadius.circular(TNRadii.lg),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );
}

class BizLabel extends StatelessWidget {
  const BizLabel(this.text, {super.key, required this.p});
  final String text;
  final Palette p;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: p.textSoft,
      ),
    ),
  );
}

InputDecoration bizInput(Palette p, {String? hint, String? label}) =>
    InputDecoration(
      hintText: hint,
      labelText: label,
      hintStyle: TextStyle(color: p.textFaint, fontSize: 15),
      labelStyle: TextStyle(color: p.textSoft, fontSize: 14),
      floatingLabelStyle: TextStyle(color: p.link, fontSize: 14),
      filled: true,
      fillColor: p.bgChat,
      isDense: true,
      counterText: '',
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(TNRadii.md),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(TNRadii.md),
        borderSide: BorderSide(color: p.accent, width: 1.5),
      ),
    );

class BizButton extends StatelessWidget {
  const BizButton({
    super.key,
    required this.label,
    required this.p,
    required this.onTap,
    this.icon,
    this.primary = true,
  });
  final String label;
  final Palette p;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? Colors.white : p.text;
    return SizedBox(
      height: 48,
      child: TextButton(
        style: TextButton.styleFrom(
          backgroundColor: primary ? p.accent : p.bgChat,
          foregroundColor: fg,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(TNRadii.lg),
          ),
        ),
        onPressed: onTap,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 19, color: fg),
                const SizedBox(width: 7),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class BizFooter extends StatelessWidget {
  const BizFooter({super.key, required this.p, required this.child});
  final Palette p;
  final Widget child;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: p.bg,
      border: Border(top: BorderSide(color: p.divider)),
    ),
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: child,
      ),
    ),
  );
}

/// Photo stored in the media folder.
class BizPhoto extends StatefulWidget {
  const BizPhoto({
    super.key,
    required this.name,
    required this.p,
    this.onRemove,
  });
  final String name;
  final Palette p;
  final VoidCallback? onRemove;
  @override
  State<BizPhoto> createState() => _BizPhotoState();
}

class _BizPhotoState extends State<BizPhoto> {
  late final Future<String> _path = MediaStore().pathOf(widget.name);

  void _open(String path) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
        ),
        body: Center(
          child: InteractiveViewer(maxScale: 6, child: Image.file(File(path))),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 84,
    height: 84,
    child: Stack(
      fit: StackFit.expand,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(TNRadii.md),
          child: ColoredBox(
            color: widget.p.bgChat,
            child: FutureBuilder<String>(
              future: _path,
              builder: (_, snap) => snap.data == null
                  ? const SizedBox.shrink()
                  : GestureDetector(
                      onTap: () => _open(snap.data!),
                      child: Image.file(
                        File(snap.data!),
                        fit: BoxFit.cover,
                        cacheWidth: 260,
                        errorBuilder: (_, _, _) => Icon(
                          Icons.broken_image_outlined,
                          color: widget.p.textFaint,
                        ),
                      ),
                    ),
            ),
          ),
        ),
        if (widget.onRemove != null)
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: widget.onRemove,
              icon: const CircleAvatar(
                radius: 11,
                backgroundColor: Colors.black54,
                child: Icon(Icons.close, size: 15, color: Colors.white),
              ),
            ),
          ),
      ],
    ),
  );
}

Widget _handle(Palette p) => Center(
  child: Container(
    width: 36,
    height: 4,
    margin: const EdgeInsets.only(top: 10, bottom: 14),
    decoration: BoxDecoration(
      color: p.divider,
      borderRadius: BorderRadius.circular(2),
    ),
  ),
);

Future<T?> bizSheet<T>(BuildContext context, Palette p, WidgetBuilder body) =>
    showModalBottomSheet<T>(
      context: context,
      backgroundColor: p.modalBg,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: SafeArea(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [_handle(p), body(ctx)],
              ),
            ),
          ),
        ),
      ),
    );

Text bizSheetTitle(String t, Palette p) => Text(
  t,
  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: p.text),
);

/// One value out of several.
Future<T?> bizPick<T>(
  BuildContext context,
  Palette p,
  String title,
  List<(T, String)> options,
  T current,
) => bizSheet<T>(
  context,
  p,
  (ctx) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      bizSheetTitle(title, p),
      const SizedBox(height: 6),
      for (final (value, label) in options)
        InkWell(
          onTap: () => Navigator.pop(ctx, value),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: value == current
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: p.text,
                    ),
                  ),
                ),
                if (value == current)
                  Icon(Icons.check, size: 20, color: p.link),
              ],
            ),
          ),
        ),
    ],
  ),
);

Future<bool> bizConfirm(
  BuildContext context,
  Palette p,
  Tr tr,
  String text,
  String action,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: p.modalBg,
      content: Text(text, style: TextStyle(fontSize: 15, color: p.text)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(tr('cancel'), style: TextStyle(color: p.textSoft)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(
            action,
            style: TextStyle(color: p.link, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Result of [showPaySheet]: [pay] is null when the user chose to close the
/// order with a debt.
class BizPayResult {
  const BizPayResult(this.pay);
  final BizPay? pay;
}

/// Amount and method of a payment, prefilled with what is left to pay.
Future<BizPayResult?> showPaySheet(
  BuildContext context,
  AppModel model,
  BizSettings settings,
  BizRecord record, {
  bool closing = false,
}) => bizSheet<BizPayResult>(
  context,
  model.p,
  (_) => _PayForm(
    model: model,
    settings: settings,
    record: record,
    closing: closing,
  ),
);

class _PayForm extends StatefulWidget {
  const _PayForm({
    required this.model,
    required this.settings,
    required this.record,
    required this.closing,
  });
  final AppModel model;
  final BizSettings settings;
  final BizRecord record;
  final bool closing;
  @override
  State<_PayForm> createState() => _PayFormState();
}

class _PayFormState extends State<_PayForm> {
  late final _amount = TextEditingController(
    text: plainMoney(widget.record.debt),
  );
  late final _methods = widget.settings.methodsOf(widget.model.tr);
  late String _method = _methods.first;
  bool _bad = false;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _submit() {
    final v = parseMoney(_amount.text);
    if (v == null || v == 0) {
      setState(() => _bad = true);
      return;
    }
    Navigator.pop(
      context,
      BizPayResult(
        BizPay(
          amount: v,
          method: _method,
          ts: DateTime.now().millisecondsSinceEpoch,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.model.p;
    final tr = widget.model.tr;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        bizSheetTitle(tr('biz_take_payment'), p),
        const SizedBox(height: 14),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [amountFormatter],
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: p.text,
          ),
          decoration: bizInput(p, label: tr('biz_amount')).copyWith(
            suffixText: bizSymbol(widget.record.currency),
            suffixStyle: TextStyle(fontSize: 18, color: p.textSoft),
            errorText: _bad ? tr('biz_bad_amount') : null,
          ),
          onChanged: (_) {
            if (_bad) setState(() => _bad = false);
          },
        ),
        const SizedBox(height: 14),
        BizLabel(tr('biz_method'), p: p),
        BizChips(
          children: [
            for (final m in _methods)
              BizChip(
                label: m,
                p: p,
                selected: m == _method,
                onTap: () => setState(() => _method = m),
              ),
          ],
        ),
        const SizedBox(height: 18),
        BizButton(
          label: tr(widget.closing ? 'biz_close' : 'biz_take_payment'),
          p: p,
          icon: Icons.check,
          onTap: _submit,
        ),
        if (widget.closing) ...[
          const SizedBox(height: 8),
          BizButton(
            label: tr('biz_close_debt'),
            p: p,
            primary: false,
            onTap: () => Navigator.pop(context, const BizPayResult(null)),
          ),
        ],
      ],
    );
  }
}

/// Editor for a short list (payment methods, categories, statuses). Ids are
/// kept, so renaming a status does not detach the orders standing in it.
Future<List<BoardColumn>?> bizEditList(
  BuildContext context,
  AppModel model,
  String title,
  List<BoardColumn> items, {
  int min = 1,
  String? hint,
}) => bizSheet<List<BoardColumn>>(
  context,
  model.p,
  (_) =>
      _ListForm(model: model, title: title, items: items, min: min, hint: hint),
);

class _ListForm extends StatefulWidget {
  const _ListForm({
    required this.model,
    required this.title,
    required this.items,
    required this.min,
    this.hint,
  });
  final AppModel model;
  final String title;
  final List<BoardColumn> items;
  final int min;
  final String? hint;
  @override
  State<_ListForm> createState() => _ListFormState();
}

class _ListFormState extends State<_ListForm> {
  late final List<(String, TextEditingController)> _rows = [
    for (final i in widget.items) (i.id, TextEditingController(text: i.name)),
  ];
  final _removed = <TextEditingController>[];

  @override
  void dispose() {
    for (final r in _rows) {
      r.$2.dispose();
    }
    for (final c in _removed) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final out = [
      for (final r in _rows)
        if (r.$2.text.trim().isNotEmpty)
          BoardColumn(id: r.$1, name: r.$2.text.trim()),
    ];
    if (out.length < widget.min) return;
    Navigator.pop(context, out);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.model.p;
    final tr = widget.model.tr;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        bizSheetTitle(widget.title, p),
        if (widget.hint != null) ...[
          const SizedBox(height: 6),
          Text(
            widget.hint!,
            style: TextStyle(fontSize: 13, height: 1.35, color: p.textSoft),
          ),
        ],
        const SizedBox(height: 12),
        for (var i = 0; i < _rows.length; i++)
          Padding(
            key: ValueKey(_rows[i].$1),
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _rows[i].$2,
                    maxLength: 30,
                    style: TextStyle(fontSize: 15, color: p.text),
                    decoration: bizInput(p),
                  ),
                ),
                IconButton(
                  tooltip: tr('delete'),
                  onPressed: _rows.length <= widget.min
                      ? null
                      : () =>
                            setState(() => _removed.add(_rows.removeAt(i).$2)),
                  icon: Icon(
                    Icons.close,
                    color: _rows.length <= widget.min ? p.divider : p.textSoft,
                  ),
                ),
              ],
            ),
          ),
        TextButton.icon(
          onPressed: _rows.length >= 12
              ? null
              : () => setState(
                  () => _rows.add((uid('b'), TextEditingController())),
                ),
          icon: Icon(Icons.add, size: 19, color: p.link),
          label: Text(tr('add'), style: TextStyle(color: p.link)),
        ),
        const SizedBox(height: 8),
        BizButton(label: tr('save'), p: p, icon: Icons.check, onTap: _save),
      ],
    );
  }
}

Future<String?> bizEditText(
  BuildContext context,
  AppModel model,
  String title,
  String value, {
  String? hint,
  int maxLines = 1,
  TextInputType? keyboard,
}) {
  final ctrl = TextEditingController(text: value);
  final p = model.p;
  return bizSheet<String>(
    context,
    p,
    (ctx) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        bizSheetTitle(title, p),
        const SizedBox(height: 12),
        TextField(
          controller: ctrl,
          autofocus: true,
          minLines: 1,
          maxLines: maxLines,
          keyboardType:
              keyboard ??
              (maxLines > 1 ? TextInputType.multiline : TextInputType.text),
          style: TextStyle(fontSize: 15, color: p.text),
          decoration: bizInput(p, hint: hint),
        ),
        const SizedBox(height: 14),
        BizButton(
          label: model.tr('save'),
          p: p,
          icon: Icons.check,
          onTap: () => Navigator.pop(ctx, ctrl.text.trim()),
        ),
      ],
    ),
  ).whenComplete(
    // The sheet still paints its field while it slides away.
    () => Timer(const Duration(milliseconds: 600), ctrl.dispose),
  );
}

String bizDate(int ms, {bool time = false}) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  final date = d.year == DateTime.now().year
      ? '${two(d.day)}.${two(d.month)}'
      : '${two(d.day)}.${two(d.month)}.${d.year}';
  return time ? '$date, ${two(d.hour)}:${two(d.minute)}' : date;
}
