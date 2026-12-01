import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/musical_scale.dart';
import '../models/pitch_reading.dart';
import '../models/pitch_trace_recording.dart';
import '../models/recording_report.dart';
import '../services/database_service.dart';
import '../services/pitch_trace_service.dart';
import '../services/recording_report_service.dart';
import '../utils/app_constants.dart';
import '../utils/app_lifecycle_observer.dart';

/// 听音控制器
///
/// 管理实时音高检测、录音和回放。
/// 通过 [DatabaseService] 持久化设置，通过 [PitchTraceService] 访问原生音频能力。
///
/// 主要功能：
/// - 实时音高检测与轨迹绘制
/// - 录音启停与元数据管理
/// - 录音回放控制（播放/暂停/跳转）
/// - 频率范围与音阶过滤设置
/// - 后台自动停止（通过 [attachLifecycleObserver]）
class PitchTraceController extends ChangeNotifier {
  PitchTraceController(
    this._databaseService,
    this._pitchTraceService, {
    this.reports,
  });

  static const defaultMinFrequency = AppConstants.defaultMinFrequency;
  static const defaultMaxFrequency = AppConstants.defaultMaxFrequency;
  static const minAllowedFrequency = AppConstants.minAllowedFrequency;
  static const maxAllowedFrequency = AppConstants.maxAllowedFrequency;
  static const defaultVisibleDurationMs = AppConstants.defaultVisibleDurationMs;
  static const defaultMidiSpan = AppConstants.defaultMidiSpan;
  static const visibleDurationStepsMs = [
    3000.0,
    4000.0,
    5000.0,
    6000.0,
    8000.0,
    10000.0,
    12000.0,
    16000.0,
    20000.0,
    24000.0,
    30000.0,
  ];
  static const midiSpanSteps = [12.0, 16.0, 20.0, 24.0, 30.0, 36.0, 48.0];

  final DatabaseService _databaseService;
  final PitchTraceService _pitchTraceService;
  final RecordingReportService? reports;
  ReportAnalysisSettings? _recordingReportSettings;
  ReportPracticeContext _recordingPractice = const ReportPracticeContext();
  int reportRevision = 0;
  String? get recordingProjectId =>
      isRunning ? _recordingPractice.exerciseId : null;
  int? _startedRecordingAtMs;

  Stream<void> get onExcerptComplete => _pitchTraceService.onPlaybackComplete;

  ReportAnalysisSettings _reportSettings({required bool atRecording}) =>
      ReportAnalysisSettings(
        referenceA4Hz: _referenceA4Hz,
        minHz: ReportAnalysisSettings.reportMinHz,
        maxHz: ReportAnalysisSettings.reportMaxHz,
        capturedAtRecording: atRecording,
      );

  Future<int> reportForPath(String path) {
    final recording = _recordings.firstWhere((item) => item.path == path);
    return reports!.ensureReport(
      recording,
      _reportSettings(atRecording: false),
    );
  }

  Future<void> reanalyzeReport(String path) async {
    final recording = _recordings.firstWhere((item) => item.path == path);
    await reports!.refreshReport(
      recording,
      _reportSettings(atRecording: false),
    );
    reportRevision++;
    if (hasListeners) notifyListeners();
  }

  String? audioPathForReport(String? audioName) {
    if (audioName == null) return null;
    for (final recording in _recordings) {
      if (recording.name == audioName && File(recording.path).existsSync()) {
        return recording.path;
      }
    }
    return null;
  }

  Future<void> playReportExcerpt(String path, int startMs, int endMs) async {
    if (isRunning || isBusy) throw StateError('正在录音，请先停止录音。');
    if (isPlaying) await stopPlayback();
    await reports!.playExcerpt(path, startMs, endMs);
  }

  Future<void> stopReportExcerpt() => _pitchTraceService.stopPlayback();

  bool isRunning = false;
  bool isBusy = false;
  String? errorMessage;
  PitchReading? reading;

  final List<PitchReading> _history = [];
  List<PitchReading> get history => List.unmodifiable(_history);

  String? latestRecordingPath;
  bool isPlaying = false;
  bool isPaused = false;
  String? playingPath;
  String? playingName;

