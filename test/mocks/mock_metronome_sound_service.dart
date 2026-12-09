import 'dart:async';

import 'package:flute_practice/services/metronome_sound_service.dart';

class MockMetronomeSoundService implements MetronomeSoundService {
  final _ticks = StreamController<MetronomeTick>.broadcast(sync: true);
  int playCount = 0;
  int stopCount = 0;

  @override
  Stream<MetronomeTick> get ticks => _ticks.stream;

  @override
  Stream<String> get failures => const Stream.empty();

  @override
  Future<void> start(MetronomePattern pattern) async {
    playCount++;
    emitTick(
      1,
      0,
      pulse: pattern.roles.first.first == MetronomeSoundRole.downbeat,
    );
  }

  void emitTick(int beat, int subdivision, {bool pulse = false}) =>
      _ticks.add((beat: beat, subdivision: subdivision, pulse: pulse));

  @override
  Future<void> update(MetronomePattern pattern) async {}

  @override
  Future<void> stop() async => stopCount++;

  @override
  void dispose() => unawaited(_ticks.close());
}
