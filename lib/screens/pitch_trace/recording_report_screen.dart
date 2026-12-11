import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../controllers/pitch_trace_controller.dart';
import '../../models/recording_report.dart';
import '../../routes/app_routes.dart';
import 'melody_overview.dart';
import 'pitch_accuracy_colors.dart';
import 'recording_performance_screen.dart';

class RecordingReportSource {
  const RecordingReportSource.saved(this.id) : path = null;
  const RecordingReportSource.audio(this.path) : id = null;

  final int? id;
  final String? path;
}

class ReportNoteArguments {
  const ReportNoteArguments(this.summary, this.note, this.scaleCents);
  final RecordingReportSummary summary;
  final ReportNote note;
  final int scaleCents;
}

String _date(int time) => DateFormat(
  'yyyy年M月d日 HH:mm',
).format(DateTime.fromMillisecondsSinceEpoch(time));

String _time(int ms, {bool fractional = false}) {
  final seconds = (ms ~/ 1000 % 60).toString().padLeft(2, '0');
  final minutes = (ms ~/ 60000).toString().padLeft(2, '0');
  final whole = '$minutes:$seconds';
  return fractional ? '$whole.${(ms % 1000) ~/ 100}' : whole;
}

class RecordingReportsScreen extends StatefulWidget {
  const RecordingReportsScreen({super.key});

  @override
  State<RecordingReportsScreen> createState() => _RecordingReportsScreenState();
}

class _RecordingReportsScreenState extends State<RecordingReportsScreen> {
  late Future<List<RecordingReportSummary>> _reports;

  Future<List<RecordingReportSummary>> _load() =>
      context.read<PitchTraceController>().reports!.store.list();

  @override
  void initState() {
    super.initState();
    _reports = _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('练习报告')),
    body: FutureBuilder(
      future: _reports,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _ReportMessage(
            '无法读取报告',
            onRetry: () => setState(() => _reports = _load()),
          );
        }
        final reports = snapshot.data;
        if (reports == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (reports.isEmpty) return const _ReportMessage('暂无练习报告');
        return ListView.separated(
          itemCount: reports.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, i) {
            final report = reports[i];
            final hasAudio =
                context.read<PitchTraceController>().audioPathForReport(
                  report.audioName,
                ) !=
                null;
            return ListTile(
              leading: Icon(
                hasAudio ? Icons.mic_none : Icons.assessment_outlined,
              ),
              title: Text(
                report.title.isEmpty
                    ? _date(report.recordedAtMs)
                    : report.title,
              ),
              subtitle: Text(
                [
                  if (report.title.isNotEmpty) _date(report.recordedAtMs),
                  _time(report.durationMs),
                  if (!hasAudio) '仅报告',
                ].join(' · '),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.pushNamed(
                  context,
                  AppRoutes.recordingReport,
                  arguments: RecordingReportSource.saved(report.id),
                );
                if (mounted) setState(() => _reports = _load());
              },
            );
          },
        );
      },
    ),
  );
}

enum _ReportAction { rename, note, reanalyze, reanalyzeSolo, delete }

class RecordingReportScreen extends StatefulWidget {
  const RecordingReportScreen({super.key, required this.source});

  final RecordingReportSource source;

  @override
  State<RecordingReportScreen> createState() => _RecordingReportScreenState();
}

class _RecordingReportScreenState extends State<RecordingReportScreen> {
  late Future<RecordingReport?> _report;

  Future<RecordingReport?> _load() async {
    final controller = context.read<PitchTraceController>();
    final id =
        widget.source.id ?? await controller.reportForPath(widget.source.path!);
    final store = controller.reports!.store;
    final existing = await store.read(id);
    if (existing == null || !existing.analysis.needsReanalysis) {
      return existing;
    }
    final path = controller.audioPathForReport(existing.summary.audioName);
    if (path == null) return existing;
    try {
      await controller.reanalyzeReport(path);
      return await store.read(id) ?? existing;
    } catch (_) {
      return existing;
    }
  }

  @override
  void initState() {
    super.initState();
    _report = _load();
  }

