import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/practice_ai_controller.dart';
import '../controllers/practice_controller.dart';
import '../controllers/theme_controller.dart';
import '../models/library_item.dart';
import '../models/practice_ai.dart';
import '../routes/app_routes.dart';
import '../services/document_library_service.dart';
import '../utils/app_date_utils.dart';
import 'ai_settings_screen.dart';
import 'practice_project_editor.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Timer? _dateTimer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dateTimer?.cancel();
    _loadToday();
  }

  void _loadToday() {
    final ai = context.read<PracticeAiController?>();
    if (ai == null) return;
    final now = DateTime.now();
    unawaited(ai.loadPlan(now).catchError((Object _) {}));
    final next = DateTime(now.year, now.month, now.day + 1);
    _dateTimer = Timer(next.difference(now), () {
      if (mounted) _loadToday();
    });
  }

  @override
  void dispose() {
    _dateTimer?.cancel();
    super.dispose();
  }

  Future<void> _editDailyRead(BuildContext context) async {
    await Navigator.pushNamed<void>(context, AppRoutes.dailyReadEdit);
  }

  Future<void> _toggleTimer(BuildContext context) async {
    final controller = context.read<PracticeController>();
    if (controller.isTimerChanging) return;

    try {
      if (controller.isTimerRunning) {
        final savedSeconds = await controller.stopTimerAndSave();
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '已记录本次练习：${AppDateUtils.formatDuration(savedSeconds)}',
            ),
          ),
        );
      } else {
        await controller.startTimer();
      }
    } catch (error) {
      if (context.mounted) showAiError(context, error);
    }
  }

  void _openCalendar(BuildContext context) {
    Navigator.pushNamed(context, AppRoutes.calendar);
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<PracticeController>();
    final today = DateTime.now();
    final ai = context.watch<PracticeAiController?>();
    final projects = ai?.planFor(today) ?? const <PracticeProject>[];
    final todayLog = controller.logForDate(today);
    final todaySavedSeconds = todayLog?.durationSeconds ?? 0;
    final activeStart = controller.activeTimerStart;
    final activeSecondsToday =
        activeStart != null &&
            AppDateUtils.dateKey(activeStart) == AppDateUtils.dateKey(today)
        ? controller.elapsedSeconds
        : 0;
    final todayPracticeSeconds = todaySavedSeconds + activeSecondsToday;

    if (controller.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    final content = Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Column(
        children: [
          _PracticeTimerCard(
            elapsedSeconds: controller.elapsedSeconds,
            todayPracticeSeconds: todayPracticeSeconds,
            isRunning: controller.isTimerRunning,
            activeProject: controller.activeProject,
            projects: projects,
            openChecklist: ai == null
                ? null
                : () => Navigator.pushNamed(context, AppRoutes.practicePlan),
            openProject: (project) => Navigator.pushNamed(
              context,
              AppRoutes.practiceProject,
              arguments: (date: AppDateUtils.dateOnly(today), id: project.id),
            ),
            addProject: ai == null
                ? null
                : () =>
                      chooseSavedProject(context, AppDateUtils.dateOnly(today)),
            practiceImage: controller.homePracticeImage,
            onTimerPressed: () => _toggleTimer(context),
          ),
          const SizedBox(height: 10),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _CalendarEntryCard(
                    streakDays: controller.streakDays,
                    pastDaysFlowers: controller.pastDaysFlowers,
                    onTap: () => _openCalendar(context),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _TodaySummaryCard(
                    todaySeconds: todayPracticeSeconds,
                    onTap: () {
                      Navigator.pushNamed(
                        context,
                        AppRoutes.dayDetail,
                        arguments: AppDateUtils.dateOnly(today),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _DailyReadCard(
              text: controller.dailyRead,
              fontSize: controller.dailyReadFontSize,
              onEdit: () => _editDailyRead(context),
              onDecreaseFont: () => context
                  .read<PracticeController>()
                  .changeDailyReadFontSize(-1),
              onIncreaseFont: () =>
                  context.read<PracticeController>().changeDailyReadFontSize(1),
            ),
          ),
        ],
      ),
    );
    if (ai == null) return content;
    return LayoutBuilder(
      builder: (context, constraints) {
        final minHeight =
            500.0 +
            (MediaQuery.textScalerOf(context).scale(14) - 14).clamp(0, 40) * 3;
        if (constraints.maxHeight >= minHeight) return content;
        return SingleChildScrollView(
          child: SizedBox(height: minHeight, child: content),
        );
      },
    );
  }
}

class _PracticeTimerCard extends StatelessWidget {
  const _PracticeTimerCard({
    required this.elapsedSeconds,
    required this.todayPracticeSeconds,
    required this.isRunning,
    required this.practiceImage,
    required this.onTimerPressed,
    required this.activeProject,
    required this.projects,
    required this.openChecklist,
    required this.openProject,
    required this.addProject,
  });

  final int elapsedSeconds;
  final int todayPracticeSeconds;
  final bool isRunning;
  final LibraryItem? practiceImage;
  final VoidCallback onTimerPressed;
  final PracticeProject? activeProject;
  final List<PracticeProject> projects;
  final VoidCallback? openChecklist;
  final ValueChanged<PracticeProject> openProject;
  final VoidCallback? addProject;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          children: [
            Row(
              children: [
                Icon(
                  isRunning
                      ? Icons.pause_circle_outline
                      : Icons.play_circle_outline,
                  color: isRunning
                      ? colorScheme.primary
                      : colorScheme.onSurfaceVariant,
                  size: 20,
                ),
                const SizedBox(width: 6),
                Text('练习计时', style: Theme.of(context).textTheme.titleSmall),
                const Spacer(),
                Text(
                  '今日总计 ${AppDateUtils.formatDuration(todayPracticeSeconds)}',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(flex: 4, child: _buildTimerSection(context)),
                const SizedBox(width: 10),
                Expanded(flex: 6, child: _buildImageSection(context)),
              ],
            ),
            if (openChecklist != null) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  IconButton.outlined(
                    tooltip: '练习清单',
                    icon: const Icon(Icons.checklist),
                    onPressed: openChecklist,
                  ),
                  if (projects.isEmpty)
                    Flexible(
                      child: TextButton.icon(
                        onPressed: addProject,
                        icon: const Icon(Icons.playlist_add),
                        label: const Text('添加已保存项目'),
                      ),
                    ),
                  if (projects.isNotEmpty) ...[
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final visible = projects.length.clamp(1, 3);
                          final width = (constraints.maxWidth / visible - 5)
                              .clamp(44.0, 100.0);
                          return SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final project in projects)
                                  Padding(
                                    padding: const EdgeInsets.only(left: 5),
                                    child: SizedBox(
                                      width: width,
                                      child: _ProjectButton(
                                        project: project,
                                        active: activeProject?.id == project.id,
                                        onPressed: () => openProject(project),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 5),
                    IconButton.outlined(
                      tooltip: '添加已保存项目',
                      icon: const Icon(Icons.add),
                      onPressed: addProject,
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTimerSection(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final over4h = isRunning && elapsedSeconds > 4 * 60 * 60;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            AppDateUtils.formatDuration(elapsedSeconds),
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurface,
              fontFeatures: const [ui.FontFeature.tabularFigures()],
            ),
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          isRunning
              ? (activeProject == null ? '练习进行中' : '${activeProject!.title}进行中')
              : '准备开始练习',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: isRunning
                ? colorScheme.primary
                : colorScheme.onSurfaceVariant,
          ),
        ),
        if (over4h) ...[
          const SizedBox(height: 4),
          Text(
            '计时已超过 4 小时\n请确认是否忘记结束',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: colorScheme.error),
          ),
        ],
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: onTimerPressed,
            icon: Icon(isRunning ? Icons.stop : Icons.play_arrow, size: 17),
            label: Text(
              isRunning ? '结束记录' : '开始练习',
              style: const TextStyle(fontSize: 13),
            ),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(38),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildImageSection(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 160),
          child: AspectRatio(
            aspectRatio: 32 / 30,
            child: _PracticeImageReveal(
              image: practiceImage,
              practiceSeconds: todayPracticeSeconds,
            ),
          ),
        ),
      ),
    );
  }
}

