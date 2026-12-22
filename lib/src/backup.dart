import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';
import 'backup_crypto.dart';
import 'media.dart';
import 'safety_copy.dart';
import 'state.dart';

/// App settings carried inside every backup zip (chats live in data.json,
/// theme/lang are part of it too; these are extra UI preferences).
const backupPrefKeys = [
  'tn-widget-alpha',
  'tn-widget-font',
  'tn-daywidget-period',
  'tn-kanbanwidget-chatId',
  'tn-widget-lang',
];

/// Raised when a backup is [BackupCrypto]-encrypted and no password was
/// supplied — the UI shows a password prompt and retries.
class BackupEncryptedException implements Exception {
  final bool wrongPassword; // true = password given but rejected
  const BackupEncryptedException({this.wrongPassword = false});
}

class BackupService {
  // ---- local backup settings ----
  static const freqKey = 'tn-backup-freq'; // legacy: manual | daily | weekly
  static const daysKey = 'tn-backup-days'; // 0=manual, else every N days
  static const dirKey = 'tn-backup-dir';
  static const lastKey = 'tn-backup-last';
  static const maxKey = 'tn-backup-max'; // max local backups to keep
  static const allowedDays = [0, 1, 3, 5, 7];
  static const allowedMax = [1, 3, 5];
  static const passKey = 'tn-backup-pass';

  /// MainActivity side channel: writes backups through MediaStore on Android
  /// (scoped storage blocks direct writes to /storage/emulated/0/Download).
  static const _backupChannel = MethodChannel('tn/backup');

