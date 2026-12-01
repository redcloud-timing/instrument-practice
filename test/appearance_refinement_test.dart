import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:flute_practice/controllers/theme_controller.dart';
import 'package:flute_practice/screens/theme_settings_screen.dart';
import 'package:flute_practice/theme/app_theme.dart';
import 'package:flute_practice/theme/theme_presets.dart';
import 'package:flute_practice/utils/app_constants.dart';

import 'mocks/mock_database_service.dart';

void main() {
  test(
    'upgrade factory Codex defaults once while retaining mode and picture settings',
    () async {
      final database = MockDatabaseService();
      await database.setSetting(AppConstants.imageRevealStyleKey, 'vivid');
      await database.setSetting(
        AppConstants.appearanceSettingsKey,
        jsonEncode({
          'version': 1,
          'mode': 'dark',
          'light': AppThemePresets.byId('codex').light!.toJson(),
          'dark': AppThemePresets.byId('codex').dark!.toJson(),
        }),
      );
      final controller = ThemeController(database);
      await controller.init();
      expect(controller.appearanceFor(Brightness.light).presetId, 'everforest');
      expect(controller.appearanceFor(Brightness.dark).presetId, 'everforest');
      expect(controller.themeMode, ThemeMode.dark);
      expect(controller.imageRevealStyle, PracticeImageRevealStyle.vivid);
      expect(
        jsonDecode(
          (await database.getSetting(AppConstants.appearanceSettingsKey))!,
        )['version'],
        2,
      );
      // A deliberate later choice of Codex must survive subsequent launches.
      await controller.applyPreset(Brightness.light, 'codex');
      final reopened = ThemeController(database);
      await reopened.init();
      expect(reopened.appearanceFor(Brightness.light).presetId, 'codex');
      controller.dispose();
      reopened.dispose();
    },
  );

  test(
    'upgrade preserves customized colors, fonts and contrast in both modes',
    () async {
      final database = MockDatabaseService();
      final light = AppThemePresets.byId(
        'codex',
      ).light!.copyWith(uiFont: 'serif', fontSize: 17);
      final dark = AppThemePresets.byId('dracula').dark!.copyWith(contrast: 77);
      await database.setSetting(
        AppConstants.appearanceSettingsKey,
        jsonEncode({
          'version': 1,
          'mode': 'system',
          'light': light.toJson(),
          'dark': dark.toJson(),
        }),
      );
      final controller = ThemeController(database);
      await controller.init();
      expect(
        controller.appearanceFor(Brightness.light).toJson(),
        light.toJson(),
      );
      expect(controller.appearanceFor(Brightness.dark).toJson(), dark.toJson());
      controller.dispose();
    },
  );

  testWidgets(
    'single settings panel follows system brightness without changing saved choices',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final controller = ThemeController(MockDatabaseService());
      await controller.init();
      await controller.applyPreset(Brightness.dark, 'dracula');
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
              home: const ThemeSettingsScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('appearance-light')), findsOneWidget);
      expect(find.byKey(const ValueKey('appearance-dark')), findsNothing);
      expect(find.text('00:25:00'), findsNothing);
      expect(find.byKey(const ValueKey('contrast-light')), findsOneWidget);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('appearance-dark')), findsOneWidget);
      expect(find.byKey(const ValueKey('appearance-light')), findsNothing);
      expect(find.text('Dracula'), findsOneWidget);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await tester.pumpAndSettle();
      expect(find.text('Everforest'), findsOneWidget);
      expect(controller.appearanceFor(Brightness.dark).presetId, 'dracula');
      expect(controller.themeMode, ThemeMode.system);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );
}
