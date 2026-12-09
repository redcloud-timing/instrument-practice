import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:table_calendar/table_calendar.dart';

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
import 'practice_project_editor.dart';

typedef PracticeProjectPage = ({DateTime date, String id});

class PracticePlanScreen extends StatelessWidget {
  const PracticePlanScreen({super.key, this.showTomorrow = false, this.date});
  final bool showTomorrow;
  final DateTime? date;

  @override
  Widget build(BuildContext context) {
    if (date case final selected?) {
      return Scaffold(
        appBar: AppBar(title: Text(AppDateUtils.dateKey(selected))),
        body: _PlanDay(date: selected),
      );
    }
    final now = DateTime.now();
    return DefaultTabController(
      length: 4,
      initialIndex: showTomorrow ? 1 : 0,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('练习清单'),
          actions: [
            IconButton(
              icon: const Icon(Icons.calendar_month_outlined),
              tooltip: '选择安排日期',
              onPressed: () async {
                final selected = await choosePracticeDate(context);
                if (selected != null && context.mounted) {
                  await Navigator.pushNamed(
                    context,
                    AppRoutes.practicePlan,
                    arguments: selected,
                  );
                }
              },
            ),
          ],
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
            const SavedProjectsScreen(),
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
  late final _ai = context.read<PracticeAiController>();
  late Future<List<DateTime>> _dates = _ai.pastPlanDates();
  final _yesterday = AppDateUtils.dateOnly(
    DateTime.now().subtract(const Duration(days: 1)),
  );
  DateTime? _selectedDay;
  DateTime? _focusedDay;

  @override
  Widget build(BuildContext context) {
    final ai = context.watch<PracticeAiController>();
    return FutureBuilder(
      future: _dates,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () => setState(() => _dates = _ai.pastPlanDates()),
              child: const Text('无法读取练习历史，点此重试'),
            ),
          );
        }
        if (snapshot.data case final dates?) {
          final knownDates = dates.map(AppDateUtils.dateKey).toSet();
          final selected = _selectedDay ?? dates.firstOrNull ?? _yesterday;
          return _PlanDay(
            date: selected,
            header: TableCalendar<bool>(
              locale: 'zh_CN',
              firstDay: DateTime(1900),
              lastDay: _yesterday,
              focusedDay: _focusedDay ?? selected,
              startingDayOfWeek: StartingDayOfWeek.monday,
              availableCalendarFormats: const {CalendarFormat.month: '月'},
              headerStyle: const HeaderStyle(
                titleCentered: true,
                formatButtonVisible: false,
              ),
              calendarStyle: CalendarStyle(
                markerDecoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary,
                  shape: BoxShape.circle,
                ),
              ),
              selectedDayPredicate: (day) => isSameDay(day, selected),
              eventLoader: (date) =>
                  ai.hasPlanOn(date, knownDates) ? const [true] : const [],
              onDaySelected: (day, focused) => setState(() {
                _selectedDay = day;
                _focusedDay = focused;
              }),
              onPageChanged: (focused) => _focusedDay = focused,
            ),
          );
        }
        return const Center(child: CircularProgressIndicator());
      },
    );
  }
}

class _PlanDay extends StatefulWidget {
  const _PlanDay({required this.date, this.header});
  final DateTime date;
  final Widget? header;

  @override
  State<_PlanDay> createState() => _PlanDayState();
}

class _PlanDayState extends State<_PlanDay> {
  late final _ai = context.read<PracticeAiController>();
  late Future<void> _loading = _ai.loadPlan(widget.date);

  @override
  void didUpdateWidget(covariant _PlanDay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!isSameDay(oldWidget.date, widget.date)) {
      _loading = _ai.loadPlan(widget.date);
    }
  }

  @override
  Widget build(BuildContext context) {
    final projects = context.watch<PracticeAiController>().planFor(widget.date);
    return FutureBuilder(
      future: _loading,
      builder: (context, snapshot) => ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (widget.header case final header?) ...[
            header,
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                AppDateUtils.dateKey(widget.date),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ],
          if (snapshot.hasError)
            ListTile(
              title: const Text('无法读取练习安排，点此重试'),
              onTap: () => setState(() => _loading = _ai.loadPlan(widget.date)),
            )
          else if (snapshot.connectionState != ConnectionState.done)
            const Center(child: CircularProgressIndicator())
          else ...[
            if (projects.isEmpty) const ListTile(title: Text('当天还没有练习项目')),
            for (final project in projects)
              ListTile(
                title: Text(project.title),
                subtitle: Text(
                  projectSummary(project),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pushNamed(
                  context,
                  AppRoutes.practiceProject,
                  arguments: (date: widget.date, id: project.id),
                ),
              ),
            ListTile(
              leading: const Icon(Icons.playlist_add),
              title: const Text('添加已保存项目'),
              onTap: () => chooseSavedProject(context, widget.date),
            ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('新建练习项目'),
              onTap: () => openProjectEditor(context, widget.date),
            ),
          ],
        ],
      ),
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
          Text(project.minutes == null ? '未设时长' : '计划 ${project.minutes} 分钟'),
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
          const SizedBox(height: 14),
          Text('内容', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          SelectableText(project.focus.isEmpty ? '未填写内容' : project.focus),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => editPracticeProject(
                context,
                project: project.copyWith(id: PracticeProject.newId('saved')),
                onSave: _ai.saveSavedProject,
              ),
              icon: const Icon(Icons.bookmark_add_outlined),
              label: const Text('存为已保存项目'),
            ),
          ),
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
}) {
  final ai = context.read<PracticeAiController>();
  return editPracticeProject(
    context,
    project: project,
    onSave: (item) => ai.saveProject(date, item),
  );
}
