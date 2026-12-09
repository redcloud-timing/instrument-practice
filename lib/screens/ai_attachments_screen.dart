import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/practice_ai_controller.dart';
import '../models/practice_ai_reference.dart';
import '../utils/app_date_utils.dart';

class AiAttachmentsScreen extends StatefulWidget {
  const AiAttachmentsScreen({super.key, required this.initial});

  final AiReferenceSelection initial;

  @override
  State<AiAttachmentsScreen> createState() => _AiAttachmentsScreenState();
}

class _AiAttachmentsScreenState extends State<AiAttachmentsScreen> {
  final _today = AppDateUtils.dateOnly(DateTime.now());
  late var _scope = widget.initial.scope;
  late var _dates = widget.initial.dates;
  late final _selected = widget.initial.items.map((item) => item.id).toSet();
  List<AiAttachment>? _catalog;
  var _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final catalog = await context
          .read<PracticeAiController>()
          .loadAiReferences();
      if (!mounted) return;
      final available = catalog.map((item) => item.id).toSet();
      setState(() {
        _catalog = catalog;
        _selected.retainAll(available);
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _apply(AiReferenceScope scope, {AiReferenceDates? dates}) {
    setState(() {
      _scope = scope;
      _dates = dates;
      if (scope.range == AiReferenceRange.manual) return;
      for (final item in _catalog!) {
        if (item.date == null) continue;
        if (scope.includes(item, _today, dates: dates)) {
          _selected.add(item.id);
        } else {
          _selected.remove(item.id);
        }
      }
    });
  }

  Future<void> _chooseRange(AiReferenceRange range) async {
    AiReferenceDates? dates;
    if (range == AiReferenceRange.custom) {
      var first = _today;
      var last = _today;
      for (final date in [
        ..._catalog!.map((item) => item.date).nonNulls,
        if (_dates case (:final start, :final end)) ...[start, end],
      ]) {
        if (date.isBefore(first)) first = date;
        if (date.isAfter(last)) last = date;
      }
      final selected = await showDateRangePicker(
        context: context,
        firstDate: first,
        lastDate: last,
        initialDateRange: switch (_dates) {
          (:final start, :final end) => DateTimeRange(start: start, end: end),
          null => DateTimeRange(start: _today, end: _today),
        },
      );
      if (!mounted || selected == null) return;
      dates = (start: selected.start, end: selected.end);
    }
    _apply(
      AiReferenceScope(range: range, kinds: _scope.kinds),
      dates: dates,
    );
  }

  void _clear() => setState(() {
    _scope = AiReferenceScope(kinds: _scope.kinds);
    _dates = null;
    _selected.clear();
  });

  Widget _item(AiAttachment item) => CheckboxListTile(
    title: Text(item.label, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: item.preview.isEmpty
        ? null
        : Text(item.preview, maxLines: 1, overflow: TextOverflow.ellipsis),
    value: _selected.contains(item.id),
    onChanged: (checked) => setState(() {
      if (checked == true) {
        _selected.add(item.id);
      } else {
        _selected.remove(item.id);
      }
    }),
  );

  @override
  Widget build(BuildContext context) {
    final catalog = _catalog;
    final entries = catalog
        ?.where(
          (item) =>
              item.date == null ||
              _scope.range == AiReferenceRange.manual ||
              _selected.contains(item.id) ||
              _scope.includes(item, _today, dates: _dates),
        )
        .toList();
    final savedIndex = entries?.indexWhere((item) => item.date == null) ?? -1;
    return Scaffold(
      appBar: AppBar(
        title: const Text('选择资料'),
        actions: [
          TextButton(
            onPressed: catalog == null
                ? null
                : () => Navigator.pop(
                    context,
                    AiReferenceSelection(
                      scope: _scope,
                      dates: _dates,
                      items: catalog
                          .where((item) => _selected.contains(item.id))
                          .toList(),
                    ),
                  ),
            child: Text('完成（${_selected.length}）'),
          ),
        ],
      ),
      body: SafeArea(
        child: entries == null
            ? Center(
                child: _failed
                    ? TextButton(
                        onPressed: () {
                          setState(() => _failed = false);
                          _load();
                        },
                        child: const Text('资料读取失败，重试'),
                      )
                    : const CircularProgressIndicator(),
              )
            : ListView.builder(
                padding: const EdgeInsets.only(bottom: 16),
                itemCount: entries.isEmpty ? 2 : entries.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: _RangeMenu(
                                  scope: _scope,
                                  onChanged: _chooseRange,
                                ),
                              ),
                              if (_selected.isNotEmpty)
                                TextButton(
                                  onPressed: _clear,
                                  child: const Text('清空'),
                                ),
                            ],
                          ),
                          if (_dates case (:final start, :final end))
                            TextButton(
                              onPressed: () =>
                                  _chooseRange(AiReferenceRange.custom),
                              child: Text(
                                '${AppDateUtils.dateKey(start)} 至 ${AppDateUtils.dateKey(end)}',
                              ),
                            ),
                          if (_scope.range != AiReferenceRange.manual)
                            _KindFilters(
                              kinds: _scope.kinds,
                              onChanged: (kinds) => _apply(
                                AiReferenceScope(
                                  range: _scope.range,
                                  kinds: kinds,
                                ),
                                dates: _dates,
                              ),
                            ),
                        ],
                      ),
                    );
                  }
                  if (entries.isEmpty) {
                    return const Center(child: Text('没有符合范围的资料'));
                  }
                  final item = _item(entries[index - 1]);
                  return index - 1 == savedIndex
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(
                              padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                              child: Text('已保存清单'),
                            ),
                            item,
                          ],
                        )
                      : item;
                },
              ),
      ),
    );
  }
}

