import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/recording_report.dart';
import 'performance_timeline.dart';

/// A still view of the measured melody on the complete recording clock.
class MelodyOverview extends StatelessWidget {
  const MelodyOverview({
    super.key,
    required this.analysis,
    required this.onTap,
  });

  final RecordingReportAnalysis analysis;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Semantics(
          label: '整曲音高概览',
          child: SizedBox(
            width: double.infinity,
            height: 145,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _MelodyOverviewPainter(analysis, colors),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MelodyOverviewPainter extends CustomPainter {
  const _MelodyOverviewPainter(this.analysis, this.colors);

  final RecordingReportAnalysis analysis;
  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Rect.fromLTRB(30, 10, size.width - 9, size.height - 22);
    if (area.isEmpty || analysis.durationMs <= 0) return;
    var low = 127.0;
    var high = 0.0;
    final runs = analysis.melodyTrack;
    for (final run in runs) {
      for (var i = 1; i < run.length; i += 2) {
        final midi = run[i] / 100;
        low = math.min(low, midi);
        high = math.max(high, midi);
      }
    }
    if (low > high) return;
    low = low.floorToDouble() - 1;
    high = high.ceilToDouble() + 1;
    double x(int time) => area.left + area.width * time / analysis.durationMs;
    double y(double pitch) =>
        area.bottom - area.height * (pitch - low) / (high - low);
    final grid = Paint()..color = colors.outlineVariant;
    for (var midi = (low / 12).ceil() * 12; midi <= high; midi += 12) {
      final row = y(midi.toDouble());
      canvas.drawLine(Offset(area.left, row), Offset(area.right, row), grid);
      _label(canvas, reportNoteName(midi), Offset(6, row - 6));
    }
    final end = analysis.durationMs;
    for (final time in [0, end ~/ 2, end]) {
      final column = x(time);
      canvas.drawLine(
        Offset(column, area.top),
        Offset(column, area.bottom),
        grid,
      );
      _label(
        canvas,
        performanceTime(time),
        Offset(column, area.bottom + 4),
        alignment: time == end ? 1 : (time == 0 ? 0 : .5),
      );
    }
    final line = Paint()
      ..color = colors.primary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    final path = Path();
    for (final run in runs) {
      if (run.isEmpty) continue;
      path.moveTo(x(run.first), y(run[1] / 100));
      for (var i = 2; i < run.length; i += 2) {
        path.lineTo(x(run[i]), y(run[i + 1] / 100));
      }
      if (run.length == 2) {
        canvas.drawCircle(Offset(x(run.first), y(run[1] / 100)), .75, line);
      }
    }
    canvas.drawPath(path, line);
  }

  void _label(
    Canvas canvas,
    String text,
    Offset position, {
    double alignment = 0,
  }) {
    final label = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(color: colors.onSurfaceVariant, fontSize: 10),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    label.paint(canvas, position.translate(-label.width * alignment, 0));
    label.dispose();
  }

  @override
  bool shouldRepaint(covariant _MelodyOverviewPainter oldDelegate) =>
      analysis != oldDelegate.analysis || colors != oldDelegate.colors;
}
