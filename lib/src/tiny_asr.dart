import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

/// TinyASR, the speech recogniser of Telegram: a native library built by
/// `tool/build_tinyasr.sh`, see `include/tinyasr.h` and `tinylid.h` there.
class TinyAsr {
  /// Path of the library in tests; the app finds it next to itself.
  @visibleForTesting
  static String? libraryPath;

  /// Text of a WAV file, null when nothing was said. [lang] is what the user
  /// is expected to speak; another one of [candidates] is taken only when the
  /// detector is sure, because it often confuses short phrases.
  static Future<String?> transcribe({
    required String wavPath,
    required String modelPath,
    required String vadPath,
    required String lidPath,
    required String lang,
    List<String> candidates = const [],
  }) {
    final lib = libraryPath ??
        (Platform.isWindows ? 'tinyasr.dll' : 'libtinyasr.so');
    final threads =
        Platform.isWindows ? min(4, max(1, Platform.numberOfProcessors ~/ 2)) : 2;
    // Recognition blocks its thread, so it gets one of its own.
    return Isolate.run(() {
      final pcm = readWav(File(wavPath).readAsBytesSync());
      if (pcm.isEmpty) return null;
      return _Native(DynamicLibrary.open(lib)).run(
        pcm: pcm,
        modelPath: modelPath,
        vad: vadPath,
        lid: lidPath,
        lang: lang,
        candidates: candidates,
        threads: threads,
      );
    });
  }

  /// 16-bit PCM WAV as mono 16 kHz samples in [-1, 1].
  static Float32List readWav(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    String tag(int at) => latin1.decode(bytes.sublist(at, at + 4));
    if (bytes.length < 12 || tag(0) != 'RIFF' || tag(8) != 'WAVE') {
      throw const FormatException('not a WAV file');
    }
    var channels = 1, rate = 16000, bits = 16;
    for (var at = 12; at + 8 <= bytes.length;) {
      final name = tag(at);
      final size = data.getUint32(at + 4, Endian.little);
      final body = at + 8;
      if (name == 'fmt ' && body + 16 <= bytes.length) {
        channels = data.getUint16(body + 2, Endian.little);
        rate = data.getUint32(body + 4, Endian.little);
        bits = data.getUint16(body + 14, Endian.little);
      } else if (name == 'data') {
        if (bits != 16 || channels < 1 || rate < 1) {
          throw const FormatException('unsupported WAV');
        }
        // The size may be missing if the recording was cut off.
        final end =
            size == 0 ? bytes.length : min(bytes.length, body + size);
        final frames = max(0, end - body) ~/ (2 * channels);
        final mono = Float32List(frames);
        for (var i = 0; i < frames; i++) {
          var sum = 0;
          for (var c = 0; c < channels; c++) {
            sum += data.getInt16(body + 2 * (i * channels + c), Endian.little);
          }
          mono[i] = sum / channels / 32768;
        }
        return rate == 16000 ? mono : _resample(mono, rate);
      }
      at = body + size + (size & 1);
    }
    return Float32List(0);
  }

  static Float32List _resample(Float32List src, int rate) {
    if (src.isEmpty) return src;
    final step = rate / 16000;
    final out = Float32List((src.length / step).floor());
    for (var i = 0; i < out.length; i++) {
      // The mean of the source samples each output sample covers, or the
      // point between two of them when there are too few.
      final from = i * step;
      if (step > 1) {
        final a = from.floor();
        final b = min(src.length, max(a + 1, (from + step).floor()));
        var sum = 0.0;
        for (var j = a; j < b; j++) {
          sum += src[j];
        }
        out[i] = sum / (b - a);
      } else {
        final a = from.floor();
        final b = min(src.length - 1, a + 1);
        out[i] = src[a] + (src[b] - src[a]) * (from - a);
      }
    }
    return out;
  }

  /// Pieces of the library's JSON as one text.
  @visibleForTesting
  static String joinWords(Iterable<String> pieces) {
    final out = StringBuffer();
    for (final piece in pieces) {
      for (final w in (jsonDecode(piece) as List).cast<Map>()) {
        if (out.isNotEmpty && w['join'] != true) out.write(' ');
        out.write(w['text']);
      }
    }
    // Three dots mean "the speaker was going to go on".
    return out.toString().trim().replaceFirst(RegExp(r'\s*(\.\.\.|…)$'), '');
  }
}

typedef _Err = Pointer<Utf8>;

class _Native {
  _Native(this._lib);

  final DynamicLibrary _lib;

