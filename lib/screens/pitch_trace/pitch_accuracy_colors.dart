import 'package:flutter/material.dart';

typedef PitchThresholds = ({double green, double orange});

const _green = Color(0xFF4CAF50);
const _orange = Color(0xFFF28C28);
const _red = Color(0xFFF44336);

Color pitchAccuracyColor(double cents, PitchThresholds thresholds) {
  final deviation = cents.abs();
  if (deviation <= thresholds.green) return _green;
  if (deviation <= thresholds.orange) return _orange;
  return _red;
}
