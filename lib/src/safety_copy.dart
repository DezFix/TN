import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'app_log.dart';

/// Plain JSON copies of the database kept inside the app folder: one before
/// every restore (so it can be undone) and one when the stored database
/// could not be read (so the original survives the next save).
class SafetyCopy {
  static const beforeRestore = 'before-restore';
  static const damaged = 'damaged';
  static const _keep = 3;

  static Future<Directory> _dir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}tn_safety');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Copies of [kind], newest first (file names carry the creation time).
  static Future<List<File>> _list(String kind) async {
    final out = <File>[];
    await for (final e in (await _dir()).list()) {
      if (e is File && e.uri.pathSegments.last.startsWith('$kind-')) {
        out.add(e);
      }
    }
    out.sort((a, b) => b.path.compareTo(a.path));
    return out;
  }

  /// Returns the written path, or null when it could not be written.
  static Future<String?> write(String kind, String json) async {
    try {
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final file = File(
        '${(await _dir()).path}${Platform.pathSeparator}$kind-$stamp.json',
      );
      await file.writeAsString(json, flush: true);
      for (final old in (await _list(kind)).skip(_keep)) {
        try {
          await old.delete();
        } catch (_) {}
      }
      return file.path;
    } catch (e, st) {
      AppLog.error('safety.write', e, st);
      return null;
    }
  }

  static Future<File?> latest(String kind) async {
    try {
      final list = await _list(kind);
      return list.isEmpty ? null : list.first;
    } catch (_) {
      return null;
    }
  }
}
