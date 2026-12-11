import 'dart:math' as math;
import 'dart:typed_data';

import '../models/recording_report.dart';

const _pitchSlots = 3;
const _unvoiced = _pitchSlots;
const _stateCount = _pitchSlots + 1;

typedef _Point = ({int frame, double midi, double quality});

/// Uses the whole take to track supported pitch and locate note boundaries on
/// the original sample clock. A large broadband level alone never starts a note.
RecordingReportAnalysis analyzeRecordingFrames(
  Float64List frames,
  double hopMs,
  int durationMs,
  ReportAnalysisSettings settings, {
  Float64List? sound,
  Float64List? alternatives,
}) {
  final count = frames.length ~/ 3;
  if (frames.length != count * 3 ||
      (sound != null && sound.length != count * 2) ||
      (alternatives != null && alternatives.length != count * 6)) {
    throw ArgumentError('Unexpected recording analysis frame size');
  }
  if (!hopMs.isFinite || hopMs <= 0 || durationMs < 0) {
    throw ArgumentError('Invalid recording timing');
  }
  final evidence = _PitchEvidence(frames, alternatives, settings);
  final tracked = evidence.track();
  final points = alternatives == null
      ? tracked
      : evidence.resolveOctaves(tracked, hopMs);
  final rms = List<double>.generate(
    count,
    (i) => sound == null ? frames[i * 3 + 1] : sound[i * 2],
  );
  return _assembleReport(
    points,
    count,
    hopMs,
    durationMs,
    evidence: evidence,
    rms: rms,
    sound: sound,
    hasAlternatives: alternatives != null,
  );
}

/// Native stereo analysis already follows one source across note boundaries.
RecordingReportAnalysis analyzeRecordingMelody(
  Float64List melody,
  double hopMs,
  int durationMs,
  ReportAnalysisSettings settings,
) {
  if (!hopMs.isFinite || hopMs <= 0 || durationMs < 0) {
    throw ArgumentError('Invalid recording timing');
  }
  final offset = 12 * math.log(440 / settings.referenceA4Hz) / math.ln2;
  final points = [
    for (var frame = 0; frame < melody.length; frame++)
      if (melody[frame].isFinite &&
          melody[frame] > 0 &&
          (frame * hopMs).round() < durationMs)
        (frame: frame, midi: melody[frame] + offset, quality: 1.0),
  ];
  return _assembleReport(points, melody.length, hopMs, durationMs);
}