  Future<void> _edit(
    _ReportAction action,
    RecordingReportSummary summary,
  ) async {
    final controller = context.read<PitchTraceController>();
    final store = controller.reports!.store;
    final path = controller.audioPathForReport(summary.audioName);
    if (action == _ReportAction.reanalyze ||
        action == _ReportAction.reanalyzeSolo) {
      if (path == null) return;
      final updated = controller.reanalyzeReport(
        path,
        useStereoMelody: action != _ReportAction.reanalyzeSolo,
      );
      setState(
        () => _report = updated.then((_) => store.read(summary.id)).catchError((
          Object _,
        ) async {
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('重新分析失败，仍可查看上次报告。')));
          }
          return store.read(summary.id);
        }),
      );
      return;
    }
    if (action == _ReportAction.delete) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('删除报告？'),
          content: Text(path == null ? '这份报告删除后无法恢复。' : '录音会继续保留。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await store.delete(summary.id);
      if (mounted) Navigator.pop(context);
      return;
    }
    final rename = action == _ReportAction.rename;
    final value = await Navigator.pushNamed<String>(
      context,
      AppRoutes.textEdit,
      arguments: TextEditRouteArguments(
        title: rename ? '练习名称' : '练习备注',
        initialText: rename ? summary.title : summary.note,
        hintText: rename ? '例如：长音练习、跳音练习、曲目名称' : '写下这次练习的内容',
        singleLine: rename,
        selectAllOnOpen: rename,
      ),
    );
    if (value == null || !mounted || (rename && value.trim().isEmpty)) return;
    if (path == null) {
      await store.updateMetadata(
        summary.id,
        title: rename ? value.trim() : null,
        note: rename ? null : value.trim(),
      );
    } else if (rename) {
      await controller.renameRecording(path, value);
    } else {
      await controller.saveRecordingNote(path, value);
    }
    if (mounted) setState(() => _report = store.read(summary.id));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _report,
    builder: (context, snapshot) {
      final report = snapshot.data;
      return Scaffold(
        appBar: AppBar(
          title: const Text('录音报告'),
          actions: [
            if (report != null &&
                snapshot.connectionState == ConnectionState.done)
              PopupMenuButton<_ReportAction>(
                tooltip: '报告操作',
                onSelected: (action) async {
                  try {
                    await _edit(action, report.summary);
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('操作未完成，请重试。')),
                      );
                    }
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: _ReportAction.rename,
                    child: Text('重命名'),
                  ),
                  const PopupMenuItem(
                    value: _ReportAction.note,
                    child: Text('编辑备注'),
                  ),
                  if (context.read<PitchTraceController>().audioPathForReport(
                        report.summary.audioName,
                      ) !=
                      null) ...[
                    const PopupMenuItem(
                      value: _ReportAction.reanalyze,
                      child: Text('重新分析整段录音'),
                    ),
                    if (report.analysis.usesStereoMelody)
                      const PopupMenuItem(
                        value: _ReportAction.reanalyzeSolo,
                        child: Text('按独奏重新分析'),
                      ),
                  ],
                  const PopupMenuItem(
                    value: _ReportAction.delete,
                    child: Text('删除报告'),
                  ),
                ],
              ),
          ],
        ),
        body: SafeArea(
          child: switch (snapshot.connectionState) {
            ConnectionState.done when report != null => _ReportGrid(report),
            ConnectionState.done => _ReportMessage(
              snapshot.hasError ? '报告生成或读取失败' : '报告已不存在',
              onRetry: snapshot.hasError
                  ? () => setState(() => _report = _load())
                  : null,
            ),
            _ => const _ReportMessage('正在读取或分析录音…', busy: true),
          },
        ),
      );
    },
  );
}

class _ReportGrid extends StatefulWidget {
  const _ReportGrid(this.report);
  final RecordingReport report;

  @override
  State<_ReportGrid> createState() => _ReportGridState();
}

