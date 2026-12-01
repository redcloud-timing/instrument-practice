import 'dart:math' as math;

/// 可替换音源的数据契约；界面与原生播放器不依赖具体钢琴的文件名。
class PianoSoundBank {
  PianoSoundBank.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      name = json['name'] as String,
      attribution = json['attribution'] as String,
      licenseAsset = json['licenseAsset'] as String,
      samples = List.unmodifiable(
        (json['samples'] as List).map(
          (item) =>
              PianoSample.fromJson(Map<String, dynamic>.from(item as Map)),
        ),
      ) {
    if (json['version'] != 1 || samples.isEmpty || samples.length > 88) {
      throw const FormatException('钢琴音源配置无效。');
    }
    if (samples.map((s) => s.asset).toSet().length != samples.length) {
      throw const FormatException('钢琴音源文件重复。');
    }
    // 所有标准音设置下，88 键均须落在 SoundPool 的变速范围内。
    for (var midi = 21; midi <= 108; midi++) {
      for (final a4 in [438.0, 442.0]) {
        final note = noteFor(midi, a4);
        if (note.rate < 0.5 || note.rate > 2.0) {
          throw const FormatException('钢琴音源未覆盖完整音域。');
        }
      }
    }
  }

  final String id;
  final String name;
  final String attribution;
  final String licenseAsset;
  final List<PianoSample> samples;

  PianoNote noteFor(int midi, double referenceA4Hz) {
    if (midi < 21 ||
        midi > 108 ||
        !referenceA4Hz.isFinite ||
        referenceA4Hz < 438 ||
        referenceA4Hz > 442) {
      throw ArgumentError('参考音超出支持范围。');
    }
    var sample = samples.first;
    for (final candidate in samples.skip(1)) {
      if ((candidate.midi - midi).abs() < (sample.midi - midi).abs()) {
        sample = candidate;
      }
    }
    final frequency = referenceA4Hz * math.pow(2, (midi - 69) / 12);
    return PianoNote(sample, frequency / sample.frequencyHz);
  }
}

class PianoSample {
  PianoSample.fromJson(Map<String, dynamic> json)
    : asset = json['asset'] as String,
      midi = json['midi'] as int,
      frequencyHz = (json['frequencyHz'] as num).toDouble() {
    if (!asset.startsWith('assets/audio/reference_piano/') ||
        asset.contains('..') ||
        midi < 21 ||
        midi > 108 ||
        !frequencyHz.isFinite ||
        frequencyHz <= 0) {
      throw const FormatException('钢琴采样配置无效。');
    }
  }

  final String asset;
  final int midi;

  /// 采样的实测基频；保留原钢琴音色，同时将参考音校准到十二平均律。
  final double frequencyHz;
}

class PianoNote {
  const PianoNote(this.sample, this.rate);
  final PianoSample sample;
  final double rate;
}
