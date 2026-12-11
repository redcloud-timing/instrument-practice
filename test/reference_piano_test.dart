import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:flute_practice/controllers/pitch_trace_controller.dart';
import 'package:flute_practice/controllers/reference_piano_controller.dart';
import 'package:flute_practice/models/piano_sound_bank.dart';
import 'package:flute_practice/models/pitch_reading.dart';
import 'package:flute_practice/models/pitch_trace_recording.dart';
import 'package:flute_practice/screens/pitch_trace/pitch_canvas.dart';
import 'package:flute_practice/screens/pitch_trace/pitch_viewport.dart';
import 'package:flute_practice/screens/pitch_trace/side_piano.dart';
import 'package:flute_practice/screens/pitch_trace_screen.dart';
import 'package:flute_practice/services/reference_piano_service.dart';
import 'package:flute_practice/utils/app_constants.dart';

import 'mocks/mock_database_service.dart';
import 'mocks/mock_pitch_trace_service.dart';

PianoSoundBank readBank() => PianoSoundBank.fromJson(
  jsonDecode(File(ReferencePianoService.bankAsset).readAsStringSync())
      as Map<String, dynamic>,
);

class FakePianoService extends ReferencePianoService {
  int loads = 0;
  int stops = 0;
  bool fail = false;
  bool failPlay = false;
  Completer<PianoSoundBank>? pending;
  final played = <(int, double)>[];
  @override
  Future<PianoSoundBank> prepare() async {
    loads++;
    if (fail) throw Exception('load failed');
    return pending?.future ?? Future.value(readBank());
  }

  @override
  Future<void> changeNotes({
    Set<int> pressed = const {},
    Set<int> released = const {},
    required double referenceA4Hz,
    double gain = 1,
  }) async {
    if (failPlay && pressed.isNotEmpty) throw Exception('play failed');
    played.addAll(pressed.map((midi) => (midi, referenceA4Hz)));
  }

  @override
  Future<void> stopAll() async {
    stops++;
  }

  @override
  Future<void> release() async {}
}

