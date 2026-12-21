import 'dart:convert';

/// Zielgruppe eines Formulars: Spieler oder Trainer (je mit persönlichem Link).
enum SurveyAudience {
  players('players', 'Spieler'),
  coaches('coaches', 'Trainer');

  const SurveyAudience(this.storageKey, this.label);
  final String storageKey;
  final String label;

  static SurveyAudience fromKey(String? key) => SurveyAudience.values
      .firstWhere((a) => a.storageKey == key, orElse: () => players);
}

/// Fragetypen. Die Antwort-Werte sind bewusst einfach gehalten:
/// choice → Text, multi → Liste von Texten, scale → Zahl 1–5,
/// yesno → true/false, number → Zahl, text → Text,
/// players → Liste von Spieler-IDs (Wahl, z. B. Mannschaftsrat).
enum SurveyQuestionType {
  choice('choice', 'Einfachauswahl'),
  multi('multi', 'Mehrfachauswahl'),
  scale('scale', 'Bewertung (Sterne 1–5)'),
  yesNo('yesno', 'Ja / Nein'),
  number('number', 'Zahl'),
  text('text', 'Freitext'),
  players('players', 'Spieler wählen (Wahl / Umfrage)');

  const SurveyQuestionType(this.storageKey, this.label);
  final String storageKey;
  final String label;

  /// Typen mit einer Optionsliste (eine Option je Zeile im Editor).
  bool get usesOptions =>
      this == SurveyQuestionType.choice || this == SurveyQuestionType.multi;

  static SurveyQuestionType fromKey(String? key) => SurveyQuestionType.values
      .firstWhere((t) => t.storageKey == key, orElse: () => text);
}

/// Ein Formular (Fragebogen) des Teams.
class SurveyForm {
  const SurveyForm({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.intro = '',
    this.audience = SurveyAudience.players,
    this.deadline,
    this.archived = false,
  });

  final String id;
  final String title;
  final String intro;
  final SurveyAudience audience;
  final DateTime? deadline;
  final bool archived;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Geschlossen = archiviert oder Frist abgelaufen (keine Abgabe mehr).
  bool get isClosed =>
      archived || (deadline != null && deadline!.isBefore(DateTime.now()));

  SurveyForm copyWith({
    String? title,
    String? intro,
    SurveyAudience? audience,
    DateTime? deadline,
    bool clearDeadline = false,
    bool? archived,
    DateTime? updatedAt,
  }) => SurveyForm(
    id: id,
    title: title ?? this.title,
    intro: intro ?? this.intro,
    audience: audience ?? this.audience,
    deadline: clearDeadline ? null : (deadline ?? this.deadline),
    archived: archived ?? this.archived,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'intro': intro,
    'audience': audience.storageKey,
    'deadline': deadline?.toUtc().toIso8601String(),
    'archived': archived ? 1 : 0,
    'created_at': createdAt.toUtc().toIso8601String(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };

  factory SurveyForm.fromMap(Map<String, Object?> m) => SurveyForm(
    id: m['id'] as String,
    title: (m['title'] as String?) ?? '',
    intro: (m['intro'] as String?) ?? '',
    audience: SurveyAudience.fromKey(m['audience'] as String?),
    deadline: DateTime.tryParse((m['deadline'] as String?) ?? '')?.toLocal(),
    archived: ((m['archived'] as num?)?.toInt() ?? 0) == 1,
    createdAt:
        DateTime.tryParse((m['created_at'] as String?) ?? '')?.toLocal() ??
        DateTime.now(),
    updatedAt:
        DateTime.tryParse((m['updated_at'] as String?) ?? '')?.toLocal() ??
        DateTime.now(),
  );
}

/// Eine Frage eines Formulars.
class SurveyQuestion {
  const SurveyQuestion({
    required this.id,
    required this.formId,
    required this.position,
    required this.type,
    required this.prompt,
    required this.updatedAt,
    this.options = const [],
    this.required = false,
    this.maxPicks = 0,
  });

  final String id;
  final String formId;
  final int position;
  final SurveyQuestionType type;
  final String prompt;
  final List<String> options;
  final bool required;

