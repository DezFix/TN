import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'alarm_sync.dart';
import 'widget_bridge.dart';

import 'chat_lock.dart';
import 'i18n.dart';
import 'models.dart';
import 'reminders.dart';
import 'safety_copy.dart';
import 'state.dart';
import 'theme.dart';

class AppModel extends ChangeNotifier {
  AppModel({AppState? state}) : state = state ?? AppState() {
    _reloadLanguage();
  }

  final AppState state;
  late String Function(String, [List<String>?]) tr;
  int _stamp = DateTime.now().millisecondsSinceEpoch;

  Palette get p => paletteFor(state.theme);

  void _reloadLanguage() {
    tr = makeTranslator(state.lang);
  }

  Future<void> load() async {
    await ChatLock.init();
    final loaded = await AppState.load();
    state
      ..theme = loaded.theme
      ..lang = loaded.lang
       ..stateUpdatedAt = loaded.stateUpdatedAt
      ..folders.clear()
      ..folders.addAll(loaded.folders)
      ..chats.clear()
      ..chats.addAll(loaded.chats)
      ..entries.clear()
      ..entries.addAll(loaded.entries)
      ..reminders.clear()
      ..reminders.addAll(loaded.reminders);
    state.deleted
      ..clear()
      ..addAll(loaded.deleted);
    state
      ..bizDefaults = loaded.bizDefaults
      ..damaged = loaded.damaged
      ..damagedCopy = loaded.damagedCopy;
    _reloadLanguage();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('tn-widget-lang', state.lang);
    } catch (_) {}
    WidgetBridge.refresh().catchError((_) {});
    _stamp = DateTime.now().millisecondsSinceEpoch;
    final rolled = rolloverRecurring();
    if (rolled > 0) {
      await save();
    }
    notifyListeners();
  }

  /// Brings the pending alarms in line with the state — the source of truth.
  /// Only the changed ones are touched; [full] rebuilds all of them, which
  /// heals reminders lost to plugin hiccups, permission grants, app updates
  /// or changed by the widget and notification buttons.
  /// Trashed chats are skipped: their reminders were cancelled on delete,
  /// and entry deadlines must not keep firing either.
  Future<void> rescheduleAlarms({bool full = false}) =>
      RemindersService.instance.syncAlarms(_wantedAlarms, full: full);

  List<AlarmSpec> _wantedAlarms() {
    final out = <AlarmSpec>[];
    final labels = [tr('notif_postpone'), tr('notif_done')];
    final now = DateTime.now().millisecondsSinceEpoch;
    final byId = {for (final e in state.entries) e.id: e};
    for (final r in state.reminders) {
      if (r.when <= now) continue;
      final chat = state.chatById(r.chatId);
      if (chat == null || chat.isTrashed || !chat.notificationsEnabled) {
        continue;
      }
      // A snoozed recurring task is carried by a reminder with the entry's
      // id (its dueAt keeps the recurrence clock time) — show the task text
      // and never ring once the task is done.
      final owner = byId[r.id];
      if (owner != null && owner.isDone) continue;
      out.add(AlarmSpec(
        r,
        tr('remind_title', [chat.name]),
        owner != null && !ChatLock.isLocked(chat.id, chat.folderId)
            ? entryNotifBody(owner, tr)
            : tr('remind_body'),
        labels,
      ));
    }
    for (final e in state.entries) {
      if (e.dueAt == null || e.dueAt! <= now) continue;
      // Done tasks (incl. just-checked recurring) must not ring.
      if (e.isDone) continue;
      final chat = state.chatById(e.chatId);
      if (chat == null || chat.isTrashed || !chat.notificationsEnabled) {
        continue;
      }
      out.add(AlarmSpec(
        Reminder(id: e.id, chatId: e.chatId, when: e.dueAt!),
        tr('remind_title', [chat.name]),
        notifBodyFor(e, chat),
        labels,
      ));
    }
    return out;
  }

  /// Notification text of [e]; locked chats never show their content there.
  String notifBodyFor(Entry e, Chat chat) =>
      ChatLock.isLocked(chat.id, chat.folderId)
          ? tr('remind_body')
          : entryNotifBody(e, tr);

  /// A chat or folder was locked/unlocked: rebuild alarms (their text) and
  /// the home-screen widgets.
  Future<void> onLockChanged() async {
    await rescheduleAlarms();
    WidgetBridge.refresh().catchError((_) {});
    notifyListeners();
  }

  /// Shifts a due moment (custom reminder or todo deadline) into the future
  /// by [minutes] from now. [key] is DueItem's `id|when`. Returns true when
  /// something was rescheduled.
  Future<bool> snoozeByKey(String key, int minutes) async {
    final sep = key.lastIndexOf('|');
    if (sep <= 0) return false;
    final id = key.substring(0, sep);
    final when = int.tryParse(key.substring(sep + 1));
    if (when == null) return false;
    final target = DateTime.now().millisecondsSinceEpoch + minutes * 60 * 1000;
    var hit = false;
    for (final r in List.of(state.reminders)) {
      if (r.id == id && r.when == when) {
        state.reminders.remove(r);
        state.reminders.add(Reminder(id: r.id, chatId: r.chatId, when: target));
        hit = true;
        break;
      }
    }
    if (!hit) {
      for (final e in state.entries) {
        if (e.id == id && e.dueAt == when) {
          if (e.recurrence != null) {
            // Moving dueAt of a recurring task shifted its clock time for
            // EVERY future occurrence (09:00 daily became 09:17 forever) and
            // could even push today's task into tomorrow. Carry the snooze
            // in a one-off reminder with the same id instead.
            state.reminders.removeWhere((r) => r.id == e.id);
            state.reminders
                .add(Reminder(id: e.id, chatId: e.chatId, when: target));
          } else {
            e.dueAt = target;
          }
          e.updatedAt = DateTime.now().millisecondsSinceEpoch;
          hit = true;
          break;
        }
      }
    }
    if (!hit) return false;
    await save();
    await rescheduleAlarms();
    notifyListeners();
    return true;
  }

  /// Drops a pending snooze (reminder carrying the entry id) of a task that
  /// was completed or reopened for a new occurrence.
  void dropEntrySnooze(Entry e) {
    state.reminders.removeWhere((r) => r.id == e.id);
  }

  /// Recurring tasks reset themselves (see rolloverRecurringTasks); after
  /// the reset we re-arm notifications for the new deadlines.
  int rolloverRecurring() {
    final rolled = rolloverRecurringTasks(state.entries, DateTime.now());
    for (final e in rolled) {
      final chat = state.chatById(e.chatId);
      if (chat == null || chat.isTrashed || !chat.notificationsEnabled) {
        continue;
      }
      RemindersService.instance
          .schedule(
        Reminder(id: e.id, chatId: e.chatId, when: e.dueAt!),
        tr('remind_title', [chat.name]),
        notifBodyFor(e, chat),
        actionLabels: [tr('notif_postpone'), tr('notif_done')],
          )
          .catchError((_) => false);
    }
    return rolled.length;
  }

  Future<void> save() async {
    await state.save();
    _stamp = DateTime.now().millisecondsSinceEpoch;
    // Fire-and-forget: the native widget update must not block saving
    // (in tests the method channel has no handler).
    WidgetBridge.refresh().catchError((_) {});
  }

  /// Applies changes written by another writer (home-screen widget) while the
  /// app was in background. Returns true when something was reloaded.
  Future<bool> syncIfExternal() async {
    try {
      // Reading before our own save lands would drop the newest changes.
      await AppState.settled();
      final prefs = await SharedPreferences.getInstance();
      // The plugin caches values in memory; native widget writes bypass it.
      await prefs.reload();
      final ext = prefs.getInt('tn-state-stamp') ?? 0;
      if (ext <= _stamp || ext == state.savedStamp) return false;
      final raw = prefs.getString(storageKey);
      if (raw == null || raw.isEmpty) return false;
      state.loadFromJson(raw);
      if (state.skippedRecords > 0) {
        await SafetyCopy.write(SafetyCopy.damaged, raw);
      }
      _reloadLanguage();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('tn-widget-lang', state.lang);
      } catch (_) {}
      _stamp = ext;
      final rolled = rolloverRecurring();
      if (rolled > 0) {
        await save();
      }
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> setTheme(String theme) async {
    state.theme = theme;
    await state.save();
    notifyListeners();
  }

  Future<void> setLang(String lang) async {
    state.lang = lang;
    await state.save();
    _reloadLanguage();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('tn-widget-lang', lang);
    } catch (_) {}
    WidgetBridge.refresh().catchError((_) {});
    notifyListeners();
  }

  void refresh() => notifyListeners();
}

