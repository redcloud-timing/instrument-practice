import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../models/recording_performance.dart';
import '../../models/recording_report.dart';
import 'pitch_accuracy_colors.dart';

String performanceTime(int ms, {bool fractional = false}) {
  final minutes = (ms ~/ 60000).toString().padLeft(2, '0');
  final seconds = (ms ~/ 1000 % 60).toString().padLeft(2, '0');
  final whole = '$minutes:$seconds';
  return fractional ? '$whole.${ms % 1000 ~/ 100}' : whole;
}

class PerformanceTimeline extends StatefulWidget {
  const PerformanceTimeline({
    super.key,
    required this.performance,
    required this.playhead,
    required this.selection,
    required this.loopEnabled,
    required this.playing,
    required this.thresholds,
    required this.onNoteTap,
    required this.onSeek,
    required this.onRangeChanged,
    required this.onRangeChangeEnd,
  });

  final RecordingPerformance performance;
  final ValueNotifier<int> playhead;
  final ReportPlaybackRange? selection;
  final bool loopEnabled;
  final bool playing;
  final PitchThresholds thresholds;
  final ValueChanged<int> onNoteTap;
  final ValueChanged<int>? onSeek;
  final ValueChanged<ReportPlaybackRange>? onRangeChanged;
  final VoidCallback onRangeChangeEnd;

  @override
  State<PerformanceTimeline> createState() => _PerformanceTimelineState();
}

class _PerformanceTimelineState extends State<PerformanceTimeline> {
  static const _scales = [.032, .064, .128, .256, .512, 1.024];
  static const _gutter = 46.0;

  final _scroll = ScrollController();
  late int _zoom;
  var _plotWidth = 0.0;
  var _centered = false;
  bool? _draggingStart;
  var _dragMs = 0.0;
  var _dragScroll = 0.0;
  int? _previousPosition;
  int get _minMidi => widget.performance.minMidi;
  int get _maxMidi => widget.performance.maxMidi;

  bool get _hasMelody => widget.performance.melodyTrack.isNotEmpty;
  bool get _showingWholeRecording => _zoom < 0;
  double get _scale => _showingWholeRecording
      ? (_plotWidth > 0 && widget.performance.durationMs > 0
            ? _plotWidth / widget.performance.durationMs
            : _scales.first)
      : _scales[_zoom];
  double get _centerPadding =>
      _centered && !_showingWholeRecording ? _plotWidth / 2 : 0;
  double get _offset =>
      (_scroll.hasClients ? _scroll.offset : 0) - _centerPadding;

  @override
  void initState() {
    super.initState();
    _zoom = _hasMelody ? -1 : 2;
    widget.playhead.addListener(_followPlayhead);
  }

