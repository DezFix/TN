import 'package:flutter_test/flutter_test.dart';
import 'package:tn/src/alarm_sync.dart';
import 'package:tn/src/models.dart';

void main() {
  final later = DateTime.now().millisecondsSinceEpoch + 3600000;
  AlarmSpec spec(String id, {int? when, String body = 'b'}) => AlarmSpec(
      Reminder(id: id, chatId: 'c', when: when ?? later), 't', body, ['x', 'y']);

  late List<String> log;
  late AlarmSync sync;
  Future<void> Function(AlarmSpec)? onSchedule;
  var ok = true;

  setUp(() {
    log = [];
    ok = true;
    onSchedule = null;
    sync = AlarmSync(
      cancelAll: () async => log.add('all'),
      cancel: (id) async => log.add('cancel $id'),
      schedule: (s) async {
        log.add('set ${s.reminder.id}');
        await onSchedule?.call(s);
        return ok;
      },
    );
  });

  test('first pass is full, later ones touch only the difference', () async {
    await sync.apply(() => [spec('a'), spec('b')]);
    expect(log, ['all', 'set a', 'set b']);
    log.clear();
    await sync.apply(() => [spec('a'), spec('b')]);
    expect(log, isEmpty);
    await sync.apply(() => [spec('a', body: 'new'), spec('c')]);
    expect(log, ['cancel ${stableHash('b')}', 'set a', 'set c']);
    log.clear();
    await sync.apply(() => [spec('a', body: 'new'), spec('c')], full: true);
    expect(log, ['all', 'set a', 'set c']);
  });

  test('a reminder that already rang is not cancelled', () async {
    await sync.apply(() => [spec('old', when: later - 7200000)]);
    log.clear();
    await sync.apply(() => []);
    expect(log, isEmpty);
  });

  test('a cancel during a pass is not undone by it', () async {
    onSchedule = (s) async {
      if (s.reminder.id == 'a') sync.noteCancelled(stableHash('b'));
    };
    await sync.apply(() => [spec('a'), spec('b')]);
    expect(log, ['all', 'set a']);
  });

  test('an alarm armed directly is cancelled when no longer wanted', () async {
    await sync.apply(() => []);
    sync.noteScheduled(stableHash('d'), later);
    log.clear();
    await sync.apply(() => []);
    expect(log, ['cancel ${stableHash('d')}']);
  });

  test('a failed alarm is tried again', () async {
    ok = false;
    await sync.apply(() => [spec('a')]);
    log.clear();
    ok = true;
    await sync.apply(() => [spec('a')]);
    expect(log, ['set a']);
  });

  test('calls during a pass share one that sees the latest list', () async {
    var list = [spec('a')];
    final first = sync.apply(() => list);
    list = [spec('a'), spec('b')];
    final second = sync.apply(() => list);
    list = [spec('a'), spec('c')];
    final third = sync.apply(() => list, full: true);
    expect(identical(second, third), isTrue);
    await Future.wait([first, second, third]);
    expect(log, ['all', 'set a', 'all', 'set a', 'set c']);
  });
}