class _ReportGridState extends State<_ReportGrid>
    with _ReportPlayback<_ReportGrid> {
  @override
  String? get audioName => widget.report.summary.audioName;

  void _openPerformance() {
    _stopBeforeNavigation();
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => RecordingPerformanceScreen(report: widget.report),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    final summary = report.summary;
    final notes = report.analysis.notes;
    final theme = Theme.of(context);
    final a4 = summary.settings.referenceA4Hz;
    final coverage = report.analysis.coverageMs;
    final path = _audioPath;
    final performance = report.analysis.performanceRanges;
    final filtersToFlute = report.analysis.filtersToFlute;
    final stereo = report.analysis.usesStereoMelody;
    final performanceDuration = performance.fold(
      0,
      (sum, range) => sum + range.endMs - range.startMs,
    );
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (summary.title.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      summary.title,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                Text(
                  '${_date(summary.recordedAtMs)} · ${_time(summary.durationMs)}',
                  style: theme.textTheme.bodyMedium,
                ),
                Text(
                  'A4 = ${a4.toStringAsFixed(a4 == a4.round() ? 0 : 1)} Hz'
                  '${summary.settings.capturedAtRecording ? '' : ' · 生成报告时设定'}',
                  style: theme.textTheme.bodySmall,
                ),
                if (summary.note.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      summary.note,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                if (path != null) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    children: [
                      _listenButton(path, 0, '回听原录音'),
                      if (performance.isNotEmpty)
                        _listenButton(
                          path,
                          1,
                          '${stereo ? '回听长笛乐句' : (filtersToFlute ? '只听长笛' : '去空白回听')} · '
                          '${_time(performanceDuration, fractional: true)}',
                          ranges: performance,
                          fadeEdges: !filtersToFlute,
                        ),
                    ],
                  ),
                ],
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.graphic_eq),
                  title: Text(stereo ? '连续音高轨迹' : '演奏回放'),
                  subtitle: Text(
                    stereo ? '双声道伴奏分析 · 在原录音上选段和循环' : '在原录音上选段、微调和循环',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openPerformance,
                ),
                if (report.analysis.melodyTrack.isNotEmpty)
                  MelodyOverview(
                    analysis: report.analysis,
                    onTap: _openPerformance,
                  ),
                if (report.analysis.timeline.isNotEmpty &&
                    (!filtersToFlute || performance.isNotEmpty)) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      for (final kind in ReportAudioKind.values)
                        if (coverage[kind]! > 0)
                          Expanded(
                            flex: coverage[kind]!,
                            child: SizedBox(
                              height: 5,
                              child: ColoredBox(
                                color: _coverageColor(theme.colorScheme, kind),
                              ),
                            ),
                          ),
                    ],
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('整段录音时间轴'),
                    subtitle: Text(
                      filtersToFlute
                          ? '长笛演奏 ${_time(performanceDuration, fractional: true)}'
                          : [
                              for (final kind in ReportAudioKind.values)
                                if (coverage[kind]! > 0)
                                  '${_kindLabel(kind)} ${_time(coverage[kind]!, fractional: true)}',
                            ].join(' · '),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      _stopBeforeNavigation();
                      Navigator.push<void>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => _ReportTimelineScreen(report),
                        ),
                      );
                    },
                  ),
                ] else if (report.analysis.needsReanalysis)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      context.read<PitchTraceController>().audioPathForReport(
                                summary.audioName,
                              ) ==
                              null
                          ? '旧版报告 · 录音已移除'
                          : '旧版报告 · 可从右上角重新分析整段录音',
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (notes.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: _ReportMessage('没有检测到清晰的长笛发音。'),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
              ),
              itemCount: notes.length,
              itemBuilder: (context, index) {
                final note = notes[index];
                return _PitchTile(
                  note: note,
                  scaleCents: report.analysis.displayScaleCents,
                  onTap: () {
                    _stopBeforeNavigation();
                    Navigator.pushNamed(
                      context,
                      AppRoutes.reportNote,
                      arguments: ReportNoteArguments(
                        summary,
                        note,
                        report.analysis.displayScaleCents,
                      ),
                    );
                  },
                );
              },
            ),
          ),
        if (notes.isNotEmpty)
          SliverToBoxAdapter(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 22,
                ),
                child: SizedBox(
                  width: 214,
                  child: Row(
                    children: [
                      const Text('接近'),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Container(
                          height: 5,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3),
                            gradient: const LinearGradient(
                              colors: _PitchTile.palette,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Text('偏离'),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

String _kindLabel(ReportAudioKind kind) => switch (kind) {
  ReportAudioKind.pitched => '已判定音高',
  ReportAudioKind.unclear => '音高不明确',
  ReportAudioKind.quiet => '静音或音量过低',
};

Color _coverageColor(ColorScheme colors, ReportAudioKind kind) =>
    switch (kind) {
      ReportAudioKind.pitched => colors.primary,
      ReportAudioKind.unclear => colors.tertiary,
      ReportAudioKind.quiet => colors.outlineVariant,
    };

class _ReportTimelineScreen extends StatefulWidget {
  const _ReportTimelineScreen(this.report);
  final RecordingReport report;

  @override
  State<_ReportTimelineScreen> createState() => _ReportTimelineScreenState();
}

class _ReportTimelineScreenState extends State<_ReportTimelineScreen>
    with _ReportPlayback<_ReportTimelineScreen> {
  @override
  String? get audioName => widget.report.summary.audioName;

  @override
  Widget build(BuildContext context) {
    final analysis = widget.report.analysis;
    final spans = analysis.filtersToFlute
        ? analysis.timeline
              .where((span) => span.kind == ReportAudioKind.pitched)
              .toList()
        : analysis.timeline;
    final path = _audioPath;
    final colors = Theme.of(context).colorScheme;
    String stamp(int ms) =>
        '${_time(ms)}.${(ms % 1000).toString().padLeft(3, '0')}';
    return Scaffold(
      appBar: AppBar(title: const Text('整段录音时间轴')),
      body: SafeArea(
        child: ListView.builder(
          itemCount: spans.length,
          itemBuilder: (context, index) {
            final span = spans[index];
            return ListTile(
              leading: Icon(
                Icons.circle,
                size: 12,
                color: _coverageColor(colors, span.kind),
              ),
              title: Text(
                span.midi == null
                    ? _kindLabel(span.kind)
                    : reportNoteName(span.midi!),
              ),
              subtitle: Text('${stamp(span.startMs)}–${stamp(span.endMs)}'),
              trailing: path == null
                  ? null
                  : _playButton(path, span.startMs, span.endMs, index),
            );
          },
        ),
      ),
    );
  }
}

class _PitchTile extends StatelessWidget {
  const _PitchTile({
    required this.note,
    required this.scaleCents,
    required this.onTap,
  });
  final ReportNote note;
  final int scaleCents;
  final VoidCallback onTap;

  static const palette = [
    Color(0xff4b9966),
    Color(0xff9eae56),
    Color(0xffd5b45b),
    Color(0xffd88b59),
    Color(0xffbf514d),
  ];

  static Color _color(double ratio) {
    final section = ratio * (palette.length - 1);
    final index = section.floor().clamp(0, palette.length - 2);
    return Color.lerp(palette[index], palette[index + 1], section - index)!;
  }

  @override
  Widget build(BuildContext context) {
    final ratio = (note.absoluteCents / scaleCents).clamp(0.0, 1.0);
    final scheme = Theme.of(context).colorScheme;
    final color = _color(ratio);
    final coloredInk = color.computeLuminance() < .18
        ? const Color(0xfffffdf6)
        : const Color(0xff162016);
    final name = reportNoteName(note.midi);
    final nameStyle = Theme.of(context).textTheme.titleMedium?.copyWith(
      color: scheme.onSurface,
      fontWeight: FontWeight.w500,
    );
    Widget label(Color ink) => FractionallySizedBox(
      alignment: Alignment.topLeft,
      widthFactor: .5,
      heightFactor: .5,
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            name,
            maxLines: 1,
            style: nameStyle?.copyWith(color: ink),
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      onTap: onTap,
      label:
          '$name，整体平均偏离 ${note.absoluteCents.round()} 音分，'
          '${note.highCents == null ? '无偏高' : '偏高部分平均 ${note.highCents!.round()} 音分'}，'
          '${note.lowCents == null ? '无偏低' : '偏低部分平均 ${note.lowCents!.abs().round()} 音分'}',
      child: ExcludeSemantics(
        child: Material(
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(16),
          color: scheme.surfaceContainerHighest,
          child: Stack(
            fit: StackFit.expand,
            children: [
              FractionallySizedBox(
                alignment: Alignment.centerRight,
                widthFactor: .5,
                child: ColoredBox(color: color),
              ),
              FractionallySizedBox(
                alignment: Alignment.bottomLeft,
                widthFactor: .5,
                heightFactor: ratio,
                child: ColoredBox(color: color),
              ),
              label(scheme.onSurface),
              if (ratio > .5)
                ClipRect(
                  clipper: _PitchFillClip(ratio),
                  child: label(coloredInk),
                ),
              CustomPaint(
                painter: _PitchRuler(
                  note.highCents,
                  note.lowCents,
                  coloredInk,
                  scaleCents,
                ),
              ),
              Material(
                type: MaterialType.transparency,
                child: InkWell(
                  key: ValueKey('report-note-${note.midi}'),
                  onTap: onTap,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PitchFillClip extends CustomClipper<Rect> {
  const _PitchFillClip(this.ratio);
  final double ratio;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, size.height * (1 - ratio), size.width / 2, size.height);

  @override
  bool shouldReclip(_PitchFillClip oldClipper) => oldClipper.ratio != ratio;
}

class _PitchRuler extends CustomPainter {
  const _PitchRuler(this.high, this.low, this.ink, this.scaleCents);
  final double? high;
  final double? low;
  final Color ink;
  final int scaleCents;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width - 9;
    final center = size.height / 2;
    final half = (center - 12).clamp(0.0, size.height);
    final line = Paint()
      ..color = ink.withValues(alpha: .48)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(x, center - half), Offset(x, center + half), line);
    for (var step = -2; step <= 2; step++) {
      final y = center + step * half / 2;
      canvas.drawLine(
        Offset(x - (step == 0 ? 6 : 2), y),
        Offset(x + 2, y),
        line,
      );
    }
    final mark = Paint()..color = ink;
    for (final value in [high, low]) {
      if (value == null) continue;
      final y = center - (value / scaleCents).clamp(-1.0, 1.0) * half;
      final base = x - (value > 0 ? 8 : 7);
      final triangle = Path()
        ..moveTo(x - 1, y)
        ..lineTo(base, y - 3.5)
        ..lineTo(base, y + 3.5)
        ..close();
      canvas.drawPath(triangle, mark);
    }
  }

  @override
  bool shouldRepaint(_PitchRuler oldDelegate) =>
      oldDelegate.high != high ||
      oldDelegate.low != low ||
      oldDelegate.ink != ink ||
      oldDelegate.scaleCents != scaleCents;
}

class ReportNoteScreen extends StatefulWidget {
  const ReportNoteScreen({super.key, required this.arguments});
  final ReportNoteArguments arguments;

  @override
  State<ReportNoteScreen> createState() => _ReportNoteScreenState();
}

mixin _ReportPlayback<T extends StatefulWidget> on State<T> {
  late final PitchTraceController _controller;
  late final StreamSubscription<void> _completed;
  int? _playing;
  bool _requesting = false;
  bool _audioFailed = false;
  String? get audioName;
  String? get _audioPath =>
      _audioFailed ? null : _controller.audioPathForReport(audioName);

  @override
  void initState() {
    super.initState();
    _controller = context.read<PitchTraceController>();
    _completed = _controller.onExcerptComplete.listen((_) {
      if (mounted && _playing != null) setState(() => _playing = null);
    });
  }

  Future<void> _play(
    String path,
    int index, {
    List<ReportPlaybackRange>? ranges,
    bool fadeEdges = true,
  }) async {
    if (_requesting) return;
    final stop = _playing == index;
    setState(() {
      _requesting = true;
      _playing = stop ? null : index;
    });
    try {
      if (stop) {
        await _controller.stopReportAudio();
      } else {
        await _controller.playReportAudio(
          path,
          ranges: ranges,
          fadeEdges: fadeEdges,
        );
      }
    } catch (_) {
      if (!mounted) return;
      _audioFailed = _controller.audioPathForReport(audioName) == null;
      _playing = null;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法回听这份录音。')));
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
  }

  void _stopBeforeNavigation() {
    if (_playing == null) return;
    setState(() => _playing = null);
    unawaited(_controller.stopReportAudio());
  }

  @override
  void dispose() {
    unawaited(_completed.cancel());
    if (_playing != null) unawaited(_controller.stopReportAudio());
    super.dispose();
  }

  Widget _listenButton(
    String path,
    int index,
    String label, {
    List<ReportPlaybackRange>? ranges,
    bool fadeEdges = true,
  }) => OutlinedButton.icon(
    onPressed: _requesting
        ? null
        : () => _play(path, index, ranges: ranges, fadeEdges: fadeEdges),
    icon: Icon(_playing == index ? Icons.stop : Icons.play_arrow),
    label: Text(_playing == index ? '停止回听' : label),
  );

  Widget _playButton(String path, int startMs, int endMs, int index) =>
      IconButton(
        tooltip: _playing == index ? '停止回听' : '回听片段',
        onPressed: _requesting
            ? null
            : () => _play(
                path,
                index,
                ranges: [(startMs: startMs, endMs: endMs)],
              ),
        icon: Icon(_playing == index ? Icons.stop : Icons.play_arrow),
      );
}

class _ReportNoteScreenState extends State<ReportNoteScreen>
    with _ReportPlayback<ReportNoteScreen> {
  @override
  String? get audioName => widget.arguments.summary.audioName;

  @override
  Widget build(BuildContext context) {
    final args = widget.arguments;
    final note = args.note;
    final path = _audioPath;
    final theme = Theme.of(context);
    final thresholds = context.select<PitchTraceController, PitchThresholds>(
      (controller) => (
        green: controller.greenThresholdCents,
        orange: controller.yellowThresholdCents,
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text('${reportNoteName(note.midi)} 详细报告')),
      body: SafeArea(
        child: ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
          itemCount: note.segments.length + 1,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            if (index == 0) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
                child: Text(
                  '共 ${note.segments.length} 次'
                  '${path == null ? ' · 录音已移除，轨迹仍可查看' : ''}',
                  style: theme.textTheme.bodyMedium,
                ),
              );
            }
            final segment = note.segments[index - 1];
            final cents = segment.centerCents.round();
            final direction = cents.abs() <= 5
                ? '接近参考音'
                : '${cents > 0 ? '偏高' : '偏低'} ${cents.abs()} 音分';
            final drift = segment.driftCents;
            final label = drift == null || drift.abs() < 15
                ? direction
                : '$direction · 尾部${drift < 0 ? '下降' : '上升'}';
            return Card(
              elevation: 0,
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 8, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${_time(segment.startMs, fractional: true)}–'
                            '${_time(segment.endMs, fractional: true)}',
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        if (path != null)
                          _playButton(
                            path,
                            segment.startMs,
                            segment.endMs,
                            index,
                          )
                        else
                          const SizedBox(height: 40),
                      ],
                    ),
                    SizedBox(
                      height: 60,
                      width: double.infinity,
                      child: CustomPaint(
                        painter: _SegmentPlot(
                          segment,
                          theme.colorScheme,
                          args.scaleCents,
                          thresholds,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${_time(segment.endMs - segment.startMs, fractional: true)} · $label',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _SegmentPlot extends CustomPainter {
  const _SegmentPlot(
    this.segment,
    this.colors,
    this.scaleCents,
    this.thresholds,
  );
  final ReportNoteSegment segment;
  final ColorScheme colors;
  final int scaleCents;
  final PitchThresholds thresholds;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final baseline = Paint()
      ..color = colors.outlineVariant
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, y), Offset(size.width, y), baseline);
    final pen = Paint()
      ..strokeWidth = 1.65
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final duration = (segment.endMs - segment.startMs).clamp(1, 1 << 31);
    for (final run in segment.track) {
      Offset? previous;
      for (var i = 0; i + 1 < run.length; i += 2) {
        final x = (run[i] / duration).clamp(0.0, 1.0) * size.width;
        final pitch = (run[i + 1] / scaleCents).clamp(-1.0, 1.0);
        final point = Offset(x, y - pitch * (y - 2));
        final cents = run[i + 1].toDouble();
        if (previous != null) {
          pen.color = pitchAccuracyColor((run[i - 1] + cents) / 2, thresholds);
          canvas.drawLine(previous, point, pen);
        } else if (run.length == 2) {
          pen.color = pitchAccuracyColor(cents, thresholds);
          canvas.drawCircle(point, 1, pen);
        }
        previous = point;
      }
    }
  }

  @override
  bool shouldRepaint(_SegmentPlot oldDelegate) =>
      oldDelegate.segment != segment ||
      oldDelegate.colors != colors ||
      oldDelegate.scaleCents != scaleCents ||
      oldDelegate.thresholds != thresholds;
}

class _ReportMessage extends StatelessWidget {
  const _ReportMessage(this.message, {this.onRetry, this.busy = false});
  final String message;
  final VoidCallback? onRetry;
  final bool busy;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy)
            const Padding(
              padding: EdgeInsets.only(bottom: 16),
              child: CircularProgressIndicator(),
            ),
          Text(message),
          if (onRetry != null)
            TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    ),
  );
}