  /// Wahl „Spieler wählen“: höchstens so viele Stimmen (0 = unbegrenzt).
  final int maxPicks;
  final DateTime updatedAt;

  SurveyQuestion copyWith({
    int? position,
    SurveyQuestionType? type,
    String? prompt,
    List<String>? options,
    bool? required,
    int? maxPicks,
    DateTime? updatedAt,
  }) => SurveyQuestion(
    id: id,
    formId: formId,
    position: position ?? this.position,
    type: type ?? this.type,
    prompt: prompt ?? this.prompt,
    options: options ?? this.options,
    required: required ?? this.required,
    maxPicks: maxPicks ?? this.maxPicks,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'form_id': formId,
    'position': position,
    'type': type.storageKey,
    'prompt': prompt,
    'options': jsonEncode(options),
    'required': required ? 1 : 0,
    'max_picks': maxPicks,
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };

  factory SurveyQuestion.fromMap(Map<String, Object?> m) => SurveyQuestion(
    id: m['id'] as String,
    formId: m['form_id'] as String,
    position: (m['position'] as num?)?.toInt() ?? 0,
    type: SurveyQuestionType.fromKey(m['type'] as String?),
    prompt: (m['prompt'] as String?) ?? '',
    options: [
      for (final o in (jsonDecode((m['options'] as String?) ?? '[]') as List))
        o.toString(),
    ],
    required: ((m['required'] as num?)?.toInt() ?? 0) == 1,
    maxPicks: (m['max_picks'] as num?)?.toInt() ?? 0,
    updatedAt:
        DateTime.tryParse((m['updated_at'] as String?) ?? '')?.toLocal() ??
        DateTime.now(),
  );
}

/// Abgabe einer Person zu einem Formular (eine je Person und Formular).
class SurveyResponse {
  const SurveyResponse({
    required this.id,
    required this.formId,
    required this.respondentId,
    required this.respondentName,
    required this.submittedAt,
    required this.updatedAt,
  });

  final String id;
  final String formId;

  /// Spieler-ID (Audience „Spieler“) bzw. Trainer-Kennung (rater_id).
  final String respondentId;
  final String respondentName;
  final DateTime submittedAt;
  final DateTime updatedAt;

  Map<String, Object?> toMap() => {
    'id': id,
    'form_id': formId,
    'respondent_id': respondentId,
    'respondent_name': respondentName,
    'submitted_at': submittedAt.toUtc().toIso8601String(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };

  factory SurveyResponse.fromMap(Map<String, Object?> m) => SurveyResponse(
    id: m['id'] as String,
    formId: m['form_id'] as String,
    respondentId: m['respondent_id'] as String,
    respondentName: (m['respondent_name'] as String?) ?? '',
    submittedAt:
        DateTime.tryParse((m['submitted_at'] as String?) ?? '')?.toLocal() ??
        DateTime.now(),
    updatedAt:
        DateTime.tryParse((m['updated_at'] as String?) ?? '')?.toLocal() ??
        DateTime.now(),
  );
}

/// Antwort auf eine Frage innerhalb einer Abgabe. [value] ist der JSON-Wert
/// (siehe [SurveyQuestionType]).
class SurveyAnswer {
  const SurveyAnswer({
    required this.id,
    required this.responseId,
    required this.formId,
    required this.questionId,
    required this.value,
    required this.updatedAt,
  });

  final String id;
  final String responseId;
  final String formId;
  final String questionId;
  final Object? value;
  final DateTime updatedAt;

  Map<String, Object?> toMap() => {
    'id': id,
    'response_id': responseId,
    'form_id': formId,
    'question_id': questionId,
    'value': jsonEncode(value),
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };

  factory SurveyAnswer.fromMap(Map<String, Object?> m) => SurveyAnswer(
    id: m['id'] as String,
    responseId: m['response_id'] as String,
    formId: m['form_id'] as String,
    questionId: m['question_id'] as String,
    value: jsonDecode((m['value'] as String?) ?? 'null'),
    updatedAt:
        DateTime.tryParse((m['updated_at'] as String?) ?? '')?.toLocal() ??
        DateTime.now(),
  );
}