  bool isRecordingPaused = false;
  int _pauseStartMs = 0;
  int _totalPauseOffsetMs = 0;

  int _playbackPositionMs = 0;
  int get playbackPositionMs => _playbackPositionMs;

  final List<PitchTraceRecording> _recordings = [];
  List<PitchTraceRecording> get recordings => List.unmodifiable(_recordings);

  StreamSubscription<PitchReading>? _readingSubscription;
  StreamSubscription<void>? _playbackCompleteSubscription;
  Timer? _playbackTimer;
  Timer? _settingsSaveDebounce;
  AppLifecycleObserver? _lifecycleObserver;
  bool _pausedByLifecycle = false;
  int _playbackStartRealMs = 0;
  int _playbackPausedOffset = 0;
  int _playbackDurationMs = 0;

  /// notifyListeners 节流：限制 UI 刷新频率为 ~30Hz
  int _lastNotifyMs = 0;
  static const _notifyThrottleMs = 33; // ~30fps

  /// 音高历史硬性容量上限，作为时间窗口之外的安全网
  static const _maxHistoryLength = 20000;

  double _referenceA4Hz = defaultReferenceA4Hz;
  double get referenceA4Hz => _referenceA4Hz;

  double _minFrequency = defaultMinFrequency;
  double get minFrequency => _minFrequency;

  double _maxFrequency = defaultMaxFrequency;
  double get maxFrequency => _maxFrequency;

  double _visibleDurationMs = defaultVisibleDurationMs;
  double get visibleDurationMs => _visibleDurationMs;

  double _midiSpan = defaultMidiSpan;
  double get midiSpan => _midiSpan;

  /// 渐变色阈值：绿色范围（±cents）
  double _greenThresholdCents = 5.0;
  double get greenThresholdCents => _greenThresholdCents;

  /// 渐变色阈值：黄色范围（±cents）
  double _yellowThresholdCents = 15.0;
  double get yellowThresholdCents => _yellowThresholdCents;

  /// 窗口大小：1024/2048/4096
  int _windowSize = 2048;
  int get windowSize => _windowSize;

  /// 重叠比例：0.0/0.25/0.5/0.75
  double _overlapRatio = 0.5;
  double get overlapRatio => _overlapRatio;

  /// 窗口大小选项
  static const windowSizeSteps = [1024, 2048, 4096, 8192];

  /// 重叠比例选项
  static const overlapRatioSteps = [0.0, 0.25, 0.5, 0.75];

  MusicalScale _scale = const MusicalScale(root: 'C', type: ScaleType.major);
  MusicalScale get scale => _scale;

  static const minCenterMidi = 36;
  static const maxCenterMidi = 96;
  int _centerMidi = 72;
  int get centerMidi => _centerMidi;

  final List<PitchReading> _loadedRecordingHistory = [];
  List<PitchReading> get loadedRecordingHistory =>
      List.unmodifiable(_loadedRecordingHistory);
  String? _loadedRecordingPath;

  final Map<String, _RecordingMetadata> _recordingMetadata = {};

  Future<void> init() async {
    await Future.wait([_loadSettings(), _loadRecordingMetadata()]);
    notifyListeners();
  }

