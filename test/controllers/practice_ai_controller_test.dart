import 'dart:convert';

import 'package:flute_practice/controllers/practice_ai_controller.dart';
import 'package:flute_practice/controllers/practice_controller.dart';
import 'package:flute_practice/controllers/theme_controller.dart';
import 'package:flute_practice/models/practice_ai.dart';
import 'package:flute_practice/models/recording_report.dart';
import 'package:flute_practice/routes/app_router.dart';
import 'package:flute_practice/screens/ai_assistant_screen.dart';
import 'package:flute_practice/screens/day_detail_screen.dart';
import 'package:flute_practice/screens/home_screen.dart';
import 'package:flute_practice/services/database_service.dart';
import 'package:flute_practice/services/deepseek_service.dart';
import 'package:flute_practice/utils/app_constants.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../mocks/mock_database_service.dart';

void main() {
  test(
    'checklists are reusable and scheduled snapshots keep independent IDs',
    () async {
      final db = MockDatabaseService();
      final api = _ScriptedDeepSeek();
      final ai = PracticeAiController(
        db,
        api: api,
        credentials: _MemoryCredentials(),
      );
      addTearDown(ai.dispose);
      const original = PracticeChecklist(
        id: 'basic',
        title: '基本功',
        items: [
          PracticeProject(
            id: 'long',
            title: '长音',
            minutes: 20,
            focus: '控制尾音',
            reportIds: [7],
          ),
        ],
      );
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      final tomorrow = DateTime.now().add(const Duration(days: 1));
      await ai.saveChecklist(original);
      await ai.addChecklist(yesterday, original);
      final previous = ai.planFor(yesterday).single;
      api.responses.add({
        'title': '每日基本功',
        'items': [
          {'id': 'long', 'minutes': 15},
          {
            'title': '音阶',
            'optional': true,
            'reportIds': [9],
          },
        ],
      });
      final draft = await ai.proposeChecklistEdit(
        original,
        '改时间并加音阶',
        selectedReports: {9},
      );
      expect(ai.checklists.single.title, '基本功');
      expect(draft.items.first.focus, '控制尾音');
      expect(draft.items.first.reportIds, [7]);
      expect(draft.items.last.reportIds, [9]);
      await ai.saveChecklist(draft, expected: original);
      await ai.addChecklist(tomorrow, draft);
      final restored = PracticeAiController(db);
      addTearDown(restored.dispose);
      await restored.loadChecklists();
      await restored.loadPlan(yesterday);
      await restored.loadPlan(tomorrow);
      expect((await restored.pastPlanDates()).single.day, yesterday.day);
      expect(restored.checklists.single.title, '每日基本功');
      expect(restored.planFor(yesterday).single.id, previous.id);
      expect(restored.planFor(yesterday).single.minutes, 20);
      final next = restored.planFor(tomorrow);
      expect(next.map((item) => item.title), ['长音', '音阶']);
      expect(next.first.id, isNot(previous.id));
      expect(next.first.minutes, 15);
      await restored.saveProject(
        tomorrow,
        const PracticeProject(
          id: 'extra',
          title: '乐曲',
          focus: '',
          manual: true,
        ),
      );
      await expectLater(
        restored.applyPlanEdit(tomorrow, next, []),
        throwsA(isA<DeepSeekException>()),
      );
      expect(restored.planFor(tomorrow), hasLength(3));
    },
  );

  test(
    'AI provider presets use separate credentials and persist their settings',
    () async {
      final db = MockDatabaseService();
      final api = _ScriptedDeepSeek();
      final credentials = _MemoryCredentials();
      final ai = PracticeAiController(db, api: api, credentials: credentials);
      addTearDown(ai.dispose);
      await ai.init();
      expect(ai.hasKey, isTrue);
      await ai.saveConnection(
        baseUrl: PracticeAiSettings.miMoUrl,
        model: PracticeAiSettings.miMoModel,
      );
      expect(ai.hasKey, isFalse);
      await expectLater(
        ai.proposePrompt(PracticePrompt.note, '旧', '改'),
        throwsA(isA<DeepSeekException>()),
      );
      await ai.setKey('mimo-test');
      api.responses.add({'prompt': '新'});
      await ai.proposePrompt(PracticePrompt.note, '旧', '改');
      expect(
        api.lastEndpoint.toString(),
        'https://api.xiaomimimo.com/v1/chat/completions',
      );
      expect(api.lastKey, 'mimo-test');
      final restored = PracticeAiController(
        db,
        api: api,
        credentials: credentials,
      );
      addTearDown(restored.dispose);
      await restored.init();
      expect(restored.hasKey, isTrue);
      await restored.saveConnection(
        baseUrl: 'https://api.deepseek.com/chat/completions',
      );
      expect(restored.hasKey, isTrue);
      api.responses.add({'prompt': '新'});
      await restored.proposePrompt(PracticePrompt.note, '旧', '改');
      expect(
        api.lastEndpoint.toString(),
        'https://api.deepseek.com/chat/completions',
      );
      expect(api.lastKey, 'testing-only');
    },
  );

  testWidgets(
    'AI reads prompts locally and sends the selected multi-source attachments',
    (tester) async {
      final db = MockDatabaseService();
      final date = DateTime(2020, 3, 4);
      final api = _ScriptedDeepSeek();
      final credentials = _MemoryCredentials()..stored = null;
      final ai = PracticeAiController(
        db,
        api: api,
        credentials: credentials,
        reportStore: _Reports(db, date),
      );
      addTearDown(ai.dispose);
      await ai.init();
      await ai.savePrompt(PracticePrompt.note, '我的整理提示词');
      await db.upsertLog(
        practiceDate: '2020-03-04',
        durationSeconds: 0,
        note: '选中的笔记',
      );
      await db.upsertLog(
        practiceDate: '2020-03-03',
        durationSeconds: 0,
        note: '没有选的笔记',
      );
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: ai,
          child: const MaterialApp(
            home: AiAssistantScreen(),
            onGenerateRoute: AppRouter.onGenerateRoute,
          ),
        ),
      );
      for (final (entry, value) in [
        ('查看AI 整理提示词', '我的整理提示词'),
        ('查看练习清单提示词', PracticePrompt.plan.defaultText),
      ]) {
        await tester.tap(find.byTooltip('提示词'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(entry));
        await tester.pumpAndSettle();
        expect(find.text(value), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(api.inputs, isEmpty);
      await ai.setKey('demo');
      await tester.tap(find.byTooltip('选择本次发送的资料'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2020-03-04'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, '原文'));
      await tester.tap(find.text('录音报告'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckboxListTile, '长音'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成（2）'));
      await tester.pumpAndSettle();
      final composer = find.byType(TextField);
      await tester.enterText(composer, '一起分析');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      final sent = jsonDecode(api.chats.single.last['content']!) as Map;
      expect(sent['selectedReferences'], hasLength(2));
      expect(sent.toString(), contains('选中的笔记'));
      expect(sent.toString(), isNot(contains('没有选的笔记')));
      expect(sent.toString(), contains('reportId: 7'));
      await tester.enterText(composer, '再问一个问题');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(api.chats.last.toString(), isNot(contains('选中的笔记')));
    },
  );

  testWidgets('home selects a stored checklist with an empty daily plan', (
    tester,
  ) async {
    final db = MockDatabaseService();
    final ai = PracticeAiController(db);
    final practice = PracticeController(db);
    final theme = ThemeController(db);
    addTearDown(ai.dispose);
    addTearDown(practice.dispose);
    addTearDown(theme.dispose);
    await practice.init();
    await theme.init();
    await ai.saveChecklist(
      const PracticeChecklist(
        id: 'template',
        title: '已保存的计划',
        items: [PracticeProject(id: 'scales', title: '音阶练习', focus: '节奏稳定')],
      ),
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: ai),
          ChangeNotifierProvider.value(value: practice),
          ChangeNotifierProvider.value(value: theme),
        ],
        child: const MaterialApp(
          home: Scaffold(body: HomeScreen()),
          onGenerateRoute: AppRouter.onGenerateRoute,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入已保存清单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已保存的计划'));
    await tester.pumpAndSettle();
    expect(find.text('音阶练习'), findsOneWidget);
    expect(ai.planFor(DateTime.now()).single.id, isNot('scales'));
  });

  testWidgets(
    'date detail uses one fixed toggle and reopening the draft skips another request',
    (tester) async {
      final db = MockDatabaseService();
      final api = _ScriptedDeepSeek();
      final date = DateTime(2090, 11, 30);
      final ai = PracticeAiController(
        db,
        api: api,
        credentials: _MemoryCredentials(),
        reportStore: _Reports(db, date),
      );
      final practice = PracticeController(db);
      addTearDown(ai.dispose);
      addTearDown(practice.dispose);
      await ai.init();
      await practice.init();
      api.responses.addAll([
        {'note': '今天练了长音。'},
        {
          'items': [
            {'title': '长音', 'minutes': 20},
          ],
        },
      ]);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: ai),
            ChangeNotifierProvider.value(value: practice),
          ],
          child: MaterialApp(home: DayDetailScreen(date: date)),
        ),
      );
      final notes = find.byType(TextField).last;
      await tester.enterText(notes, '今天练了长银。');
      await tester.pumpAndSettle();
      expect(api.instructions, isEmpty);
      final aiButton = find.widgetWithText(TextButton, 'AI');
      final position = tester.getRect(aiButton);
      await tester.tap(aiButton);
      await tester.pumpAndSettle();
      final originalButton = find.widgetWithText(TextButton, '原文');
      expect(tester.getRect(originalButton), position);
      expect(tester.widget<TextField>(notes).controller!.text, '今天练了长音。');
      await tester.tap(originalButton);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(notes).controller!.text.trim(),
        '今天练了长银。',
      );
      await tester.tap(aiButton);
      await tester.pumpAndSettle();
      expect(api.instructions, hasLength(2));
      expect(ai.planFor(DateTime(2090, 12, 1)).single.title, '长音');
      expect(practice.logForDate(date)!.note.trim(), '今天练了长银。');
    },
  );

  test(
    'a failed plan leaves a viewable review, and retry runs only the plan',
    () async {
      final db = MockDatabaseService();
      final api = _ScriptedDeepSeek();
      final date = DateTime(2090, 12, 31);
      final target = DateTime(2091, 1, 1);
      final ai = PracticeAiController(
        db,
        api: api,
        credentials: _MemoryCredentials(),
        reportStore: _Reports(db, date),
      );
      addTearDown(ai.dispose);
      await ai.init();
      await ai.savePrompt(PracticePrompt.note, '自定义纠错');
      await ai.savePrompt(PracticePrompt.plan, '自定义排练规则');
      await ai.saveProject(
        target,
        const PracticeProject(
          id: 'manual',
          title: '乐曲',
          focus: '第十小节',
          manual: true,
        ),
      );
      final updates = <AiPracticeReview>[];
      api.responses.addAll([
        {'note': '今天练长音。'},
        const DeepSeekException('暂时失败'),
        {
          'items': [
            {'title': '乐曲', 'focus': '不能覆盖手动项目'},
            {
              'title': '长音',
              'minutes': 20,
              'reportIds': [7, 999],
            },
            {'title': '跳音', 'minutes': null},
            {'title': '额外项目'},
          ],
        },
      ]);

      await expectLater(
        ai.review(
          date: date,
          original: '今天练长银。',
          pieceTitles: [],
          onNote: updates.add,
        ),
        throwsA(isA<DeepSeekException>()),
      );
      expect((await ai.readReview(date))?.planPending, isTrue);
      expect(updates.single.note, '今天练长音。');
      await ai.review(
        date: date,
        original: '今天练长银。',
        pieceTitles: [],
        onNote: updates.add,
        planOnly: true,
      );

      expect(
        api.instructions.where((text) => text.contains('自定义纠错')),
        hasLength(1),
      );
      expect(
        api.instructions.where((text) => text.contains('自定义排练规则')),
        hasLength(2),
      );
      expect((api.inputs.first as Map)['targetDate'], '2091-01-01');
      final reports = (api.inputs.first as Map)['recordingReports'] as List;
      expect(reports.single, isNot(contains('audioName')));
      expect(reports.single.toString(), isNot(contains('private.wav')));
      expect(ai.planFor(target).map((item) => item.title), ['乐曲', '长音', '跳音']);
      expect(ai.planFor(target).first.focus, '第十小节');
      expect(ai.planFor(target)[1].reportIds, [7]);
      expect((await ai.readReview(date))?.planPending, isFalse);

      await ai.removeProject(target, ai.planFor(target)[1].id);
      api.responses.addAll([
        {'note': '用新的安排。'},
        {
          'items': [
            {'title': '长音'},
            {'title': '新练习'},
          ],
        },
      ]);
      await ai.review(
        date: date,
        original: '改了新的安排。',
        pieceTitles: [],
        onNote: updates.add,
      );
      expect(ai.planFor(target).map((item) => item.title), ['乐曲', '新练习']);
    },
  );

  test(
    'switching a restored free timer keeps one total and saves only project time to the project',
    () async {
      final db = MockDatabaseService();
      final start = DateTime.now().subtract(const Duration(minutes: 5));
      await db.setSetting(AppConstants.timerStartKey, start.toIso8601String());
      final practice = PracticeController(db);
      await practice.init();
      const longTones = PracticeProject(id: 'long', title: '长音', focus: '收尾');
      await practice.startTimer(project: longTones);
      expect(practice.activeTimerStart, start);
      expect(practice.elapsedSeconds, greaterThanOrEqualTo(300));
      expect(practice.currentProjectSeconds('long'), lessThan(3));
      practice.dispose();

      final restored = PracticeController(db);
      addTearDown(restored.dispose);
      await restored.init();
      expect(restored.activeProject?.id, 'long');
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final seconds = await restored.stopTimerAndSave();
      expect(restored.logForDate(start)?.durationSeconds, seconds);
      expect(
        await restored.savedProjectSeconds('long'),
        inInclusiveRange(1, 4),
      );
      expect(await restored.stopTimerAndSave(), 0);
      expect(restored.logForDate(start)?.durationSeconds, seconds);
    },
  );
}

