import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';

import 'app_model.dart';
import 'biz_widgets.dart';
import 'models.dart';
import 'voice_ai.dart';

enum VoiceState { idle, download, record, transcribe }

/// Recognised speech as a title: one line, no final full stop.
String voiceTitle(String raw) =>
    voiceText(raw).replaceFirst(RegExp(r'\s*[.…]+$'), '').trim();

/// Recognised speech as a note: one paragraph, punctuation kept.
String voiceText(String raw) {
  final t = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (!RegExp(r'[^\s.…]').hasMatch(t)) return '';
  return t[0].toUpperCase() + t.substring(1);
}

/// Speech -> text on the device, the same in every chat: tap the microphone,
/// speak, tap the check mark. Show [VoiceBar] while [state] is not idle.
class VoiceInput extends ChangeNotifier {
  VoiceInput(this.model, {required this.onText, required this.onMessage});

  final AppModel model;

  /// Raw recognised text, never empty.
  final void Function(String text) onText;

  /// Text key of something to tell the user.
  final void Function(String key) onMessage;

  static const maxSeconds = 180;

  /// Replaces the microphone and the AI model in tests.
  @visibleForTesting
  static String? fakeText;

  VoiceState state = VoiceState.idle;
  int seconds = 0;
  double? progress;

  AudioRecorder? _recorder;
  Timer? _timer;
  String? _path;
  bool _starting = false;
  bool _disposed = false;

  bool get busy => _starting || state != VoiceState.idle;

  void _set(VoiceState s) {
    if (_disposed) return;
    state = s;
    progress = null;
    notifyListeners();
  }

  void _say(String key) {
    if (!_disposed) onMessage(key);
  }

  void _progress(double v) {
    if (_disposed || v - (progress ?? -1) < .01) return;
    progress = v;
    notifyListeners();
  }

  static void _drop(String? path) {
    if (path == null) return;
    try {
      File(path).deleteSync();
    } catch (_) {}
  }

  Future<void> start(BuildContext context) async {
    if (busy) return;
    _starting = true;
    try {
      HapticFeedback.mediumImpact();
      if (fakeText != null) {
        seconds = 1;
        _set(VoiceState.record);
        return;
      }
      if (await VoiceAi.isModelReady()) {
        await _record();
      } else if (context.mounted) {
        await _download(context);
      }
    } finally {
      _starting = false;
    }
  }

  Future<void> _download(BuildContext context) async {
    final tr = model.tr;
    if (!await bizConfirm(
        context, model.p, tr, tr('voice_ai_ask'), tr('voice_ai_get'))) {
      return;
    }
    if (_disposed) return;
    _set(VoiceState.download);
    final ok = await VoiceAi.ensureModelDownloaded(onProgress: _progress);
    _set(VoiceState.idle);
    _say(ok ? 'voice_ai_ready' : 'ai_model_missing');
  }

  Future<void> _record() async {
    final path = '${Directory.systemTemp.path}${Platform.pathSeparator}'
        '${uid('rec')}.m4a';
    try {
      final rec = _recorder ??= AudioRecorder();
      if (!await rec.hasPermission()) return _say('record_error');
      if (_disposed) return;
      _path = path;
      await rec.start(const RecordConfig(encoder: AudioEncoder.aacLc),
          path: path);
      if (_disposed) {
        // The screen was closed while the microphone was starting.
        await _release(rec, path);
        return;
      }
      seconds = 0;
      _set(VoiceState.record);
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        seconds++;
        notifyListeners();
        if (seconds >= maxSeconds) unawaited(stop());
      });
    } catch (_) {
      _drop(path);
      _say('record_error');
    }
  }

  Future<void> cancel() => _finish(use: false);

  Future<void> stop() => _finish(use: true);

  Future<void> _finish({required bool use}) async {
    if (state != VoiceState.record) return;
    _timer?.cancel();
    final short = seconds < 1;
    final path = _path;
    _path = null;
    _set(use && !short ? VoiceState.transcribe : VoiceState.idle);
    try {
      await _recorder?.stop();
    } catch (_) {}
    if (!use || short) {
      _drop(path);
      if (use) _say('rec_too_short');
      return;
    }
    final text = fakeText ??
        await VoiceAi.transcribeFile(
          path!,
          appLang: model.state.lang,
          detectLanguage: false,
          onProgress: (v) => _progress(v / 100),
        );
    _drop(path);
    if (_disposed) return;
    _set(VoiceState.idle);
    if (voiceText(text ?? '').isEmpty) {
      _say('transcribe_failed');
    } else {
      onText(text!);
    }
  }

  static Future<void> _release(AudioRecorder rec, String? path) async {
    try {
      await rec.stop();
      await rec.dispose();
    } catch (_) {}
    _drop(path);
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    final rec = _recorder;
    if (rec != null) unawaited(_release(rec, _path));
    super.dispose();
  }
}

/// Replaces the text field while [voice] is busy.
class VoiceBar extends StatelessWidget {
  const VoiceBar({super.key, required this.voice});

  final VoiceInput voice;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: voice,
        builder: (_, _) => _bar(),
      );

  Widget _bar() {
    final p = voice.model.p;
    final tr = voice.model.tr;
    final recording = voice.state == VoiceState.record;
    final progress = voice.progress;
    final pct = progress == null ? '' : ' ${(progress * 100).round()}%';
    final sec = voice.seconds;
    final label = switch (voice.state) {
      VoiceState.record => '${tr('ai_listening')}  '
          '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}',
      VoiceState.download => '${tr('voice_ai_loading')}$pct',
      _ => '${tr('ai_transcribing')}$pct',
    };
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          if (recording)
            IconButton(
              tooltip: tr('cancel'),
              onPressed: voice.cancel,
              icon: Icon(Icons.close, color: p.textSoft),
            )
          else
            Padding(
              padding: const EdgeInsets.all(14),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                    strokeWidth: 2.5, value: progress, color: p.accent),
              ),
            ),
          if (recording) ...[
            Icon(Icons.mic, size: 20, color: p.moneyOut),
            const SizedBox(width: 8),
          ],
          Expanded(
              child:
                  Text(label, style: TextStyle(fontSize: 15, color: p.text))),
          if (recording)
            IconButton.filled(
              style: IconButton.styleFrom(
                  backgroundColor: p.accent,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(46, 46)),
              tooltip: tr('todo_done'),
              onPressed: voice.stop,
              icon: const Icon(Icons.check),
            ),
        ],
      ),
    );
  }
}
