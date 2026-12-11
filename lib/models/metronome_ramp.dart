import '../utils/app_constants.dart';

class MetronomeRamp {
  const MetronomeRamp({
    required this.startBpm,
    required this.targetBpm,
    required this.stepBpm,
    required this.barsPerStep,
  });

  static const defaults = MetronomeRamp(
    startBpm: 60,
    targetBpm: 80,
    stepBpm: 5,
    barsPerStep: 4,
  );

  static const maxBarsPerStep = 999;

  final int startBpm;
  final int targetBpm;
  final int stepBpm;
  final int barsPerStep;

  bool get isValid =>
      startBpm >= AppConstants.minBpm &&
      targetBpm <= AppConstants.maxBpm &&
      targetBpm > startBpm &&
      stepBpm >= 1 &&
      stepBpm <= AppConstants.maxBpm &&
      barsPerStep >= 1 &&
      barsPerStep <= maxBarsPerStep;

  Map<String, int> toMap() => {
    'startBpm': startBpm,
    'targetBpm': targetBpm,
    'stepBpm': stepBpm,
    'barsPerStep': barsPerStep,
  };

  static MetronomeRamp? fromMap(Object? value) {
    if (value case {
      'startBpm': final int start,
      'targetBpm': final int target,
      'stepBpm': final int step,
      'barsPerStep': final int bars,
    }) {
      final settings = MetronomeRamp(
        startBpm: start,
        targetBpm: target,
        stepBpm: step,
        barsPerStep: bars,
      );
      if (settings.isValid) return settings;
    }
    return null;
  }
}
