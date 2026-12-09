import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flute_practice/controllers/pitch_trace_controller.dart';
import 'package:flute_practice/models/pitch_reading.dart';

import '../mocks/mock_database_service.dart';
import '../mocks/mock_pitch_trace_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockDatabaseService mockDb;
  late MockPitchTraceService mockPitchService;
  late PitchTraceController controller;

  setUp(() async {
    mockDb = MockDatabaseService();
    mockPitchService = MockPitchTraceService();
    controller = PitchTraceController(mockDb, mockPitchService);
    await controller.init();
  });

  tearDown(() {
    controller.dispose();
    mockPitchService.dispose();
  });

  group('PitchTraceController 初始化', () {
    test('初始状态未运行', () {
      expect(controller.isRunning, isFalse);
    });

    test('初始 history 为空', () {
      expect(controller.history, isEmpty);
    });

    test('初始无错误', () {
      expect(controller.errorMessage, isNull);
    });

    test('默认最小频率为 80 Hz', () {
      expect(controller.minFrequency, equals(80.0));
    });

    test('默认最大频率为 2200 Hz', () {
      expect(controller.maxFrequency, equals(2200.0));
    });
  });

  group('启停控制', () {
    test('start 启动原生服务', () async {
      await controller.start();
      expect(controller.isRunning, isTrue);
      expect(mockPitchService.isStarted, isTrue);
    });

    test('stop 停止原生服务', () async {
      await controller.start();
      await controller.stop();
      expect(controller.isRunning, isFalse);
      expect(mockPitchService.isStarted, isFalse);
    });

    test('重复 start 不报错', () async {
      await controller.start();
      await controller.start();
      expect(controller.isRunning, isTrue);
    });
  });

  test('采样时钟保留静音与完整录音轨迹，回放时沿用原点', () async {
    final folder = Directory.systemTemp.createTempSync('flute-pitch-clock-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final path = '${folder.path}/take.wav';
    mockPitchService.recordingPath = path;
    mockPitchService.durationMs = 321000;
    await controller.start();
    final origin = controller.recordingStartTimestampMs!;

    Future<void> emit(double hz, int position) async {
      mockPitchService.emitReading(
        PitchReading(
          frequency: hz,
          amplitude: .1,
          clarity: .9,
          timestampMillis: origin + 999999,
          recordingPositionMs: position,
          recordedThroughMs: position + 20,
        ),
      );
      await Future<void>.delayed(Duration.zero);
    }

    await emit(0, 1800);
    expect(controller.recordingTimestampMs, origin + 1820);
    expect(controller.history, isEmpty);
    await emit(440, 2100);
    await controller.pauseRecording();
    await emit(440, 5000);
    expect(controller.recordingTimestampMs, origin + 2120);
    await controller.resumeRecording();
    await emit(0, 2200);
    await emit(440, 320000);
    expect(controller.history.single.timestampMillis, origin + 320000);
    await controller.stop();

    await controller.playRecording(path);
    expect(controller.loadedRecordingStartMs, origin);
    expect(controller.playbackDurationMs, 321000);
    expect(
      controller.loadedRecordingHistory.map((point) => point.timestampMillis),
      [origin + 2100, origin + 320000],
    );
    expect(controller.loadedRecordingHistory.last.startsAfterSilence, isTrue);

    // Older tracks store an array of pitches with no audio start timestamp.
    final olderPath = '${folder.path}/legacy.wav';
    File('${folder.path}/legacy.json').writeAsStringSync(
      jsonEncode([
        {
          'frequency': 440,
          'amplitude': .1,
          'clarity': .9,
          'timestampMillis': origin,
        },
      ]),
    );
    await controller.playRecording(olderPath);
    expect(controller.loadedRecordingStartMs, origin);
    expect(
      controller.loadedRecordingHistory.single.startsAfterSilence,
      isFalse,
    );
  });

  group('频率范围设置', () {
    test('setFrequencyRange 更新频率范围', () {
      controller.setFrequencyRange(100.0, 2000.0);
      expect(controller.minFrequency, equals(100.0));
      expect(controller.maxFrequency, equals(2000.0));
    });

    test('setFrequencyRange 限制最小边界', () {
      controller.setFrequencyRange(10.0, 2000.0);
      expect(
        controller.minFrequency,
        equals(PitchTraceController.minAllowedFrequency),
      );
    });

    test('setFrequencyRange 限制最大边界', () {
      controller.setFrequencyRange(100.0, 5000.0);
      expect(
        controller.maxFrequency,
        equals(PitchTraceController.maxAllowedFrequency),
      );
    });

    test('resetFrequencyRange 恢复默认值', () {
      controller.setFrequencyRange(100.0, 2000.0);
      controller.resetFrequencyRange();
      expect(controller.minFrequency, equals(80.0));
      expect(controller.maxFrequency, equals(2200.0));
    });
  });
}
