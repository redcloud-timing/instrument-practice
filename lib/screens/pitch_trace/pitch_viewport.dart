/// 曲线、琴键与触摸命中共用纵坐标，保留原画布的半音中心偏移。
class PitchViewport {
  const PitchViewport({required this.minMidi, required this.maxMidi});
  static const noteMargin = 48.0;
  static const pianoWidth = 64.0;
  final double minMidi;
  final double maxMidi;
  double get span => maxMidi - minMidi;
  double yForMidi(double midi, double height) =>
      height - (midi - minMidi + 0.5) / span * height;
}

/// Horizontal geometry shared by the pitch trace, playhead, and time axis.
class PitchTimeline {
  const PitchTimeline({required this.anchorMs, required this.durationMs});

  static const playheadFraction = 0.618;

  final int anchorMs;
  final int durationMs;

  double get startMs => anchorMs - durationMs * playheadFraction;
  double get endMs => startMs + durationMs;

  bool contains(int timestampMs) =>
      timestampMs >= startMs && timestampMs <= endMs;

  double xForTimestamp(int timestampMs, double width, double noteMargin) =>
      noteMargin + (timestampMs - startMs) / durationMs * (width - noteMargin);

  @override
  bool operator ==(Object other) =>
      other is PitchTimeline &&
      other.anchorMs == anchorMs &&
      other.durationMs == durationMs;

  @override
  int get hashCode => Object.hash(anchorMs, durationMs);
}
