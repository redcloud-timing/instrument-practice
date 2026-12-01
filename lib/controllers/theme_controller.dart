import 'dart:convert';
import 'package:flutter/material.dart';
import '../models/app_appearance.dart';
import '../services/database_service.dart';
import '../theme/theme_presets.dart';
import '../utils/app_constants.dart';

enum PracticeImageRevealStyle { gentle, balanced, vivid }

class PracticeImageRevealProfile {
  const PracticeImageRevealProfile({
    required this.label,
    required this.description,
    required this.minOpacity,
    required this.maxBlur,
    required this.maxFogOpacity,
  });

  final String label;
  final String description;
  final double minOpacity;
  final double maxBlur;
  final double maxFogOpacity;
}

extension PracticeImageRevealStyleInfo on PracticeImageRevealStyle {
  PracticeImageRevealProfile get profile {
    return switch (this) {
      PracticeImageRevealStyle.gentle => const PracticeImageRevealProfile(
        label: '淡雅',
        description: '雾气更重，变化最柔和',
        minOpacity: 0.14,
        maxBlur: 12,
        maxFogOpacity: 0.68,
      ),
      PracticeImageRevealStyle.balanced => const PracticeImageRevealProfile(
        label: '标准',
        description: '清晰度和显现速度均衡',
        minOpacity: 0.22,
        maxBlur: 8,
        maxFogOpacity: 0.56,
      ),
      PracticeImageRevealStyle.vivid => const PracticeImageRevealProfile(
        label: '鲜明',
        description: '图片更早显色，练习反馈更直接',
        minOpacity: 0.30,
        maxBlur: 5,
        maxFogOpacity: 0.42,
      ),
    };
  }
}

/// Independent light/dark appearances, persisted in a single versioned setting.
class ThemeController extends ChangeNotifier {
  ThemeController(this._databaseService);
  static const defaultPresetId = 'everforest';
  static const _settingsVersion = 2;
  final DatabaseService _databaseService;
  AppAppearance _light = AppThemePresets.byId(defaultPresetId).light!;
  AppAppearance _dark = AppThemePresets.byId(defaultPresetId).dark!;
  ThemeMode _themeMode = ThemeMode.system;
  PracticeImageRevealStyle _imageRevealStyle =
      PracticeImageRevealStyle.balanced;
  bool _isLoading = true;
  Future<void> _writes = Future<void>.value();

  ThemeMode get themeMode => _themeMode;
  bool get isLoading => _isLoading;
  PracticeImageRevealStyle get imageRevealStyle => _imageRevealStyle;
  PracticeImageRevealProfile get imageRevealProfile =>
      _imageRevealStyle.profile;
  AppAppearance appearanceFor(Brightness brightness) =>
      brightness == Brightness.light ? _light : _dark;

  Future<void> init() async {
    // Retain existing mode/image preferences. Retire ambience palettes in
    // favour of Everforest defaults without deleting legacy settings or data.
    final values = await Future.wait([
      _databaseService.getSetting(AppConstants.appearanceSettingsKey),
      _databaseService.getSetting(AppConstants.themeModeKey),
      _databaseService.getSetting(AppConstants.imageRevealStyleKey),
    ]);
    _themeMode = _modeFromName(values[1]) ?? ThemeMode.system;
    for (final style in PracticeImageRevealStyle.values) {
      if (style.name == values[2]) _imageRevealStyle = style;
    }
    var upgrade = false;
    if (values[0] != null) {
      try {
        final data = jsonDecode(values[0]!) as Map<String, dynamic>;
        if (data['version'] == 1 || data['version'] == _settingsVersion) {
          for (final brightness in Brightness.values) {
            try {
              _assign(
                brightness,
                AppAppearance.fromJson(
                  data[brightness.name] as Map<String, dynamic>,
                ),
              );
            } on Object catch (error) {
              debugPrint('Invalid saved appearance: $error');
            }
          }
          _themeMode = _modeFromName(data['mode']) ?? _themeMode;
          if (data['version'] == 1) {
            // Replace only the previous untouched factory appearance. Keep
            // custom colors, fonts and deliberate settings made by the user.
            for (final brightness in Brightness.values) {
              final previousDefault = AppThemePresets.byId(
                'codex',
              ).forBrightness(brightness)!;
              if (jsonEncode(appearanceFor(brightness).toJson()) ==
                  jsonEncode(previousDefault.toJson())) {
                _assign(
                  brightness,
                  AppThemePresets.byId(
                    defaultPresetId,
                  ).forBrightness(brightness)!,
                );
              }
            }
            upgrade = true;
          }
        }
      } on Object catch (error) {
        debugPrint('Invalid saved appearance: $error');
      }
    }
    _isLoading = false;
    notifyListeners();
    if (upgrade) await _persist();
  }

  void _assign(Brightness brightness, AppAppearance value) {
    if (brightness == Brightness.light) {
      _light = value;
    } else {
      _dark = value;
    }
  }

