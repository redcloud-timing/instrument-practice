import 'dart:async';

import 'package:flute_practice/models/pitch_reading.dart';
import 'package:flute_practice/models/pitch_trace_recording.dart';
import 'package:flute_practice/services/pitch_trace_service.dart';

class MockPitchTraceService implements PitchTraceService {
  final _controller = StreamController<PitchReading>.broadcast();
  final _playbackCompleteController = StreamController<void>.broadcast();
  final _interrupted = StreamController<String?>.broadcast();
  ({String path, String title})? importedRecording;
  List<PitchTraceRecording> savedRecordings = [];
  bool isStarted = false;
  String? stoppedPath;
  String? recordingPath = '/mock/recording.wav';
  int durationMs = 1000;
  int positionMs = 0;

  @override
  Stream<PitchReading> get readings => _controller.stream;

  @override
  Stream<void> get onPlaybackComplete => _playbackCompleteController.stream;

  @override
  Future<void> start({
    required double minFrequency,
    required double maxFrequency,
    int windowSize = 2048,
    double overlapRatio = 0.5,
  }) async {
    isStarted = true;
  }

  @override
  Future<String?> stop() async {
    isStarted = false;
    stoppedPath = recordingPath;
    return stoppedPath;
  }

  @override
  Stream<String?> get onRecordingInterrupted => _interrupted.stream;

  @override
  Future<({String path, String title})?> importRecording() async =>
      importedRecording;

  @override
  Future<List<PitchTraceRecording>> listRecordings() async => savedRecordings;

  @override
  Future<void> deleteRecording(String path) async {}

  @override
  Future<void> shareRecording(String path, String name) async {}

  @override
  Future<bool> saveRecordingAs(String path, String name) async => false;

  @override
  Future<Map<String, dynamic>?> playRecording(String path) async {
    positionMs = 0;
    return {'name': 'mock.wav', 'durationMs': durationMs};
  }

  @override
  Future<void> stopPlayback() async {}

  @override
  Future<void> pausePlayback() async {}

  @override
  Future<void> resumePlayback() async {}

  @override
  Future<void> seekPlayback(int positionMs) async {
    this.positionMs = positionMs;
  }

  @override
  Future<int?> playbackPosition() async => positionMs;

  void emitPlaybackComplete() => _playbackCompleteController.add(null);

  @override
  Future<void> pauseRecording() async {}

  @override
  Future<void> resumeRecording() async {}

  /// 测试辅助：模拟推送音高数据
  void emitReading(PitchReading reading) {
    _controller.add(reading);
  }

  @override
  void dispose() {
    _controller.close();
    _interrupted.close();
    _playbackCompleteController.close();
  }
}