class _ProjectButton extends StatelessWidget {
  const _ProjectButton({
    required this.project,
    required this.active,
    required this.onPressed,
  });

  final PracticeProject project;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final title = project.title.replaceAll(RegExp(r'[\r\n\u2028\u2029]+'), ' ');
    final characters = title.characters.take(8);
    final firstLine = characters.take(4);
    final secondLine = characters.skip(4);
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        minimumSize: const Size(0, 44),
        fixedSize: const Size.fromHeight(44),
        side: active
            ? BorderSide(color: Theme.of(context).colorScheme.primary)
            : null,
      ),
      onPressed: onPressed,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          secondLine.isEmpty ? '$firstLine' : '$firstLine\n$secondLine',
          semanticsLabel: project.title,
          textAlign: TextAlign.center,
          maxLines: 2,
        ),
      ),
    );
  }
}

class _PracticeImageReveal extends StatefulWidget {
  const _PracticeImageReveal({
    required this.image,
    required this.practiceSeconds,
  });

  static const defaultAsset = 'assets/images/default_lotus_ink.png';

  final LibraryItem? image;
  final int practiceSeconds;

  @override
  State<_PracticeImageReveal> createState() => _PracticeImageRevealState();
}

class _PracticeImageRevealState extends State<_PracticeImageReveal> {
  final _documentService = DocumentLibraryService();
  Future<Uint8List>? _imageBytesFuture;

  @override
  void initState() {
    super.initState();
    _loadImage();
  }

