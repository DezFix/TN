import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tn/screens/chat_screen.dart';
import 'package:tn/src/app_model.dart';
import 'package:tn/src/models.dart';
import 'package:tn/src/state.dart';
import 'package:tn/src/voice_ai.dart';
import 'package:tn/src/voice_input.dart';

// A file of its own: the record plugin guards its calls with a global lock,
// which another widget test may leave taken.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a finger lifted before the recorder starts stops it',
      (t) async {
    final calls = <String>[];
    final started = Completer<void>();
    const ch = MethodChannel('com.llfbandit.record/messages');
    final mess = t.binding.defaultBinaryMessenger;
    mess.setMockMethodCallHandler(ch, (c) async {
      calls.add(c.method);
      if (c.method == 'hasPermission') return true;
      if (c.method == 'start') await started.future;
      return null;
    });
    addTearDown(() => mess.setMockMethodCallHandler(ch, null));
    VoiceInput.modelReady = (_) async => true;
    addTearDown(() => VoiceInput.modelReady = VoiceAi.isModelReady);
    final s = AppState()..lang = 'ru';
    s.chats.add(Chat(id: 'c1', name: 'Чат', color: '#2AABEE'));
    await t.pumpWidget(MaterialApp(
        home: ChatScreen(model: AppModel(state: s), chatId: 'c1')));
    await t.pumpAndSettle();
    final g = await t.startGesture(t.getCenter(find.byIcon(Icons.mic)));
    await t.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await t.pump();
    expect(calls, contains('start'));
    await g.up();
    await t.pump();
    started.complete();
    // Cancelling the level stream only completes in real time.
    for (var i = 0; i < 5; i++) {
      await t.pump();
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
    }
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(calls, contains('stop'));
    expect(find.byType(VoiceBar), findsNothing);
    expect(s.entries, isEmpty);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