RecordingReportAnalysis _assembleReport(
  List<_Point> points,
  int count,
  double hopMs,
  int durationMs, {
  _PitchEvidence? evidence,
  List<double>? rms,
  Float64List? sound,
  bool hasAlternatives = false,
}) {
  final isMelody = evidence == null;
  int steps(double ms) => math.max(1, (ms / hopMs).round());
  int boundary(int frame) => frame == count
      ? durationMs
      : ((frame - .5) * hopMs).round().clamp(0, durationMs);
  final accumulators = <int, _NoteAccumulator>{};
  final timeline = <ReportAudioSpan>[];
  var cursor = 0;

  void emitNote(int from, int to, int first, int last) {
    final measured = [
      for (final point in points.getRange(first, last))
        if (point.frame >= from &&
            point.frame < to &&
            point.quality >= (hasAlternatives ? .62 : .70))
          point,
    ];
    if (measured.length < 2) return;
    final center = _median([for (final point in measured) point.midi]);
    final midi = center.round();
    final reliable = [
      for (final point in measured)
        if ((point.midi - center).abs() <= 1) point,
    ];
    if (reliable.length < 2) return;
    final start = boundary(from);
    final end = boundary(to);
    if (end <= start) return;
    if (hasAlternatives &&
        end - start < 145 &&
        _median([for (final point in reliable) point.quality]) < .88) {
      return;
    }

    final accumulator = accumulators.putIfAbsent(midi, _NoteAccumulator.new);
    final cents = [for (final point in reliable) (point.midi - midi) * 100];
    for (final value in cents) {
      accumulator.add(value);
    }
    final edge = math.max(1, cents.length ~/ 4);
    final drift = end - start >= 800 && cents.length >= 4
        ? _median(cents.sublist(cents.length - edge)) -
              _median(cents.sublist(0, edge))
        : null;
    accumulator.segments.add(
      ReportNoteSegment(
        startMs: start,
        endMs: end,
        centerCents: _median(cents),
        driftCents: drift,
        track: _pitchTrack(reliable, midi, hopMs, start),
      ),
    );
    if (boundary(cursor) < start) {
      timeline.add(
        ReportAudioSpan(boundary(cursor), start, ReportAudioKind.quiet),
      );
    }
    timeline.add(
      ReportAudioSpan(start, end, ReportAudioKind.pitched, midi: midi),
    );
    cursor = to;
  }

  void emitPitchRun(int from, int to, int first, int last) {
    if (evidence == null || rms == null) {
      emitNote(from, to, first, last);
      return;
    }
    var start = from;
    var pointIndex = first;
    for (final cut in _rearticulations(rms, sound, evidence, from, to, hopMs)) {
      var next = pointIndex;
      while (next < last && points[next].frame < cut) {
        next++;
      }
      if (next - pointIndex < 2 || last - next < 2) continue;
      emitNote(start, cut, pointIndex, next);
      start = cut;
      pointIndex = next;
    }
    emitNote(start, to, pointIndex, last);
  }

  bool continuous(_Point left, _Point right) {
    final gap = right.frame - left.frame - 1;
    if (evidence == null) return gap == 0;
    if (gap <= steps(35)) return true;
    if (gap > steps(245) || (left.midi - right.midi).abs() >= .75) return false;
    if (!hasAlternatives) return gap < steps(180);
    var supported = 0;
    for (var i = left.frame + 1; i < right.frame; i++) {
      final progress = (i - left.frame) / (right.frame - left.frame);
      final target = left.midi + (right.midi - left.midi) * progress;
      if (evidence.support(i, target) >= .32) supported++;
    }
    return supported >= gap * .36;
  }

  int extend(int edge, int limit, int direction, double midi) {
    if (evidence == null || rms == null) return edge;
    var index = edge;
    while (index != limit) {
      final next = index + direction;
      if (hasAlternatives) {
        if (evidence.support(next, midi) < .31) break;
      } else if (rms[next] < .0008) {
        break;
      }
      index = next;
    }
    return index;
  }

  var first = 0;
  while (first < points.length) {
    var last = first + 1;
    while (last < points.length && continuous(points[last - 1], points[last])) {
      last++;
    }
    final firstPoint = points[first];
    final lastPoint = points[last - 1];
    final previousEdge = first == 0
        ? 0
        : (points[first - 1].frame + firstPoint.frame + 1) ~/ 2;
    final nextEdge = last == points.length
        ? count
        : (lastPoint.frame + points[last].frame + 1) ~/ 2;
    var from = extend(
      firstPoint.frame,
      math.max(cursor, math.max(previousEdge, firstPoint.frame - steps(58))),
      -1,
      firstPoint.midi,
    );
    final to =
        1 +
        extend(
          lastPoint.frame,
          math.min(nextEdge - 1, lastPoint.frame + steps(90)),
          1,
          lastPoint.midi,
        );
    var left = first;
    for (final right in _pitchChanges(points, first, last, hopMs)) {
      final cut = (points[right - 1].frame + points[right].frame + 1) ~/ 2;
      emitPitchRun(from, cut, left, right);
      from = cut;
      left = right;
    }
    emitPitchRun(from, to, left, last);
    first = last;
  }
  if (boundary(cursor) < durationMs) {
    timeline.add(
      ReportAudioSpan(boundary(cursor), durationMs, ReportAudioKind.quiet),
    );
  }
  final keys = accumulators.keys.toList()..sort();
  return RecordingReportAnalysis(
    durationMs: durationMs,
    algorithmVersion: isMelody
        ? RecordingReportAnalysis.stereoAlgorithmVersion
        : RecordingReportAnalysis.currentAlgorithmVersion,
    displayScaleCents: 50,
    timeline: timeline,
    notes: [for (final key in keys) accumulators[key]!.toNote(key)],
    melodyTrack: isMelody ? _pitchTrack(points, 0, hopMs, 0) : const [],
  );
}

