import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flute_practice/controllers/pitch_trace_controller.dart';
import 'package:flute_practice/models/pitch_trace_recording.dart';
import 'package:flute_practice/models/recording_report.dart';
import 'package:flute_practice/routes/app_router.dart';
import 'package:flute_practice/screens/pitch_trace/recording_report_screen.dart';
import 'package:flute_practice/services/database_service.dart';
import 'package:flute_practice/services/recording_report_analyzer.dart';
import 'package:flute_practice/services/recording_report_service.dart';
import 'package:flutter/material.dart';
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

  test('separates repeated attacks and captures drift in a sustained note', () {
    final frames = Float64List(180 * 3);
    _pitch(frames, 5, 165, (i) => i < 40 ? 2 : 10 - (i - 40) * .38);
    frames[45 * 3 + 1] = .015;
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

  test('accounts for quiet, unclear, short and widely detuned frames', () {
    final frames = Float64List(100 * 3);
    _pitch(frames, 20, 80, (_) => 5);
    _pitch(frames, 41, 42, (_) => 1200);
    _pitch(frames, 90, 94, (_) => 500);
    _pitch(frames, 10, 15, (i) => i.isEven ? 49 : 51);
    frames[80 * 3 + 1] = .1;
    final analysis = analyzeRecordingFrames(frames, 10, 1000, _settings);
    final note = analysis.notes.first;
    expect(note.segments.last.track, hasLength(2));
    expect(analysis.notes.map((note) => note.midi), [69, 70, 74]);
    expect(analysis.notes[1].lowCents, closeTo(-49, .01));
    expect(
      analysis.notes[2].segments.single.endMs -
          analysis.notes[2].segments.single.startMs,
      40,
    );
    expect(analysis.coverageMs[ReportAudioKind.unclear], 20);
    expect(analysis.coverageMs[ReportAudioKind.pitched], 680);
    expect(analysis.timeline.first.startMs, 0);
    expect(analysis.timeline.last.endMs, 1000);
    for (var i = 1; i < analysis.timeline.length; i++) {
      expect(analysis.timeline[i - 1].endMs, analysis.timeline[i].startMs);
    }
  });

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
}

class _FakeAudio extends MockPitchTraceService {
  static const take = PitchTraceRecording(
    path: '/mock/report_audio.wav',
    name: 'report_audio.wav',
    sizeBytes: 123,
    lastModified: 123,
    durationSeconds: 1,
  );
  bool deleted = false;

  @override
  Future<List<PitchTraceRecording>> listRecordings() async => [take];

  @override
  Future<void> deleteRecording(String path) async => deleted = true;
}

class _FakeReportService extends RecordingReportService {
  _FakeReportService(super.store);
  bool fail = false;

  @override
  Future<int> ensureReport(
    PitchTraceRecording recording,
    ReportAnalysisSettings settings, {
    int? recordedAtMs,
  }) async {
    if (fail) throw StateError('analysis failed');
    return 1;
  }
}

class _FakeStore extends RecordingReportStore {
  _FakeStore(super.database);
  String? detached;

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
  Future<void> detachAudio(String name) async => detached = name;

  @override
  Future<RecordingReport?> read(int id) async => RecordingReport(
    summary: summary,
    analysis: const RecordingReportAnalysis(
      durationMs: 64000,
      notes: [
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
