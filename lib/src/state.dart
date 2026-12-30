import 'dart:convert';
import 'dart:isolate';

import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';
import 'biz.dart';
import 'chat_lock.dart';
import 'models.dart';
import 'safety_copy.dart';

class AppState {
  String theme = 'light';
  String lang = 'ru';
  int stateUpdatedAt = 0;
  final List<Folder> folders = [];
  final List<Chat> chats = [];
  final List<Entry> entries = [];
  final List<Reminder> reminders = [];

  /// Settings → Business notes: what a new business chat starts with.
  BizSettings bizDefaults = BizSettings();

  /// Tombstones: id of a permanently deleted entry or chat -> deletion time.
  /// Travels with backups so a cloud merge can no longer resurrect notes
  /// deleted on another device (merge used to only ever add records).
  final Map<String, int> deleted = {};

  static const _tombstoneTtlMs = 180 * 24 * 60 * 60 * 1000;

  void markDeleted(Iterable<String> ids) {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final id in ids) {
      deleted[id] = now;
    }
    deleted.removeWhere((_, t) => now - t > _tombstoneTtlMs);
  }

  void unmarkDeleted(Iterable<String> ids) {
    for (final id in ids) {
      deleted.remove(id);
    }
  }

  /// Last error thrown by [save], if any — the UI can surface it instead of
  /// silently losing data (e.g. disk full).
  Object? lastSaveError;

  /// Records the last parse had to skip because they were malformed.
  int skippedRecords = 0;

  /// The stored database could not be read (fully or partly) at startup; the
  /// untouched original is kept in [damagedCopy].
  bool damaged = false;
  String? damagedCopy;

  List<Entry> entriesFor(String chatId) {
    final own = ownEntriesFor(chatId);
    final rule = chatById(chatId)?.autoCollect;
    if (rule != null && rule.enabled) {
      final seen = own.map((e) => e.id).toSet();
      for (final c in chats) {
        if (c.id == chatId || c.isTrashed) continue;
        if (c.autoCollect?.enabled ?? false) continue;
        if (ChatLock.isHidden(c.id, c.folderId)) continue;
        if (!rule.fromAllChats && c.folderId != rule.sourceFolderId) continue;
        for (final e in entries) {
          if (e.chatId != c.id || seen.contains(e.id)) continue;
          if (e.biz != null) continue; // only its own chat can show it
          if (_matchesCollectRule(e, rule)) {
            own.add(e);
            seen.add(e.id);
          }
        }
      }
    }
    own.sort((a, b) => a.ts.compareTo(b.ts));
    return own;
  }

  List<Entry> ownEntriesFor(String chatId) =>
      entries.where((e) => e.chatId == chatId).toList();

  bool ownsEntry(String chatId, Entry entry) => entry.chatId == chatId;

  bool _matchesCollectRule(Entry e, AutoCollect r) {
    switch (r.typeFilter) {
      case 'todo':
        if (e.type != 'todo') return false;
      case 'note':
        if (e.type == 'todo') return false;
    }
    if (r.dueFilter == 'today' && e.type == 'todo') {
      final due = e.dueAt;
      if (due == null || due > endOfTodayMillis()) return false;
    }
    return true;
  }

  static int endOfTodayMillis() {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    return tomorrow.millisecondsSinceEpoch - 1;
  }

  Chat? chatByRoomId(String roomId) {
    for (final c in chats) {
      if (c.p2pRoomId == roomId && !c.isTrashed) return c;
    }
    return null;
  }

  Chat? chatById(String id) {
    for (final c in chats) {
      if (c.id == id) return c;
    }
    return null;
  }

  Folder? folderById(String id) {
    for (final f in folders) {
      if (f.id == id) return f;
    }
    return null;
  }

  List<Entry> searchEntries(String q) {
    var query = q.toLowerCase();
    // '#tag' restricts the search to hashtag matches.
    final tagOnly = query.startsWith('#');
    if (tagOnly && query.length > 1) query = query.substring(1);
    if (query.isEmpty) return const [];
    final out = <Entry>[];
    for (final e in entries) {
      if (!tagOnly && e.text.toLowerCase().contains(query)) {
        out.add(e);
        continue;
      }
      if (e.tags.any((t) => t.contains(query))) {
        out.add(e);
        continue;
      }
      if (tagOnly) continue;
      final items = e.items ?? const <TodoItem>[];
      if (items.any((i) => i.text.toLowerCase().contains(query))) {
        out.add(e);
      }
    }
    return out;
  }

  /// Parses a record list one by one: a single malformed note must not take
  /// the whole database down with it.
  List<T> _parseRecords<T>(
    Object? raw,
    T Function(Map<String, dynamic>) parse,
  ) {
    if (raw == null) return [];
    if (raw is! List) {
      skippedRecords++;
      return [];
    }
    final out = <T>[];
    for (final item in raw) {
      try {
        out.add(parse(item as Map<String, dynamic>));
      } catch (e, st) {
        skippedRecords++;
        AppLog.error('state.parse', e, st);
      }
    }
    return out;
  }

  void loadFromJson(String raw) {
    final data = jsonDecode(raw) as Map<String, dynamic>;
    skippedRecords = 0;
    final loadedFolders = _parseRecords(data['folders'], Folder.fromJson);
    final loadedChats = _parseRecords(data['chats'], Chat.fromJson);
    final loadedEntries = _parseRecords(data['entries'], Entry.fromJson);
    final loadedReminders = _parseRecords(data['reminders'], Reminder.fromJson);
    final loadedDeleted = _parseDeleted(data['deleted']);

    folders
      ..clear()
      ..addAll(loadedFolders);
    chats
      ..clear()
      ..addAll(loadedChats);
    entries
      ..clear()
      ..addAll(loadedEntries);
    reminders
      ..clear()
      ..addAll(loadedReminders);
    deleted
      ..clear()
      ..addAll(loadedDeleted);
    // Keep the current theme when the backup predates the 'theme' key.
    if (data['theme'] is String) {
      theme = data['theme'] == 'dark' ? 'dark' : 'light';
    }
    stateUpdatedAt = (data['stateUpdatedAt'] as num?)?.toInt() ?? 0;
    if (data['lang'] is String) lang = data['lang'] as String;
    if (data['biz'] is Map<String, dynamic>) {
      bizDefaults = BizSettings.fromJson(data['biz'] as Map<String, dynamic>);
    }
  }

  String toJson() => jsonEncode(_toMap());

  Map<String, dynamic> _toMap() => {
        'stateUpdatedAt': stateUpdatedAt,
        'theme': theme,
        'lang': lang,
        'biz': bizDefaults.toJson(),
    'folders': folders.map((f) => f.toJson()).toList(),
    'chats': chats.map((c) => c.toJson()).toList(),
    'entries': entries.map((e) => e.toJson()).toList(),
    'reminders': reminders.map((r) => r.toJson()).toList(),
    if (deleted.isNotEmpty) 'deleted': deleted,
  };

  /// From this many notes on, the JSON text is built in a background isolate:
  /// the encoding is what froze the interface. Below it the isolate costs
  /// more than it saves.
  static const isolateFrom = 1000;

  static Future<String> _encode(Map<String, dynamic> data) =>
      Isolate.run(() => jsonEncode(data));

  static Map<String, int> _parseDeleted(Object? raw) {
    final out = <String, int>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        if (k is String && v is num) out[k] = v.toInt();
      });
    }
    return out;
  }

  static Future<AppState> load() async {
    final state = AppState();
    String? raw;
    try {
      final prefs = await SharedPreferences.getInstance();
      raw = prefs.getString(storageKey);
      if (raw != null && raw.isNotEmpty) state.loadFromJson(raw);
      state.damaged = state.skippedRecords > 0;
    } catch (e, st) {
      AppLog.error('state.load', e, st);
      state.damaged = true;
    }
    // The next save overwrites the stored text, so keep the original first.
    if (state.damaged && raw != null && raw.isNotEmpty) {
      state.damagedCopy = await SafetyCopy.write(SafetyCopy.damaged, raw);
      if (state.damagedCopy == null) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('$storageKey-damaged', raw);
        } catch (_) {}
      }
    }
    return state;
  }

  Future<void>? _writing;
  Future<void>? _queuedWrite;
  static Future<void>? _lastWrite;

  /// Time stamp of the last database this object wrote.
  int savedStamp = 0;

  /// Completes when every save requested so far is stored. Whoever reads or
  /// edits the stored database directly must wait for it first.
  static Future<void> settled() async {
    while (_lastWrite != null) {
      await _lastWrite;
    }
  }

  /// Completes when the current state is stored. Calls made while a write is
  /// running share the next one, so a burst of changes is written once.
  Future<void> save() {
    final running = _writing;
    if (running == null) {
      return _track(_writing = _write().whenComplete(() => _writing = null));
    }
    return _queuedWrite ??= _track(running.then((_) {
      _queuedWrite = null;
      return save();
    }));
  }

  static Future<void> _track(Future<void> write) {
    late final Future<void> tracked;
    tracked = write.whenComplete(() {
      if (identical(_lastWrite, tracked)) _lastWrite = null;
    });
    return _lastWrite = tracked;
  }

  Future<void> _write() async {
    try {
      lastSaveError = null;
      stateUpdatedAt = DateTime.now().millisecondsSinceEpoch;
      final prefs = await SharedPreferences.getInstance();
      final raw = entries.length < isolateFrom
          ? toJson()
          : await _encode(_toMap());
      await prefs.setString(storageKey, raw);
      // Stamp lets the app detect changes made outside this process
      // (e.g. checking a task from the home-screen widget).
      savedStamp = DateTime.now().millisecondsSinceEpoch;
      await prefs.setInt('tn-state-stamp', savedStamp);
    } catch (e, st) {
      // Never swallow: a failed save used to silently lose user data.
      lastSaveError = e;
      AppLog.error('state.save', e, st);
    }
  }

  /// Its chat was deleted, or the task it postpones was (and is not back).
  bool _reminderIsOrphan(Reminder r) =>
      deleted.containsKey(r.chatId) ||
      (deleted.containsKey(r.id) && !entries.any((e) => e.id == r.id));

  /// Last-write-wins merge of a remote snapshot (cloud backup from another
  /// device). Per-record comparison by `updatedAt` for entries and by
  /// identity for chats/folders/reminders: remote adds what we don't have,
  /// overwrites what is newer, and never deletes local records — so pulling
  /// an older backup can no longer wipe recent notes. Local theme/lang win.
  void mergeFromJson(String raw) {
    final data = jsonDecode(raw) as Map<String, dynamic>;
    skippedRecords = 0;
    final remoteStateUpdatedAt =
        (data['stateUpdatedAt'] as num?)?.toInt() ?? 0;
    final remoteMetadataIsStale = remoteStateUpdatedAt > 0 &&
        stateUpdatedAt > remoteStateUpdatedAt;
    // Union of tombstones first: deletions on either side win over older
    // copies of the same record.
    _parseDeleted(data['deleted']).forEach((id, t) {
      if (t > (deleted[id] ?? 0)) deleted[id] = t;
    });
    if (deleted.isNotEmpty) {
      entries.removeWhere((e) {
        final t = deleted[e.id];
        return (t != null && t >= e.updatedAt) ||
            deleted.containsKey(e.chatId);
      });
      reminders.removeWhere(_reminderIsOrphan);
      chats.removeWhere((c) => deleted.containsKey(c.id));
      folders.removeWhere((f) => deleted.containsKey(f.id));
    }
    final remoteFolders = _parseRecords(data['folders'], Folder.fromJson);
    for (final f in remoteFolders) {
      if (deleted.containsKey(f.id)) continue;
      final i = folders.indexWhere((x) => x.id == f.id);
      if (i < 0) {
        folders.add(f);
      } else if (remoteMetadataIsStale) {
        continue;
      } else if (f.name != folders[i].name || f.color != folders[i].color) {
        folders[i]
          ..name = f.name
          ..color = f.color;
      }
    }

    final remoteChats = _parseRecords(data['chats'], Chat.fromJson);
    for (final c in remoteChats) {
      if (deleted.containsKey(c.id)) continue;
      final i = chats.indexWhere((x) => x.id == c.id);
      if (i < 0) {
        chats.add(c);
        continue;
      }
      if (remoteMetadataIsStale) continue;
      final local = chats[i];
      // A trashed chat must stay trashed even if the remote copy isn't.
      final deletedAt =
          local.isTrashed && ((c.deletedAt ?? 0) <= (local.deletedAt ?? 0))
          ? local.deletedAt
          : (local.deletedAt ?? c.deletedAt);
      // A device with an older app version drops the business options, and
      // order numbers must never go back.
      if (local.biz != null) {
        c.biz ??= local.biz;
        if (local.biz!.lastNumber > c.biz!.lastNumber) {
          c.biz!.lastNumber = local.biz!.lastNumber;
        }
      }
      chats[i] = c
        ..pinned = c.pinned || local.pinned
        ..deletedAt = deletedAt;
    }

    final remoteEntries = _parseRecords(data['entries'], Entry.fromJson);
    for (final e in remoteEntries) {
      final t = deleted[e.id];
      if (t != null && t >= e.updatedAt) continue;
      if (deleted.containsKey(e.chatId)) continue;
      final i = entries.indexWhere((x) => x.id == e.id);
      if (i < 0) {
        entries.add(e);
      } else if (e.updatedAt >= entries[i].updatedAt) {
        entries[i] = e;
      }
    }

    final remoteReminders = _parseRecords(data['reminders'], Reminder.fromJson);
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final r in remoteReminders) {
      // Already rang, or its chat or task is gone: nothing to remind about.
      if (r.when <= now || _reminderIsOrphan(r)) continue;
      if (!reminders.any((x) => x.id == r.id)) {
        reminders.add(r);
      }
    }
    for (final c in chats) {
      if (deleted.containsKey(c.folderId)) c.folderId = null;
    }
    if (remoteStateUpdatedAt > stateUpdatedAt) {
      stateUpdatedAt = remoteStateUpdatedAt;
    }
  }
}
