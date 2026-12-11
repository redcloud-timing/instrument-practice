import 'dart:math' as math;

import 'pitch_reading.dart';

/// Practice context is stored separately from the title the user gives a take.
class ReportPracticeContext {
  const ReportPracticeContext({
    this.type = 'free',
    this.pieceTitle,
    this.exerciseId,
  });

  final String type;
  final String? pieceTitle;
  final String? exerciseId;

  Map<String, Object?> toJson() => {
    'type': type,
    if (pieceTitle != null) 'pieceTitle': pieceTitle,
    if (exerciseId != null) 'exerciseId': exerciseId,
  };

  factory ReportPracticeContext.fromJson(Map<String, dynamic> json) =>
      ReportPracticeContext(
        type: json['type'] as String? ?? 'free',
        pieceTitle: json['pieceTitle'] as String?,
        exerciseId: json['exerciseId'] as String?,
      );
}

class ReportAnalysisSettings {
  static const reportMinHz = 125.0;
  static const reportMaxHz = 4200.0;

  const ReportAnalysisSettings({
    required this.referenceA4Hz,
    required this.minHz,
    required this.maxHz,
    required this.capturedAtRecording,
  });

  final double referenceA4Hz;
  final double minHz;
  final double maxHz;
  final bool capturedAtRecording;

  ReportAnalysisSettings withReportRange() => ReportAnalysisSettings(
    referenceA4Hz: referenceA4Hz,
    minHz: reportMinHz,
    maxHz: reportMaxHz,
    capturedAtRecording: capturedAtRecording,
  );

  Map<String, Object> toJson() => {
    'referenceA4Hz': referenceA4Hz,
    'minHz': minHz,
    'maxHz': maxHz,
    'capturedAtRecording': capturedAtRecording,
  };

  factory ReportAnalysisSettings.fromJson(Map<String, dynamic> json) =>
      ReportAnalysisSettings(
        referenceA4Hz: (json['referenceA4Hz'] as num).toDouble(),
        minHz: (json['minHz'] as num).toDouble(),
        maxHz: (json['maxHz'] as num).toDouble(),
        capturedAtRecording: json['capturedAtRecording'] as bool,
      );
}

class RecordingReportSummary {
  const RecordingReportSummary({
    required this.id,
    required this.recordedAtMs,
    required this.title,
    required this.note,
    required this.audioName,
    required this.durationMs,
    required this.settings,
    required this.practice,
  });

  final int id;
  final int recordedAtMs;
  final String title;
  final String note;
  final String? audioName;
  final int durationMs;
  final ReportAnalysisSettings settings;
  final ReportPracticeContext practice;
}

class RecordingReport {
  const RecordingReport({required this.summary, required this.analysis});

  final RecordingReportSummary summary;
  final RecordingReportAnalysis analysis;

  /// Portable snapshot for a future export or analysis consumer. Audio names and
  /// paths stay local. Practice metadata and metrics can be consumed separately.
  Map<String, Object?> toJson({bool includeTrajectories = true}) => {
    'formatVersion': 1,
    'reportId': summary.id,
    'recordedAt': DateTime.fromMillisecondsSinceEpoch(
      summary.recordedAtMs,
      isUtc: true,
    ).toIso8601String(),
    'durationMs': summary.durationMs,
    'title': summary.title,
    'note': summary.note,
    'practice': summary.practice.toJson(),
    'settings': summary.settings.toJson(),
    'analysis': analysis.toJson(includeTrajectories: includeTrajectories),
  };
}

class RecordingReportAnalysis {
  static const currentAlgorithmVersion = 5;
  static const stereoAlgorithmVersion = 7;

  static const _phraseGapMs = 5000;
  static const _phraseLeadMs = 300;
  static const _phraseTailMs = 450;

  const RecordingReportAnalysis({
    required this.durationMs,
    required this.notes,
    this.algorithmVersion = 1,
    this.displayScaleCents = 100,
    this.timeline = const [],
    this.melodyTrack = const [],
  });

  final int durationMs;
  final List<ReportNote> notes;
  final int algorithmVersion;
  final int displayScaleCents;
  final List<ReportAudioSpan> timeline;

  /// Continuous runs of alternating original time (ms) and absolute MIDI cents.
  final List<List<int>> melodyTrack;

  bool get filtersToFlute => algorithmVersion >= 4;
  bool get usesStereoMelody => algorithmVersion >= 6;
  bool get needsReanalysis =>
      algorithmVersion <
      (usesStereoMelody ? stereoAlgorithmVersion : currentAlgorithmVersion);

  List<ReportPlaybackRange> get performanceRanges {
    if (algorithmVersion < 3) return const [];
    if (filtersToFlute) return _phraseRanges();
    final ranges = <ReportPlaybackRange>[];
    for (final span in timeline) {
      if (span.kind == ReportAudioKind.quiet) continue;
      if (ranges.isNotEmpty && ranges.last.endMs == span.startMs) {
        ranges[ranges.length - 1] = (
          startMs: ranges.last.startMs,
          endMs: span.endMs,
        );
      } else {
        ranges.add((startMs: span.startMs, endMs: span.endMs));
      }
    }
    return ranges;
  }

