import 'dart:convert';

import 'package:flute_practice/controllers/pitch_trace_controller.dart';
import 'package:flute_practice/controllers/practice_ai_controller.dart';
import 'package:flute_practice/controllers/practice_controller.dart';
import 'package:flute_practice/controllers/theme_controller.dart';
import 'package:flute_practice/models/practice_ai.dart';
import 'package:flute_practice/models/practice_ai_reference.dart';
import 'package:flute_practice/models/recording_report.dart';
import 'package:flute_practice/routes/app_router.dart';
import 'package:flute_practice/routes/app_routes.dart';
import 'package:flute_practice/screens/ai_assistant_screen.dart';
import 'package:flute_practice/screens/day_detail_screen.dart';
import 'package:flute_practice/screens/home_screen.dart';
import 'package:flute_practice/screens/practice_plan_screen.dart';
import 'package:flute_practice/services/database_service.dart';
import 'package:flute_practice/services/deepseek_service.dart';
import 'package:flute_practice/theme/app_theme.dart';
import 'package:flute_practice/utils/app_constants.dart';
import 'package:flute_practice/utils/app_date_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:table_calendar/table_calendar.dart';

import '../mocks/mock_database_service.dart';
import '../mocks/mock_pitch_trace_service.dart';

void main() {
  setUpAll(() => initializeDateFormatting('zh_CN'));

  test(
    'legacy groups migrate to individual projects with independent dated copies',
    () async {
      final db = MockDatabaseService();
      const original = PracticeProject(
        id: 'long',
        title: '长音',
        minutes: 20,
        focus: '控制尾音',
      );
      const scale = PracticeProject(
        id: 'scale',
        title: '音阶',
        minutes: 12,
        focus: '慢速练运指',
      );
      await db.setSetting(
        'practice_checklists_v1',
        jsonEncode([
          {
            'id': 'basic',
            'title': '基本功',
            'items': [original.toJson(), scale.toJson()],
          },
        ]),
      );
      final ai = PracticeAiController(db);
      addTearDown(ai.dispose);
      await ai.loadSavedProjects();
      expect(ai.savedProjects.map((item) => item.title), ['长音', '音阶']);
      final saved = ai.savedProjects.first;
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      final tomorrow = DateTime.now().add(const Duration(days: 1));
      await ai.scheduleSavedProject(yesterday, saved);
      final previous = ai.planFor(yesterday).single;
      await ai.saveSavedProject(
        PracticeProject(
          id: saved.id,
          title: saved.title,
          focus: saved.focus,
          minutes: 15,
        ),
      );
      await ai.scheduleSavedProject(tomorrow, ai.savedProjects.first);
      await ai.deleteSavedProject(ai.savedProjects.last.id);
      final restored = PracticeAiController(db);
      addTearDown(restored.dispose);
      await restored.loadSavedProjects();
      await restored.loadPlan(yesterday);
      await restored.loadPlan(tomorrow);
      expect((await restored.pastPlanDates()).single.day, yesterday.day);
      expect(restored.savedProjects.single.minutes, 15);
      expect(restored.planFor(yesterday).single.id, previous.id);
      expect(restored.planFor(yesterday).single.minutes, 20);
      final next = restored.planFor(tomorrow).single;
      expect(next.id, isNot(previous.id));
      expect(next.id, isNot(saved.id));
      expect(next.minutes, 15);
      await restored.removeProject(yesterday, previous.id);
      expect(await restored.pastPlanDates(), isEmpty);
      await restored.deleteSavedProject(saved.id);
      final empty = PracticeAiController(db);
      addTearDown(empty.dispose);
      await empty.loadSavedProjects();
      expect(empty.savedProjects, isEmpty);
      await empty.loadPlan(tomorrow);
      expect(empty.planFor(tomorrow).single.id, next.id);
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
        ai.chat(_question('你好')).toList(),
        throwsA(isA<DeepSeekException>()),
      );
      await ai.setKey('mimo-test');
      await ai.chat(_question('你好')).toList();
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
      await restored.chat(_question('你好')).toList();
      expect(
        api.lastEndpoint.toString(),
        'https://api.deepseek.com/chat/completions',
      );
      expect(api.lastKey, 'testing-only');
    },
  );

  testWidgets(
    'prompts live in settings and selected references remain available to follow-ups',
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
      await ai.saveSavedProject(
        const PracticeProject(
          id: 'stored-long',
          title: '周末长音',
          focus: '收尾',
          minutes: 15,
        ),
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
      expect(find.byTooltip('提示词'), findsNothing);
      await tester.tap(find.byTooltip('AI 设置'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('AI 整理提示词'));
      await tester.tap(find.text('AI 整理提示词'));
      await tester.pumpAndSettle();
      expect(find.text('我的整理提示词'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(api.inputs, isEmpty);
      await ai.setKey('demo');
      await tester.tap(find.byTooltip('选择资料'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(CheckboxListTile, '2020-03-04 笔记原文'),
      );
      await tester.tap(find.widgetWithText(CheckboxListTile, '2020-03-04 长音'));
      await tester.tap(find.widgetWithText(CheckboxListTile, '周末长音'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成（3）'));
      await tester.pumpAndSettle();
      final composer = find.byType(TextField);
      await tester.enterText(composer, '一起分析');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      final sent = jsonDecode(api.chats.single.last['content']!) as Map;
      expect(sent['selectedReferences'], hasLength(3));
      expect(sent.toString(), contains('选中的笔记'));
      expect(sent.toString(), isNot(contains('没有选的笔记')));
      expect(sent.toString(), contains('reportId: 7'));
      expect(sent.toString(), contains('content: 收尾'));
      expect(sent.toString(), contains('minutes: 15'));
      expect(sent.toString(), isNot(contains('stored-long')));
      await tester.enterText(composer, '再问一个问题');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      final followUp = jsonDecode(api.chats.last.last['content']!) as Map;
      expect(followUp['selectedReferences'], sent['selectedReferences']);
      expect(api.chats.last[1]['content'], '一起分析');
    },
  );

  testWidgets(
    'a saved range selects dated checklists and can be adjusted in chat',
    (tester) async {
      final db = MockDatabaseService();
      final api = _ScriptedDeepSeek();
      final now = DateTime.now();
      final ai = PracticeAiController(
        db,
        api: api,
        credentials: _MemoryCredentials(),
      );
      addTearDown(ai.dispose);
      await ai.init();
      DateTime day(int offset) =>
          DateTime(now.year, now.month, now.day + offset);
      for (final (offset, title) in [
        (0, '零日清单'),
        (-6, '六日清单'),
        (-7, '七日清单'),
        (1, '明日清单'),
      ]) {
        await ai.saveProject(
          day(offset),
          PracticeProject(id: '$offset', title: title, focus: '稳定气息'),
        );
      }
      await ai.saveSavedProject(
        const PracticeProject(
          id: 'stored-drill',
          title: '固定练习',
          focus: '运指',
          minutes: 12,
        ),
      );
      await db.upsertLog(
        practiceDate: AppDateUtils.dateKey(now),
        durationSeconds: 0,
        note: '默认不选这条笔记',
      );
      await ai.saveDefaultReferences(
        const AiReferenceScope(
          range: AiReferenceRange.week,
          kinds: {AiReferenceKind.checklist},
        ),
      );
      final restored = PracticeAiController(
        db,
        api: api,
        credentials: _MemoryCredentials(),
        reportStore: _Reports(db, now),
      );
      addTearDown(restored.dispose);
      await restored.init();
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: restored,
          child: const MaterialApp(home: AiAssistantScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('最近 7 天 · 2 份资料'), findsOneWidget);
      await tester.tap(find.byTooltip('选择资料'));
      await tester.pumpAndSettle();
      final current = find.widgetWithText(
        CheckboxListTile,
        '${AppDateUtils.dateKey(now)} 练习清单',
      );
      expect(tester.widget<CheckboxListTile>(current).value, isTrue);
      expect(
        find.widgetWithText(
          CheckboxListTile,
          '${AppDateUtils.dateKey(day(-7))} 练习清单',
        ),
        findsNothing,
      );
      await tester.tap(current);
      await tester.tap(find.widgetWithText(CheckboxListTile, '固定练习'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成（2）'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '帮我看练习计划');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      final sent = api.chats.single.last['content']!;
      expect(sent, contains('六日清单'));
      expect(sent, contains('固定练习'));
      for (final name in ['零日清单', '七日清单', '明日清单', '默认不选这条笔记']) {
        expect(sent, isNot(contains(name)));
      }
      expect(restored.settings.defaultReferences.range, AiReferenceRange.week);
    },
  );

  test('conversation learns, reloads, uses and forgets scoped rules', () async {
    final db = MockDatabaseService();
    final api = _ScriptedDeepSeek();
    final date = DateTime(2026, 5, 1);
    final ai = PracticeAiController(
      db,
      api: api,
      credentials: _MemoryCredentials(),
    );
    addTearDown(ai.dispose);
    await ai.init();
    api.responses.add({
      'action': 'save',
      'rules': [
        {'scope': 'note', 'text': '用两段写练习笔记'},
        {'scope': 'plan', 'text': '先安排气息练习'},
      ],
    });
    final saved = await ai
        .chat(
          _question('以后笔记用两段，清单先安排气息练习'),
          loadReferences: () async =>
              throw StateError('Rule requests do not send attachments'),
        )
        .join();
    expect(saved, contains('已记住'));
    expect(saved, contains('用两段写练习笔记'));
    expect(api.chats, isEmpty);

    final restored = PracticeAiController(
      db,
      api: api,
      credentials: _MemoryCredentials(),
      reportStore: _Reports(db, date),
    );
    addTearDown(restored.dispose);
    await restored.init();
    expect(restored.settings.rules, hasLength(2));
    api.responses.add({'action': 'list', 'scope': 'note'});
    final listed = await restored.chat(_question('你记住了哪些整理规则？')).join();
    expect(listed, contains('用两段写练习笔记'));
    expect(listed, isNot(contains('先安排气息练习')));

    api.responses.addAll([
      {'note': '整理稿'},
      {'items': []},
    ]);
    await restored.review(
      date: date,
      original: '笔记',
      pieceTitles: [],
      onNote: (_) {},
    );
    expect(api.instructions[api.instructions.length - 2], contains('用两段写练习笔记'));
    expect(api.instructions.last, contains('先安排气息练习'));
    expect(api.instructions.last, isNot(contains('用两段写练习笔记')));

    api.responses.add({'action': 'none'});
    await restored.chat(_question('这次临时用简短的规则')).join();
    expect(restored.settings.rules, hasLength(2));
    api.responses.add({
      'action': 'forget',
      'ids': [1],
    });
    expect(await restored.chat(_question('忘掉笔记规则')).join(), contains('已忘掉'));
    expect(
      restored.settings.effectivePrompt(PracticePrompt.note),
      isNot(contains('用两段写练习笔记')),
    );
    expect(restored.settings.rules.single.scope, AiRuleScope.plan);
  });

  test(
    'large selections are sent in confirmed batches with every record included',
    () async {
      final db = MockDatabaseService();
      final api = _ScriptedDeepSeek();
      final ai = PracticeAiController(
        db,
        api: api,
        credentials: _MemoryCredentials(),
      );
      addTearDown(ai.dispose);
      final items = [
        for (final index in [1, 2, 3])
          {'label': '记录 $index', 'content': '练' * 9000},
      ];
      Future<List<Map<String, Object>>> load() async => items;
      expect(
        await ai
            .chat(
              _question('看看'),
              loadReferences: load,
              confirmBatches: (_) async => false,
            )
            .join(),
        isEmpty,
      );
      expect(api.inputs, isEmpty);
      expect(api.chats, isEmpty);
      api.responses.addAll([
        for (final index in [1, 2, 3]) {'summary': '摘要 $index'},
      ]);
      final reply = await ai
          .chat(
            _question('看看'),
            loadReferences: load,
            confirmBatches: (count) async {
              expect(count, 3);
              return true;
            },
          )
          .join();
      expect(reply, '回答');
      expect(
        api.inputs.map((input) => (input as Map)['references']),
        items.map((item) => [item]),
      );
      expect(api.chats.single.last['content'], contains('referenceSummaries'));
      expect(api.chats.single.last['content'], contains('摘要 3'));
    },
  );

  testWidgets('a manual project saves its three fields in the library', (
    tester,
  ) async {
    final db = MockDatabaseService();
    final ai = PracticeAiController(db);
    addTearDown(ai.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: ai,
        child: const MaterialApp(
          onGenerateRoute: AppRouter.onGenerateRoute,
          home: PracticePlanScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('已保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建练习项目'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(3));
    await tester.enterText(fields.at(0), '长音');
    await tester.enterText(fields.at(1), '稳定气息');
    await tester.enterText(fields.at(2), '10');
    await tester.ensureVisible(find.text('保存项目'));
    await tester.tap(find.text('保存项目'));
    await tester.pumpAndSettle();
    expect(find.text('长音'), findsOneWidget);
    final restored = PracticeAiController(db);
    addTearDown(restored.dispose);
    await restored.loadSavedProjects();
    final item = restored.savedProjects.single;
    expect(item.title, '长音');
    expect(item.focus, '稳定气息');
    expect(item.minutes, 10);
    expect(restored.planFor(DateTime.now()), isEmpty);
    await tester.tap(find.byTooltip('项目操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加到日期'));
    await tester.pumpAndSettle();
    final picker = find.byType(DatePickerDialog);
    final localizations = MaterialLocalizations.of(tester.element(picker));
    await tester.tap(find.byTooltip(localizations.inputDateModeButtonLabel));
    await tester.pumpAndSettle();
    final now = DateTime.now();
    final date = DateTime(now.year, now.month, now.day + 2);
    await tester.enterText(
      find.descendant(of: picker, matching: find.byType(TextFormField)),
      localizations.formatCompactDate(date),
    );
    await tester.tap(find.text(localizations.okButtonLabel));
    await tester.pumpAndSettle();
    expect(ai.planFor(date).single.title, '长音');
    expect(ai.planFor(now), isEmpty);
  });

  testWidgets('AI can fill a single reusable project before saving', (
    tester,
  ) async {
    final db = MockDatabaseService();
    final api = _ScriptedDeepSeek();
    final ai = PracticeAiController(
      db,
      api: api,
      credentials: _MemoryCredentials(),
    );
    addTearDown(ai.dispose);
    await ai.init();
    api.responses.add({'title': '长音', 'minutes': 15, 'content': '稳住尾音'});
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: ai,
        child: const MaterialApp(
          onGenerateRoute: AppRouter.onGenerateRoute,
          home: PracticePlanScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('已保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建练习项目'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('让 AI 填写'));
    await tester.tap(find.text('让 AI 填写'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '生成长音练习');
    await tester.pump();
    await tester.tap(find.text('生成项目'));
    await tester.pumpAndSettle();
    expect(ai.savedProjects, isEmpty);
    final fields = find.byType(TextFormField);
    expect(tester.widget<TextFormField>(fields.at(0)).controller?.text, '长音');
    expect(tester.widget<TextFormField>(fields.at(1)).controller?.text, '稳住尾音');
    expect(tester.widget<TextFormField>(fields.at(2)).controller?.text, '15');
    await tester.tap(find.text('保存项目'));
    await tester.pumpAndSettle();
    expect(find.text('长音'), findsOneWidget);
    final restored = PracticeAiController(db);
    addTearDown(restored.dispose);
    await restored.loadSavedProjects();
    final item = restored.savedProjects.single;
    expect(item.minutes, 15);
    expect(item.focus, '稳住尾音');
    expect(ai.planFor(DateTime.now()), isEmpty);
  });

  testWidgets('the history calendar marks and opens past arrangements', (
    tester,
  ) async {
    final db = MockDatabaseService();
    final ai = PracticeAiController(db);
    addTearDown(ai.dispose);
    final now = DateTime.now();
    final first = DateTime(now.year, now.month - 1, 12);
    final second = DateTime(first.year, first.month, 14);
    await ai.saveProject(
      first,
      const PracticeProject(id: 'tone', title: '长音', focus: '练高音', minutes: 10),
    );
    await ai.saveProject(
      second,
      const PracticeProject(
        id: 'etude',
        title: '练习曲',
        focus: '练第三段',
        minutes: 20,
      ),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: ai,
        child: const MaterialApp(home: PracticePlanScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('历史'));
    await tester.pumpAndSettle();
    final calendar = tester.widget<TableCalendar<bool>>(
      find.byType(TableCalendar<bool>),
    );
    expect(calendar.eventLoader!(first), isNotEmpty);
    expect(calendar.eventLoader!(second), isNotEmpty);
    expect(
      calendar.eventLoader!(DateTime(first.year, first.month, 13)),
      isEmpty,
    );
    expect(find.text('练习曲'), findsOneWidget);
    await tester.tap(find.text('12'));
    await tester.pumpAndSettle();
    expect(find.text('长音'), findsOneWidget);
    expect(find.text('10 分钟\n练高音'), findsOneWidget);
    expect(find.text('练习曲'), findsNothing);
  });

  testWidgets('home checklist row fits narrow screens and opens the plan', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = MockDatabaseService();
    final ai = PracticeAiController(db);
    final practice = PracticeController(db);
    final theme = ThemeController(db);
    addTearDown(ai.dispose);
    addTearDown(practice.dispose);
    addTearDown(theme.dispose);
    await practice.init();
    await theme.init();
    await ai.saveSavedProject(
      const PracticeProject(
        id: 'scales',
        title: '音阶练习',
        focus: '节奏稳定',
        minutes: 12,
      ),
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: ai),
          ChangeNotifierProvider.value(value: practice),
          ChangeNotifierProvider.value(value: theme),
        ],
        child: MaterialApp(
          theme: buildAppTheme(theme, Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: const Scaffold(body: HomeScreen()),
          onGenerateRoute: AppRouter.onGenerateRoute,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final checklist = find.byTooltip('练习清单');
    expect(checklist, findsOneWidget);
    final summaryCards = [
      for (final title in ['练习日历', '今日练习'])
        find.ancestor(of: find.text(title), matching: find.byType(Card)),
    ];
    expect(tester.getSize(summaryCards.first).height, lessThan(112));
    expect(
      tester.getSize(summaryCards.first).height,
      tester.getSize(summaryCards.last).height,
    );
    await tester.tap(find.text('添加已保存项目'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('音阶练习'));
    await tester.pumpAndSettle();
    final today = DateTime.now();
    for (final item in const [
      PracticeProject(id: 'long', title: '长音基本功', focus: '控制气息', minutes: 10),
      PracticeProject(
        id: 'articulation',
        title: '每日长笛基本功训练',
        focus: '练吐音',
        minutes: 15,
      ),
      PracticeProject(id: 'piece', title: '第三首曲子', focus: '练第一段', minutes: 20),
    ]) {
      await ai.saveProject(today, item);
    }
    await tester.pumpAndSettle();
    expect(find.text('音阶练习'), findsOneWidget);
    expect(find.text('长音基本\n功'), findsOneWidget);
    expect(find.text('每日长笛\n基本功训'), findsOneWidget);
    expect(
      tester.getCenter(checklist).dx,
      lessThan(tester.getCenter(find.text('音阶练习')).dx),
    );
    expect(ai.planFor(DateTime.now()).first.id, isNot('scales'));
    expect(find.byTooltip('添加已保存项目'), findsOneWidget);
    await tester.drag(find.text('长音基本\n功'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(find.text('第三首曲\n子').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(checklist);
    await tester.pumpAndSettle();
    expect(
      ModalRoute.of(
        tester.element(find.byType(PracticePlanScreen)),
      )?.settings.name,
      AppRoutes.practicePlan,
    );
    expect(find.text('每日长笛基本功训练'), findsOneWidget);
  });

  testWidgets(
    'date detail shows both sides in a prominent switch and reuses the draft',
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
      final pitch = PitchTraceController(db, MockPitchTraceService());
      addTearDown(ai.dispose);
      addTearDown(practice.dispose);
      addTearDown(pitch.dispose);
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await ai.init();
      await practice.init();
      api.responses.addAll([
        {'note': '今天练了长音。'},
        {
          'items': [
            {'title': '长音', 'content': '每个音吹八拍', 'minutes': 20},
          ],
        },
      ]);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: ai),
            ChangeNotifierProvider.value(value: practice),
            ChangeNotifierProvider.value(value: pitch),
          ],
          child: MaterialApp(
            onGenerateRoute: AppRouter.onGenerateRoute,
            home: DayDetailScreen(date: date),
          ),
        ),
      );
      final notes = find.byType(TextField).last;
      await tester.enterText(notes, '今天练了长银。');
      await tester.pumpAndSettle();
      expect(api.instructions, isEmpty);
      final switcher = find.byType(SegmentedButton<bool>);
      final aiButton = find.descendant(of: switcher, matching: find.text('AI'));
      final originalButton = find.descendant(
        of: switcher,
        matching: find.text('原文'),
      );
      final position = tester.getRect(switcher);
      expect(position.width, greaterThan(250));
      expect(position.height, greaterThanOrEqualTo(46));
      expect(tester.widget<SegmentedButton<bool>>(switcher).selected, {false});
      expect(originalButton, findsOneWidget);
      await tester.tap(aiButton);
      await tester.pumpAndSettle();
      expect(tester.getRect(switcher), position);
      expect(tester.widget<SegmentedButton<bool>>(switcher).selected, {true});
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
      await tester.tap(find.text('查看次日安排'));
      await tester.pumpAndSettle();
      expect(find.text('2090-12-01'), findsOneWidget);
      expect(find.text('20 分钟\n每个音吹八拍'), findsOneWidget);
      await tester.tap(find.text('长音'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('存为已保存项目'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存项目'));
      await tester.pumpAndSettle();
      expect(ai.savedProjects.single.title, '长音');
      expect(ai.savedProjects.single.focus, '每个音吹八拍');
      expect(ai.savedProjects.single.minutes, 20);
      expect(
        ai.savedProjects.single.id,
        isNot(ai.planFor(DateTime(2090, 12, 1)).single.id),
      );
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
      await db.finishPracticeTimer(
        date: AppDateUtils.dateKey(date),
        seconds: 743,
        projectSeconds: {'previous': 321},
      );
      await ai.saveProject(
        date,
        const PracticeProject(
          id: 'previous',
          title: '基本功',
          focus: '练气息',
          minutes: 10,
        ),
      );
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
            {'title': '乐曲', 'content': '重练第一段', 'minutes': 10},
            {
              'title': '长音',
              'content': '每个音吹八拍',
              'minutes': 20,
              'reportIds': [7, 999],
            },
            {'title': '跳音', 'content': '慢速练两组', 'minutes': 5},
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
      final planInput = api.inputs.last as Map;
      expect(planInput['practiceSeconds'], 743);
      expect(
        (planInput['completedProjects'] as List).single['actualSeconds'],
        321,
      );
      expect(planInput['original'], '今天练长银。');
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
            {'title': '长音', 'content': '练高音', 'minutes': 15},
            {'title': '新练习', 'content': '慢速连奏', 'minutes': 8},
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

List<Map<String, String>> _question(String text) => [
  {'role': 'user', 'content': text},
];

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
    lastEndpoint = endpoint;
    lastKey = key;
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
