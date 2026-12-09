import 'dart:async';

import 'package:flutter/services.dart';

import '../models/metronome_preset.dart';

enum MetronomeSoundRole { downbeat, upbeat, subdivision, rest }

typedef MetronomeTick = ({int beat, int subdivision, bool pulse});
typedef MetronomePattern = ({
  int bpm,
  List<List<MetronomeSoundRole>> roles,
  MetronomeSoundStyle soundStyle,
  bool vibrate,
});

/// Commands the Android metronome and receives its current beat for the UI.
class MetronomeSoundService {
  MetronomeSoundService() {
    _channel.setMethodCallHandler(_handleEvent);
  }

  static const _channel = MethodChannel('flute_practice/metronome');
  final _ticks = StreamController<MetronomeTick>.broadcast();
  final _failures = StreamController<String>.broadcast();

  Stream<MetronomeTick> get ticks => _ticks.stream;
  Stream<String> get failures => _failures.stream;

  Future<void> _handleEvent(MethodCall call) async {
    if (call.method == 'onTick') {
      final data = call.arguments as Map;
      _ticks.add((
        beat: data['beat'] as int,
        subdivision: data['subdivision'] as int,
        pulse: data['pulse'] as bool,
      ));
    } else if (call.method == 'onFailure') {
      _failures.add(call.arguments as String);
    }
  }

  Future<void> start(MetronomePattern pattern) => _send('start', pattern);
  Future<void> update(MetronomePattern pattern) => _send('update', pattern);
  Future<void> stop() => _channel.invokeMethod<void>('stop');

  Future<void> _send(String method, MetronomePattern pattern) =>
      _channel.invokeMethod<void>(method, {
        'bpm': pattern.bpm,
        'roles': [
          for (final beat in pattern.roles)
            [for (final role in beat) role.name],
        ],
        'soundStyle': pattern.soundStyle.name,
        'vibrate': pattern.vibrate,
      });

  void dispose() {
    _channel.setMethodCallHandler(null);
    unawaited(_ticks.close());
    unawaited(_failures.close());
  }
}
