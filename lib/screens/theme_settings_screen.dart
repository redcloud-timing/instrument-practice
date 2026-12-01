import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../controllers/theme_controller.dart';
import '../models/app_appearance.dart';
import '../theme/theme_presets.dart';

class ThemeSettingsScreen extends StatelessWidget {
  const ThemeSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<ThemeController>();
    final brightness = switch (controller.themeMode) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system => MediaQuery.platformBrightnessOf(context),
    };
    return Scaffold(
      appBar: AppBar(
        title: const Text('外观'),
        actions: [
          IconButton(
            tooltip: '恢复默认',
            onPressed: controller.resetThemeDesign,
            icon: const Icon(Icons.restart_alt, size: 21),
          ),
        ],
      ),
      body: controller.isLoading
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                children: [
                  _AppearanceRow(
                    title: '颜色模式',
                    alwaysStacked: true,
                    control: SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<ThemeMode>(
                        key: const ValueKey('appearance-mode'),
                        showSelectedIcon: false,
                        selected: {controller.themeMode},
                        segments: const [
                          ButtonSegment(
                            value: ThemeMode.system,
                            icon: Icon(
                              Icons.brightness_auto_outlined,
                              size: 17,
                            ),
                            label: Text('系统'),
                          ),
                          ButtonSegment(
                            value: ThemeMode.light,
                            icon: Icon(Icons.light_mode_outlined, size: 17),
                            label: Text('浅色'),
                          ),
                          ButtonSegment(
                            value: ThemeMode.dark,
                            icon: Icon(Icons.dark_mode_outlined, size: 17),
                            label: Text('深色'),
                          ),
                        ],
                        onSelectionChanged: (values) =>
                            controller.setThemeMode(values.first),
                      ),
                    ),
                  ),
                  _AppearanceSection(
                    brightness: brightness,
                    appearance: controller.appearanceFor(brightness),
                    controller: controller,
                  ),
                ],
              ),
            ),
    );
  }
}

class _AppearanceSection extends StatelessWidget {
  const _AppearanceSection({
    required this.brightness,
    required this.appearance,
    required this.controller,
  });
  final Brightness brightness;
  final AppAppearance appearance;
  final ThemeController controller;
  bool get isLight => brightness == Brightness.light;
  String get label => isLight ? '浅色主题' : '深色主题';
  String get variant => brightness.name;

