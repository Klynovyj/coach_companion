import '../models/survey.dart';

/// Auswertung einer Frage über alle Abgaben.
class QuestionSummary {
  const QuestionSummary({
    required this.answered,
    this.counts = const {},
    this.average,
    this.texts = const [],
  });

  /// Anzahl der Abgaben mit einer Antwort auf diese Frage.
  final int answered;

  /// Auswahl-Fragen (Einfach/Mehrfach/Ja-Nein): Option → Anzahl.
  final Map<String, int> counts;

  /// Skala und Zahl: Durchschnitt (null, wenn keine Antwort).
  final double? average;

  /// Freitext: alle nicht leeren Antworten.
  final List<String> texts;
}

/// Fasst die Antworten einer Frage zusammen. Antworten auf andere Fragen
/// werden ignoriert.
QuestionSummary summarizeQuestion(
  SurveyQuestion q,
  Iterable<SurveyAnswer> answers,
) {
  final counts = <String, int>{};
  final nums = <double>[];
  final texts = <String>[];
  var answered = 0;

  void count(String key) => counts.update(key, (n) => n + 1, ifAbsent: () => 1);

  for (final a in answers) {
    if (a.questionId != q.id) continue;
    final v = a.value;
    if (v == null) continue;
    switch (q.type) {
      case SurveyQuestionType.choice:
        if (v is String && v.isNotEmpty) {
          answered++;
          count(v);
        }
      case SurveyQuestionType.multi:
      case SurveyQuestionType.players:
        // Wahl: Stimmen je Spieler-ID bzw. je Option (Schlüssel = Wert).
        if (v is List && v.isNotEmpty) {
          answered++;
          for (final o in v) {
            count(o.toString());
          }
        }
      case SurveyQuestionType.yesNo:
        if (v is bool) {
          answered++;
          count(v ? 'Ja' : 'Nein');
        }
      case SurveyQuestionType.scale:
      case SurveyQuestionType.number:
        if (v is num) {
          answered++;
          nums.add(v.toDouble());
        }
      case SurveyQuestionType.text:
        if (v is String && v.trim().isNotEmpty) {
          answered++;
          texts.add(v.trim());
        }
    }
  }

  return QuestionSummary(
    answered: answered,
    counts: counts,
    average: nums.isEmpty ? null : nums.reduce((a, b) => a + b) / nums.length,
    texts: texts,
  );
}

/// Abgabe-Status einer Person zu einem Formular.
class ResponderStatus {
  const ResponderStatus({required this.id, required this.name, this.response});

  final String id;
  final String name;
  final SurveyResponse? response;

  bool get done => response != null;
}

/// Gleicht die Zielgruppe mit den Abgaben ab: je Person ausgefüllt oder offen.
/// Offene zuerst, danach alphabetisch.
List<ResponderStatus> buildStatus(
  List<({String id, String name})> people,
  List<SurveyResponse> responses,
) {
  final byId = {for (final r in responses) r.respondentId: r};
  final list = [
    for (final p in people)
      ResponderStatus(id: p.id, name: p.name, response: byId[p.id]),
  ];
  list.sort((a, b) {
    if (a.done != b.done) return a.done ? 1 : -1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return list;
}
