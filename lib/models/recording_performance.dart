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
    : durationMs = analysis.durationMs {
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
  }

  final int durationMs;
  late final List<PerformanceNote> notes;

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