  Future<void> _loadSettings() async {
    final rawSettings = await _databaseService.getSetting(
      AppConstants.pitchTraceSettingsKey,
    );
    if (rawSettings == null) return;

    try {
      final map = jsonDecode(rawSettings) as Map<String, dynamic>;
      _referenceA4Hz = _readDouble(
        map['referenceA4Hz'],
        defaultReferenceA4Hz,
      ).clamp(438.0, 442.0).toDouble();
      var minFrequency = _readDouble(map['minFrequency'], defaultMinFrequency);
      final maxFrequency = _readDouble(
        map['maxFrequency'],
        defaultMaxFrequency,
      );
      if (map['pitchDetectorVersion'] != 2 && minFrequency == 240.0) {
        minFrequency = defaultMinFrequency;
      }
      _applyFrequencyRange(minFrequency, maxFrequency);
      _visibleDurationMs = _nearestStep(
        _readDouble(map['visibleDurationMs'], defaultVisibleDurationMs),
        visibleDurationStepsMs,
      );
      _midiSpan = _nearestStep(
        _readDouble(map['midiSpan'], defaultMidiSpan),
        midiSpanSteps,
      );
      _centerMidi = _readDouble(
        map['centerMidi'],
        72,
      ).round().clamp(minCenterMidi, maxCenterMidi);
      _greenThresholdCents = _readDouble(
        map['greenThresholdCents'],
        5.0,
      ).clamp(1.0, 20.0);
      _yellowThresholdCents = _readDouble(
        map['yellowThresholdCents'],
        15.0,
      ).clamp(5.0, 40.0);
      _windowSize = _readInt(map['windowSize'], 2048);
      if (!windowSizeSteps.contains(_windowSize)) {
        _windowSize = 2048;
      }
      _overlapRatio = _readDouble(map['overlapRatio'], 0.5);
      if (!overlapRatioSteps.contains(_overlapRatio)) {
        _overlapRatio = 0.5;
      }
    } catch (e) {
      debugPrint('PitchTraceController._loadSettings error: $e');
    }
  }

  Future<void> _saveSettings() async {
    final map = {
      'referenceA4Hz': _referenceA4Hz,
      'minFrequency': _minFrequency,
      'maxFrequency': _maxFrequency,
      'pitchDetectorVersion': 2,
      'visibleDurationMs': _visibleDurationMs,
      'midiSpan': _midiSpan,
      'centerMidi': _centerMidi,
      'greenThresholdCents': _greenThresholdCents,
      'yellowThresholdCents': _yellowThresholdCents,
      'windowSize': _windowSize,
      'overlapRatio': _overlapRatio,
    };
    await _databaseService.setSetting(
      AppConstants.pitchTraceSettingsKey,
      jsonEncode(map),
    );
  }

  void _scheduleSettingsSave() {
    _settingsSaveDebounce?.cancel();
    _settingsSaveDebounce = Timer(const Duration(milliseconds: 250), () {
      unawaited(_saveSettings());
    });
  }

  void setReferenceA4Hz(double value) {
    final cleanValue = value.clamp(438.0, 442.0).roundToDouble();
    if (cleanValue == _referenceA4Hz) return;
    _referenceA4Hz = cleanValue;
    _scheduleSettingsSave();
    notifyListeners();
  }

  void setFrequencyRange(double minFrequency, double maxFrequency) {
    final previousMin = _minFrequency;
    final previousMax = _maxFrequency;
    _applyFrequencyRange(minFrequency, maxFrequency);
    if (previousMin == _minFrequency && previousMax == _maxFrequency) return;
    _scheduleSettingsSave();
    notifyListeners();
  }

  void resetFrequencyRange() {
    setFrequencyRange(defaultMinFrequency, defaultMaxFrequency);
  }

  void setVisibleDurationMs(double value) {
    final cleanValue = _nearestStep(value, visibleDurationStepsMs);
    if (cleanValue == _visibleDurationMs) return;
    _visibleDurationMs = cleanValue;
    _scheduleSettingsSave();
    notifyListeners();
  }

  void setMidiSpan(double value) {
    final cleanValue = _nearestStep(value, midiSpanSteps);
    if (cleanValue == _midiSpan) return;
    _midiSpan = cleanValue;
    _scheduleSettingsSave();
    notifyListeners();
  }

  void setGreenThresholdCents(double value) {
    final cleanValue = value.clamp(1.0, 20.0);
    if (cleanValue == _greenThresholdCents) return;
    _greenThresholdCents = cleanValue;
    // 确保黄色阈值大于绿色阈值
    if (_yellowThresholdCents <= _greenThresholdCents) {
      _yellowThresholdCents = _greenThresholdCents + 5.0;
    }
    _scheduleSettingsSave();
    notifyListeners();
  }

  void setYellowThresholdCents(double value) {
    final cleanValue = value.clamp(5.0, 40.0);
    if (cleanValue == _yellowThresholdCents) return;
    _yellowThresholdCents = cleanValue;
    // 确保黄色阈值大于绿色阈值
    if (_yellowThresholdCents <= _greenThresholdCents) {
      _greenThresholdCents = _yellowThresholdCents - 5.0;
    }
    _scheduleSettingsSave();
    notifyListeners();
  }