class _MemoryCredentials extends DeepSeekCredentials {
  String? stored = 'testing-only';

  @override
  Future<String?> read() async => stored;

  @override
  Future<void> write(String key) async {
    stored = key;
  }

  @override
  Future<void> clear() async {
    stored = null;
  }
}

class _ScriptedDeepSeek extends DeepSeekService {
  final responses = <Object>[];
  final instructions = <String>[];
  final inputs = <Object>[];
  final chats = <List<Map<String, String>>>[];
  Uri? lastEndpoint;
  String? lastKey;

  @override
  Stream<String> chat({
    required String key,
    required String model,
    required Uri endpoint,
    required List<Map<String, String>> messages,
  }) async* {
    chats.add(messages);
    yield '回答';
  }

  @override
  Future<Map<String, dynamic>> json({
    required String key,
    required String model,
    required Uri endpoint,
    required String instructions,
    required Object input,
  }) async {
    this.instructions.add(instructions);
    inputs.add(input);
    lastEndpoint = endpoint;
    lastKey = key;
    final response = responses.removeAt(0);
    if (response is Exception) throw response;
    return response as Map<String, dynamic>;
  }
}

class _Reports extends RecordingReportStore {
  _Reports(super.database, this.date);
  final DateTime date;

  RecordingReportSummary get _summary => RecordingReportSummary(
    id: 7,
    recordedAtMs: date.millisecondsSinceEpoch,
    title: '长音',
    note: '',
    audioName: 'private.wav',
    durationMs: 1000,
    settings: const ReportAnalysisSettings(
      referenceA4Hz: 440,
      minHz: 80,
      maxHz: 2200,
      capturedAtRecording: true,
    ),
    practice: const ReportPracticeContext(),
  );

  @override
  Future<List<RecordingReportSummary>> list() async => [_summary];

  @override
  Future<RecordingReport?> read(int id) async => RecordingReport(
    summary: _summary,
    analysis: const RecordingReportAnalysis(durationMs: 1000, notes: []),
  );
}