  @override
  void didUpdateWidget(covariant _PracticeImageReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image?.uri != widget.image?.uri) {
      _loadImage();
    }
  }

  void _loadImage() {
    final image = widget.image;
    _imageBytesFuture = image == null
        ? null
        : _documentService.loadImageBytes(image);
  }

  @override
  Widget build(BuildContext context) {
    final progress = (widget.practiceSeconds / (2 * 60 * 60))
        .clamp(0.0, 1.0)
        .toDouble();
    final eased = Curves.easeOutCubic.transform(progress);
    final revealProfile = context.watch<ThemeController>().imageRevealProfile;
    final imageOpacity =
        revealProfile.minOpacity + eased * (1.0 - revealProfile.minOpacity);
    final blurSigma = revealProfile.maxBlur * (1.0 - eased);
    final fogOpacity = revealProfile.maxFogOpacity * (1.0 - eased);
    final colorScheme = Theme.of(context).colorScheme;

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(decoration: BoxDecoration(color: colorScheme.surface)),
          Opacity(
            opacity: imageOpacity,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(
                sigmaX: blurSigma,
                sigmaY: blurSigma,
              ),
              child: _buildImage(),
            ),
          ),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colorScheme.surface.withValues(alpha: fogOpacity),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildImage() {
    final future = _imageBytesFuture;
    if (future == null) {
      return Image.asset(_PracticeImageReveal.defaultAsset, fit: BoxFit.cover);
    }

    return FutureBuilder<Uint8List>(
      future: future,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (snapshot.connectionState == ConnectionState.done &&
            bytes != null &&
            bytes.isNotEmpty) {
          return Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true);
        }

        return Image.asset(
          _PracticeImageReveal.defaultAsset,
          fit: BoxFit.cover,
        );
      },
    );
  }
}

class _DailyReadCard extends StatelessWidget {
  const _DailyReadCard({
    required this.text,
    required this.fontSize,
    required this.onEdit,
    required this.onDecreaseFont,
    required this.onIncreaseFont,
  });

  final String text;
  final double fontSize;
  final VoidCallback onEdit;
  final VoidCallback onDecreaseFont;
  final VoidCallback onIncreaseFont;

  @override
  Widget build(BuildContext context) {
    final canDecrease = fontSize > PracticeController.dailyReadMinFontSize;
    final canIncrease = fontSize < PracticeController.dailyReadMaxFontSize;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.menu_book_outlined, size: 16),
                const SizedBox(width: 4),
                Text('每日必读', style: Theme.of(context).textTheme.labelLarge),
                const Spacer(),
                _DailyReadHeaderButton(
                  tooltip: '缩小字体',
                  icon: Icons.remove_circle_outline,
                  onPressed: canDecrease ? onDecreaseFont : null,
                ),
                SizedBox(
                  width: 24,
                  child: Text(
                    fontSize.round().toString(),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                _DailyReadHeaderButton(
                  tooltip: '放大字体',
                  icon: Icons.add_circle_outline,
                  onPressed: canIncrease ? onIncreaseFont : null,
                ),
                _DailyReadHeaderButton(
                  tooltip: '编辑每日必读',
                  icon: Icons.edit_outlined,
                  onPressed: onEdit,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Expanded(
              child: SingleChildScrollView(
                child: Text(
                  text.isEmpty ? '点击右上角编辑每日必读。' : text,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontSize: fontSize,
                    height: 1.55,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DailyReadHeaderButton extends StatelessWidget {
  const _DailyReadHeaderButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 32,
      height: 32,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: 17),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 32, height: 32),
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

class _CalendarEntryCard extends StatelessWidget {
  const _CalendarEntryCard({
    required this.streakDays,
    required this.pastDaysFlowers,
    required this.onTap,
  });

  final int streakDays;
  final List<int> pastDaysFlowers;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.calendar_month_outlined,
                    size: 18,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '练习日历',
                        softWrap: false,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '${today.month}.${today.day}',
                        softWrap: false,
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(
                              color: colorScheme.onSurface,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text(
                      _weekday(today.weekday),
                      softWrap: false,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '连续 $streakDays 天',
                        softWrap: false,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: _FlowerTrail(stages: pastDaysFlowers),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _weekday(int wd) {
    const days = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    return days[wd - 1];
  }
}

class _FlowerTrail extends StatelessWidget {
  const _FlowerTrail({required this.stages});

  final List<int> stages;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < stages.length && index < 5; index++) ...[
          if (index > 0) const SizedBox(width: 2),
          Icon(
            stages[index] >= 4
                ? Icons.local_florist
                : stages[index] >= 0
                ? Icons.spa
                : Icons.circle_outlined,
            size: 13,
            color: stages[index] >= 4
                ? colorScheme.primary
                : stages[index] >= 0
                ? colorScheme.tertiary
                : colorScheme.outlineVariant,
          ),
        ],
      ],
    );
  }
}

class _TodaySummaryCard extends StatelessWidget {
  const _TodaySummaryCard({required this.todaySeconds, required this.onTap});

  final int todaySeconds;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.timer_outlined,
                    size: 18,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '今日练习',
                        softWrap: false,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
              const SizedBox(height: 3),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  AppDateUtils.formatDuration(todaySeconds),
                  softWrap: false,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [ui.FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(height: 3),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  todaySeconds > 0 ? '点击补充练习心得' : '今天还没有记录',
                  softWrap: false,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
