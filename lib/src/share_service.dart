import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'app_log.dart';
import 'media.dart';
import 'models.dart';

class ShareService {
  static String? _mimeOf(Entry e) => switch (e.type) {
        'image' => 'image/jpeg',
        'audio' => 'audio/mp4',
        _ => null, // resolved from the file extension
      };

  /// Name the receiver sees: the original one for files picked by the user,
  /// not the internal `file-1699…` name.
  static String _nameOf(Entry e) {
    final name = (e.mediaName ?? '').trim();
    return name.isEmpty ? (e.media ?? 'file') : name;
  }

  static Future<XFile?> _fileOf(Entry e) async {
    if (e.media == null) return null;
    final path = await MediaStore().pathOf(e.media!);
    if (!await File(path).exists()) return null;
    return XFile(path, mimeType: _mimeOf(e), name: _nameOf(e));
  }

  static Future<void> shareFile(String path) =>
      Share.shareXFiles([XFile(path)]);

  /// Shares the attached file of [e] (photo, voice, video, document) with
  /// its caption, or the text when there is no file.
  static Future<void> shareEntry(Entry e) async {
    final file = await _fileOf(e);
    if (file != null) {
      await Share.shareXFiles(
        [file],
        text: e.text.isNotEmpty ? e.text : null,
        fileNameOverrides: [_nameOf(e)],
      );
      return;
    }
    final text = _entryToText(e);
    if (text.trim().isNotEmpty) {
      await Share.share(text);
    } else if (e.media != null) {
      // The caller shows an error instead of silently doing nothing.
      throw FileSystemException('media file is missing', e.media);
    }
  }

  static String _entryToText(Entry e) {
    if (e.type == 'todo') {
      final items = e.items ?? const <TodoItem>[];
      return items.map((i) => '${i.done ? '☑' : '☐'} ${i.text}').join('\n');
    }
    if (e.text.isNotEmpty) return e.text;
    if (e.tags.isNotEmpty) return e.tags.map((t) => '#$t').join(' ');
    return '';
  }

  /// Share multiple entries combined
  static Future<void> shareEntries(List<Entry> entries) async {
    if (entries.isEmpty) return;
    // if single image -> share file directly
    if (entries.length == 1) {
      await shareEntry(entries.first);
      return;
    }
    // Collect files + texts
    final files = <XFile>[];
    final names = <String>[];
    final texts = <String>[];
    for (final e in entries) {
      final file = await _fileOf(e);
      if (file != null) {
        files.add(file);
        names.add(_nameOf(e));
        if (e.text.isNotEmpty) texts.add(e.text);
        continue;
      }
      final t = _entryToText(e);
      if (t.isNotEmpty) texts.add(t);
    }
    if (files.isNotEmpty) {
      final combined = texts.isNotEmpty ? texts.join('\n\n') : null;
      await Share.shareXFiles(
        files,
        text: combined,
        fileNameOverrides: names,
      );
    } else if (texts.isNotEmpty) {
      await Share.share(texts.join('\n\n'));
    }
  }

  static const _backupChannel = MethodChannel('tn/backup');

  /// Saves the attached file of [e] to the Downloads folder.
  static Future<String?> downloadMedia(Entry e) async {
    if (e.media == null) return null;
    final srcPath = await MediaStore().pathOf(e.media!);
    final srcFile = File(srcPath);
    if (!await srcFile.exists()) return null;
    final name = _nameOf(e).replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    if (Platform.isAndroid) {
      // The path plugin returns the app's private folder on Android, where
      // the user never found the file; MediaStore writes to the real
      // Downloads (Android 10+).
      try {
        final saved = await _backupChannel.invokeMethod<String>(
          'copyToDownloads',
          {'name': name, 'path': srcPath},
        );
        if (saved != null) return saved;
      } catch (err, st) {
        AppLog.error('share.download', err, st);
      }
    }
    try {
      Directory? downloads;
      try {
        downloads = await getDownloadsDirectory();
      } catch (_) {}
      if (downloads == null) {
        try {
          final ext = await getExternalStorageDirectory();
          if (ext != null) {
            // try to guess Download folder: /storage/emulated/0/Download
            final guess = Directory('/storage/emulated/0/Download');
            if (await guess.exists()) {
              downloads = guess;
            } else {
              downloads = ext;
            }
          }
        } catch (_) {}
      }
      downloads ??= await getApplicationDocumentsDirectory();
      // ensure unique
      var destPath = '${downloads.path}${Platform.pathSeparator}$name';
      var counter = 1;
      while (await File(destPath).exists()) {
        final dot = name.lastIndexOf('.');
        final base = dot >= 0 ? name.substring(0, dot) : name;
        final ext = dot >= 0 ? name.substring(dot) : '';
        destPath = '${downloads.path}${Platform.pathSeparator}${base}_$counter$ext';
        counter++;
      }
      await srcFile.copy(destPath);
      return destPath;
    } catch (_) {
      return null;
    }
  }

  /// Render [entries] (oldest first) as a Markdown document — the whole chat
  /// becomes a portable file via the system share sheet. Pure part is split
  /// out for tests.
  static String entryToMarkdown(Entry e) {
    final buf = StringBuffer();
    final when = DateTime.fromMillisecondsSinceEpoch(e.ts).toIso8601String();
    switch (e.type) {
      case 'todo':
        for (final i in e.items ?? const <TodoItem>[]) {
          buf.writeln('- [${i.done ? 'x' : ' '}] ${i.text}');
        }
        break;
      case 'image':
        buf.writeln('![${e.text.isNotEmpty ? e.text.replaceAll('\n', ' ') : e.mediaName}]()');
        if (e.text.isNotEmpty) buf.writeln();
        buf.writeln(e.text);
        break;
      default:
        buf.writeln(e.text);
    }
    final head = '**$when**';
    return '$head\n${buf.toString().trim()}';
  }

  /// Keeps letters of any alphabet; only characters that are illegal in file
  /// names are dropped.
  static String exportFileName(String chatName) {
    final clean = chatName
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '')
        .trim();
    return clean.isEmpty ? 'chat' : clean;
  }

  static Future<void> exportChatMarkdown(String chatName, List<Entry> entries) async {
    if (entries.isEmpty) return;
    final sorted = List<Entry>.of(entries)..sort((a, b) => a.ts.compareTo(b.ts));
    final md = StringBuffer('# $chatName\n\n');
    for (final e in sorted) {
      md.writeln(entryToMarkdown(e));
      md.writeln();
    }
    final dir = await getTemporaryDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final safeName = exportFileName(chatName);
    final f = File('${dir.path}${Platform.pathSeparator}tn-$safeName-$stamp.md');
    await f.writeAsString(md.toString(), flush: true);
    await Share.shareXFiles([XFile(f.path, mimeType: 'text/markdown')]);
  }
}
