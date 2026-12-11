import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../controllers/metronome_controller.dart';
import 'painters.dart';

class ControlPanel extends StatelessWidget {
  const ControlPanel({
    super.key,
    required this.onPreset,
    required this.onPattern,
    required this.onSound,
    required this.onBpmTap,
  });

  final VoidCallback onPreset;
  final VoidCallback onPattern;
  final VoidCallback onSound;
  final VoidCallback onBpmTap;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<MetronomeController>();
    final colorScheme = Theme.of(context).colorScheme;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: Material(
          color: colorScheme.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: colorScheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    ToolButton(
                      tooltip: '预设节拍',
                      icon: Icons.queue_music_outlined,
                      onPressed: onPreset,
                    ),
                    IconButton(
                      tooltip: '节拍设置',
                      onPressed: onPattern,
                      icon: SizedBox(
                        width: 26,
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 2,
                          runSpacing: 2,
                          children: [
                            for (var i = 0; i < controller.beatsPerBar; i++)
                              SizedBox.square(
                                key: ValueKey('beat-settings-square-$i'),
                                dimension: 5,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                      color: colorScheme.onSurface,
                                    ),
                                    borderRadius: BorderRadius.circular(1),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    ToolButton(
                      tooltip: '音色与反馈',
                      icon: Icons.graphic_eq,
                      onPressed: onSound,
                    ),
                    IconButton(
                      tooltip: controller.showCometAnimation
                          ? '关闭动画'
                          : '${controller.beatsPerBar} 拍图形',
                      onPressed: controller.toggleCometAnimation,
                      icon: SizedBox(
                        width: 22,
                        height: 22,
                        child: CustomPaint(
                          painter: BeatShapePainter(
                            beatCount: controller.beatsPerBar,
                            color: controller.showCometAnimation
                                ? colorScheme.primary
                                : colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: colorScheme.outlineVariant),
              if (controller.hasActiveRamp)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                  child: Text(
                    !controller.rampHasStarted
                        ? '下个小节开始升速'
                        : controller.bpm >= controller.rampSettings.targetBpm
                        ? '已达到目标 · ${controller.bpm} BPM'
                        : '升速中 · 目标 ${controller.rampSettings.targetBpm} BPM',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: colorScheme.primary,
                    ),
                  ),
                ),
              SizedBox(
                height: 52,
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: RepeatIconButton(
                        tooltip: '减慢',
                        icon: Icons.remove,
                        alignment: const Alignment(.50, 0),
                        onStep: () =>
                            context.read<MetronomeController>().changeBpm(-1),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: onBpmTap,
                        child: Container(
                          alignment: Alignment.center,
                          child: Text(
                            '${controller.bpm}',
                            style: Theme.of(context).textTheme.headlineMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: RepeatIconButton(
                        tooltip: '加快',
                        icon: Icons.add,
                        alignment: const Alignment(-.50, 0),
                        onStep: () =>
                            context.read<MetronomeController>().changeBpm(1),
                      ),
                    ),
                    SizedBox(
                      width: 56,
                      child: Material(
                        color: colorScheme.onSurface,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.only(
                            bottomRight: Radius.circular(12),
                          ),
                        ),
                        child: Semantics(
                          button: true,
                          label: controller.isRunning ? '停止节拍' : '开始节拍',
                          child: InkWell(
                            onTap: () =>
                                context.read<MetronomeController>().toggle(),
                            borderRadius: const BorderRadius.only(
                              bottomRight: Radius.circular(12),
                            ),
                            child: Center(
                              child: Icon(
                                controller.isRunning
                                    ? Icons.stop
                                    : Icons.play_arrow,
                                size: 28,
                                color: colorScheme.surface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class RepeatIconButton extends StatefulWidget {
  const RepeatIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.alignment,
    required this.onStep,
  });

  final String tooltip;
  final IconData icon;
  final Alignment alignment;
  final VoidCallback onStep;

  @override
  State<RepeatIconButton> createState() => _RepeatIconButtonState();
}

class _RepeatIconButtonState extends State<RepeatIconButton> {
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startRepeat() {
    widget.onStep();
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 90), (_) {
      widget.onStep();
    });
  }

  void _stopRepeat() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onStep,
      onLongPressStart: (_) => _startRepeat(),
      onLongPressEnd: (_) => _stopRepeat(),
      onLongPressCancel: _stopRepeat,
      child: Tooltip(
        message: widget.tooltip,
        child: SizedBox.expand(
          child: Align(
            alignment: widget.alignment,
            child: Icon(widget.icon, size: 22),
          ),
        ),
      ),
    );
  }
}

class ToolButton extends StatelessWidget {
  const ToolButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 22),
    );
  }
}
