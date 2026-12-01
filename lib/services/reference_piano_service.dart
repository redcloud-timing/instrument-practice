import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/piano_sound_bank.dart';

class ReferencePianoService {
  static const bankAsset = 'assets/audio/reference_piano/bank.json';
  static const channel = MethodChannel('flute_practice/reference_piano');

  Future<PianoSoundBank>? _loading;
  PianoSoundBank? _bank;
  int _bankGeneration = 0;
  final Map<int, Object> _pendingNotes = {};

  static Future<PianoSoundBank> readBank() async => PianoSoundBank.fromJson(
    jsonDecode(await rootBundle.loadString(bankAsset)) as Map<String, dynamic>,
  );

  static void registerLicenses() {
    LicenseRegistry.addLicense(() async* {
      final bank = await readBank();
      yield LicenseEntryWithLineBreaks(
        [bank.name],
        '${bank.attribution}\n\n${await rootBundle.loadString(bank.licenseAsset)}',
      );
    });
  }

  Future<PianoSoundBank> prepare() async {
    final loading = _loading ??= _prepare(_bankGeneration);
    try {
      return await loading;
    } catch (_) {
      if (identical(_loading, loading)) _loading = null;
      rethrow;
    }
  }

  Future<PianoSoundBank> _prepare(int generation) async {
    final bank = await readBank();
    if (generation != _bankGeneration) {
      throw StateError('钢琴音源加载已取消。');
    }
    await channel.invokeMethod<void>('load', {
      'samples': bank.samples.map((s) => s.asset).toList(),
    });
    if (generation == _bankGeneration) _bank = bank;
    return bank;
  }

  Future<void> noteOn(int midi, double referenceA4Hz) async {
    final request = Object();
    _pendingNotes[midi] = request;
    try {
      final bank = _bank ?? await prepare();
      // The key may already have been released or pressed again while loading.
      if (!identical(_pendingNotes[midi], request)) return;
      _pendingNotes.remove(midi);
      final note = bank.noteFor(midi, referenceA4Hz);
      await channel.invokeMethod<void>('noteOn', {
        'midi': midi,
        'asset': note.sample.asset,
        'rate': note.rate,
      });
    } finally {
      if (identical(_pendingNotes[midi], request)) _pendingNotes.remove(midi);
    }
  }

  Future<void> noteOff(int midi) {
    _pendingNotes.remove(midi);
    return channel.invokeMethod<void>('noteOff', {'midi': midi});
  }

  Future<void> stopAll() {
    _pendingNotes.clear();
    return channel.invokeMethod<void>('stopAll');
  }

  Future<void> release() async {
    _pendingNotes.clear();
    _bankGeneration++;
    _bank = null;
    _loading = null;
    await channel.invokeMethod<void>('release');
  }
}
