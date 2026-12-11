import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/pitch_trace_controller.dart';
import '../controllers/reference_piano_controller.dart';
import '../models/pitch_reading.dart';
import '../models/pitch_trace_recording.dart';
import '../routes/app_routes.dart';
import '../utils/app_constants.dart';
import 'pitch_trace/pitch_canvas.dart';
import 'pitch_trace/recordings_sheet.dart';
import 'pitch_trace/recording_report_screen.dart';
import 'pitch_trace/pitch_viewport.dart';
import 'pitch_trace/side_piano.dart';

class PitchCanvasColors {
  const PitchCanvasColors({
    required this.canvasBg,
    required this.loadedCanvasBg,
    required this.gridRoot,
    required this.gridInScale,
    required this.gridOther,
    required this.labelRoot,
    required this.labelInScale,
    required this.labelOther,
    required this.separator,
    required this.emptyText,
    required this.scaleLabel,
    required this.tickLabel,
    required this.majorTick,
    required this.minorTick,
    required this.recordingMarker,
    required this.dotUnclear,
    required this.dotInTune,
    required this.dotSlightlyOff,
    required this.dotOff,
    required this.dotVeryOff,
    required this.playhead,
    required this.pitchLine,
    required this.pitchLineSoft,
    required this.pitchPoint,
    required this.pitchLowClarity,
    required this.directionUp,
    required this.directionDown,
    required this.directionFlat,
    required this.highlightNoteBg,
    required this.highlightNoteLine,
    required this.statusInTune,
    required this.statusSlightlyOff,
    required this.statusOff,
    required this.recordingIcon,
  });

  final Color canvasBg;
  final Color loadedCanvasBg;
  final Color gridRoot;
  final Color gridInScale;
  final Color gridOther;
  final Color labelRoot;
  final Color labelInScale;
  final Color labelOther;
  final Color separator;
  final Color emptyText;
  final Color scaleLabel;
  final Color tickLabel;
  final Color majorTick;
  final Color minorTick;
  final Color recordingMarker;
  final Color dotUnclear;
  final Color dotInTune;
  final Color dotSlightlyOff;
  final Color dotOff;
  final Color dotVeryOff;
  final Color playhead;
  final Color pitchLine;
  final Color pitchLineSoft;
  final Color pitchPoint;
  final Color pitchLowClarity;
  final Color directionUp;
  final Color directionDown;
  final Color directionFlat;
  final Color highlightNoteBg;
  final Color highlightNoteLine;
  final Color statusInTune;
  final Color statusSlightlyOff;
  final Color statusOff;
  final Color recordingIcon;

  factory PitchCanvasColors.fromColorScheme(ColorScheme cs) {
    return PitchCanvasColors(
      canvasBg: cs.surface,
      loadedCanvasBg: cs.surfaceContainerLow,
      gridRoot: cs.outlineVariant,
      gridInScale: cs.outlineVariant.withValues(alpha: 0.7),
      gridOther: cs.outlineVariant.withValues(alpha: 0.4),
      labelRoot: cs.onSurfaceVariant,
      labelInScale: cs.onSurface,
      labelOther: cs.outlineVariant,
      separator: cs.outlineVariant.withValues(alpha: 0.5),
      emptyText: cs.outline,
      scaleLabel: cs.onSurface.withValues(alpha: 0.4),
      tickLabel: cs.outline,
      majorTick: cs.outlineVariant,
      minorTick: cs.outlineVariant.withValues(alpha: 0.5),
      recordingMarker: cs.error.withValues(alpha: 0.7),
      dotUnclear: cs.outlineVariant,
      dotInTune: cs.primary,
      dotSlightlyOff: Colors.amber,
      dotOff: Colors.orange,
      dotVeryOff: cs.error,
      playhead: cs.primary,
      pitchLine: cs.primary,
      pitchLineSoft: cs.primary.withValues(alpha: 0.62),
      pitchPoint: cs.primary,
      pitchLowClarity: cs.outline,
      directionUp: Colors.deepOrange,
      directionDown: Colors.blueAccent,
      directionFlat: cs.primary,
      highlightNoteBg: cs.primaryContainer.withValues(alpha: 0.55),
      highlightNoteLine: cs.primary.withValues(alpha: 0.45),
      statusInTune: cs.primary,
      statusSlightlyOff: Colors.amber,
      statusOff: Colors.deepOrange,
      recordingIcon: cs.error.withValues(alpha: 0.7),
    );
  }
}

