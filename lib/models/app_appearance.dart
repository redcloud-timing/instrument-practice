import 'package:flutter/material.dart';

/// A light or dark appearance, independently editable like Codex.
@immutable
class AppAppearance {
  const AppAppearance({
    required this.presetId,
    required this.accent,
    required this.background,
    required this.foreground,
    this.contrast = 45,
    this.uiFont = 'system',
    this.fontSize = 14,
  });

  final String presetId;
  final Color accent;
  final Color background;
  final Color foreground;
  final int contrast;
  final String uiFont;
  final double fontSize;

  AppAppearance copyWith({
    String? presetId,
    Color? accent,
    Color? background,
    Color? foreground,
    int? contrast,
    String? uiFont,
    double? fontSize,
  }) => AppAppearance(
    presetId: presetId ?? this.presetId,
    accent: accent ?? this.accent,
    background: background ?? this.background,
    foreground: foreground ?? this.foreground,
    contrast: contrast ?? this.contrast,
    uiFont: uiFont ?? this.uiFont,
    fontSize: fontSize ?? this.fontSize,
  );

  Map<String, dynamic> toJson() => {
    'presetId': presetId,
    'accent': colorHex(accent),
    'background': colorHex(background),
    'foreground': colorHex(foreground),
    'contrast': contrast,
    'uiFont': uiFont,
    'fontSize': fontSize,
  };

  static AppAppearance fromJson(Map<String, dynamic> json) {
    final contrast = json['contrast'];
    final size = json['fontSize'] ?? 14;
    final font = json['uiFont'] ?? 'system';
    if (json['presetId'] is! String ||
        contrast is! int ||
        contrast < 0 ||
        contrast > 100 ||
        size is! num ||
        !size.isFinite ||
        size < 12 ||
        size > 18 ||
        !['system', 'sans-serif', 'serif', 'monospace'].contains(font)) {
      throw const FormatException('主题配置无效');
    }
    Color read(String key) =>
        parseColor(json[key]) ??
        (throw const FormatException('颜色格式应为 #RRGGBB'));
    return AppAppearance(
      presetId: json['presetId'] as String,
      accent: read('accent'),
      background: read('background'),
      foreground: read('foreground'),
      contrast: contrast,
      uiFont: font as String,
      fontSize: size.toDouble(),
    );
  }

  static Color? parseColor(Object? value) {
    if (value is! String) return null;
    final hex = value.trim();
    if (!RegExp(r'^#?[0-9a-fA-F]{6}$').hasMatch(hex)) return null;
    return Color(0xFF000000 | int.parse(hex.replaceFirst('#', ''), radix: 16));
  }

  static String colorHex(Color color) =>
      '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

class AppThemePreset {
  const AppThemePreset({
    required this.id,
    required this.name,
    this.light,
    this.dark,
  });
  final String id;
  final String name;
  final AppAppearance? light;
  final AppAppearance? dark;

  AppAppearance? forBrightness(Brightness brightness) =>
      brightness == Brightness.light ? light : dark;
}
