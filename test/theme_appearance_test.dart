import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:flute_practice/controllers/practice_controller.dart';
import 'package:flute_practice/controllers/theme_controller.dart';
import 'package:flute_practice/screens/home_screen.dart';
import 'package:flute_practice/screens/theme_settings_screen.dart';
import 'package:flute_practice/theme/app_theme.dart';
import 'package:flute_practice/theme/theme_presets.dart';
import 'package:flute_practice/utils/app_constants.dart';

import 'mocks/mock_database_service.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance();
  final y = b.computeLuminance();
  return (x > y ? x + 0.05 : y + 0.05) / (x > y ? y + 0.05 : x + 0.05);
}

class _DelayedDatabase extends MockDatabaseService {
  final firstWrite = Completer<void>();
  final releaseFirstWrite = Completer<void>();
  int appearanceWrites = 0;

  @override
  Future<void> setSetting(String key, String value) async {
    if (key == AppConstants.appearanceSettingsKey && appearanceWrites++ == 0) {
      firstWrite.complete();
      await releaseFirstWrite.future;
    }
    await super.setSetting(key, value);
  }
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
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('build/theme-preview/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(png!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (!const bool.fromEnvironment('UPDATE_THEME_PREVIEWS')) return;
    final font = File('C:/Windows/Fonts/msyh.ttc');
    if (!font.existsSync()) return;
    final bytes = ByteData.sublistView(await font.readAsBytes());
    for (final family in ['Roboto', 'Noto Sans CJK SC', 'sans-serif', 'Ahem']) {
      await (FontLoader(family)..addFont(Future.value(bytes))).load();
    }
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    final mono = File('C:/Windows/Fonts/consola.ttf');
    if (mono.existsSync()) {
      final monoBytes = ByteData.sublistView(await mono.readAsBytes());
      await (FontLoader('monospace')..addFont(Future.value(monoBytes))).load();
    }
  });

  test(
    'Everforest defaults and preset brightness availability match the shipped registry',
    () async {
      final controller = ThemeController(MockDatabaseService());
      await controller.init();
      expect(controller.isLoading, isFalse);
      expect(controller.themeMode, ThemeMode.system);
      expect(AppThemePresets.all, hasLength(29));
      expect(AppThemePresets.forBrightness(Brightness.light), hasLength(16));
      expect(AppThemePresets.forBrightness(Brightness.dark), hasLength(28));
      expect(
        controller.appearanceFor(Brightness.light).background,
        const Color(0xFFFDF6E3),
      );
      expect(
        controller.appearanceFor(Brightness.dark).background,
        const Color(0xFF2D353B),
      );
      expect(controller.appearanceFor(Brightness.light).presetId, 'everforest');
      expect(controller.appearanceFor(Brightness.dark).presetId, 'everforest');
      expect(
        () => controller.applyPreset(Brightness.light, 'dracula'),
        throwsFormatException,
      );
      controller.dispose();
    },
  );

  test(
    'light, dark, mode and picture preference survive independent edits and reload',
    () async {
      final database = MockDatabaseService();
      final controller = ThemeController(database);
      await controller.init();
      await controller.applyPreset(Brightness.light, 'catppuccin');
      await controller.applyPreset(Brightness.dark, 'dracula');
      await controller.updateAppearance(
        Brightness.light,
        controller
            .appearanceFor(Brightness.light)
            .copyWith(
              presetId: 'custom',
              accent: const Color(0xFF447799),
              contrast: 73,
              uiFont: 'serif',
              fontSize: 16,
            ),
      );
      await controller.setThemeMode(ThemeMode.dark);
      await controller.setImageRevealStyle(PracticeImageRevealStyle.gentle);
      final expectedLight = controller.appearanceFor(Brightness.light).toJson();
      final expectedDark = controller.appearanceFor(Brightness.dark).toJson();
      controller.dispose();

      final restored = ThemeController(database);
      await restored.init();
      expect(restored.appearanceFor(Brightness.light).toJson(), expectedLight);
      expect(restored.appearanceFor(Brightness.dark).toJson(), expectedDark);
      expect(restored.themeMode, ThemeMode.dark);
      expect(restored.imageRevealStyle, PracticeImageRevealStyle.gentle);
      await restored.resetThemeDesign();
      final reset = ThemeController(database);
      await reset.init();
      expect(reset.themeMode, ThemeMode.system);
      expect(reset.imageRevealStyle, PracticeImageRevealStyle.gentle);
      expect(reset.appearanceFor(Brightness.light).presetId, 'everforest');
      expect(reset.appearanceFor(Brightness.dark).presetId, 'everforest');
      restored.dispose();
      reset.dispose();
    },
  );

  test(
    'legacy settings retain mode and image reveal while retiring ambience palettes',
    () async {
      final database = MockDatabaseService();
      await database.setSetting(AppConstants.themeModeKey, 'dark');
      await database.setSetting(AppConstants.imageRevealStyleKey, 'vivid');
      await database.setSetting(AppConstants.themeAmbienceKey, 'rose_room');
      await database.setSetting(AppConstants.themeColorKey, '#FFD35D83');
      final controller = ThemeController(database);
      await controller.init();
      expect(controller.themeMode, ThemeMode.dark);
      expect(controller.imageRevealStyle, PracticeImageRevealStyle.vivid);
      expect(controller.appearanceFor(Brightness.light).presetId, 'everforest');
      expect(
        await database.getSetting(AppConstants.themeAmbienceKey),
        'rose_room',
      );
      controller.dispose();
    },
  );

  test(
    'corrupt saved light variant falls back without discarding valid dark data',
    () async {
      final database = MockDatabaseService();
      final dark = AppThemePresets.byId('nord').dark!;
      await database.setSetting(
        AppConstants.appearanceSettingsKey,
        jsonEncode({
          'version': 1,
          'mode': 'dark',
          'light': {'presetId': 'bad', 'accent': 'garbage'},
          'dark': dark.toJson(),
        }),
      );
      final controller = ThemeController(database);
      await controller.init();
      expect(controller.appearanceFor(Brightness.light).presetId, 'everforest');
      expect(controller.appearanceFor(Brightness.dark).toJson(), dark.toJson());
      expect(controller.themeMode, ThemeMode.dark);
      controller.dispose();
    },
  );

  test(
    'rapid updates persist snapshots in order even when the first database write stalls',
    () async {
      final database = _DelayedDatabase();
      final controller = ThemeController(database);
      await controller.init();
      final first = controller.applyPreset(Brightness.light, 'github');
      await database.firstWrite.future;
      final second = controller.applyPreset(Brightness.dark, 'nord');
      final third = controller.setThemeMode(ThemeMode.dark);
      final fourth = controller.updateAppearance(
        Brightness.light,
        controller.appearanceFor(Brightness.light).copyWith(contrast: 91),
      );
      expect(controller.appearanceFor(Brightness.light).contrast, 91);
      expect(database.appearanceWrites, 1);
      database.releaseFirstWrite.complete();
      await Future.wait([first, second, third, fourth]);
      final restored = ThemeController(database);
      await restored.init();
      expect(restored.appearanceFor(Brightness.light).presetId, 'github');
      expect(restored.appearanceFor(Brightness.light).contrast, 91);
      expect(restored.appearanceFor(Brightness.dark).presetId, 'nord');
      expect(restored.themeMode, ThemeMode.dark);
      controller.dispose();
      restored.dispose();
    },
  );

  test(
    'Codex raw and URI-encoded share strings import, export, and reload',
    () async {
      final database = MockDatabaseService();
      final controller = ThemeController(database);
      await controller.init();
      const theme = {
        'codeThemeId': 'dracula',
        'variant': 'dark',
        'theme': {
          'accent': '#FF79C6',
          'surface': '#282A36',
          'ink': '#F8F8F2',
          'contrast': 62,
          'fonts': {'code': null, 'ui': 'Inter'},
          'opaqueWindows': false,
          'semanticColors': {
            'diffAdded': '#50FA7B',
            'diffRemoved': '#FF5555',
            'skill': '#BD93F9',
          },
        },
      };
      final body = jsonEncode(theme);
      await controller.importTheme(
        Brightness.dark,
        '${ThemeController.sharePrefix}$body',
      );
      final appearance = controller.appearanceFor(Brightness.dark);
      expect(appearance.presetId, 'dracula');
      expect(appearance.accent, const Color(0xFFFF79C6));
      expect(appearance.contrast, 62);
      // Desktop font names do not silently become unavailable Android fonts.
      expect(appearance.uiFont, 'system');
      await controller.importTheme(
        Brightness.dark,
        '${ThemeController.sharePrefix}${Uri.encodeComponent(body)}',
      );
      final copied = controller.exportTheme(Brightness.dark);
      final another = ThemeController(MockDatabaseService());
      await another.init();
      await another.importTheme(Brightness.dark, copied);
      expect(
        another.appearanceFor(Brightness.dark).toJson(),
        appearance.toJson(),
      );
      expect(another.appearanceFor(Brightness.light).presetId, 'everforest');
      final restored = ThemeController(database);
      await restored.init();
      expect(
        restored.appearanceFor(Brightness.dark).toJson(),
        appearance.toJson(),
      );
      controller.dispose();
      another.dispose();
      restored.dispose();
    },
  );

  test(
    'wrong variant, invalid colors and invalid contrast cannot partially mutate a theme',
    () async {
      final database = MockDatabaseService();
      final controller = ThemeController(database);
      await controller.init();
      final previous = controller.appearanceFor(Brightness.light).toJson();
      final valid =
          jsonDecode(
                controller
                    .exportTheme(Brightness.light)
                    .substring(ThemeController.sharePrefix.length),
              )
              as Map<String, dynamic>;
      for (final change in <void Function(Map<String, dynamic>)>[
        (json) => json['variant'] = 'dark',
        (json) => (json['theme'] as Map)['accent'] = '#GGGGGG',
        (json) => (json['theme'] as Map)['surface'] = '#00FFFFFF',
        (json) => (json['theme'] as Map)['contrast'] = 101,
        (json) => (json['theme'] as Map)['contrast'] = 45.5,
      ]) {
        final data = jsonDecode(jsonEncode(valid)) as Map<String, dynamic>;
        change(data);
        await expectLater(
          Future.sync(
            () => controller.importTheme(
              Brightness.light,
              '${ThemeController.sharePrefix}${jsonEncode(data)}',
            ),
          ),
          throwsFormatException,
        );
        expect(controller.appearanceFor(Brightness.light).toJson(), previous);
      }
      expect(
        await database.getSetting(AppConstants.appearanceSettingsKey),
        isNull,
      );
      controller.dispose();
    },
  );

  test(
    'all 44 variants keep configured backgrounds, readable text and paired control colors',
    () {
      var variants = 0;
      for (final preset in AppThemePresets.all) {
        for (final brightness in Brightness.values) {
          final appearance = preset.forBrightness(brightness);
          if (appearance == null) continue;
          variants++;
          final theme = buildAppearanceTheme(appearance, brightness);
          final scheme = theme.colorScheme;
          final reason = '${preset.name}/${brightness.name}';
          expect(
            theme.scaffoldBackgroundColor,
            appearance.background,
            reason: reason,
          );
          expect(scheme.surfaceTint, Colors.transparent, reason: reason);
          for (final pair in [
            (scheme.onSurface, theme.scaffoldBackgroundColor),
            (scheme.onSurface, theme.cardTheme.color!),
            (scheme.onSurface, scheme.surfaceContainerHighest),
            (scheme.onSurfaceVariant, scheme.surfaceContainerHighest),
            (scheme.onPrimary, scheme.primary),
            (scheme.onPrimaryContainer, scheme.primaryContainer),
            (scheme.onSecondaryContainer, scheme.secondaryContainer),
            (scheme.onError, scheme.error),
          ]) {
            expect(
              _contrast(pair.$1, pair.$2),
              greaterThanOrEqualTo(4.49),
              reason: reason,
            );
          }
          final button = theme.filledButtonTheme.style!;
          expect(
            _contrast(
              button.foregroundColor!.resolve({})!,
              button.backgroundColor!.resolve({})!,
            ),
            greaterThanOrEqualTo(4.49),
            reason: reason,
          );
          final idle = theme.inputDecorationTheme.enabledBorder!.borderSide;
          final segment = theme.segmentedButtonTheme.style!;
          expect(
            _contrast(
              segment.foregroundColor!.resolve({WidgetState.selected})!,
              segment.backgroundColor!.resolve({WidgetState.selected})!,
            ),
            greaterThanOrEqualTo(4.49),
            reason: '$reason selected control',
          );
          final focused = theme.inputDecorationTheme.focusedBorder!.borderSide;
          expect(idle.style, BorderStyle.solid, reason: reason);
          expect(focused.width, greaterThan(idle.width), reason: reason);
          expect(focused.color, isNot(idle.color), reason: reason);
          expect(
            (theme.cardTheme.shape! as RoundedRectangleBorder).side.style,
            BorderStyle.solid,
            reason: reason,
          );
        }
      }
      expect(variants, 44);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'compact settings edit only active mode at 320dp with large font in ${brightness.name}',
      (tester) async {
        tester.view.physicalSize = const Size(320, 740);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final controller = ThemeController(MockDatabaseService());
        await controller.init();
        await controller.setThemeMode(
          brightness == Brightness.light ? ThemeMode.light : ThemeMode.dark,
        );
        for (final variant in Brightness.values) {
          await controller.updateAppearance(
            variant,
            controller.appearanceFor(variant).copyWith(fontSize: 18),
          );
        }
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: controller,
            child: Builder(
              builder: (context) => MaterialApp(
                theme: buildAppTheme(
                  context.watch<ThemeController>(),
                  Brightness.light,
                ),
                darkTheme: buildAppTheme(
                  context.watch<ThemeController>(),
                  Brightness.dark,
                ),
                themeMode: controller.themeMode,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: const TextScaler.linear(1.2)),
                  child: child!,
                ),
                home: const ThemeSettingsScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final variant = brightness.name;
        final other = brightness == Brightness.light ? 'dark' : 'light';
        expect(tester.takeException(), isNull);
        expect(find.byKey(ValueKey('appearance-$other')), findsNothing);
        expect(find.text('00:25:00'), findsNothing);
        expect(find.text('练习图片'), findsNothing);
        expect(find.byKey(ValueKey('contrast-$variant')), findsOneWidget);
        expect(find.text('高级设置'), findsNothing);
        final picker = find.byKey(ValueKey('choose-preset-$variant'));
        await tester.ensureVisible(picker);
        await tester.tap(picker);
        await tester.pumpAndSettle();
        final catppuccin = find.byKey(ValueKey('preset-$variant-catppuccin'));
        await tester.ensureVisible(catppuccin);
        await tester.tap(catppuccin);
        await tester.pumpAndSettle();
        expect(controller.appearanceFor(brightness).presetId, 'catppuccin');
        final contrast = find.byKey(ValueKey('contrast-$variant'));
        await tester.ensureVisible(contrast);
        await tester.pumpAndSettle();
        await tester.drag(contrast, const Offset(30, 0));
        await tester.pumpAndSettle();
        expect(
          controller.appearanceFor(brightness).contrast,
          isNot(brightness == Brightness.light ? 45 : 60),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      },
    );

    for (final fontSize in [14.0, 18.0]) {
      testWidgets(
        'home renders with new components at 320dp in ${brightness.name} font $fontSize',
        (tester) async {
          tester.view.physicalSize = const Size(320, 740);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final database = MockDatabaseService();
          final theme = ThemeController(database);
          final practice = PracticeController(database);
          await theme.init();
          await theme.updateAppearance(
            brightness,
            theme.appearanceFor(brightness).copyWith(fontSize: fontSize),
          );
          await practice.init();
          final boundary = GlobalKey();
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider.value(value: theme),
                ChangeNotifierProvider.value(value: practice),
              ],
              child: MaterialApp(
                theme: buildAppTheme(theme, brightness),
                home: RepaintBoundary(
                  key: boundary,
                  child: Scaffold(
                    appBar: AppBar(title: const Text('练琴乐时')),
                    body: const HomeScreen(),
                    bottomNavigationBar: NavigationBar(
                      destinations: const [
                        NavigationDestination(
                          icon: Icon(Icons.home_outlined),
                          label: '首页',
                        ),
                        NavigationDestination(
                          icon: Icon(Icons.music_note_outlined),
                          label: '节拍',
                        ),
                        NavigationDestination(
                          icon: Icon(Icons.library_music_outlined),
                          label: '乐谱',
                        ),
                        NavigationDestination(
                          icon: Icon(Icons.show_chart),
                          label: '听音',
                        ),
                      ],
                    ),
                  ),
                ),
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
          expect(find.text('开始练习'), findsOneWidget);
          await _savePreview(
            tester,
            boundary,
            'home-${brightness.name}${fontSize == 14 ? '' : '-large'}',
          );
          final error = tester.takeException();
          if (error is FlutterError) {
            for (final diagnostic in error.diagnostics) {
              debugPrint(diagnostic.toStringDeep());
            }
          }
          expect(error, isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          practice.dispose();
          theme.dispose();
        },
      );
    }
  }

  testWidgets('appearance settings preview exports PNGs when requested', (
    tester,
  ) async {
    if (!const bool.fromEnvironment('UPDATE_THEME_PREVIEWS')) return;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = ThemeController(MockDatabaseService());
    await controller.init();
    for (final brightness in Brightness.values) {
      await controller.setThemeMode(
        brightness == Brightness.light ? ThemeMode.light : ThemeMode.dark,
      );
      final boundary = GlobalKey();
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: controller,
          child: MaterialApp(
            theme: buildAppTheme(controller, brightness),
            home: RepaintBoundary(
              key: boundary,
              child: const ThemeSettingsScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _savePreview(tester, boundary, 'settings-${brightness.name}');
      await tester.pumpWidget(const SizedBox.shrink());
    }
    controller.dispose();
  });
}
