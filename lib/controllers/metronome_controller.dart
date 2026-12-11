import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/metronome_preset.dart';
import '../models/metronome_ramp.dart';
import '../services/database_service.dart';
import '../services/metronome_sound_service.dart';
import '../utils/app_constants.dart';

/// 节拍控制器
///
/// 管理节拍的 BPM、节拍模式、预设和音效。
/// 通过 [DatabaseService] 持久化设置，通过 [MetronomeSoundService] 播放音效。
///
/// 主要功能：
/// - BPM 调节与 Tap Tempo
/// - 节拍模式（强/弱/次强/休止）与细分
/// - 预设管理（保存/加载/删除）
/// - 音效风格切换
/// - 闪光/震动反馈
/// - 锁屏后由 Android 前台服务继续计拍
class MetronomeController extends ChangeNotifier {
  MetronomeController(this._databaseService, this._soundService) {
    _ticks = _soundService.ticks.listen(_onTick);
    _ended = _soundService.ended.listen(_onEnded);
  }

  final DatabaseService _databaseService;
  final MetronomeSoundService _soundService;

  static const int minBpm = AppConstants.minBpm;
  static const int maxBpm = AppConstants.maxBpm;
  static const int minBeatsPerBar = AppConstants.minBeatsPerBar;
  static const int maxBeatsPerBar = AppConstants.maxBeatsPerBar;
  static const int maxSubdivisionDotsPerBeat =
      AppConstants.maxSubdivisionDotsPerBeat;
  static const customPresetName = AppConstants.customPresetName;

  bool isLoading = true;
  bool isRunning = false;

  int bpm = 80;
  int currentBeat = 0;
  int currentSubdivision = 0;
  int flashPulse = 0;

  String selectedPresetName = customPresetName;
  List<MetronomePreset> savedPresets = [];
  List<BeatType> beatPattern = [
    BeatType.accent,
    BeatType.normal,
    BeatType.normal,
    BeatType.normal,
  ];
  List<List<BeatType>> subdivisionPatterns = [[], [], [], []];
  MetronomeSoundStyle soundStyle = MetronomeSoundStyle.classic;

  bool flashEnabled = false;
  bool vibrationEnabled = false;

  bool showCometAnimation = false;
  MetronomeRamp rampSettings = MetronomeRamp.defaults;

  Timer? _saveDebounce;
  late final StreamSubscription<MetronomeTick> _ticks;
  late final StreamSubscription<MetronomeEnded> _ended;
  String? errorMessage;
  int _run = 0;
  int _rampRevision = 0;
  ({int id, MetronomeRamp settings})? _activeRamp;
  int? _playingRampId;
  int? _playingBpm;
  final List<DateTime> _tapTempoTimes = [];

  int get beatsPerBar => beatPattern.length;
  bool get hasActiveRamp => _activeRamp != null;
  bool get rampHasStarted => hasActiveRamp && _activeRamp?.id == _playingRampId;
  int get playingBpm => _playingBpm ?? bpm;

  int subdivisionCountForBeat(int index) {
    if (index < 0 || index >= subdivisionPatterns.length) return 0;
    return subdivisionPatterns[index].length;
  }

  Duration get barDuration =>
      Duration(milliseconds: (60000 * beatsPerBar / playingBpm).round());

  void toggleCometAnimation() {
    showCometAnimation = !showCometAnimation;
    notifyListeners();
  }

  Future<void> init() async {
    final rawSettings = await _databaseService.getSetting(
      AppConstants.metronomeSettingsKey,
    );

    if (rawSettings != null) {
      try {
        final map = jsonDecode(rawSettings) as Map<String, dynamic>;
        _loadFromMap(map);
      } catch (e) {
        debugPrint('MetronomeController.init error: $e');
        selectedPresetName = customPresetName;
      }
    }

    isLoading = false;
    notifyListeners();
  }

  void setBpm(int value) {
    final cleanValue = value.clamp(minBpm, maxBpm).toInt();
    if (cleanValue == bpm && !hasActiveRamp) return;

    _activeRamp = null;
    bpm = cleanValue;
    _markChanged();
  }

  void changeBpm(int delta) {
    setBpm(bpm + delta);
  }

  void recordTapTempo() {
    final now = DateTime.now();

    _tapTempoTimes.removeWhere(
      (time) => now.difference(time) > const Duration(seconds: 3),
    );
    _tapTempoTimes.add(now);

    if (_tapTempoTimes.length < 2) return;
    if (_tapTempoTimes.length > 5) {
      _tapTempoTimes.removeAt(0);
    }

    final intervals = <int>[];
    for (var i = 1; i < _tapTempoTimes.length; i++) {
      intervals.add(
        _tapTempoTimes[i].difference(_tapTempoTimes[i - 1]).inMilliseconds,
      );
    }

    final averageMs =
        intervals.reduce((value, element) => value + element) /
        intervals.length;
    if (averageMs <= 0) return;

    setBpm((60000 / averageMs).round());
  }