/// A change needs a new pitch on the other side of a real step. Rounding the
/// pitch can change the displayed note name without creating a boundary here.
Iterable<int> _pitchChanges(
  List<_Point> points,
  int first,
  int last,
  double hopMs,
) sync* {
  var begin = first;
  for (var i = first + 2; i + 1 < last; i++) {
    if (i - begin < 2) continue;
    final delta = (points[i].midi - points[i - 1].midi).abs();
    if (delta < .38) continue;
    final before = _median([
      for (var j = math.max(begin, i - 4); j < i; j++) points[j].midi,
    ]);
    final after = points[i].midi;
    if ((before - after).abs() < .67) continue;
    var supported = 1;
    for (var j = i + 1; j < math.min(last, i + 4); j++) {
      if ((points[j].midi - after).abs() > .38 ||
          (points[j].frame - points[j - 1].frame) * hopMs > 32) {
        break;
      }
      supported++;
    }
    if (supported < 2 || (supported == 2 && (before - after).abs() < .95)) {
      continue;
    }
    yield i;
    begin = i;
  }
}

/// A recovery with weak pitch evidence is a new articulation when the old
/// tone has collapsed. Modulation with a continuous supported tone stays put.
Iterable<int> _rearticulations(
  List<double> rms,
  Float64List? sound,
  _PitchEvidence evidence,
  int from,
  int to,
  double hopMs,
) sync* {
  final wing = math.max(2, (45 / hopMs).round());
  final spacing = math.max(wing, (47 / hopMs).round());
  var lastCut = from;
  for (var i = from + wing; i + wing < to; i++) {
    if (i - lastCut < spacing || rms[i] > rms[i - 1] || rms[i] >= rms[i + 1]) {
      continue;
    }
    var before = 0.0;
    var after = 0.0;
    var flux = 0.0;
    for (var j = 1; j <= wing; j++) {
      before = math.max(before, rms[i - j]);
      after = math.max(after, rms[i + j]);
      if (sound != null) flux = math.max(flux, sound[(i + j) * 2 + 1]);
    }
    final level = math.min(before, after);
    if (level <= 0) continue;
    final valley = rms[i] / level;
    final neighbor = math.min(rms[i - 1], rms[i + 1]) / level;
    final lostPitch =
        evidence.bestQuality(i) < .52 ||
        (evidence.bestQuality(i - 1) < .49 &&
            evidence.bestQuality(i + 1) < .49);
    final sharpRecovery =
        sound != null &&
        valley <= .58 &&
        rms[i - 1] >= before * .72 &&
        rms[i + 1] >= after * .84 &&
        sound[(i + 1) * 2 + 1] >= .45;
    final restarted = sound == null
        ? valley <= .20 && neighbor <= .56
        : (valley <= .12 && neighbor <= .54) ||
              (lostPitch && valley <= .34 && neighbor <= .56 && flux >= .23) ||
              sharpRecovery;
    if (!restarted) continue;
    yield i;
    lastCut = i;
  }
}

class _PitchEvidence {
  _PitchEvidence(
    Float64List frames,
    Float64List? alternatives,
    ReportAnalysisSettings settings,
  ) : count = frames.length ~/ 3,
      _midi = Float64List(frames.length),
      _quality = Float64List(frames.length) {
    for (var frame = 0; frame < count; frame++) {
      for (var slot = 0; slot < _pitchSlots; slot++) {
        if (slot > 0 && alternatives == null) break;
        final source = slot == 0 ? frames : alternatives!;
        final offset = slot == 0 ? frame * 3 : frame * 6 + (slot - 1) * 3;
        final hz = source[offset];
        final amplitude = source[offset + 1];
        final clarity = source[offset + 2];
        if (!hz.isFinite ||
            hz <= 0 ||
            !amplitude.isFinite ||
            amplitude < .00045 ||
            !clarity.isFinite ||
            clarity < .24) {
          continue;
        }
        final index = frame * _pitchSlots + slot;
        _midi[index] =
            69 + 12 * math.log(hz / settings.referenceA4Hz) / math.ln2;
        _quality[index] = clarity;
      }
    }
  }

