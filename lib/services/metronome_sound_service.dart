import 'dart:async';

import 'package:flutter/services.dart';

import '../models/metronome_preset.dart';
import '../models/metronome_ramp.dart';

enum MetronomeSoundRole { downbeat, upbeat, subdivision, rest }

typedef MetronomeTick = ({
  int session,
  int beat,
  int subdivision,
  bool pulse,
  int bpm,
  int? rampId,
});
typedef MetronomeEnded = ({int session, int? bpm, int? rampId, String? error});
typedef MetronomePattern = ({
  int session,
  int bpm,
  List<List<MetronomeSoundRole>> roles,
  MetronomeSoundStyle soundStyle,
  bool vibrate,
  ({int id, MetronomeRamp settings})? ramp,
});

/// Commands the Android metronome and receives its current beat for the UI.
class MetronomeSoundService {
  MetronomeSoundService() {
    _channel.setMethodCallHandler(_handleEvent);
  }

  static const _channel = MethodChannel('flute_practice/metronome');
  final _ticks = StreamController<MetronomeTick>.broadcast();
  final _ended = StreamController<MetronomeEnded>.broadcast();

  Stream<MetronomeTick> get ticks => _ticks.stream;
  Stream<MetronomeEnded> get ended => _ended.stream;

  Future<void> _handleEvent(MethodCall call) async {
    if (call.method == 'onTick') {
      final data = call.arguments as Map;
      _ticks.add((
        session: data['session'] as int,
        beat: data['beat'] as int,
        subdivision: data['subdivision'] as int,
        pulse: data['pulse'] as bool,
        bpm: data['bpm'] as int,
        rampId: data['rampId'] as int?,
      ));
    } else if (call.method == 'onEnded') {
      final data = call.arguments as Map;
      _ended.add((
        session: data['session'] as int,
        bpm: data['bpm'] as int?,
        rampId: data['rampId'] as int?,
        error: data['error'] as String?,
      ));
    }
  }

  Future<void> start(MetronomePattern pattern) => _send('start', pattern);
  Future<void> update(MetronomePattern pattern) => _send('update', pattern);
  Future<void> stop(int session) =>
      _channel.invokeMethod<void>('stop', {'session': session});

  Future<void> _send(String method, MetronomePattern pattern) =>
      _channel.invokeMethod<void>(method, {
        'session': pattern.session,
        'bpm': pattern.bpm,
        'roles': [
          for (final beat in pattern.roles)
            [for (final role in beat) role.name],
        ],
        'soundStyle': pattern.soundStyle.name,
        'vibrate': pattern.vibrate,
        if (pattern.ramp case final ramp?)
          'ramp': {'id': ramp.id, ...ramp.settings.toMap()},
      });

  void dispose() {
    _channel.setMethodCallHandler(null);
    unawaited(_ticks.close());
    unawaited(_ended.close());
  }
}