  Future<void> _copyTheme(BuildContext context) async {
    try {
      await Clipboard.setData(
        ClipboardData(text: controller.exportTheme(brightness)),
      );
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已复制$label')));
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('复制失败，请重试')));
    }
  }

  Future<void> _importTheme(BuildContext context) async {
    var initial = '';
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (text.startsWith('codex-theme-v1:')) initial = text;
    } catch (_) {
      // Manual paste remains available if the platform denies clipboard reads.
    }
    if (!context.mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _ThemeTextEditor(
          title: '导入$label',
          initialText: initial,
          hint: 'codex-theme-v1:…',
          description: '粘贴从 Codex 或本应用复制的${isLight ? '浅色' : '深色'}主题。',
          multiline: true,
          onApply: (text) => controller.importTheme(brightness, text),
        ),
      ),
    );
  }

  Future<void> _editColor(
    BuildContext context,
    String title,
    Color color,
    AppAppearance Function(AppAppearance current, Color color) update,
  ) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _ThemeTextEditor(
          title: '$label · $title',
          initialText: AppAppearance.colorHex(color),
          hint: '#RRGGBB',
          description: '输入六位十六进制颜色，例如 #339CFF。',
          onApply: (text) async {
            final parsed = AppAppearance.parseColor(text);
            if (parsed == null) {
              throw const FormatException('请输入六位颜色代码，例如 #339CFF');
            }
            await controller.updateAppearance(
              brightness,
              update(controller.appearanceFor(brightness), parsed),
            );
          },
        ),
      ),
    );
  }

  Future<void> _choosePreset(BuildContext context) async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * 0.72,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Text(
                  '选择$label',
                  style: Theme.of(sheetContext).textTheme.titleMedium,
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  itemCount: AppThemePresets.forBrightness(brightness).length,
                  itemBuilder: (context, index) {
                    final preset = AppThemePresets.forBrightness(
                      brightness,
                    )[index];
                    final colors = preset.forBrightness(brightness)!;
                    return ListTile(
                      key: ValueKey('preset-$variant-${preset.id}'),
                      selected: preset.id == appearance.presetId,
                      leading: _PresetSwatch(appearance: colors),
                      title: Text(preset.name),
                      trailing: preset.id == appearance.presetId
                          ? const Icon(Icons.check, size: 20)
                          : null,
                      onTap: () => Navigator.pop(sheetContext, preset.id),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected != null) await controller.applyPreset(brightness, selected);
  }

  @override
  Widget build(BuildContext context) {
    final presetName = appearance.presetId == 'custom'
        ? '自定义'
        : AppThemePresets.byId(appearance.presetId).name;
    Widget colorControl(
      String field,
      String title,
      Color value,
      AppAppearance Function(AppAppearance, Color) update,
    ) => OutlinedButton(
      key: ValueKey('color-$field-$variant'),
      onPressed: () => _editColor(context, title, value, update),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(40, 38),
        padding: const EdgeInsets.symmetric(horizontal: 10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: value,
              shape: BoxShape.circle,
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                AppAppearance.colorHex(value),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
              ),
            ),
          ),
        ],
      ),
    );
    return Column(
      key: ValueKey('appearance-$variant'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AppearanceRow(
          title: '主题',
          controlWidth: 232,
          control: Row(
            children: [
              IconButton(
                key: ValueKey('import-$variant'),
                tooltip: '导入$label',
                onPressed: () => _importTheme(context),
                icon: const Icon(Icons.download_outlined, size: 18),
              ),
              IconButton(
                key: ValueKey('copy-$variant'),
                tooltip: '复制$label',
                onPressed: () => _copyTheme(context),
                icon: const Icon(Icons.copy_outlined, size: 17),
              ),
              Expanded(
                child: OutlinedButton(
                  key: ValueKey('choose-preset-$variant'),
                  onPressed: () => _choosePreset(context),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          presetName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.expand_more, size: 17),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        _AppearanceRow(
          title: '强调色',
          control: colorControl(
            'accent',
            '强调色',
            appearance.accent,
            (current, color) =>
                current.copyWith(presetId: 'custom', accent: color),
          ),
        ),
        _AppearanceRow(
          title: '背景',
          control: colorControl(
            'background',
            '背景',
            appearance.background,
            (current, color) =>
                current.copyWith(presetId: 'custom', background: color),
          ),
        ),
        _AppearanceRow(
          title: '前景',
          control: colorControl(
            'foreground',
            '前景',
            appearance.foreground,
            (current, color) =>
                current.copyWith(presetId: 'custom', foreground: color),
          ),
        ),
        _AppearanceRow(
          title: '字体',
          control: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              key: ValueKey('font-$variant'),
              value: appearance.uiFont,
              isExpanded: true,
              borderRadius: BorderRadius.circular(10),
              items: const [
                DropdownMenuItem(value: 'system', child: Text('系统默认')),
                DropdownMenuItem(value: 'sans-serif', child: Text('无衬线')),
                DropdownMenuItem(value: 'serif', child: Text('衬线')),
                DropdownMenuItem(value: 'monospace', child: Text('等宽')),
              ],
              onChanged: (value) {
                if (value != null) {
                  controller.updateAppearance(
                    brightness,
                    controller
                        .appearanceFor(brightness)
                        .copyWith(uiFont: value),
                  );
                }
              },
            ),
          ),
        ),
        _AppearanceSlider(
          label: '对比度',
          value: appearance.contrast.toDouble(),
          min: 0,
          max: 100,
          sliderKey: ValueKey('contrast-$variant'),
          onChanged: (value) => controller.updateAppearance(
            brightness,
            controller
                .appearanceFor(brightness)
                .copyWith(contrast: value.round()),
          ),
        ),
        _AppearanceSlider(
          label: '界面字号',
          value: appearance.fontSize,
          min: 12,
          max: 18,
          sliderKey: ValueKey('font-size-$variant'),
          onChanged: (value) => controller.updateAppearance(
            brightness,
            controller.appearanceFor(brightness).copyWith(fontSize: value),
          ),
        ),
      ],
    );
  }
}

class _AppearanceRow extends StatelessWidget {
  const _AppearanceRow({
    required this.title,
    required this.control,
    this.controlWidth = 136,
    this.alwaysStacked = false,
  });
  final String title;
  final Widget control;
  final double controlWidth;
  final bool alwaysStacked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = Text(
      title,
      style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final largeText =
                MediaQuery.textScalerOf(
                  context,
                ).scale(theme.textTheme.bodyMedium?.fontSize ?? 14) >
                24;
            if (alwaysStacked ||
                constraints.maxWidth < controlWidth + 62 ||
                largeText) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  label,
                  const SizedBox(height: 4),
                  alwaysStacked
                      ? control
                      : Align(
                          alignment: Alignment.centerRight,
                          child: SizedBox(
                            width: controlWidth.clamp(0, constraints.maxWidth),
                            child: control,
                          ),
                        ),
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: label),
                const SizedBox(width: 12),
                SizedBox(width: controlWidth, child: control),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _AppearanceSlider extends StatelessWidget {
  const _AppearanceSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.sliderKey,
    required this.onChanged,
  });
  final String label;
  final double value;
  final double min;
  final double max;
  final Key sliderKey;
  final ValueChanged<double> onChanged;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Text(label),
      Expanded(
        child: Slider(
          key: sliderKey,
          value: value,
          min: min,
          max: max,
          divisions: (max - min).round(),
          label: '${value.round()}',
          semanticFormatterCallback: (value) => '$label ${value.round()}',
          onChanged: onChanged,
        ),
      ),
      Text('${value.round()}', style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}

