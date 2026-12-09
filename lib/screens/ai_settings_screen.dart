import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/practice_ai_controller.dart';
import '../models/practice_ai.dart';
import '../models/practice_ai_reference.dart';
import '../routes/app_routes.dart';
import '../services/deepseek_service.dart';
import 'ai_attachments_screen.dart';

class AiSettingsScreen extends StatefulWidget {
  const AiSettingsScreen({super.key});

  @override
  State<AiSettingsScreen> createState() => _AiSettingsScreenState();
}

class _AiSettingsScreenState extends State<AiSettingsScreen> {
  final _key = TextEditingController();
  var _saving = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _saveKey({bool clear = false}) async {
    if (_saving || (!clear && _key.text.trim().isEmpty)) return;
    setState(() => _saving = true);
    try {
      await context.read<PracticeAiController>().setKey(clear ? '' : _key.text);
      if (mounted) _key.clear();
    } catch (error) {
      if (mounted) showAiError(context, error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editConnection({required bool url}) async {
    final ai = context.read<PracticeAiController>();
    final result = await Navigator.pushNamed<String>(
      context,
      AppRoutes.textEdit,
      arguments: TextEditRouteArguments(
        title: url ? 'API 地址' : '模型名称',
        initialText: url ? ai.settings.baseUrl : ai.settings.model,
        hintText: url
            ? PracticeAiSettings.deepSeekUrl
            : PracticeAiSettings.deepSeekModel,
        singleLine: true,
        selectAllOnOpen: true,
      ),
    );
    if (!mounted || result == null) return;
    try {
      await ai.saveConnection(
        baseUrl: url ? result : null,
        model: url ? null : result,
      );
      if (mounted && url) _key.clear();
    } catch (error) {
      if (mounted) showAiError(context, error);
    }
  }

  Future<void> _preset({required bool miMo}) async {
    try {
      await context.read<PracticeAiController>().saveConnection(
        baseUrl: miMo
            ? PracticeAiSettings.miMoUrl
            : PracticeAiSettings.deepSeekUrl,
        model: miMo
            ? PracticeAiSettings.miMoModel
            : PracticeAiSettings.deepSeekModel,
      );
      if (mounted) _key.clear();
    } catch (error) {
      if (mounted) showAiError(context, error);
    }
  }

  Future<void> _editDefaultReferences() async {
    final ai = context.read<PracticeAiController>();
    final result = await Navigator.push<AiReferenceScope>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            AiDefaultReferencesScreen(initial: ai.settings.defaultReferences),
      ),
    );
    if (!mounted || result == null) return;
    try {
      await ai.saveDefaultReferences(result);
    } catch (error) {
      if (mounted) showAiError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ai = context.watch<PracticeAiController>();
    return Scaffold(
      appBar: AppBar(title: const Text('AI 设置')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: _saving ? null : () => _preset(miMo: false),
                child: const Text('DeepSeek 预设'),
              ),
              OutlinedButton(
                onPressed: _saving ? null : () => _preset(miMo: true),
                child: const Text('MiMo 预设'),
              ),
            ],
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('API 地址'),
            subtitle: Text(ai.settings.baseUrl),
            trailing: const Icon(Icons.edit_outlined),
            onTap: _saving ? null : () => _editConnection(url: true),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('模型'),
            subtitle: Text(ai.settings.model),
            trailing: const Icon(Icons.edit_outlined),
            onTap: _saving ? null : () => _editConnection(url: false),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _key,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _saveKey(),
            decoration: InputDecoration(
              labelText: 'API Key',
              hintText: ai.hasKey ? '已保存 · 输入新密钥可替换' : '输入你的 API Key',
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              FilledButton(
                onPressed: _saving ? null : () => _saveKey(),
                child: const Text('保存密钥'),
              ),
              if (ai.hasKey)
                TextButton(
                  onPressed: _saving ? null : () => _saveKey(clear: true),
                  child: const Text('移除密钥'),
                ),
            ],
          ),
          const Divider(),
          ListTile(
            title: const Text('默认资料'),
            subtitle: Text(ai.settings.defaultReferences.label),
            trailing: const Icon(Icons.chevron_right),
            onTap: _editDefaultReferences,
          ),
          for (final kind in PracticePrompt.values)
            ListTile(
              title: Text('${kind.label}提示词'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _openAiPrompt(context, kind),
            ),
          const SizedBox(height: 8),
          const Text('对话使用你选的资料。今日记录的「AI」整理会向当前服务发送笔记与当天的录音分析摘要。录音文件保存在本机。'),
        ],
      ),
    );
  }
}

Future<void> _openAiPrompt(BuildContext context, PracticePrompt kind) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => _AiPromptScreen(kind)),
    );

class _AiPromptScreen extends StatelessWidget {
  const _AiPromptScreen(this.kind);
  final PracticePrompt kind;

  @override
  Widget build(BuildContext context) {
    final ai = context.watch<PracticeAiController>();
    final current = ai.settings.prompt(kind);
    return Scaffold(
      appBar: AppBar(
        title: Text('${kind.label}提示词'),
        actions: [
          TextButton(
            onPressed: () async {
              final result = await Navigator.pushNamed<String>(
                context,
                AppRoutes.textEdit,
                arguments: TextEditRouteArguments(
                  title: '编辑${kind.label}提示词',
                  initialText: current,
                  hintText: '输入要求和示例',
                ),
              );
              if (!context.mounted || result == null) return;
              try {
                await ai.savePrompt(kind, result, expected: current);
              } catch (error) {
                if (context.mounted) showAiError(context, error);
              }
            },
            child: const Text('编辑'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [SelectableText(current)],
      ),
    );
  }
}

void showAiError(BuildContext context, Object error) {
  // Connection and model errors are already translated by the service.
  final text = error is DeepSeekException ? error.message : '操作未完成，请重试。';
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}
