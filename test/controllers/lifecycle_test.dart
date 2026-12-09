import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:flute_practice/controllers/metronome_controller.dart';
import 'package:flute_practice/controllers/pitch_trace_controller.dart';

import '../mocks/mock_database_service.dart';
import '../mocks/mock_metronome_sound_service.dart';
import '../mocks/mock_pitch_trace_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MetronomeController 生命周期', () {
    late MockDatabaseService mockDb;
    late MockMetronomeSoundService mockSound;
    late MetronomeController controller;

    setUp(() async {
      mockDb = MockDatabaseService();
      mockSound = MockMetronomeSoundService();
      controller = MetronomeController(mockDb, mockSound);
      await controller.init();
    });

    tearDown(() {
      controller.dispose();
    });

    test('后台仍沿用同一个节拍，不重新开始小节', () {
      controller.start();
      final binding = TestWidgetsFlutterBinding.instance;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(controller.isRunning, isTrue);
      expect(mockSound.stopCount, 0);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      mockSound.emitTick(3, 0);
      expect(controller.currentBeat, 3);
      expect(mockSound.playCount, 1);
    });

    test('手动停止后不自动恢复', () {
      controller.start();
      controller.stop(); // 手动停止
      expect(controller.isRunning, isFalse);

      final binding = TestWidgetsFlutterBinding.instance;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      // 手动停止后不应自动恢复
      expect(controller.isRunning, isFalse);
    });

    test('未运行时切后台再恢复，不自动启动', () {
      expect(controller.isRunning, isFalse);

      final binding = TestWidgetsFlutterBinding.instance;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      expect(controller.isRunning, isFalse);
    });

    test('hidden 状态保留节拍', () {
      controller.start();

      final binding = TestWidgetsFlutterBinding.instance;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);

      expect(controller.isRunning, isTrue);
    });
  });

  group('PitchTraceController 生命周期', () {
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

    test('锁屏和解锁保留同一份录音和已录位置', () async {
      await controller.start();
      final startedAt = controller.recordingStartTimestampMs;
      final binding = TestWidgetsFlutterBinding.instance;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(controller.isRunning, isTrue);
      expect(mockPitchService.stoppedPath, isNull);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(controller.recordingStartTimestampMs, startedAt);
      expect(controller.isRunning, isTrue);
    });

    test('手动暂停的录音在解锁后仍暂停', () async {
      await controller.start();
      await controller.pauseRecording();
      final binding = TestWidgetsFlutterBinding.instance;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(controller.isRunning, isTrue);
      expect(controller.isRecordingPaused, isTrue);
      expect(mockPitchService.stoppedPath, isNull);
    });

    test('手动停止后不自动恢复', () async {
      await controller.start();
      await controller.stop();
      expect(controller.isRunning, isFalse);

      final binding = TestWidgetsFlutterBinding.instance;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(controller.isRunning, isFalse);
    });

    test('未运行时切后台再恢复，不自动启动', () {
      expect(controller.isRunning, isFalse);

      final binding = TestWidgetsFlutterBinding.instance;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      expect(controller.isRunning, isFalse);
    });
  });
}