  void setWindowSize(int value) {
    if (!windowSizeSteps.contains(value)) return;
    if (value == _windowSize) return;
    _windowSize = value;
    _scheduleSettingsSave();
    notifyListeners();
  }

  void setOverlapRatio(double value) {
    if (!overlapRatioSteps.contains(value)) return;
    if (value == _overlapRatio) return;
    _overlapRatio = value;
    _scheduleSettingsSave();
    notifyListeners();
  }

  void _applyFrequencyRange(double minFrequency, double maxFrequency) {
    final low = minFrequency.clamp(minAllowedFrequency, maxAllowedFrequency);
    final high = maxFrequency.clamp(minAllowedFrequency, maxAllowedFrequency);
    final cleanLow = low < high ? low : high;
    final cleanHigh = high > low ? high : low;
    _minFrequency = cleanLow.roundToDouble();
    _maxFrequency = cleanHigh.roundToDouble();
    if (_maxFrequency - _minFrequency < 50) {
      _maxFrequency = (_minFrequency + 50)
          .clamp(minAllowedFrequency, maxAllowedFrequency)
          .toDouble();
      if (_maxFrequency - _minFrequency < 50) {
        _minFrequency = (_maxFrequency - 50)
            .clamp(minAllowedFrequency, maxAllowedFrequency)
            .toDouble();
      }
    }
  }

  Future<void> toggle() async {
    if (isRunning) {
      await stop();
      return;
    }
    await start();
  }

  Future<void> start({
    ReportPracticeContext practice = const ReportPracticeContext(),
  }) async {
    if (isBusy || isRunning) return;

    isBusy = true;
    _recordingPractice = practice;
    errorMessage = null;
    _history.clear();
    _loadedRecordingHistory.clear();
    _loadedRecordingPath = null;
    latestRecordingPath = null;
    isRecordingPaused = false;
    _pauseStartMs = 0;
    _totalPauseOffsetMs = 0;

    // 互斥：开始录音前停止播放
    if (isPlaying) {
      await _pitchTraceService.stopPlayback();
      _stopPlaybackTimer();
      _playbackCompleteSubscription?.cancel();
      _playbackCompleteSubscription = null;
      playingPath = null;
      playingName = null;
      isPlaying = false;
      isPaused = false;
      _playbackPositionMs = 0;
      _playbackDurationMs = 0;
    }

    notifyListeners();

    try {
      _listenToReadings();
      _recordingReportSettings = _reportSettings(atRecording: true);
      await _pitchTraceService.start(
        minFrequency: _minFrequency,
        maxFrequency: _maxFrequency,
        windowSize: _windowSize,
        overlapRatio: _overlapRatio,
      );
      _startedRecordingAtMs = DateTime.now().millisecondsSinceEpoch;
      isRunning = true;
    } on PitchTraceException catch (error) {
      errorMessage = error.message;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  void _listenToReadings() {
    _readingSubscription?.cancel();
    _readingSubscription = _pitchTraceService.readings.listen((value) {
      reading = value;
      if (isRecordingPaused) {
        _throttledNotify();
        return;
      }
      if (value.hasPitch) {
        final adjusted = _totalPauseOffsetMs > 0
            ? PitchReading(
                frequency: value.frequency,
                amplitude: value.amplitude,
                clarity: value.clarity,
                timestampMillis: value.timestampMillis - _totalPauseOffsetMs,
              )
            : value;
        _history.add(adjusted);
        final cutoff = adjusted.timestampMillis - AppConstants.historyWindowMs;
        _history.removeWhere((r) => r.timestampMillis < cutoff);
        // 硬性容量上限：时间窗口移除之外的安全网
        if (_history.length > _maxHistoryLength) {
          _history.removeRange(0, _history.length - _maxHistoryLength);
        }
      }
      _throttledNotify();
    });
  }

  /// 节流版 notifyListeners，限制 UI 刷新频率为 ~30Hz
  void _throttledNotify() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastNotifyMs >= _notifyThrottleMs) {
      _lastNotifyMs = now;
      notifyListeners();
    }
  }

