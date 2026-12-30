import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tn/src/app_model.dart';
import 'package:tn/src/models.dart';
import 'package:tn/src/state.dart';

Entry note(String id) =>
    Entry(id: id, chatId: 'c1', type: 'text', ts: 1, text: id);

Future<List<String>> storedIds() async {
  final prefs = await SharedPreferences.getInstance();
  final data = jsonDecode(prefs.getString(storageKey)!) as Map;
  return [for (final e in data['entries'] as List) e['id'] as String];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final base in [0, AppState.isolateFrom]) {
    group('with $base notes', () {
      AppState filled() => AppState()
        ..entries.addAll([for (var i = 0; i < base; i++) note('n$i')]);

      test('await save() means this very change is stored', () async {
        final s = filled();
        final first = s.save();
        // Let the first write take its snapshot, then change the state.
        await Future<void>.delayed(Duration.zero);
        s.entries.add(note('late'));
        await s.save();
        expect(await storedIds(), contains('late'));
        await first;
        expect(await storedIds(), hasLength(base + 1));
      });

      test('a burst shares one write and stores the last state', () async {
        final s = filled();
        final first = s.save();
        final burst = <Future<void>>[];
        for (var i = 0; i < 20; i++) {
          s.entries.add(note('b$i'));
          burst.add(s.save());
        }
        expect(burst.toSet(), hasLength(1));
        await Future.wait([first, ...burst]);
        expect(await storedIds(), hasLength(base + 20));
      });

      test('reading outside changes keeps unsaved ones', () async {
        final s = filled();
        final m = AppModel(state: s);
        s.entries.add(note('mine'));
        final saving = s.save();
        expect(await m.syncIfExternal(), isFalse);
        await saving;
        expect(s.entries.map((e) => e.id), contains('mine'));
      });
    });
  }

  test('a change made by the widget is still picked up', () async {
    final m = AppModel(state: AppState()..entries.add(note('a')));
    await m.save();
    final prefs = await SharedPreferences.getInstance();
    final data = jsonDecode(prefs.getString(storageKey)!) as Map;
    (data['entries'] as List).add(note('widget').toJson());
    await prefs.setString(storageKey, jsonEncode(data));
    await prefs.setInt(
        'tn-state-stamp', DateTime.now().millisecondsSinceEpoch + 5);
    expect(await m.syncIfExternal(), isTrue);
    expect(m.state.entries.map((e) => e.id), ['a', 'widget']);
  });
}