  @override
  void didUpdateWidget(covariant PerformanceTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing && !oldWidget.playing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _followPlayhead(force: true);
      });
    }
  }

  void _followPlayhead({bool force = false}) {
    final now = widget.playhead.value;
    final previous = _previousPosition;
    _previousPosition = now;
    if (_showingWholeRecording) return;
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final scale = _scale;
    if (_centered && widget.playing) {
      _jumpTo(now * scale);
      return;
    }
    final edge = _offset;
    final width = _scroll.position.viewportDimension;
    final x = now * scale;
    final wrapped = previous == null || now < previous;
    final wasVisible =
        previous != null &&
        previous * scale >= edge &&
        previous * scale <= edge + width;
    if ((x < edge || x >= edge + width) && (force || wrapped || wasVisible)) {
      _jumpTo(_centerPadding + x - width * .15);
    }
  }

  void _jumpTo(double offset) {
    final target = offset.clamp(0.0, _scroll.position.maxScrollExtent);
    if (_scroll.offset != target) _scroll.jumpTo(target);
  }

  void _changeZoom(int step) {
    final centerMs = _showingWholeRecording
        ? widget.playhead.value.toDouble()
        : (_offset + _plotWidth / 2) / _scale;
    setState(() => _zoom += step);
    _restoreView(centerMs);
  }

  void _showWholeRecording() {
    setState(() => _zoom = -1);
    _restoreView(0);
  }

  void _changeFollow(bool centered) {
    if (_centered == centered) return;
    final centerMs = _showingWholeRecording
        ? widget.playhead.value.toDouble()
        : (_offset + _plotWidth / 2) / _scale;
    setState(() {
      _centered = centered;
      if (_showingWholeRecording) _zoom = 0;
    });
    _restoreView(centerMs);
  }

  void _restoreView(double centerMs) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        if (_showingWholeRecording) {
          _jumpTo(0);
        } else if (_centered && widget.playing) {
          _followPlayhead(force: true);
        } else {
          _jumpTo(centerMs * _scale - _plotWidth / 2 + _centerPadding);
        }
      }
    });
  }

  Widget? _marker({
    required bool start,
    required ReportPlaybackRange range,
    required double scale,
    required double width,
  }) {
    final time = start ? range.startMs : range.endMs;
    final x = _gutter + time * scale - _offset;
    if ((x < _gutter || x > width) && _draggingStart != start) return null;
    // Each handle extends outwards from the range so close marks stay usable.
    final left = (start ? x - 36 : math.min(x - 3, width - 20)).clamp(
      _gutter,
      width - 1,
    );
    final right = (start ? math.max(x + 3, _gutter + 20) : x + 36).clamp(
      left + 1,
      width,
    );
    final enabled = widget.onRangeChanged != null;
    final label = start ? '循环起点' : '循环终点';
    final minTime = start ? 0 : range.startMs + 1;
    final maxTime = start ? range.endMs - 1 : widget.performance.durationMs;
    final canIncrease = enabled && time < maxTime;
    final canDecrease = enabled && time > minTime;
    final increased = math.min(time + 100, maxTime);
    final decreased = math.max(time - 100, minTime);

    void move(double ms) {
      final current = widget.selection;
      if (current == null) return;
      widget.onRangeChanged?.call(
        start
            ? (
                startMs: ms.round().clamp(0, current.endMs - 1),
                endMs: current.endMs,
              )
            : (
                startMs: current.startMs,
                endMs: ms.round().clamp(
                  current.startMs + 1,
                  widget.performance.durationMs,
                ),
              ),
      );
    }

    void finish() {
      _draggingStart = null;
      widget.onRangeChangeEnd();
    }

    return Positioned(
      key: ValueKey(start ? 'performance-loop-start' : 'performance-loop-end'),
      left: left,
      width: right - left,
      top: 0,
      height: 36,
      child: Semantics(
        label: label,
        value: performanceTime(time, fractional: true),
        increasedValue: canIncrease
            ? performanceTime(increased, fractional: true)
            : null,
        decreasedValue: canDecrease
            ? performanceTime(decreased, fractional: true)
            : null,
        onIncrease: canIncrease
            ? () {
                move(increased.toDouble());
                finish();
              }
            : null,
        onDecrease: canDecrease
            ? () {
                move(decreased.toDouble());
                finish();
              }
            : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: enabled
              ? (_) {
                  _draggingStart = start;
                  _dragMs = time.toDouble();
                  _dragScroll = _offset;
                }
              : null,
          onHorizontalDragUpdate: enabled
              ? (details) {
                  final offset = _offset;
                  _dragMs += (details.delta.dx + offset - _dragScroll) / scale;
                  _dragScroll = offset;
                  move(_dragMs);
                  final current = widget.selection;
                  if (current != null) {
                    _dragMs = start
                        ? _dragMs.clamp(0.0, current.endMs - 1.0)
                        : _dragMs.clamp(
                            current.startMs + 1.0,
                            widget.performance.durationMs.toDouble(),
                          );
                  }
                }
              : null,
          onHorizontalDragEnd: enabled ? (_) => finish() : null,
          onHorizontalDragCancel: enabled ? finish : null,
        ),
      ),
    );
  }

  @override
  void dispose() {
    widget.playhead.removeListener(_followPlayhead);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: Text('音高轨迹')),
            if (_hasMelody)
              IconButton(
                tooltip: '查看整曲',
                onPressed: _showingWholeRecording ? null : _showWholeRecording,
                icon: const Icon(Icons.fit_screen_outlined),
              ),
            PopupMenuButton<bool>(
              tooltip: '幕布跟随方式',
              initialValue: _centered,
              onSelected: _changeFollow,
              icon: Icon(
                _centered
                    ? Icons.center_focus_strong
                    : Icons.view_carousel_outlined,
              ),
              itemBuilder: (context) => const [
                PopupMenuItem(value: false, child: Text('翻页跟随')),
                PopupMenuItem(value: true, child: Text('居中跟随')),
              ],
            ),
            IconButton(
              tooltip: '缩小时间轴',
              onPressed: _zoom == (_hasMelody ? -1 : 0)
                  ? null
                  : () => _changeZoom(-1),
              icon: const Icon(Icons.zoom_out),
            ),
            IconButton(
              tooltip: '放大时间轴',
              onPressed: _zoom == _scales.length - 1
                  ? null
                  : () => _changeZoom(1),
              icon: const Icon(Icons.zoom_in),
            ),
          ],
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              _plotWidth = math.max(0.0, constraints.maxWidth - _gutter);
              final scale = _scale;
              return DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedBuilder(
                        animation: _scroll,
                        builder: (context, _) => CustomPaint(
                          painter: _TimelinePainter(
                            performance: widget.performance,
                            playhead: widget.playhead,
                            selection: widget.selection,
                            loopEnabled: widget.loopEnabled,
                            thresholds: widget.thresholds,
                            onNoteTap: widget.onNoteTap,
                            scrollOffset: _offset,
                            gutter: _gutter,
                            scale: scale,
                            wholeRecording: _showingWholeRecording,
                            minMidi: _minMidi,
                            maxMidi: _maxMidi,
                            colors: colors,
                          ),
                        ),
                      ),
                      Positioned.fill(
                        left: _gutter,
                        child: GestureDetector(
                          key: const ValueKey('performance-note-lane'),
                          behavior: HitTestBehavior.opaque,
                          excludeFromSemantics: true,
                          onTapUp: (event) {
                            final laneTop = _TimelinePainter.laneTop(
                              constraints.maxHeight,
                            );
                            final time =
                                (event.localPosition.dx + _offset) / scale;
                            if (event.localPosition.dy >=
                                    laneTop + _TimelinePainter.laneHeight ||
                                (_hasMelody &&
                                    event.localPosition.dy < laneTop)) {
                              if (time >= 0 &&
                                  time <= widget.performance.durationMs) {
                                widget.onSeek?.call(time.round());
                              }
                              return;
                            }
                            if (event.localPosition.dy < laneTop ||
                                event.localPosition.dy >=
                                    laneTop + _TimelinePainter.laneHeight) {
                              return;
                            }
                            final index = widget.performance
                                .firstNoteEndingAfter(time);
                            final notes = widget.performance.notes;
                            if (index < notes.length &&
                                notes[index].startMs <= time) {
                              widget.onNoteTap(index);
                            }
                          },
                          child: SingleChildScrollView(
                            controller: _scroll,
                            scrollDirection: Axis.horizontal,
                            physics: _centered && widget.playing
                                ? const NeverScrollableScrollPhysics()
                                : null,
                            child: SizedBox(
                              width: math.max(
                                _plotWidth,
                                _showingWholeRecording
                                    ? _plotWidth
                                    : widget.performance.durationMs * scale +
                                          (_centered ? _plotWidth : 12),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (widget.selection case final range?)
                        AnimatedBuilder(
                          animation: _scroll,
                          builder: (context, _) => Stack(
                            children: [
                              ?_marker(
                                start: true,
                                range: range,
                                scale: scale,
                                width: constraints.maxWidth,
                              ),
                              ?_marker(
                                start: false,
                                range: range,
                                scale: scale,
                                width: constraints.maxWidth,
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _TimelinePainter extends CustomPainter {
  _TimelinePainter({
    required this.performance,
    required this.playhead,
    required this.selection,
    required this.loopEnabled,
    required this.thresholds,
    required this.onNoteTap,
    required this.scrollOffset,
    required this.gutter,
    required this.scale,
    required this.wholeRecording,
    required this.minMidi,
    required this.maxMidi,
    required this.colors,
  }) : super(repaint: playhead);

  static const laneHeight = 40.0;
  static double laneTop(double height) => math.max(0, height - 66);

  final RecordingPerformance performance;
  final ValueNotifier<int> playhead;
  final ReportPlaybackRange? selection;
  final bool loopEnabled;
  final PitchThresholds thresholds;
  final ValueChanged<int> onNoteTap;
  final double scrollOffset;
  final double gutter;
  final double scale;
  final bool wholeRecording;
  final int minMidi;
  final int maxMidi;
  final ColorScheme colors;
  Size? _wholePathSize;
  Path? _wholePath;

  double _x(int ms) => gutter + ms * scale - scrollOffset;

  Iterable<int> _visibleNotes(Size size) sync* {
    final start = performance.firstNoteEndingAfter(scrollOffset / scale);
    for (var i = start; i < performance.notes.length; i++) {
      if (_x(performance.notes[i].startMs) >= size.width) break;
      yield i;
    }
  }

  bool _selected(PerformanceNote note) {
    final range = selection;
    return range != null &&
        note.startMs >= range.startMs &&
        note.endMs <= range.endMs;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final lane = laneTop(size.height);
    final plotHeight = math.max(0.0, lane - 22);
    double y(double midi) =>
        11 + plotHeight * (maxMidi - midi) / (maxMidi - minMidi);
    final grid = Paint()..color = colors.outlineVariant;
    final axis = colors.onSurfaceVariant;

    canvas.save();
    canvas.clipRect(Rect.fromLTRB(gutter, 0, size.width, size.height));
    final range = selection;
    if (range != null) {
      canvas.drawRect(
        Rect.fromLTRB(_x(range.startMs), 0, _x(range.endMs), lane + laneHeight),
        Paint()
          ..color = colors.primary.withValues(alpha: loopEnabled ? .15 : .07),
      );
    }
    final pitchStep = math.max(
      1,
      ((maxMidi - minMidi) * 25 / math.max(1, plotHeight)).ceil(),
    );
    for (var midi = minMidi; midi <= maxMidi; midi += pitchStep) {
      final row = y(midi.toDouble());
      canvas.drawLine(Offset(gutter, row), Offset(size.width, row), grid);
    }

    final baseTimeStep = scale < .05
        ? 5000
        : (scale < .1 ? 2000 : (scale < .3 ? 1000 : 500));
    final timeStep =
        (baseTimeStep * math.max(1, (44 / (scale * baseTimeStep)).ceil()))
            .toInt();
    for (
      var ms = math.max(0, (scrollOffset / scale / timeStep).ceil()) * timeStep;
      ms <= performance.durationMs && _x(ms) < size.width;
      ms += timeStep
    ) {
      final x = _x(ms);
      canvas.drawLine(
        Offset(x, lane + laneHeight),
        Offset(x, lane + laneHeight + 5),
        grid,
      );
      _label(
        canvas,
        performanceTime(ms, fractional: timeStep < 1000),
        Offset(x + 3, lane + laneHeight + 6),
        axis,
        10,
      );
    }

    final cursor = playhead.value;
    final trace = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2;
    final visibleStart = scrollOffset / scale;
    final visibleEnd = visibleStart + (size.width - gutter) / scale;
    for (final index in _visibleNotes(size)) {
      final note = performance.notes[index];
      final left = _x(note.startMs);
      final right = _x(note.endMs);
      final visibleLeft = math.max(left, gutter);
      final visibleRight = math.min(right, size.width);
      final playing = cursor >= note.startMs && cursor < note.endMs;
      final selected = _selected(note);
      final block = playing
          ? colors.primary
          : selected
          ? colors.secondaryContainer
          : colors.surfaceContainerHighest;
      canvas.drawRect(
        Rect.fromLTRB(left, lane + 2, right, lane + laneHeight - 2),
        Paint()..color = block,
      );
      canvas.drawLine(
        Offset(right, lane + 2),
        Offset(right, lane + laneHeight - 2),
        grid,
      );
      if (wholeRecording) continue;
      final label = _text(
        reportNoteName(note.midi),
        playing
            ? colors.onPrimary
            : selected
            ? colors.onSecondaryContainer
            : colors.onSurface,
        12,
      );
      if (visibleRight - visibleLeft >= label.width + 4) {
        label.paint(
          canvas,
          Offset(
            (visibleLeft + visibleRight - label.width) / 2,
            lane + (laneHeight - label.height) / 2,
          ),
        );
      }
      label.dispose();

      if (performance.melodyTrack.isNotEmpty) continue;
      for (final run in note.source.track) {
        final origin = note.source.startMs;
        if (run.isEmpty ||
            origin + run[run.length - 2] < visibleStart ||
            origin + run[0] > visibleEnd) {
          continue;
        }
        final first = math.max(
          0,
          _firstTrackPoint(run, visibleStart - origin) - 1,
        );
        Offset? previous;
        for (var i = first * 2; i + 1 < run.length; i += 2) {
          final time = origin + run[i];
          if (time < note.startMs || time > note.endMs) continue;
          final cents = run[i + 1].toDouble();
          final point = Offset(_x(time), y(note.midi + cents / 100));
          if (previous != null) {
            trace.color = pitchAccuracyColor(
              (run[i - 1] + cents) / 2,
              thresholds,
            );
            canvas.drawLine(previous, point, trace);
          } else if (run.length == 2) {
            trace.color = pitchAccuracyColor(cents, thresholds);
            canvas.drawCircle(point, 1, trace);
          }
          if (time > visibleEnd) break;
          previous = point;
        }
      }
    }

    final melody = performance.melodyTrack;
    if (wholeRecording) {
      if (_wholePathSize != size) {
        final path = Path();
        for (final run in melody) {
          path.moveTo(_x(run[0]), y(run[1] / 100));
          for (var i = 2; i < run.length; i += 2) {
            path.lineTo(_x(run[i]), y(run[i + 1] / 100));
          }
        }
        _wholePathSize = size;
        _wholePath = path;
      }
      canvas.drawPath(_wholePath!, trace..color = colors.primary);
    } else {
      for (
        var index = performance.firstMelodyRunEndingAt(visibleStart);
        index < melody.length && melody[index][0] <= visibleEnd;
        index++
      ) {
        final run = melody[index];
        final first = math.max(0, _firstTrackPoint(run, visibleStart) - 1);
        Offset? previous;
        for (var i = first * 2; i + 1 < run.length; i += 2) {
          final time = run[i];
          final midi = run[i + 1] / 100;
          final point = Offset(_x(time), y(midi));
          trace.color = pitchAccuracyColor(
            (midi - midi.round()) * 100,
            thresholds,
          );
          if (previous != null) {
            canvas.drawLine(previous, point, trace);
          } else if (run.length == 2) {
            canvas.drawCircle(point, 1, trace);
          }
          if (time > visibleEnd) break;
          previous = point;
        }
      }
    }

    final x = _x(cursor);
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, lane + laneHeight),
      Paint()
        ..color = colors.tertiary
        ..strokeWidth = 1.5,
    );
    if (range != null) {
      final marker = Paint()
        ..color = loopEnabled ? colors.primary : colors.onSurfaceVariant
        ..strokeWidth = 1.2;
      _drawMarker(canvas, _x(range.startMs), lane + laneHeight, -1, marker);
      _drawMarker(canvas, _x(range.endMs), lane + laneHeight, 1, marker);
    }
    canvas.restore();

    for (var midi = minMidi; midi <= maxMidi; midi += pitchStep) {
      _label(
        canvas,
        reportNoteName(midi),
        Offset(7, y(midi.toDouble()) - 6),
        axis,
        10,
      );
    }
    canvas.drawLine(Offset(gutter, 0), Offset(gutter, lane + laneHeight), grid);
  }

  int _firstTrackPoint(List<int> run, double relativeMs) {
    var low = 0;
    var high = run.length ~/ 2;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (run[middle * 2] < relativeMs) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  void _drawMarker(
    Canvas canvas,
    double x,
    double height,
    int direction,
    Paint pen,
  ) {
    canvas.drawLine(Offset(x, 0), Offset(x, height), pen);
    canvas.drawPath(
      Path()
        ..moveTo(x, 4)
        ..lineTo(x + direction * 12, 4)
        ..lineTo(x + direction * 12, 12)
        ..lineTo(x, 20)
        ..close(),
      pen,
    );
  }

  TextPainter _text(String label, Color color, double fontSize) => TextPainter(
    text: TextSpan(
      text: label,
      style: TextStyle(color: color, fontSize: fontSize),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();

  void _label(
    Canvas canvas,
    String label,
    Offset offset,
    Color color,
    double fontSize,
  ) {
    _text(label, color, fontSize)
      ..paint(canvas, offset)
      ..dispose();
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) {
    final lane = laneTop(size.height);
    if (wholeRecording) {
      return [
        CustomPainterSemantics(
          rect: Rect.fromLTRB(gutter, 0, size.width, lane),
          properties: const SemanticsProperties(
            label: '整曲音高轨迹',
            textDirection: TextDirection.ltr,
          ),
        ),
      ];
    }
    return [
      for (final index in _visibleNotes(size))
        CustomPainterSemantics(
          rect: Rect.fromLTRB(
            math.max(gutter, _x(performance.notes[index].startMs)),
            lane,
            math.min(size.width, _x(performance.notes[index].endMs)),
            lane + laneHeight,
          ),
          properties: SemanticsProperties(
            label:
                '${reportNoteName(performance.notes[index].midi)}，'
                '${performanceTime(performance.notes[index].startMs, fractional: true)}',
            textDirection: TextDirection.ltr,
            button: true,
            selected: _selected(performance.notes[index]),
            onTap: () => onNoteTap(index),
          ),
        ),
    ];
  };

  @override
  bool shouldRepaint(covariant _TimelinePainter oldDelegate) =>
      oldDelegate.performance != performance ||
      oldDelegate.playhead != playhead ||
      oldDelegate.selection != selection ||
      oldDelegate.loopEnabled != loopEnabled ||
      oldDelegate.thresholds != thresholds ||
      oldDelegate.scrollOffset != scrollOffset ||
      oldDelegate.gutter != gutter ||
      oldDelegate.scale != scale ||
      oldDelegate.wholeRecording != wholeRecording ||
      oldDelegate.minMidi != minMidi ||
      oldDelegate.maxMidi != maxMidi ||
      oldDelegate.colors != colors;
}