const _globalMinMidi = 36.0;
const _globalMaxMidi = 108.0;

class PitchTraceScreen extends StatefulWidget {
  const PitchTraceScreen({super.key, this.isActive = true});
  final bool isActive;
  @override
  State<PitchTraceScreen> createState() => _PitchTraceScreenState();
}

class _PitchTraceScreenState extends State<PitchTraceScreen> {
  PianoMode _pianoMode = PianoMode.single;
  double? _browseAnchorMs;
  double _verticalOffsetSemitones = 0;
  int? _recordingStartMs;
  String? _loadedRecordingPath;
  bool _isPinching = false;
  double _pinchStartVisibleDurationMs =
      PitchTraceController.defaultVisibleDurationMs;
  double _pinchStartMidiSpan = PitchTraceController.defaultMidiSpan;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<PitchTraceController>().loadRecordings();
      }
    });
  }

  void _followLatest() {
    _browseAnchorMs = null;
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<PitchTraceController>();
    final piano = context.watch<ReferencePianoController>();
    final routeIsCurrent = ModalRoute.isCurrentOf(context) ?? true;
    final noteMargin = piano.visible
        ? PitchViewport.pianoWidth
        : PitchViewport.noteMargin;
    final colorScheme = Theme.of(context).colorScheme;
    final canvasColors = PitchCanvasColors.fromColorScheme(colorScheme);

    final loadedPath = controller.loadedRecordingPath;
    final hasLoadedRecording = loadedPath != null;
    final history = hasLoadedRecording
        ? controller.loadedRecordingHistory
        : controller.history;
    final recordingStart = controller.recordingStartTimestampMs;
    if (_recordingStartMs != recordingStart ||
        _loadedRecordingPath != loadedPath ||
        (controller.isPlaying && !controller.isPaused)) {
      _followLatest();
      _recordingStartMs = recordingStart;
      _loadedRecordingPath = loadedPath;
    }

    final timelineStart = hasLoadedRecording
        ? controller.loadedRecordingStartMs
        : recordingStart;
    final liveEnd = controller.recordingTimestampMs;
    final historyEnd = history.isEmpty ? null : history.last.timestampMillis;
    final timelineEnd = hasLoadedRecording
        ? controller.playbackDurationMs > 0
              ? controller.loadedRecordingStartMs +
                    controller.playbackDurationMs
              : historyEnd ?? timelineStart
        : liveEnd ?? historyEnd;
    final playheadMs = controller.hasPlaybackPosition
        ? controller.loadedRecordingStartMs + controller.playbackPositionMs
        : controller.isRunning
        ? liveEnd
        : null;
    final followAnchor = playheadMs ?? timelineEnd;
    final browseStart = timelineStart == null || timelineEnd == null
        ? null
        : hasLoadedRecording
        ? timelineStart
        : math.max(timelineStart, timelineEnd - AppConstants.historyWindowMs);

    if (_browseAnchorMs != null && browseStart != null && timelineEnd != null) {
      _browseAnchorMs = _browseAnchorMs!
          .clamp(browseStart, timelineEnd)
          .toDouble();
    }
    final anchor = _browseAnchorMs?.round() ?? followAnchor;
    final visibleDurationMs = controller.visibleDurationMs;
    final timeline = anchor == null
        ? null
        : PitchTimeline(
            anchorMs: anchor,
            durationMs: visibleDurationMs.toInt(),
          );
    final currentPitchReading = _currentPitchReading(
      controller,
      history,
      hasLoadedRecording ? playheadMs ?? anchor : anchor,
    );
    final hasCurrentPitch = currentPitchReading?.hasPitch ?? false;

    final highlightedMidi = hasCurrentPitch
        ? currentPitchReading!.midiNumberFor(controller.referenceA4Hz)
        : null;

    final hasLatestRecording = controller.latestRecordingPath != null;
    final recordings = controller.recordings;
    final midiSpan = controller.midiSpan;

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final canvasH = constraints.maxHeight;
                final canvasW = constraints.maxWidth;
                final effectiveCenterMidi = controller.centerMidi.toDouble();
                final effectiveMinMidi = effectiveCenterMidi - midiSpan / 2;
                final effectiveMaxMidi = effectiveCenterMidi + midiSpan / 2;
                final minBrowseMidi = math.min(
                  effectiveMinMidi,
                  piano.visible ? 21.0 : _globalMinMidi,
                );
                final maxBrowseMidi = math.max(
                  effectiveMaxMidi,
                  piano.visible ? 109.0 : _globalMaxMidi,
                );
                final viewport = PitchViewport(
                  minMidi: effectiveMinMidi + _verticalOffsetSemitones,
                  maxMidi: effectiveMaxMidi + _verticalOffsetSemitones,
                );
                final semitonesPerPixel = midiSpan / canvasH;

                return Stack(
                  children: [
                    GestureDetector(
                      onScaleStart: (details) {
                        if (details.pointerCount >= 2) {
                          _beginPinchZoom(controller);
                        } else {
                          _isPinching = false;
                        }
                      },
                      behavior: HitTestBehavior.opaque,
                      onScaleUpdate: (details) {
                        if ((timeline == null && !piano.visible) ||
                            (controller.isPlaying && !controller.isPaused)) {
                          return;
                        }
                        setState(() {
                          if (details.pointerCount >= 2) {
                            if (!_isPinching) {
                              _beginPinchZoom(controller);
                            }
                            final hScale = _dampedPinchScale(
                              details.horizontalScale,
                            );
                            final vScale = _dampedPinchScale(
                              details.verticalScale,
                            );
                            final newDuration =
                                (_pinchStartVisibleDurationMs / hScale).clamp(
                                  3000.0,
                                  30000.0,
                                );
                            controller.setVisibleDurationMs(newDuration);

                            final newSpan = (_pinchStartMidiSpan / vScale)
                                .clamp(12.0, 48.0);
                            controller.setMidiSpan(newSpan);
                            // Changing the span at A0/C8 must not expose blank octaves.
                            final halfSpan = controller.midiSpan / 2;
                            _verticalOffsetSemitones = _verticalOffsetSemitones
                                .clamp(
                                  math.min(
                                    0.0,
                                    minBrowseMidi -
                                        controller.centerMidi +
                                        halfSpan,
                                  ),
                                  math.max(
                                    0.0,
                                    maxBrowseMidi -
                                        controller.centerMidi -
                                        halfSpan,
                                  ),
                                );
                          } else {
                            _isPinching = false;
                            final dx = details.focalPointDelta.dx;
                            final plotWidth = canvasW - noteMargin;
                            if (dx != 0 &&
                                plotWidth > 0 &&
                                followAnchor != null &&
                                browseStart != null &&
                                timelineEnd != null) {
                              final current = _browseAnchorMs ?? followAnchor;
                              final next =
                                  (current - dx * visibleDurationMs / plotWidth)
                                      .clamp(browseStart, timelineEnd);
                              _browseAnchorMs = (next - followAnchor).abs() < 1
                                  ? null
                                  : next.toDouble();
                            }
                            _verticalOffsetSemitones +=
                                details.focalPointDelta.dy * semitonesPerPixel;
                            _verticalOffsetSemitones = _verticalOffsetSemitones
                                .clamp(
                                  minBrowseMidi - effectiveMinMidi,
                                  maxBrowseMidi - effectiveMaxMidi,
                                );
                          }
                        });
                      },
                      onScaleEnd: (details) {
                        _isPinching = false;
                      },
                      child: CustomPaint(
                        painter: PitchCanvasPainter(
                          history: history,
                          timeline: timeline,
                          playheadMs: playheadMs,
                          verticalOffsetSemitones: _verticalOffsetSemitones,
                          isRunning: controller.isRunning,
                          scale: controller.scale,
                          hasLoadedRecording: hasLoadedRecording,
                          colors: canvasColors,
                          minMidi: effectiveMinMidi,
                          maxMidi: effectiveMaxMidi,
                          referenceA4Hz: controller.referenceA4Hz,
                          highlightedMidi: highlightedMidi,
                          greenThresholdCents: controller.greenThresholdCents,
                          yellowThresholdCents: controller.yellowThresholdCents,
                          noteMargin: noteMargin,
                          showNoteLabels: !piano.visible,
                        ),
                        size: Size.infinite,
                      ),
                    ),
                    if (_browseAnchorMs != null && !controller.isPlaying)
                      Positioned(
                        right: 12,
                        bottom: 12,
                        child: _FloatingButton(
                          icon: Icons.skip_next,
                          label: '最新',
                          onTap: () => setState(_followLatest),
                        ),
                      ),
                    if (_verticalOffsetSemitones.abs() > 0.5)
                      Positioned(
                        right: 12,
                        top: 88,
                        child: _FloatingButton(
                          icon: Icons.vertical_align_center,
                          label: '居中',
                          onTap: () {
                            setState(() {
                              _verticalOffsetSemitones = 0;
                            });
                          },
                        ),
                      ),
                    if (piano.visible)
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        width: PitchViewport.pianoWidth,
                        child: SidePiano(
                          key: const ValueKey('side-piano'),
                          viewport: viewport,
                          mode: _pianoMode,
                          highlightedMidi: highlightedMidi,
                          isLoading: piano.isLoading,
                          enabled:
                              piano.isReady &&
                              widget.isActive &&
                              routeIsCurrent,
                          onNotesChanged: (pressed, released) =>
                              piano.changeNotes(
                                pressed: pressed,
                                released: released,
                                referenceA4Hz: controller.referenceA4Hz,
                                gain: _pianoMode == PianoMode.single ? 1 : .55,
                              ),
                        ),
                      ),
                    Positioned(
                      left: piano.visible ? noteMargin : 0,
                      right: 0,
                      top: 0,
                      child: _PitchRulerOverlay(
                        reading: currentPitchReading,
                        referenceA4Hz: controller.referenceA4Hz,
                        onSettingsTap: () => _openSettings(context),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          TimeAxis(
            timeline: timeline,
            recordingStartMs: timelineStart,
            recordingEndMs: timelineEnd,
            playheadMs: playheadMs,
            colors: canvasColors,
            noteMargin: noteMargin,
          ),
          if (controller.errorMessage != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              child: Text(
                controller.errorMessage!,
                style: TextStyle(color: colorScheme.error, fontSize: 12),
              ),
            ),
          if (piano.visible && piano.errorMessage != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              child: Text(
                piano.errorMessage!,
                style: TextStyle(color: colorScheme.error, fontSize: 12),
              ),
            ),
          if (piano.visible)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SegmentedButton<PianoMode>(
                  showSelectedIcon: false,
                  segments: [
                    for (final mode in PianoMode.values)
                      ButtonSegment(value: mode, label: Text(mode.label)),
                  ],
                  selected: {_pianoMode},
                  onSelectionChanged: (selection) =>
                      setState(() => _pianoMode = selection.single),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
            child: Row(
              children: [
                _PianoToggleButton(
                  visible: piano.visible,
                  onTap: () {
                    if (piano.visible) {
                      // Return to the old viewport bounds when closing the piano.
                      setState(() {
                        final minMidi = controller.centerMidi - midiSpan / 2;
                        final maxMidi = controller.centerMidi + midiSpan / 2;
                        _verticalOffsetSemitones = _verticalOffsetSemitones
                            .clamp(
                              math.min(0.0, _globalMinMidi - minMidi),
                              math.max(0.0, _globalMaxMidi - maxMidi),
                            );
                      });
                    }
                    piano.toggle();
                  },
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildRecordingArea(
                    controller,
                    hasLatestRecording,
                    recordings,
                  ),
                ),
                if (!controller.isRunning) const SizedBox(width: 12),
                if (controller.isRunning) ...[
                  _PauseRecordButton(
                    isPaused: controller.isRecordingPaused,
                    onTap: () {
                      final ctrl = context.read<PitchTraceController>();
                      if (controller.isRecordingPaused) {
                        ctrl.resumeRecording();
                        setState(_followLatest);
                      } else {
                        ctrl.pauseRecording();
                      }
                    },
                  ),
                  const SizedBox(width: 10),
                ],
                _MicButton(
                  isRunning: controller.isRunning,
                  isBusy: controller.isBusy,
                  onTap: () => context.read<PitchTraceController>().toggle(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecordingArea(
    PitchTraceController controller,
    bool hasLatestRecording,
    List<PitchTraceRecording> recordings,
  ) {
    if (controller.isPlaying && !controller.isRunning) {
      return RecordingPlaybackBar(
        name: controller.playingName ?? '录音',
        isPaused: controller.isPaused,
        positionMs: controller.playbackPositionMs,
        totalMs: controller.playbackDurationMs,
        onPause: () => controller.pausePlayingRecording(),
        onResume: () => controller.resumePlayingRecording(),
        onStop: () => controller.stopPlayback(),
        onSeek: (v) {
          setState(_followLatest);
          controller.seekPlayback(v.round());
        },
      );
    }

    if (!controller.isRunning && hasLatestRecording && !controller.isPlaying) {
      return LatestRecordingChip(
        name: controller.latestRecordingPath == null
            ? '录音'
            : controller.recordingDisplayName(controller.latestRecordingPath!),
        isPlaying: controller.isPlaying,
        playingPath: controller.playingPath,
        latestPath: controller.latestRecordingPath ?? '',
        onPlay: () => controller.playRecording(controller.latestRecordingPath!),
        onStop: () => controller.stopPlayback(),
        onReport: controller.reports == null
            ? null
            : () => Navigator.pushNamed(
                context,
                AppRoutes.recordingReport,
                arguments: RecordingReportSource.audio(
                  controller.latestRecordingPath!,
                ),
              ),
        onViewAll: recordings.isNotEmpty
            ? () => _showRecordingsList(context)
            : null,
      );
    }

    if (!controller.isRunning && !hasLatestRecording) {
      return OutlinedButton.icon(
        onPressed: () => _showRecordingsList(context),
        icon: const Icon(Icons.library_music_outlined, size: 16),
        label: const Text('录音记录', style: TextStyle(fontSize: 13)),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 16),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  void _beginPinchZoom(PitchTraceController controller) {
    _isPinching = true;
    _pinchStartVisibleDurationMs = controller.visibleDurationMs;
    _pinchStartMidiSpan = controller.midiSpan;
  }

  double _dampedPinchScale(double rawScale) {
    if (rawScale <= 0) return 1;
    const damping = 0.55;
    return math.pow(rawScale, damping).toDouble();
  }

  PitchReading? _currentPitchReading(
    PitchTraceController controller,
    List<PitchReading> history,
    int? cursorTs,
  ) {
    final liveReading = controller.reading;
    if (controller.isRunning && _browseAnchorMs == null) {
      return (liveReading?.hasPitch ?? false) ? liveReading : null;
    }

    if (history.isEmpty || cursorTs == null) return null;
    final index = firstPitchReadingAtOrAfter(history, cursorTs + 1) - 1;
    if (index < 0) return null;
    final point = history[index];
    return cursorTs - point.timestampMillis <= maxPitchTraceGapMs
        ? point
        : null;
  }

  void _openSettings(BuildContext context) {
    Navigator.pushNamed(context, AppRoutes.pitchTraceSettings);
  }

  void _showRecordingsList(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
      ),
      builder: (_) => const RecordingsListSheet(),
    );
  }
}

class _PianoToggleButton extends StatelessWidget {
  const _PianoToggleButton({required this.visible, required this.onTap});
  final bool visible;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: visible ? '收起钢琴' : '显示钢琴',
      child: Semantics(
        button: true,
        toggled: visible,
        label: '侧边钢琴开关',
        onLongPressHint: '查看音源许可',
        child: SizedBox(
          width: 44,
          height: 44,
          child: Material(
            color: visible ? cs.primaryContainer : cs.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(color: visible ? cs.primary : cs.outlineVariant),
            ),
            child: InkWell(
              key: const ValueKey('piano-toggle'),
              borderRadius: BorderRadius.circular(8),
              onTap: onTap,
              onLongPress: () =>
                  showLicensePage(context: context, applicationName: '练琴乐时'),
              child: Icon(
                Icons.piano_outlined,
                size: 22,
                color: visible ? cs.onPrimaryContainer : cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FloatingButton extends StatelessWidget {
  const _FloatingButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 18),
      label: Text(label),
      style: FilledButton.styleFrom(
        minimumSize: const Size(44, 36),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
      ),
    );
  }
}

class _PitchRulerOverlay extends StatelessWidget {
  const _PitchRulerOverlay({
    required this.reading,
    required this.referenceA4Hz,
    required this.onSettingsTap,
  });

  final PitchReading? reading;
  final double referenceA4Hz;
  final VoidCallback onSettingsTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasPitch = reading?.hasPitch ?? false;
    final noteText = hasPitch ? reading!.noteLabelFor(referenceA4Hz) : '--';
    final freqText = hasPitch
        ? '${reading!.frequency.toStringAsFixed(1)}Hz'
        : '--Hz';

    return SizedBox(
      height: pitchRulerHeight,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              colorScheme.surface.withValues(alpha: 0.90),
              colorScheme.surface.withValues(alpha: 0.66),
              colorScheme.surface.withValues(alpha: 0.0),
            ],
          ),
        ),
        child: Stack(
          children: [
            Positioned(
              left: 52,
              right: 52,
              top: 4,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                    child: Text(
                      noteText,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: hasPitch
                            ? colorScheme.primary
                            : colorScheme.outline,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      freqText,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: hasPitch
                            ? colorScheme.onSurface
                            : colorScheme.outline,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              right: 6,
              top: 0,
              child: IconButton(
                onPressed: onSettingsTap,
                icon: const Icon(Icons.settings_outlined, size: 22),
                tooltip: '听音设置',
                style: IconButton.styleFrom(
                  backgroundColor: colorScheme.surface.withValues(alpha: 0.74),
                  minimumSize: const Size(40, 40),
                  padding: EdgeInsets.zero,
                ),
              ),
            ),
            Positioned(
              left: 10,
              right: 10,
              top: 32,
              height: 46,
              child: CustomPaint(
                painter: _PitchRulerPainter(
                  reading: reading,
                  referenceA4Hz: referenceA4Hz,
                  colorScheme: colorScheme,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PitchRulerPainter extends CustomPainter {
  const _PitchRulerPainter({
    required this.reading,
    required this.referenceA4Hz,
    required this.colorScheme,
  });

  final PitchReading? reading;
  final double referenceA4Hz;
  final ColorScheme colorScheme;

  @override
  void paint(Canvas canvas, Size size) {
    final baselineY = size.height * 0.58;
    final centerX = size.width / 2;
    final baselinePaint = Paint()
      ..color = colorScheme.outlineVariant.withValues(alpha: 0.72)
      ..strokeWidth = 1.1;
    canvas.drawLine(
      Offset(0, baselineY),
      Offset(size.width, baselineY),
      baselinePaint,
    );

    final current = reading;
    if (current?.hasPitch ?? false) {
      _drawTicks(canvas, size, baselineY, current!);
    }

    _drawCenterMarker(canvas, baselineY, centerX);
  }

  void _drawTicks(
    Canvas canvas,
    Size size,
    double baselineY,
    PitchReading current,
  ) {
    const visibleSemitones = 2.8;
    final centerX = size.width / 2;
    final pixelsPerSemitone = size.width / visibleSemitones;
    final currentMidi = _midiValue(current.frequency);
    final nearestMidi = current.midiNumberFor(referenceA4Hz);
    final firstStep = ((currentMidi - visibleSemitones / 2) * 10).floor();
    final lastStep = ((currentMidi + visibleSemitones / 2) * 10).ceil();

    for (var step = firstStep; step <= lastStep; step++) {
      final tickMidi = step / 10.0;
      final x = centerX + (tickMidi - currentMidi) * pixelsPerSemitone;
      if (x < -20 || x > size.width + 20) continue;

      final isSemitone = step % 10 == 0;
      final isMiddleTick = step % 5 == 0;
      final tickHeight = isSemitone
          ? 15.0
          : isMiddleTick
          ? 10.0
          : 6.0;
      final midi = step ~/ 10;
      final isNearest = isSemitone && midi == nearestMidi;
      final tickPaint = Paint()
        ..color = isNearest
            ? colorScheme.primary
            : isSemitone
            ? colorScheme.onSurfaceVariant.withValues(alpha: 0.82)
            : colorScheme.outlineVariant.withValues(alpha: 0.72)
        ..strokeWidth = isNearest ? 1.8 : (isSemitone ? 1.2 : 0.7);

      canvas.drawLine(
        Offset(x, baselineY - tickHeight),
        Offset(x, baselineY + tickHeight * 0.42),
        tickPaint,
      );

      if (isSemitone) {
        _drawNoteLabel(canvas, size, x, midi, isNearest);
      }
    }
  }

  void _drawNoteLabel(
    Canvas canvas,
    Size size,
    double x,
    int midi,
    bool isNearest,
  ) {
    final label = '${noteNames[midi % 12]}${midi ~/ 12 - 1}';
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: isNearest
              ? colorScheme.primary
              : colorScheme.onSurfaceVariant.withValues(alpha: 0.82),
          fontSize: isNearest ? 11 : 10,
          fontWeight: isNearest ? FontWeight.w800 : FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    );
    tp.layout();
    if (x < tp.width / 2 + 2 || x > size.width - tp.width / 2 - 2) {
      return;
    }
    tp.paint(canvas, Offset(x - tp.width / 2, 0));
  }

  void _drawCenterMarker(Canvas canvas, double baselineY, double centerX) {
    final markerPaint = Paint()
      ..color = colorScheme.primary
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(centerX, baselineY - 13),
      Offset(centerX, baselineY + 13),
      markerPaint,
    );

    final arrowTipY = baselineY - 16;
    final triangle = Path()
      ..moveTo(centerX, arrowTipY)
      ..lineTo(centerX - 4, arrowTipY - 5)
      ..lineTo(centerX + 4, arrowTipY - 5)
      ..close();
    canvas.drawPath(triangle, Paint()..color = colorScheme.primary);
  }

  double _midiValue(double frequency) {
    final cleanReference = referenceA4Hz > 0
        ? referenceA4Hz
        : defaultReferenceA4Hz;
    return 69 + 12 * math.log(frequency / cleanReference) / math.ln2;
  }

  @override
  bool shouldRepaint(covariant _PitchRulerPainter oldDelegate) {
    return oldDelegate.reading != reading ||
        oldDelegate.referenceA4Hz != referenceA4Hz ||
        oldDelegate.colorScheme != colorScheme;
  }
}

class _MicButton extends StatefulWidget {
  const _MicButton({
    required this.isRunning,
    required this.isBusy,
    required this.onTap,
  });

  final bool isRunning;
  final bool isBusy;
  final VoidCallback onTap;

  @override
  State<_MicButton> createState() => _MicButtonState();
}

class _MicButtonState extends State<_MicButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  late final Animation<double> _pulseAnim;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _pulseAnim = Tween<double>(
      begin: 1.0,
      end: 1.12,
    ).animate(CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant _MicButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isRunning != widget.isRunning ||
        oldWidget.isBusy != widget.isBusy) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    if (widget.isRunning && !widget.isBusy) {
      _pulseCtrl.repeat(reverse: true);
    } else {
      _pulseCtrl.stop();
      _pulseCtrl.value = 0;
    }
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final btnColor = widget.isRunning
        ? colorScheme.error
        : colorScheme.onSurface;
    final btnInk = widget.isRunning ? colorScheme.onError : colorScheme.surface;
    final ringColor = widget.isRunning
        ? colorScheme.error
        : colorScheme.primary;

    return SizedBox(
      width: 60,
      height: 60,
      child: AnimatedBuilder(
        animation: _pulseAnim,
        builder: (context, child) {
          final scale = _pulseAnim.value;
          final ringOpacity = widget.isRunning
              ? 0.2 * (scale - 1.0) / 0.12
              : 0.0;
          return Stack(
            alignment: Alignment.center,
            children: [
              // Breathing ring
              if (widget.isRunning && !widget.isBusy)
                Transform.scale(
                  scale: scale * 1.15,
                  child: Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: ringColor.withValues(alpha: ringOpacity),
                        width: 2.5,
                      ),
                    ),
                  ),
                ),
              // Main button
              Transform.scale(
                scale: scale,
                child: SizedBox(
                  width: 52,
                  height: 52,
                  child: Material(
                    color: btnColor,
                    shape: const CircleBorder(),
                    elevation: 0,
                    child: InkWell(
                      onTap: widget.isBusy ? null : widget.onTap,
                      customBorder: const CircleBorder(),
                      child: Center(
                        child: widget.isBusy
                            ? SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: btnInk,
                                ),
                              )
                            : Icon(
                                widget.isRunning ? Icons.stop : Icons.mic,
                                color: btnInk,
                                size: 26,
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PauseRecordButton extends StatelessWidget {
  const _PauseRecordButton({required this.isPaused, required this.onTap});

  final bool isPaused;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 44,
      height: 44,
      child: Material(
        color: isPaused
            ? Theme.of(context).colorScheme.onSurface
            : Theme.of(context).colorScheme.surfaceContainerHighest,
        shape: const CircleBorder(),
        elevation: 0,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Center(
            child: Icon(
              isPaused ? Icons.play_arrow : Icons.pause,
              color: isPaused
                  ? Theme.of(context).colorScheme.surface
                  : Theme.of(context).colorScheme.onSurface,
              size: 24,
            ),
          ),
        ),
      ),
    );
  }
}