  /// The backup encryption password, if the user set one.
  static Future<String> getPassword() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(passKey) ?? '';
    } catch (_) {}
    return '';
  }

  static Future<void> setPassword(String v) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (v.isEmpty) {
        await prefs.remove(passKey);
      } else {
        await prefs.setString(passKey, v);
      }
    } catch (_) {}
  }

  static Future<String> getFrequency() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(freqKey) ?? 'manual';
    } catch (_) {}
    return 'manual';
  }

  /// 0 = manual, otherwise back up every N days (slider position).
  static Future<int> getDays() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getInt(daysKey);
      if (v != null && allowedDays.contains(v)) return v;
      final s = prefs.getString(freqKey); // migrate old chip values
      if (s == 'daily') return 1;
      if (s == 'weekly') return 7;
    } catch (_) {}
    return 0;
  }

  static Future<void> setDays(int d) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(daysKey, allowedDays.contains(d) ? d : 0);
    } catch (_) {}
  }

  static Future<void> setFrequency(String v) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(freqKey, v);
    } catch (_) {}
  }

  static Future<String?> chosenDir() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(dirKey);
    } catch (_) {}
    return null;
  }

  static Future<void> setChosenDir(String? v) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (v == null || v.isEmpty) {
        await prefs.remove(dirKey);
      } else {
        await prefs.setString(dirKey, v);
      }
    } catch (_) {}
  }

  /// Max number of local backup files to keep (1, 3, or 5).
  static Future<int> getMaxBackups() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getInt(maxKey);
      if (v != null && allowedMax.contains(v)) return v;
    } catch (_) {}
    return 3;
  }

  static Future<void> setMaxBackups(int v) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(maxKey, allowedMax.contains(v) ? v : 3);
    } catch (_) {}
  }

  /// Delete oldest local backups keeping at most [max] files.
  static Future<void> pruneBackups(String dir, {int max = 3}) async {
    try {
      final d = Directory(dir);
      if (!await d.exists()) return;
      final files = <File>[];
      await for (final e in d.list()) {
        if (e is! File) continue;
        // By name: the folder itself may be called "tn-backup" and hold
        // archives that are not ours.
        final name = e.path.split(RegExp(r'[/\\]')).last;
        if (name.endsWith('.zip') && name.startsWith('tn-backup')) {
          files.add(e);
        }
      }
      if (files.length <= max) return;
      files.sort(
        (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
      );
      for (var i = max; i < files.length; i++) {
        try {
          await files[i].delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Runs the scheduled backup when due. Returns the written file path or
  /// null (manual mode / no folder chosen / not yet due).
  static Future<String?> maybeAutoBackup(AppState state) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final days = await getDays();
      if (days <= 0) return null;
      // Never rotate good copies out in favour of an empty database.
      if (state.chats.isEmpty && state.entries.isEmpty) return null;
      final dir = prefs.getString(dirKey);
      // Desktop requires a chosen folder; on Android the destination is
      // always Downloads, written through MediaStore.
      if (defaultTargetPlatform != TargetPlatform.android &&
          (dir == null || dir.isEmpty)) {
        return null;
      }
      final last = prefs.getInt(lastKey) ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - last < days * 24 * 3600 * 1000) return null;
      final password = prefs.getString(passKey) ?? '';
      final path = await export(state, dir: dir, password: password);
      await prefs.setInt(lastKey, DateTime.now().millisecondsSinceEpoch);
      return path;
    } catch (_) {}
    return null;
  }

  /// Build the zip and write it silently to [dir] (or Downloads). No share
  /// sheet — "back up now" should just save the file.
  static Future<String> export(
    AppState state, {
    String? dir,
    String? password,
  }) async {
    final name = _fileName();
    final zip = await _zipToFile(state);
    try {
      // E2E: with a password set, the archive never leaves the device in
      // plaintext (local file AND cloud uploads share this path).
      if (password != null && password.isNotEmpty) {
        final enc = await BackupCrypto.encrypt(await zip.readAsBytes(), password);
        await zip.writeAsBytes(enc, flush: true);
      }
      return await _store(zip, name, dir);
    } finally {
      await _dropTemp(zip);
    }
  }

  /// Puts the finished archive where the user looks for backups.
  static Future<String> _store(File zip, String name, String? dir) async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      final max = await getMaxBackups();
      final saved = await _backupChannel.invokeMethod<String>(
        'saveToDownloads',
        {
          'name': name,
          'path': zip.path,
          'keepMax': max,
        },
      );
      return saved ?? name;
    }
    Directory target = await _downloadsDir();
    if (dir != null && dir.isNotEmpty) {
      final d = Directory(dir);
      if (await d.exists()) target = d;
    }
    final file = File('${target.path}${Platform.pathSeparator}$name');
    await zip.copy(file.path);
    // Prune old backups — keep at most `max` files.
    final max = await getMaxBackups();
    await pruneBackups(target.path, max: max);
    return file.path;
  }

  static Future<List<int>> buildZip(AppState state) async {
    final zip = await _zipToFile(state);
    try {
      return await zip.readAsBytes();
    } finally {
      await _dropTemp(zip);
    }
  }

  static Future<void> _dropTemp(File zip) async {
    try {
      await zip.parent.delete(recursive: true);
    } catch (_) {}
  }

  /// Zip bytes for upload paths — encrypted when a backup password is set
  /// in prefs (the same password the user typed in the backup screen).
  static Future<List<int>> payloadForUpload(AppState state) async {
    final zip = await buildZip(state);
    final prefs = await SharedPreferences.getInstance();
    final password = prefs.getString(passKey) ?? '';
    // Errors here must propagate: falling back to the plain ZIP would upload
    // the whole database unencrypted despite the user's password.
    if (password.isNotEmpty) return BackupCrypto.encrypt(zip, password);
    return zip;
  }

  /// Writes the archive to a temporary file. Media is streamed from disk in a
  /// background isolate: holding every photo and video in memory crashed the
  /// app on large databases.
  static Future<File> _zipToFile(AppState state) async {
    final json = state.toJson();
    String? settings;
    String? media;
    try {
      final prefs = await SharedPreferences.getInstance();
      final snap = <String, Object?>{};
      for (final k in backupPrefKeys) {
        final v = prefs.get(k);
        if (v != null) snap[k] = v;
      }
      if (snap.isNotEmpty) {
        settings = jsonEncode(snap);
      }
    } catch (_) {}
    try {
      final mediaDir = await MediaStore().dir();
      if (await mediaDir.exists()) media = mediaDir.path;
    } catch (_) {}
    Directory base;
    try {
      base = await getTemporaryDirectory();
    } catch (_) {
      base = Directory.systemTemp;
    }
    final tmp = await base.createTemp('tn-zip');
    final out = '${tmp.path}${Platform.pathSeparator}backup.zip';
    try {
      await _runZip(out, json, settings, media);
    } catch (_) {
      await _dropTemp(File(out));
      rethrow;
    }
    return File(out);
  }

  // Separate function: the isolate closure must capture plain values only.
  static Future<void> _runZip(
          String out, String json, String? settings, String? media) =>
      Isolate.run(() => _writeZip(out, json, settings, media));

  static Future<void> _writeZip(
      String out, String json, String? settings, String? media) async {
    final zip = ZipFileEncoder()..create(out);
    zip.addArchiveFile(ArchiveFile.bytes('data.json', utf8.encode(json)));
    if (settings != null) {
      zip.addArchiveFile(
          ArchiveFile.bytes('prefs.json', utf8.encode(settings)));
    }
    if (media != null) {
      for (final e in Directory(media).listSync()) {
        if (e is! File) continue;
        try {
          e.openSync().closeSync();
        } catch (_) {
          continue; // unreadable file: back up everything else
        }
        // Photos, voice and video are compressed already.
        await zip.addFile(
            e, 'media/${e.uri.pathSegments.last}', ZipFileEncoder.store);
      }
    }
    await zip.close();
  }

  static Future<void> importFrom(
    File file,
    AppState state, {
    String? password,
    bool merge = false,
  }) async {
    final head = await file
        .openRead(0, 64)
        .fold<List<int>>(<int>[], (a, b) => a..addAll(b));
    if (file.path.toLowerCase().endsWith('.zip') &&
        !BackupCrypto.isEncrypted(head)) {
      // Read straight from disk: the archive may be larger than free memory.
      final input = InputFileStream(file.path);
      try {
        await _importZip(ZipDecoder().decodeStream(input), state, merge: merge);
      } finally {
        await input.close();
      }
      return;
    }
    final bytes = await file.readAsBytes();
    await importFromBytes(
      bytes,
      file.path,
      state,
      password: password,
      merge: merge,
    );
  }

  /// Accepts raw bytes of a .zip (or legacy .json) backup — used by cloud
  /// restore where there is no local file yet.
  static Future<void> importFromBytes(
    List<int> bytes,
    String sourceName,
    AppState state, {
    String? password,
    bool merge = false,
  }) async {
    if (BackupCrypto.isEncrypted(bytes)) {
      if (password == null || password.isEmpty) {
        throw const BackupEncryptedException();
      }
      final plain = await BackupCrypto.decrypt(bytes, password);
      if (plain == null) {
        // Wrong password or corrupted container — never feed garbage to the
        // zip decoder.
        throw const BackupEncryptedException(wrongPassword: true);
      }
      bytes = plain;
    }
    if (sourceName.toLowerCase().endsWith('.zip')) {
      await _importZip(ZipDecoder().decodeBytes(bytes), state, merge: merge);
    } else {
      await _applyJson(utf8.decode(bytes), state, merge: merge);
      await state.save();
    }
  }

  /// Puts [raw] into [state], keeping a copy of the current notes first.
  static Future<void> _applyJson(
    String raw,
    AppState state, {
    required bool merge,
  }) async {
    final data = jsonDecode(raw);
    // Any other JSON file used to be accepted and wiped every note.
    if (data is! Map || (data['chats'] is! List && data['entries'] is! List)) {
      throw const FormatException('not a TN backup');
    }
    if (state.chats.isNotEmpty || state.entries.isNotEmpty) {
      await SafetyCopy.write(SafetyCopy.beforeRestore, state.toJson());
    }
    if (merge) {
      state.mergeFromJson(raw);
    } else {
      state.loadFromJson(raw);
    }
  }

  /// Puts back the notes as they were before the last restore. The current
  /// ones get their own copy, so this can be undone as well.
  static Future<bool> undoRestore(AppState state) async {
    final file = await SafetyCopy.latest(SafetyCopy.beforeRestore);
    if (file == null) return false;
    await importFrom(file, state);
    return true;
  }

  static Future<void> _importZip(
    Archive archive,
    AppState state, {
    bool merge = false,
  }) async {
    ArchiveFile? data;
    ArchiveFile? prefsFile;
    for (final f in archive) {
      if (f.name == 'data.json' || f.name.endsWith('/data.json')) data = f;
      if (f.name == 'prefs.json' || f.name.endsWith('/prefs.json')) {
        prefsFile = f;
      }
    }
    if (data == null) throw const FormatException('no data.json in backup');
    await _applyJson(utf8.decode(data.content), state, merge: merge);

    // apply saved app settings
    if (prefsFile != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final snap =
            jsonDecode(utf8.decode(prefsFile.content)) as Map<String, dynamic>;
        for (final e in snap.entries) {
          if (!backupPrefKeys.contains(e.key)) continue;
          final v = e.value;
          if (v is int) {
            await prefs.setInt(e.key, v);
          } else if (v is double) {
            await prefs.setDouble(e.key, v);
          } else if (v is String) {
            await prefs.setString(e.key, v);
          } else if (v is bool) {
            await prefs.setBool(e.key, v);
          }
        }
      } catch (_) {}
    }

    // restore media files that are missing locally
    try {
      final mediaDir = await MediaStore().dir();
      for (final f in archive) {
        if (!f.isFile) continue;
        final parts = f.name.split('/');
        if (parts.length != 2 || parts.first != 'media') continue;
        // Zip Slip guard: the entry name must be a plain filename. A name
        // like `..\..\evil.exe` passes the split check on Windows and would
        // escape the media dir.
        final name = parts.last;
        if (name.isEmpty ||
            name == '.' ||
            name == '..' ||
            name.contains(r'\') ||
            name.contains(':')) {
          continue;
        }
        final dest = File(
          '${mediaDir.path}${Platform.pathSeparator}$name',
        );
        if (await dest.exists()) continue;
        await dest.writeAsBytes(f.content, flush: true);
        f.clear();
      }
    } catch (e, st) {
      // No media dir (tests, transient FS errors) — data.json is restored
      // regardless, media can be re-imported later.
      AppLog.error('backup.importMedia', e, st);
    }
    await state.save();
  }

  /// Filename the next export will use (also used for cloud uploads).
  static String lastExportName() => _fileName();

  static Future<Directory> _downloadsDir() async {
    try {
      final dl = await getDownloadsDirectory();
      if (dl != null) return dl;
    } catch (_) {}
    return getApplicationDocumentsDirectory();
  }

  static String _fileName() {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'tn-backup-${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}${two(now.second)}.zip';
  }
}
