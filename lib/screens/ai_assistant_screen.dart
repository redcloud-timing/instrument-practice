import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/practice_ai_controller.dart';
import '../models/practice_ai.dart';
import '../models/practice_log.dart';
import '../models/recording_report.dart';
import '../routes/app_routes.dart';
import '../services/deepseek_service.dart';
import '../utils/app_date_utils.dart';
import 'ai_settings_screen.dart';

typedef AiAttachment = ({String id, String label, Object data});

class AiAssistantScreen extends StatefulWidget {
  const AiAssistantScreen({super.key});

  @override
  State<AiAssistantScreen> createState() => _AiAssistantScreenState();
}

class _AiAssistantScreenState extends State<AiAssistantScreen> {
  final _composer = TextEditingController();
  final _messages = <Map<String, String>>[];
  final _labels = <int, String>{};
  final _attachments = <AiAttachment>[];
  StreamSubscription<String>? _stream;
  var _partial = '';
  var _busy = false;
  Uri? _conversationEndpoint;

  @override
  void dispose() {
    _composer.dispose();
    unawaited(_stream?.cancel());
    super.dispose();
  }

  Future<void> _attach() async {
    final selected = await Navigator.push<List<AiAttachment>>(
      context,
      MaterialPageRoute(
        builder: (_) => AiAttachmentsScreen(initial: _attachments),
      ),
    );
    if (!mounted || selected == null) return;
    setState(
      () => _attachments
        ..clear()
        ..addAll(selected),
    );
  }

