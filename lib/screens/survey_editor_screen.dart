import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/survey.dart';
import '../state/app_state.dart';

/// Editor eines Formulars – Aufbau wie der Vorbereitungsplan: Kopfkarte,
/// Kennzahlen, Fragen als sortierbare Kacheln, Bearbeitungsblatt je Frage.
/// Änderungen werden beim Verlassen gespeichert (und lokal + Cloud gesynct).
class SurveyEditorScreen extends StatefulWidget {
  const SurveyEditorScreen({super.key, required this.formId});

  final String formId;

  @override
  State<SurveyEditorScreen> createState() => _SurveyEditorScreenState();
}

class _SurveyEditorScreenState extends State<SurveyEditorScreen> {
  static const _uuid = Uuid();
  static final _dLong = DateFormat('dd.MM.yyyy', 'de_DE');

  late final AppState _app = context.read<AppState>();
  final _title = TextEditingController();
  final _intro = TextEditingController();

  SurveyForm? _form;
  List<SurveyQuestion> _questions = [];
  SurveyAudience _audience = SurveyAudience.players;
  DateTime? _deadline;
  bool _archived = false;
  int _peopleCount = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    _intro.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final f = (await _app.surveys())
        .where((x) => x.id == widget.formId)
        .firstOrNull;
    if (f == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final qs = await _app.surveyQuestions(f.id);
    if (!mounted) return;
    _title.text = f.title;
    _intro.text = f.intro;
    setState(() {
      _form = f;
      _questions = qs;
      _audience = f.audience;
      _deadline = f.deadline;
      _archived = f.archived;
      _loading = false;
    });
    await _refreshPeople();
  }

  Future<void> _refreshPeople() async {
    final teamId = _app.ownTeam?.id;
    if (teamId == null) return;
    final people = await _app.surveyPeople(teamId, _audience);
    if (mounted) setState(() => _peopleCount = people.length);
  }

  /// Speichert Kopf und Fragen (Reihenfolge = Position in der Liste).
  Future<void> _save() async {
    final f = _form;
    if (f == null) return;
    final now = DateTime.now();
    final updated = f.copyWith(
      title: _title.text.trim(),
      intro: _intro.text.trim(),
      audience: _audience,
      deadline: _deadline,
      clearDeadline: _deadline == null,
      archived: _archived,
      updatedAt: now,
    );
    await _app.saveSurvey(updated);
    await _app.saveSurveyQuestions(f.id, [
      for (var i = 0; i < _questions.length; i++)
        _questions[i].copyWith(position: i, updatedAt: now),
    ]);
    _form = updated;
  }