class _RecordingsService extends MockPitchTraceService {
  @override
  Future<List<PitchTraceRecording>> listRecordings() async => [
    const PitchTraceRecording(
      path: '/mock/example.wav',
      name: '练习录音',
      sizeBytes: 100,
      lastModified: 1,
      durationSeconds: 10,
    ),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // Optional local visual QA: replace the test box font with a system font.
    // The regression tests also work on hosts without this font.
    final windows = Platform.environment['WINDIR'];
    if (windows != null) {
      final file = File('$windows/Fonts/msyh.ttc');
      if (await file.exists()) {
        final loader = FontLoader('PianoPreview')
          ..addFont(file.readAsBytes().then(ByteData.sublistView));
        await loader.load();
      }
    }
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });

  test('音源完整、88 键和全部标准音均可播放，素材不超过 1 MiB', () {
    final bank = readBank();
    final totalBytes = Directory('assets/audio/reference_piano')
        .listSync(recursive: true)
        .whereType<File>()
        .fold<int>(0, (total, file) => total + file.lengthSync());
    expect(totalBytes, lessThanOrEqualTo(1024 * 1024));
    expect(File(bank.licenseAsset).existsSync(), isTrue);
    expect(bank.attribution, contains('Alexander Holm'));
    for (var midi = 21; midi <= 108; midi++) {
      for (var a4 = 438.0; a4 <= 442; a4++) {
        final note = bank.noteFor(midi, a4);
        expect(File(note.sample.asset).existsSync(), isTrue);
        expect(note.rate, inInclusiveRange(.5, 2.0));
        expect((note.sample.midi - midi).abs(), lessThanOrEqualTo(1));
        final target = a4 * math.pow(2, (midi - 69) / 12);
        expect(note.sample.frequencyHz * note.rate, closeTo(target, .00001));
      }
    }
  });

  test('另一套采样数量和文件格式只需换配置，校准频率生效', () {
    final bank = PianoSoundBank.fromJson({
      'version': 1,
      'id': 'replacement',
      'name': 'Replacement',
      'attribution': 'CC0',
      'licenseAsset': 'assets/audio/reference_piano/LICENSE.txt',
      'samples': [
        for (var midi = 21; midi <= 105; midi += 12)
          {
            'midi': midi,
            'frequencyHz': 440 * math.pow(2, (midi - 69) / 12) * 1.005,
            'asset': 'assets/audio/reference_piano/samples/custom_$midi.wav',
          },
      ],
    });
    final note = bank.noteFor(69, 442);
    expect(note.sample.asset, endsWith('custom_69.wav'));
    expect(note.sample.frequencyHz * note.rate, closeTo(442, .00001));
    expect(bank.noteFor(108, 440).rate, lessThan(2));
  });

  test('展开才加载，失败可重试，关闭保存状态并停止发声', () async {
    final db = MockDatabaseService();
    final service = FakePianoService();
    final piano = ReferencePianoController(db, service);
    await piano.init();
    expect(service.loads, 0);
    service.fail = true;
    await piano.toggle();
    expect(piano.errorMessage, isNotNull);
    await piano.toggle();
    service.fail = false;
    await piano.toggle();
    expect(piano.isReady, isTrue);
    await piano.changeNotes(pressed: {69}, referenceA4Hz: 442);
    expect(service.played, [(69, 442.0)]);
    await piano.toggle();
    await piano.changeNotes(pressed: {69}, referenceA4Hz: 440);
    expect(service.played.length, 1);
    expect(service.stops, 1);
    expect(await db.getSetting(AppConstants.referencePianoKey), 'false');
    piano.dispose();
  });

  test('播放失败清除已加载状态，再次打开会重新加载', () async {
    final service = FakePianoService();
    final piano = ReferencePianoController(MockDatabaseService(), service);
    await piano.toggle();
    service.failPlay = true;
    await piano.changeNotes(pressed: {69}, referenceA4Hz: 440);
    expect(piano.isReady, isFalse);
    expect(piano.errorMessage, isNotNull);
    await piano.toggle();
    service.failPlay = false;
    await piano.toggle();
    expect(service.loads, 2);
    await piano.changeNotes(pressed: {69}, referenceA4Hz: 440);
    expect(service.played, [(69, 440.0)]);
    piano.dispose();
  });

  test('加载期间关闭不会弹回，销毁后加载完成不会通知已销毁界面', () async {
    final service = FakePianoService()..pending = Completer<PianoSoundBank>();
    final piano = ReferencePianoController(MockDatabaseService(), service);
    final opening = piano.toggle();
    expect(piano.isLoading, isTrue);
    await piano.toggle();
    expect(piano.visible, isFalse);
    piano.dispose();
    service.pending!.complete(readBank());
    await opening;
  });

  test('原生桥只加载一次，松键和停止会取消等待加载的音符', () async {
    final calls = <MethodCall>[];
    final loaded = Completer<void>();
    final loadingStarted = Completer<void>();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(ReferencePianoService.channel, (
      call,
    ) async {
      calls.add(call);
      if (call.method == 'load') {
        loadingStarted.complete();
        await loaded.future;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        ReferencePianoService.channel,
        null,
      ),
    );
    final service = ReferencePianoService();
    final cancelledByStop = service.changeNotes(
      pressed: {72},
      referenceA4Hz: 440,
    );
    await loadingStarted.future;
    await service.stopAll();
    final cancelledByRelease = service.changeNotes(
      pressed: {69},
      referenceA4Hz: 438,
    );
    await service.changeNotes(released: {69}, referenceA4Hz: 440);
    final pressedAgain = service.changeNotes(pressed: {69}, referenceA4Hz: 442);
    loaded.complete();
    await Future.wait([cancelledByStop, cancelledByRelease, pressedAgain]);
    expect(calls.map((c) => c.method), [
      'load',
      'stopAll',
      'changeNotes',
      'changeNotes',
    ]);
    Map lastArguments() => calls.last.arguments as Map;
    List lastPressed() => lastArguments()['pressed'] as List;
    final args = lastPressed().single as Map;
    expect(args['midi'], 69);
    final sample = readBank().noteFor(69, 442).sample;
    expect((args['rate'] as double) * sample.frequencyHz, closeTo(442, .00001));
    // Adjacent keys share a sample, so the bridge must preserve the MIDI identity.
    await service.changeNotes(pressed: {70}, referenceA4Hz: 442);
    expect(lastPressed().single['asset'], args['asset']);
    expect(lastPressed().single['midi'], 70);
    final tapOn = service.changeNotes(pressed: {69}, referenceA4Hz: 440);
    final tapOff = service.changeNotes(released: {69}, referenceA4Hz: 440);
    await Future.wait([tapOn, tapOff]);
    expect(calls[calls.length - 2].arguments['pressed'].single['midi'], 69);
    expect(lastPressed(), isEmpty);
    expect(lastArguments()['released'], [69]);
    final beforeChord = calls.length;
    await service.changeNotes(
      pressed: {60, 64, 67},
      released: {70},
      referenceA4Hz: 440,
      gain: .55,
    );
    expect(calls.length, beforeChord + 1);
    expect(lastPressed().map((note) => note['midi']), [60, 64, 67]);
    expect(lastArguments()['released'], [70]);
    expect(lastArguments()['gain'], .55);
    await service.release();
  });

  test('黑白键命中和曲线半音中心一致，缩放平移后仍然对齐', () {
    for (final span in [12.0, 24.0, 48.0]) {
      final viewport = PitchViewport(minMidi: 58.3, maxMidi: 58.3 + span);
      final geometry = PianoKeyGeometry(viewport, const Size(64, 600));
      for (final midi in geometry.visibleNotes) {
        final y = viewport.yForMidi(midi.toDouble(), 600);
        if (y < 0 || y >= 600) continue;
        expect(
          geometry.noteAt(Offset(PianoKeyGeometry.isBlack(midi) ? 10 : 60, y)),
          midi,
        );
      }
    }
    const extreme = PianoKeyGeometry(
      PitchViewport(minMidi: 97, maxMidi: 109),
      Size(64, 600),
    );
    expect(extreme.noteAt(const Offset(60, 25)), 108);
  });

  test('三和弦覆盖完整键盘，最高琴键保留根音和三种音级', () {
    expect(PianoMode.major.notesFor(21), [21, 25, 28]);
    expect(PianoMode.major.notesFor(108), [108, 100, 103]);
    expect(PianoMode.minor.notesFor(108), [108, 99, 103]);
  });

  testWidgets('长按、滑奏、和弦与松键分别控制每个音', (tester) async {
    final events = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 64,
            height: 600,
            child: SidePiano(
              viewport: const PitchViewport(minMidi: 60, maxMidi: 84),
              onNotesChanged: (pressed, released) {
                events.addAll(released.map((midi) => 'off $midi'));
                events.addAll(pressed.map((midi) => 'on $midi'));
              },
            ),
          ),
        ),
      ),
    );
    final origin = tester.getTopLeft(find.byType(SidePiano));
    final first = await tester.startGesture(
      origin + const Offset(10, 362.5),
      pointer: 1,
    );
    expect(events, ['on 69']);
    await tester.pump(const Duration(seconds: 4));
    expect(events, ['on 69']);
    final second = await tester.startGesture(
      origin + const Offset(60, 287.5),
      pointer: 2,
    );
    await first.moveBy(const Offset(0, -25));
    expect(events, ['on 69', 'on 72', 'off 69', 'on 70']);
    await first.moveBy(const Offset(0, -25));
    expect(events.sublist(4), ['off 70', 'on 71']);
    await first.moveTo(origin + const Offset(-5, 312.5));
    expect(events.last, 'off 71');
    await first.moveTo(origin + const Offset(10, 312.5));
    expect(events.last, 'on 71');
    await first.up();
    expect(events.last, 'off 71');
    expect(events, isNot(contains('off 72')));
    await second.cancel();
    expect(events.last, 'off 72');
  });

  testWidgets('同键双指只发一次音，禁用时停止并清除旧触摸', (tester) async {
    final events = <String>[];
    Widget piano({required bool enabled}) => MaterialApp(
      home: Center(
        child: SizedBox(
          width: 64,
          height: 600,
          child: SidePiano(
            viewport: const PitchViewport(minMidi: 60, maxMidi: 84),
            enabled: enabled,
            onNotesChanged: (pressed, released) {
              events.addAll(released.map((midi) => 'off $midi'));
              events.addAll(pressed.map((midi) => 'on $midi'));
            },
          ),
        ),
      ),
    );
    await tester.pumpWidget(piano(enabled: true));
    final origin = tester.getTopLeft(find.byType(SidePiano));
    final first = await tester.startGesture(
      origin + const Offset(60, 362.5),
      pointer: 1,
    );
    final second = await tester.startGesture(
      origin + const Offset(62, 362.5),
      pointer: 2,
    );
    await first.up();
    expect(events, ['on 69']);
    await tester.pumpWidget(piano(enabled: false));
    expect(events, ['on 69', 'off 69']);
    await tester.pumpWidget(piano(enabled: true));
    await second.moveBy(const Offset(0, -50));
    await second.up();
    expect(events, ['on 69', 'off 69']);
  });

  testWidgets('单指触发三和弦，共同音按住时保留，切换模式清除旧触键', (tester) async {
    final events = <(Set<int>, Set<int>)>[];
    const viewport = PitchViewport(minMidi: 60, maxMidi: 84);
    Widget piano(PianoMode mode) => MaterialApp(
      home: Center(
        child: SizedBox(
          width: 64,
          height: 600,
          child: SidePiano(
            viewport: viewport,
            mode: mode,
            onNotesChanged: (pressed, released) =>
                events.add((pressed, released)),
          ),
        ),
      ),
    );
    await tester.pumpWidget(piano(PianoMode.major));
    final origin = tester.getTopLeft(find.byType(SidePiano));
    Offset key(int midi) =>
        origin + Offset(10, viewport.yForMidi(midi.toDouble(), 600));

    final first = await tester.startGesture(key(60), pointer: 1);
    expect(events.last.$1, {60, 64, 67});
    final second = await tester.startGesture(key(64), pointer: 2);
    expect(events.last.$1, {68, 71});
    await first.up();
    expect(events.last.$2, {60, 67});

    await tester.pumpWidget(piano(PianoMode.minor));
    expect(events.last.$2, {64, 68, 71});
    await second.moveTo(key(63));
    await second.up();
    expect(events, hasLength(4));

    final third = await tester.startGesture(key(61), pointer: 3);
    expect(events.last.$1, {61, 64, 68});
    await third.moveTo(key(63));
    expect(events.last.$1, {63, 66, 70});
    expect(events.last.$2, {61, 64, 68});
    await third.cancel();
    expect(events.last.$2, {63, 66, 70});
  });

  testWidgets(
    'live recording keeps its anchor during horizontal and vertical browsing',
    (tester) async {
      final db = MockDatabaseService();
      final audio = MockPitchTraceService();
      final pitch = PitchTraceController(db, audio);
      final piano = ReferencePianoController(db, FakePianoService());
      await pitch.init();
      await piano.init();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: pitch),
            ChangeNotifierProvider.value(value: piano),
          ],
          child: const MaterialApp(home: Scaffold(body: PitchTraceScreen())),
        ),
      );
      await pitch.start();
      final epoch = DateTime.now().millisecondsSinceEpoch;
      void emit(int offset) => audio.emitReading(
        PitchReading(
          frequency: 440,
          amplitude: .1,
          clarity: .95,
          timestampMillis: epoch + offset,
        ),
      );
      emit(0);
      emit(18000);
      await tester.pump(const Duration(milliseconds: 100));
      pitch.setCenterMidi(PitchTraceController.minCenterMidi);
      await tester.pump();
      PitchCanvasPainter painter() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((canvas) => canvas.painter)
          .whereType<PitchCanvasPainter>()
          .single;
      expect(painter().timeline!.anchorMs, epoch + 18000);
      expect(painter().playheadMs, epoch + 18000);
      final drag = await tester.startGesture(const Offset(330, 250));
      await drag.moveBy(const Offset(45, 30));
      await drag.moveBy(const Offset(92, 80));
      await drag.up();
      await tester.pump();
      final frozen = painter().timeline!.anchorMs;
      expect(frozen, lessThan(epoch + 18000));
      expect(painter().verticalOffsetSemitones, greaterThan(0));
      expect(pitch.isRecordingPaused, isFalse);
      emit(19000);
      await tester.pump(const Duration(milliseconds: 100));
      pitch.setCenterMidi(PitchTraceController.maxCenterMidi);
      await tester.pump();
      expect(painter().timeline!.anchorMs, frozen);
      expect(painter().playheadMs, epoch + 19000);
      await tester.tap(find.text('最新'));
      await tester.pump();
      expect(painter().timeline!.anchorMs, epoch + 19000);
      await tester.pump(const Duration(milliseconds: 300));
      final restored = PitchTraceController(db, MockPitchTraceService());
      await restored.init();
      expect(restored.centerMidi, PitchTraceController.maxCenterMidi);
      restored.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      pitch.dispose();
      piano.dispose();
      audio.dispose();
    },
  );

  testWidgets('回放线与时间轴对齐，暂停拖画布不跳播', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final folder = Directory.systemTemp.createTempSync('flute-pitch-preview-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final path = '${folder.path}/preview.wav';
    const origin = 14000;
    File('${folder.path}/preview.json').writeAsStringSync(
      jsonEncode([
        for (var time = 1000; time < 11500; time += 40)
          if (time < 3000 || time > 3800)
            {
              'frequency': time < 3000 ? 440 : 493,
              'amplitude': .1,
              'clarity': .99,
              'timestampMillis': origin + time,
              if (time == 1000) 'recordingStartMs': origin,
            },
      ]),
    );
    final db = MockDatabaseService();
    final audio = MockPitchTraceService()..durationMs = 12000;
    final pitch = PitchTraceController(db, audio)..latestRecordingPath = path;
    final piano = ReferencePianoController(db, FakePianoService());
    await pitch.init();
    await piano.init();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: pitch),
          ChangeNotifierProvider.value(value: piano),
        ],
        child: const MaterialApp(home: Scaffold(body: PitchTraceScreen())),
      ),
    );
    await tester.pumpAndSettle();

    T painter<T>() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .whereType<T>()
        .single;

    void expectFollowing(int elapsedMs, double margin) {
      final chart = painter<PitchCanvasPainter>();
      final axis = painter<TimeAxisPainter>();
      final expected = origin + elapsedMs;
      expect(chart.playheadMs, expected);
      expect(axis.playheadMs, expected);
      expect(chart.timeline, axis.timeline);
      expect(chart.noteMargin, margin);
      expect(axis.noteMargin, margin);
      expect(axis.recordingEndMs, origin + 12000);
      expect(
        chart.timeline!.xForTimestamp(expected, 320, margin),
        closeTo(margin + (320 - margin) * .618, .001),
      );
    }

    await tester.tap(find.byIcon(Icons.play_arrow));
    await tester.pump();
    expectFollowing(0, 48);
    expect(painter<PitchCanvasPainter>().highlightedMidi, isNull);
    expect(tester.widget<Slider>(find.byType(Slider)).max, 12000);

    audio.positionMs = 5000;
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expectFollowing(5000, 48);
    final timeline = painter<PitchCanvasPainter>().timeline!;
    expect(timeline.contains(origin + 1500), isTrue);
    expect(timeline.contains(origin + 6500), isTrue);
    final chart = painter<PitchCanvasPainter>();
    final playheadX = timeline.xForTimestamp(origin + 5000, 320, 48);
    const traceGreen = Color(0xFF4CAF50);
    void drawChart(Canvas canvas) => chart.paint(canvas, const Size(320, 500));
    expect(
      drawChart,
      paints
        ..something(
          (method, args) =>
              method == #drawLine &&
              (args[1] as Offset).dx < playheadX &&
              (args[2] as Paint).color.toARGB32() ==
                  traceGreen.withValues(alpha: .86).toARGB32(),
        )
        ..something(
          (method, args) =>
              method == #drawLine &&
              (args[0] as Offset).dx >= playheadX &&
              (args[2] as Paint).color.toARGB32() ==
                  traceGreen.withValues(alpha: .86 * .66).toARGB32(),
        )
        ..something(
          (method, args) =>
              method == #drawLine &&
              (args[0] as Offset).dx == playheadX &&
              (args[1] as Offset).dx == playheadX &&
              (args[2] as Paint).strokeWidth == 1.5,
        ),
    );
    final gapStartX = timeline.xForTimestamp(origin + 3000, 320, 48);
    final gapEndX = timeline.xForTimestamp(origin + 3800, 320, 48);
    expect(
      drawChart,
      paints..everything(
        (method, args) =>
            method != #drawLine ||
            ((args[2] as Paint).strokeWidth - 1.8).abs() > .001 ||
            (args[0] as Offset).dx >= gapEndX ||
            (args[1] as Offset).dx <= gapStartX,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('piano-toggle')));
    await tester.pumpAndSettle();
    expectFollowing(5000, 64);
    await tester.tap(find.byIcon(Icons.pause));
    await tester.pump();
    await tester.dragFrom(const Offset(165, 280), const Offset(95, 0));
    await tester.pump();
    expect(pitch.isPaused, isTrue);
    expect(pitch.playbackPositionMs, 5000);
    expect(audio.positionMs, 5000);
    expect(
      painter<PitchCanvasPainter>().timeline!.anchorMs,
      lessThan(origin + 5000),
    );
    expect(painter<PitchCanvasPainter>().playheadMs, origin + 5000);

    tester.widget<Slider>(find.byType(Slider)).onChanged!(8500);
    await tester.pump();
    expectFollowing(8500, 64);
    await tester.tap(find.byIcon(Icons.play_arrow));
    await tester.pump();
    audio.emitPlaybackComplete();
    await tester.pump();
    expectFollowing(12000, 64);
    expect(pitch.isPlaying, isFalse);
    await pitch.playRecording('${folder.path}/silent.wav');
    await tester.pump();
    expect(painter<PitchCanvasPainter>().history, isEmpty);
    expect(painter<PitchCanvasPainter>().playheadMs, 0);
    expect(tester.widget<Slider>(find.byType(Slider)).max, 12000);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    pitch.dispose();
    piano.dispose();
    audio.dispose();
  });

  for (final brightness in Brightness.values) {
    testWidgets('小屏${brightness.name}：开关位置、恢复画布、录音和回放布局', (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = MockDatabaseService();
      final sound = FakePianoService();
      final piano = ReferencePianoController(db, sound);
      final recordingService = _RecordingsService();
      final pitch = PitchTraceController(db, recordingService);
      await pitch.init();
      await piano.init();
      final capture = GlobalKey();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: piano),
            ChangeNotifierProvider.value(value: pitch),
          ],
          child: MaterialApp(
            theme: ThemeData(
              brightness: brightness,
              fontFamily: 'PianoPreview',
            ),
            home: RepaintBoundary(
              key: capture,
              child: const Scaffold(body: PitchTraceScreen()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final toggle = find.byKey(const ValueKey('piano-toggle'));
      expect(
        tester.getCenter(toggle).dx,
        lessThan(tester.getCenter(find.text('录音记录')).dx),
      );
      expect(find.byType(SidePiano), findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.byType(SidePiano), findsOneWidget);
      PianoMode selectedMode() =>
          tester.widget<SidePiano>(find.byType(SidePiano)).mode;
      expect(selectedMode(), PianoMode.single);
      await tester.tap(find.text('大三和弦'));
      await tester.pumpAndSettle();
      expect(selectedMode(), PianoMode.major);
      await tester.tap(find.text('小三和弦'));
      await tester.pumpAndSettle();
      expect(selectedMode(), PianoMode.minor);
      PitchCanvasPainter painter() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.painter)
          .whereType<PitchCanvasPainter>()
          .single;
      expect(painter().noteMargin, 64);
      expect(painter().showNoteLabels, isFalse);
      expect(tester.takeException(), isNull);
      // Export actual widget rendering for visual inspection without a phone/emulator.
      await tester.runAsync(() async {
        final image =
            await (capture.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('build/piano_preview_${brightness.name}.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      });
      // Browsing before any recording must work, without sounding notes.
      final before = tester
          .widget<SidePiano>(find.byType(SidePiano))
          .viewport
          .minMidi;
      await tester.dragFrom(const Offset(180, 300), const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SidePiano>(find.byType(SidePiano)).viewport.minMidi,
        greaterThan(before),
      );
      expect(sound.played, isEmpty);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.byType(SidePiano), findsNothing);
      expect(painter().noteMargin, 48);
      expect(painter().showNoteLabels, isTrue);
      expect(sound.stops, 1);
      pitch.latestRecordingPath = '/mock/example.wav';
      await tester.pumpWidget(const SizedBox.shrink());
      // Rebuild the screen in each bottom-bar state, including narrow playback controls.
      for (final state in ['latest', 'recording', 'playing']) {
        pitch.isRunning = state == 'recording';
        pitch.isPlaying = state == 'playing';
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: piano),
              ChangeNotifierProvider.value(value: pitch),
            ],
            child: const MaterialApp(home: Scaffold(body: PitchTraceScreen())),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const ValueKey('piano-toggle')), findsOneWidget);
        expect(tester.takeException(), isNull, reason: state);
        await tester.pumpWidget(const SizedBox.shrink());
      }
      pitch.isRunning = false;
      pitch.isPlaying = false;
      pitch.dispose();
      piano.dispose();
      recordingService.dispose();
    });
  }
}
