import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tn/screens/settings_screen.dart';
import 'package:tn/src/app_model.dart';
import 'package:tn/src/state.dart';
import 'package:tn/src/voice_ai.dart';

void main() {
  testWidgets('dictation language is chosen in the settings', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(500, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final m = AppModel(state: AppState()..lang = 'ru');
    await t.pumpWidget(MaterialApp(home: SettingsScreen(model: m)));
    await t.pump();
    expect(find.text('Как в приложении'), findsOneWidget);
    await t.tap(find.text('Язык диктовки'));
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.text('Azərbaycanca'));
    await t.pump(const Duration(milliseconds: 500));
    await t.pump();
    expect(await VoiceAi.chosenLanguage(), 'az');
    expect(find.text('Azərbaycanca'), findsOneWidget);
  });
}
