import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'tiny_asr.dart';
import 'voice_packs.dart';

/// Speech -> text on the device. The recogniser needs a pack for the language,
/// about 35 MB, downloaded once; after that nothing goes online.
class VoiceAi {
  static const _langKey = 'tn-voice-lang';
  static const _audio = MethodChannel('tn/audio');

  /// Voice messages of earlier versions are m4a, only Android can decode them.
  static bool get canTranscribeOldMessages => Platform.isAndroid;

  /// Up to 1.32.6 another recogniser kept its model of 148 MB here.
  static Future<void> removeOldModel([Directory? support]) async {
    try {
      final dir = support ?? await getApplicationSupportDirectory();
      for (final name in ['ggml-base.bin', 'ggml-base.bin.part']) {
        final f = File('${dir.path}${Platform.pathSeparator}$name');
        if (f.existsSync()) await f.delete();
      }
    } catch (_) {}
  }

  /// Language detector and voice detector, shared by all packs.
  static const _common = {
    'tinylid.bin':
        '40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876',
    'silero_vad.onnx':
        '4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13',
  };

  /// The language chosen for dictation, null: the one of the app.
  static Future<String?> chosenLanguage() async {
    final code = (await SharedPreferences.getInstance()).getString(_langKey);
    return voiceLanguages.containsKey(code) ? code : null;
  }

  static Future<void> setLanguage(String? code) async {
    final prefs = await SharedPreferences.getInstance();
    if (code == null) {
      await prefs.remove(_langKey);
    } else {
      await prefs.setString(_langKey, code);
    }
  }

  @visibleForTesting
  static String packFor(String lang) => lang == 'en'
      ? 'en-ru-uk' // English is in several packs
      : voicePacks.keys.firstWhere(
          (p) => p.split('-').contains(lang),
          orElse: () => 'en-ru-uk',
        );

  static Future<String> _pack(String appLang) async =>
      packFor(await chosenLanguage() ?? appLang);

  static Map<String, String> _files(String pack) =>
      {..._common, '$pack.tzf': voicePacks[pack]!};

  @visibleForTesting
  static Directory? directory;

  @visibleForTesting
  static String baseUrl =
      'https://huggingface.co/TelegramMessenger/TinyASR/resolve/'
      '$voiceModelsRevision/models';

  static Future<Directory> _dir() async =>
      directory ??
      Directory('${(await getApplicationSupportDirectory()).path}'
          '${Platform.pathSeparator}tinyasr');

  // A file gets its name only after its checksum has matched.
  static bool _complete(Directory dir, String pack) => _files(pack)
      .keys
      .every((f) => File('${dir.path}${Platform.pathSeparator}$f').existsSync());

  static Future<bool> isModelReady(String appLang) async {
    try {
      return _complete(await _dir(), await _pack(appLang));
    } catch (_) {
      return false;
    }
  }

  static final _downloads = <String, Future<bool>>{};
  static final _listeners = <void Function(double)>{};

  static Future<bool> ensureModelDownloaded(String appLang,
      {void Function(double progress)? onProgress}) async {
    if (onProgress != null) _listeners.add(onProgress);
    try {
      final dir = await _dir();
      final pack = await _pack(appLang);
      if (_complete(dir, pack)) return true;
      // Two chats asking at once share one download.
      return await (_downloads[pack] ??= _fetchAll(dir, pack)
          .whenComplete(() {
        // Braces matter: remove() returns this very future, and whenComplete
        // would wait for it, that is for itself, forever.
        _downloads.remove(pack);
      }));
    } catch (e) {
      debugPrint('VoiceAi: download failed: $e');
      return false;
    } finally {
      if (onProgress != null) _listeners.remove(onProgress);
    }
  }

  static Future<bool> _fetchAll(Directory dir, String pack) async {
    await dir.create(recursive: true);
    for (final MapEntry(key: name, value: sha) in _files(pack).entries) {
      final target = File('${dir.path}${Platform.pathSeparator}$name');
      if (target.existsSync()) continue;
      await fetchFile(
        Uri.parse('$baseUrl/$name.gz'),
        target,
        sha,
        // Only the pack is big enough for its progress to be worth showing.
        onProgress: name.endsWith('.tzf')
            ? (v) {
                for (final l in _listeners.toList()) {
                  l(v);
                }
              }
            : null,
      );
    }
    return true;
  }

  /// Downloads a .gz, checks it against [sha256Hex] and unpacks to [target].
  @visibleForTesting
  static Future<void> fetchFile(Uri uri, File target, String sha256Hex,
      {void Function(double)? onProgress}) async {
    final packed = File('${target.path}.gz.part');
    final unpacked = File('${target.path}.part');
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 30);
    try {
      final res = await (await client.getUrl(uri)).close();
      if (res.statusCode != 200) {
        throw HttpException('HTTP ${res.statusCode}', uri: uri);
      }
      var got = 0;
      await res.timeout(const Duration(seconds: 60)).map((chunk) {
        got += chunk.length;
        if (res.contentLength > 0) onProgress?.call(got / res.contentLength);
        return chunk;
      }).pipe(packed.openWrite());
      final sum = await sha256.bind(packed.openRead()).first;
      if ('$sum' != sha256Hex) throw const FormatException('wrong checksum');
      await packed
          .openRead()
          .transform(gzip.decoder)
          .pipe(unpacked.openWrite());
      await unpacked.rename(target.path);
    } finally {
      client.close(force: true);
      for (final f in [packed, unpacked]) {
        if (f.existsSync()) {
          try {
            await f.delete();
          } catch (_) {}
        }
      }
    }
  }

  /// Text of a recording, or null. Without a language chosen for dictation the
  /// other languages of the same pack are recognised too.
  static Future<String?> transcribeFile(String audioPath,
      {required String appLang}) async {
    File? converted;
    try {
      if (!await ensureModelDownloaded(appLang)) return null;
      final chosen = await chosenLanguage();
      final pack = await _pack(appLang);
      final dir = '${(await _dir()).path}${Platform.pathSeparator}';
      var wav = audioPath;
      if (!audioPath.endsWith('.wav')) {
        // Voice messages of earlier versions are m4a.
        final out = File('${Directory.systemTemp.path}${Platform.pathSeparator}'
            'tn-voice-${DateTime.now().microsecondsSinceEpoch}.wav');
        converted = out;
        await _audio.invokeMethod<void>(
            'toWav', {'source': audioPath, 'target': out.path});
        wav = out.path;
      }
      return await TinyAsr.transcribe(
        wavPath: wav,
        modelPath: '$dir$pack.tzf',
        vadPath: '${dir}silero_vad.onnx',
        lidPath: '${dir}tinylid.bin',
        lang: chosen ?? appLang,
        candidates: chosen == null ? pack.split('-') : const [],
      );
    } catch (e, st) {
      debugPrint('VoiceAi: $e\n$st');
      return null;
    } finally {
      if (converted != null && converted.existsSync()) {
        try {
          converted.deleteSync();
        } catch (_) {}
      }
    }
  }
}
