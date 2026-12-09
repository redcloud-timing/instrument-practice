import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/pitch_trace_recording.dart';
import '../models/recording_report.dart';
import 'database_service.dart';
import 'recording_report_analyzer.dart';

class RecordingReportService {
  RecordingReportService(this.store);

  final RecordingReportStore store;
  final _pending = <String, Future<int>>{};
  static const _analysis = MethodChannel('flute_practice/recording_report');
  static const _playback = MethodChannel('flute_practice/pitch_trace');

  Future<int> ensureReport(
    PitchTraceRecording recording,
    ReportAnalysisSettings settings, {
    int? recordedAtMs,
  }) => _ensureReport(recording, settings, recordedAtMs: recordedAtMs);

  Future<int> refreshReport(
    PitchTraceRecording recording,
    ReportAnalysisSettings settings,
  ) => _ensureReport(recording, settings, refresh: true);

  Future<int> _ensureReport(
    PitchTraceRecording recording,
    ReportAnalysisSettings settings, {
    int? recordedAtMs,
    bool refresh = false,
  }) {
    return _pending.putIfAbsent(recording.name, () async {
      try {
        await store.prepare(
          audioName: recording.name,
          recordedAtMs: recordedAtMs ?? recording.lastModified,
          title: recording.title,
          note: recording.note,
          settings: settings,
        );
        final draft = (await store.findByAudio(recording.name))!;
        final id = draft.summary.id;
        if (draft.ready && !refresh) return id;
        final basis = draft.summary.settings.withReportRange();
        final audio = await _analysis.invokeMapMethod<String, Object>(
          'analyze',
          {'path': recording.path, 'minHz': basis.minHz, 'maxHz': basis.maxHz},
        );
        if (audio == null) throw StateError('Missing audio analysis');
        final report = await compute(_analyze, (
          frames: audio['frames'] as Float64List,
          hopMs: (audio['hopMs'] as num).toDouble(),
          durationMs: audio['durationMs'] as int,
          settings: basis,
          sound: audio['sound'] as Float64List,
          alternatives: audio['alternatives'] as Float64List?,
        ));
        await store.complete(id, report, settings: basis);
        return id;
      } finally {
        _pending.remove(recording.name);
      }
    });
  }

  Future<void> playAudio(
    String path, {
    List<ReportPlaybackRange>? ranges,
    bool loop = false,
    int initialPositionMs = 0,
    bool fadeEdges = true,
  }) => _playback.invokeMethod<void>('playReportAudio', {
    'path': path,
    if (loop) 'loop': true,
    if (initialPositionMs > 0) 'initialPositionMs': initialPositionMs,
    if (!fadeEdges) 'fadeEdges': false,
    if (ranges != null)
      'ranges': [
        for (final range in ranges) [range.startMs, range.endMs],
      ],
  });
}

RecordingReportAnalysis _analyze(
  ({
    Float64List frames,
    double hopMs,
    int durationMs,
    ReportAnalysisSettings settings,
    Float64List sound,
    Float64List? alternatives,
  })
  audio,
) => analyzeRecordingFrames(
  audio.frames,
  audio.hopMs,
  audio.durationMs,
  audio.settings,
  sound: audio.sound,
  alternatives: audio.alternatives,
);
