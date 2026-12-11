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

  Future<void> changeNotes({
    Set<int> pressed = const {},
    Set<int> released = const {},
    required double referenceA4Hz,
    double gain = 1,
  }) async {
    for (final midi in released) {
      _pendingNotes.remove(midi);
    }
    if (pressed.isEmpty) {
      if (released.isNotEmpty) {
        await _sendNotes(released: released);
      }
      return;
    }

    final request = Object();
    for (final midi in pressed) {
      _pendingNotes[midi] = request;
    }
    try {
      final loaded = _bank;
      final bank = loaded ?? await prepare();
      final notes = <Map<String, Object>>[];
      for (final midi in pressed) {
        if (!identical(_pendingNotes[midi], request)) continue;
        final note = bank.noteFor(midi, referenceA4Hz);
        notes.add({
          'midi': midi,
          'asset': note.sample.asset,
          'rate': note.rate,
        });
      }
      // Before the bank is ready, removing pending requests already releases notes.
      final stopped = loaded == null ? const <int>{} : released;
      if (notes.isNotEmpty || stopped.isNotEmpty) {
        await _sendNotes(pressed: notes, released: stopped, gain: gain);
      }
    } finally {
      for (final midi in pressed) {
        if (identical(_pendingNotes[midi], request)) _pendingNotes.remove(midi);
      }
    }
  }

  Future<void> _sendNotes({
    List<Map<String, Object>> pressed = const [],
    required Set<int> released,
    double gain = 1,
  }) => channel.invokeMethod<void>('changeNotes', {
    'pressed': pressed,
    'released': released.toList(),
    'gain': gain,
  });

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
