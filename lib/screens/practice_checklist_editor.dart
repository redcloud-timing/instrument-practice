import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/pitch_trace_controller.dart';
import '../controllers/practice_ai_controller.dart';
import '../controllers/practice_controller.dart';
import '../models/practice_ai.dart';
import '../routes/app_routes.dart';
import '../services/deepseek_service.dart';
import 'ai_assistant_screen.dart';
import 'ai_settings_screen.dart';

Future<String?> _checklistName(BuildContext context, String initial) =>
    Navigator.pushNamed<String>(
      context,
      AppRoutes.textEdit,
      arguments: TextEditRouteArguments(
        title: '清单名称',
        initialText: initial,
        hintText: '例如：每日基本功',
        singleLine: true,
        selectAllOnOpen: true,
      ),
    );

Future<void> createChecklist(
  BuildContext context, {
  List<PracticeProject> items = const [],
  String suggestedTitle = '',
}) async {
  final title = (await _checklistName(context, suggestedTitle))?.trim();
  if (!context.mounted || title == null || title.isEmpty) return;
  final ai = context.read<PracticeAiController>();
  final checklist = PracticeChecklist(
    id: 'checklist-${DateTime.now().microsecondsSinceEpoch}',
    title: title,
    items: items,
  );
  try {
    if (title.length > 60) throw const DeepSeekException('清单名称最多 60 个字。');
    await ai.saveChecklist(checklist);
    if (context.mounted) await _openChecklist(context, checklist.id);
  } catch (error) {
    if (context.mounted) showAiError(context, error);
  }
}

Future<void> _openChecklist(BuildContext context, String id) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => _SavedChecklistDetail(id: id)),
    );

Future<void> chooseSavedChecklist(BuildContext context, DateTime date) async {
  final selected = await Navigator.push<PracticeChecklist>(
    context,
    MaterialPageRoute(builder: (_) => const _ChecklistPicker()),
  );
  if (selected == null || !context.mounted) return;
  try {
    await context.read<PracticeAiController>().addChecklist(date, selected);
  } catch (error) {
    if (context.mounted) showAiError(context, error);
  }
}

class _ChecklistPicker extends StatelessWidget {
  const _ChecklistPicker();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('加入已保存清单')),
    body: const SavedChecklistsScreen(selecting: true),
  );
}

class SavedChecklistsScreen extends StatefulWidget {
  const SavedChecklistsScreen({super.key, this.selecting = false});
  final bool selecting;

  @override
  State<SavedChecklistsScreen> createState() => _SavedChecklistsScreenState();
}

class _SavedChecklistsScreenState extends State<SavedChecklistsScreen> {
  late final _loading = context.read<PracticeAiController>().loadChecklists();

