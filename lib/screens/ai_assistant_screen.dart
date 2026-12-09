import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/practice_ai_controller.dart';
import '../models/practice_ai_reference.dart';
import '../routes/app_routes.dart';
import '../services/deepseek_service.dart';
import 'ai_attachments_screen.dart';
import 'ai_settings_screen.dart';

class AiAssistantScreen extends StatefulWidget {
  const AiAssistantScreen({super.key});

  @override
  State<AiAssistantScreen> createState() => _AiAssistantScreenState();
}

class _AiAssistantScreenState extends State<AiAssistantScreen> {
  final _composer = TextEditingController();
  final _messages = <Map<String, String>>[];
  final _referenceLabels = <int, String>{};
  late AiReferenceSelection _selection;
  List<Map<String, Object>>? _referencesPayload;
  StreamSubscription<String>? _stream;
  Uri? _conversationEndpoint;
  var _loadingDefaults = false;
  var _defaultFailed = false;
  var _busy = false;
  var _batchApproved = false;
  var _batching = false;
  var _partial = '';

  @override
  void initState() {
    super.initState();
    final ai = context.read<PracticeAiController>();
    final scope = ai.settings.defaultReferences;
    _selection = AiReferenceSelection(scope: scope);
    if (scope.range != AiReferenceRange.manual) {
      _loadingDefaults = true;
      _loadDefaults(ai, scope);
    }
  }

  @override
  void dispose() {
    _composer.dispose();
    unawaited(_stream?.cancel());
    super.dispose();
  }

  Future<void> _loadDefaults(
    PracticeAiController ai,
    AiReferenceScope scope,
  ) async {
    try {
      final now = DateTime.now();
      final catalog = await ai.loadAiReferences();
      if (!mounted) return;
      setState(() {
        _selection = AiReferenceSelection(
          scope: scope,
          items: catalog.where((item) => scope.includes(item, now)).toList(),
        );
      });
    } catch (_) {
      if (mounted) setState(() => _defaultFailed = true);
    } finally {
      if (mounted) setState(() => _loadingDefaults = false);
    }
  }

  Future<void> _selectReferences() async {
    final selected = await Navigator.push<AiReferenceSelection>(
      context,
      MaterialPageRoute(
        builder: (_) => AiAttachmentsScreen(
          initial: _defaultFailed ? const AiReferenceSelection() : _selection,
        ),
      ),
    );
    if (!mounted || selected == null) return;
    setState(() {
      _selection = selected;
      _referencesPayload = null;
      _defaultFailed = false;
      _batchApproved = false;
    });
  }

  Future<bool> _confirmBatches(int count) async {
    if (!mounted) return false;
    if (!_batchApproved) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('分批分析资料'),
          content: Text('所选资料较多，将分 $count 批发送，再汇总回答。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('返回调整'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('分批分析'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return false;
    }
    setState(() {
      _batchApproved = true;
      _batching = true;
    });
    return true;
  }

  void _send() {
    final question = _composer.text.trim();
    if (_busy || _loadingDefaults || question.isEmpty) return;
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
    if (_defaultFailed) {
      _selectReferences();
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      if (_conversationEndpoint != ai.settings.endpoint) {
        _messages.clear();
        _referenceLabels.clear();
        _conversationEndpoint = ai.settings.endpoint;
      }
      _messages.add({'role': 'user', 'content': question});
      _composer.clear();
      _busy = true;
    });
    _stream = ai
        .chat(
          List.of(_messages),
          loadReferences: () async {
            final references = _referencesPayload ??= await ai
                .resolveAiReferences(_selection.items);
            if (mounted && references.isNotEmpty) {
              setState(
                () => _referenceLabels[_messages.length - 1] = _selection.label,
              );
            }
            return references;
          },
          confirmBatches: _confirmBatches,
        )
        .listen(
          (delta) {
            if (mounted) setState(() => _partial += delta);
          },
          onError: (Object error) {
            if (!mounted) return;
            _finish(question, keepAnswer: false);
            showAiError(context, error);
          },
          onDone: () {
            if (mounted) _finish(question, keepAnswer: _partial.isNotEmpty);
          },
          cancelOnError: true,
        );
  }

  void _finish(String question, {required bool keepAnswer}) => setState(() {
    if (keepAnswer) {
      _messages.add({'role': 'assistant', 'content': _partial});
    } else {
      _referenceLabels.remove(_messages.length - 1);
      _messages.removeLast();
      _composer.text = question;
    }
    _partial = '';
    _batching = false;
    _busy = false;
  });

  @override
  Widget build(BuildContext context) {
    final total = _messages.length + (_busy ? 1 : 0);
    final referenceLabel = _loadingDefaults
        ? '正在读取资料…'
        : _defaultFailed
        ? '默认资料读取失败'
        : _selection.label;
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI'),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'AI 设置',
            onPressed: _busy
                ? null
                : () => Navigator.pushNamed(context, AppRoutes.aiSettings),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: total == 0
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('直接提问，或选一份练习资料一起发。'),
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
                            ? (_partial.isNotEmpty
                                  ? _partial
                                  : _batching
                                  ? '正在分批分析资料…'
                                  : '正在回答…')
                            : _messages[index]['content']!;
                        final references = _referenceLabels[index];
                        return Align(
                          alignment: user
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SelectableText(text),
                                  if (references != null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        references,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.labelSmall,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (_loadingDefaults ||
                _defaultFailed ||
                _selection.items.isNotEmpty ||
                _selection.scope.range != AiReferenceRange.manual)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: TextButton.icon(
                    onPressed: _busy || _loadingDefaults
                        ? null
                        : _selectReferences,
                    icon: const Icon(Icons.attach_file, size: 16),
                    label: Text(
                      referenceLabel,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 4, 8, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(
                    onPressed: _busy || _loadingDefaults
                        ? null
                        : _selectReferences,
                    icon: const Icon(Icons.attach_file),
                    tooltip: '选择资料',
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
                    onPressed: _busy || _loadingDefaults ? null : _send,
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
