import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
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
/// speak, tap the check mark; or hold it, speak and let go. Only the text is
/// kept, the recording is deleted. Show [VoiceBar] while [state] is not idle
/// and [VoiceButton] otherwise.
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

  @visibleForTesting
  static Future<bool> Function(String lang) modelReady = VoiceAi.isModelReady;

  VoiceState state = VoiceState.idle;
  int seconds = 0;
  double? progress;

  /// Loudness of the last moments, 0..1.
  final List<double> levels = [];

  StreamSubscription<Amplitude>? _ampSub;

  /// Started by holding the button, and the finger is up already.
  bool _released = false;
  bool _watching = false;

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

  // The button is replaced by the bar as soon as the recording starts, so the
  // end of the press is caught globally and not by the button itself.
  void _onPointer(PointerEvent e) {
    if (e is! PointerUpEvent && e is! PointerCancelEvent) return;
    _unwatch();
    _released = true;
    if (!_starting) unawaited(stop());
  }

  void _unwatch() {
    if (!_watching) return;
    _watching = false;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
  }

  /// [hold]: the recording ends when the finger is lifted.
  Future<void> start(BuildContext context, {bool hold = false}) async {
    if (busy) return;
    _starting = true;
    _released = false;
    _unwatch();
    if (hold) {
      _watching = true;
      GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    }
    try {
      HapticFeedback.mediumImpact();
      if (fakeText != null) {
        seconds = 1;
        _set(VoiceState.record);
      } else if (await modelReady(model.state.lang)) {
        await _record();
      } else if (context.mounted) {
        await _download(context);
      }
    } finally {
      _starting = false;
    }
    // Let go before the recorder was up: nobody else would stop it.
    if (_released) await stop();
  }

  Future<void> _download(BuildContext context) async {
    final tr = model.tr;
    if (!await bizConfirm(
        context, model.p, tr, tr('voice_ai_ask'), tr('voice_ai_get'))) {
      return;
    }
    if (_disposed) return;
    _set(VoiceState.download);
    final ok = await VoiceAi.ensureModelDownloaded(model.state.lang,
        onProgress: _progress);
    _set(VoiceState.idle);
    _say(ok ? 'voice_ai_ready' : 'ai_model_missing');
  }

  Future<void> _record() async {
    final path = '${Directory.systemTemp.path}${Platform.pathSeparator}'
        '${uid('rec')}.wav';
    try {
      final rec = _recorder ??= AudioRecorder();
      if (!await rec.hasPermission()) return _say('record_error');
      // Let go meanwhile, e.g. to answer the permission dialog.
      if (_disposed || _released) return;
      _path = path;
      await rec.start(const RecordConfig(
              encoder: AudioEncoder.wav, sampleRate: 16000, numChannels: 1),
          path: path);
      if (_disposed) {
        // The screen was closed while the microphone was starting.
        await _release(rec, path);
        return;
      }
      seconds = 0;
      levels.clear();
      _set(VoiceState.record);
      _ampSub = rec
          .onAmplitudeChanged(const Duration(milliseconds: 100))
          .listen((a) {
        // dBFS: silence is about -60, loud is about 0.
        levels.add(((a.current + 60) / 60).clamp(.05, 1.0));
        if (levels.length > 60) levels.removeAt(0);
        if (!_disposed) notifyListeners();
      }, onError: (_) {});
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
    unawaited(_ampSub?.cancel());
    _unwatch();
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
    unawaited(_ampSub?.cancel());
    _unwatch();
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
      VoiceState.record => tr('ai_listening'),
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
            Icon(Icons.circle, size: 9, color: p.danger),
            const SizedBox(width: 8),
            Text(
              '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}',
              style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: p.text,
                  fontFeatures: const [FontFeature.tabularFigures()]),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 24,
                    width: double.infinity,
                    child: CustomPaint(
                        painter: _LevelsPainter(List.of(voice.levels), p.accent)),
                  ),
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: p.textFaint)),
                ],
              ),
            ),
            const SizedBox(width: 8),
          ] else
            Expanded(
                child: Text(label,
                    style: TextStyle(fontSize: 15, color: p.text))),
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

/// The microphone, the same in every chat: tap or hold.
class VoiceButton extends StatelessWidget {
  const VoiceButton({super.key, required this.voice, required this.tooltip});

  final VoiceInput voice;
  final String tooltip;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        // Holding records; the tooltip is for the mouse only.
        triggerMode: TooltipTriggerMode.manual,
        child: Material(
          color: voice.model.p.accent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => voice.start(context),
            onLongPress: () => voice.start(context, hold: true),
            child: const SizedBox(
              width: 46,
              height: 46,
              child: Icon(Icons.mic, color: Colors.white),
            ),
          ),
        ),
      );
}

/// Live loudness, the newest bar on the right; a dotted line in silence.
class _LevelsPainter extends CustomPainter {
  _LevelsPainter(this.levels, this.color);

  final List<double> levels;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const step = 5.0;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    final mid = size.height / 2;
    final n = (size.width / step).floor();
    for (var i = 0; i < n; i++) {
      final at = levels.length - 1 - i;
      final half = (at < 0 ? .05 : levels[at]) * (mid - 2);
      final x = size.width - 2 - i * step;
      canvas.drawLine(Offset(x, mid - half), Offset(x, mid + half), paint);
    }
  }

  @override
  bool shouldRepaint(_LevelsPainter old) => true;
}
