import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:record/record.dart';

import '../src/app_lock.dart';
import '../src/app_model.dart';
import '../src/biz.dart';
import '../src/biz_widgets.dart';
import '../src/chat_lock.dart';
import '../src/dialogs.dart';
import '../src/media.dart';
import '../src/models.dart';
import '../src/reminders.dart';
import '../src/theme.dart';
import '../src/voice_ai.dart';
import '../src/widgets.dart';
import 'biz_archive_screen.dart';
import 'biz_order_sheet.dart';
import 'biz_record_screen.dart';
import 'biz_report_screen.dart';
import 'biz_settings_screen.dart';
import 'chat_edit_screen.dart';

IconData bizIcon(String kind) => switch (kind) {
      bizOrder => Icons.build_outlined,
      bizExpense => Icons.north_east,
      _ => Icons.shopping_bag_outlined,
    };

/// Feed of a business chat: orders, made the way tasks are: type or say what
/// has to be done, then fill in the form.
class BizChatScreen extends StatefulWidget {
  const BizChatScreen({
    super.key,
    required this.model,
    required this.chatId,
    this.openEntryId,
  });

  final AppModel model;
  final String chatId;

  /// Record to open right away (search result, notification).
  final String? openEntryId;

  @override
  State<BizChatScreen> createState() => _BizChatScreenState();
}

enum _Voice { idle, download, record, transcribe }

void _dropFile(String? path) {
  if (path == null) return;
  try {
    File(path).deleteSync();
  } catch (_) {}
}

/// Recognised speech as an order title: one line, no final full stop.
String voiceTitle(String raw) {
  final t = raw
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceFirst(RegExp(r'[.…]+$'), '')
      .trim();
  return t.isEmpty ? t : t[0].toUpperCase() + t.substring(1);
}

class _BizChatScreenState extends State<BizChatScreen> {
  final _text = TextEditingController();
  final _list = ScrollController();
  bool _locked = false;

  // Voice -> order title, recognised on the device.
  AudioRecorder? _recorder;
  Timer? _recTimer;
  String? _recPath;
  int _recSec = 0;
  _Voice _voice = _Voice.idle;
  double? _progress;

  AppModel get _m => widget.model;
  Tr get _tr => _m.tr;
  Palette get p => _m.p;
  Chat? get _chat => _m.state.chatById(widget.chatId);

  @override
  void initState() {
    super.initState();
    final chat = _chat;
    if (chat != null) {
      // A chat synced from a device that knows nothing about the options.
      chat.biz ??= _m.state.bizDefaults.forNewChat(_m.state.lang);
      _locked = ChatLock.isLocked(chat.id, chat.folderId) &&
          !ChatLock.isSessionUnlocked(chat.id, chat.folderId);
    }
    _m.addListener(_onModel);
    if (!_locked) _openTarget();
  }

  @override
  void dispose() {
    _m.removeListener(_onModel);
    _recTimer?.cancel();
    final rec = _recorder;
    if (rec != null) {
      final path = _recPath;
      unawaited(() async {
        try {
          await rec.stop();
          await rec.dispose();
        } catch (_) {}
        _dropFile(path);
      }());
    }
    _text.dispose();
    _list.dispose();
    super.dispose();
  }

  void _onModel() {
    if (!mounted) return;
    _chat?.biz ??= _m.state.bizDefaults.forNewChat(_m.state.lang);
    setState(() {});
  }

