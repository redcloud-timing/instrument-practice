import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/musical_scale.dart';
import '../../models/pitch_reading.dart';
import '../pitch_trace_screen.dart';
import 'pitch_accuracy_colors.dart';
import 'pitch_viewport.dart';

const _noteMargin = PitchViewport.noteMargin;

const pitchRulerHeight = 82.0;

class TimeAxis extends StatelessWidget {
  const TimeAxis({
    super.key,
    required this.timeline,
    required this.recordingStartMs,
    required this.recordingEndMs,
    required this.playheadMs,
    required this.colors,
    required this.noteMargin,
  });

  final PitchTimeline? timeline;
  final int? recordingStartMs;
  final int? recordingEndMs;
  final int? playheadMs;
  final PitchCanvasColors colors;
  final double noteMargin;

  @override
  Widget build(BuildContext context) {
    final window = timeline;
    final startMs = recordingStartMs;
    final endMs = recordingEndMs;
    if (window == null || startMs == null || endMs == null) {
      return const SizedBox.shrink();
    }

    return SizedBox(
      height: 24,
      child: CustomPaint(
        painter: TimeAxisPainter(
          timeline: window,
          recordingStartMs: startMs,
          recordingEndMs: endMs,
          playheadMs: playheadMs,
          colors: colors,
          noteMargin: noteMargin,
        ),
        size: Size.infinite,
      ),
    );
  }
}

class TimeAxisPainter extends CustomPainter {
  const TimeAxisPainter({
    required this.timeline,
    required this.recordingStartMs,
    required this.recordingEndMs,
    required this.playheadMs,
    required this.colors,
    required this.noteMargin,
  });

  final PitchTimeline timeline;
  final int recordingStartMs;
  final int recordingEndMs;
  final int? playheadMs;
  final PitchCanvasColors colors;
  final double noteMargin;

  @override
  void paint(Canvas canvas, Size size) {
    final plotWidth = size.width - noteMargin;
    if (plotWidth <= 0) return;
    final baseline = Paint()
      ..color = colors.separator
      ..strokeWidth = 0.5;
    canvas.drawLine(Offset(noteMargin, 0), Offset(size.width, 0), baseline);

    final playhead = playheadMs;
    final playheadX = playhead != null && timeline.contains(playhead)
        ? timeline.xForTimestamp(playhead, size.width, noteMargin)
        : null;
    final playheadLabel = playheadX == null
        ? null
        : _timeLabel(playhead! - recordingStartMs, isPlayhead: true);
    final playheadLabelLeft = playheadLabel == null
        ? null
        : _labelLeft(playheadX!, playheadLabel.width, size.width);

    final majorStepMs =
        (timeline.durationMs * 38 / plotWidth / 1000).ceil() * 1000;
    final minorStepMs = majorStepMs == 1000 ? 250 : majorStepMs ~/ 2;
    final elapsedVisibleStart = math.max(
      0,
      timeline.startMs - recordingStartMs,
    );
    final firstTick = (elapsedVisibleStart / minorStepMs).ceil() * minorStepMs;
    final lastTick =
        math.min(timeline.endMs, recordingEndMs) - recordingStartMs;
    final tickPaint = Paint()..strokeWidth = 0.8;

    double? previousLabelRight;
    for (var elapsed = firstTick; elapsed <= lastTick; elapsed += minorStepMs) {
      final x = timeline.xForTimestamp(
        recordingStartMs + elapsed,
        size.width,
        noteMargin,
      );
      final major = elapsed % majorStepMs == 0;
      tickPaint.color = major ? colors.majorTick : colors.minorTick;
      canvas.drawLine(Offset(x, 0), Offset(x, major ? 8 : 4), tickPaint);
      if (!major) continue;

      final label = _timeLabel(elapsed);
      final left = _labelLeft(x, label.width, size.width);
      final right = left + label.width;
      if (previousLabelRight != null && left < previousLabelRight + 4) continue;
      if (playheadLabelLeft != null &&
          left < playheadLabelLeft + playheadLabel!.width + 5 &&
          right > playheadLabelLeft - 5) {
        continue;
      }
      label.paint(canvas, Offset(left, size.height - label.height - 2));
      previousLabelRight = right;
    }

    if (playheadX != null && playheadLabel != null) {
      canvas.drawLine(
        Offset(playheadX, 0),
        Offset(playheadX, 9),
        Paint()
          ..color = colors.playhead
          ..strokeWidth = 1.5,
      );
      playheadLabel.paint(
        canvas,
        Offset(playheadLabelLeft!, size.height - playheadLabel.height - 2),
      );
    }
  }

