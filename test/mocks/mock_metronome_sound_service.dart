import 'dart:async';

import 'package:flute_practice/services/metronome_sound_service.dart';

class MockMetronomeSoundService implements MetronomeSoundService {
  final _ticks = StreamController<MetronomeTick>.broadcast(sync: true);
  final _ended = StreamController<MetronomeEnded>.broadcast(sync: true);
  int playCount = 0;
  int stopCount = 0;
  late MetronomePattern pattern;

  @override
  Stream<MetronomeTick> get ticks => _ticks.stream;

  @override
  Stream<MetronomeEnded> get ended => _ended.stream;

  @override
  Future<void> start(MetronomePattern next) async {
    pattern = next;
    playCount++;
    emitTick(
      1,
      0,
      pulse: pattern.roles.first.first == MetronomeSoundRole.downbeat,
      bpm: next.ramp?.settings.startBpm,
      rampId: next.ramp?.id,
    );
  }

  void emitTick(
    int beat,
    int subdivision, {
    bool pulse = false,
    int? bpm,
    int? rampId,
  }) => _ticks.add((
    session: pattern.session,
    beat: beat,
    subdivision: subdivision,
    pulse: pulse,
    bpm: bpm ?? pattern.bpm,
    rampId: rampId,
  ));

  void emitEnd({int? session, int? bpm, int? rampId}) => _ended.add((
    session: session ?? pattern.session,
    bpm: bpm,
    rampId: rampId,
    error: null,
  ));

  @override
  Future<void> update(MetronomePattern next) async => pattern = next;

  @override
  Future<void> stop(int session) async => stopCount++;

  @override
  void dispose() {
    unawaited(_ticks.close());
    unawaited(_ended.close());
  }
}
