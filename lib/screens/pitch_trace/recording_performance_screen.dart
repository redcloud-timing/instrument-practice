import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../controllers/pitch_trace_controller.dart';
import '../../models/recording_performance.dart';
import '../../models/recording_report.dart';
import 'performance_timeline.dart';
import 'pitch_accuracy_colors.dart';

class RecordingPerformanceScreen extends StatefulWidget {
  const RecordingPerformanceScreen({super.key, required this.report});

  final RecordingReport report;

  @override
  State<RecordingPerformanceScreen> createState() =>
      _RecordingPerformanceScreenState();
}

enum _PlaybackState { idle, playing, paused }

class _RecordingPerformanceScreenState
    extends State<RecordingPerformanceScreen> {
  late final _performance = RecordingPerformance(widget.report.analysis);
  late final PitchTraceController _controller;
  late final StreamSubscription<void> _completion;
  final _playhead = ValueNotifier<int>(0);

  var _state = _PlaybackState.idle;
  var _busy = false;
  var _checkingPosition = false;
  var _revision = 0;
  var _playbackStartMs = 0;
  Timer? _clock;
  int? _firstNote;
  ReportPlaybackRange? _selection;
  ReportPlaybackRange? _playingLoop;
  bool _loopEnabled = false;

  String? get _path =>
      _controller.audioPathForReport(widget.report.summary.audioName);

  ReportPlaybackRange? get _loopRange => _loopEnabled ? _selection : null;

  @override
  void initState() {
    super.initState();
    _controller = context.read<PitchTraceController>();
    _completion = _controller.onExcerptComplete.listen((_) {
      if (!mounted || (_state == _PlaybackState.idle && !_busy)) return;
      if (_state == _PlaybackState.playing &&
          _playingLoop == null &&
          _performance.durationMs - _playhead.value <= 100) {
        _playhead.value = _performance.durationMs;
      }
      _endPlayback();
    });
  }

  void _selectNote(int index) {
    if (_busy) return;
    final first = _firstNote;
    final notes = _performance.notes;
    setState(() {
      _firstNote = first == null ? index : null;
      _selection = (
        startMs: notes[math.min(first ?? index, index)].startMs,
        endMs: notes[math.max(first ?? index, index)].endMs,
      );
    });
    _refreshLoop();
  }

  void _clearSelection() {
    setState(() {
      _selection = null;
      _firstNote = null;
      _loopEnabled = false;
    });
    _refreshLoop();
  }

  void _moveMarker(ReportPlaybackRange range) {
    setState(() {
      _selection = range;
      _firstNote = null;
    });
  }

  void _toggleLoop() {
    setState(() => _loopEnabled = !_loopEnabled);
    _refreshLoop();
  }

  void _refreshLoop() {
    if (_state == _PlaybackState.playing && _playingLoop != _loopRange) {
      unawaited(_control(() => _startPlayback(_playhead.value)));
    }
  }

  int _positionIn(ReportPlaybackRange? loop, int position) {
    if (loop != null && (position < loop.startMs || position >= loop.endMs)) {
      return loop.startMs;
    }
    return position;
  }

  Future<void> _startPlayback(
    int position, {
    bool rememberStart = false,
  }) async {
    final path = _path;
    if (path == null) throw StateError('Recording is unavailable');
    final loop = _loopRange;
    final start = _positionIn(
      loop,
      position < _performance.durationMs ? position : 0,
    );
    final request = ++_revision;
    _clock?.cancel();
    if (rememberStart) _playbackStartMs = start;
    await _controller.playReportAudio(
      path,
      ranges: loop == null ? null : [loop],
      loop: loop != null,
      initialPositionMs: start - (loop?.startMs ?? 0),
      fadeEdges: loop == null,
    );
    if (!mounted || request != _revision) return;
    _playingLoop = loop;
    _playhead.value = start;
    setState(() => _state = _PlaybackState.playing);
    _clock = Timer.periodic(const Duration(milliseconds: 33), (_) {
      if (_state == _PlaybackState.playing && !_busy) {
        unawaited(_readPosition());
      }
    });
  }

  Future<void> _readPosition() async {
    if (_checkingPosition) return;
    _checkingPosition = true;
    final request = _revision;
    final loop = _playingLoop;
    try {
      final position = await _controller.reportAudioPosition();
      if (mounted &&
          request == _revision &&
          position != null &&
          _state == _PlaybackState.playing) {
        _playhead.value = (position + (loop?.startMs ?? 0)).clamp(
          loop?.startMs ?? 0,
          loop?.endMs ?? _performance.durationMs,
        );
      }
    } catch (_) {
      if (mounted && request == _revision) {
        await _control(() async => throw StateError('Playback position lost'));
      }
    } finally {
      _checkingPosition = false;
    }
  }

  Future<void> _playPause() => _control(() async {
    switch (_state) {
      case _PlaybackState.idle:
        await _startPlayback(_playhead.value, rememberStart: true);
      case _PlaybackState.playing:
        final request = ++_revision;
        await _controller.pauseReportAudio();
        final position = await _controller.reportAudioPosition();
        if (!mounted || request != _revision) return;
        if (position != null) {
          _playhead.value = (position + (_playingLoop?.startMs ?? 0)).clamp(
            0,
            _performance.durationMs,
          );
        }
        setState(() => _state = _PlaybackState.paused);
      case _PlaybackState.paused:
        if (_playingLoop != _loopRange) {
          await _startPlayback(_playhead.value);
          return;
        }
        final request = _revision;
        final position = _positionIn(_playingLoop, _playhead.value);
        if (position != _playhead.value) {
          await _controller.seekReportAudio(position - _playingLoop!.startMs);
          if (!mounted || request != _revision) return;
          _playhead.value = position;
        }
        await _controller.resumeReportAudio();
        if (mounted && request == _revision) {
          setState(() => _state = _PlaybackState.playing);
        }
    }
  });

  Future<void> _seek(int position) => _control(() async {
    final loop = _playingLoop;
    final target = _state == _PlaybackState.playing
        ? _positionIn(loop, position)
        : position;
    final request = ++_revision;
    if (_state != _PlaybackState.idle &&
        (loop == null || (target >= loop.startMs && target < loop.endMs))) {
      await _controller.seekReportAudio(target - (loop?.startMs ?? 0));
    }
    if (mounted && request == _revision) _playhead.value = target;
  });

  Future<void> _stop() => _control(() async {
    _endPlayback();
    _playhead.value = _playbackStartMs;
    await _controller.stopReportAudio();
  });

  Future<void> _control(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (!mounted) return;
      _endPlayback();
      await _controller.stopReportAudio().catchError((Object _) {});
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('无法回听这份录音。')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _endPlayback() {
    _revision++;
    _clock?.cancel();
    _clock = null;
    _playingLoop = null;
    setState(() => _state = _PlaybackState.idle);
  }

  @override
  void dispose() {
    _clock?.cancel();
    unawaited(_completion.cancel());
    if (_state != _PlaybackState.idle || _busy) {
      unawaited(_controller.stopReportAudio().catchError((Object _) {}));
    }
    _playhead.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selection = _selection;
    final hasAudio = _path != null && _performance.durationMs > 0;
    final theme = Theme.of(context);
    final thresholds = context.select<PitchTraceController, PitchThresholds>(
      (controller) => (
        green: controller.greenThresholdCents,
        orange: controller.yellowThresholdCents,
      ),
    );
    final playing = _state == _PlaybackState.playing;
    final paused = _state == _PlaybackState.paused;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.report.analysis.usesStereoMelody ? '连续音高轨迹' : '演奏回放',
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: PerformanceTimeline(
                  performance: _performance,
                  playhead: _playhead,
                  selection: selection,
                  loopEnabled: _loopEnabled,
                  playing: playing,
                  thresholds: thresholds,
                  onNoteTap: _selectNote,
                  onSeek: hasAudio && !_busy ? _seek : null,
                  onRangeChanged: _busy ? null : _moveMarker,
                  onRangeChangeEnd: _refreshLoop,
                ),
              ),
              if (selection != null)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${performanceTime(selection.startMs, fractional: true)}'
                        '–${performanceTime(selection.endMs, fractional: true)}',
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    IconButton(
                      tooltip: '清除选区',
                      onPressed: _busy ? null : _clearSelection,
                      icon: const Icon(Icons.clear),
                    ),
                  ],
                ),
              if (!hasAudio)
                const Text('原录音已移除，仍可查看报告中的音高轨迹。')
              else ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: ValueListenableBuilder(
                    valueListenable: _playhead,
                    builder: (context, position, _) => Text(
                      '${performanceTime(position, fractional: true)}'
                      ' / ${performanceTime(_performance.durationMs, fractional: true)}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ),
                if (_firstNote != null)
                  Text('再点一个音符确定选区', style: theme.textTheme.bodySmall)
                else if (_performance.notes.isEmpty)
                  Text('没有检测到音高', style: theme.textTheme.bodySmall),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : _playPause,
                      icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                      label: Text(
                        playing
                            ? '暂停'
                            : paused
                            ? '继续播放'
                            : '播放',
                      ),
                    ),
                    IconButton(
                      tooltip: '停止',
                      onPressed: _busy || _state == _PlaybackState.idle
                          ? null
                          : _stop,
                      icon: const Icon(Icons.stop),
                    ),
                    FilterChip(
                      avatar: const Icon(Icons.repeat, size: 18),
                      label: const Text('循环'),
                      selected: _loopEnabled,
                      onSelected: _busy || selection == null
                          ? null
                          : (_) => _toggleLoop(),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
