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
