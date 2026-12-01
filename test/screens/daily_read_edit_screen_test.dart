import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flute_practice/controllers/practice_controller.dart';
import 'package:flute_practice/screens/daily_read_edit_screen.dart';
import 'package:provider/provider.dart';

import '../mocks/mock_database_service.dart';

void main() {
  testWidgets('打开每日必读时光标位于第一行开头', (tester) async {
    final database = MockDatabaseService();
    await database.setSetting('daily_read', '　　最重要的新想法\n　　较早的记录');
    final controller = PracticeController(database);
    await controller.init();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: controller,
        child: const MaterialApp(home: DailyReadEditScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final textField = tester.widget<TextField>(find.byType(TextField));
    expect(
      textField.controller!.selection.baseOffset,
      PracticeController.dailyReadFirstLineIndent.length,
    );
    expect(textField.controller!.selection.isCollapsed, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets('语音输入组合文字期间不改写文本或中断 composing 状态', (tester) async {
    final database = MockDatabaseService();
    await database.setSetting('daily_read', '');
    final controller = PracticeController(database);
    await controller.init();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: controller,
        child: const MaterialApp(home: DailyReadEditScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final textField = tester.widget<TextField>(find.byType(TextField));
    final editingController = textField.controller!;
    const dictationText = '语音输入';
    const composingRange = TextRange(start: 0, end: dictationText.length);

    editingController.value = const TextEditingValue(
      text: dictationText,
      selection: TextSelection.collapsed(offset: dictationText.length),
      composing: composingRange,
    );
    await tester.pump();

    expect(editingController.text, dictationText);
    expect(editingController.value.composing, composingRange);

    editingController.value = const TextEditingValue(
      text: dictationText,
      selection: TextSelection.collapsed(offset: dictationText.length),
    );
    await tester.pump();

    expect(
      editingController.text,
      '${PracticeController.dailyReadFirstLineIndent}$dictationText',
    );
    expect(editingController.value.composing, TextRange.empty);

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
