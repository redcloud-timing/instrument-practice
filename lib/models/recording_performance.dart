import 'dart:math' as math;

import 'recording_report.dart';

typedef PerformanceNote = ({
  int midi,
  ReportNoteSegment source,
  int startMs,
  int endMs,
});

/// Note annotations on the original recording clock, including its pauses.
class RecordingPerformance {
  RecordingPerformance(RecordingReportAnalysis analysis)
    : durationMs = analysis.durationMs,
      melodyTrack = analysis.melodyTrack {
    final originalNotes = [
      for (final note in analysis.notes)
        for (final segment in note.segments)
          (midi: note.midi, segment: segment),
    ]..sort((a, b) => a.segment.startMs.compareTo(b.segment.startMs));

    final ordered = <PerformanceNote>[];
    var noteEnd = 0;
    for (final entry in originalNotes) {
      final start = math.max(noteEnd, entry.segment.startMs);
      final end = math.min(durationMs, entry.segment.endMs);
      if (start >= end) continue;
      ordered.add((
        midi: entry.midi,
        source: entry.segment,
        startMs: start,
        endMs: end,
      ));
      noteEnd = end;
    }
    notes = List.unmodifiable(ordered);

    var low = double.infinity;
    var high = double.negativeInfinity;
    for (final run in melodyTrack) {
      for (var i = 1; i < run.length; i += 2) {
        final pitch = run[i] / 100;
        low = math.min(low, pitch);
        high = math.max(high, pitch);
      }
    }
    for (final note in notes) {
      low = math.min(low, note.midi.toDouble());
      high = math.max(high, note.midi.toDouble());
    }
    minMidi = low.isFinite ? low.floor() - 1 : 60;
    maxMidi = high.isFinite ? high.ceil() + 1 : 72;
  }

  final int durationMs;
  final List<List<int>> melodyTrack;
  late final List<PerformanceNote> notes;
  late final int minMidi;
  late final int maxMidi;

  int firstMelodyRunEndingAt(double timeMs) {
    var low = 0;
    var high = melodyTrack.length;
    while (low < high) {
      final middle = low + (high - low) ~/ 2;
      final run = melodyTrack[middle];
      if (run[run.length - 2] < timeMs) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  int firstNoteEndingAfter(double timeMs) {
    var low = 0;
    var high = notes.length;
    while (low < high) {
      final middle = low + (high - low) ~/ 2;
      if (notes[middle].endMs <= timeMs) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }
}
