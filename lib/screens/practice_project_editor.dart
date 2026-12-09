import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/practice_ai_controller.dart';
import '../models/practice_ai.dart';
import '../models/practice_ai_reference.dart';
import '../routes/app_routes.dart';
import '../utils/app_date_utils.dart';
import 'ai_attachments_screen.dart';
import 'ai_settings_screen.dart';

String projectSummary(PracticeProject project) =>
    '${project.minutes == null ? '未设时长' : '${project.minutes} 分钟'}\n'
    '${project.focus.isEmpty ? '未填写内容' : project.focus}';

Future<DateTime?> choosePracticeDate(BuildContext context) {
  final today = AppDateUtils.dateOnly(DateTime.now());
  return showDatePicker(
    context: context,
    initialDate: today,
    firstDate: DateTime(1900),
    lastDate: DateTime(today.year + 10, 12, 31),
  );
}

Future<void> chooseSavedProject(BuildContext context, DateTime date) async {
  final selected = await Navigator.push<PracticeProject>(
    context,
    MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('选择已保存项目')),
        body: const SavedProjectsScreen(selecting: true),
      ),
    ),
  );
  if (selected != null && context.mounted) {
    await _addSavedProject(context, date, selected);
  }
}

Future<void> _addSavedProject(
  BuildContext context,
  DateTime date,
  PracticeProject project,
) async {
  try {
    await context.read<PracticeAiController>().scheduleSavedProject(
      date,
      project,
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已添加到 ${AppDateUtils.dateKey(date)}')),
      );
    }
  } catch (error) {
    if (context.mounted) showAiError(context, error);
  }
}

class SavedProjectsScreen extends StatefulWidget {
  const SavedProjectsScreen({super.key, this.selecting = false});

  final bool selecting;

  @override
  State<SavedProjectsScreen> createState() => _SavedProjectsScreenState();
}

class _SavedProjectsScreenState extends State<SavedProjectsScreen> {
  late final _ai = context.read<PracticeAiController>();
  late Future<void> _loading = _ai.loadSavedProjects();

  Future<void> _addToDate(PracticeProject project) async {
    final date = await choosePracticeDate(context);
    if (date != null && mounted) await _addSavedProject(context, date, project);
  }

  Future<void> _delete(PracticeProject project) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('删除已保存项目？'),
        content: Text(project.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      await _ai.deleteSavedProject(project.id);
    } catch (error) {
      if (mounted) showAiError(context, error);
    }
  }

  void _edit([PracticeProject? project]) => editPracticeProject(
    context,
    project: project,
    onSave: _ai.saveSavedProject,
  );

  @override
  Widget build(BuildContext context) {
    final projects = context.watch<PracticeAiController>().savedProjects;
    return FutureBuilder(
      future: _loading,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () =>
                  setState(() => _loading = _ai.loadSavedProjects()),
              child: const Text('无法读取已保存项目，点此重试'),
            ),
          );
        }
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('新建练习项目'),
              onTap: _edit,
            ),
            if (projects.isEmpty) const ListTile(title: Text('还没有已保存的项目')),
            for (final project in projects)
              ListTile(
                title: Text(project.title),
                subtitle: Text(
                  projectSummary(project),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: widget.selecting
                    ? () => Navigator.pop(context, project)
                    : () => _edit(project),
                trailing: widget.selecting
                    ? const Icon(Icons.add_circle_outline)
                    : PopupMenuButton<_SavedProjectAction>(
                        tooltip: '项目操作',
                        onSelected: (action) => switch (action) {
                          _SavedProjectAction.schedule => _addToDate(project),
                          _SavedProjectAction.delete => _delete(project),
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: _SavedProjectAction.schedule,
                            child: Text('添加到日期'),
                          ),
                          PopupMenuItem(
                            value: _SavedProjectAction.delete,
                            child: Text('删除已保存项目'),
                          ),
                        ],
                      ),
              ),
          ],
        );
      },
    );
  }
}

enum _SavedProjectAction { schedule, delete }

Future<void> editPracticeProject(
  BuildContext context, {
  PracticeProject? project,
  required Future<void> Function(PracticeProject) onSave,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) => _ProjectEditor(onSave: onSave, project: project),
  ),
);

class _ProjectEditor extends StatefulWidget {
  const _ProjectEditor({required this.onSave, this.project});

  final Future<void> Function(PracticeProject) onSave;
  final PracticeProject? project;

  @override
  State<_ProjectEditor> createState() => _ProjectEditorState();
}