  Future<void> pauseRecording() async {
    if (!isRunning || isRecordingPaused) return;
    try {
      await _pitchTraceService.pauseRecording();
      isRecordingPaused = true;
      _pauseStartMs = DateTime.now().millisecondsSinceEpoch;
      notifyListeners();
    } on PitchTraceException catch (error) {
      errorMessage = error.message;
      notifyListeners();
    }
  }

  Future<void> resumeRecording() async {
    if (!isRunning || !isRecordingPaused) return;
    try {
      await _pitchTraceService.resumeRecording();
      isRecordingPaused = false;
      _totalPauseOffsetMs +=
          DateTime.now().millisecondsSinceEpoch - _pauseStartMs;
      notifyListeners();
    } on PitchTraceException catch (error) {
      errorMessage = error.message;
      notifyListeners();
    }
  }

  Future<void> stop() async {
    if (isBusy || !isRunning) return;

    isRecordingPaused = false;
    isBusy = true;
    notifyListeners();

    try {
      final historyToSave = List<PitchReading>.from(_history);
      latestRecordingPath = await _pitchTraceService.stop();
      isRunning = false;
      if (latestRecordingPath != null) {
        if (historyToSave.isNotEmpty) {
          _savePitchHistory(latestRecordingPath!, historyToSave);
        }
        await loadRecordings();
        final reportService = reports;
        if (reportService != null) {
          for (final recording in _recordings) {
            if (recording.path != latestRecordingPath) continue;
            final settings =
                _recordingReportSettings ?? _reportSettings(atRecording: false);
            final startedAt = _startedRecordingAtMs;
            // Save the recording's analysis settings before allowing another take.
            try {
              await reportService.store.prepare(
                audioName: recording.name,
                recordedAtMs: startedAt ?? recording.lastModified,
                title: recording.title,
                note: recording.note,
                settings: settings,
                practice: _recordingPractice,
              );
              unawaited(_generateReport(recording, settings, startedAt));
            } catch (error) {
              debugPrint('Recording report draft: $error');
            }
            break;
          }
        }
      }
    } on PitchTraceException catch (error) {
      errorMessage = error.message;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> _generateReport(
    PitchTraceRecording recording,
    ReportAnalysisSettings settings,
    int? recordedAtMs,
  ) async {
    try {
      await reports!.ensureReport(
        recording,
        settings,
        recordedAtMs: recordedAtMs,
      );
      reportRevision++;
      if (hasListeners) notifyListeners();
    } catch (error) {
      debugPrint('Recording report: $error');
    }
  }

  void _savePitchHistory(String wavPath, List<PitchReading> history) {
    try {
      final jsonPath = wavPath.replaceAll('.wav', '.json');
      final file = File(jsonPath);
      final list = history
          .where((r) => r.hasPitch)
          .map(
            (r) => {
              'frequency': r.frequency,
              'amplitude': r.amplitude,
              'clarity': r.clarity,
              'timestampMillis': r.timestampMillis,
            },
          )
          .toList();
      file.writeAsStringSync(jsonEncode(list));
    } catch (e) {
      debugPrint('PitchTraceController._savePitchHistory error: $e');
    }
  }

  List<PitchReading> _loadPitchHistory(String wavPath) {
    try {
      final jsonPath = wavPath.replaceAll('.wav', '.json');
      final file = File(jsonPath);
      if (!file.existsSync()) return [];
      final list = jsonDecode(file.readAsStringSync()) as List;
      return list.map((item) {
        final m = Map<String, Object?>.from(item as Map);
        return PitchReading.fromMap(m);
      }).toList();
    } catch (e) {
      debugPrint('PitchTraceController._loadPitchHistory error: $e');
      return [];
    }
  }

  Future<void> loadRecordingForDisplay(String path) async {
    _loadedRecordingHistory.clear();
    _loadedRecordingPath = path;
    final history = _loadPitchHistory(path);
    _loadedRecordingHistory.addAll(history);
    notifyListeners();
  }

  void clearLoadedRecording() {
    _loadedRecordingHistory.clear();
    _loadedRecordingPath = null;
    notifyListeners();
  }

  Future<void> loadRecordings() async {
    try {
      await _loadRecordingMetadata();
      final recordings = await _pitchTraceService.listRecordings();
      final activePaths = recordings.map((r) => r.path).toSet();
      _recordingMetadata.removeWhere((path, _) => !activePaths.contains(path));
      _recordings.clear();
      _recordings.addAll(recordings.map(_applyRecordingMetadata));
      await _saveRecordingMetadata();
      notifyListeners();
    } on PitchTraceException catch (error) {
      errorMessage = error.message;
    }
  }

  Future<void> renameRecording(String path, String title) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) return;
    final existing = _recordingMetadata[path] ?? const _RecordingMetadata();
    _recordingMetadata[path] = existing.copyWith(title: cleanTitle);
    _refreshRecordingMetadata(path);
    if (playingPath == path) playingName = cleanTitle;
    await _saveRecordingMetadata();
    await _syncReportMetadata(path, title: cleanTitle);
    notifyListeners();
  }

