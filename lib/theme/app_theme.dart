import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../controllers/theme_controller.dart';
import '../models/app_appearance.dart';

ThemeData buildAppTheme(ThemeController controller, Brightness brightness) =>
    buildAppearanceTheme(controller.appearanceFor(brightness), brightness);

/// The same component language is shared by every appearance preset.
/// Surfaces and borders follow the foreground, never a generated seed palette.
ThemeData buildAppearanceTheme(
  AppAppearance appearance,
  Brightness brightness,
) {
  final background = appearance.background;
  var ink = readableColor(appearance.foreground, background);
  final strength = appearance.contrast.clamp(0, 100) / 100;
  Color layer(double amount) => Color.lerp(background, ink, amount)!;
  final panel = layer(0.018 + strength * 0.022);
  final elevated = layer(0.035 + strength * 0.035);
  final selected = layer(0.06 + strength * 0.07);
  ink = readableColor(ink, selected);
  final border = layer(0.065 + strength * 0.13);
  final strongBorder = layer(0.28 + strength * 0.20);
  final secondaryInk = readableColor(layer(0.61 + strength * 0.10), selected);
  final accent = readableColor(
    readableColor(appearance.accent, background),
    selected,
  );
  final accentPanel = Color.lerp(background, appearance.accent, 0.12)!;
  final accentPanelInk = readableColor(appearance.accent, accentPanel);
  final error = readableColor(const Color(0xFFE5484D), selected);
  final errorPanel = Color.lerp(background, error, 0.12)!;
  final inverse = ink;
  final inverseInk = readableColor(background, inverse);
  final scheme = ColorScheme(
    brightness: brightness,
    primary: accent,
    onPrimary: _onColor(accent),
    primaryContainer: accentPanel,
    onPrimaryContainer: accentPanelInk,
    secondary: accent,
    onSecondary: _onColor(accent),
    secondaryContainer: selected,
    onSecondaryContainer: readableColor(ink, selected),
    tertiary: secondaryInk,
    onTertiary: _onColor(secondaryInk),
    tertiaryContainer: elevated,
    onTertiaryContainer: readableColor(ink, elevated),
    error: error,
    onError: _onColor(error),
    errorContainer: errorPanel,
    onErrorContainer: readableColor(error, errorPanel),
    surface: background,
    onSurface: ink,
    onSurfaceVariant: secondaryInk,
    outline: strongBorder,
    outlineVariant: border,
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: inverse,
    onInverseSurface: inverseInk,
    inversePrimary: readableColor(appearance.accent, inverse),
    surfaceTint: Colors.transparent,
    surfaceDim: selected,
    surfaceBright: background,
    surfaceContainerLowest: background,
    surfaceContainerLow: panel,
    surfaceContainer: panel,
    surfaceContainerHigh: elevated,
    surfaceContainerHighest: selected,
  );
  final family = switch (appearance.uiFont) {
    'serif' => 'serif',
    'monospace' => 'monospace',
    'sans-serif' => 'sans-serif',
    _ => null,
  };
  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    canvasColor: background,
    fontFamily: family,
    fontFamilyFallback: const ['Noto Sans CJK SC', 'sans-serif'],
    visualDensity: VisualDensity.standard,
    splashFactory: InkRipple.splashFactory,
  );
  final fontScale = appearance.fontSize / 14;
  TextStyle scaleText(TextStyle? style, double fallbackSize) =>
      (style ?? const TextStyle()).copyWith(
        color: ink,
        fontSize: (style?.fontSize ?? fallbackSize) * fontScale,
      );
  // Some Flutter typography roles intentionally have an unspecified fontSize.
  // Complete each role before scaling rather than applying a factor to null.
  final typography = base.textTheme;
  final text = TextTheme(
    displayLarge: scaleText(typography.displayLarge, 57),
    displayMedium: scaleText(typography.displayMedium, 45),
    displaySmall: scaleText(typography.displaySmall, 36),
    headlineLarge: scaleText(typography.headlineLarge, 32),
    headlineMedium: scaleText(typography.headlineMedium, 28),
    headlineSmall: scaleText(typography.headlineSmall, 24),
    titleLarge: scaleText(typography.titleLarge, 20).copyWith(
      fontSize: 20 * fontScale,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
    ),
    titleMedium: scaleText(typography.titleMedium, 16).copyWith(
      fontSize: 16 * fontScale,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
    ),
    titleSmall: scaleText(typography.titleSmall, 14).copyWith(
      fontSize: appearance.fontSize,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
    ),
    bodyLarge: scaleText(typography.bodyLarge, 16),
    bodyMedium: scaleText(typography.bodyMedium, 14),
    bodySmall: scaleText(typography.bodySmall, 12),
    labelLarge: scaleText(typography.labelLarge, 14),
    labelMedium: scaleText(typography.labelMedium, 12),
    labelSmall: scaleText(typography.labelSmall, 11),
  );
  final rounded = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(10),
  );
  final outlined = rounded.copyWith(side: BorderSide(color: border));
  final disabledInk = layer(0.36);
  final buttonText = text.labelLarge?.copyWith(
    fontWeight: FontWeight.w500,
    letterSpacing: 0,
  );
  WidgetStateProperty<Color?> stateColor(Color enabled, Color disabled) =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled) ? disabled : enabled,
      );
  final ghostBackground = WidgetStateProperty.resolveWith<Color?>((states) {
    if (states.contains(WidgetState.disabled)) return Colors.transparent;
    if (states.contains(WidgetState.pressed) ||
        states.contains(WidgetState.selected)) {
      return selected;
    }
    if (states.contains(WidgetState.hovered) ||
        states.contains(WidgetState.focused)) {
      return elevated;
    }
    return Colors.transparent;
  });
  final focusSide = WidgetStateProperty.resolveWith<BorderSide?>((states) {
    if (states.contains(WidgetState.disabled)) {
      return BorderSide(color: border.withValues(alpha: 0.5));
    }
    return BorderSide(
      color: states.contains(WidgetState.focused) ? accent : border,
      width: states.contains(WidgetState.focused) ? 1.5 : 1,
    );
  });
  final mainButton = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(48, 42)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    ),
    shape: WidgetStatePropertyAll(rounded),
    elevation: const WidgetStatePropertyAll(0),
    shadowColor: const WidgetStatePropertyAll(Colors.transparent),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return selected;
      final amount = states.contains(WidgetState.pressed)
          ? 0.12
          : states.contains(WidgetState.hovered) ||
                states.contains(WidgetState.focused)
          ? 0.06
          : 0.0;
      return readableColor(Color.lerp(ink, background, amount)!, background);
    }),
    foregroundColor: stateColor(background, disabledInk),
    iconColor: stateColor(background, disabledInk),
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    side: WidgetStateProperty.resolveWith(
      (states) =>
          !states.contains(WidgetState.disabled) &&
              states.contains(WidgetState.focused)
          ? BorderSide(color: accent, width: 1.5)
          : BorderSide.none,
    ),
    textStyle: WidgetStatePropertyAll(buttonText),
    animationDuration: const Duration(milliseconds: 140),
  );
  final secondaryButton = mainButton.copyWith(
    backgroundColor: ghostBackground,
    foregroundColor: stateColor(ink, disabledInk),
    iconColor: stateColor(ink, disabledInk),
    side: focusSide,
  );
  return base.copyWith(
    textTheme: text,
    disabledColor: disabledInk,
    dividerColor: border,
    focusColor: accent.withValues(alpha: 0.13),
    hoverColor: ink.withValues(alpha: 0.045),
    highlightColor: ink.withValues(alpha: 0.06),
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      foregroundColor: ink,
      centerTitle: true,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: text.titleLarge,
      iconTheme: IconThemeData(color: ink, size: 22),
      systemOverlayStyle: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: background.computeLuminance() > 0.5
            ? Brightness.dark
            : Brightness.light,
        systemNavigationBarColor: background,
        systemNavigationBarIconBrightness: background.computeLuminance() > 0.5
            ? Brightness.dark
            : Brightness.light,
      ),
    ),
    cardTheme: CardThemeData(
      margin: EdgeInsets.zero,
      color: panel,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: outlined,
      clipBehavior: Clip.antiAlias,
    ),
    filledButtonTheme: FilledButtonThemeData(style: mainButton),
    elevatedButtonTheme: ElevatedButtonThemeData(style: mainButton),
    outlinedButtonTheme: OutlinedButtonThemeData(style: secondaryButton),
    textButtonTheme: TextButtonThemeData(
      style: secondaryButton.copyWith(
        side: const WidgetStatePropertyAll(BorderSide.none),
        minimumSize: const WidgetStatePropertyAll(Size(40, 40)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        ),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
        iconSize: const WidgetStatePropertyAll(22),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? disabledInk
              : states.contains(WidgetState.selected)
              ? ink
              : secondaryInk,
        ),
        backgroundColor: ghostBackground,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(rounded),
        side: WidgetStateProperty.resolveWith(
          (states) =>
              !states.contains(WidgetState.disabled) &&
                  states.contains(WidgetState.focused)
              ? BorderSide(color: accent)
              : BorderSide.none,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: background,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      hintStyle: text.bodyMedium?.copyWith(color: secondaryInk),
      labelStyle: text.bodyMedium?.copyWith(color: secondaryInk),
      prefixIconColor: secondaryInk,
      suffixIconColor: secondaryInk,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: border),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: border.withValues(alpha: 0.5)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: accent, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: error, width: 1.5),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: background,
      surfaceTintColor: Colors.transparent,
      height: 68,
      elevation: 0,
      indicatorColor: accentPanel,
      indicatorShape: rounded,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => text.labelSmall?.copyWith(
          color: states.contains(WidgetState.selected) ? accent : secondaryInk,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w600
              : FontWeight.w400,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 22,
          color: states.contains(WidgetState.selected) ? accent : secondaryInk,
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: elevated,
      elevation: 4,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.black.withValues(alpha: 0.12),
      shape: outlined,
      textStyle: text.bodyMedium,
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(elevated),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(outlined),
        elevation: const WidgetStatePropertyAll(4),
        shadowColor: WidgetStatePropertyAll(
          Colors.black.withValues(alpha: 0.12),
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: elevated,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: border),
      ),
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: elevated,
      modalBackgroundColor: elevated,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      modalElevation: 0,
      dragHandleColor: strongBorder,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: background,
      selectedColor: accentPanel,
      secondarySelectedColor: accentPanel,
      disabledColor: panel,
      side: BorderSide(color: border),
      shape: rounded,
      labelStyle: text.labelLarge?.copyWith(color: ink),
      secondaryLabelStyle: text.labelLarge?.copyWith(color: accentPanelInk),
      checkmarkColor: accentPanelInk,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      showCheckmark: false,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(rounded),
        side: focusSide,
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? disabledInk
              : states.contains(WidgetState.selected)
              ? accentPanelInk
              : ink,
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? panel
              : states.contains(WidgetState.selected)
              ? accentPanel
              : states.contains(WidgetState.pressed)
              ? selected
              : states.contains(WidgetState.hovered) ||
                    states.contains(WidgetState.focused)
              ? elevated
              : background,
        ),
        textStyle: WidgetStatePropertyAll(
          text.labelMedium?.copyWith(fontWeight: FontWeight.w500),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        ),
        minimumSize: const WidgetStatePropertyAll(Size(40, 40)),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 4,
      activeTrackColor: accent,
      inactiveTrackColor: selected,
      thumbColor: accent,
      disabledThumbColor: disabledInk,
      disabledActiveTrackColor: border,
      disabledInactiveTrackColor: selected,
      overlayColor: accent.withValues(alpha: 0.12),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
      valueIndicatorColor: ink,
      valueIndicatorTextStyle: text.labelSmall?.copyWith(color: background),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? disabledInk
            : states.contains(WidgetState.selected)
            ? _onColor(accent)
            : secondaryInk,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? selected
            : states.contains(WidgetState.selected)
            ? accent
            : selected,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? border
            : states.contains(WidgetState.selected)
            ? Colors.transparent
            : strongBorder,
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      side: BorderSide(color: strongBorder, width: 1.3),
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? states.contains(WidgetState.selected)
                  ? disabledInk
                  : Colors.transparent
            : states.contains(WidgetState.selected)
            ? accent
            : Colors.transparent,
      ),
      checkColor: WidgetStateProperty.resolveWith(
        (states) => _onColor(
          states.contains(WidgetState.disabled) ? disabledInk : accent,
        ),
      ),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? disabledInk
            : states.contains(WidgetState.selected)
            ? accent
            : secondaryInk,
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: secondaryInk,
      textColor: ink,
      selectedColor: accentPanelInk,
      selectedTileColor: accentPanel,
      shape: rounded,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: accent,
      selectionColor: appearance.accent.withValues(alpha: 0.24),
      selectionHandleColor: accent,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: inverse,
      contentTextStyle: text.bodyMedium?.copyWith(color: inverseInk),
      actionTextColor: readableColor(appearance.accent, inverse),
      behavior: SnackBarBehavior.floating,
      shape: rounded,
      elevation: 0,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: inverse,
        borderRadius: BorderRadius.circular(6),
      ),
      textStyle: text.bodySmall?.copyWith(color: inverseInk),
    ),
    dividerTheme: DividerThemeData(color: border, thickness: 1, space: 1),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: accent,
      linearTrackColor: selected,
    ),
  );
}

/// Preserve the chosen hue whenever it already meets normal-text contrast.
/// Low-contrast imported colors are adjusted for rendered labels and controls;
/// the saved appearance keeps the user's original colors.
Color readableColor(Color desired, Color background, {double minimum = 4.5}) {
  if (_contrast(desired, background) >= minimum) return desired;
  final target = _onColor(background);
  var low = 0.0;
  var high = 1.0;
  for (var step = 0; step < 16; step++) {
    final middle = (low + high) / 2;
    if (_contrast(Color.lerp(desired, target, middle)!, background) >=
        minimum) {
      high = middle;
    } else {
      low = middle;
    }
  }
  return Color.lerp(desired, target, high)!;
}

Color _onColor(Color background) =>
    _contrast(Colors.white, background) >= _contrast(Colors.black, background)
    ? Colors.white
    : Colors.black;

double _contrast(Color a, Color b) {
  final x = a.computeLuminance();
  final y = b.computeLuminance();
  return (x > y ? x + 0.05 : y + 0.05) / (x > y ? y + 0.05 : x + 0.05);
}
