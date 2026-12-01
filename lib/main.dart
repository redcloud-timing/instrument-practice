import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'controllers/theme_controller.dart';
import 'controllers/reference_piano_controller.dart';
import 'controllers/pitch_trace_controller.dart';
import 'controllers/metronome_controller.dart';
import 'controllers/practice_ai_controller.dart';
import 'controllers/practice_controller.dart';
import 'controllers/library_controller.dart';
import 'routes/app_router.dart';
import 'routes/app_routes.dart';
import 'screens/home_screen.dart';
import 'screens/library_screen.dart';
import 'screens/metronome_screen.dart';
import 'screens/pitch_trace_screen.dart';
import 'services/database_service.dart';
import 'services/document_library_service.dart';
import 'services/metronome_sound_service.dart';
import 'services/pitch_trace_service.dart';
import 'services/recording_report_service.dart';
import 'services/reference_piano_service.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('zh_CN');

  final databaseService = DatabaseService();
  await databaseService.init();
  final themeController = ThemeController(databaseService);
  await themeController.init();
  ReferencePianoService.registerLicenses();

  runApp(
    MultiProvider(
      providers: [
        Provider.value(value: databaseService),
        ChangeNotifierProvider(
          create: (_) => PracticeController(databaseService)..init(),
        ),
        ChangeNotifierProvider(
          create: (_) => PracticeAiController(databaseService)..init(),
        ),
        ChangeNotifierProvider(
          create: (_) =>
              MetronomeController(databaseService, MetronomeSoundService())
                ..init()
                ..attachLifecycleObserver(),
        ),
        ChangeNotifierProvider(
          create: (_) =>
              LibraryController(databaseService, DocumentLibraryService())
                ..init(),
        ),
        ChangeNotifierProvider(
          create: (_) =>
              PitchTraceController(
                  databaseService,
                  PitchTraceService(),
                  reports: RecordingReportService(
                    RecordingReportStore(databaseService),
                  ),
                )
                ..init()
                ..attachLifecycleObserver(),
        ),
        ChangeNotifierProvider(
          create: (_) =>
              ReferencePianoController(databaseService, ReferencePianoService())
                ..init(),
        ),
        ChangeNotifierProvider(create: (_) => themeController),
      ],
      child: const FlutePracticeApp(),
    ),
  );
}

class FlutePracticeApp extends StatelessWidget {
  const FlutePracticeApp({super.key});

  @override
  Widget build(BuildContext context) {
    final themeController = context.watch<ThemeController>();

    return MaterialApp(
      title: '练琴乐时',
      debugShowCheckedModeBanner: false,
      themeMode: themeController.themeMode,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: buildAppTheme(themeController, Brightness.light),
      darkTheme: buildAppTheme(themeController, Brightness.dark),
      onGenerateRoute: AppRouter.onGenerateRoute,
      home: const MainShell(),
    );
  }
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;

  Future<void> _pickHomePracticeImage() async {
    final messenger = ScaffoldMessenger.of(context);

    try {
      final picked = await context
          .read<LibraryController>()
          .documentService
          .pickImage();
      if (!mounted || picked == null) return;

      await context.read<PracticeController>().saveHomePracticeImage(picked);
      if (!mounted) return;
      messenger.showSnackBar(const SnackBar(content: Text('已更换首页练习图片')));
    } on DocumentLibraryException catch (error) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  void _showImageRevealSettings() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Consumer<ThemeController>(
          builder: (context, controller, _) => Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('图片显现', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 16),
                SegmentedButton<PracticeImageRevealStyle>(
                  key: const ValueKey('image-reveal-style'),
                  showSelectedIcon: false,
                  selected: {controller.imageRevealStyle},
                  segments: [
                    for (final style in PracticeImageRevealStyle.values)
                      ButtonSegment(
                        value: style,
                        label: Text(style.profile.label),
                      ),
                  ],
                  onSelectionChanged: (values) =>
                      controller.setImageRevealStyle(values.first),
                ),
                const SizedBox(height: 12),
                Text(
                  controller.imageRevealProfile.description,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasCustomImage =
        context.watch<PracticeController>().homePracticeImage != null;
    final hasAi = context.watch<PracticeAiController?>() != null;

    return Scaffold(
      appBar: _index == 0
          ? AppBar(
              title: const Text('练琴乐时'),
              centerTitle: true,
              actions: [
                if (hasAi)
                  IconButton(
                    tooltip: 'AI',
                    icon: const Icon(Icons.auto_awesome_outlined),
                    onPressed: () =>
                        Navigator.pushNamed(context, AppRoutes.aiAssistant),
                  ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert),
                  tooltip: '更多',
                  onSelected: (value) {
                    switch (value) {
                      case 'image':
                        _pickHomePracticeImage();
                        break;
                      case 'reset_image':
                        context
                            .read<PracticeController>()
                            .clearHomePracticeImage();
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已恢复默认练习图片')),
                        );
                        break;
                      case 'theme':
                        Navigator.pushNamed(context, AppRoutes.themeSettings);
                        break;
                      case 'image_style':
                        _showImageRevealSettings();
                        break;
                      case 'ai_settings':
                        Navigator.pushNamed(context, AppRoutes.aiSettings);
                        break;
                      case 'practice_plan':
                        Navigator.pushNamed(context, AppRoutes.practicePlan);
                        break;
                    }
                  },
                  itemBuilder: (context) {
                    return [
                      if (hasAi) ...const [
                        PopupMenuItem(
                          value: 'practice_plan',
                          child: ListTile(
                            leading: Icon(Icons.checklist),
                            title: Text('练习清单'),
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                        PopupMenuItem(
                          value: 'ai_settings',
                          child: ListTile(
                            leading: Icon(Icons.settings_outlined),
                            title: Text('AI 设置'),
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                      ],
                      const PopupMenuItem(
                        value: 'image',
                        child: ListTile(
                          leading: Icon(Icons.image_outlined),
                          title: Text('更换练习图片'),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                      if (hasCustomImage)
                        const PopupMenuItem(
                          value: 'reset_image',
                          child: ListTile(
                            leading: Icon(Icons.restore_outlined),
                            title: Text('恢复默认图片'),
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                      const PopupMenuItem(
                        value: 'image_style',
                        child: ListTile(
                          leading: Icon(Icons.blur_on_outlined),
                          title: Text('图片显现'),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'theme',
                        child: ListTile(
                          leading: Icon(Icons.palette_outlined),
                          title: Text('外观设置'),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ];
                  },
                ),
              ],
            )
          : null,
      body: IndexedStack(
        index: _index,
        children: [
          const HomeScreen(),
          const MetronomeScreen(),
          const LibraryScreen(),
          PitchTraceScreen(isActive: _index == 3),
        ],
      ),
      bottomNavigationBar: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        ),
        child: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (value) {
            if (_index == 3 && value != 3) {
              context.read<ReferencePianoController>().stopAll();
            }
            setState(() => _index = value);
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: '首页',
            ),
            NavigationDestination(
              icon: Icon(Icons.music_note_outlined),
              selectedIcon: Icon(Icons.music_note),
              label: '节拍',
            ),
            NavigationDestination(
              icon: Icon(Icons.library_music_outlined),
              selectedIcon: Icon(Icons.library_music),
              label: '乐谱',
            ),
            NavigationDestination(
              icon: Icon(Icons.show_chart),
              selectedIcon: Icon(Icons.show_chart),
              label: '听音',
            ),
          ],
        ),
      ),
    );
  }
}