  List<ReportPlaybackRange> _phraseRanges() {
    final ranges = <ReportPlaybackRange>[];
    int? start;
    var end = 0;

    void closePhrase(int firstNoteMs) {
      ranges.add((
        startMs: math.max(0, firstNoteMs - _phraseLeadMs),
        endMs: math.min(durationMs, end + _phraseTailMs),
      ));
    }

    for (final span in timeline) {
      if (span.kind != ReportAudioKind.pitched || span.startMs >= span.endMs) {
        continue;
      }
      if (start != null && span.startMs - end >= _phraseGapMs) {
        closePhrase(start);
        start = null;
      }
      start ??= span.startMs;
      end = span.endMs;
    }
    if (start != null) closePhrase(start);
    return ranges;
  }

  Map<ReportAudioKind, int> get coverageMs {
    final totals = {for (final kind in ReportAudioKind.values) kind: 0};
    for (final span in timeline) {
      totals[span.kind] = totals[span.kind]! + span.endMs - span.startMs;
    }
    return totals;
  }

  Map<String, Object> toJson({bool includeTrajectories = true}) => {
    'algorithmVersion': algorithmVersion,
    'displayScaleCents': displayScaleCents,
    'durationMs': durationMs,
    'notes': notes.map((n) => n.toJson(includeTrajectories)).toList(),
    if (timeline.isNotEmpty)
      'timeline': timeline.map((span) => span.toJson()).toList(),
    if (includeTrajectories && melodyTrack.isNotEmpty)
      'melodyTrack': melodyTrack,
  };

  factory RecordingReportAnalysis.fromJson(Map<String, dynamic> json) =>
      RecordingReportAnalysis(
        durationMs: json['durationMs'] as int,
        algorithmVersion: json['algorithmVersion'] as int,
        displayScaleCents: json['displayScaleCents'] as int? ?? 100,
        notes: (json['notes'] as List)
            .map((n) => ReportNote.fromJson(n))
            .toList(),
        timeline: [
          for (final span in json['timeline'] as List? ?? const [])
            ReportAudioSpan.fromJson(span),
        ],
        melodyTrack: [
          for (final run in json['melodyTrack'] as List? ?? const [])
            List<int>.from(run as List),
        ],
      );
}

typedef ReportPlaybackRange = ({int startMs, int endMs});

enum ReportAudioKind { pitched, unclear, quiet }

class ReportAudioSpan {
  const ReportAudioSpan(this.startMs, this.endMs, this.kind, {this.midi});

  final int startMs;
  final int endMs;
  final ReportAudioKind kind;
  final int? midi;

  List<int> toJson() => [startMs, endMs, kind.index, ?midi];

  factory ReportAudioSpan.fromJson(List<dynamic> data) => ReportAudioSpan(
    data[0] as int,
    data[1] as int,
    ReportAudioKind.values[data[2] as int],
    midi: data.length > 3 ? data[3] as int : null,
  );
}

String reportNoteName(int midi) => '${noteNames[midi % 12]}${midi ~/ 12 - 1}';

class ReportNote {
  const ReportNote({
    required this.midi,
    required this.absoluteCents,
    required this.highCents,
    required this.lowCents,
    required this.segments,
  });

  final int midi;
  final double absoluteCents;

  /// Mean of positive deviations, or null if there were none.
  final double? highCents;

  /// Mean of negative deviations, or null if there were none.
  final double? lowCents;
  final List<ReportNoteSegment> segments;

  Map<String, Object?> toJson(bool includeTrajectories) => {
    'midi': midi,
    'absoluteCents': absoluteCents,
    'highCents': highCents,
    'lowCents': lowCents,
    'segments': segments.map((s) => s.toJson(includeTrajectories)).toList(),
  };

  factory ReportNote.fromJson(Map<String, dynamic> json) => ReportNote(
    midi: json['midi'] as int,
    absoluteCents: (json['absoluteCents'] as num).toDouble(),
    highCents: (json['highCents'] as num?)?.toDouble(),
    lowCents: (json['lowCents'] as num?)?.toDouble(),
    segments: (json['segments'] as List)
        .map((s) => ReportNoteSegment.fromJson(s))
        .toList(),
  );
}

class ReportNoteSegment {
  const ReportNoteSegment({
    required this.startMs,
    required this.endMs,
    required this.centerCents,
    required this.driftCents,
    required this.track,
  });

  final int startMs;
  final int endMs;
  final double centerCents;

  /// Last sustained portion minus first sustained portion, for long notes.
  final double? driftCents;

  /// Each run stores alternating relative milliseconds and signed cents.
  /// A new run marks a gap in pitch detection.
  final List<List<int>> track;

  Map<String, Object?> toJson(bool includeTrajectory) => {
    'startMs': startMs,
    'endMs': endMs,
    'centerCents': centerCents,
    'driftCents': driftCents,
    if (includeTrajectory) 'track': track,
  };

  factory ReportNoteSegment.fromJson(Map<String, dynamic> json) =>
      ReportNoteSegment(
        startMs: json['startMs'] as int,
        endMs: json['endMs'] as int,
        centerCents: (json['centerCents'] as num).toDouble(),
        driftCents: (json['driftCents'] as num?)?.toDouble(),
        track: ((json['track'] as List?) ?? const [])
            .map((run) => List<int>.from(run as List))
            .toList(),
      );
}
