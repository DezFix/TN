import 'dart:async';

import 'models.dart';

/// One alarm the app wants armed, with everything its notification shows.
class AlarmSpec {
  AlarmSpec(this.reminder, this.title, this.body, this.actionLabels);

  final Reminder reminder;
  final String title;
  final String body;
  final List<String> actionLabels;

  int get id => stableHash(reminder.id);

  late final String signature =
      [reminder.id, reminder.when, title, body, ...actionLabels].join('\u0000');
}

/// Keeps the native alarms equal to the wanted list, touching only what
/// changed. The memory of armed alarms covers this process only, so a [apply]
/// with `full` starts over: widgets and background notification actions arm
/// and cancel alarms behind the app's back.
class AlarmSync {
  AlarmSync({
    required this.cancelAll,
    required this.cancel,
    required this.schedule,
  });

  final Future<void> Function() cancelAll;
  final Future<void> Function(int id) cancel;
  final Future<bool> Function(AlarmSpec spec) schedule;

  final Map<int, ({String signature, int when})> _armed = {};

  /// Ids armed or cancelled directly while a pass is running: that call is
  /// newer than the list the pass works from.
  final Set<int> _touched = {};

  bool _needsFull = true;
  Future<void>? _running;
  Future<void>? _queued;

  void noteScheduled(int id, int when) {
    _touched.add(id);
    _armed[id] = (signature: '', when: when);
  }

  void noteCancelled(int id) {
    _touched.add(id);
    _armed.remove(id);
  }

  /// [wanted] is called when the pass starts, so calls that arrive during a
  /// pass share the next one and it sees the latest state.
  Future<void> apply(List<AlarmSpec> Function() wanted, {bool full = false}) {
    if (full) _needsFull = true;
    final running = _running;
    if (running == null) {
      return _running = _pass(wanted).whenComplete(() => _running = null);
    }
    return _queued ??= running.catchError((_) {}).then((_) {
      _queued = null;
      return apply(wanted);
    });
  }

  Future<void> _pass(List<AlarmSpec> Function() wanted) async {
    // Same id twice (a snoozed task): the last one wins, as in the plugin.
    final specs = {for (final s in wanted()) s.id: s};
    final full = _needsFull;
    _needsFull = false;
    _touched.clear();
    if (full) {
      _armed.clear();
      await cancelAll();
    } else {
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final id in _armed.keys.toList()) {
        if (specs.containsKey(id) || _touched.contains(id)) continue;
        final old = _armed.remove(id);
        // Already rang: cancelling would also dismiss the notification the
        // user has not read yet.
        if (old != null && old.when > now) await cancel(id);
      }
    }
    for (final s in specs.values) {
      if (_touched.contains(s.id)) continue;
      if (_armed[s.id]?.signature == s.signature) continue;
      final ok = await schedule(s);
      if (ok && !_touched.contains(s.id)) {
        _armed[s.id] = (signature: s.signature, when: s.reminder.when);
      }
    }
  }
}