  void applyPreset(MetronomePreset preset) {
    _applyPreset(preset, shouldSave: true);
  }

  Future<void> saveCurrentPreset(String rawName) async {
    final name = rawName.trim();
    if (name.isEmpty) return;

    final preset = MetronomePreset(
      name: name,
      bpm: bpm,
      beats: List<BeatType>.of(beatPattern),
      subdivisionBeats: _copySubdivisionPatterns(subdivisionPatterns),
    );

    savedPresets = [
      for (final item in savedPresets)
        if (item.name != name) item,
      preset,
    ];
    selectedPresetName = name;

    notifyListeners();
    await _saveSettings();
  }

  Future<void> deletePreset(String name) async {
    savedPresets = [
      for (final item in savedPresets)
        if (item.name != name) item,
    ];

    if (selectedPresetName == name) {
      selectedPresetName = customPresetName;
    }

    notifyListeners();
    await _saveSettings();
  }

  void setBeatCount(int value) {
    final cleanValue = value.clamp(minBeatsPerBar, maxBeatsPerBar).toInt();
    if (cleanValue == beatsPerBar) return;

    if (cleanValue > beatsPerBar) {
      beatPattern = [
        ...beatPattern,
        for (var i = beatsPerBar; i < cleanValue; i++) BeatType.normal,
      ];
      subdivisionPatterns = [
        ...subdivisionPatterns,
        for (var i = subdivisionPatterns.length; i < cleanValue; i++)
          <BeatType>[],
      ];
    } else {
      beatPattern = beatPattern.take(cleanValue).toList();
      subdivisionPatterns = subdivisionPatterns.take(cleanValue).toList();
    }

    _ensureValidPattern();
    currentBeat = math.min(currentBeat, beatsPerBar);
    currentSubdivision = _clampCurrentSubdivision();
    selectedPresetName = customPresetName;
    _markChanged();
  }

  void cycleBeatAt(int index) {
    if (index < 0 || index >= beatPattern.length) return;

    beatPattern = [
      for (var i = 0; i < beatPattern.length; i++)
        if (i == index) beatPattern[i].next else beatPattern[i],
    ];

    _ensureValidPattern();
    selectedPresetName = customPresetName;
    _markChanged();
  }

  void addSubdivisionDotAt(int beatIndex) {
    if (beatIndex < 0 || beatIndex >= subdivisionPatterns.length) return;

    final currentDots = subdivisionPatterns[beatIndex];
    if (currentDots.length >= maxSubdivisionDotsPerBeat) return;

    subdivisionPatterns = [
      for (var i = 0; i < subdivisionPatterns.length; i++)
        if (i == beatIndex)
          [...subdivisionPatterns[i], BeatType.normal]
        else
          List<BeatType>.of(subdivisionPatterns[i]),
    ];

    selectedPresetName = customPresetName;
    _markChanged();
  }

  void removeSubdivisionDotAt(int beatIndex) {
    if (beatIndex < 0 || beatIndex >= subdivisionPatterns.length) return;

    final currentDots = subdivisionPatterns[beatIndex];
    if (currentDots.isEmpty) return;

    subdivisionPatterns = [
      for (var i = 0; i < subdivisionPatterns.length; i++)
        if (i == beatIndex)
          subdivisionPatterns[i].take(currentDots.length - 1).toList()
        else
          List<BeatType>.of(subdivisionPatterns[i]),
    ];

    currentSubdivision = _clampCurrentSubdivision();
    selectedPresetName = customPresetName;
    _markChanged();
  }

  void cycleSubdivisionDotAt(int beatIndex, int dotIndex) {
    if (beatIndex < 0 || beatIndex >= subdivisionPatterns.length) return;
    if (dotIndex < 0 || dotIndex >= subdivisionPatterns[beatIndex].length) {
      return;
    }

    subdivisionPatterns = [
      for (var beat = 0; beat < subdivisionPatterns.length; beat++)
        if (beat == beatIndex)
          [
            for (var dot = 0; dot < subdivisionPatterns[beat].length; dot++)
              if (dot == dotIndex)
                subdivisionPatterns[beat][dot].next
              else
                subdivisionPatterns[beat][dot],
          ]
        else
          List<BeatType>.of(subdivisionPatterns[beat]),
    ];

    selectedPresetName = customPresetName;
    _markChanged();
  }

  void setSoundStyle(MetronomeSoundStyle value) {
    if (value == soundStyle) return;

    soundStyle = value;
    _markChanged();
  }

  void setFlashEnabled(bool value) {
    if (value == flashEnabled) return;

    flashEnabled = value;
    _markChanged();
  }

