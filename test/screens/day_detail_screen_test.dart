import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:flute_practice/controllers/practice_controller.dart';
import 'package:flute_practice/routes/app_router.dart';
import 'package:flute_practice/screens/calendar_screen.dart';
import 'package:flute_practice/screens/day_detail_screen.dart';
import 'package:provider/provider.dart';

import '../mocks/mock_database_service.dart';

void main() {
  setUpAll(() => initializeDateFormatting('zh_CN'));

  testWidgets('从日历首次进入后连续语音输入保留 composing，提交后逐行缩进并自动保存', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 915);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    final database = MockDatabaseService();
    final controller = PracticeController(database);
    await controller.init();
    final date = DateTime.now();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: controller,
        child: const MaterialApp(
          home: CalendarScreen(),
          onGenerateRoute: AppRouter.onGenerateRoute,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final entry = find.text('点击此处添加练习笔记');
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    final note = find.byType(TextField).last;
    await tester.tap(note);
    final editingController = tester.widget<TextField>(note).controller!;

    // Start a pending save, then let the IME replace it with composing text.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '开始',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    for (final text in ['连续口述', '连续口述第一段\n', '连续口述第一段\n接着说第二段']) {
      final value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
        composing: TextRange(start: 0, end: text.length),
      );
      tester.testTextInput.updateEditingValue(value);
      await tester.pump(const Duration(seconds: 2));
      expect(editingController.value, value);
      expect(controller.logForDate(date), isNull);
    }

    // A composing-only change must also trigger formatting and autosave.
    tester.testTextInput.updateEditingValue(
      editingController.value.copyWith(composing: TextRange.empty),
    );
    await tester.pump(const Duration(milliseconds: 300));
    const expected = '　　连续口述第一段\n　　接着说第二段';
    expect(editingController.text, expected);
    expect(editingController.selection.extentOffset, expected.length);
    expect(controller.logForDate(date)!.note, expected);
    expect((await database.getAllLogs()).single.note, expected);

    // Return to the calendar and reopen the note to verify persisted content.
    await tester.pageBack();
    await tester.pumpAndSettle();
    final savedNote = find.text(expected);
    await tester.ensureVisible(savedNote);
    await tester.pumpAndSettle();
    await tester.tap(savedNote);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField).last).controller!.text,
      expected,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    controller.dispose();
  });

  testWidgets('普通换行继续补两个全角空格，空 composing 区间不阻止保存', (tester) async {
    final controller = PracticeController(MockDatabaseService());
    await controller.init();
    final date = DateTime(2026, 11, 30);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: controller,
        child: MaterialApp(home: DayDetailScreen(date: date)),
      ),
    );
    await tester.pumpAndSettle();
    final note = find.byType(TextField).last;
    await tester.enterText(note, '第一行');
    final editingController = tester.widget<TextField>(note).controller!;
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '　　第一行\n',
        selection: TextSelection.collapsed(offset: 6),
        composing: TextRange.collapsed(6),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(editingController.text, '　　第一行\n　　');
    expect(editingController.selection.extentOffset, 8);
    expect(controller.logForDate(date)!.note, '　　第一行');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    controller.dispose();
  });
}
