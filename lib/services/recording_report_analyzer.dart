import 'dart:math' as math;
import 'dart:typed_data';

import '../models/recording_report.dart';

/// Summarizes the complete PCM-derived track. Frame times use the audio sample
/// clock, so silent introductions, pauses, and excerpts share one timeline.
RecordingReportAnalysis analyzeRecordingFrames(
  Float64List frames,
  double hopMs,
  int durationMs,
  ReportAnalysisSettings settings,
) {
  final count = frames.length ~/ 3;
  final pitches = List<double?>.generate(count, (i) {
    final hz = frames[i * 3];
    final clarity = frames[i * 3 + 2];
    if (!hz.isFinite || hz <= 0 || !clarity.isFinite || clarity < .75) {
      return null;
    }
    return 69 + 12 * math.log(hz / settings.referenceA4Hz) / math.ln2;
  });
  // A lone octave glitch surrounded by the same note is ambiguous. Retain
  // its place on the timeline without assigning it an unreliable note name.
  final outliers = <int>[];
  for (var i = 1; i + 1 < count; i++) {
    final before = pitches[i - 1];
    final pitch = pitches[i];
    final after = pitches[i + 1];
    if (before != null &&
        pitch != null &&
        after != null &&
        before.round() == after.round() &&
        (pitch - before).abs() >= 6) {
      outliers.add(i);
    }
  }
  for (final i in outliers) {
    pitches[i] = null;
  }
  final accumulators = <int, _NoteAccumulator>{};
  var points = <_Point>[];
  int? midi;
  var lastAttack = -100;
  final attackSpacing = (100 / hopMs).ceil();
  final gapFrames = (45 / hopMs).floor();
  final timeline = <ReportAudioSpan>[];
  var spanStart = 0;
  ReportAudioKind? previousKind;
  int? previousMidi;

  int boundary(int frame) =>
      ((frame - .5) * hopMs).round().clamp(0, durationMs);

  void finish() {
    final note = midi;
    if (note != null && points.isNotEmpty) {
      final first = points.first.frame;
      final last = points.last.frame;
      final start = boundary(first);
      final end = last == count - 1 ? durationMs : boundary(last + 1);
      final accumulator = accumulators.putIfAbsent(note, _NoteAccumulator.new);
      final cents = [
        for (final point in points)
          ((point.midi - note) * 100).clamp(-50.0, 50.0),
      ];
      for (final value in cents) {
        accumulator.add(value);
      }
      final edge = math.max(1, cents.length ~/ 4);
      final drift = end - start >= 800
          ? _median(cents.sublist(cents.length - edge)) -
                _median(cents.sublist(0, edge))
          : null;
      accumulator.segments.add(
        ReportNoteSegment(
          startMs: start,
          endMs: end,
          centerCents: _median(cents),
          driftCents: drift,
          track: _compactTrack(points, note, hopMs, start),
        ),
      );
    }
    points = [];
    midi = null;
  }

  bool amplitudeValley(int i) {
    if (i < 4 || i + 4 >= count) return false;
    double rms(int frame) => frames[frame * 3 + 1];
    final previous = math.max(rms(i - 4), rms(i - 3));
    final following = math.max(rms(i + 3), rms(i + 4));
    final valley = rms(i);
    return valley <= rms(i - 1) &&
        valley < rms(i + 1) &&
        valley < .33 * math.min(previous, following);
  }

  for (var i = 0; i < count; i++) {
    final pitch = pitches[i];
    final nearest = pitch?.round();
    final kind = nearest != null
        ? ReportAudioKind.pitched
        : frames[i * 3 + 1] >= .006
        ? ReportAudioKind.unclear
        : ReportAudioKind.quiet;
    if (kind != previousKind || nearest != previousMidi) {
      if (previousKind != null) {
        timeline.add(
          ReportAudioSpan(
            spanStart,
            boundary(i),
            previousKind,
            midi: previousMidi,
          ),
        );
      }
      spanStart = boundary(i);
      previousKind = kind;
      previousMidi = nearest;
    }
    if (points.isNotEmpty && i - points.last.frame > gapFrames + 1) finish();
    if (points.length >= attackSpacing &&
        i - lastAttack >= attackSpacing &&
        amplitudeValley(i)) {
      finish();
      lastAttack = i;
    }
    if (pitch == null) continue;
    if (midi != nearest) finish();
    midi = nearest;
    points.add(_Point(i, pitch));
  }
  finish();
  if (durationMs > spanStart) {
    timeline.add(
      ReportAudioSpan(
        spanStart,
        durationMs,
        previousKind ?? ReportAudioKind.quiet,
        midi: previousMidi,
      ),
    );
  }

  final keys = accumulators.keys.toList()..sort();
  return RecordingReportAnalysis(
    durationMs: durationMs,
    algorithmVersion: RecordingReportAnalysis.currentAlgorithmVersion,
    displayScaleCents: 50,
    timeline: timeline,
    notes: [for (final key in keys) accumulators[key]!.toNote(key)],
  );
}

double _median(List<double> values) {
  final sorted = values.toList()..sort();
  final middle = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[middle]
      : (sorted[middle - 1] + sorted[middle]) / 2;
}

class _Point {
  const _Point(this.frame, this.midi);
  final int frame;
  final double midi;
}

List<List<int>> _compactTrack(
  List<_Point> points,
  int midi,
  double hopMs,
  int startMs,
) {
  final result = <List<int>>[];
  final bucketSize = math.max(1, (points.length / 80).ceil());
  var from = 0;
  while (from < points.length) {
    var to = from + 1;
    while (to < points.length && points[to].frame == points[to - 1].frame + 1) {
      to++;
    }
    final run = <int>[];
    void add(int index) {
      final point = points[index];
      final time = (point.frame * hopMs).round() - startMs;
      if (run.isNotEmpty && run[run.length - 2] == time) return;
      run.addAll([time, ((point.midi - midi) * 100).round()]);
    }

    add(from);
    for (var start = from; start < to; start += bucketSize) {
      var low = start;
      var high = start;
      for (var i = start + 1; i < math.min(to, start + bucketSize); i++) {
        if (points[i].midi < points[low].midi) low = i;
        if (points[i].midi > points[high].midi) high = i;
      }
      add(math.min(low, high));
      add(math.max(low, high));
    }
    add(to - 1);
    result.add(run);
    from = to;
  }
  return result;
}

class _NoteAccumulator {
  final segments = <ReportNoteSegment>[];
  var absolute = 0.0;
  var high = 0.0;
  var low = 0.0;
  var count = 0;
  var highCount = 0;
  var lowCount = 0;

  void add(double cents) {
    count++;
    absolute += cents.abs();
    if (cents >= .5) {
      high += cents;
      highCount++;
    } else if (cents <= -.5) {
      low += cents;
      lowCount++;
    }
  }

  ReportNote toNote(int midi) => ReportNote(
    midi: midi,
    absoluteCents: absolute / count,
    highCents: highCount == 0 ? null : high / highCount,
    lowCents: lowCount == 0 ? null : low / lowCount,
    segments: segments,
  );
}