  Future<void> updateAppearance(Brightness brightness, AppAppearance value) {
    _assign(brightness, AppAppearance.fromJson(value.toJson()));
    return _persist();
  }

  Future<void> applyPreset(Brightness brightness, String id) {
    if (!AppThemePresets.all.any((preset) => preset.id == id)) {
      throw const FormatException('未找到该主题');
    }
    final preset = AppThemePresets.byId(id).forBrightness(brightness);
    if (preset == null) throw const FormatException('该主题不支持此显示模式');
    final previous = appearanceFor(brightness);
    return updateAppearance(
      brightness,
      preset.copyWith(uiFont: previous.uiFont, fontSize: previous.fontSize),
    );
  }

  Future<void> setThemeMode(ThemeMode mode) {
    _themeMode = mode;
    return _persist();
  }

  Future<void> setImageRevealStyle(PracticeImageRevealStyle style) {
    _imageRevealStyle = style;
    return _persist();
  }

  Future<void> resetThemeDesign() {
    _light = AppThemePresets.byId(defaultPresetId).light!;
    _dark = AppThemePresets.byId(defaultPresetId).dark!;
    _themeMode = ThemeMode.system;
    return _persist();
  }

  Future<void> _persist() {
    final snapshot = jsonEncode({
      'version': _settingsVersion,
      'mode': _themeMode.name,
      'light': _light.toJson(),
      'dark': _dark.toJson(),
    });
    final mode = _themeMode.name;
    final reveal = _imageRevealStyle.name;
    notifyListeners();
    // Snapshot and serialize writes to prevent rapid slider edits being
    // overwritten by an older asynchronous database operation.
    final write = _writes.then((_) async {
      await _databaseService.setSetting(
        AppConstants.appearanceSettingsKey,
        snapshot,
      );
      await _databaseService.setSetting(AppConstants.themeModeKey, mode);
      await _databaseService.setSetting(
        AppConstants.imageRevealStyleKey,
        reveal,
      );
    });
    _writes = write.catchError((Object error, StackTrace stack) {
      debugPrint('Appearance save failed: $error');
    });
    return write;
  }

  static const sharePrefix = 'codex-theme-v1:';
  String exportTheme(Brightness brightness) {
    final v = appearanceFor(brightness);
    return '$sharePrefix${jsonEncode({
      'codeThemeId': v.presetId == 'custom' ? 'codex' : v.presetId,
      'variant': brightness.name,
      'theme': {
        'accent': AppAppearance.colorHex(v.accent),
        'accentSource': 'custom',
        'surface': AppAppearance.colorHex(v.background),
        'ink': AppAppearance.colorHex(v.foreground),
        'contrast': v.contrast,
        'fonts': {'code': null, 'ui': v.uiFont == 'system' ? null : v.uiFont},
        'opaqueWindows': true,
        'semanticColors': {'diffAdded': '#40C977', 'diffRemoved': '#FA423E', 'skill': '#AD7BF9'},
      },
    })}';
  }

  Future<void> importTheme(Brightness brightness, String text) {
    if (text.length > 65536) {
      throw const FormatException('主题内容过长');
    }
    final input = text.trim();
    if (!input.startsWith(sharePrefix)) {
      throw const FormatException('请粘贴以 codex-theme-v1: 开头的主题');
    }
    try {
      var body = input.substring(sharePrefix.length);
      if (!body.startsWith('{')) body = Uri.decodeComponent(body);
      final data = jsonDecode(body) as Map<String, dynamic>;
      if (data['variant'] != brightness.name) {
        throw const FormatException('主题深浅模式不匹配，请在对应分组导入');
      }
      final theme = data['theme'] as Map<String, dynamic>;
      final contrast = theme['contrast'];
      if (contrast is! int || contrast < 0 || contrast > 100) {
        throw const FormatException('对比度应为 0–100 的整数');
      }
      Color color(String key) =>
          AppAppearance.parseColor(theme[key]) ??
          (throw const FormatException('主题颜色格式无效'));
      final id = data['codeThemeId'];
      if (id is! String) throw const FormatException('缺少主题名称');
      final known = AppThemePresets.all.where((p) => p.id == id);
      final font = (theme['fonts'] as Map<String, dynamic>?)?['ui'];
      final previous = appearanceFor(brightness);
      final value = AppAppearance(
        presetId: known.isEmpty || known.first.forBrightness(brightness) == null
            ? 'custom'
            : id,
        accent: color('accent'),
        background: color('surface'),
        foreground: color('ink'),
        contrast: contrast,
        uiFont: ['sans-serif', 'serif', 'monospace'].contains(font)
            ? font as String
            : 'system',
        fontSize: previous.fontSize,
      );
      return updateAppearance(brightness, value);
    } on FormatException {
      rethrow;
    } on Object {
      throw const FormatException('主题内容无效，请复制完整的主题代码');
    }
  }
}

ThemeMode? _modeFromName(Object? value) {
  for (final mode in ThemeMode.values) {
    if (mode.name == value) return mode;
  }
  return null;
}