  void setVibrationEnabled(bool value) {
    if (value == vibrationEnabled) return;

    vibrationEnabled = value;
    _markChanged();
  }

  void toggle() {
    if (isRunning) {
      stop();
      return;
    }

    start();
  }

  void startRamp(MetronomeRamp settings) {
    if (!settings.isValid) return;
    rampSettings = settings;
    _activeRamp = (id: ++_rampRevision, settings: settings);
    if (isRunning) {
      _markChanged();
    } else {
      bpm = settings.startBpm;
      _scheduleSaveSettings();
      start();
    }
  }

  void stopRamp() {
    if (!hasActiveRamp) return;
    setBpm(bpm);
  }

  void start() {
    if (isRunning) return;
    isRunning = true;
    errorMessage = null;
    final run = ++_run;
    unawaited(_startSound(run));
    notifyListeners();
  }

  Future<void> _startSound(int run) async {
    try {
      await _soundService.start(_soundPattern);
    } catch (_) {
      _onEnded((session: run, bpm: null, rampId: null, error: '无法启动后台节拍器。'));
    }
  }

  void stop() {
    if (!isRunning) return;
    _resetClock();
    unawaited(_stopSound(_run));
    notifyListeners();
  }

  Future<void> _stopSound(int session) async {
    try {
      await _soundService.stop(session);
    } catch (error) {
      debugPrint('Metronome stop: $error');
    }
  }

  void _resetClock() {
    if (hasActiveRamp) _scheduleSaveSettings();
    _activeRamp = null;
    _playingRampId = null;
    _playingBpm = null;
    isRunning = false;
    currentBeat = 0;
    currentSubdivision = 0;
    flashPulse = 0;
  }

  void _onEnded(MetronomeEnded ended) {
    if (!isRunning || ended.session != _run) return;
    if (ended.bpm case final tempo?) _applyRampTempo(tempo, ended.rampId);
    _resetClock();
    errorMessage = ended.error;
    notifyListeners();
  }

  void _onTick(MetronomeTick tick) {
    if (!isRunning || tick.session != _run) return;
    _playingBpm = tick.bpm;
    _playingRampId = tick.rampId;
    _applyRampTempo(tick.bpm, tick.rampId);
    currentBeat = tick.beat.clamp(1, beatsPerBar);
    currentSubdivision = tick.subdivision.clamp(
      0,
      subdivisionCountForBeat(currentBeat - 1),
    );
    if (tick.pulse) flashPulse++;
    notifyListeners();
  }

  void _applyRampTempo(int tempo, int? rampId) {
    if (rampId != null && _activeRamp?.id == rampId) bpm = tempo;
  }

  void _applyPreset(MetronomePreset preset, {required bool shouldSave}) {
    _activeRamp = null;
    bpm = preset.bpm;
    beatPattern = List.of(preset.beats);
    subdivisionPatterns = _copySubdivisionPatterns(preset.subdivisionBeats);
    selectedPresetName = preset.name;
    currentBeat = math.min(currentBeat, beatsPerBar);
    currentSubdivision = _clampCurrentSubdivision();

    if (shouldSave) {
      _markChanged();
    } else {
      notifyListeners();
    }
  }

  MetronomePattern get _soundPattern => (
    session: _run,
    bpm: bpm,
    roles: [
      for (var i = 0; i < beatsPerBar; i++)
        [
          _roleForBeatType(beatPattern[i]),
          for (final type in subdivisionPatterns[i]) _roleForBeatType(type),
        ],
    ],
    soundStyle: soundStyle,
    vibrate: vibrationEnabled,
    ramp: _activeRamp,
  );

  MetronomeSoundRole _roleForBeatType(BeatType type) => switch (type) {
    BeatType.accent => MetronomeSoundRole.downbeat,
    BeatType.subaccent => MetronomeSoundRole.upbeat,
    BeatType.normal => MetronomeSoundRole.subdivision,
    BeatType.rest => MetronomeSoundRole.rest,
  };

  Future<void> _updateSound() async {
    try {
      await _soundService.update(_soundPattern);
    } catch (error) {
      debugPrint('Metronome update: $error');
    }
  }

