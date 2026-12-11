import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:flute_practice/controllers/practice_controller.dart';
import 'package:flute_practice/controllers/theme_controller.dart';
import 'package:flute_practice/screens/home_screen.dart';

import '../mocks/mock_database_service.dart';

void main() {
  testWidgets('首页结束计时后保存练习，直接恢复开始按钮', (tester) async {
    final database = MockDatabaseService();
    final practice = PracticeController(database);
    final theme = ThemeController(database);
    addTearDown(practice.dispose);
    addTearDown(theme.dispose);
    await practice.init();
    await theme.init();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: practice),
          ChangeNotifierProvider.value(value: theme),
        ],
        child: const MaterialApp(home: Scaffold(body: HomeScreen())),
      ),
    );

    await tester.tap(find.text('开始练习'));
    await tester.pumpAndSettle();
    final started = practice.activeTimerStart!;
    await tester.tap(find.text('结束记录'));
    await tester.pumpAndSettle();

    expect(practice.logForDate(started)?.durationSeconds, greaterThan(0));
    expect(find.text('开始练习'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });
}