  final int count;
  final Float64List _midi;
  final Float64List _quality;

  double bestQuality(int frame) => _quality[frame * _pitchSlots];

  double support(int frame, double midi) {
    final index = _matchingIndex(frame, midi);
    return index < 0 ? 0 : _quality[index];
  }

  int _matchingIndex(int frame, double midi) {
    var best = -1;
    final start = frame * _pitchSlots;
    for (var slot = 0; slot < _pitchSlots; slot++) {
      final index = start + slot;
      if ((_midi[index] - midi).abs() <= .62 &&
          _quality[index] > (best < 0 ? 0 : _quality[best])) {
        best = index;
      }
    }
    return best;
  }

  _Point? _matchingPoint(int frame, double midi) {
    final index = _matchingIndex(frame, midi);
    return index < 0
        ? null
        : (frame: frame, midi: _midi[index], quality: _quality[index]);
  }

  /// The same harmonic ridge can support two octaves for much of a breath.
  /// A true octave change establishes the new root without continuing the
  /// old one. Resolve ambiguous stretches as a whole, keeping measured points
  /// only where the selected octave is actually present.
  List<_Point> resolveOctaves(List<_Point> points, double hopMs) {
    final resolved = <_Point>[];
    final maxGap = math.max(2, (58 / hopMs).round());
    final look = math.max(3, (115 / hopMs).round());
    final edge = math.max(3, (280 / hopMs).round());

    void resolve(int from, int to) {
      final seed = points[from].midi;
      final registers = <int>{
        for (var i = from; i < to; i++) ((points[i].midi - seed) / 12).round(),
      };
      if (registers.length == 1) {
        resolved.addAll(points.getRange(from, to));
        return;
      }
      var best = double.negativeInfinity;
      var register = 0;
      for (final octave in registers) {
        var score = 0.0;
        for (var i = from; i < to; i++) {
          final point = points[i];
          final equivalent =
              point.midi + 12 * (octave - ((point.midi - seed) / 12).round());
          final quality = support(point.frame, equivalent);
          final weight = i - from < edge ? 2.6 : 1.0;
          score += weight * (quality >= .34 ? 1 + quality * .44 : 0);
        }
        if (score > best) {
          best = score;
          register = octave;
        }
      }
      for (var i = from; i < to; i++) {
        final point = points[i];
        final shift = register - ((point.midi - seed) / 12).round();
        final equivalent = point.midi + 12 * shift;
        resolved.add(
          shift == 0
              ? point
              : _matchingPoint(point.frame, equivalent) ??
                    (frame: point.frame, midi: equivalent, quality: 0.0),
        );
      }
    }

    var begin = 0;
    for (var i = 1; i < points.length; i++) {
      final before = points[i - 1];
      final after = points[i];
      final distance = (before.midi - after.midi).abs();
      final octave = (distance - 12).abs() <= .85;
      final fromOpeningPitch = after.midi - points[begin].midi;
      final classDrift =
          (fromOpeningPitch - (fromOpeningPitch / 12).round() * 12).abs();
      if (after.frame - before.frame > maxGap ||
          classDrift > 1.20 ||
          (!octave && distance > .72)) {
        resolve(begin, i);
        begin = i;
        continue;
      }
      if (!octave) continue;
      var leftExclusive = 0;
      var rightExclusive = 0;
      for (var j = math.max(begin, i - look); j < i; j++) {
        if ((points[j].midi - before.midi).abs() <= .72 &&
            support(points[j].frame, after.midi) < .34) {
          leftExclusive++;
        }
      }
      for (var j = i; j < math.min(points.length, i + look); j++) {
        if ((points[j].midi - after.midi).abs() <= .72 &&
            support(points[j].frame, before.midi) < .34) {
          rightExclusive++;
        }
      }
      if (leftExclusive >= 3 &&
          rightExclusive >= 3 &&
          math.max(leftExclusive, rightExclusive) >= 5) {
        resolve(begin, i);
        begin = i;
      }
    }
    if (points.isNotEmpty) resolve(begin, points.length);
    return resolved;
  }