  Future<void> saveRecordingNote(String path, String note) async {
    final existing = _recordingMetadata[path] ?? const _RecordingMetadata();
    _recordingMetadata[path] = existing.copyWith(note: note.trim());
    _refreshRecordingMetadata(path);
    await _saveRecordingMetadata();
    await _syncReportMetadata(path, note: note.trim());
    notifyListeners();
  }

  Future<void> _syncReportMetadata(
    String path, {
    String? title,
    String? note,
  }) async {
    final reportStore = reports?.store;
    if (reportStore == null) return;
    for (final recording in _recordings) {
      if (recording.path != path) continue;
      final entry = await reportStore.findByAudio(recording.name);
      if (entry != null) {
        await reportStore.updateMetadata(
          entry.summary.id,
          title: title,
          note: note,
        );
      }
      return;
    }
  }

  String recordingDisplayName(String path, {String? fallback}) {
    final title = _recordingMetadata[path]?.title.trim();
    if (title != null && title.isNotEmpty) return title;
    for (final recording in _recordings) {
      if (recording.path == path) {
        return fallback ?? recording.name;
      }
    }
    return fallback ?? path.split('/').last;
  }

  String recordingNote(String path) {
    return _recordingMetadata[path]?.note ?? '';
  }

  PitchTraceRecording _applyRecordingMetadata(PitchTraceRecording recording) {
    final metadata = _recordingMetadata[recording.path];
    if (metadata == null) return recording;
    return recording.copyWith(title: metadata.title, note: metadata.note);
  }

  void _refreshRecordingMetadata(String path) {
    final index = _recordings.indexWhere((r) => r.path == path);
    if (index < 0) return;
    _recordings[index] = _applyRecordingMetadata(_recordings[index]);
  }

  Future<void> _loadRecordingMetadata() async {
    final rawMetadata = await _databaseService.getSetting(
      AppConstants.recordingMetadataKey,
    );
    if (rawMetadata == null) return;

    try {
      final decoded = jsonDecode(rawMetadata) as Map<String, dynamic>;
      _recordingMetadata
        ..clear()
        ..addAll(
          decoded.map((path, value) {
            final map = Map<String, dynamic>.from(value as Map);
            return MapEntry(path, _RecordingMetadata.fromJson(map));
          }),
        );
    } catch (e) {
      debugPrint('PitchTraceController._loadRecordingMetadata error: $e');
    }
  }

  Future<void> _saveRecordingMetadata() async {
    final metadata = Map<String, dynamic>.fromEntries(
      _recordingMetadata.entries
          .where(
            (entry) =>
                entry.value.title.trim().isNotEmpty ||
                entry.value.note.trim().isNotEmpty,
          )
          .map((entry) => MapEntry(entry.key, entry.value.toJson())),
    );
    await _databaseService.setSetting(
      AppConstants.recordingMetadataKey,
      jsonEncode(metadata),
    );
  }

