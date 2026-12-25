import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tn/src/tiny_asr.dart';
import 'package:tn/src/voice_ai.dart';
import 'package:tn/src/voice_packs.dart';

Uint8List _wav(List<int> samples,
    {int rate = 16000, int channels = 1, int? size}) {
  final b = BytesBuilder();
  void u32(int v) =>
      b.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
  void u16(int v) => b.add(
      (ByteData(2)..setUint16(0, v & 0xFFFF, Endian.little))
          .buffer
          .asUint8List());
  b.add(ascii.encode('RIFF'));
  u32(0);
  b.add(ascii.encode('WAVEfmt '));
  u32(16);
  u16(1);
  u16(channels);
  u32(rate);
  u32(rate * channels * 2);
  u16(channels * 2);
  u16(16);
  b.add(ascii.encode('LIST'));
  u32(3);
  b.add([1, 2, 3, 0]); // odd chunks are padded
  b.add(ascii.encode('data'));
  u32(size ?? samples.length * 2);
  samples.forEach(u16);
  return b.toBytes();
}

void main() {
  test('WAV: stereo, another rate, a missing size', () {
    expect(TinyAsr.readWav(_wav([16384, -16384])), [.5, -.5]);
    expect(TinyAsr.readWav(_wav([16384, 0, -32768, 0], channels: 2)),
        [.25, -.5]);
    expect(TinyAsr.readWav(_wav([16384], size: 0)), [.5]);
    expect(TinyAsr.readWav(_wav(List.filled(48000, 8192), rate: 48000)),
        List.filled(16000, .25));
    expect(TinyAsr.readWav(_wav(List.filled(8000, 8192), rate: 8000)).length,
        16000);
    expect(() => TinyAsr.readWav(Uint8List(40)), throwsFormatException);
  });

  test('pieces become one text', () {
    String w(String t, {bool join = false}) =>
        '{"text":"$t","start":0,"end":1${join ? ',"join":true' : ''}}';
    expect(TinyAsr.joinWords(['[${w('Купить')},${w('хлеб,')}]', '[${w('да...')}]']),
        'Купить хлеб, да');
    expect(TinyAsr.joinWords(['[${w('你')},${w('好', join: true)}]']), '你好');
    expect(TinyAsr.joinWords([]), '');
  });

  test('every language has a pack, app languages have the right ones', () {
    for (final l in voiceLanguages.keys) {
      expect(VoiceAi.packFor(l).split('-'), contains(l));
    }
    expect([for (final l in ['ru', 'uk', 'en', 'de', 'fr', 'es']) VoiceAi.packFor(l)], [
      'en-ru-uk', 'en-ru-uk', 'en-ru-uk', 'fr-de', 'fr-de', 'en-es-it-pt', //
    ]);
    expect(voicePacks.values.every((h) => h.length == 64), isTrue);
  });

  test('dictation language is remembered', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await VoiceAi.chosenLanguage(), isNull);
    await VoiceAi.setLanguage('pl');
    expect(await VoiceAi.chosenLanguage(), 'pl');
    await VoiceAi.setLanguage(null);
    expect(await VoiceAi.chosenLanguage(), isNull);
  });

  test('a download is unpacked only when the checksum matches', () async {
    final dir = await Directory.systemTemp.createTemp('tn-asr');
    addTearDown(() => dir.delete(recursive: true));
    final body = gzip.encode(utf8.encode('model'));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) => r.response
      ..contentLength = body.length
      ..add(body)
      ..close());
    final uri = Uri.parse('http://127.0.0.1:${server.port}/m.gz');
    final target = File('${dir.path}/m');
    await expectLater(
        VoiceAi.fetchFile(uri, target, '0' * 64), throwsFormatException);
    expect(dir.listSync(), isEmpty);
    var last = 0.0;
    await VoiceAi.fetchFile(uri, target, '${sha256.convert(body)}',
        onProgress: (v) => last = v);
    expect(target.readAsStringSync(), 'model');
    expect(last, 1.0);
    expect(dir.listSync().length, 1);
  });

  test('waiting for a download ends together with it', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('tn-asr');
    addTearDown(() => dir.delete(recursive: true));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) => r.response
      ..statusCode = 404
      ..close());
    final url = VoiceAi.baseUrl;
    VoiceAi.directory = dir;
    VoiceAi.baseUrl = 'http://127.0.0.1:${server.port}';
    addTearDown(() {
      VoiceAi.directory = null;
      VoiceAi.baseUrl = url;
    });
    final both = await Future.wait([
      VoiceAi.ensureModelDownloaded('ru'),
      VoiceAi.ensureModelDownloaded('ru'),
    ]).timeout(const Duration(seconds: 5));
    expect(both, [false, false]);
  });

  test('the model of the old recogniser is removed, nothing else', () async {
    final dir = await Directory.systemTemp.createTemp('tn-asr');
    addTearDown(() => dir.delete(recursive: true));
    for (final n in ['ggml-base.bin', 'ggml-base.bin.part', 'notes.json']) {
      File('${dir.path}/$n').writeAsStringSync('x');
    }
    await VoiceAi.removeOldModel(dir);
    expect(dir.listSync().single.path, endsWith('notes.json'));
  });

  // Needs the native library: TINYASR_LIB=... flutter test test/tiny_asr_test.dart
  final lib = Platform.environment['TINYASR_LIB'];
  test('real speech is recognised', () async {
    final dir = Directory(Platform.environment['TINYASR_MODELS'] ??
        '${Directory.systemTemp.path}/tn-tinyasr-models');
    await dir.create(recursive: true);
    const files = {
      'tinylid.bin':
          '40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876',
      'silero_vad.onnx':
          '4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13',
    };
    for (final f in {
      ...files,
      'en-ru-uk.tzf': voicePacks['en-ru-uk']!,
    }.entries) {
      final target = File('${dir.path}/${f.key}');
      if (target.existsSync()) continue;
      await VoiceAi.fetchFile(
          Uri.parse('https://huggingface.co/TelegramMessenger/TinyASR/resolve/'
              '$voiceModelsRevision/models/${f.key}.gz'),
          target,
          f.value);
    }
    // Speech made on the spot by Windows, so that no recording is stored here.
    final wav = '${dir.path}${Platform.pathSeparator}speech.wav';
    final made = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      'Add-Type -AssemblyName System.Speech; '
          r'$s = New-Object System.Speech.Synthesis.SpeechSynthesizer; '
          "\$s.SetOutputToWaveFile('$wav'); "
          r"$s.Speak('Call the customer tomorrow morning.'); $s.Dispose()",
    ]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    TinyAsr.libraryPath = lib;
    addTearDown(() => TinyAsr.libraryPath = null);
    final text = await TinyAsr.transcribe(
      wavPath: wav,
      modelPath: '${dir.path}/en-ru-uk.tzf',
      vadPath: '${dir.path}/silero_vad.onnx',
      lidPath: '${dir.path}/tinylid.bin',
      lang: 'en',
      candidates: ['en', 'ru', 'uk'],
    );
    expect(text?.toLowerCase(), contains('customer tomorrow morning'));
  }, skip: lib == null ? 'TINYASR_LIB is not set' : !Platform.isWindows);
}
