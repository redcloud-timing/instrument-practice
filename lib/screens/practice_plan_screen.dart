import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/pitch_trace_controller.dart';
import '../controllers/practice_ai_controller.dart';
import '../controllers/practice_controller.dart';
import '../models/practice_ai.dart';
import '../models/recording_report.dart';
import '../routes/app_routes.dart';
import '../services/deepseek_service.dart';
import '../utils/app_date_utils.dart';
import 'ai_settings_screen.dart';
import 'pitch_trace/recording_report_screen.dart';
import 'practice_checklist_editor.dart';

typedef PracticeProjectPage = ({DateTime date, String id});

class PracticePlanScreen extends StatelessWidget {
  const PracticePlanScreen({super.key, this.showTomorrow = false});
  final bool showTomorrow;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return DefaultTabController(
      length: 4,
      initialIndex: showTomorrow ? 1 : 0,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('练习清单'),
          bottom: const TabBar(
            tabs: [
              Tab(text: '今天'),
              Tab(text: '明天'),
              Tab(text: '历史'),
              Tab(text: '已保存'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _PlanDay(date: AppDateUtils.dateOnly(now)),
            _PlanDay(date: DateTime(now.year, now.month, now.day + 1)),
            const _PlanHistory(),
            const SavedChecklistsScreen(),
          ],
        ),
      ),
    );
  }
}

class _PlanHistory extends StatefulWidget {
  const _PlanHistory();

  @override
  State<_PlanHistory> createState() => _PlanHistoryState();
}

