import 'dart:async';

import 'reminders.dart';
import 'media.dart';
import 'app_model.dart';
import 'models.dart';

/// Telegram-style "Deleted / Undo" for entries. Media files are moved to a
/// trash folder (they may be shared with forwarded copies) and the entries
/// are kept in memory until the undo window closes — nothing is lost if the
/// user taps Undo, nothing leaks if they don't ([MediaStore.purgeTrash]
/// cleans abandoned files on later launches).
class UndoService {
  /// Snoozes (reminders carrying the entry's id) of deleted entries, kept so
  /// that Undo can bring them back too.
  static final Map<String, Reminder> _snoozes = {};

  /// Removes [entries] from state (with alarm cancel + media soft-remove).
  /// Returns true when anything was removed.
  static Future<bool> deleteEntries(
    AppModel model,
    List<Entry> entries, {
    String? ownerChatId,
  }) async {
    final deletable = ownerChatId == null
        ? entries
        : entries.where((e) => e.chatId == ownerChatId).toList();
    if (deletable.isEmpty) return false;
    final ids = deletable.map((e) => e.id).toSet();
    for (final e in deletable) {
      for (final name in e.mediaFiles) {
        final shared = model.state.entries.any((other) =>
            !ids.contains(other.id) && other.mediaFiles.contains(name));
        if (!shared) await MediaStore().softRemove(name);
      }
      try {
        await RemindersService.instance.cancelById(stableHash(e.id));
      } catch (_) {}
    }
    model.state.entries.removeWhere((e) => ids.contains(e.id));
    model.state.markDeleted(ids);
    model.state.reminders.removeWhere((r) {
      if (!ids.contains(r.id)) return false;
      _snoozes[r.id] = r;
      return true;
    });
    await model.save();
    return true;
  }

  /// Puts previously deleted entries back and restores their media.
  static Future<void> restoreEntries(
    AppModel model,
    List<Entry> entries,
  ) async {
    if (entries.isEmpty) return;
    for (final e in entries) {
      final snooze = _snoozes.remove(e.id);
      // Skip if an identical entry reappeared meanwhile (widget/sync).
      if (model.state.entries.any((x) => x.id == e.id)) continue;
      for (final name in e.mediaFiles) {
        await MediaStore().restore(name);
      }
      model.state.unmarkDeleted([e.id]);
      e.updatedAt = DateTime.now().millisecondsSinceEpoch;
      model.state.entries.add(e);
      if (snooze != null &&
          !model.state.reminders.any((r) => r.id == snooze.id)) {
        model.state.reminders.add(snooze);
      }
    }
    await model.save();
    model.refresh();
    unawaited(model.rescheduleAlarms());
  }
}