  double _labelLeft(double center, double width, double chartWidth) =>
      (center - width / 2).clamp(
        noteMargin,
        math.max(noteMargin, chartWidth - width),
      );

  TextPainter _timeLabel(int elapsedMs, {bool isPlayhead = false}) {
    final seconds = math.max(0, elapsedMs) ~/ 1000;
    final tenths = isPlayhead ? '.${elapsedMs ~/ 100 % 10}' : '';
    final text = seconds < 60
        ? '$seconds${tenths}s'
        : '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}$tenths';
    final label = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: isPlayhead ? colors.playhead : colors.tickLabel,
          fontSize: isPlayhead ? 11 : 10,
          fontWeight: isPlayhead ? FontWeight.w600 : FontWeight.normal,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    );
    return label..layout();
  }

  @override
  bool shouldRepaint(covariant TimeAxisPainter oldDelegate) =>
      oldDelegate.timeline != timeline ||
      oldDelegate.recordingStartMs != recordingStartMs ||
      oldDelegate.recordingEndMs != recordingEndMs ||
      oldDelegate.playheadMs != playheadMs ||
      oldDelegate.noteMargin != noteMargin ||
      oldDelegate.colors != colors;
}

class _PitchPoint {
  const _PitchPoint(this.x, this.y, this.reading, this.midi);
  final double x;
  final double y;
  final PitchReading reading;
  final double midi;
}

class PitchCanvasPainter extends CustomPainter {
  PitchCanvasPainter({
    required this.history,
    required this.timeline,
    required this.playheadMs,
    required this.verticalOffsetSemitones,
    required this.isRunning,
    required this.scale,
    required this.hasLoadedRecording,
    required this.colors,
    required this.minMidi,
    required this.maxMidi,
    required this.referenceA4Hz,
    required this.highlightedMidi,
    this.greenThresholdCents = 5.0,
    this.yellowThresholdCents = 15.0,
    this.noteMargin = _noteMargin,
    this.showNoteLabels = true,
  });

  final List<PitchReading> history;
  final PitchTimeline? timeline;
  final int? playheadMs;
  final double verticalOffsetSemitones;
  final bool isRunning;
  final MusicalScale scale;
  final bool hasLoadedRecording;
  final PitchCanvasColors colors;
  final double minMidi;
  final double maxMidi;
  final double referenceA4Hz;
  final int? highlightedMidi;
  final double greenThresholdCents;
  final double yellowThresholdCents;
  final double noteMargin;
  final bool showNoteLabels;

  double get _effMinMidi => minMidi + verticalOffsetSemitones;
  double get _effMaxMidi => maxMidi + verticalOffsetSemitones;
  PitchViewport get _viewport =>
      PitchViewport(minMidi: _effMinMidi, maxMidi: _effMaxMidi);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    _drawBackground(canvas, w, h);
    _drawGrid(canvas, w, h);

    final window = timeline;
    if (history.isEmpty || window == null) {
      _drawEmptyMessage(canvas, w, h);
    } else {
      _drawPitchTrace(canvas, size, window);
      _drawScaleLabel(canvas, w);
    }