class AiDefaultReferencesScreen extends StatefulWidget {
  const AiDefaultReferencesScreen({super.key, required this.initial});

  final AiReferenceScope initial;

  @override
  State<AiDefaultReferencesScreen> createState() =>
      _AiDefaultReferencesScreenState();
}

class _AiDefaultReferencesScreenState extends State<AiDefaultReferencesScreen> {
  late var _scope = widget.initial;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('默认资料'),
      actions: [
        TextButton(
          onPressed:
              _scope.range == AiReferenceRange.manual || _scope.kinds.isNotEmpty
              ? () => Navigator.pop(context, _scope)
              : null,
          child: const Text('保存'),
        ),
      ],
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _RangeMenu(
            scope: _scope,
            allowCustom: false,
            onChanged: (range) => setState(() {
              _scope = AiReferenceScope(range: range, kinds: _scope.kinds);
            }),
          ),
          if (_scope.range != AiReferenceRange.manual) ...[
            _KindFilters(
              kinds: _scope.kinds,
              onChanged: (kinds) => setState(() {
                _scope = AiReferenceScope(range: _scope.range, kinds: kinds);
              }),
            ),
            const SizedBox(height: 8),
            const Text('新对话会预选这些资料，点发送时随问题发出。'),
          ],
        ],
      ),
    ),
  );
}

class _RangeMenu extends StatelessWidget {
  const _RangeMenu({
    required this.scope,
    required this.onChanged,
    this.allowCustom = true,
  });

  final AiReferenceScope scope;
  final ValueChanged<AiReferenceRange> onChanged;
  final bool allowCustom;

  @override
  Widget build(BuildContext context) => DropdownButton<AiReferenceRange>(
    value: scope.range,
    isExpanded: true,
    items: [
      for (final range in AiReferenceRange.values)
        if (allowCustom || range != AiReferenceRange.custom)
          DropdownMenuItem(value: range, child: Text(range.label)),
    ],
    onChanged: (range) {
      if (range != null) onChanged(range);
    },
  );
}

class _KindFilters extends StatelessWidget {
  const _KindFilters({required this.kinds, required this.onChanged});

  final Set<AiReferenceKind> kinds;
  final ValueChanged<Set<AiReferenceKind>> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    children: [
      for (final kind in AiReferenceKind.values)
        FilterChip(
          label: Text(kind.label),
          selected: kinds.contains(kind),
          onSelected: (selected) => onChanged({
            for (final item in AiReferenceKind.values)
              if (item == kind ? selected : kinds.contains(item)) item,
          }),
        ),
    ],
  );
}