  void _send() {
    final question = _composer.text.trim();
    if (_busy || question.isEmpty) return;
    final composing = _composer.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      showAiError(context, const DeepSeekException('请先提交输入法中的文字，再发送。'));
      return;
    }
    final ai = context.read<PracticeAiController>();
    if (!ai.hasKey) {
      Navigator.pushNamed(context, AppRoutes.aiSettings);
      return;
    }
    final attachments = List<AiAttachment>.of(_attachments);
    final content = attachments.isEmpty
        ? question
        : jsonEncode({
            'question': question,
            'selectedReferences': attachments
                .map((item) => {'label': item.label, 'content': item.data})
                .toList(),
          });
    final message = {'role': 'user', 'content': content};
    setState(() {
      if (_conversationEndpoint != ai.settings.endpoint) {
        _messages.clear();
        _labels.clear();
        _conversationEndpoint = ai.settings.endpoint;
      }
      _labels[_messages.length] = [
        question,
        ...attachments.map((item) => item.label),
      ].join('\n');
      _messages.add(message);
      _composer.clear();
      _attachments.clear();
      _busy = true;
      _partial = '';
    });
    _stream = ai
        .chat(List.of(_messages))
        .listen(
          (delta) {
            if (mounted) setState(() => _partial += delta);
          },
          onError: (Object error) {
            if (!mounted) return;
            setState(() {
              _labels.remove(_messages.length - 1);
              _messages.removeLast();
              _composer.text = question;
              _attachments.addAll(attachments);
              _partial = '';
              _busy = false;
            });
            showAiError(context, error);
          },
          onDone: () {
            if (!mounted) return;
            setState(() {
              _messages[_messages.length - 1] = {
                'role': 'user',
                'content': question,
              };
              _messages.add({'role': 'assistant', 'content': _partial});
              _partial = '';
              _busy = false;
            });
          },
          cancelOnError: true,
        );
  }

  Future<void> _draft(PracticePrompt kind) async {
    final request = await Navigator.pushNamed<String>(
      context,
      AppRoutes.textEdit,
      arguments: TextEditRouteArguments(
        title: '请 AI 修改${kind.label}提示词',
        initialText: _composer.text,
        hintText: '例如：遇到“长银”时结合上下文改成“长音”。',
      ),
    );
    if (!mounted || request == null || request.trim().isEmpty) return;
    final ai = context.read<PracticeAiController>();
    if (!ai.hasKey) {
      await Navigator.pushNamed(context, AppRoutes.aiSettings);
      if (!mounted || !ai.hasKey) return;
    }
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _PromptDraftScreen(kind: kind, request: request),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = _messages.length + (_busy ? 1 : 0);
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI'),
        actions: [
          PopupMenuButton<({PracticePrompt kind, bool draft})>(
            tooltip: '提示词',
            icon: const Icon(Icons.tune_outlined),
            onSelected: (item) => item.draft
                ? _draft(item.kind)
                : openAiPrompt(context, item.kind),
            itemBuilder: (_) => [
              for (final kind in PracticePrompt.values)
                PopupMenuItem(
                  value: (kind: kind, draft: false),
                  child: Text('查看${kind.label}提示词'),
                ),
              for (final kind in PracticePrompt.values)
                PopupMenuItem(
                  value: (kind: kind, draft: true),
                  child: Text('让 AI 修改${kind.label}提示词'),
                ),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'AI 设置',
            onPressed: () => Navigator.pushNamed(context, AppRoutes.aiSettings),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: total == 0
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          '可以直接提问，也可以附上笔记或录音报告。',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    )
                  : ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      itemCount: total,
                      itemBuilder: (context, i) {
                        final index = total - 1 - i;
                        final streaming = index == _messages.length;
                        final user =
                            !streaming && _messages[index]['role'] == 'user';
                        final text = streaming
                            ? (_partial.isEmpty ? '正在回答…' : _partial)
                            : _labels[index] ?? _messages[index]['content']!;
                        return Align(
                          alignment: user
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: SelectableText(text),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (_attachments.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final item in _attachments)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: InputChip(
                            label: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 180),
                              child: Text(
                                item.label,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            onDeleted: () =>
                                setState(() => _attachments.remove(item)),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 4, 8, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(
                    onPressed: _busy ? null : _attach,
                    icon: const Icon(Icons.attach_file),
                    tooltip: '选择本次发送的资料',
                  ),
                  Expanded(
                    child: TextField(
                      controller: _composer,
                      readOnly: _busy,
                      minLines: 1,
                      maxLines: 4,
                      decoration: const InputDecoration(hintText: '问问 AI'),
                    ),
                  ),
                  IconButton(
                    onPressed: _busy ? null : _send,
                    icon: const Icon(Icons.send_outlined),
                    tooltip: '发送',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AiAttachmentsScreen extends StatefulWidget {
  const AiAttachmentsScreen({super.key, this.initial = const []});
  final List<AiAttachment> initial;

  @override
  State<AiAttachmentsScreen> createState() => _AiAttachmentsScreenState();
}

class _AiAttachmentsScreenState extends State<AiAttachmentsScreen> {
  late final _ai = context.read<PracticeAiController>();
  late final Future<List<PracticeLog>> _notes = _ai.database.getAllLogs();
  late final Future<List<RecordingReportSummary>> _reports = _ai.reports.list();
  var _loading = false;
  late final _selected = {
    for (final attachment in widget.initial) attachment.id: attachment,
  };

  void _toggle(AiAttachment attachment) => setState(() {
    if (_selected.remove(attachment.id) == null) {
      _selected[attachment.id] = attachment;
    }
  });

  Future<void> _organized(PracticeLog log) async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final review = await _ai.readReview(DateTime.parse(log.practiceDate));
      if (!mounted) return;
      if (review == null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('这篇笔记还没有 AI 整理稿。')));
        return;
      }
      _toggle((
        id: '${log.practiceDate}-ai',
        label: '${log.practiceDate} 整理稿',
        data: review.note,
      ));
    } catch (error) {
      if (mounted) showAiError(context, error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _attachReport(RecordingReportSummary item) async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final report = await _ai.reports.read(item.id);
      if (!mounted) return;
      if (report == null) throw StateError('report removed');
      final date = AppDateUtils.dateKey(
        DateTime.fromMillisecondsSinceEpoch(item.recordedAtMs),
      );
      _toggle((
        id: 'report-${item.id}',
        label: '$date ${item.title.isEmpty ? '录音报告' : item.title}',
        data: PracticeAiController.reportForAi(report),
      ));
    } catch (error) {
      if (mounted) showAiError(context, error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('选择资料'),
        actions: [
          TextButton(
            onPressed: _loading
                ? null
                : () => Navigator.pop(context, _selected.values.toList()),
            child: Text('完成（${_selected.length}）'),
          ),
        ],
        bottom: const TabBar(
          tabs: [
            Tab(text: '笔记'),
            Tab(text: '录音报告'),
          ],
        ),
      ),
      body: TabBarView(
        children: [
          FutureBuilder(
            future: _notes,
            builder: (context, snapshot) {
              if (snapshot.hasError) return const Center(child: Text('无法读取笔记'));
              final logs = snapshot.data
                  ?.where((log) => log.note.trim().isNotEmpty)
                  .toList();
              if (logs == null) {
                return const Center(child: CircularProgressIndicator());
              }
              if (logs.isEmpty) return const Center(child: Text('暂无笔记'));
              return ListView.builder(
                itemCount: logs.length,
                itemBuilder: (context, i) {
                  final log = logs[i];
                  return ExpansionTile(
                    title: Text(log.practiceDate),
                    subtitle: Text(
                      log.note.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    children: [
                      Wrap(
                        spacing: 8,
                        children: [
                          FilterChip(
                            selected: _selected.containsKey(
                              '${log.practiceDate}-raw',
                            ),
                            onSelected: _loading
                                ? null
                                : (_) => _toggle((
                                    id: '${log.practiceDate}-raw',
                                    label: '${log.practiceDate} 原文',
                                    data: log.note,
                                  )),
                            label: const Text('原文'),
                          ),
                          FilterChip(
                            selected: _selected.containsKey(
                              '${log.practiceDate}-ai',
                            ),
                            onSelected: _loading
                                ? null
                                : (value) {
                                    if (value) {
                                      _organized(log);
                                    } else {
                                      setState(
                                        () => _selected.remove(
                                          '${log.practiceDate}-ai',
                                        ),
                                      );
                                    }
                                  },
                            label: const Text('整理稿'),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              );
            },
          ),
          FutureBuilder(
            future: _reports,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Center(child: Text('无法读取录音报告'));
              }
              final reports = snapshot.data;
              if (reports == null) {
                return const Center(child: CircularProgressIndicator());
              }
              if (reports.isEmpty) return const Center(child: Text('暂无录音报告'));
              return ListView.builder(
                itemCount: reports.length,
                itemBuilder: (context, i) {
                  final report = reports[i];
                  final date = DateTime.fromMillisecondsSinceEpoch(
                    report.recordedAtMs,
                  ).toString().substring(0, 16);
                  final id = 'report-${report.id}';
                  return CheckboxListTile(
                    title: Text(report.title.isEmpty ? '录音报告' : report.title),
                    subtitle: Text(date),
                    value: _selected.containsKey(id),
                    onChanged: _loading
                        ? null
                        : (value) {
                            if (value == true) {
                              _attachReport(report);
                            } else {
                              setState(() => _selected.remove(id));
                            }
                          },
                  );
                },
              );
            },
          ),
        ],
      ),
    ),
  );
}

class _PromptDraftScreen extends StatefulWidget {
  const _PromptDraftScreen({required this.kind, required this.request});
  final PracticePrompt kind;
  final String request;

  @override
  State<_PromptDraftScreen> createState() => _PromptDraftScreenState();
}

class _PromptDraftScreenState extends State<_PromptDraftScreen> {
  late final _ai = context.read<PracticeAiController>();
  late final _original = _ai.settings.prompt(widget.kind);
  late final _draft = _ai.proposePrompt(widget.kind, _original, widget.request);
  var _busy = false;
  String? _example;

  Future<void> _test(String draft) async {
    final notes = await _ai.database.getAllLogs();
    if (!mounted) return;
    final existing = notes.where((item) => item.note.trim().isNotEmpty);
    final sample = await Navigator.pushNamed<String>(
      context,
      AppRoutes.textEdit,
      arguments: TextEditRouteArguments(
        title: '试跑提示词',
        initialText: existing.firstOrNull?.note ?? '',
        hintText: '粘贴或输入要试跑的口述原文',
        saveLabel: '试跑',
      ),
    );
    if (!mounted || sample == null || sample.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      final result = await _ai.tryPrompt(widget.kind, draft, sample);
      if (mounted) setState(() => _example = result);
    } catch (error) {
      if (mounted) showAiError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply(String draft) async {
    setState(() => _busy = true);
    try {
      await _ai.savePrompt(widget.kind, draft, expected: _original);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) showAiError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('${widget.kind.label}提示词草稿')),
    body: FutureBuilder(
      future: _draft,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Text('无法生成提示词草稿。${snapshot.error}'),
          );
        }
        final draft = snapshot.data;
        if (draft == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ExpansionTile(
              title: const Text('当前提示词'),
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: SelectableText(_original),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text('AI 建议'),
            const SizedBox(height: 8),
            SelectableText(draft),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: _busy ? null : () => _test(draft),
                  child: const Text('试跑'),
                ),
                FilledButton(
                  onPressed: _busy ? null : () => _apply(draft),
                  child: const Text('应用提示词'),
                ),
              ],
            ),
            if (_example case final example?) ...[
              const Divider(),
              const Text('试跑结果'),
              SelectableText(example),
            ],
          ],
        );
      },
    ),
  );
}
