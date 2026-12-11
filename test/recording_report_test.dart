import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flute_practice/controllers/pitch_trace_controller.dart';
import 'package:flute_practice/models/pitch_trace_recording.dart';
import 'package:flute_practice/models/recording_performance.dart';
import 'package:flute_practice/models/recording_report.dart';
import 'package:flute_practice/routes/app_router.dart';
import 'package:flute_practice/screens/pitch_trace/melody_overview.dart';
import 'package:flute_practice/screens/pitch_trace/recording_report_screen.dart';
import 'package:flute_practice/screens/pitch_trace/recordings_sheet.dart';
import 'package:flute_practice/services/database_service.dart';
import 'package:flute_practice/services/pitch_trace_service.dart';
import 'package:flute_practice/services/recording_report_analyzer.dart';
import 'package:flute_practice/services/recording_report_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'mocks/mock_database_service.dart';
import 'mocks/mock_pitch_trace_service.dart';

const _settings = ReportAnalysisSettings(
  referenceA4Hz: 440,
  minHz: 80,
  maxHz: 2200,
  capturedAtRecording: true,
);

void _pitch(Float64List frames, int from, int to, double Function(int) cents) {
  for (var i = from; i < to; i++) {
    frames[i * 3] = 440 * math.pow(2, cents(i - from) / 1200).toDouble();
    frames[i * 3 + 1] = .1;
    frames[i * 3 + 2] = .95;
  }
}

