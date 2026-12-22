import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

import 'app_log.dart';
import 'media.dart';
import 'models.dart';
import 'state.dart';
import 'package:path_provider/path_provider.dart';

class RssService {
  static const _cacheKey = 'tn-rss-cache';

  /// One in-flight fetch per chat: two overlapping runs both see the same
  /// `seen` set and post the same articles twice (refresh double-tap, chat
  /// reopened while the previous fetch is still running).
  static final Set<String> _inFlight = {};

  static Future<void> fetchForChat(Chat chat, AppState state) async {
    if (chat.rssUrl == null || chat.rssUrl!.isEmpty) return;
    if (!_inFlight.add(chat.id)) return;
    try {
      await _fetchForChat(chat, state);
    } finally {
      _inFlight.remove(chat.id);
    }
  }

  static Future<void> _fetchForChat(Chat chat, AppState state) async {
    final url = chat.rssUrl;
    if (url == null || url.isEmpty) return;
    try {
      final res = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return;
      final doc = XmlDocument.parse(
        decodeFeed(res.bodyBytes, res.headers['content-type']),
      );
      final items = _parseItems(doc);
      if (items.isEmpty) return;
      final prefs = await SharedPreferences.getInstance();
      final rawCache = prefs.getString(_cacheKey);
      final cache = rawCache == null
          ? <String, dynamic>{}
          : jsonDecode(rawCache) as Map<String, dynamic>;
      final seen =
          (cache[chat.id] as List?)?.map((e) => e as String).toSet() ??
          <String>{};
      var added = 0;
      for (final it in items.take(20)) {
        final id = it.guid.isNotEmpty
            ? it.guid
            : it.link.isNotEmpty
            ? it.link
            : it.title;
        if (seen.contains(id)) continue;
        seen.add(id);
        final desc = plainText(it.desc);
        final text =
            plainText(it.title) +
            (it.link.isNotEmpty ? '\n${it.link}' : '') +
            (desc.isNotEmpty ? '\n\n$desc' : '');
        String? mediaName;
        String mediaType = 'text';
        if (it.imageUrl != null && it.imageUrl!.isNotEmpty) {
          try {
            final imgRes = await http
                .get(Uri.parse(it.imageUrl!))
                .timeout(const Duration(seconds: 10));
            if (imgRes.statusCode == 200 && imgRes.bodyBytes.isNotEmpty) {
              final tmpPath =
                  '${Directory.systemTemp.path}/${uid('rssimg')}.jpg';
              final tmpFile = File(tmpPath);
              await tmpFile.writeAsBytes(imgRes.bodyBytes);
              // save via MediaStore if available, else keep tmp
              try {
                // dynamic import to avoid circular: use simple file copy to media dir
                final mediaDir = await getMediaDir();
                final name = '${uid('img')}.jpg';
                final dest = File('${mediaDir.path}/$name');
                await tmpFile.copy(dest.path);
                await tmpFile.delete();
                mediaName = name;
                mediaType = 'image';
              } catch (_) {
                mediaName = null;
              }
            }
          } catch (_) {}
        }
        state.entries.add(
          Entry(
            id: uid('e'),
            chatId: chat.id,
            type: mediaType,
            ts: it.pubDate ?? DateTime.now().millisecondsSinceEpoch,
            text: text,
            tags: extractTags(text),
            media: mediaName,
            mediaName: mediaName,
          ),
        );
        added++;
        if (added >= 10) break;
      }
      cache[chat.id] = seen.length > 500
          ? seen.toList().sublist(seen.length - 500)
          : seen.toList();
      await prefs.setString(_cacheKey, jsonEncode(cache));
      if (added > 0) await state.save();
      await enforceCacheLimit(state);
    } catch (e, st) {
      AppLog.error('rss.fetch', e, st);
    }
  }

  static Future<void> fetchAll(AppState state) async {
    for (final c in state.chats) {
      if (c.rssUrl != null && c.rssUrl!.isNotEmpty) {
        await fetchForChat(c, state);
      }
    }
  }