  void _openTarget() {
    final id = widget.openEntryId;
    if (id == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_m.state.entries.any((e) => e.id == id && e.biz != null)) {
        _openRecord(id);
      }
    });
  }

  Future<void> _openRecord(String id) => Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => BizRecordScreen(model: _m, entryId: id)),
      );

  Future<void> _push(Widget screen) =>
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen));

  // ---------------- new order ----------------

  Future<void> _order({String title = '', List<String> photos = const []}) async {
    final chat = _chat;
    if (chat == null) return;
    final e = await showBizOrderSheet(context, _m, chat,
        title: title, photos: photos);
    if (!mounted) return;
    if (e == null) {
      // Keep dictated words: closing the form must not lose them.
      if (title.isNotEmpty) setState(() => _text.text = title);
      return;
    }
    setState(_text.clear);
    if (_list.hasClients) _list.jumpTo(0);
  }

  void _send() {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    HapticFeedback.lightImpact();
    unawaited(_order(title: text));
  }

  /// Photo of the thing to repair -> order with the picture attached.
  Future<void> _snap() async {
    final camera = Platform.isAndroid || Platform.isIOS;
    try {
      final f = await ImagePicker().pickImage(
          source: camera ? ImageSource.camera : ImageSource.gallery);
      if (f == null) return;
      final name = await MediaStore().saveImage(f.path);
      if (!mounted) {
        await MediaStore().remove(name);
        return;
      }
      await _order(title: _text.text.trim(), photos: [name]);
    } catch (_) {
      if (mounted) bizToast(context, _tr('photo_error'));
    }
  }

  // ---------------- voice ----------------

  Future<void> _startVoice() async {
    if (_voice != _Voice.idle) return;
    HapticFeedback.mediumImpact();
    if (!await VoiceAi.isModelReady()) {
      if (!mounted) return;
      if (!await bizConfirm(
          context, p, _tr, _tr('biz_ai_ask'), _tr('biz_ai_get'))) {
        return;
      }
      if (!mounted) return;
      setState(() {
        _voice = _Voice.download;
        _progress = null;
      });
      final ok = await VoiceAi.ensureModelDownloaded(onProgress: (v) {
        if (mounted && v - (_progress ?? -1) >= .01) {
          setState(() => _progress = v);
        }
      });
      if (!mounted) return;
      setState(() => _voice = _Voice.idle);
      bizToast(context, _tr(ok ? 'biz_ai_ready' : 'ai_model_missing'));
      return;
    }
    try {
      final rec = _recorder ??= AudioRecorder();
      if (!await rec.hasPermission()) {
        if (mounted) bizToast(context, _tr('record_error'));
        return;
      }
      if (!mounted) return;
      final path = '${Directory.systemTemp.path}${Platform.pathSeparator}'
          '${uid('rec')}.m4a';
      _recPath = path;
      await rec.start(const RecordConfig(encoder: AudioEncoder.aacLc),
          path: path);
      if (!mounted) return;
      setState(() {
        _voice = _Voice.record;
        _recSec = 0;
      });
      _recTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _recSec++);
        if (_recSec >= 60) unawaited(_stopVoice());
      });
    } catch (_) {
      if (mounted) bizToast(context, _tr('record_error'));
    }
  }

  Future<void> _stopVoice({bool cancel = false}) async {
    if (_voice != _Voice.record) return;
    _recTimer?.cancel();
    final use = !cancel && _recSec >= 1;
    setState(() {
      _voice = use ? _Voice.transcribe : _Voice.idle;
      _progress = null;
    });
    final path = _recPath;
    _recPath = null;
    try {
      await _recorder?.stop();
    } catch (_) {}
    if (!use) {
      _dropFile(path);
      if (!cancel && mounted) bizToast(context, _tr('rec_too_short'));
      return;
    }
    final text = await VoiceAi.transcribeFile(
      path!,
      appLang: _m.state.lang,
      detectLanguage: false,
      onProgress: (v) {
        if (mounted) setState(() => _progress = v / 100);
      },
    );
    _dropFile(path);
    if (!mounted) return;
    setState(() => _voice = _Voice.idle);
    final title = voiceTitle(text ?? '');
    if (title.isEmpty) {
      bizToast(context, _tr('transcribe_failed'));
      return;
    }
    await _order(title: title);
  }

  // ---------------- menu ----------------

  Future<void> _menu(String v) async {
    final chat = _chat!;
    switch (v) {
      case 'settings':
        await _push(BizSettingsScreen(model: _m, chat: chat));
      case 'edit':
        final res = await Navigator.push<Chat>(
          context,
          MaterialPageRoute(
              builder: (_) => ChatEditScreen(model: _m, chat: chat)),
        );
        if (res == null) return;
        await _m.save();
        _m.refresh();
      case 'search':
        await _push(BizArchiveScreen(model: _m, chat: chat, all: true));
      case 'notif':
        chat.notificationsEnabled = !chat.notificationsEnabled;
        await _m.save();
        await _m.rescheduleAlarms();
        if (!mounted) return;
        setState(() {});
        bizToast(
            context,
            _tr(chat.notificationsEnabled
                ? 'notifications_on'
                : 'notifications_off'));
      case 'lock':
        if (!await AppLock.isEnabled()) {
          if (mounted) bizToast(context, _tr('lock_need_setup'));
          return;
        }
        final lock = !ChatLock.isChatLocked(chat.id);
        await ChatLock.setChat(chat.id, lock);
        if (lock) ChatLock.markSessionUnlocked(chat.id, chat.folderId);
        await _m.onLockChanged();
        if (mounted) setState(() {});
      case 'delete':
        await _deleteChat(chat);
    }
  }

  Future<void> _deleteChat(Chat chat) async {
    final ok = await showDeleteChatDialog(context, _m);
    if (ok != true) return;
    chat.deletedAt = DateTime.now().millisecondsSinceEpoch;
    for (final r in _m.state.reminders.toList()) {
      if (r.chatId == chat.id) {
        await RemindersService.instance.cancel(r);
        _m.state.reminders.remove(r);
      }
    }
    for (final e in _m.state.ownEntriesFor(chat.id)) {
      await RemindersService.instance.cancelById(stableHash(e.id));
    }
    await _m.save();
    await _m.rescheduleAlarms();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _entryMenu(Entry e) async {
    HapticFeedback.mediumImpact();
    final v = await bizPick<String>(
      context,
      p,
      e.biz == null ? _tr('biz_note') : bizKindLabel(e.biz!, _tr),
      [
        if (e.biz?.isOrder ?? true) ('edit', _tr('edit')),
        ('copy', _tr('copy')),
        ('delete', _tr('delete')),
      ],
      '',
    );
    if (v == null || !mounted) return;
    switch (v) {
      case 'edit':
        if (e.biz != null) {
          await showBizOrderSheet(context, _m, _chat!, entry: e);
          return;
        }
        final text =
            await bizEditText(context, _m, _tr('biz_note'), e.text, maxLines: 8);
        if (text == null || text.isEmpty || text == e.text) return;
        final now = DateTime.now().millisecondsSinceEpoch;
        e
          ..text = text
          ..tags = extractTags(text)
          ..editedAt = now
          ..updatedAt = now;
        await _m.save();
        _m.refresh();
      case 'copy':
        await Clipboard.setData(ClipboardData(text: e.text));
        if (mounted) bizToast(context, _tr('copied'));
      case 'delete':
        await deleteBizEntry(context, _m, e);
    }
  }

  // ---------------- build ----------------

  @override
  Widget build(BuildContext context) {
    final chat = _chat;
    if (chat == null || chat.biz == null) {
      return Scaffold(
        backgroundColor: p.bg,
        body: Center(
            child: Text(_tr('chat_deleted'),
                style: TextStyle(color: p.textSoft))),
      );
    }
    if (_locked) {
      return LockScreen(
        tr: _tr,
        onUnlocked: () async {
          ChatLock.markSessionUnlocked(chat.id, chat.folderId);
          if (!mounted) return;
          setState(() => _locked = false);
          _openTarget();
        },
      );
    }
    final s = chat.biz!;
    final own = _m.state.ownEntriesFor(chat.id);
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(
        backgroundColor: p.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 0,
        leading: IconButton(
            icon: Icon(Icons.arrow_back, color: p.textSoft),
            onPressed: () => Navigator.pop(context)),
        title: Row(
          children: [
            ChatAvatar(chat: chat, size: 38, iconSize: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(chat.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: p.text)),
                  Text(_tr('kind_biz'),
                      style: TextStyle(fontSize: 12, color: p.textSoft)),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _tr('biz_archive'),
            onPressed: () => _push(BizArchiveScreen(model: _m, chat: chat)),
            icon: Icon(Icons.inventory_2_outlined, color: p.link),
          ),
          IconButton(
            tooltip: _tr('biz_report'),
            onPressed: () => _push(BizReportScreen(model: _m, chat: chat)),
            icon: Icon(Icons.bar_chart, color: p.link),
          ),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, color: p.textSoft),
            color: p.modalBg,
            onSelected: _menu,
            itemBuilder: (_) => [
              _item('settings', Icons.tune, _tr('biz_chat_settings')),
              _item('search', Icons.search, _tr('biz_search')),
              _item(
                  'notif',
                  chat.notificationsEnabled
                      ? Icons.notifications
                      : Icons.notifications_off,
                  _tr(chat.notificationsEnabled
                      ? 'notifications_on'
                      : 'notifications_off')),
              if (AppLock.supported)
                _item(
                    'lock',
                    ChatLock.isChatLocked(chat.id)
                        ? Icons.lock_rounded
                        : Icons.lock_open_rounded,
                    _tr(ChatLock.isChatLocked(chat.id)
                        ? 'unlock_chat'
                        : 'lock_chat')),
              _item('edit', Icons.edit_outlined, _tr('edit_chat')),
              _item('delete', Icons.delete_outline, _tr('delete'),
                  color: p.moneyOut),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (s.showTotals) _totals(own, s),
          const SizedBox(height: 6),
          Expanded(child: _feed(own, s)),
          _composer(),
        ],
      ),
    );
  }

  PopupMenuItem<String> _item(String v, IconData icon, String label,
          {Color? color}) =>
      PopupMenuItem(
        value: v,
        child: Row(
          children: [
            Icon(icon, size: 19, color: color ?? p.textSoft),
            const SizedBox(width: 10),
            Flexible(
                child: Text(label, style: TextStyle(color: color ?? p.text))),
          ],
        ),
      );

  Widget _totals(List<Entry> own, BizSettings s) {
    final now = DateTime.now();
    final cur = s.currency ?? 'RUB';
    final st = bizStats(
      own,
      cur,
      DateTime(now.year, now.month, now.day).millisecondsSinceEpoch,
      DateTime(now.year, now.month, now.day + 1).millisecondsSinceEpoch,
    );
    final debt = bizDebts(own, cur).fold(0, (a, e) => a + e.biz!.debt);
    Widget stat(String key, int v, Color c) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_tr(key),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: p.textSoft)),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(fmtMoney(v, cur),
                    style: TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w700, color: c)),
              ),
            ],
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 0),
      child: Material(
        color: p.bgChat,
        borderRadius: BorderRadius.circular(TNRadii.lg),
        child: InkWell(
          borderRadius: BorderRadius.circular(TNRadii.lg),
          onTap: () => _push(BizReportScreen(model: _m, chat: _chat!)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                stat('biz_net_today', st.earned,
                    st.earned < 0 ? p.moneyOut : p.moneyIn),
                const SizedBox(width: 8),
                stat('biz_costs', st.spent, p.moneyOut),
                const SizedBox(width: 8),
                stat('biz_owed', debt, p.moneyDue),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _feed(List<Entry> own, BizSettings s) {
    final now = DateTime.now();
    final shown = own.where((e) {
      final r = e.biz;
      return r == null || !isBizArchived(r, s, now);
    }).toList()
      ..sort((a, b) => b.ts.compareTo(a.ts));
    if (shown.isEmpty) {
      return SingleChildScrollView(
        child: tnEmptyState(
          p: p,
          icon: Icons.receipt_long_outlined,
          title: _tr('biz_feed_empty'),
          subtitle: _tr('biz_feed_empty_hint'),
        ),
      );
    }
    return ListView.builder(
      controller: _list,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
      itemCount: shown.length,
      itemBuilder: (_, i) {
        final e = shown[i];
        final newDay = i == shown.length - 1 ||
            fmtDay(shown[i + 1].ts, _tr) != fmtDay(e.ts, _tr);
        return Column(
          key: ValueKey(e.id),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (newDay) Center(child: DayPill(label: fmtDay(e.ts, _tr), p: p)),
            Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: e.biz == null ? _note(e) : _card(e, e.biz!, s),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _bubble({required Widget child, VoidCallback? onTap, required Entry e}) {
    final shape = RoundedRectangleBorder(
      side: BorderSide(color: p.bubbleBorder),
      borderRadius: const BorderRadius.only(
        topLeft: Radius.circular(12),
        topRight: Radius.circular(12),
        bottomLeft: Radius.circular(12),
        bottomRight: Radius.circular(3),
      ),
    );
    return Material(
      color: p.bubbleOwn,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: () => _entryMenu(e),
        onSecondaryTap: () => _entryMenu(e),
        child: Padding(padding: const EdgeInsets.all(12), child: child),
      ),
    );
  }

  Widget _time(Entry e) => Text(fmtTime(e.ts),
      style: TextStyle(fontSize: 12, color: p.textSoft));

  Widget _note(Entry e) => _bubble(
        e: e,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(e.type == 'text' ? e.text : entryPreview(e, _tr),
                style: TNTypography.bubbleText.copyWith(color: p.text)),
            const SizedBox(height: 4),
            _time(e),
          ],
        ),
      );

  Widget _card(Entry e, BizRecord r, BizSettings s) {
    final color = r.isExpense
        ? p.moneyOut
        : r.isOrder
            ? p.link
            : p.moneyIn;
    final late =
        e.dueAt != null && e.dueAt! < DateTime.now().millisecondsSinceEpoch;
    final statuses = s.statusesOf(_tr);
    final Widget? badge;
    if (r.isOrder) {
      final i = statusIndex(r, statuses);
      badge = r.cancelled
          ? BizBadge(_tr('biz_cancelled'), p.textSoft)
          : BizBadge(statuses[i].name,
              i >= statuses.length - 2 ? p.moneyIn : p.link);
    } else if (r.isExpense) {
      badge = r.category.isEmpty ? null : BizBadge(r.category, p.textSoft);
    } else {
      badge = r.debt == 0 ? BizBadge(_tr('biz_paid_badge'), p.moneyIn) : null;
    }
    final amount = fmtMoney(r.isExpense ? -r.total : r.total, r.currency);
    final sub = [
      if (r.client.isNotEmpty) r.client,
      if (r.kind == bizSale && r.pays.isNotEmpty) r.pays.last.method,
      if (r.photos.isNotEmpty) _tr('biz_photos_n', ['${r.photos.length}']),
    ].join(', ');
    return _bubble(
      e: e,
      onTap: () => _openRecord(e.id),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(bizIcon(r.kind), size: 18, color: color),
              const SizedBox(width: 7),
              Text(bizKindLabel(r, _tr),
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: color)),
              const SizedBox(width: 6),
              if (badge != null)
                Expanded(
                    child: Align(alignment: Alignment.centerRight, child: badge)),
            ],
          ),
          const SizedBox(height: 7),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(bizTitle(r),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 15.5,
                        height: 1.3,
                        fontWeight:
                            r.isOrder ? FontWeight.w600 : FontWeight.w400,
                        color: p.text)),
              ),
              const SizedBox(width: 10),
              // Zero is a price too: a job done for free.
              if (r.lines.isNotEmpty)
                Text(amount,
                  style: TextStyle(
                      fontSize: 16.5,
                      height: 1.25,
                      fontWeight: FontWeight.w700,
                      color: r.isExpense
                          ? p.moneyOut
                          : r.debt == 0 && !r.cancelled
                              ? p.moneyIn
                              : p.text)),
            ],
          ),
          if (sub.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(sub,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, color: p.textSoft)),
            ),
          if (e.dueAt != null && !r.isClosed)
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Row(
                children: [
                  Icon(Icons.schedule,
                      size: 15, color: late ? p.moneyOut : p.textSoft),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                        _tr('biz_due_at', [bizDate(e.dueAt!, time: true)]),
                        style: TextStyle(
                            fontSize: 13,
                            color: late ? p.moneyOut : p.textSoft)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 7),
          Row(
            children: [
              Expanded(
                child: r.debt > 0
                    ? Align(
                        alignment: Alignment.centerLeft,
                        child: BizBadge(
                            _tr('biz_left', [fmtMoney(r.debt, r.currency)]),
                            p.moneyDue))
                    : const SizedBox.shrink(),
              ),
              const SizedBox(width: 8),
              _time(e),
            ],
          ),
        ],
      ),
    );
  }

  Widget _composer() => DecoratedBox(
        decoration: BoxDecoration(
            color: p.bgList, border: Border(top: BorderSide(color: p.divider))),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 6, 8),
            child: _voice == _Voice.idle ? _input() : _voiceBar(),
          ),
        ),
      );

  Widget _input() {
    final typed = _text.text.trim().isNotEmpty;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        IconButton(
          tooltip: _tr('photo_take'),
          onPressed: _snap,
          icon: Icon(Icons.photo_camera_outlined, color: p.textSoft),
        ),
        Expanded(
          child: TextField(
            controller: _text,
            minLines: 1,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            style: TextStyle(fontSize: 15, color: p.text),
            decoration: bizInput(p, hint: _tr('biz_order_hint')),
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(width: 6),
        IconButton.filled(
          style: IconButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: Colors.white,
              minimumSize: const Size(46, 46)),
          tooltip: _tr(typed ? 'biz_new_order' : 'biz_dictate'),
          onPressed: typed ? _send : _startVoice,
          icon: Icon(typed ? Icons.send : Icons.mic),
        ),
      ],
    );
  }

  Widget _voiceBar() {
    final recording = _voice == _Voice.record;
    final pct = _progress == null ? '' : ' ${(_progress! * 100).round()}%';
    final label = switch (_voice) {
      _Voice.record => '${_tr('ai_listening')}  '
          '${_recSec ~/ 60}:${(_recSec % 60).toString().padLeft(2, '0')}',
      _Voice.download => '${_tr('biz_ai_loading')}$pct',
      _ => '${_tr('ai_transcribing')}$pct',
    };
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          if (recording)
            IconButton(
              tooltip: _tr('cancel'),
              onPressed: () => _stopVoice(cancel: true),
              icon: Icon(Icons.close, color: p.textSoft),
            )
          else
            Padding(
              padding: const EdgeInsets.all(14),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                    strokeWidth: 2.5, value: _progress, color: p.accent),
              ),
            ),
          if (recording) ...[
            Icon(Icons.mic, size: 20, color: p.moneyOut),
            const SizedBox(width: 8),
          ],
          Expanded(
              child:
                  Text(label, style: TextStyle(fontSize: 15, color: p.text))),
          if (recording)
            IconButton.filled(
              style: IconButton.styleFrom(
                  backgroundColor: p.accent,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(46, 46)),
              tooltip: _tr('todo_done'),
              onPressed: _stopVoice,
              icon: const Icon(Icons.check),
            ),
        ],
      ),
    );
  }
}
