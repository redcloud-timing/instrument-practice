import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'package:flute_practice/controllers/library_controller.dart';
import 'package:flute_practice/controllers/metronome_controller.dart';
import 'package:flute_practice/controllers/pitch_trace_controller.dart';
import 'package:flute_practice/controllers/practice_ai_controller.dart';
import 'package:flute_practice/controllers/practice_controller.dart';
import 'package:flute_practice/controllers/reference_piano_controller.dart';
import 'package:flute_practice/controllers/theme_controller.dart';
import 'package:flute_practice/main.dart';
import 'package:flute_practice/models/library_item.dart';
import 'package:flute_practice/screens/home_screen.dart';
import 'package:flute_practice/screens/metronome/control_panel.dart';
import 'package:flute_practice/services/database_service.dart';
import 'package:flute_practice/services/reference_piano_service.dart';
import 'package:flute_practice/utils/app_date_utils.dart';

import 'mocks/mock_database_service.dart';
import 'mocks/mock_document_library_service.dart';
import 'mocks/mock_metronome_sound_service.dart';
import 'mocks/mock_pitch_trace_service.dart';

class _SilentPianoService extends ReferencePianoService {
  @override
  Future<void> stopAll() async {}
  @override
  Future<void> release() async {}
}

Future<void> _savePreview(
  WidgetTester tester,
  GlobalKey key,
  String name,
) async {
  if (!const bool.fromEnvironment('UPDATE_THEME_PREVIEWS')) return;
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('build/theme-preview/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await initializeDateFormatting('zh_CN');
    if (!const bool.fromEnvironment('UPDATE_THEME_PREVIEWS')) return;
    final font = File('C:/Windows/Fonts/msyh.ttc');
    if (font.existsSync()) {
      final bytes = ByteData.sublistView(await font.readAsBytes());
      for (final family in [
        'Roboto',
        'Noto Sans CJK SC',
        'sans-serif',
        'Ahem',
      ]) {
        await (FontLoader(family)..addFont(Future.value(bytes))).load();
      }
    }
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  testWidgets('metronome uses one square for each beat and wide BPM targets', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final metronome = MetronomeController(
      MockDatabaseService(),
      MockMetronomeSoundService(),
    );
    await metronome.init();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: metronome,
        child: MaterialApp(
          home: Scaffold(
            bottomNavigationBar: ControlPanel(
              onPreset: () {},
              onPattern: () {},
              onSound: () {},
              onBpmTap: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final squares = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith(
            'beat-settings-square-',
          ),
    );
    expect(squares, findsNWidgets(4));
    metronome.setBeatCount(7);
    await tester.pumpAndSettle();
    expect(squares, findsNWidgets(7));
    final buttons = find.byType(RepeatIconButton);
    final decrease = tester.getRect(buttons.first);
    final increase = tester.getRect(buttons.last);
    expect(decrease.width, greaterThan(75));
    expect(increase.width, greaterThan(75));
    final bpm = metronome.bpm;
    await tester.tapAt(decrease.topLeft + const Offset(2, 2));
    await tester.pump();
    expect(metronome.bpm, bpm - 1);
    await tester.tapAt(increase.bottomRight - const Offset(2, 2));
    await tester.pump();
    expect(metronome.bpm, bpm);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    metronome.dispose();
  });

  for (final brightness in Brightness.values) {
    for (final fontSize in [14.0, 18.0]) {
      testWidgets(
        'MainShell four tabs at 320dp ${brightness.name} font $fontSize preserve state',
        (tester) async {
          tester.view.physicalSize = const Size(320, 740);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final database = MockDatabaseService();
          await database.upsertLog(
            practiceDate: AppDateUtils.dateKey(DateTime.now()),
            durationSeconds: 45 * 60,
            note: '',
          );
          final sound = MockMetronomeSoundService();
          final documents = MockDocumentLibraryService();
          final pitchService = MockPitchTraceService();
          final ai = PracticeAiController(database);
          final practice = PracticeController(database);
          final metronome = MetronomeController(database, sound);
          final library = LibraryController(database, documents);
          final pitch = PitchTraceController(database, pitchService);
          final piano = ReferencePianoController(
            database,
            _SilentPianoService(),
          );
          final theme = ThemeController(database);
          await Future.wait([
            practice.init(),
            metronome.init(),
            library.init(),
            pitch.init(),
            piano.init(),
            theme.init(),
          ]);
          documents.nextPickResults = [
            for (final title in ['长音练习 · 气息与音色', '莫扎特 · G大调长笛协奏曲', '每日音阶与琶音'])
              LibraryItem(
                uri: '/mock/$title.pdf',
                title: title,
                mimeType: 'application/pdf',
                addedAtIso: DateTime.now().toIso8601String(),
                openedAtIso: '',
                note: '',
                sizeBytes: 524288,
              ),
          ];
          await library.addDocumentsFromDevice();
          await theme.updateAppearance(
            brightness,
            theme.appearanceFor(brightness).copyWith(fontSize: fontSize),
          );
          await theme.setThemeMode(
            brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
          );
          final boundary = GlobalKey();
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                Provider<DatabaseService>.value(value: database),
                ChangeNotifierProvider.value(value: ai),
                ChangeNotifierProvider.value(value: practice),
                ChangeNotifierProvider.value(value: metronome),
                ChangeNotifierProvider.value(value: library),
                ChangeNotifierProvider.value(value: pitch),
                ChangeNotifierProvider.value(value: piano),
                ChangeNotifierProvider.value(value: theme),
              ],
              child: RepaintBoundary(
                key: boundary,
                child: const FlutePracticeApp(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          if (const bool.fromEnvironment('UPDATE_THEME_PREVIEWS')) {
            await tester.runAsync(
              () => precacheImage(
                const AssetImage('assets/images/default_lotus_ink.png'),
                tester.element(find.byType(HomeScreen)),
              ),
            );
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull);
          final suffix = fontSize == 14 ? '' : '-large';
          await _savePreview(
            tester,
            boundary,
            'shell-home-${brightness.name}$suffix',
          );
          for (final index in [1, 2, 3, 2, 0]) {
            await tester.tap(find.byType(NavigationDestination).at(index));
            await tester.pumpAndSettle();
            expect(
              tester
                  .widget<NavigationBar>(find.byType(NavigationBar))
                  .selectedIndex,
              index,
            );
            expect(
              tester.takeException(),
              isNull,
              reason: 'tab=$index ${brightness.name} font=$fontSize',
            );
            if (index == 2) {
              if (find.byType(TextField).evaluate().isEmpty) {
                await tester.tap(find.byTooltip('搜索'));
                await tester.pumpAndSettle();
              }
              final search = find.byType(TextField);
              expect(search, findsOneWidget);
              final controller = tester.widget<TextField>(search).controller!;
              if (controller.text.isEmpty) {
                await tester.enterText(search, '长音练习');
                FocusManager.instance.primaryFocus?.unfocus();
                await tester.pumpAndSettle();
              } else {
                expect(controller.text, '长音练习');
              }
            }
            await _savePreview(
              tester,
              boundary,
              'shell-${['home', 'metronome', 'library', 'pitch'][index]}-${brightness.name}$suffix',
            );
          }
          await tester.tap(find.byTooltip('AI'));
          await tester.pumpAndSettle();
          expect(find.byTooltip('AI 设置'), findsOneWidget);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('更多'));
          await tester.pumpAndSettle();
          expect(find.text('练习清单'), findsNothing);
          expect(find.text('AI 设置'), findsNothing);
          expect(find.text('外观设置'), findsOneWidget);
          await tester.tap(find.text('图片显现'));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('image-reveal-style')),
            findsOneWidget,
          );
          await tester.tap(find.text('鲜明'));
          await tester.pumpAndSettle();
          expect(theme.imageRevealStyle, PracticeImageRevealStyle.vivid);
          expect(await database.getSetting('image_reveal_style'), 'vivid');
          expect(tester.takeException(), isNull);
          expect(sound.playCount, 0);
          expect(pitchService.isStarted, isFalse);
          await tester.pumpWidget(const SizedBox.shrink());
          ai.dispose();
          practice.dispose();
          metronome.dispose();
          library.dispose();
          pitch.dispose();
          piano.dispose();
          theme.dispose();
        },
      );
    }
  }
}