  static Future<void> enforceCacheLimit(AppState state) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final maxMb = prefs.getInt('tn-cache-max-gb') ?? 1024;
      if (maxMb <= 0) return;
      final maxBytes = maxMb * 1024 * 1024;
      final rssChatIds = state.chats
          .where((chat) => chat.kind == 'rss')
          .map((chat) => chat.id)
          .toSet();
      final images = state.entries
          .where((entry) =>
              rssChatIds.contains(entry.chatId) && entry.media != null)
          .toList()
        ..sort((a, b) => a.ts.compareTo(b.ts));
      final store = MediaStore();
      var total = 0;
      final sizes = <Entry, int>{};
      for (final entry in images) {
        try {
          final size = await File(await store.pathOf(entry.media!)).length();
          sizes[entry] = size;
          total += size;
        } catch (_) {}
      }
      var changed = false;
      for (final entry in images) {
        if (total <= maxBytes) break;
        final size = sizes[entry] ?? 0;
        await store.removeIfUnreferenced(
          entry.media,
          state.entries,
          ignoredIds: {entry.id},
        );
        entry
          ..type = 'text'
          ..media = null
          ..mediaName = null
          ..mediaSize = null
          ..updatedAt = DateTime.now().millisecondsSinceEpoch;
        total -= size;
        changed = true;
      }
      if (changed) await state.save();
    } catch (_) {}
  }

  static Future<void> clearCache([AppState? state]) async {
    try {
      if (state == null) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_cacheKey);
        return;
      }
      final rssChatIds = state.chats
          .where((chat) => chat.kind == 'rss')
          .map((chat) => chat.id)
          .toSet();
      final store = MediaStore();
      var changed = false;
      for (final entry in state.entries) {
        if (!rssChatIds.contains(entry.chatId) || entry.media == null) {
          continue;
        }
        final mediaName = entry.media!;
        final shared = state.entries.any(
          (other) => other.id != entry.id && other.media == mediaName,
        );
        if (!shared) {
          await store.remove(mediaName);
        }
        entry
          ..type = 'text'
           ..media = null
           ..mediaName = null
           ..mediaSize = null
           ..updatedAt = DateTime.now().millisecondsSinceEpoch;
        changed = true;
      }
      if (changed) await state.save();
    } catch (_) {}
  }

  static const _cp1251High =
      'ЂЃ‚ѓ„…†‡€‰Љ‹ЊЌЋЏђ‘’“”•–—\u0098™љ›њќћџ\u00a0ЎўЈ¤Ґ¦§Ё©Є«¬\u00ad®Ї°±Ііґµ¶·ё№є»јЅѕї';

  /// Feed or page text by its declared charset (HTTP header, then the XML
  /// prolog or the HTML meta tag).
  /// Without one UTF-8 is assumed, as XML requires: the http package falls
  /// back to latin-1, which turned Cyrillic feeds into gibberish.
  static String decodeFeed(List<int> bytes, String? contentType) {
    final header = RegExp(
      r'charset\s*=\s*"?([\w\-]+)',
      caseSensitive: false,
    ).firstMatch(contentType ?? '')?.group(1);
    final prolog = RegExp(
      r'''<\?xml[^>]*encoding\s*=\s*["']([\w\-]+)''',
      caseSensitive: false,
    ).firstMatch(latin1.decode(bytes.take(200).toList()))?.group(1);
    final head = latin1.decode(bytes.take(2048).toList());
    final meta = head.contains('<?xml')
        ? null
        : RegExp(
            r'''<meta[^>]*charset\s*=\s*["']?\s*([\w\-]+)''',
            caseSensitive: false,
          ).firstMatch(head)?.group(1);
    final charset = (header ?? prolog ?? meta ?? 'utf-8').toLowerCase();
    if (charset == 'windows-1251' || charset == 'cp1251') {
      return String.fromCharCodes([
        for (final b in bytes)
          if (b < 0x80)
            b
          else if (b < 0xC0)
            _cp1251High.codeUnitAt(b - 0x80)
          else
            0x410 + b - 0xC0,
      ]);
    }
    if (charset == 'iso-8859-1' || charset == 'latin1') {
      return latin1.decode(bytes);
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    return text.startsWith('﻿') ? text.substring(1) : text;
  }

  static const _entities = {
    'nbsp': ' ', 'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'",
    'laquo': '«', 'raquo': '»', 'mdash': '—', 'ndash': '–', 'hellip': '…',
    'ldquo': '“', 'rdquo': '”', 'lsquo': '‘', 'rsquo': '’', 'copy': '©',
  };

  static final _entity = RegExp(r'&(#x?[0-9a-fA-F]+|\w+);');

  static String _decodeEntity(Match m) {
    final name = m.group(1)!;
    if (!name.startsWith('#')) return _entities[name] ?? m.group(0)!;
    final hex = name.startsWith('#x');
    final code = int.tryParse(
      name.substring(hex ? 2 : 1),
      radix: hex ? 16 : 10,
    );
    return code == null || code <= 0 || code > 0x10FFFF
        ? m.group(0)!
        : String.fromCharCode(code);
  }

  /// `&amp;`, `&quot;`, `&#39;`… as plain characters.
  static String decodeEntities(String s) =>
      s.replaceAllMapped(_entity, _decodeEntity);

  /// Descriptions are usually HTML; the chat shows plain text.
  @visibleForTesting
  static String plainText(String html) => html
      .replaceAll(
        RegExp(r'<(script|style)\b.*?</\1>', caseSensitive: false, dotAll: true),
        '',
      )
      .replaceAll(
        RegExp(r'<br\s*/?>|</(p|div|li|h[1-6]|tr)>', caseSensitive: false),
        '\n',
      )
      .replaceAll(RegExp(r'<[a-zA-Z/!][^>]*>'), '')
      .replaceAllMapped(_entity, _decodeEntity)
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r' ?\n ?'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();

  @visibleForTesting
  static List<String> linksOf(String xml) =>
      [for (final i in _parseItems(XmlDocument.parse(xml))) i.link];

  static List<_RssItem> _parseItems(XmlDocument doc) {
    final out = <_RssItem>[];
    // RSS 2.0 <item>, Atom <entry>
    for (final item in doc.findAllElements('item')) {
      String? img;
      final enc = item.findElements('enclosure').firstOrNull;
      if (enc != null &&
          (enc.getAttribute('type')?.startsWith('image/') ?? false))
        img = enc.getAttribute('url');
      if (img == null) {
        final media =
            item.findElements('media:content').firstOrNull ??
            item.findElements('media:thumbnail').firstOrNull;
        if (media != null) img = media.getAttribute('url');
      }
      out.add(
        _RssItem(
          title: item.findElements('title').firstOrNull?.innerText.trim() ?? '',
          link: item.findElements('link').firstOrNull?.innerText.trim() ?? '',
          desc:
              item.findElements('description').firstOrNull?.innerText.trim() ??
              item
                  .findElements('content:encoded')
                  .firstOrNull
                  ?.innerText
                  .trim() ??
              '',
          guid: item.findElements('guid').firstOrNull?.innerText.trim() ?? '',
          pubDate: parseDate(
            item.findElements('pubDate').firstOrNull?.innerText ??
                item.findElements('dc:date').firstOrNull?.innerText,
          ),
          imageUrl: img,
        ),
      );
    }
    for (final entry in doc.findAllElements('entry')) {
      final title =
          entry.findElements('title').firstOrNull?.innerText.trim() ?? '';
      String link = '';
      for (final l in entry.findElements('link')) {
        final href = l.getAttribute('href');
        if (href != null && href.isNotEmpty) {
          // The article itself; "self", "edit", "replies", "enclosure" are
          // only a fallback when nothing better is given.
          final rel = l.getAttribute('rel') ?? 'alternate';
          if (rel == 'alternate') {
            link = href;
            break;
          }
          if (link.isEmpty) link = href;
          continue;
        }
        if (l.innerText.trim().isNotEmpty) link = l.innerText.trim();
      }
      final guid =
          entry.findElements('id').firstOrNull?.innerText.trim() ?? link;
      String? img2;
      final media2 =
          entry.findElements('media:thumbnail').firstOrNull ??
          entry.findElements('media:content').firstOrNull;
      if (media2 != null) img2 = media2.getAttribute('url');
      if (img2 == null) {
        // try link with image enclosure in atom content
        final enc2 = entry
            .findElements('link')
            .where((e) => e.getAttribute('rel') == 'enclosure')
            .firstOrNull;
        if (enc2 != null) img2 = enc2.getAttribute('href');
      }
      out.add(
        _RssItem(
          title: title,
          link: link,
          desc:
              entry.findElements('summary').firstOrNull?.innerText.trim() ??
              entry.findElements('content').firstOrNull?.innerText.trim() ??
              '',
          guid: guid,
          pubDate: parseDate(
            entry.findElements('updated').firstOrNull?.innerText ??
                entry.findElements('published').firstOrNull?.innerText,
          ),
          imageUrl: img2,
        ),
      );
    }
    // sort newest first
    out.sort((a, b) => (b.pubDate ?? 0).compareTo(a.pubDate ?? 0));
    return out;
  }

  /// RFC 822 dates with a numeric zone (`Tue, 03 Jun 2008 15:00:00 +0300`)
  /// are the most common RSS form and neither [DateTime.parse] (ISO only)
  /// nor [HttpDate.parse] (literal ` GMT` required) accepts them.
  static final _rfc822 = RegExp(
    r'^(\w{3}),?\s+(\d{1,2})\s+(\w{3})\s+(\d{4})\s+'
    r'(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(GMT|UT|UTC|Z|[+-]\d{2}:?\d{2})?',
    caseSensitive: false,
  );

  static const _monthByName = {
    'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
    'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
  };

  @visibleForTesting
  static int? parseDate(String? text) {
    final raw = text?.trim();
    if (raw == null || raw.isEmpty) return null;
    try {
      return DateTime.parse(raw).millisecondsSinceEpoch;
    } catch (_) {}
    try {
      // RSS pubDate like "Mon, 06 Jan 2025 12:00:00 GMT"
      return HttpDate.parse(raw).millisecondsSinceEpoch;
    } catch (_) {}
    final m = _rfc822.firstMatch(raw);
    if (m == null) return null;
    final month = _monthByName[m.group(3)!.toLowerCase()];
    if (month == null) return null;
    final tz = m.group(8)?.toUpperCase() ?? '';
    var offsetMinutes = 0;
    if (tz.isNotEmpty && tz != 'GMT' && tz != 'UT' && tz != 'UTC' && tz != 'Z') {
      final digits = tz.substring(1).replaceAll(':', '');
      offsetMinutes = int.parse(digits.substring(0, 2)) * 60 +
          int.parse(digits.substring(2));
      if (tz.startsWith('-')) offsetMinutes = -offsetMinutes;
    }
    return DateTime.utc(
      int.parse(m.group(4)!),
      month,
      int.parse(m.group(2)!),
      int.parse(m.group(5)!),
      int.parse(m.group(6)!),
      int.tryParse(m.group(7) ?? '') ?? 0,
    ).subtract(Duration(minutes: offsetMinutes)).millisecondsSinceEpoch;
  }
}

Future<Directory> getMediaDir() async {
  final doc = await getApplicationDocumentsDirectory();
  final dir = Directory('${doc.path}/$mediaDirName');
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

class _RssItem {
  _RssItem({
    required this.title,
    required this.link,
    required this.desc,
    required this.guid,
    this.pubDate,
    this.imageUrl,
  });
  final String title;
  final String link;
  final String desc;
  final String guid;
  final int? pubDate;
  final String? imageUrl;
}

extension _FirstOrNull<E> on Iterable<E> {
  E? get firstOrNull => isEmpty ? null : first;
}