  void _loadFromMap(Map<String, dynamic> map) {
    bpm = (map['bpm'] as int? ?? bpm).clamp(minBpm, maxBpm).toInt();
    rampSettings = MetronomeRamp.fromMap(map['rampSettings']) ?? rampSettings;
    selectedPresetName =
        map['selectedPresetName'] as String? ?? selectedPresetName;
    final presetValues = map['savedPresets'];
    if (presetValues is List) {
      savedPresets = [
        for (final value in presetValues)
          if (value is Map)
            _cleanPreset(
              MetronomePreset.fromMap(Map<String, dynamic>.from(value)),
            ),
      ].where((preset) => preset.name.isNotEmpty).toList();
    }
    soundStyle = MetronomeSoundStyle.fromName(map['soundStyle'] as String?);
    flashEnabled = map['flashEnabled'] as bool? ?? flashEnabled;
    vibrationEnabled = map['vibrationEnabled'] as bool? ?? vibrationEnabled;

    final patternValues = map['beatPattern'];
    if (patternValues is List) {
      beatPattern = patternValues
          .map((value) => BeatType.fromValue(value is int ? value : 1))
          .take(maxBeatsPerBar)
          .toList();
    }

    final subdivisionPatternValues = map['subdivisionPatterns'];
    if (subdivisionPatternValues is List) {
      subdivisionPatterns = _parseSubdivisionPatterns(subdivisionPatternValues);
    }

    _ensureValidPattern();
    if (selectedPresetName != customPresetName &&
        !savedPresets.any((preset) => preset.name == selectedPresetName)) {
      selectedPresetName = customPresetName;
    }
  }

  static MetronomePreset _cleanPreset(MetronomePreset preset) {
    final beats = preset.beats.isEmpty
        ? const [BeatType.accent]
        : preset.beats.take(maxBeatsPerBar).toList();
    final dots = _copySubdivisionPatterns(preset.subdivisionBeats)
        .take(beats.length)
        .map((row) => row.take(maxSubdivisionDotsPerBeat).toList())
        .toList();

    return MetronomePreset(
      name: preset.name,
      bpm: preset.bpm.clamp(minBpm, maxBpm).toInt(),
      beats: beats,
      subdivisionBeats: [
        ...dots,
        for (var i = dots.length; i < beats.length; i++) <BeatType>[],
      ],
    );
  }

  static List<List<BeatType>> _parseSubdivisionPatterns(List<dynamic> values) {
    return values.take(maxBeatsPerBar).map((row) {
      if (row is! List) return <BeatType>[];
      return row
          .take(maxSubdivisionDotsPerBeat)
          .map((value) => BeatType.fromValue(value is int ? value : 1))
          .toList();
    }).toList();
  }

  void _ensureValidPattern() {
    if (beatPattern.isEmpty) {
      beatPattern = [BeatType.accent];
    }
    if (beatPattern.length > maxBeatsPerBar) {
      beatPattern = beatPattern.take(maxBeatsPerBar).toList();
    }
    if (subdivisionPatterns.length < beatPattern.length) {
      subdivisionPatterns = [
        ...subdivisionPatterns,
        for (var i = subdivisionPatterns.length; i < beatPattern.length; i++)
          <BeatType>[],
      ];
    }
    if (subdivisionPatterns.length > beatPattern.length) {
      subdivisionPatterns = subdivisionPatterns
          .take(beatPattern.length)
          .toList();
    }
    subdivisionPatterns = [
      for (final dots in subdivisionPatterns)
        dots.take(maxSubdivisionDotsPerBeat).toList(),
    ];
    if (!beatPattern.contains(BeatType.accent)) {
      beatPattern[0] = BeatType.accent;
    }
  }

  int _clampCurrentSubdivision() {
    if (currentBeat <= 0) return 0;
    return math.min(
      currentSubdivision,
      subdivisionCountForBeat(currentBeat - 1),
    );
  }

  void _markChanged() {
    if (isRunning) unawaited(_updateSound());
    _scheduleSaveSettings();
    notifyListeners();
  }

  void _scheduleSaveSettings() {
    if (isLoading) return;

    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 400), () {
      unawaited(_saveSettings());
    });
  }

  Future<void> _saveSettings() async {
    final map = {
      'bpm': bpm,
      'rampSettings': rampSettings.toMap(),
      'selectedPresetName': selectedPresetName,
      'savedPresets': savedPresets.map((preset) => preset.toMap()).toList(),
      'beatPattern': beatPattern.map((beat) => beat.value).toList(),
      'subdivisionPatterns': [
        for (final dots in subdivisionPatterns)
          dots.map((beat) => beat.value).toList(),
      ],
      'soundStyle': soundStyle.name,
      'flashEnabled': flashEnabled,
      'vibrationEnabled': vibrationEnabled,
    };

    await _databaseService.setSetting(
      AppConstants.metronomeSettingsKey,
      jsonEncode(map),
    );
  }

  static List<List<BeatType>> _copySubdivisionPatterns(
    List<List<BeatType>> source,
  ) {
    return [for (final row in source) List<BeatType>.of(row)];
  }

  @override
  void dispose() {
    if (isRunning) unawaited(_stopSound(_run));
    _resetClock();
    unawaited(_ticks.cancel());
    unawaited(_ended.cancel());
    _soundService.dispose();
    _saveDebounce?.cancel();
    super.dispose();
  }
}