  Future<void> deleteRecording(String path) async {
    try {
      final reportStore = reports?.store;
      final audioName = reportStore != null
          ? _recordings.firstWhere((recording) => recording.path == path).name
          : null;
      if (audioName != null) {
        // Keep the only copy of the audio until the complete report is durable.
        await reportForPath(path);
      }
      if (playingPath == path) await stopPlayback();
      await _pitchTraceService.deleteRecording(path);
      if (audioName != null) await reportStore!.detachAudio(audioName);
      try {
        final jsonPath = path.replaceAll('.wav', '.json');
        final file = File(jsonPath);
        if (file.existsSync()) file.deleteSync();
      } catch (e) {
        debugPrint(
          'PitchTraceController.deleteRecording json cleanup error: $e',
        );
      }
      _recordings.removeWhere((r) => r.path == path);
      if (_recordingMetadata.remove(path) != null) {
        await _saveRecordingMetadata();
      }
      if (_loadedRecordingPath == path) {
        _loadedRecordingHistory.clear();
        _loadedRecordingPath = null;
      }
      if (latestRecordingPath == path) latestRecordingPath = null;
      if (playingPath == path) {
        _stopPlaybackTimer();
        playingPath = null;
        playingName = null;
        isPlaying = false;
        isPaused = false;
        _playbackPositionMs = 0;
      }
      notifyListeners();
    } on PitchTraceException catch (error) {
      errorMessage = error.message;
      if (reports != null) rethrow;
    }
  }

  Future<void> playRecording(String path) async {
    try {
      // 互斥：开始播放前停止录音
      if (isRunning) {
        await stop();
      }

      await _pitchTraceService.stopPlayback();
      _stopPlaybackTimer();
      _playbackCompleteSubscription?.cancel();

      _loadedRecordingHistory.clear();
      _loadedRecordingPath = path;
      final history = _loadPitchHistory(path);
      _loadedRecordingHistory.addAll(history);

      final result = await _pitchTraceService.playRecording(path);
      playingPath = path;
      playingName = recordingDisplayName(
        path,
        fallback: result?['name'] ?? '录音',
      );
      isPlaying = true;
      isPaused = false;
      _playbackPositionMs = 0;
      _playbackPausedOffset = 0;
      _playbackDurationMs = result?['durationMs'] as int? ?? 0;
      _startPlaybackTimer();

      // 监听播放完成事件
      _playbackCompleteSubscription = _pitchTraceService.onPlaybackComplete
          .listen((_) {
            _onPlaybackComplete();
          });

      notifyListeners();
    } on PitchTraceException catch (error) {
      errorMessage = error.message;
    }
  }

  Future<void> pausePlayingRecording() async {
    if (!isPlaying || isPaused) return;
    try {
      await _pitchTraceService.pausePlayback();
      _playbackPausedOffset = _playbackPositionMs;
      _stopPlaybackTimer();
      isPaused = true;
      notifyListeners();
    } on PitchTraceException catch (error) {
      errorMessage = error.message;
    }
  }

  Future<void> resumePlayingRecording() async {
    if (!isPlaying || !isPaused) return;
    try {
      await _pitchTraceService.resumePlayback();
      _playbackStartRealMs =
          DateTime.now().millisecondsSinceEpoch - _playbackPausedOffset;
      _resumeTimerOnly();
      isPaused = false;
      notifyListeners();
    } on PitchTraceException catch (error) {
      errorMessage = error.message;
    }
  }

  Future<void> seekPlayback(int positionMs) async {
    if (!isPlaying) return;
    try {
      await _pitchTraceService.seekPlayback(positionMs);
      _playbackStartRealMs = DateTime.now().millisecondsSinceEpoch - positionMs;
      _playbackPositionMs = positionMs;
      if (isPaused) {
        _playbackPausedOffset = positionMs;
      }
      notifyListeners();
    } on PitchTraceException catch (error) {
      errorMessage = error.message;
    }
  }

  Future<void> stopPlayback() async {
    try {
      await _pitchTraceService.stopPlayback();
      _stopPlaybackTimer();
      _playbackCompleteSubscription?.cancel();
      _playbackCompleteSubscription = null;
      playingPath = null;
      playingName = null;
      isPlaying = false;
      isPaused = false;
      _playbackPositionMs = 0;
      _playbackDurationMs = 0;
      _loadedRecordingHistory.clear();
      _loadedRecordingPath = null;
      notifyListeners();
    } on PitchTraceException catch (error) {
      errorMessage = error.message;
    }
  }

