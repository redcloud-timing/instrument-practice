import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../controllers/pitch_trace_controller.dart';
import '../../models/pitch_trace_recording.dart';
import '../../routes/app_routes.dart';
import '../../services/pitch_trace_service.dart';
import 'recording_report_screen.dart';

enum _RecordingAction { report, share, saveAs, rename, note, delete }

class RecordingsListSheet extends StatefulWidget {
  const RecordingsListSheet({super.key});
  @override
  State<RecordingsListSheet> createState() => _RecordingsListSheetState();
}

class _RecordingsListSheetState extends State<RecordingsListSheet> {
  final _selectedPaths = <String>{};
  bool _selecting = false;
  bool _deleting = false;

  @override
  void initState() {
    super.initState();
    context.read<PitchTraceController>().loadRecordings();
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<PitchTraceController>();
    final recordings = controller.recordings;

    return DraggableScrollableSheet(
      initialChildSize: 0.55,
      minChildSize: 0.3,
      maxChildSize: 0.85,
      expand: false,
      builder: (context, scrollController) {
        final hasReports = controller.reports != null;
        return ListView.builder(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          itemCount: 2 + (recordings.isEmpty ? 1 : recordings.length),
          itemBuilder: (context, index) {
            if (index == 0) {
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  _selecting ? '已选 ${_selectedPaths.length} 条' : '录音记录',
                ),
                trailing: _selecting
                    ? TextButton(
                        onPressed: _deleting
                            ? null
                            : () => _setSelecting(false),
                        child: const Text('取消'),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (recordings.isNotEmpty)
                            TextButton(
                              onPressed: _deleting
                                  ? null
                                  : () => _setSelecting(true),
                              child: const Text('多选'),
                            ),
                          if (hasReports)
                            TextButton(
                              onPressed: _deleting
                                  ? null
                                  : () => Navigator.pushNamed(
                                      context,
                                      AppRoutes.recordingReports,
                                    ),
                              child: const Text('练习报告'),
                            ),
                        ],
                      ),
              );
            }
            if (index == 1) {
              if (_selecting) {
                final allSelected =
                    recordings.isNotEmpty &&
                    recordings.every(
                      (recording) => _selectedPaths.contains(recording.path),
                    );
                return Row(
                  children: [
                    TextButton(
                      onPressed: _deleting || recordings.isEmpty
                          ? null
                          : () => setState(() {
                              _selectedPaths.clear();
                              if (!allSelected) {
                                _selectedPaths.addAll(
                                  recordings.map((recording) => recording.path),
                                );
                              }
                            }),
                      child: Text(allSelected ? '取消全选' : '全选'),
                    ),
                    const Spacer(),
                    FilledButton(
                      onPressed: _deleting || _selectedPaths.isEmpty
                          ? null
                          : () => _deleteRecordings(_selectedPaths.toList()),
                      child: Text(_deleting ? '正在删除…' : '删除所选'),
                    ),
                  ],
                );
              }
              final importing = controller.isImportingRecording;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: importing
                    ? const SizedBox.square(
                        dimension: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.audio_file_outlined),
                title: Text(importing ? '正在导入录音…' : '导入录音'),
                enabled:
                    !_deleting &&
                    !importing &&
                    !controller.isBusy &&
                    !controller.isRunning,
                onTap: _importRecording,
              );
            }
            if (recordings.isEmpty) {
              return const ListTile(title: Text('暂无录音'));
            }
            final rec = recordings[index - 2];
            final isPlaying =
                controller.isPlaying && controller.playingPath == rec.path;
            final date = DateTime.fromMillisecondsSinceEpoch(rec.lastModified);
            final dateStr =
                '${date.year}-${date.month.toString().padLeft(2, '0')}-'
                '${date.day.toString().padLeft(2, '0')} '
                '${date.hour.toString().padLeft(2, '0')}:'
                '${date.minute.toString().padLeft(2, '0')}';
            final durStr = _fmtDuration(rec.durationSeconds);
            final title = rec.title.trim().isEmpty ? dateStr : rec.title.trim();
            final baseSubtitle = rec.title.trim().isEmpty
                ? durStr
                : '$dateStr · $durStr';
            final note = rec.note.trim();

            return ListTile(
              contentPadding: EdgeInsets.zero,
              enabled: !_deleting,
              selected: _selecting && _selectedPaths.contains(rec.path),
              onTap: _selecting ? () => _toggleSelected(rec.path) : null,
              leading: _selecting
                  ? Checkbox(
                      value: _selectedPaths.contains(rec.path),
                      onChanged: _deleting
                          ? null
                          : (_) => _toggleSelected(rec.path),
                      semanticLabel: title,
                    )
                  : Icon(
                      isPlaying ? Icons.volume_up : Icons.mic,
                      color: isPlaying
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(
                              context,
                            ).colorScheme.error.withValues(alpha: 0.7),
                      size: 22,
                    ),
              title: Text(
                title,
                style: Theme.of(context).textTheme.bodyMedium,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                note.isEmpty ? baseSubtitle : '$baseSubtitle\n$note',
                style: Theme.of(context).textTheme.bodySmall,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: _selecting
                  ? null
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          onPressed: () {
                            if (isPlaying) {
                              controller.stopPlayback();
                            } else {
                              controller.playRecording(rec.path);
                            }
                          },
                          icon: Icon(
                            isPlaying ? Icons.stop : Icons.play_arrow,
                            size: 20,
                          ),
                          style: IconButton.styleFrom(
                            minimumSize: const Size(36, 36),
                            padding: EdgeInsets.zero,
                          ),
                        ),
                        PopupMenuButton<_RecordingAction>(
                          tooltip: '更多操作',
                          icon: const Icon(Icons.more_vert, size: 20),
                          onSelected: (action) {
                            switch (action) {
                              case _RecordingAction.report:
                                Navigator.pushNamed(
                                  context,
                                  AppRoutes.recordingReport,
                                  arguments: RecordingReportSource.audio(
                                    rec.path,
                                  ),
                                );
                                break;
                              case _RecordingAction.share:
                                _exportRecording(rec.path, title, share: true);
                                break;
                              case _RecordingAction.saveAs:
                                _exportRecording(rec.path, title, share: false);
                                break;
                              case _RecordingAction.rename:
                                _renameRecording(context, rec);
                                break;
                              case _RecordingAction.note:
                                _editRecordingNote(context, rec);
                                break;
                              case _RecordingAction.delete:
                                _deleteRecordings([rec.path]);
                                break;
                            }
                          },
                          itemBuilder: (context) => [
                            if (hasReports)
                              const PopupMenuItem(
                                value: _RecordingAction.report,
                                child: ListTile(
                                  leading: Icon(Icons.assessment_outlined),
                                  title: Text('查看报告'),
                                  contentPadding: EdgeInsets.zero,
                                ),
                              ),
                            const PopupMenuItem(
                              value: _RecordingAction.share,
                              child: ListTile(
                                leading: Icon(Icons.share_outlined),
                                title: Text('分享'),
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                            const PopupMenuItem(
                              value: _RecordingAction.saveAs,
                              child: ListTile(
                                leading: Icon(Icons.save_alt),
                                title: Text('另存为'),
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                            const PopupMenuItem(
                              value: _RecordingAction.rename,
                              child: ListTile(
                                leading: Icon(Icons.drive_file_rename_outline),
                                title: Text('重命名'),
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                            const PopupMenuItem(
                              value: _RecordingAction.note,
                              child: ListTile(
                                leading: Icon(Icons.sticky_note_2_outlined),
                                title: Text('备注'),
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                            const PopupMenuItem(
                              value: _RecordingAction.delete,
                              child: ListTile(
                                leading: Icon(Icons.delete_outline),
                                title: Text('删除'),
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
            );
          },
        );
      },
    );
  }

  Future<void> _importRecording() async {
    final controller = context.read<PitchTraceController>();
    try {
      final path = await controller.importRecording();
      if (path != null && mounted && controller.reports != null) {
        await Navigator.pushNamed(
          context,
          AppRoutes.recordingReport,
          arguments: RecordingReportSource.audio(path),
        );
      }
    } on PitchTraceException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  Future<void> _exportRecording(
    String path,
    String name, {
    required bool share,
  }) async {
    final controller = context.read<PitchTraceController>();
    try {
      if (share) {
        await controller.shareRecording(path, name);
      } else if (await controller.saveRecordingAs(path, name) && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('录音已另存')));
      }
    } on PitchTraceException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  void _setSelecting(bool selecting) {
    setState(() {
      _selecting = selecting;
      _selectedPaths.clear();
    });
  }

  void _toggleSelected(String path) {
    setState(() {
      if (!_selectedPaths.remove(path)) _selectedPaths.add(path);
    });
  }

  Future<void> _deleteRecordings(List<String> paths) async {
    if (_deleting || paths.isEmpty) return;
    final controller = context.read<PitchTraceController>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(paths.length == 1 ? '删除录音？' : '删除这 ${paths.length} 条录音？'),
        content: Text(
          controller.reports == null
              ? '删除后无法回听。'
              : '练习报告和轨迹会保留在「练习报告」里。删除后无法回听。',
        ),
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
    setState(() => _deleting = true);
    var deleted = 0;
    for (final path in paths) {
      try {
        await controller.deleteRecording(path);
        if (controller.recordings.any((recording) => recording.path == path)) {
          continue;
        }
        deleted++;
        if (mounted) setState(() => _selectedPaths.remove(path));
      } catch (_) {
        // Keep the unsuccessful recording selected so it can be retried.
      }
    }
    if (!mounted) return;
    final failed = paths.length - deleted;
    setState(() {
      _deleting = false;
      if (failed == 0) _selecting = false;
    });
    final message = failed == paths.length
        ? '删除未完成，请稍后重试。'
        : failed > 0
        ? '已删除 $deleted 条，$failed 条删除失败。'
        : paths.length == 1
        ? (controller.reports == null ? '录音已删除' : '录音已删除，报告已保留')
        : '已删除 $deleted 条录音${controller.reports == null ? '' : '，报告已保留'}';
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _renameRecording(
    BuildContext context,
    PitchTraceRecording recording,
  ) async {
    final controller = context.read<PitchTraceController>();
    final initialTitle = recording.title.trim().isEmpty
        ? recording.name.replaceAll('.wav', '')
        : recording.title;
    final result = await Navigator.pushNamed<String>(
      context,
      AppRoutes.textEdit,
      arguments: TextEditRouteArguments(
        title: '重命名录音',
        initialText: initialTitle,
        hintText: '输入录音名称',
        selectAllOnOpen: true,
        singleLine: true,
      ),
    );

    if (result == null || !mounted || !context.mounted) return;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    if (!mounted || !context.mounted) return;

    if (result.trim().isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('录音名称不能为空。')));
      return;
    }

    await controller.renameRecording(recording.path, result);
  }

  Future<void> _editRecordingNote(
    BuildContext context,
    PitchTraceRecording recording,
  ) async {
    final controller = context.read<PitchTraceController>();
    final result = await Navigator.pushNamed<String>(
      context,
      AppRoutes.textEdit,
      arguments: TextEditRouteArguments(
        title: '录音备注',
        initialText: recording.note,
        hintText: '写下音高变化、气息、尾音或老师提醒',
      ),
    );

    if (result == null || !mounted || !context.mounted) return;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    if (!mounted || !context.mounted) return;
    await controller.saveRecordingNote(recording.path, result);
  }

  String _fmtDuration(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return m > 0 ? '$m 分 $s 秒' : '$s 秒';
  }
}

class RecordingPlaybackBar extends StatelessWidget {
  const RecordingPlaybackBar({
    super.key,
    required this.name,
    required this.isPaused,
    required this.positionMs,
    required this.totalMs,
    required this.onPause,
    required this.onResume,
    required this.onStop,
    required this.onSeek,
  });

  final String name;
  final bool isPaused;
  final int positionMs;
  final int totalMs;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onStop;
  final ValueChanged<double> onSeek;

  @override
  Widget build(BuildContext context) {
    final posSec = positionMs ~/ 1000;
    final totalSec = totalMs ~/ 1000;
    final posStr =
        '${posSec ~/ 60}:${(posSec % 60).toString().padLeft(2, '0')}';
    final totalStr = totalMs > 0
        ? '${totalSec ~/ 60}:${(totalSec % 60).toString().padLeft(2, '0')}'
        : '--:--';
    final sliderMax = totalMs > 0 ? totalMs.toDouble() : 1.0;
    final positionText = Text(
      '$posStr / $totalStr',
      style: TextStyle(
        fontSize: 11,
        color: Theme.of(context).colorScheme.outline,
      ),
    );

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      elevation: 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 240;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          onPressed: isPaused ? onResume : onPause,
                          icon: Icon(
                            isPaused ? Icons.play_arrow : Icons.pause,
                            size: 22,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          style: IconButton.styleFrom(
                            minimumSize: const Size(36, 36),
                            padding: EdgeInsets.zero,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            name,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (!compact) positionText,
                        IconButton(
                          onPressed: onStop,
                          icon: Icon(
                            Icons.stop,
                            size: 20,
                            color: Theme.of(
                              context,
                            ).colorScheme.error.withValues(alpha: 0.7),
                          ),
                          style: IconButton.styleFrom(
                            minimumSize: const Size(36, 36),
                            padding: EdgeInsets.zero,
                          ),
                        ),
                      ],
                    ),
                    if (compact)
                      Align(
                        alignment: Alignment.centerRight,
                        child: positionText,
                      ),
                  ],
                );
              },
            ),
            SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                activeTrackColor: Theme.of(context).colorScheme.primary,
                inactiveTrackColor: Theme.of(
                  context,
                ).colorScheme.outlineVariant.withValues(alpha: 0.5),
                thumbColor: Theme.of(context).colorScheme.primary,
                overlayColor: Theme.of(
                  context,
                ).colorScheme.primary.withValues(alpha: 0.2),
              ),
              child: Slider(
                value: positionMs.toDouble().clamp(0.0, sliderMax),
                max: sliderMax,
                onChanged: totalMs > 0 ? onSeek : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class LatestRecordingChip extends StatelessWidget {
  const LatestRecordingChip({
    super.key,
    required this.name,
    required this.isPlaying,
    required this.playingPath,
    required this.latestPath,
    required this.onPlay,
    required this.onStop,
    required this.onViewAll,
    this.onReport,
  });

  final String name;
  final bool isPlaying;
  final String? playingPath;
  final String latestPath;
  final VoidCallback onPlay;
  final VoidCallback onStop;
  final VoidCallback? onViewAll;
  final VoidCallback? onReport;

  @override
  Widget build(BuildContext context) {
    final isCurrentPlaying = isPlaying && playingPath == latestPath;

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      elevation: 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          children: [
            Icon(
              Icons.mic,
              size: 18,
              color: Theme.of(context).colorScheme.error.withValues(alpha: 0.7),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                name,
                style: const TextStyle(fontSize: 12),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            IconButton(
              onPressed: isCurrentPlaying ? onStop : onPlay,
              icon: Icon(
                isCurrentPlaying ? Icons.stop : Icons.play_arrow,
                size: 20,
              ),
              style: IconButton.styleFrom(
                minimumSize: const Size(36, 36),
                padding: EdgeInsets.zero,
              ),
            ),
            if (onReport != null)
              IconButton(
                onPressed: onReport,
                tooltip: '查看报告',
                icon: const Icon(Icons.assessment_outlined, size: 19),
                style: IconButton.styleFrom(
                  minimumSize: const Size(36, 36),
                  padding: EdgeInsets.zero,
                ),
              ),
            if (onViewAll != null)
              IconButton(
                onPressed: onViewAll,
                icon: const Icon(Icons.list, size: 20),
                style: IconButton.styleFrom(
                  minimumSize: const Size(36, 36),
                  padding: EdgeInsets.zero,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
