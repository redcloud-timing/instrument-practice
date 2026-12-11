import 'package:flutter_test/flutter_test.dart';
import 'package:flute_practice/controllers/metronome_controller.dart';
import 'package:flute_practice/models/metronome_preset.dart';
import 'package:flute_practice/models/metronome_ramp.dart';

import '../mocks/mock_database_service.dart';
import '../mocks/mock_metronome_sound_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  group('MetronomeController 初始化', () {
    test('init 完成后 isLoading 为 false', () {
      expect(controller.isLoading, isFalse);
    });

    test('默认 BPM 为 80', () {
      expect(controller.bpm, equals(80));
    });

    test('默认 4/4 拍', () {
      expect(controller.beatPattern.length, equals(4));
      expect(controller.beatPattern[0], equals(BeatType.accent));
      expect(controller.beatPattern[1], equals(BeatType.normal));
    });

    test('初始状态未运行', () {
      expect(controller.isRunning, isFalse);
    });
  });

  group('BPM 控制', () {
    test('setBpm 设置有效值', () {
      controller.setBpm(120);
      expect(controller.bpm, equals(120));
    });

    test('setBpm 限制最小值', () {
      controller.setBpm(1);
      expect(controller.bpm, equals(MetronomeController.minBpm));
    });

    test('setBpm 限制最大值', () {
      controller.setBpm(999);
      expect(controller.bpm, equals(MetronomeController.maxBpm));
    });

    test('播放速度由原生节拍确认，细分不延长小节', () {
      controller.addSubdivisionDotAt(0);
      controller.start();
      controller.setBpm(120);
      expect(mockSound.pattern.bpm, 120);
      expect(controller.playingBpm, 80);
      expect(controller.barDuration, const Duration(seconds: 3));
      mockSound.emitTick(2, 0, bpm: 120);
      expect(controller.playingBpm, 120);
      expect(controller.barDuration, const Duration(seconds: 2));
    });
  });

  group('阶梯升速', () {
    test('升速期间同步实际 BPM，手动调速接管', () {
      controller.startRamp(MetronomeRamp.defaults);
      final ramp = mockSound.pattern.ramp!;
      expect(controller.bpm, 60);
      expect(controller.rampHasStarted, isTrue);
      mockSound.emitTick(1, 0, bpm: 65, rampId: ramp.id);
      expect(controller.bpm, 65);

      controller.changeBpm(1);
      expect(controller.bpm, 66);
      expect(mockSound.pattern.ramp, isNull);
      mockSound.emitTick(1, 1, bpm: 65, rampId: ramp.id);
      expect(controller.bpm, 66);
    });

    test('通知栏停止同步最终速度，旧会话事件不会停止新会话', () {
      controller.startRamp(MetronomeRamp.defaults);
      final oldPattern = mockSound.pattern;
      mockSound.emitEnd(bpm: 70, rampId: oldPattern.ramp!.id);
      expect(controller.isRunning, isFalse);
      expect(controller.currentBeat, 0);
      expect(controller.bpm, 70);
      expect(mockSound.stopCount, 0);

      controller.start();
      mockSound.emitEnd(session: oldPattern.session);
      expect(controller.isRunning, isTrue);
      expect(mockSound.pattern.ramp, isNull);
      expect(mockSound.pattern.bpm, 70);
    });
  });

  group('节拍器启停', () {
    test('start 设置 isRunning 为 true', () {
      controller.start();
      expect(controller.isRunning, isTrue);
    });

    test('stop 设置 isRunning 为 false', () {
      controller.start();
      controller.stop();
      expect(controller.isRunning, isFalse);
    });
  });

  group('节拍模式', () {
    test('setBeatCount 正确调整 beatPattern 长度', () {
      controller.setBeatCount(3);
      expect(controller.beatPattern.length, equals(3));
    });

    test('setBeatCount 限制最小值', () {
      controller.setBeatCount(0);
      expect(
        controller.beatPattern.length,
        equals(MetronomeController.minBeatsPerBar),
      );
    });

    test('setBeatCount 限制最大值', () {
      controller.setBeatCount(20);
      expect(
        controller.beatPattern.length,
        equals(MetronomeController.maxBeatsPerBar),
      );
    });

    test('cycleBeatAt 循环节拍类型', () {
      final original = controller.beatPattern[1];
      controller.cycleBeatAt(1);
      expect(controller.beatPattern[1], equals(original.next));
    });
  });

  group('预设管理', () {
    test('saveCurrentPreset 保存当前设置', () async {
      controller.setBpm(140);
      await controller.saveCurrentPreset('练习速度');

      expect(controller.savedPresets.length, equals(1));
      expect(controller.savedPresets[0].name, equals('练习速度'));
      expect(controller.savedPresets[0].bpm, equals(140));
    });

    test('applyPreset 应用预设设置', () async {
      await controller.saveCurrentPreset('慢速');
      final preset = controller.savedPresets[0];

      controller.setBpm(200);
      controller.applyPreset(preset);

      expect(controller.bpm, equals(preset.bpm));
      expect(controller.selectedPresetName, equals('慢速'));
    });

    test('deletePreset 删除指定预设', () async {
      await controller.saveCurrentPreset('测试');
      expect(controller.savedPresets.length, equals(1));

      controller.deletePreset('测试');
      expect(controller.savedPresets.length, equals(0));
    });
  });
}