class _PresetSwatch extends StatelessWidget {
  const _PresetSwatch({required this.appearance});
  final AppAppearance appearance;

  @override
  Widget build(BuildContext context) => Container(
    width: 42,
    height: 32,
    padding: const EdgeInsets.all(6),
    decoration: BoxDecoration(
      color: appearance.background,
      borderRadius: BorderRadius.circular(7),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Row(
      children: [
        Expanded(child: Container(height: 12, color: appearance.foreground)),
        const SizedBox(width: 4),
        Container(width: 9, height: 12, color: appearance.accent),
      ],
    ),
  );
}

/// Free-form input stays in a full page so Android IME composing is undisturbed.
class _ThemeTextEditor extends StatefulWidget {
  const _ThemeTextEditor({
    required this.title,
    required this.initialText,
    required this.hint,
    required this.description,
    required this.onApply,
    this.multiline = false,
  });
  final String title;
  final String initialText;
  final String hint;
  final String description;
  final Future<void> Function(String text) onApply;
  final bool multiline;

  @override
  State<_ThemeTextEditor> createState() => _ThemeTextEditorState();
}

class _ThemeTextEditorState extends State<_ThemeTextEditor> {
  late final TextEditingController _textController;
  late Color _color;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(text: widget.initialText);
    _color =
        AppAppearance.parseColor(widget.initialText) ?? const Color(0xFF339CFF);
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text;
      if (!mounted || text == null) return;
      _textController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      setState(() {
        _error = null;
        _color = AppAppearance.parseColor(text) ?? _color;
      });
    } catch (_) {
      if (mounted) setState(() => _error = '读取剪贴板失败，请长按输入框粘贴');
    }
  }

  Future<void> _apply() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    FocusManager.instance.primaryFocus?.unfocus();
    // Let the IME commit its composition before reading the final value.
    await Future<void>.delayed(const Duration(milliseconds: 80));
    if (!mounted) return;
    try {
      await widget.onApply(_textController.text.trim());
      if (!mounted) return;
      Navigator.pop(context);
    } on FormatException catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '保存失败，请重试';
      });
    }
  }

  void _chooseColor(Color color) {
    FocusManager.instance.primaryFocus?.unfocus();
    final hex = AppAppearance.colorHex(color);
    _textController.value = TextEditingValue(
      text: hex,
      selection: TextSelection.collapsed(offset: hex.length),
    );
    setState(() {
      _color = color;
      _error = null;
    });
  }

  Widget _channelSlider(String label, int channel) {
    final channels = [
      (_color.r * 255).round(),
      (_color.g * 255).round(),
      (_color.b * 255).round(),
    ];
    return Row(
      children: [
        SizedBox(width: 20, child: Text(label)),
        Expanded(
          child: Slider(
            value: channels[channel].toDouble(),
            min: 0,
            max: 255,
            divisions: 255,
            label: '${channels[channel]}',
            semanticFormatterCallback: (value) => '$label ${value.round()}',
            onChanged: (value) {
              channels[channel] = value.round();
              _chooseColor(
                Color.fromARGB(255, channels[0], channels[1], channels[2]),
              );
            },
          ),
        ),
        SizedBox(
          width: 30,
          child: Text('${channels[channel]}', textAlign: TextAlign.end),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          TextButton(
            onPressed: _saving ? null : _apply,
            child: const Text('应用'),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.description,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              if (!widget.multiline) ...[
                Container(
                  height: 88,
                  decoration: BoxDecoration(
                    color: _color,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                ),
                const SizedBox(height: 16),
                _channelSlider('R', 0),
                _channelSlider('G', 1),
                _channelSlider('B', 2),
                const SizedBox(height: 16),
              ],
              TextField(
                controller: _textController,
                autofocus: true,
                minLines: widget.multiline ? 8 : 1,
                maxLines: widget.multiline ? 16 : 1,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: widget.multiline
                    ? TextInputType.multiline
                    : TextInputType.text,
                textInputAction: widget.multiline
                    ? TextInputAction.newline
                    : TextInputAction.done,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 14,
                  height: 1.5,
                ),
                decoration: InputDecoration(
                  hintText: widget.hint,
                  errorText: _error,
                  errorMaxLines: 4,
                ),
                onChanged: (_) {
                  setState(() {
                    _error = null;
                    _color =
                        AppAppearance.parseColor(_textController.text) ??
                        _color;
                  });
                },
                onSubmitted: widget.multiline ? null : (_) => _apply(),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _saving ? null : _paste,
                  icon: const Icon(Icons.content_paste, size: 17),
                  label: const Text('粘贴'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