void main() {
  testWidgets('batch deletion confirms once and keeps a failed take selected', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = MockDatabaseService();
    final store = _FakeStore(database);
    final audio = _BatchAudio();
    final controller = PitchTraceController(
      database,
      audio,
      reports: _FakeReportService(store),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: controller,
        child: const MaterialApp(home: Scaffold(body: RecordingsListSheet())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('多选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除所选'));
    await tester.pumpAndSettle();
    expect(find.text('删除这 2 条录音？'), findsOneWidget);
    expect(audio.removedPaths, isEmpty);
    await tester.tap(find.widgetWithText(TextButton, '删除'));
    await tester.pumpAndSettle();
    expect(controller.recordings.single.path, _BatchAudio.takes.last.path);
    expect(store.detached, 'a.wav');
    expect(find.text('已选 1 条'), findsOneWidget);
    expect(find.text('已删除 1 条，1 条删除失败。'), findsOneWidget);
    audio.rejectSecond = false;
    await tester.tap(find.text('删除所选'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '删除'));
    await tester.pumpAndSettle();
    expect(controller.recordings, isEmpty);
    expect(store.detached, 'b.wav');
    expect(tester.takeException(), isNull);
  });

  test('performance keeps the uncut recording clock', () {
    final performance = RecordingPerformance(_performanceAnalysis);
    expect(performance.durationMs, 9000);
    expect(performance.notes.map((note) => note.midi), [69, 71, 69]);
    expect(performance.notes.map((note) => [note.startMs, note.endMs]), [
      [1000, 1500],
      [1620, 2020],
      [7000, 7500],
    ]);
    expect(performance.firstNoteEndingAfter(1500), 1);
    expect(performance.firstNoteEndingAfter(3500), 2);
    expect(performance.firstNoteEndingAfter(7500), 3);
  });

  test('stereo melody survives note grouping and report serialization', () {
    final pitches = Float64List(100);
    for (var i = 10; i < 82; i++) {
      if (i >= 60 && i < 70) continue;
      pitches[i] = i < 25 ? 77.1 : (i < 31 ? 79.15 : 80.2);
    }
    final generated = analyzeRecordingMelody(pitches, 5, 500, _settings);
    final saved = RecordingReportAnalysis.fromJson(
      jsonDecode(jsonEncode(generated.toJson())) as Map<String, dynamic>,
    );
    expect(saved.usesStereoMelody, isTrue);
    expect(saved.notes.map((note) => note.midi), [77, 79, 80]);
    expect(saved.melodyTrack, hasLength(2));
    final first = saved.melodyTrack.first;
    expect(first.take(2), [50, 7710]);
    expect(first.skip(30).take(2), [125, 7915]);
    expect(first.skip(42).take(2), [155, 8020]);
    expect(first[first.length - 2], 295);
    expect(saved.melodyTrack.last.first, 350);
    expect(RecordingPerformance(saved).firstMelodyRunEndingAt(320), 1);
    expect(
      saved.toJson(includeTrajectories: false),
      isNot(contains('melodyTrack')),
    );
  });

  test(
    'legacy stereo reports are reanalyzed and current solo reports stay valid',
    () {
      const notes = <ReportNote>[];
      expect(
        const RecordingReportAnalysis(
          durationMs: 100,
          notes: notes,
          algorithmVersion: 6,
        ).needsReanalysis,
        isTrue,
      );
      expect(
        const RecordingReportAnalysis(
          durationMs: 100,
          notes: notes,
          algorithmVersion: 5,
        ).needsReanalysis,
        isFalse,
      );
    },
  );

  testWidgets('stereo report opens the continuous contour', (tester) async {
    final database = MockDatabaseService();
    final pitches = Float64List.fromList(
      List.generate(180, (i) => i < 100 ? 77.12 : 80.17),
    );
    final store = _FakeStore(database)
      ..analysis = analyzeRecordingMelody(pitches, 5, 900, _settings);
    final controller = PitchTraceController(
      database,
      _FakeAudio(),
      reports: RecordingReportService(store),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: controller,
        child: const MaterialApp(
          home: RecordingReportScreen(source: RecordingReportSource.saved(1)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MelodyOverview), findsOneWidget);
    await tester.tap(find.text('连续音高轨迹'));
    await tester.pumpAndSettle();
    expect(find.text('音高轨迹'), findsOneWidget);
    expect(find.byIcon(Icons.fit_screen_outlined), findsNothing);
    final zoomOut = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == '缩小时间轴',
    );
    expect(tester.widget<IconButton>(zoomOut).onPressed, isNull);
    await tester.tap(find.byTooltip('放大时间轴'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.fit_screen_outlined), findsNothing);
    expect(tester.widget<IconButton>(zoomOut).onPressed, isNotNull);
    await tester.tap(zoomOut);
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(zoomOut).onPressed, isNull);
    expect(find.byTooltip('幕布跟随方式'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'performance plays original audio, seeks and loops with adjustable markers',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('performance-test-');
      final pcm = File('${dir.path}${Platform.pathSeparator}report_audio.wav')
        ..createSync();
      addTearDown(() {
        pcm.deleteSync();
        dir.deleteSync();
      });
      const channel = MethodChannel('flute_practice/pitch_trace');
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final database = MockDatabaseService();
      final store = _FakeStore(database)..analysis = _performanceAnalysis;
      final audio = _FakeAudio(path: pcm.path);
      final controller = PitchTraceController(
        database,
        audio,
        reports: RecordingReportService(store),
      );
      addTearDown(controller.dispose);
      await controller.loadRecordings();
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: controller,
          child: const MaterialApp(
            home: RecordingReportScreen(source: RecordingReportSource.saved(1)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('演奏回放'));
      await tester.pumpAndSettle();
      expect(find.text('音高轨迹'), findsOneWidget);

      await tester.tap(find.text('播放'));
      await tester.pumpAndSettle();
      expect(calls.single.arguments, {'path': pcm.path});
      audio.emitPlaybackComplete();
      await tester.pumpAndSettle();
      expect(find.text('播放'), findsOneWidget);

      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byTooltip('缩小时间轴'));
        await tester.pumpAndSettle();
      }

      Rect lane() =>
          tester.getRect(find.byKey(const ValueKey('performance-note-lane')));
      await tester.tapAt(lane().bottomLeft + const Offset(230, -46));
      await tester.pumpAndSettle();
      expect(find.text('再点一个音符确定选区'), findsOneWidget);
      await tester.tapAt(lane().bottomLeft + const Offset(43, -46));
      await tester.pumpAndSettle();
      expect(find.text('00:01.0–00:07.5'), findsOneWidget);

      await tester.drag(
        find.byKey(const ValueKey('performance-loop-start')),
        const Offset(28, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('00:01.0–00:07.5'), findsNothing);
      await tester.tap(find.widgetWithText(FilterChip, '循环'));
      await tester.pumpAndSettle();
      expect(calls, hasLength(1));
      await tester.tap(find.text('播放'));
      await tester.pumpAndSettle();
      final loopArgs = calls.last.arguments as Map;
      expect(loopArgs['path'], pcm.path);
      expect(loopArgs['loop'], true);
      expect(loopArgs['fadeEdges'], false);
      final loop = (loopArgs['ranges'] as List).single as List;
      final start = loop.first as int;
      expect(start, greaterThan(1000));
      expect(start, lessThan(3000));
      expect(loop.last, 7500);

      audio.positionMs = 900;
      await tester.pump(const Duration(milliseconds: 45));
      await tester.tap(find.byTooltip('幕布跟随方式'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('居中跟随'));
      await tester.pumpAndSettle();
      final scroll = tester
          .widget<SingleChildScrollView>(
            find.descendant(
              of: find.byKey(const ValueKey('performance-note-lane')),
              matching: find.byType(SingleChildScrollView),
            ),
          )
          .controller!;
      expect(scroll.offset, closeTo((start + 900) * .032, .05));
      audio.positionMs = 0; // Android's clipped WAV has wrapped.
      await tester.pump(const Duration(milliseconds: 45));
      expect(scroll.offset, closeTo(start * .032, .05));

      await tester.tap(find.text('暂停'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('继续播放'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, '循环'));
      await tester.pumpAndSettle();
      expect(calls.last.arguments, {
        'path': pcm.path,
        'initialPositionMs': start,
      });
      audio.positionMs = start;
      await tester.pump(const Duration(milliseconds: 45));
      await tester.tapAt(lane().bottomLeft + const Offset(165, -10));
      await tester.pumpAndSettle();
      expect(audio.positionMs, greaterThan(start));
      await tester.tap(find.byTooltip('停止'));
      await tester.pumpAndSettle();
      expect(find.text('播放'), findsOneWidget);
      await tester.tap(find.text('播放'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(audio.playbackStops, 2);
      expect(tester.takeException(), isNull);
    },
  );

  test('full timeline retains two takes and opposing errors do not cancel', () {
    final frames = Float64List(31200 * 3);
    _pitch(frames, 50, 150, (_) => 20);
    _pitch(frames, 31000, 31100, (_) => -20);
    frames[31045 * 3] = 0; // One unreliable frame does not make a new take.
    final report = analyzeRecordingFrames(frames, 10, 312000, _settings);
    final note = report.notes.single;
    expect(note.midi, 69);
    expect(note.absoluteCents, closeTo(20, .01));
    expect(note.highCents, closeTo(20, .01));
    expect(note.lowCents, closeTo(-20, .01));
    expect(note.segments.map((part) => part.startMs), [495, 309995]);
    expect(note.segments.last.track, hasLength(2));
    final saved = gzip.encode(utf8.encode(jsonEncode(report.toJson())));
    final reread = RecordingReportAnalysis.fromJson(
      jsonDecode(utf8.decode(gzip.decode(saved))),
    );
    expect(reread.toJson(), report.toJson());
  });

  test('a seven-note phrase keeps a three-second rest and its edge audio', () {
    const duration = 15000;
    const starts = [900, 1260, 1640, 4940, 5310, 5680, 6080];
    final analysis = RecordingReportAnalysis(
      durationMs: duration,
      algorithmVersion: RecordingReportAnalysis.currentAlgorithmVersion,
      notes: const [],
      timeline: [
        for (final start in starts)
          ReportAudioSpan(
            start,
            start + 300,
            ReportAudioKind.pitched,
            midi: 69,
          ),
        const ReportAudioSpan(13000, 14000, ReportAudioKind.pitched, midi: 69),
      ],
    );
    expect(analysis.performanceRanges, [
      (startMs: 600, endMs: 6830),
      (startMs: 12700, endMs: 14450),
    ]);
  });

  test('separates repeated attacks and captures drift in a sustained note', () {
    final frames = Float64List(180 * 3);
    _pitch(frames, 5, 165, (i) => i < 40 ? 2 : 10 - (i - 40) * .38);
    frames[44 * 3 + 1] = .035;
    frames[45 * 3 + 1] = .015;
    frames[46 * 3 + 1] = .045;
    final note = analyzeRecordingFrames(
      frames,
      10,
      1800,
      _settings,
    ).notes.single;
    expect(note.segments, hasLength(2));
    expect(note.segments.first.driftCents, isNull);
    expect(note.segments.last.driftCents, lessThan(-20));
  });

  test('keeps a real short note and excludes isolated background sound', () {
    final frames = Float64List(100 * 3);
    _pitch(frames, 20, 80, (_) => 5);
    _pitch(frames, 41, 42, (_) => 1200);
    _pitch(frames, 90, 94, (_) => 500);
    frames[6 * 3 + 1] = .1;
    final analysis = analyzeRecordingFrames(frames, 10, 1000, _settings);
    final note = analysis.notes.first;
    expect(note.segments.single.track, hasLength(2));
    expect(analysis.notes.map((note) => note.midi), [69, 74]);
    expect(
      analysis.notes.last.segments.single.endMs -
          analysis.notes.last.segments.single.startMs,
      40,
    );
    expect(analysis.coverageMs[ReportAudioKind.unclear], 0);
    expect(analysis.performanceRanges.first.startMs, 0);
    expect(analysis.coverageMs[ReportAudioKind.pitched], 640);
    expect(analysis.timeline.first.startMs, 0);
    expect(analysis.timeline.last.endMs, 1000);
    for (var i = 1; i < analysis.timeline.length; i++) {
      expect(analysis.timeline[i - 1].endMs, analysis.timeline[i].startMs);
    }
  });

  test(
    'eight four-second notes retain dense tracks and one continuous phrase',
    () {
      final frames = Float64List(3600 * 3);
      const scale = [0, 200, 400, 500, 700, 900, 1100, 1200];
      for (var i = 0; i < scale.length; i++) {
        final from = 20 + 445 * i;
        _pitch(frames, from, from + 400, (_) => scale[i].toDouble());
        // The less periodic attack and soft release are still audible.
        frames[from * 3 + 2] = .25;
        frames[(from + 399) * 3 + 2] = .30;
        frames[(from + 399) * 3 + 1] = .01;
        for (var offset = 100; offset < 105; offset++) {
          frames[(from + offset) * 3 + 2] = .40;
        }
      }
      final analysis = analyzeRecordingFrames(frames, 10, 36000, _settings);
      expect(analysis.notes, hasLength(8));
      expect(analysis.performanceRanges.single, (startMs: 0, endMs: 35795));
      for (final note in analysis.notes) {
        final clip = note.segments.single;
        expect(clip.endMs - clip.startMs, 4000);
        expect(clip.track.expand((run) => run).length ~/ 2, 393);
      }
      final reopened = RecordingReportAnalysis.fromJson(analysis.toJson());
      expect(reopened.performanceRanges, analysis.performanceRanges);
      expect(
        reopened.notes.first.segments.single.track,
        analysis.notes.first.segments.single.track,
      );
    },
  );

  test('pitch jitter, dropouts and one RMS dip stay inside one excerpt', () {
    final frames = Float64List(400 * 3);
    _pitch(frames, 0, 400, (i) => i.isEven ? 48 : 51);
    for (var i = 0; i < 400; i++) {
      if (i % 17 < 4) frames[i * 3 + 2] = .65;
    }
    frames[171 * 3 + 1] = .02;
    final analysis = analyzeRecordingFrames(frames, 10, 4000, _settings);
    final clip = analysis.notes.single.segments.single;
    expect(clip.startMs, 0);
    expect(clip.endMs, 4000);
    expect(clip.track.length, greaterThan(2));
  });

  test('legato pitch change and fast return preserve both occurrences', () {
    final frames = Float64List(200 * 3);
    _pitch(frames, 20, 100, (_) => 0);
    _pitch(frames, 100, 104, (_) => 200);
    _pitch(frames, 104, 185, (_) => 0);
    final analysis = analyzeRecordingFrames(frames, 10, 2000, _settings);
    expect(analysis.notes.first.segments, hasLength(2));
    final short = analysis.notes.last.segments.single;
    expect(short.startMs, 995);
    expect(short.endMs - short.startMs, 40);
    expect(analysis.performanceRanges.single, (startMs: 0, endMs: 2000));
  });

  test(
    'tracks a sustained flute tone through octave competition and loud gaps',
    () {
      final frames = Float64List(520 * 3);
      final alternatives = Float64List(520 * 6);
      final sound = Float64List(520 * 2);
      for (var frame = 0; frame < 520; frame++) {
        sound[frame * 2] = .17;
      }
      for (var frame = 60; frame < 460; frame++) {
        final overtoneDominates = frame % 30 >= 13;
        frames.setAll(
          frame * 3,
          overtoneDominates ? [880, .022, .98] : [440, .02, .98],
        );
        alternatives.setAll(
          frame * 6,
          overtoneDominates ? [440, .017, .68] : [880, .01, .36],
        );
        sound[frame * 2] = .02;
      }
      for (var frame = 200; frame < 214; frame++) {
        frames[frame * 3 + 2] = .38;
        alternatives[frame * 6 + 2] = .36;
      }
      final analysis = analyzeRecordingFrames(
        frames,
        10,
        5200,
        _settings,
        sound: sound,
        alternatives: alternatives,
      );
      final note = analysis.notes.single;
      expect(note.midi, 69);
      expect(note.segments.single.track, hasLength(2));
      expect(analysis.performanceRanges.single, (startMs: 295, endMs: 5045));
    },
  );

  test(
    'preserves an octave change when the new pitch is independently heard',
    () {
      final frames = Float64List(180 * 3);
      final alternatives = Float64List(180 * 6);
      final sound = Float64List(180 * 2);
      _pitch(frames, 20, 85, (_) => 0);
      _pitch(frames, 85, 90, (_) => 1200);
      _pitch(frames, 90, 160, (_) => 0);
      for (var frame = 20; frame < 160; frame++) {
        sound[frame * 2] = .1;
      }
      final analysis = analyzeRecordingFrames(
        frames,
        10,
        1800,
        _settings,
        sound: sound,
        alternatives: alternatives,
      );
      expect(analysis.notes.first.segments, hasLength(2));
      final high = analysis.notes.last.segments.single;
      expect(analysis.notes.last.midi, 81);
      expect(high.startMs, 845);
      expect(high.endMs, 895);
    },
  );

  test('audio is removed only after the report is saved', () async {
    final database = MockDatabaseService();
    final audio = _FakeAudio();
    final store = _FakeStore(database);
    final service = _FakeReportService(store);
    final controller = PitchTraceController(database, audio, reports: service);
    addTearDown(controller.dispose);
    await controller.loadRecordings();
    service.fail = true;
    await expectLater(
      controller.deleteRecording(_FakeAudio.take.path),
      throwsStateError,
    );
    expect(audio.deleted, isFalse);
    service.fail = false;
    await controller.deleteRecording(_FakeAudio.take.path);
    expect(audio.deleted, isTrue);
    expect(store.detached, _FakeAudio.take.name);
    expect((await store.list()).single.title, '长音练习');
  });

  testWidgets('saved report opens its track after its audio has been deleted', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = MockDatabaseService();
    final audio = MockPitchTraceService();
    final store = _FakeStore(database)..detached = 'old.wav';
    final controller = PitchTraceController(
      database,
      audio,
      reports: _FakeReportService(store),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: controller,
        child: const MaterialApp(
          onGenerateRoute: AppRouter.onGenerateRoute,
          home: RecordingReportsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('仅报告'), findsOneWidget);
    await tester.tap(find.text('长音练习'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('report-note-69')));
    await tester.pumpAndSettle();
    expect(find.text('A4 详细报告'), findsOneWidget);
    expect(find.text('01:02.0–01:03.5'), findsOneWidget);
    expect(find.textContaining('轨迹仍可查看'), findsOneWidget);
    expect(find.byTooltip('回听片段'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('report plays original audio, skip ranges and a full note', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('report-audio-test-');
    final pcm = File('${dir.path}${Platform.pathSeparator}report_audio.wav')
      ..createSync();
    addTearDown(() {
      pcm.deleteSync();
      dir.deleteSync();
    });
    final calls = <MethodCall>[];
    const channel = MethodChannel('flute_practice/pitch_trace');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final database = MockDatabaseService();
    final audio = _FakeAudio(path: pcm.path);
    final store = _FakeStore(database)..hasPerformance = true;
    final controller = PitchTraceController(
      database,
      audio,
      reports: RecordingReportService(store),
    );
    addTearDown(controller.dispose);
    await controller.loadRecordings();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: controller,
        child: const MaterialApp(
          onGenerateRoute: AppRouter.onGenerateRoute,
          home: RecordingReportScreen(source: RecordingReportSource.saved(1)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('回听原录音'));
    await tester.pumpAndSettle();
    expect(calls.single.method, 'playReportAudio');
    expect(calls.single.arguments, {'path': pcm.path});

    await tester.tap(find.text('只听长笛 · 00:03.4'));
    await tester.pumpAndSettle();
    expect(calls.last.arguments, {
      'path': pcm.path,
      'fadeEdges': false,
      'ranges': [
        [0, 1150],
        [61700, 63950],
      ],
    });
    await tester.tap(find.byKey(const ValueKey('report-note-69')));
    await tester.pumpAndSettle();
    expect(audio.playbackStops, 1);
    await tester.tap(find.byTooltip('回听片段'));
    await tester.pumpAndSettle();
    expect(calls.last.arguments, {
      'path': pcm.path,
      'ranges': [
        [62000, 63500],
      ],
    });
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'import cancellation leaves history empty and import opens its report',
    (tester) async {
      final database = MockDatabaseService();
      final store = _FakeStore(database)..hasPerformance = true;
      final reports = _FakeReportService(store);
      const channel = MethodChannel('flute_practice/pitch_trace');
      final messenger = tester.binding.defaultBinaryMessenger;
      var pickFile = false;
      var imported = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'importRecording') {
          if (!pickFile) return null;
          imported = true;
          return {'path': _FakeAudio.take.path, 'title': '外部 A 大调'};
        }
        if (call.method == 'listRecordings') {
          return [
            if (imported)
              {
                'path': _FakeAudio.take.path,
                'name': _FakeAudio.take.name,
                'sizeBytes': 123,
                'lastModified': 123,
                'durationSeconds': 1,
              },
          ];
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final controller = PitchTraceController(
        database,
        PitchTraceService(),
        reports: reports,
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: controller,
          child: const MaterialApp(
            onGenerateRoute: AppRouter.onGenerateRoute,
            home: Scaffold(body: RecordingsListSheet()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('导入录音'));
      await tester.pumpAndSettle();
      expect(find.text('暂无录音'), findsOneWidget);

      pickFile = true;
      await tester.tap(find.text('导入录音'));
      await tester.pumpAndSettle();
      expect(find.byType(RecordingReportScreen), findsOneWidget);
      expect(controller.recordings.single.title, '外部 A 大调');
      expect(reports.lastAnalyzed?.path, _FakeAudio.take.path);
      expect(reports.lastAnalyzed?.title, '外部 A 大调');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('recording menu shares or saves the original WAV by title', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final calls = <MethodCall>[];
    var save = false;
    final database = MockDatabaseService();
    final service = PitchTraceService();
    const channel = MethodChannel('flute_practice/pitch_trace');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'listRecordings') {
        return [
          {
            'path': _FakeAudio.take.path,
            'name': _FakeAudio.take.name,
            'sizeBytes': 123,
            'lastModified': 123,
            'durationSeconds': 1,
          },
        ];
      }
      calls.add(call);
      return call.method == 'saveRecordingAs' ? save : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final controller = PitchTraceController(database, service);
    addTearDown(controller.dispose);
    await controller.loadRecordings();
    await controller.renameRecording(_FakeAudio.take.path, '长音练习');
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: controller,
        child: const MaterialApp(home: Scaffold(body: RecordingsListSheet())),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> select(String label) async {
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await select('分享');
    await select('另存为');
    expect(find.text('录音已另存'), findsNothing);
    save = true;
    await select('另存为');
    expect(find.text('录音已另存'), findsOneWidget);
    expect(calls.map((call) => call.method), [
      'shareRecording',
      'saveRecordingAs',
      'saveRecordingAs',
    ]);
    expect(
      calls.map((call) => call.arguments),
      everyElement({'path': _FakeAudio.take.path, 'name': '长音练习'}),
    );
    expect(tester.takeException(), isNull);
  });
}

class _BatchAudio extends MockPitchTraceService {
  static const takes = [
    PitchTraceRecording(
      path: '/takes/a.wav',
      name: 'a.wav',
      sizeBytes: 123,
      lastModified: 123,
      durationSeconds: 1,
      title: '第一条',
    ),
    PitchTraceRecording(
      path: '/takes/b.wav',
      name: 'b.wav',
      sizeBytes: 123,
      lastModified: 124,
      durationSeconds: 1,
      title: '第二条',
    ),
  ];

  bool rejectSecond = true;
  final removedPaths = <String>[];

  @override
  Future<List<PitchTraceRecording>> listRecordings() async =>
      takes.where((take) => !removedPaths.contains(take.path)).toList();

  @override
  Future<void> deleteRecording(String path) async {
    if (rejectSecond && path == takes.last.path) {
      throw StateError('Delete failed');
    }
    removedPaths.add(path);
  }
}

class _FakeAudio extends MockPitchTraceService {
  _FakeAudio({String? path}) : path = path ?? take.path;

  static const take = PitchTraceRecording(
    path: '/mock/report_audio.wav',
    name: 'report_audio.wav',
    sizeBytes: 123,
    lastModified: 123,
    durationSeconds: 1,
  );
  final String path;
  bool deleted = false;
  int playbackStops = 0;

  @override
  Future<List<PitchTraceRecording>> listRecordings() async => [
    PitchTraceRecording(
      path: path,
      name: take.name,
      sizeBytes: take.sizeBytes,
      lastModified: take.lastModified,
      durationSeconds: take.durationSeconds,
    ),
  ];

  @override
  Future<void> stopPlayback() async => playbackStops++;

  @override
  Future<void> deleteRecording(String path) async => deleted = true;
}

class _FakeReportService extends RecordingReportService {
  _FakeReportService(super.store);
  bool fail = false;
  PitchTraceRecording? lastAnalyzed;

  @override
  Future<int> ensureReport(
    PitchTraceRecording recording,
    ReportAnalysisSettings settings, {
    int? recordedAtMs,
  }) async {
    if (fail) throw StateError('analysis failed');
    lastAnalyzed = recording;
    return 1;
  }
}

class _FakeStore extends RecordingReportStore {
  _FakeStore(super.database);
  String? detached;
  bool hasPerformance = false;
  RecordingReportAnalysis? analysis;

  RecordingReportSummary get summary => RecordingReportSummary(
    id: 1,
    recordedAtMs: 123,
    title: '长音练习',
    note: '',
    audioName: detached == null ? _FakeAudio.take.name : null,
    durationMs: 64000,
    settings: _settings,
    practice: const ReportPracticeContext(),
  );

  @override
  Future<List<RecordingReportSummary>> list() async => [summary];

  @override
  Future<({RecordingReportSummary summary, bool ready})?> findByAudio(
    String name,
  ) async => null;

  @override
  Future<void> detachAudio(String name) async => detached = name;

  @override
  Future<RecordingReport?> read(int id) async => RecordingReport(
    summary: summary,
    analysis:
        analysis ??
        RecordingReportAnalysis(
          durationMs: 64000,
          algorithmVersion: hasPerformance
              ? RecordingReportAnalysis.currentAlgorithmVersion
              : 1,
          timeline: hasPerformance
              ? const [
                  ReportAudioSpan(0, 200, ReportAudioKind.quiet),
                  ReportAudioSpan(200, 700, ReportAudioKind.pitched, midi: 72),
                  ReportAudioSpan(700, 900, ReportAudioKind.unclear),
                  ReportAudioSpan(900, 62000, ReportAudioKind.quiet),
                  ReportAudioSpan(
                    62000,
                    63500,
                    ReportAudioKind.pitched,
                    midi: 69,
                  ),
                  ReportAudioSpan(63500, 64000, ReportAudioKind.quiet),
                ]
              : const [],
          notes: const [
            ReportNote(
              midi: 69,
              absoluteCents: 9,
              highCents: 10,
              lowCents: -8,
              segments: [
                ReportNoteSegment(
                  startMs: 62000,
                  endMs: 63500,
                  centerCents: 8,
                  driftCents: -18,
                  track: [
                    [0, 12, 1499, -6],
                  ],
                ),
              ],
            ),
          ],
        ),
  );
}

final _performanceAnalysis = RecordingReportAnalysis(
  durationMs: 9000,
  algorithmVersion: RecordingReportAnalysis.currentAlgorithmVersion,
  notes: [
    _performanceNote(69, [(1000, 1500), (7000, 7500)]),
    _performanceNote(71, [(1620, 2020)]),
  ],
);

ReportNote _performanceNote(int midi, List<(int, int)> spans) => ReportNote(
  midi: midi,
  absoluteCents: 0,
  highCents: null,
  lowCents: null,
  segments: [
    for (final (start, end) in spans)
      ReportNoteSegment(
        startMs: start,
        endMs: end,
        centerCents: 0,
        driftCents: null,
        track: [
          [20, 5, 100, -8],
          [200, 5, 240, 10],
        ],
      ),
  ],
);