  Future<void> _pickDeadline() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _deadline ?? now.add(const Duration(days: 7)),
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 3),
      helpText: 'Frist',
    );
    if (d == null) return;
    setState(() => _deadline = DateTime(d.year, d.month, d.day, 23, 59));
  }

  Future<void> _addOrEdit({SurveyQuestion? existing}) async {
    final f = _form;
    if (f == null) return;
    final result = await showModalBottomSheet<SurveyQuestion>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _QuestionSheet(
        formId: f.id,
        questionId: existing?.id ?? _uuid.v4(),
        initial: existing,
      ),
    );
    if (result == null) return;
    setState(() {
      final i = _questions.indexWhere((q) => q.id == result.id);
      if (i >= 0) {
        _questions[i] = result;
      } else {
        _questions.add(result);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Formular')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_form == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Formular')),
        body: const Center(child: Text('Formular nicht gefunden.')),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final required = _questions.where((q) => q.required).length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _save();
        if (context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Formular'),
          actions: [
            IconButton(
              tooltip: 'Speichern',
              icon: const Icon(Icons.check),
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                await _save();
                messenger.showSnackBar(
                  const SnackBar(content: Text('Gespeichert.')),
                );
              },
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _addOrEdit(),
          icon: const Icon(Icons.add),
          label: const Text('Frage hinzufügen'),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
          children: [
            // Kopfkarte
            Card(
              margin: EdgeInsets.zero,
              color: scheme.primaryContainer.withValues(alpha: 0.4),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _title,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Titel',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _intro,
                      minLines: 2,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Einleitung (optional)',
                        hintText: 'Was sollen die Spieler wissen?',
                        border: OutlineInputBorder(),
                        alignLabelWithHint: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SegmentedButton<SurveyAudience>(
                      segments: [
                        for (final a in SurveyAudience.values)
                          ButtonSegment(value: a, label: Text(a.label)),
                      ],
                      selected: {_audience},
                      onSelectionChanged: (s) {
                        setState(() => _audience = s.first);
                        _refreshPeople();
                      },
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _pickDeadline,
                            icon: const Icon(Icons.event, size: 18),
                            label: Text(
                              _deadline == null
                                  ? 'Frist setzen (optional)'
                                  : 'Frist bis ${_dLong.format(_deadline!)}',
                            ),
                          ),
                        ),
                        if (_deadline != null)
                          IconButton(
                            tooltip: 'Frist entfernen',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() => _deadline = null),
                          ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Archiviert'),
                      subtitle: const Text('Keine Abgaben mehr möglich'),
                      value: _archived,
                      onChanged: (v) => setState(() => _archived = v),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            // Kennzahlen
            Row(
              children: [
                Expanded(child: _stat('Fragen', '${_questions.length}')),
                const SizedBox(width: 8),
                Expanded(child: _stat('Pflicht', '$required')),
                const SizedBox(width: 8),
                Expanded(
                  child: _stat(
                    'Zielgruppe',
                    '$_peopleCount ${_audience.label}',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 6),
              child: Text(
                'Fragen (zum Sortieren gedrückt halten)',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: scheme.primary,
                ),
              ),
            ),
            if (_questions.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Noch keine Fragen. Tippe unten auf „Frage hinzufügen“.',
                  textAlign: TextAlign.center,
                ),
              )
            else
              ReorderableListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                itemCount: _questions.length,
                onReorder: (from, to) {
                  setState(() {
                    if (to > from) to -= 1;
                    final q = _questions.removeAt(from);
                    _questions.insert(to, q);
                  });
                },
                itemBuilder: (context, i) => _questionTile(i, _questions[i]),
              ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String label, String value) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          Text(
            value,
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
          ),
          Text(
            label,
            style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
          ),
        ],
      ),
    );
  }

  Widget _questionTile(int index, SurveyQuestion q) {
    final detail = [
      q.type.label,
      if (q.required) 'Pflicht',
      if (q.type.usesOptions) '${q.options.length} Optionen',
      if (q.type == SurveyQuestionType.players && q.maxPicks > 0)
        'max. ${q.maxPicks} Stimmen',
    ].join('  ·  ');
    return Card(
      key: ValueKey(q.id),
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: () => _addOrEdit(existing: q),
        leading: CircleAvatar(
          radius: 14,
          child: Text('${index + 1}', style: const TextStyle(fontSize: 12)),
        ),
        title: Text(
          q.prompt.trim().isEmpty ? '(ohne Frage)' : q.prompt,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(detail),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Löschen',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => setState(() => _questions.removeAt(index)),
            ),
            ReorderableDragStartListener(
              index: index,
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: Icon(Icons.drag_handle),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bearbeitungsblatt einer Frage: Text, Typ, Pflicht, Optionen (eine je Zeile).
class _QuestionSheet extends StatefulWidget {
  const _QuestionSheet({
    required this.formId,
    required this.questionId,
    this.initial,
  });

  final String formId;
  final String questionId;
  final SurveyQuestion? initial;

  @override
  State<_QuestionSheet> createState() => _QuestionSheetState();
}

class _QuestionSheetState extends State<_QuestionSheet> {
  late final TextEditingController _prompt = TextEditingController(
    text: widget.initial?.prompt ?? '',
  );
  late final TextEditingController _options = TextEditingController(
    text: (widget.initial?.options ?? const []).join('\n'),
  );
  late SurveyQuestionType _type =
      widget.initial?.type ?? SurveyQuestionType.choice;
  late bool _required = widget.initial?.required ?? false;
  late final TextEditingController _maxPicks = TextEditingController(
    text: (widget.initial?.maxPicks ?? 0) > 0
        ? '${widget.initial!.maxPicks}'
        : '',
  );
  String? _error;

  @override
  void dispose() {
    _prompt.dispose();
    _options.dispose();
    _maxPicks.dispose();
    super.dispose();
  }

  void _apply() {
    final prompt = _prompt.text.trim();
    final opts = [
      for (final line in _options.text.split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    ];
    if (prompt.isEmpty) {
      setState(() => _error = 'Bitte eine Frage eingeben.');
      return;
    }
    if (_type.usesOptions && opts.length < 2) {
      setState(() => _error = 'Mindestens zwei Antwortmöglichkeiten.');
      return;
    }
    Navigator.pop(
      context,
      SurveyQuestion(
        id: widget.questionId,
        formId: widget.formId,
        position: widget.initial?.position ?? 0,
        type: _type,
        prompt: prompt,
        options: _type.usesOptions ? opts : const [],
        required: _required,
        maxPicks: _type == SurveyQuestionType.players
            ? (int.tryParse(_maxPicks.text.trim()) ?? 0)
            : 0,
        updatedAt: DateTime.now(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.initial == null ? 'Neue Frage' : 'Frage bearbeiten',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _prompt,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Frage',
                border: const OutlineInputBorder(),
                errorText: _error,
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<SurveyQuestionType>(
              initialValue: _type,
              decoration: const InputDecoration(
                labelText: 'Antworttyp',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final t in SurveyQuestionType.values)
                  DropdownMenuItem(value: t, child: Text(t.label)),
              ],
              onChanged: (t) {
                if (t != null) setState(() => _type = t);
              },
            ),
            if (_type == SurveyQuestionType.players) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _maxPicks,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Max. Stimmen pro Person',
                  hintText: 'leer = alle Stimmen erlaubt',
                  helperText:
                      'Kandidaten sind automatisch alle aktiven Spieler des Teams.',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
            if (_type.usesOptions) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _options,
                minLines: 3,
                maxLines: 8,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Antwortmöglichkeiten',
                  hintText: 'Eine je Zeile',
                  border: OutlineInputBorder(),
                  alignLabelWithHint: true,
                ),
              ),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Pflichtfrage'),
              value: _required,
              onChanged: (v) => setState(() => _required = v),
            ),
            const SizedBox(height: 8),
            FilledButton(onPressed: _apply, child: const Text('Übernehmen')),
          ],
        ),
      ),
    );
  }
}
