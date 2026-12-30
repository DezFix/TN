import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tn/screens/chat_screen.dart';
import 'package:tn/src/app_model.dart';
import 'package:tn/src/models.dart';
import 'package:tn/src/state.dart';
import 'package:tn/src/widgets.dart';

void main() {
  testWidgets('day pills stay above the first message of each day',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState()
      ..chats.add(Chat(id: 'c1', name: 'x', color: '#2AABEE'));
    for (final (id, day, hour) in [
      ('a', 3, 0),
      ('b', 3, 23),
      ('c', 4, 0),
      ('d', 6, 12),
    ]) {
      state.entries.add(Entry(
        id: id,
        chatId: 'c1',
        type: 'text',
        ts: DateTime(2020, 5, day, hour).millisecondsSinceEpoch,
        text: 'msg-$id',
      ));
    }
    final model = AppModel(state: state);
    await tester.pumpWidget(
        MaterialApp(home: ChatScreen(model: model, chatId: 'c1')));
    await tester.pump(const Duration(seconds: 1));

    final month = model.tr('month_5');
    double y(Finder f) => tester.getCenter(f).dy;
    expect(find.byType(DayPill), findsNWidgets(3));
    final order = [
      y(find.text('3 $month 2020')),
      y(find.text('msg-a')),
      y(find.text('msg-b')),
      y(find.text('4 $month 2020')),
      y(find.text('msg-c')),
      y(find.text('6 $month 2020')),
      y(find.text('msg-d')),
    ];
    expect(order, [...order]..sort());
  });
}