  void _onPlaybackComplete() {
    if (!isPlaying) return;
    _stopPlaybackTimer();
    isPlaying = false;
    isPaused = false;
    _playbackPositionMs = _playbackDurationMs;
    notifyListeners();
  }

  void _startPlaybackTimer() {
    _stopPlaybackTimer();
    _playbackStartRealMs = DateTime.now().millisecondsSinceEpoch;
    _playbackTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!isPlaying || isPaused) return;
      _playbackPositionMs =
          DateTime.now().millisecondsSinceEpoch - _playbackStartRealMs;
      // 检查是否超过录音时长
      if (_playbackDurationMs > 0 &&
          _playbackPositionMs >= _playbackDurationMs) {
        _onPlaybackComplete();
        return;
      }
      notifyListeners();
    });
  }

  void _resumeTimerOnly() {
    _stopPlaybackTimer();
    _playbackTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!isPlaying || isPaused) return;
      _playbackPositionMs =
          DateTime.now().millisecondsSinceEpoch - _playbackStartRealMs;
      // 检查是否超过录音时长
      if (_playbackDurationMs > 0 &&
          _playbackPositionMs >= _playbackDurationMs) {
        _onPlaybackComplete();
        return;
      }
      notifyListeners();
    });
  }

  void _stopPlaybackTimer() {
    _playbackTimer?.cancel();
    _playbackTimer = null;
  }

  void setScale(MusicalScale scale) {
    _scale = scale;
    notifyListeners();
  }

  void setCenterMidi(int midi) {
    final next = midi.clamp(minCenterMidi, maxCenterMidi);
    if (next == _centerMidi) return;
    _centerMidi = next;
    _scheduleSettingsSave();
    notifyListeners();
  }

  /// 注册 App 生命周期监听，后台时自动停止录音
  void attachLifecycleObserver() {
    _lifecycleObserver?.dispose();
    _lifecycleObserver = AppLifecycleObserver(
      onPaused: () {
        if (isRunning) {
          _pausedByLifecycle = true;
          unawaited(stop());
        }
      },
      onResumed: () {
        if (_pausedByLifecycle) {
          _pausedByLifecycle = false;
          unawaited(start());
        }
      },
    );
    _lifecycleObserver!.attach();
  }

  @override
  void dispose() {
    _lifecycleObserver?.dispose();
    _stopPlaybackTimer();
    _playbackCompleteSubscription?.cancel();
    final hasPendingSettingsSave = _settingsSaveDebounce?.isActive ?? false;
    _settingsSaveDebounce?.cancel();
    if (hasPendingSettingsSave) {
      unawaited(_saveSettings());
    }
    unawaited(_pitchTraceService.stop());
    unawaited(_pitchTraceService.stopPlayback());
    _readingSubscription?.cancel();
    super.dispose();
  }
}

double _readDouble(Object? value, double fallback) {
  if (value is double) return value;
  if (value is int) return value.toDouble();
  if (value is num) return value.toDouble();
  return fallback;
}

int _readInt(Object? value, int fallback) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return fallback;
}

double _nearestStep(double value, List<double> steps) {
  var best = steps.first;
  var bestDistance = (value - best).abs();
  for (final step in steps.skip(1)) {
    final distance = (value - step).abs();
    if (distance < bestDistance) {
      best = step;
      bestDistance = distance;
    }
  }
  return best;
}

class _RecordingMetadata {
  const _RecordingMetadata({this.title = '', this.note = ''});

  final String title;
  final String note;

  _RecordingMetadata copyWith({String? title, String? note}) {
    return _RecordingMetadata(
      title: title ?? this.title,
      note: note ?? this.note,
    );
  }

  Map<String, dynamic> toJson() {
    return {'title': title, 'note': note};
  }

  factory _RecordingMetadata.fromJson(Map<String, dynamic> json) {
    return _RecordingMetadata(
      title: json['title'] as String? ?? '',
      note: json['note'] as String? ?? '',
    );
  }
}
