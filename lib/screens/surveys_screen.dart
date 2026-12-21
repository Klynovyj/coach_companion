import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/survey.dart';
import '../state/app_state.dart';
import 'survey_detail_screen.dart';
import 'survey_editor_screen.dart';

/// Formulare: zentrale Liste aller Fragebögen des Teams (wie der
/// Vorbereitungsplan). Antippen öffnet die Auswertung, das Menü bearbeitet,
/// dupliziert oder löscht.
class SurveysScreen extends StatefulWidget {
  const SurveysScreen({super.key});

  @override
  State<SurveysScreen> createState() => _SurveysScreenState();
}

class _SurveysScreenState extends State<SurveysScreen> {
  static const _uuid = Uuid();
  static final _dLong = DateFormat('dd.MM.yyyy', 'de_DE');

  List<SurveyForm> _forms = [];
  bool _loading = true;

  late final AppState _app = context.read<AppState>();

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
    final forms = await _app.surveys();
    if (!mounted) return;
    setState(() {
      _forms = forms;
      _loading = false;
    });
  }

  Future<void> _create() async {
    final now = DateTime.now();
    final f = SurveyForm(
      id: _uuid.v4(),
      title: 'Neues Formular',
      createdAt: now,
      updatedAt: now,
    );
    await _app.saveSurvey(f);
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => SurveyEditorScreen(formId: f.id)),
    );
  }

  /// Kopie mit neuen IDs für Formular und Fragen.
  Future<void> _duplicate(SurveyForm f) async {
    final now = DateTime.now();
    final copy = SurveyForm(
      id: _uuid.v4(),
      title: '${f.title} (Kopie)',
      intro: f.intro,
      audience: f.audience,
      createdAt: now,
      updatedAt: now,
    );
    await _app.saveSurvey(copy);
    final qs = await _app.surveyQuestions(f.id);
    await _app.saveSurveyQuestions(copy.id, [
      for (final q in qs)
        SurveyQuestion(
          id: _uuid.v4(),
          formId: copy.id,
          position: q.position,
          type: q.type,
          prompt: q.prompt,
          options: q.options,
          required: q.required,
          maxPicks: q.maxPicks,
          updatedAt: now,
        ),
    ]);
  }

  Future<void> _delete(SurveyForm f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Formular löschen?'),
        content: Text(
          '„${f.title}“ mit allen Fragen und Antworten wird gelöscht. '
          'Das kann nicht rückgängig gemacht werden.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );
    if (ok == true) await _app.deleteSurvey(f.id);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Formulare')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _create,
        icon: const Icon(Icons.add),
        label: const Text('Neues Formular'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _forms.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Noch keine Formulare.\n'
                  'Lege einen Fragebogen an und schicke ihn per Link an Spieler '
                  'oder Trainer.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              itemCount: _forms.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, i) => _tile(_forms[i]),
            ),
    );
  }

  Widget _tile(SurveyForm f) {
    final scheme = Theme.of(context).colorScheme;
    final parts = [
      f.audience.label,
      if (f.deadline != null) 'Frist ${_dLong.format(f.deadline!)}',
      if (f.archived) 'archiviert',
      if (!f.archived && f.isClosed) 'geschlossen',
    ];
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: scheme.primary.withValues(alpha: 0.12),
          child: Icon(Icons.fact_check_outlined, color: scheme.primary),
        ),
        title: Text(
          f.title.trim().isEmpty ? '(ohne Titel)' : f.title,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(parts.join('  ·  ')),
        trailing: PopupMenuButton<String>(
          onSelected: (v) {
            switch (v) {
              case 'edit':
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => SurveyEditorScreen(formId: f.id),
                  ),
                );
              case 'dup':
                _duplicate(f);
              case 'del':
                _delete(f);
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: Text('Bearbeiten')),
            PopupMenuItem(value: 'dup', child: Text('Duplizieren')),
            PopupMenuItem(
              value: 'del',
              child: Text('Löschen', style: TextStyle(color: Colors.red)),
            ),
          ],
        ),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => SurveyDetailScreen(formId: f.id)),
        ),
      ),
    );
  }
}
