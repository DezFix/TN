import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:whisper_ggml/whisper_ggml.dart';

/// Локальный мини-ИИ для расшифровки голосовых сообщений в текст.
/// Работает полностью офлайн через whisper.cpp (base ~150MB, точнее tiny).
/// Никаких сетевых запросов после загрузки модели.
class VoiceAi {
  static final WhisperController _controller = WhisperController();

  /// Локаль приложения -> whisper lang код ('ru','en','uk'...)
  static String whisperLangFor(String appLang) {
    switch (appLang) {
      case 'ru':
        return 'ru';
      case 'uk':
        return 'uk';
      case 'de':
        return 'de';
      case 'es':
        return 'es';
      case 'fr':
        return 'fr';
      default:
        return 'en';
    }
  }

  static Future<bool> isModelReady() async {
    try {
      final path = await _controller.getPath(WhisperModel.base);
      return _complete(File(path));
    } catch (_) {
      return false;
    }
  }

  /// The base model is ~148 MB; anything much smaller is a broken download
  /// (an error page, a file cut off halfway) and must be fetched again.
  static bool _complete(File f) =>
      f.existsSync() && f.lengthSync() > 100 * 1024 * 1024;

  static Future<bool>? _download;
  static final _listeners = <void Function(double)>{};

  /// Streams the model to disk: it used to be collected in memory first.
  static Future<bool> _fetch(String path) async {
    final part = File('$path.part');
    final client = HttpClient();
    try {
      final res =
          await (await client.getUrl(WhisperModel.base.modelUri)).close();
      if (res.statusCode != 200) return false;
      await part.parent.create(recursive: true);
      final out = part.openWrite();
      var got = 0;
      try {
        await out.addStream(res.map((chunk) {
          got += chunk.length;
          if (res.contentLength > 0) {
            for (final l in _listeners.toList()) {
              l(got / res.contentLength);
            }
          }
          return chunk;
        }));
      } finally {
        await out.close();
      }
      if (res.contentLength > 0 && got != res.contentLength) return false;
      if (!_complete(part)) return false;
      final old = File(path);
      if (old.existsSync()) await old.delete();
      await part.rename(path);
      return true;
    } finally {
      client.close(force: true);
      if (part.existsSync()) {
        try {
          await part.delete();
        } catch (_) {}
      }
    }
  }

  /// Проверяет и при необходимости качает модель base (~150MB, точнее tiny). Первый раз сеть, далее офлайн.
  static Future<bool> ensureModelDownloaded(
      {void Function(double progress)? onProgress}) async {
    if (onProgress != null) _listeners.add(onProgress);
    try {
      final path = await _controller.getPath(WhisperModel.base);
      if (_complete(File(path))) return true;
      debugPrint('VoiceAi: downloading whisper base model...');
      // Two chats asking at once share one download.
      final ok = await (_download ??=
          _fetch(path).whenComplete(() => _download = null));
      debugPrint('VoiceAi: model download ${ok ? "ok" : "failed"} -> $path');
      return ok;
    } catch (e) {
      debugPrint('VoiceAi ensureModel error: $e');
      return false;
    } finally {
      if (onProgress != null) _listeners.remove(onProgress);
    }
  }

  /// Транскрибирует аудиофайл локально. Возвращает текст или null.
  /// `audioPath` — абсолютный путь к m4a/wav.
  static Future<String?> transcribeFile(
    String audioPath, {
    required String appLang,
    void Function(int progress)? onProgress,
    bool detectLanguage = true,
  }) async {
    final file = File(audioPath);
    if (!await file.exists()) {
      debugPrint('VoiceAi: file not found $audioPath');
      return null;
    }
    try {
      // 1) Убедиться что модель есть (первый раз — скачает ~150MB base)
      final modelOk = await ensureModelDownloaded();
      if (!modelOk) {
        debugPrint('VoiceAi: model not available, need internet for first download');
        return null;
      }
      // 2) Транскрибация (base точнее tiny, авто-детект языка — uk/en/ru/de/es/fr)
      // Используем 'auto' чтобы понимать любой язык, а не только язык приложения
      // Короткую фразу автоопределение путает: там берём язык приложения.
      final lang = detectLanguage ? 'auto' : whisperLangFor(appLang);
      debugPrint('VoiceAi: transcribe $audioPath lang=$lang base');
      final res = await _controller.transcribe(
        model: WhisperModel.base,
        audioPath: audioPath,
        lang: lang,
        onProgress: onProgress,
      );
      final text = res?.transcription.text.trim();
      debugPrint('VoiceAi: result="${text?.substring(0, (text.length > 80 ? 80 : text.length))}"');
      if (text == null || text.isEmpty) return null;
      if (text.contains('BLANK_AUDIO')) return null;
      return text;
    } catch (e, st) {
      debugPrint('VoiceAi transcribe error: $e\n$st');
      return null;
    }
  }

  static Future<void> cancel() async {
    // whisper_ggml не exposes cancel в этой версии — no-op, транскрибация прервётся при dispose
    return;
  }
}