class _PlanHistoryState extends State<_PlanHistory> {
  late final _dates = context.read<PracticeAiController>().pastPlanDates();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _dates,
    builder: (context, snapshot) {
      if (snapshot.hasError) return const Center(child: Text('无法读取清单历史'));
      final dates = snapshot.data;
      if (dates == null) {
        return const Center(child: CircularProgressIndicator());
      }
      if (dates.isEmpty) return const Center(child: Text('暂无历史清单'));
      return ListView.builder(
        itemCount: dates.length,
        itemBuilder: (context, index) {
          final date = dates[index];
          final label = AppDateUtils.dateKey(date);
          return ListTile(
            leading: const Icon(Icons.history),
            title: Text(label),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push<void>(
              context,
              MaterialPageRoute(
                builder: (_) => Scaffold(
                  appBar: AppBar(title: Text(label)),
                  body: _PlanDay(date: date),
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

class _PlanDay extends StatefulWidget {
  const _PlanDay({required this.date});
  final DateTime date;

  @override
  State<_PlanDay> createState() => _PlanDayState();
}

class _PlanDayState extends State<_PlanDay> {
  late final _loading = context.read<PracticeAiController>().loadPlan(
    widget.date,
  );

  @override
  Widget build(BuildContext context) {
    final projects = context.watch<PracticeAiController>().planFor(widget.date);
    return FutureBuilder(
      future: _loading,
      builder: (context, snapshot) {
        if (snapshot.hasError) return const Center(child: Text('无法读取练习清单'));
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => editChecklistWithAi(
                      context,
                      date: widget.date,
                      checklist: PracticeChecklist(
                        id: AppDateUtils.dateKey(widget.date),
                        title: AppDateUtils.dateKey(widget.date),
                        items: projects,
                      ),
                    ),
                    icon: const Icon(Icons.auto_awesome_outlined),
                    label: const Text('让 AI 编辑'),
                  ),
                  if (projects.isNotEmpty)
                    OutlinedButton(
                      onPressed: () => createChecklist(
                        context,
                        items: projects,
                        suggestedTitle: AppDateUtils.dateKey(widget.date),
                      ),
                      child: const Text('存为可复用清单'),
                    ),
                ],
              ),
            ),
            if (projects.isEmpty) const ListTile(title: Text('当天还没有练习项目')),
            for (final project in projects)
              ListTile(
                title: Text(project.title),
                subtitle: Text(
                  [
                    if (project.minutes case final minutes?) '$minutes 分钟',
                    if (project.optional) '可选',
                    if (project.focus.isNotEmpty) project.focus,
                  ].join(' · '),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pushNamed(
                  context,
                  AppRoutes.practiceProject,
                  arguments: (date: widget.date, id: project.id),
                ),
              ),
            if (projects.length < PracticeProject.maxItems) ...[
              ListTile(
                leading: const Icon(Icons.playlist_add),
                title: const Text('加入已保存清单'),
                onTap: () => chooseSavedChecklist(context, widget.date),
              ),
              ListTile(
                leading: const Icon(Icons.add),
                title: const Text('添加项目'),
                onTap: () => openProjectEditor(context, widget.date),
              ),
            ],
          ],
        );
      },
    );
  }
}

class PracticeProjectScreen extends StatefulWidget {
  const PracticeProjectScreen({super.key, required this.page});
  final PracticeProjectPage page;

  @override
  State<PracticeProjectScreen> createState() => _PracticeProjectScreenState();
}

class _PracticeProjectScreenState extends State<PracticeProjectScreen> {
  late final _ai = context.read<PracticeAiController>();
  late final _practice = context.read<PracticeController>();
  late final _pitch = context.read<PitchTraceController>();
  late Future<int> _savedTime = _practice.savedProjectSeconds(widget.page.id);
  Future<List<RecordingReportSummary>>? _reports;
  int? _reportRevision;

  Future<void> _timer(PracticeProject project) async {
    try {
      if (_practice.activeProject?.id == project.id) {
        await _practice.stopTimerAndSave();
        if (mounted) {
          setState(
            () => _savedTime = _practice.savedProjectSeconds(widget.page.id),
          );
        }
      } else {
        await _practice.startTimer(project: project);
      }
    } catch (error) {
      if (mounted) showAiError(context, error);
    }
  }

  Future<void> _record(PracticeProject project) async {
    if (_pitch.isRunning) {
      await _pitch.stop();
    } else {
      await _pitch.start(
        practice: ReportPracticeContext(
          type: 'project',
          pieceTitle: project.title,
          exerciseId: project.id,
        ),
      );
    }
    final error = _pitch.errorMessage;
    if (mounted && error != null) {
      showAiError(context, DeepSeekException(error));
    }
  }

  Future<void> _remove(PracticeProject project) async {
    try {
      await _ai.removeProject(widget.page.date, project.id);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) showAiError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final project = context
        .watch<PracticeAiController>()
        .planFor(widget.page.date)
        .where((item) => item.id == widget.page.id)
        .firstOrNull;
    if (project == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('项目已移除')),
      );
    }
    final practice = context.watch<PracticeController>();
    final pitch = context.watch<PitchTraceController>();
    final today =
        AppDateUtils.dateKey(widget.page.date) ==
        AppDateUtils.dateKey(DateTime.now());
    final active = practice.activeProject?.id == project.id;
    final sameRecording = pitch.recordingProjectId == project.id;
    if (_reportRevision != pitch.reportRevision) {
      _reportRevision = pitch.reportRevision;
      _reports = _ai.reports.list();
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(project.title),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: '编辑项目',
            onPressed: () =>
                openProjectEditor(context, widget.page.date, project: project),
          ),
          if (!active && !sameRecording)
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: '移除项目',
              onPressed: () => _remove(project),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (project.minutes case final minutes?) Text('计划 $minutes 分钟'),
          if (project.optional) const Text('可选练习'),
          FutureBuilder(
            future: _savedTime,
            builder: (context, snapshot) {
              final seconds =
                  (snapshot.data ?? 0) +
                  practice.currentProjectSeconds(project.id);
              final minutes = project.minutes;
              final reached = minutes != null && seconds >= minutes * 60;
              return seconds > 0 || active
                  ? Text(
                      '已练 ${AppDateUtils.formatDuration(seconds)}${reached ? ' · 已达计划时长' : ''}',
                    )
                  : const SizedBox.shrink();
            },
          ),
          if (project.focus.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('练习重点', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            SelectableText(project.focus),
          ],
          if (today || active || sameRecording) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (today || active)
                  FilledButton(
                    onPressed: practice.isTimerChanging
                        ? null
                        : () => _timer(project),
                    child: Text(
                      active
                          ? '结束练习'
                          : practice.isTimerRunning
                          ? '切换到此项'
                          : '开始此项',
                    ),
                  ),
                OutlinedButton(
                  onPressed: pitch.isBusy || (pitch.isRunning && !sameRecording)
                      ? null
                      : () => _record(project),
                  child: Text(
                    sameRecording && pitch.isRunning ? '停止录音' : '录一段',
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          FutureBuilder(
            future: _reports,
            builder: (context, snapshot) {
              if (snapshot.hasError) return const Text('无法读取录音报告');
              final reports = snapshot.data ?? const [];
              final related = reports.where(
                (report) =>
                    report.practice.exerciseId == project.id ||
                    project.reportIds.contains(report.id),
              );
              return Column(
                children: [
                  for (final report in related)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.assessment_outlined),
                      title: Text(report.title.isEmpty ? '录音报告' : report.title),
                      subtitle: Text(
                        report.practice.exerciseId == project.id
                            ? '本项录音报告'
                            : '参考录音报告',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.pushNamed(
                        context,
                        AppRoutes.recordingReport,
                        arguments: RecordingReportSource.saved(report.id),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

Future<void> openProjectEditor(
  BuildContext context,
  DateTime date, {
  PracticeProject? project,
}) => editPracticeProject(
  context,
  project: project,
  onSave: (item) =>
      context.read<PracticeAiController>().saveProject(date, item),
);
