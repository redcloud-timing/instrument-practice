import 'dart:convert';

enum PracticePrompt {
  note(
    'AI 整理',
    '''整理长笛练习口述，保留实际练习内容、问题和下一次的明确安排。去掉口语重复。根据语境修正明确的同音误写，例如长笛练习中的“长银”通常是“长音”。音名、曲名、小节号和时长有歧义时保留原意并标明待确认。把用户的听感写成用户的观察。''',
  ),
  plan(
    '练习清单',
    '''优先采用用户明确说的次日练习安排。报告用于补充对应项目的练习重点。没有明确安排时，可从记录里提出少量可执行的建议。用户没有给出时长时留空。只有报告实际测量支持的结论才能归因给报告。''',
  );

  const PracticePrompt(this.label, this.defaultText);

  final String label;
  final String defaultText;
}

class PracticeAiSettings {
  static const deepSeekUrl = 'https://api.deepseek.com';
  static const deepSeekModel = 'deepseek-flash';
  static const miMoUrl = 'https://api.xiaomimimo.com/v1';
  static const miMoModel = 'mimo-v2.6-pro';

  const PracticeAiSettings({
    this.baseUrl = deepSeekUrl,
    this.model = deepSeekModel,
    this.notePrompt = '',
    this.planPrompt = '',
  });

  final String baseUrl;
  final String model;
  final String notePrompt;
  final String planPrompt;

  String prompt(PracticePrompt kind) {
    final text = kind == PracticePrompt.note ? notePrompt : planPrompt;
    return text.isEmpty ? kind.defaultText : text;
  }

  Uri get endpoint {
    final uri = Uri.parse(baseUrl);
    final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    return uri.replace(
      path: path.endsWith('/chat/completions')
          ? path
          : '$path/chat/completions',
    );
  }

  PracticeAiSettings copyWith({
    String? baseUrl,
    String? model,
    String? notePrompt,
    String? planPrompt,
  }) => PracticeAiSettings(
    baseUrl: baseUrl ?? this.baseUrl,
    model: model ?? this.model,
    notePrompt: notePrompt ?? this.notePrompt,
    planPrompt: planPrompt ?? this.planPrompt,
  );

  Map<String, Object?> toJson() => {
    'baseUrl': baseUrl,
    'model': model,
    'notePrompt': notePrompt,
    'planPrompt': planPrompt,
  };

  factory PracticeAiSettings.read(String? value) {
    if (value != null) {
      try {
        final data = jsonDecode(value) as Map<String, dynamic>;
        return PracticeAiSettings(
          baseUrl:
              parseBaseUrl(data['baseUrl'] as String? ?? '') ?? deepSeekUrl,
          model: data['model'] as String? ?? deepSeekModel,
          notePrompt: data['notePrompt'] as String? ?? '',
          planPrompt: data['planPrompt'] as String? ?? '',
        );
      } on FormatException {
        return const PracticeAiSettings();
      } on TypeError {
        return const PracticeAiSettings();
      }
    }
    return const PracticeAiSettings();
  }

  static String? parseBaseUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    return uri.normalizePath().toString().replaceFirst(RegExp(r'/+$'), '');
  }
}

class AiPracticeReview {
  const AiPracticeReview({
    required this.original,
    required this.note,
    required this.planPending,
  });

  final String original;
  final String note;
  final bool planPending;

  Map<String, Object?> toJson() => {
    'original': original,
    'note': note,
    'planPending': planPending,
  };

  factory AiPracticeReview.fromJson(Map<String, dynamic> json) =>
      AiPracticeReview(
        original: json['original'] as String,
        note: json['note'] as String,
        planPending: json['planPending'] as bool,
      );
}

class PracticeProject {
  const PracticeProject({
    required this.id,
    required this.title,
    required this.focus,
    this.minutes,
    this.optional = false,
    this.reportIds = const [],
    this.manual = false,
  });

  static const maxItems = 3;
  final String id;
  final String title;
  final String focus;
  final int? minutes;
  final bool optional;
  final List<int> reportIds;
  final bool manual;

  PracticeProject copyWith({String? id, bool? manual}) => PracticeProject(
    id: id ?? this.id,
    title: title,
    focus: focus,
    minutes: minutes,
    optional: optional,
    reportIds: reportIds,
    manual: manual ?? this.manual,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'focus': focus,
    'minutes': minutes,
    'optional': optional,
    'reportIds': reportIds,
    'manual': manual,
  };

  factory PracticeProject.fromJson(Map<String, dynamic> json) =>
      PracticeProject(
        id: json['id'] as String,
        title: json['title'] as String,
        focus: json['focus'] as String,
        minutes: json['minutes'] as int?,
        optional: json['optional'] as bool? ?? false,
        reportIds: (json['reportIds'] as List? ?? []).whereType<int>().toList(),
        manual: json['manual'] as bool? ?? false,
      );
}

class PracticeChecklist {
  const PracticeChecklist({
    required this.id,
    required this.title,
    required this.items,
  });

  final String id;
  final String title;
  final List<PracticeProject> items;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'items': items.map((item) => item.toJson()).toList(),
  };

  factory PracticeChecklist.fromJson(Map<String, dynamic> data) =>
      PracticeChecklist(
        id: data['id'] as String,
        title: data['title'] as String,
        items: [
          for (final item in data['items'] as List)
            PracticeProject.fromJson(item as Map<String, dynamic>),
        ],
      );
}