  late final _load = _lib.lookupFunction<
      Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>, _Err, Size),
      Pointer<Void> Function(
          Pointer<Utf8>, Pointer<Utf8>, _Err, int)>('tinyasr_load_file');
  late final _free = _lib.lookupFunction<Void Function(Pointer<Void>),
      void Function(Pointer<Void>)>('tinyasr_free');
  late final _threads = _lib.lookupFunction<Void Function(Pointer<Void>, Uint32),
      void Function(Pointer<Void>, int)>('tinyasr_set_threads');
  late final _langAt = _lib.lookupFunction<
      Pointer<Utf8> Function(Pointer<Void>, Uint32),
      Pointer<Utf8> Function(Pointer<Void>, int)>('tinyasr_lang');
  late final _fileNew = _lib.lookupFunction<
      Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>, Uint32, _Err, Size),
      Pointer<Void> Function(
          Pointer<Void>, Pointer<Utf8>, int, _Err, int)>('tinyasr_file_new');
  late final _push = _lib.lookupFunction<
      Void Function(Pointer<Void>, Pointer<Float>, Size),
      void Function(Pointer<Void>, Pointer<Float>, int)>('tinyasr_file_push');
  late final _finish = _lib.lookupFunction<Void Function(Pointer<Void>),
      void Function(Pointer<Void>)>('tinyasr_file_finish');
  late final _next = _lib.lookupFunction<Pointer<Utf8> Function(Pointer<Void>),
      Pointer<Utf8> Function(Pointer<Void>)>('tinyasr_file_next');
  late final _fileFree = _lib.lookupFunction<Void Function(Pointer<Void>),
      void Function(Pointer<Void>)>('tinyasr_file_free');

  late final _lidLoad = _lib.lookupFunction<
      Pointer<Void> Function(Pointer<Uint8>, Size),
      Pointer<Void> Function(Pointer<Uint8>, int)>('tinylid_load');
  late final _lidVad = _lib.lookupFunction<
      Int32 Function(Pointer<Void>, Pointer<Uint8>, Size),
      int Function(Pointer<Void>, Pointer<Uint8>, int)>('tinylid_set_vad');
  late final _lidDetect = _lib.lookupFunction<
      Int32 Function(Pointer<Void>, Pointer<Float>, Size, Pointer<Utf8>,
          Pointer<Utf8>, Size, Pointer<Float>),
      int Function(Pointer<Void>, Pointer<Float>, int, Pointer<Utf8>,
          Pointer<Utf8>, int, Pointer<Float>)>('tinylid_detect');
  late final _lidFree = _lib.lookupFunction<Void Function(Pointer<Void>),
      void Function(Pointer<Void>)>('tinylid_free');

  String? run({
    required Float32List pcm,
    required String modelPath,
    required String vad,
    required String lid,
    required String lang,
    required List<String> candidates,
    required int threads,
  }) =>
      using((arena) {
        final audio = arena<Float>(pcm.length);
        audio.asTypedList(pcm.length).setAll(0, pcm);
        var code = lang;
        if (candidates.length > 1) {
          code = _detect(arena, audio, pcm.length, vad, lid, candidates) ?? lang;
        }

        const errLen = 512;
        final err = arena<Uint8>(errLen).cast<Utf8>();
        final model = _load(modelPath.toNativeUtf8(allocator: arena),
            vad.toNativeUtf8(allocator: arena), err, errLen);
        if (model == nullptr) throw StateError(err.toDartString());
        try {
          _threads(model, threads);
          var file = _fileNew(
              model, code.toNativeUtf8(allocator: arena), 0, err, errLen);
          // "ku" has no plain form in its pack, only the exact variants.
          if (file == nullptr) {
            file = _fileNew(model, _langAt(model, 0), 0, err, errLen);
          }
          if (file == nullptr) throw StateError(err.toDartString());
          try {
            _push(file, audio, pcm.length);
            _finish(file);
            final pieces = <String>[];
            for (var s = _next(file); s != nullptr; s = _next(file)) {
              pieces.add(s.toDartString());
            }
            final text = TinyAsr.joinWords(pieces);
            return text.isEmpty ? null : text;
          } finally {
            _fileFree(file);
          }
        } finally {
          _free(model);
        }
      });

  /// One of [candidates], or null when the detector is not sure.
  String? _detect(Arena arena, Pointer<Float> audio, int length, String vad,
      String lid, List<String> candidates) {
    (Pointer<Uint8>, int) read(String path) {
      final bytes = File(path).readAsBytesSync();
      final p = arena<Uint8>(bytes.length);
      p.asTypedList(bytes.length).setAll(0, bytes);
      return (p, bytes.length);
    }

    final (lidBytes, lidLen) = read(lid);
    final model = _lidLoad(lidBytes, lidLen);
    if (model == nullptr) return null;
    try {
      final (vadBytes, vadLen) = read(vad);
      _lidVad(model, vadBytes, vadLen);
      final out = arena<Uint8>(32).cast<Utf8>();
      final sure = arena<Float>();
      final found = _lidDetect(model, audio, length,
          candidates.join(',').toNativeUtf8(allocator: arena), out, 32, sure);
      return found == 1 && sure.value >= .8 ? out.toDartString() : null;
    } finally {
      _lidFree(model);
    }
  }
}
