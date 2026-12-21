import 'package:flutter_test/flutter_test.dart';

import 'package:coach_companion/models/survey.dart';
import 'package:coach_companion/services/survey_stats.dart';

SurveyQuestion _q(String id, SurveyQuestionType type, {int maxPicks = 0}) =>
    SurveyQuestion(
      id: id,
      formId: 'f1',
      position: 0,
      type: type,
      prompt: 'Frage $id',
      updatedAt: DateTime(2026, 1, 1),
      options: const ['A', 'B'],
      maxPicks: maxPicks,
    );

SurveyAnswer _a(String qid, Object? value, {String resp = 'r'}) => SurveyAnswer(
  id: '$resp-$qid',
  responseId: resp,
  formId: 'f1',
  questionId: qid,
  value: value,
  updatedAt: DateTime(2026, 1, 1),
);

SurveyResponse _r(String respondentId) => SurveyResponse(
  id: 'resp-$respondentId',
  formId: 'f1',
  respondentId: respondentId,
  respondentName: respondentId,
  submittedAt: DateTime(2026, 1, 2),
  updatedAt: DateTime(2026, 1, 2),
);

void main() {
  group('summarizeQuestion', () {
    test('Einfachauswahl zählt Optionen', () {
      final s = summarizeQuestion(_q('q', SurveyQuestionType.choice), [
        _a('q', 'A'),
        _a('q', 'A', resp: 'r2'),
        _a('q', 'B', resp: 'r3'),
        _a('other', 'Z', resp: 'r4'),
      ]);
      expect(s.answered, 3);
      expect(s.counts, {'A': 2, 'B': 1});
    });

    test('Wahl „Spieler wählen“ zählt Stimmen je Spieler-ID', () {
      final s = summarizeQuestion(
        _q('w', SurveyQuestionType.players, maxPicks: 2),
        [
          _a('w', ['p1', 'p2']),
          _a('w', ['p1'], resp: 'r2'),
          _a('w', <String>[], resp: 'r3'),
        ],
      );
      expect(s.answered, 2, reason: 'leere Wahl zählt nicht');
      expect(s.counts, {'p1': 2, 'p2': 1});
    });

    test('Ja/Nein und Skala mit Durchschnitt', () {
      final yn = summarizeQuestion(_q('y', SurveyQuestionType.yesNo), [
        _a('y', true),
        _a('y', false, resp: 'r2'),
        _a('y', true, resp: 'r3'),
      ]);
      expect(yn.counts, {'Ja': 2, 'Nein': 1});

      final sc = summarizeQuestion(_q('s', SurveyQuestionType.scale), [
        _a('s', 4),
        _a('s', 2, resp: 'r2'),
      ]);
      expect(sc.average, 3.0);
    });

    test('Freitext ignoriert leere Antworten', () {
      final s = summarizeQuestion(_q('t', SurveyQuestionType.text), [
        _a('t', '  Gut  '),
        _a('t', '   ', resp: 'r2'),
      ]);
      expect(s.answered, 1);
      expect(s.texts, ['Gut']);
    });

    test('ohne Antworten ist der Durchschnitt leer', () {
      final s = summarizeQuestion(_q('n', SurveyQuestionType.number), const []);
      expect(s.answered, 0);
      expect(s.average, isNull);
    });
  });

  group('buildStatus', () {
    test('offene Personen zuerst, dann alphabetisch', () {
      final status = buildStatus(
        [
          (id: 'p1', name: 'Zoe'),
          (id: 'p2', name: 'anna'),
          (id: 'p3', name: 'Mia'),
        ],
        [_r('p1')],
      );
      expect(status.map((s) => s.id).toList(), ['p2', 'p3', 'p1']);
      expect(status.last.done, isTrue);
      expect(status.first.done, isFalse);
    });
  });

  group('SurveyQuestion Round-Trip', () {
    test('Wahl-Typ und Stimmenzahl bleiben erhalten', () {
      final q = _q('w', SurveyQuestionType.players, maxPicks: 3);
      final back = SurveyQuestion.fromMap(q.toMap());
      expect(back.type, SurveyQuestionType.players);
      expect(back.maxPicks, 3);
    });
  });
}
