import 'dart:async';

import '../utils/app_date_utils.dart';

enum AiReferenceKind {
  original('笔记原文'),
  organized('AI 整理稿'),
  report('录音报告'),
  checklist('练习清单');

  const AiReferenceKind(this.label);

  final String label;
}

enum AiReferenceRange {
  manual('仅手动添加'),
  week('最近 7 天'),
  month('最近 30 天'),
  custom('自定义日期'),
  all('全部');

  const AiReferenceRange(this.label);

  final String label;
}

class AiReferenceScope {
  const AiReferenceScope({
    this.range = AiReferenceRange.manual,
    this.kinds = const {AiReferenceKind.organized, AiReferenceKind.report},
  });

  final AiReferenceRange range;
  final Set<AiReferenceKind> kinds;

  String get label => range == AiReferenceRange.manual
      ? range.label
      : '${range.label} · ${kinds.map((kind) => kind.label).join('、')}';

  bool includes(AiAttachment item, DateTime now, {AiReferenceDates? dates}) {
    final recordedAt = item.date;
    if (recordedAt == null || !kinds.contains(item.kind)) return false;
    final date = AppDateUtils.dateOnly(recordedAt);
    final day = AppDateUtils.dateOnly(now);
    return switch (range) {
      AiReferenceRange.manual => false,
      AiReferenceRange.all => true,
      AiReferenceRange.week || AiReferenceRange.month =>
        !date.isAfter(day) &&
            !date.isBefore(
              DateTime(
                day.year,
                day.month,
                day.day - (range == AiReferenceRange.week ? 6 : 29),
              ),
            ),
      AiReferenceRange.custom =>
        dates != null &&
            !date.isBefore(dates.start) &&
            !date.isAfter(dates.end),
    };
  }

  Map<String, Object?> toJson() => {
    'range': range.name,
    'kinds': kinds.map((kind) => kind.name).toList(),
  };

  factory AiReferenceScope.read(Object? value) {
    if (value is! Map || value['kinds'] is! List) {
      return const AiReferenceScope();
    }
    final kinds = value['kinds'] as List;
    return AiReferenceScope(
      range: AiReferenceRange.values.firstWhere(
        (range) =>
            range != AiReferenceRange.custom && range.name == value['range'],
        orElse: () => AiReferenceRange.manual,
      ),
      kinds: {
        for (final kind in AiReferenceKind.values)
          if (kinds.contains(kind.name)) kind,
      },
    );
  }
}

typedef AiReferenceDates = ({DateTime start, DateTime end});

class AiAttachment {
  const AiAttachment({
    required this.id,
    required this.kind,
    required this.title,
    required this.load,
    this.date,
    this.preview = '',
    this.reportId,
  });

  final String id;
  final AiReferenceKind kind;
  final String title;
  final FutureOr<Object?> Function() load;
  final DateTime? date;
  final String preview;
  final int? reportId;

  String get label => switch (date) {
    final day? => '${AppDateUtils.dateKey(day)} $title',
    null => title,
  };
}

class AiReferenceSelection {
  const AiReferenceSelection({
    this.scope = const AiReferenceScope(),
    this.dates,
    this.items = const [],
  });

  final AiReferenceScope scope;
  final AiReferenceDates? dates;
  final List<AiAttachment> items;

  String get label {
    final count = '${items.length} 份资料';
    if (scope.range == AiReferenceRange.manual) return count;
    final range = switch (dates) {
      (:final start, :final end) =>
        '${AppDateUtils.dateKey(start)} 至 ${AppDateUtils.dateKey(end)}',
      null => scope.range.label,
    };
    return '$range · $count';
  }
}