String fmtTime(int ts) {
  final dt = DateTime.fromMillisecondsSinceEpoch(ts).toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(dt.hour)}:${two(dt.minute)}';
}

/// Time column of the chat list: the clock for today, otherwise the date.
String fmtListTime(int ts, String Function(String, [List<String>?]) tr) {
  if (ts <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ts).toLocal();
  final now = DateTime.now();
  final day = DateTime(d.year, d.month, d.day);
  if (day == DateTime(now.year, now.month, now.day)) return fmtTime(ts);
  if (day == DateTime(now.year, now.month, now.day - 1)) {
    return tr('yesterday');
  }
  String two(int v) => v.toString().padLeft(2, '0');
  final date = '${two(d.day)}.${two(d.month)}';
  return d.year == now.year ? date : '$date.${two(d.year % 100)}';
}

String fmtDay(int ts, String Function(String, [List<String>?]) tr) {
  final dt = DateTime.fromMillisecondsSinceEpoch(ts).toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(dt.year, dt.month, dt.day);
  if (day == today) return tr('today');
  if (day == DateTime(now.year, now.month, now.day - 1)) {
    return tr('yesterday');
  }
  // Month names come from the i18n table — the old hardcoded Russian list
  // leaked into every interface language.
  final label = '${dt.day} ${tr('month_${dt.month}')}';
  return dt.year == now.year ? label : '$label ${dt.year}';
}