  @override
  Widget build(BuildContext context) {
    final saved = context.watch<PracticeAiController>().checklists;
    return FutureBuilder(
      future: _loading,
      builder: (context, snapshot) {
        if (snapshot.hasError) return const Center(child: Text('无法读取已保存清单'));
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (!widget.selecting)
              ListTile(
                leading: const Icon(Icons.add),
                title: const Text('新建可复用清单'),
                onTap: () => createChecklist(context),
              ),
            if (saved.isEmpty) const ListTile(title: Text('暂无已保存的清单')),
            for (final checklist in saved)
              ListTile(
                leading: const Icon(Icons.checklist),
                title: Text(checklist.title),
                subtitle: Text(
                  checklist.items.isEmpty
                      ? '暂无项目'
                      : checklist.items.map((item) => item.title).join('、'),
                ),
                trailing: Icon(
                  widget.selecting ? Icons.add : Icons.chevron_right,
                ),
                enabled: !widget.selecting || checklist.items.isNotEmpty,
                onTap: () {
                  if (widget.selecting) {
                    Navigator.pop(context, checklist);
                  } else {
                    _openChecklist(context, checklist.id);
                  }
                },
              ),
            if (widget.selecting)
              ListTile(
                leading: const Icon(Icons.folder_open_outlined),
                title: const Text('管理已保存清单'),
                onTap: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: const Text('已保存清单')),
                      body: const SavedChecklistsScreen(),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

String _projectSummary(PracticeProject item) => [
  if (item.minutes case final minutes?) '$minutes 分钟',
  if (item.optional) '可选',
  if (item.focus.isNotEmpty) item.focus,
  if (item.reportIds.isNotEmpty) '${item.reportIds.length} 份关联报告',
].join(' · ');

class _SavedChecklistDetail extends StatelessWidget {
  const _SavedChecklistDetail({required this.id});
  final String id;

  @override
  Widget build(BuildContext context) {
    final ai = context.watch<PracticeAiController>();
    final checklist = ai.checklists.where((item) => item.id == id).first;
    Future<void> save({String? title, List<PracticeProject>? items}) =>
        ai.saveChecklist(
          PracticeChecklist(
            id: id,
            title: title ?? checklist.title,
            items: items ?? checklist.items,
          ),
          expected: checklist,
        );
    void edit([PracticeProject? project]) => editPracticeProject(
      context,
      project: project,
      onSave: (updated) => save(
        items: [
          for (final item in checklist.items)
            if (item.id == project?.id) updated else item,
          if (project == null) updated,
        ],
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(checklist.title),
        actions: [
          IconButton(
            tooltip: '重命名',
            icon: const Icon(Icons.drive_file_rename_outline),
            onPressed: () async {
              final title = (await _checklistName(
                context,
                checklist.title,
              ))?.trim();
              if (title == null || title.isEmpty || !context.mounted) return;
              try {
                if (title.length > 60) {
                  throw const DeepSeekException('清单名称最多 60 个字。');
                }
                await save(title: title);
              } catch (error) {
                if (context.mounted) showAiError(context, error);
              }
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () =>
                  editChecklistWithAi(context, checklist: checklist),
              icon: const Icon(Icons.auto_awesome_outlined),
              label: const Text('让 AI 编辑'),
            ),
          ),
          for (final item in checklist.items)
            ListTile(
              title: Text(item.title),
              subtitle: Text(_projectSummary(item)),
              onTap: () => edit(item),
              trailing: IconButton(
                tooltip: '移除此项目',
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: () async {
                  try {
                    await save(
                      items: checklist.items
                          .where((project) => project.id != item.id)
                          .toList(),
                    );
                  } catch (error) {
                    if (context.mounted) showAiError(context, error);
                  }
                },
              ),
            ),
          if (checklist.items.length < PracticeProject.maxItems)
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('添加项目'),
              onTap: edit,
            ),
        ],
      ),
    );
  }
}

Future<void> editChecklistWithAi(
  BuildContext context, {
  required PracticeChecklist checklist,
  DateTime? date,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) => _AiChecklistEditor(checklist: checklist, date: date),
  ),
);

class _AiChecklistEditor extends StatefulWidget {
  const _AiChecklistEditor({required this.checklist, this.date});
  final PracticeChecklist checklist;
  final DateTime? date;

  @override
  State<_AiChecklistEditor> createState() => _AiChecklistEditorState();
}

class _AiChecklistEditorState extends State<_AiChecklistEditor> {
  final _request = TextEditingController();
  List<AiAttachment> _references = [];
  PracticeChecklist? _draft;
  var _busy = false;

  @override
  void dispose() {
    _request.dispose();
    super.dispose();
  }

  Future<void> _select() async {
    final selected = await Navigator.push<List<AiAttachment>>(
      context,
      MaterialPageRoute(
        builder: (_) => AiAttachmentsScreen(initial: _references),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _references = selected;
      _draft = null;
    });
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
    setState(() {
      _busy = true;
      _draft = null;
    });
    try {
      final draft = await ai.proposeChecklistEdit(
        widget.checklist,
        request,
        date: widget.date,
        references: [
          for (final ref in _references)
            {'label': ref.label, 'content': ref.data},
        ],
        selectedReports: {
          for (final ref in _references)
            if (ref.data case {'reportId': final int id}) id,
        },
      );
      if (mounted) setState(() => _draft = draft);
    } catch (error) {
      if (mounted) showAiError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply(PracticeChecklist draft) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ai = context.read<PracticeAiController>();
      final date = widget.date;
      if (date == null) {
        await ai.saveChecklist(draft, expected: widget.checklist);
      } else {
        final active = context.read<PracticeController?>()?.activeProject?.id;
        final recording = context
            .read<PitchTraceController?>()
            ?.recordingProjectId;
        final removed = widget.checklist.items
            .map((item) => item.id)
            .toSet()
            .difference(draft.items.map((item) => item.id).toSet());
        if (removed.contains(active) || removed.contains(recording)) {
          throw const DeepSeekException('请先结束被移除项目的计时或录音。');
        }
        await ai.applyPlanEdit(date, widget.checklist.items, draft.items);
      }
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) showAiError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final draft = _draft;
    return Scaffold(
      appBar: AppBar(title: const Text('让 AI 编辑清单')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            widget.checklist.title,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _request,
            readOnly: _busy,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(
              labelText: '修改要求',
              hintText: '例如：把长音改为 15 分钟，再增加一项音阶练习。',
            ),
            onChanged: (_) {
              if (_draft != null) setState(() => _draft = null);
            },
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton(
                onPressed: _busy ? null : _select,
                child: Text('选择资料（${_references.length}）'),
              ),
              FilledButton(
                onPressed: _busy ? null : _generate,
                child: const Text('生成草稿'),
              ),
            ],
          ),
          if (_references.isNotEmpty)
            Text(_references.map((ref) => ref.label).join('、')),
          if (_busy) const LinearProgressIndicator(),
          if (draft != null) ...[
            const Divider(),
            Text(
              '编辑后 · ${draft.title}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (draft.items.isEmpty) const ListTile(title: Text('草稿会清空当前清单项目')),
            for (final item in draft.items)
              ListTile(
                title: Text(item.title),
                subtitle: Text(_projectSummary(item)),
              ),
            for (final item in widget.checklist.items.where(
              (item) => !draft.items.any((updated) => item.id == updated.id),
            ))
              ListTile(
                leading: const Icon(Icons.remove_circle_outline),
                title: Text('移除 ${item.title}'),
              ),
            FilledButton(
              onPressed: _busy ? null : () => _apply(draft),
              child: const Text('应用草稿'),
            ),
          ],
        ],
      ),
    );
  }
}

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
  late final _title = TextEditingController(text: widget.project?.title);
  late final _focus = TextEditingController(text: widget.project?.focus);
  late final _minutes = TextEditingController(
    text: widget.project?.minutes?.toString(),
  );
  late var _optional = widget.project?.optional ?? false;
  var _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _focus.dispose();
    _minutes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.onSave(
        PracticeProject(
          id:
              widget.project?.id ??
              'manual-${DateTime.now().microsecondsSinceEpoch}',
          title: _title.text.trim(),
          focus: _focus.text.trim(),
          minutes: int.tryParse(_minutes.text.trim()),
          optional: _optional,
          manual: true,
          reportIds: widget.project?.reportIds ?? const [],
        ),
      );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) showAiError(context, error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.project == null ? '添加练习项目' : '编辑练习项目')),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextFormField(
            controller: _title,
            maxLength: 60,
            decoration: const InputDecoration(labelText: '项目名称'),
            validator: (value) =>
                value == null || value.trim().isEmpty ? '请输入项目名称' : null,
          ),
          TextFormField(
            controller: _minutes,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: '计划分钟数（可选）'),
            validator: (value) {
              if (value == null || value.trim().isEmpty) return null;
              final minutes = int.tryParse(value.trim());
              return minutes == null || minutes < 1 || minutes > 1440
                  ? '请输入 1–1440 之间的整数'
                  : null;
            },
          ),
          const SizedBox(height: 10),
          TextFormField(
            controller: _focus,
            minLines: 3,
            maxLines: 8,
            decoration: const InputDecoration(labelText: '练习重点（可选）'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('可选练习'),
            value: _optional,
            onChanged: (value) => setState(() => _optional = value),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: const Text('保存项目'),
          ),
        ],
      ),
    ),
  );
}