    final playhead = playheadMs;
    if (window != null && playhead != null && window.contains(playhead)) {
      _drawPlayhead(
        canvas,
        size,
        window.xForTimestamp(playhead, w, noteMargin),
      );
    }
  }

  void _drawPlayhead(Canvas canvas, Size size, double x) {
    const radius = 3.0;
    const top = pitchRulerHeight + radius + 2;
    if (size.width <= noteMargin || size.height <= top) return;
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(noteMargin, 0, size.width, size.height));
    canvas.drawLine(
      Offset(x, top),
      Offset(x, size.height),
      Paint()
        ..color = colors.playhead
        ..strokeWidth = 1.5,
    );
    canvas.drawCircle(
      Offset(x, top),
      radius,
      Paint()..color = isRunning ? colors.recordingMarker : colors.playhead,
    );
    canvas.restore();
  }

  void _drawBackground(Canvas canvas, double w, double h) {
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, h),
      Paint()
        ..color = hasLoadedRecording ? colors.loadedCanvasBg : colors.canvasBg,
    );
  }

  void _drawEmptyMessage(Canvas canvas, double w, double h) {
    final message = isRunning
        ? '等待声音输入...'
        : hasLoadedRecording
        ? '该录音没有音高数据'
        : null;
    if (message == null) return;
    final tp = TextPainter(
      text: TextSpan(
        text: message,
        style: TextStyle(color: colors.emptyText, fontSize: 15),
      ),
      textDirection: TextDirection.ltr,
    );
    final playhead = playheadMs;
    final window = timeline;
    final end = window != null && playhead != null && window.contains(playhead)
        ? window.xForTimestamp(playhead, w, noteMargin)
        : w;
    final available = end - noteMargin;
    if (available < 32) return;
    tp.layout(maxWidth: available - 8);
    tp.paint(
      canvas,
      Offset(noteMargin + (available - tp.width) / 2, (h - tp.height) / 2),
    );
  }

  void _drawGrid(Canvas canvas, double w, double h) {
    final firstVisibleMidi = _effMinMidi.ceil();
    final lastVisibleMidi = _effMaxMidi.floor();
    final scaleNotes = scale.noteIndices();
    final rootIdx = noteNames.indexOf(scale.root);

    for (var midi = firstVisibleMidi; midi <= lastVisibleMidi; midi++) {
      final y = _viewport.yForMidi(midi.toDouble(), h);
      if (y < -20 || y > h + 20) continue;
      final isRoot = midi % 12 == rootIdx;
      final inScale = scaleNotes.contains(midi % 12);
      final isHighlighted = highlightedMidi == midi;

      Color lineColor;
      double strokeWidth;
      if (isHighlighted) {
        lineColor = colors.highlightNoteLine;
        strokeWidth = 1.6;
      } else if (isRoot) {
        lineColor = colors.gridRoot;
        strokeWidth = 1.0;
      } else if (inScale) {
        lineColor = colors.gridInScale;
        strokeWidth = 0.5;
      } else {
        lineColor = colors.gridOther;
        strokeWidth = 0.3;
      }

      canvas.drawLine(
        Offset(0, y),
        Offset(w, y),
        Paint()
          ..color = lineColor
          ..strokeWidth = strokeWidth,
      );
    }

    if (showNoteLabels) {
      for (var midi = firstVisibleMidi; midi <= lastVisibleMidi; midi++) {
        final y = _viewport.yForMidi(midi.toDouble(), h);
        if (y < -20 || y > h + 20) continue;
        final name = '${noteNames[midi % 12]}${midi ~/ 12 - 1}';
        final isRoot = midi % 12 == rootIdx;
        final inScale = scaleNotes.contains(midi % 12);
        final isHighlighted = highlightedMidi == midi;

        final tp = TextPainter(
          text: TextSpan(
            text: name,
            style: TextStyle(
              color: isHighlighted
                  ? colors.pitchLine
                  : isRoot
                  ? colors.labelRoot
                  : inScale
                  ? colors.labelInScale
                  : colors.labelOther,
              fontSize: isHighlighted
                  ? 13
                  : (isRoot ? 12 : (inScale ? 11 : 10)),
              fontWeight: isHighlighted
                  ? FontWeight.w800
                  : isRoot
                  ? FontWeight.w700
                  : inScale
                  ? FontWeight.w600
                  : FontWeight.normal,
            ),
          ),
          textDirection: TextDirection.ltr,
        );
        tp.layout(maxWidth: noteMargin - 4);
        if (isHighlighted) {
          final rect = RRect.fromRectAndRadius(
            Rect.fromLTWH(
              1,
              y - tp.height / 2 - 2,
              noteMargin - 5,
              tp.height + 4,
            ),
            const Radius.circular(4),
          );
          canvas.drawRRect(rect, Paint()..color = colors.highlightNoteBg);
        }
        tp.paint(canvas, Offset(2, y - tp.height / 2));
      }
    }

    canvas.drawLine(
      Offset(noteMargin, 0),
      Offset(noteMargin, h),
      Paint()
        ..color = colors.separator
        ..strokeWidth = 0.5,
    );
  }

  void _drawScaleLabel(Canvas canvas, double w) {
    final tp = TextPainter(
      text: TextSpan(
        text: scale.label,
        style: TextStyle(
          color: colors.scaleLabel,
          fontSize: 10,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
    );
    tp.layout();
    tp.paint(canvas, Offset(w - tp.width - 6, 4));
  }

  void _drawPitchTrace(Canvas canvas, Size size, PitchTimeline timeline) {
    if (size.width <= noteMargin) return;
    final points = _visiblePitchPoints(size, timeline);

    if (points.isEmpty) return;

    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    final playhead = playheadMs;
    final futureX = hasLoadedRecording && playhead != null
        ? timeline.xForTimestamp(playhead, size.width, noteMargin)
        : double.infinity;
    const futureOpacity = 0.66;

    canvas.save();
    canvas.clipRect(Rect.fromLTRB(noteMargin, 0, size.width, size.height));

    for (var i = 1; i < points.length; i++) {
      final prev = points[i - 1];
      final curr = points[i];

      if (curr.reading.startsAfterSilence ||
          curr.reading.timestampMillis - prev.reading.timestampMillis >
              maxPitchTraceGapMs ||
          (prev.midi - curr.midi).abs() > 4.0) {
        continue;
      }

      // 使用平均音分偏差决定颜色
      final prevCents = prev.reading.centsFor(referenceA4Hz).toDouble();
      final currCents = curr.reading.centsFor(referenceA4Hz).toDouble();
      final avgCents = (prevCents + currCents) / 2;
      final color = _tuningColor(avgCents);
      final from = Offset(prev.x, prev.y);
      final to = Offset(curr.x, curr.y);
      if (from.dx < futureX && futureX < to.dx) {
        final split = Offset.lerp(
          from,
          to,
          (futureX - from.dx) / (to.dx - from.dx),
        )!;
        canvas.drawLine(
          from,
          split,
          linePaint..color = color.withValues(alpha: 0.86),
        );
        canvas.drawLine(
          split,
          to,
          linePaint..color = color.withValues(alpha: 0.86 * futureOpacity),
        );
      } else {
        final opacity = from.dx >= futureX ? 0.86 * futureOpacity : 0.86;
        canvas.drawLine(
          from,
          to,
          linePaint..color = color.withValues(alpha: opacity),
        );
      }
    }

    final dotStep = math.max(1, points.length ~/ 80);
    for (var i = 0; i < points.length; i += dotStep) {
      final p = points[i];
      final cents = p.reading.centsFor(referenceA4Hz).toDouble();
      final baseColor = _tuningColor(cents);
      final clarity = p.reading.clarity.clamp(0.0, 1.0);
      final radius = 0.9 + clarity * 0.8;
      canvas.drawCircle(
        Offset(p.x, p.y),
        radius,
        Paint()
          ..color = baseColor.withValues(
            alpha: p.x > futureX ? 0.52 * futureOpacity : 0.52,
          ),
      );
    }
    canvas.restore();
  }

  List<_PitchPoint> _visiblePitchPoints(Size size, PitchTimeline timeline) {
    final first = firstPitchReadingAtOrAfter(history, timeline.startMs);
    final points = <_PitchPoint>[];
    for (var i = first; i < history.length; i++) {
      final reading = history[i];
      if (reading.timestampMillis > timeline.endMs) break;
      if (!reading.hasPitch) continue;
      final x = timeline.xForTimestamp(
        reading.timestampMillis,
        size.width,
        noteMargin,
      );
      final midi = _midiValue(reading.frequency);
      final y = _yForMidi(midi, size.height);
      points.add(_PitchPoint(x, y, reading, midi));
    }

    return points;
  }

  Color _tuningColor(double cents) => pitchAccuracyColor(cents, (
    green: greenThresholdCents,
    orange: yellowThresholdCents,
  ));

  double _midiValue(double frequency) {
    return 69 + 12 * math.log(frequency / referenceA4Hz) / math.ln2;
  }

  double _yForMidi(double midi, double h) {
    return _viewport.yForMidi(midi, h).clamp(0.0, h);
  }

  @override
  bool shouldRepaint(covariant PitchCanvasPainter oldDelegate) {
    return oldDelegate.history != history ||
        oldDelegate.timeline != timeline ||
        oldDelegate.playheadMs != playheadMs ||
        oldDelegate.isRunning != isRunning ||
        oldDelegate.verticalOffsetSemitones != verticalOffsetSemitones ||
        oldDelegate.scale != scale ||
        oldDelegate.hasLoadedRecording != hasLoadedRecording ||
        oldDelegate.colors != colors ||
        oldDelegate.minMidi != minMidi ||
        oldDelegate.maxMidi != maxMidi ||
        oldDelegate.referenceA4Hz != referenceA4Hz ||
        oldDelegate.highlightedMidi != highlightedMidi ||
        oldDelegate.greenThresholdCents != greenThresholdCents ||
        oldDelegate.yellowThresholdCents != yellowThresholdCents ||
        oldDelegate.noteMargin != noteMargin ||
        oldDelegate.showNoteLabels != showNoteLabels;
  }
}