class _ProjectEditorState extends State<_ProjectEditor> {
  final _form = GlobalKey<FormState>();
  late final _id = widget.project?.id ?? PracticeProject.newId('project');
  late final _title = TextEditingController(text: widget.project?.title);
  late final _content = TextEditingController(text: widget.project?.focus);
  late final _minutes = TextEditingController(
    text: widget.project?.minutes?.toString(),
  );
  late var _reportIds = widget.project?.reportIds ?? const <int>[];
  var _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    _minutes.dispose();
    super.dispose();
  }

  PracticeProject _current() => PracticeProject(
    id: _id,
    title: _title.text.trim(),
    focus: _content.text.trim(),
    minutes: int.tryParse(_minutes.text.trim()),
    manual: true,
    reportIds: _reportIds,
  );

  Future<void> _fillWithAi() async {
    final draft = await Navigator.push<PracticeProject>(
      context,
      MaterialPageRoute(builder: (_) => _AiProjectPrompt(current: _current())),
    );
    if (!mounted || draft == null) return;
    _title.text = draft.title;
    _content.text = draft.focus;
    _minutes.text = draft.minutes.toString();
    _reportIds = draft.reportIds;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.onSave(_current());
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) showAiError(context, error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.project == null ? '新建练习项目' : '编辑练习项目')),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextFormField(
            controller: _title,
            readOnly: _saving,
            maxLength: 60,
            decoration: const InputDecoration(labelText: '名字'),
            validator: (value) =>
                value == null || value.trim().isEmpty ? '请输入项目名字' : null,
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _content,
            readOnly: _saving,
            minLines: 3,
            maxLines: 8,
            decoration: const InputDecoration(labelText: '内容'),
            validator: (value) =>
                value == null || value.trim().isEmpty ? '请输入练习内容' : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _minutes,
            readOnly: _saving,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: '时长（分钟）'),
            validator: (value) {
              final minutes = int.tryParse(value?.trim() ?? '');
              return minutes == null || minutes < 1 || minutes > 1440
                  ? '请输入 1–1440 之间的整数'
                  : null;
            },
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: _saving ? null : _save,
                child: const Text('保存项目'),
              ),
              OutlinedButton.icon(
                onPressed: _saving ? null : _fillWithAi,
                icon: const Icon(Icons.auto_awesome_outlined),
                label: const Text('让 AI 填写'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _AiProjectPrompt extends StatefulWidget {
  const _AiProjectPrompt({required this.current});

  final PracticeProject current;

  @override
  State<_AiProjectPrompt> createState() => _AiProjectPromptState();
}

class _AiProjectPromptState extends State<_AiProjectPrompt> {
  final _request = TextEditingController();
  var _references = const AiReferenceSelection();
  var _busy = false;

  @override
  void dispose() {
    _request.dispose();
    super.dispose();
  }

  Future<void> _select() async {
    final selected = await Navigator.push<AiReferenceSelection>(
      context,
      MaterialPageRoute(
        builder: (_) => AiAttachmentsScreen(initial: _references),
      ),
    );
    if (selected != null && mounted) setState(() => _references = selected);
  }

  Future<void> _generate() async {
    final request = _request.text.trim();
    if (_busy || request.isEmpty) return;
    final composing = _request.value.composing;
    if (composing.isValid && !composing.isCollapsed) return;
    final ai = context.read<PracticeAiController>();
    if (!ai.hasKey) {
      await Navigator.pushNamed(context, AppRoutes.aiSettings);
      if (!mounted || !ai.hasKey) return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      final references = await ai.resolveAiReferences(_references.items);
      final project = await ai.draftProject(
        request,
        current: widget.current,
        references: references,
        selectedReports: _references.items
            .map((ref) => ref.reportId)
            .nonNulls
            .toSet(),
      );
      if (mounted) Navigator.pop(context, project);
    } catch (error) {
      if (mounted) showAiError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('让 AI 填写')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _request,
          readOnly: _busy,
          minLines: 3,
          maxLines: 6,
          decoration: const InputDecoration(
            labelText: '想练什么？',
            hintText: '例如：设计一个练习高音收尾的长音项目。',
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            OutlinedButton(
              onPressed: _busy ? null : _select,
              child: Text('选择资料（${_references.items.length}）'),
            ),
            FilledButton(
              onPressed: _busy || _request.text.trim().isEmpty
                  ? null
                  : _generate,
              child: const Text('生成项目'),
            ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
      ],
    ),
  );
}
