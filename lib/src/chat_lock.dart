import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Per-chat / per-folder lock. The data itself stays in SharedPreferences:
/// this is a UI gate backed by the app lock, not encryption.
///
/// Unlocks live in memory for the current app run; a restart asks again.
class ChatLock {
  static const _keyChats = 'tn-locked-chats';
  static const _keyFolders = 'tn-locked-folders';
  static const widgetKey = 'tn-locked-ids';

  static Set<String> _chats = {};
  static Set<String> _folders = {};
  static final Set<String> _session = {};

  static Future<void> init() async {
    _session.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      _chats = (prefs.getStringList(_keyChats) ?? const []).toSet();
      _folders = (prefs.getStringList(_keyFolders) ?? const []).toSet();
    } catch (_) {}
    await _mirrorForWidgets();
  }

  static bool isChatLocked(String chatId) => _chats.contains(chatId);

  static bool isFolderLocked(String? folderId) =>
      folderId != null && _folders.contains(folderId);

  static bool isLocked(String chatId, String? folderId) =>
      isChatLocked(chatId) || isFolderLocked(folderId);

  /// True when the content must not be shown outside the chat itself (list
  /// preview, search, calendar, tags): locked and not opened in this run.
  static bool isHidden(String chatId, String? folderId) =>
      isLocked(chatId, folderId) && !isSessionUnlocked(chatId, folderId);

  /// Lock check for the headless notification isolate, where [init] never
  /// ran and the in-memory sets are empty.
  static Future<bool> isLockedInPrefs(String chatId, String? folderId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final chats = prefs.getStringList(_keyChats) ?? const [];
      final folders = prefs.getStringList(_keyFolders) ?? const [];
      return chats.contains(chatId) ||
          (folderId != null && folders.contains(folderId));
    } catch (_) {
      return false;
    }
  }

  /// The home-screen widgets read this copy natively: a plain JSON string
  /// instead of the plugin's encoded string list.
  static Future<void> _mirrorForWidgets() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final json = jsonEncode({
        'chats': _chats.toList(),
        'folders': _folders.toList(),
      });
      if (prefs.getString(widgetKey) == json) return;
      await prefs.setString(widgetKey, json);
    } catch (_) {}
  }

  static bool isSessionUnlocked(String chatId, String? folderId) =>
      _session.contains(chatId) ||
      (folderId != null && _session.contains('folder:$folderId'));

  static void markSessionUnlocked(String chatId, String? folderId) {
    _session.add(chatId);
    if (folderId != null) _session.add('folder:$folderId');
  }

  static Future<void> setChat(String chatId, bool locked) async {
    if (locked) {
      _chats.add(chatId);
    } else {
      _chats.remove(chatId);
    }
    if (!locked) _session.remove(chatId);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_keyChats, _chats.toList());
    } catch (_) {}
    await _mirrorForWidgets();
  }

  static Future<void> setFolder(String folderId, bool locked) async {
    if (locked) {
      _folders.add(folderId);
    } else {
      _folders.remove(folderId);
    }
    if (!locked) _session.remove('folder:$folderId');
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_keyFolders, _folders.toList());
    } catch (_) {}
    await _mirrorForWidgets();
  }

  /// Folder ids that are currently locked (for settings/tests).
  static Set<String> get lockedFolders => Set.of(_folders);

  /// Chat ids that are currently locked (for settings/tests).
  static Set<String> get lockedChats => Set.of(_chats);

  /// App lock was turned off: per-chat locks would be unpassable.
  static Future<void> clearAll() async {
    _chats.clear();
    _folders.clear();
    _session.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_keyChats);
      await prefs.remove(_keyFolders);
    } catch (_) {}
    await _mirrorForWidgets();
  }
}