String entryPreview(Entry e, String Function(String, [List<String>?]) tr) {
  switch (e.type) {
    case 'text':
      return e.text.length > 60 ? e.text.substring(0, 60) : e.text;
    case 'biz':
      return e.text.split('\n').first;
    case 'image':
      return tr('photo');
    case 'audio':
      return tr('voice_preview', ['${e.duration ?? 0}']);
    case 'video':
      return tr('video_preview');
    case 'doc':
      final name = (e.mediaName ?? '').trim();
      return name.isEmpty ? tr('attach_doc') : name;
    case 'todo':
      final items = e.items ?? const <TodoItem>[];
      if (items.isEmpty) {
        final t = e.text.trim();
        return t.isEmpty ? tr('todo') : t;
      }
      final open = items.where((i) => !i.done).toList();
      final pool = open.isNotEmpty ? open : items;
      final roots = pool.where((i) => i.parentId == null).toList();
      final pick = roots.isNotEmpty ? roots.first : pool.first;

      // Priority of the task itself, not a "0/1" counter: the list/calendar
      // used to replace every task title with a progress badge.
      var prio = 0;
      for (final i in pool) {
        if (i.priority > prio) prio = i.priority;
      }
      final label = prio > 0 ? '${tr('priority_$prio')}: ' : '';

      var text = pick.text.trim();
      if (text.isEmpty) text = e.text.trim();
      if (text.isEmpty) {
        final done = items.where((i) => i.done).length;
        return tr('todo_progress', ['$done', '${items.length}']);
      }
      if (text.length > 60) text = text.substring(0, 60);
      final done = items.where((i) => i.done).length;
      final progress = items.length > 1 ? ' · $done/${items.length}' : '';
      return '$label$text$progress';
  }
  return '';
}

/// Highest priority among the open tasks of [e] (falls back to all items).
int entryPriority(Entry e) {
  if (e.type != 'todo') return 0;
  final items = e.items ?? const <TodoItem>[];
  final open = items.where((i) => !i.done).toList();
  final pool = open.isNotEmpty ? open : items;
  var prio = 0;
  for (final i in pool) {
    if (i.priority > prio) prio = i.priority;
  }
  return prio;
}

/// Notification body: the actual note/task content, not a generic phrase.
String entryNotifBody(Entry e, String Function(String, [List<String>?]) tr) {
  if (e.type == 'todo') {
    final open = (e.items ?? const <TodoItem>[]).where((i) => !i.done).toList();
    final t = (open.isNotEmpty ? open.map((i) => i.text).join('\n') : e.text)
        .trim();
    if (t.isNotEmpty) return t;
  }
  return entryPreview(e, tr);
}

List<Entry> sortedEntriesFor(AppState state, String chatId) =>
    state.entriesFor(chatId).reversed.toList();
