import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/peer_rating.dart';
import '../models/survey.dart';
import '../services/peer_rating_service.dart';
import '../services/survey_stats.dart';
import '../state/app_state.dart';
import 'peer_links_screen.dart' show ratingLinkAction;
import 'survey_editor_screen.dart';

/// Auswertung eines Formulars: wer hat abgegeben, wer ist noch offen (mit
/// Link-Versand) und die Ergebnisse je Frage.
class SurveyDetailScreen extends StatefulWidget {
  const SurveyDetailScreen({super.key, required this.formId});

  final String formId;

  @override
  State<SurveyDetailScreen> createState() => _SurveyDetailScreenState();
}

class _SurveyDetailScreenState extends State<SurveyDetailScreen> {
  static final _dShort = DateFormat('dd.MM. HH:mm', 'de_DE');

  late final AppState _app = context.read<AppState>();

  SurveyForm? _form;
  List<SurveyQuestion> _questions = [];
  List<SurveyAnswer> _answers = [];
  List<ResponderStatus> _status = [];
  Map<String, String> _tokens = {};

  /// Spielernamen des Teams (für Wahl-Ergebnisse: Stimmen je Spieler-ID).
  Map<String, String> _playerNames = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _app.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _app.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final teamId = _app.ownTeam?.id;
    final f = (await _app.surveys())
        .where((x) => x.id == widget.formId)
        .firstOrNull;
    if (f == null || teamId == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final qs = await _app.surveyQuestions(f.id);
    final responses = await _app.surveyResponses(f.id);
    final answers = await _app.surveyAnswers(f.id);
    final people = await _app.surveyPeople(teamId, f.audience);
    final status = buildStatus(people, responses);

    // Persönliche Links: Spieler-Token bzw. Trainer-Token (für „Link teilen“).
    final tokens = f.audience == SurveyAudience.players
        ? (await PeerRatingService.links(teamId)) ?? const <String, String>{}
        : {
            for (final c in await PeerRatingService.coachLinkList(teamId))
              c.raterId: c.token,
          };

    final names = {
      for (final p in await _app.playersOf(teamId)) p.id: p.fullName,
    };
    if (!mounted) return;
    setState(() {
      _form = f;
      _questions = qs;
      _answers = answers;
      _status = status;
      _tokens = tokens;
      _playerNames = names;
      _loading = false;
    });
  }

  Future<void> _shareLink(ResponderStatus s) async {
    final teamId = _app.ownTeam?.id;
    if (teamId == null) return;
    final isPlayer = _form?.audience == SurveyAudience.players;
    await ratingLinkAction(
      context,
      who: s.name,
      token: _tokens[s.id],
      action: 'share',
      create: () => isPlayer
          ? PeerRatingService.createLink(s.id, teamId)
          : PeerRatingService.createCoachLink(s.id, teamId, s.name),
      url: isPlayer ? peerRatingLink : coachRatingLink,
      message: (t) => formLinkMessage(s.name, t, isPlayer: isPlayer),
    );
    await _load();
  }

  Future<void> _openEditor() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SurveyEditorScreen(formId: widget.formId),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Formular')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final f = _form;
    if (f == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Formular')),
        body: const Center(child: Text('Formular nicht gefunden.')),
      );
    }
    final done = _status.where((s) => s.done).length;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(f.title.trim().isEmpty ? 'Formular' : f.title),
          actions: [
            IconButton(
              tooltip: 'Bearbeiten',
              icon: const Icon(Icons.edit_outlined),
              onPressed: _openEditor,
            ),
          ],
          bottom: const TabBar(
            // Auf dem grünen AppBar-Balken: weiße Beschriftung (wie im Statistik-Hub).
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            indicatorColor: Colors.white,
            tabs: [
              Tab(text: 'Status'),
              Tab(text: 'Ergebnisse'),
            ],
          ),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '$done von ${_status.length} ${f.audience.label} '
                  'haben abgegeben'
                  '${f.isClosed ? '  ·  geschlossen' : ''}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ),
            Expanded(
              child: TabBarView(children: [_statusTab(), _resultsTab()]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusTab() {
    if (_status.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Keine Personen in der Zielgruppe.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      itemCount: _status.length,
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (context, i) {
        final s = _status[i];
        final r = s.response;
        final hasLink = _tokens.containsKey(s.id);
        return Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: Icon(
              s.done ? Icons.check_circle : Icons.hourglass_bottom,
              color: s.done ? Colors.green.shade700 : Colors.orange.shade800,
            ),
            title: Text(s.name),
            subtitle: Text(
              s.done
                  ? 'abgegeben ${_dShort.format(r!.submittedAt.toLocal())}'
                  : 'noch offen',
            ),
            trailing: IconButton(
              tooltip: hasLink ? 'Link teilen' : 'Link erzeugen und teilen',
              icon: const Icon(Icons.share_outlined),
              onPressed: () => _shareLink(s),
            ),
          ),
        );
      },
    );
  }

  Widget _resultsTab() {
    if (_questions.isEmpty) {
      return const Center(child: Text('Noch keine Fragen.'));
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      itemCount: _questions.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final q = _questions[i];
        final sum = summarizeQuestion(q, _answers);
        return Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${i + 1}. ${q.prompt}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  '${q.type.label} · ${sum.answered} Antwort'
                  '${sum.answered == 1 ? '' : 'en'}',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                ),
                const SizedBox(height: 10),
                ..._resultBody(q, sum),
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> _resultBody(SurveyQuestion q, QuestionSummary sum) {
    if (sum.answered == 0) {
      return const [Text('Noch keine Antworten.')];
    }
    switch (q.type) {
      case SurveyQuestionType.scale:
      case SurveyQuestionType.number:
        return [
          Text(
            'Ø ${sum.average!.toStringAsFixed(1).replaceAll('.', ',')}'
            '${q.type == SurveyQuestionType.scale ? ' von 5' : ''}',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
        ];
      case SurveyQuestionType.text:
        return [
          for (final t in sum.texts)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('„$t“'),
            ),
        ];
      case SurveyQuestionType.choice:
      case SurveyQuestionType.multi:
      case SurveyQuestionType.yesNo:
      case SurveyQuestionType.players:
        final entries = sum.counts.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        final total = sum.answered;
        final isWahl = q.type == SurveyQuestionType.players;
        return [
          for (final e in entries)
            _bar(
              isWahl ? (_playerNames[e.key] ?? '(gelöschter Spieler)') : e.key,
              e.value,
              total,
            ),
        ];
    }
  }

  Widget _bar(String label, int count, int total) {
    final pct = total == 0 ? 0.0 : count / total;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(label)),
              Text('$count (${(pct * 100).round()} %)'),
            ],
          ),
          const SizedBox(height: 3),
          LinearProgressIndicator(value: pct, minHeight: 6),
        ],
      ),
    );
  }
}

/// Nachricht mit dem Link: derselbe persönliche Link wie für die Bewertungen –
/// dort stehen die Formulare.
String formLinkMessage(String name, String token, {required bool isPlayer}) {
  final first = name.trim().split(' ').first;
  final hi = first.isNotEmpty ? 'Hallo $first!' : 'Hallo!';
  final url = isPlayer ? peerRatingLink(token) : coachRatingLink(token);
  return '$hi Bitte fülle das Formular aus. Über deinen persönlichen Link '
      'findest du es unter „Formulare“. Bitte als Lesezeichen speichern und '
      'nicht weitergeben:\n$url';
}