  List<_Point> track() {
    if (count == 0) return const [];
    final back = Uint8List(count * _stateCount);
    var previous = Float64List(_stateCount)
      ..fillRange(0, _pitchSlots, double.negativeInfinity);
    var current = Float64List(_stateCount);
    for (var frame = 0; frame < count; frame++) {
      final start = frame * _pitchSlots;
      for (var slot = 0; slot < _stateCount; slot++) {
        final voiced = slot != _unvoiced;
        final quality = voiced ? _quality[start + slot] : 0.0;
        if (voiced && quality == 0) {
          current[slot] = double.negativeInfinity;
          continue;
        }
        var best = double.negativeInfinity;
        var parent = _unvoiced;
        for (var prior = 0; prior < _stateCount; prior++) {
          if (!previous[prior].isFinite) continue;
          final double cost;
          if (slot == _unvoiced && prior == _unvoiced) {
            cost = 0;
          } else if (slot == _unvoiced || prior == _unvoiced) {
            cost = .67;
          } else {
            final distance =
                (_midi[start + slot] - _midi[start - _pitchSlots + prior])
                    .abs();
            cost = _pitchTransition(distance);
          }
          final score = previous[prior] - cost;
          if (score <= best) continue;
          best = score;
          parent = prior;
        }
        current[slot] = best + (voiced ? (quality - .57) * 3.4 : 0);
        back[frame * _stateCount + slot] = parent;
      }
      final swap = current;
      current = previous;
      previous = swap;
    }
    var slot = _unvoiced;
    var best = previous[slot];
    for (var candidate = 0; candidate < _pitchSlots; candidate++) {
      if (previous[candidate] - .67 <= best) continue;
      best = previous[candidate] - .67;
      slot = candidate;
    }
    final track = <_Point>[];
    for (var frame = count - 1; frame >= 0; frame--) {
      if (slot != _unvoiced) {
        final index = frame * _pitchSlots + slot;
        if (_quality[index] >= .50) {
          track.add((
            frame: frame,
            midi: _midi[index],
            quality: _quality[index],
          ));
        }
      }
      slot = back[frame * _stateCount + slot];
    }
    return track.reversed.toList();
  }
}

double _pitchTransition(double distance) {
  if (distance < .3) return distance * .20;
  if ((distance - 12).abs() < .8) return 2.35;
  return math.min(1.22, .22 + distance * .42);
}

double _median(List<double> values) {
  final sorted = values.toList()..sort();
  final middle = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[middle]
      : (sorted[middle - 1] + sorted[middle]) / 2;
}

List<List<int>> _pitchTrack(
  List<_Point> points,
  int midi,
  double hopMs,
  int startMs,
) {
  final result = <List<int>>[];
  var previousFrame = -2;
  for (final point in points) {
    if (point.frame != previousFrame + 1) result.add([]);
    previousFrame = point.frame;
    final time = (point.frame * hopMs).round() - startMs;
    final run = result.last;
    if (run.isNotEmpty && run[run.length - 2] == time) continue;
    run.addAll([time, ((point.midi - midi) * 100).round()]);
  }
  return result;
}

class _NoteAccumulator {
  final segments = <ReportNoteSegment>[];
  var absolute = 0.0;
  var high = 0.0;
  var low = 0.0;
  var count = 0;
  var highCount = 0;
  var lowCount = 0;

  void add(double cents) {
    count++;
    absolute += cents.abs();
    if (cents >= .5) {
      high += cents;
      highCount++;
    } else if (cents <= -.5) {
      low += cents;
      lowCount++;
    }
  }

  ReportNote toNote(int midi) => ReportNote(
    midi: midi,
    absoluteCents: absolute / count,
    highCents: highCount == 0 ? null : high / highCount,
    lowCents: lowCount == 0 ? null : low / lowCount,
    segments: segments,
  );
}
