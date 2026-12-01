import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/pitch_reading.dart';
import 'pitch_viewport.dart';

/// 琴键与曲线共享半音中心；白键全宽、黑键叠在靠左的部分。
class PianoKeyGeometry {
  const PianoKeyGeometry(this.viewport, this.size);
  final PitchViewport viewport;
  final Size size;
  static bool isBlack(int midi) => const [1, 3, 6, 8, 10].contains(midi % 12);

  Iterable<int> get visibleNotes sync* {
    final start = math.max(21, viewport.minMidi.floor() - 2);
    final end = math.min(108, viewport.maxMidi.ceil() + 2);
    for (var midi = start; midi <= end; midi++) {
      if (rectFor(midi).overlaps(Offset.zero & size)) yield midi;
    }
  }

  Rect rectFor(int midi) {
    final center = viewport.yForMidi(midi.toDouble(), size.height);
    final semitoneHeight = size.height / viewport.span;
    if (isBlack(midi)) {
      return Rect.fromLTWH(
        0,
        center - semitoneHeight * .44,
        size.width * .62,
        semitoneHeight * .88,
      );
    }
    var lower = midi - 1;
    while (isBlack(lower)) {
      lower--;
    }
    var upper = midi + 1;
    while (isBlack(upper)) {
      upper++;
    }
    final top = (center + viewport.yForMidi(upper.toDouble(), size.height)) / 2;
    final bottom =
        (center + viewport.yForMidi(lower.toDouble(), size.height)) / 2;
    return Rect.fromLTRB(0, top, size.width, bottom);
  }

  int? noteAt(Offset position) {
    if (!(Offset.zero & size).contains(position)) return null;
    // Black keys must win where their rectangles overlap white keys.
    for (final black in [true, false]) {
      for (final midi in visibleNotes) {
        if (isBlack(midi) == black && rectFor(midi).contains(position)) {
          return midi;
        }
      }
    }
    return null;
  }
}

class SidePiano extends StatefulWidget {
  const SidePiano({
    super.key,
    required this.viewport,
    required this.onNoteOn,
    required this.onNoteOff,
    this.highlightedMidi,
    this.isLoading = false,
    this.enabled = true,
  });
  final PitchViewport viewport;
  final ValueChanged<int> onNoteOn;
  final ValueChanged<int> onNoteOff;
  final int? highlightedMidi;
  final bool isLoading;
  final bool enabled;

  @override
  State<SidePiano> createState() => _SidePianoState();
}

class _SidePianoState extends State<SidePiano> {
  // A null note tracks a finger that is still down but outside the keys.
  final Map<int, int?> _touches = {};
  late final AppLifecycleListener _lifecycle;

  bool get _canPlay => widget.enabled && !widget.isLoading;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: () => setState(_releaseAll));
  }

  @override
  void didUpdateWidget(covariant SidePiano oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_canPlay ||
        oldWidget.viewport.minMidi != widget.viewport.minMidi ||
        oldWidget.viewport.maxMidi != widget.viewport.maxMidi) {
      _releaseAll();
    }
  }

  void _move(int pointer, int? midi) {
    final previous = _touches[pointer];
    if (previous == midi && _touches.containsKey(pointer)) return;
    final alreadyHeld = _touches.containsValue(midi);
    setState(() => _touches[pointer] = midi);
    _stopIfReleased(previous);
    if (midi != null && !alreadyHeld) widget.onNoteOn(midi);
  }

  void _stopIfReleased(int? midi) {
    if (midi != null && !_touches.containsValue(midi)) widget.onNoteOff(midi);
  }

  void _release(int pointer) {
    if (!_touches.containsKey(pointer)) return;
    final midi = _touches[pointer];
    setState(() => _touches.remove(pointer));
    _stopIfReleased(midi);
  }

  void _releaseAll() {
    final notes = _touches.values.whereType<int>().toSet();
    _touches.clear();
    for (final midi in notes) {
      widget.onNoteOff(midi);
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _releaseAll();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final geometry = PianoKeyGeometry(widget.viewport, constraints.biggest);
      return Semantics(
        label: '侧边钢琴',
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (event) {
            if (_canPlay) {
              _move(event.pointer, geometry.noteAt(event.localPosition));
            }
          },
          onPointerUp: (event) => _release(event.pointer),
          onPointerCancel: (event) => _release(event.pointer),
          onPointerMove: (event) {
            if (_canPlay && _touches.containsKey(event.pointer)) {
              _move(event.pointer, geometry.noteAt(event.localPosition));
            }
          },
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _PianoPainter(
                    geometry: geometry,
                    pressed: _touches.values.whereType<int>().toSet(),
                    highlightedMidi: widget.highlightedMidi,
                    colorScheme: Theme.of(context).colorScheme,
                    textStyle:
                        Theme.of(context).textTheme.labelSmall ??
                        const TextStyle(),
                  ),
                ),
              ),
              if (widget.isLoading)
                const Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

class _PianoPainter extends CustomPainter {
  const _PianoPainter({
    required this.geometry,
    required this.pressed,
    required this.highlightedMidi,
    required this.colorScheme,
    required this.textStyle,
  });
  final PianoKeyGeometry geometry;
  final Set<int> pressed;
  final int? highlightedMidi;
  final ColorScheme colorScheme;
  final TextStyle textStyle;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = colorScheme.surfaceContainerHighest,
    );
    final dark = colorScheme.brightness == Brightness.dark;
    for (final black in [false, true]) {
      for (final midi in geometry.visibleNotes) {
        if (PianoKeyGeometry.isBlack(midi) != black) continue;
        final rect = geometry.rectFor(midi);
        final down = pressed.contains(midi);
        final highlighted = midi == highlightedMidi;
        final normal = black
            ? (dark ? const Color(0xFF191C20) : const Color(0xFF30343A))
            : (dark ? const Color(0xFFC6CBCF) : const Color(0xFFF9FAFC));
        final fill = down
            ? colorScheme.primary
            : highlighted
            ? Color.alphaBlend(
                colorScheme.primary.withValues(alpha: .32),
                normal,
              )
            : normal;
        canvas.drawRect(rect, Paint()..color = fill);
        canvas.drawRect(
          rect.deflate(.35),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = .7
            ..color = black ? const Color(0xFF121418) : const Color(0xFF91989F),
        );
        final textColor = down
            ? colorScheme.onPrimary
            : black
            ? const Color(0xFFF2F4F6)
            : const Color(0xFF292E33);
        final tp = TextPainter(
          text: TextSpan(
            text: '${noteNames[midi % 12]}${midi ~/ 12 - 1}',
            style: textStyle.copyWith(
              fontSize: black ? 8 : 10,
              fontWeight: down || highlighted
                  ? FontWeight.w700
                  : FontWeight.w500,
              color: textColor,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final y = geometry.viewport.yForMidi(midi.toDouble(), size.height);
        if (tp.height <= rect.height - 1) {
          tp.paint(
            canvas,
            Offset(rect.right - tp.width - 4, y - tp.height / 2),
          );
        }
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PianoPainter oldDelegate) => true;
}
