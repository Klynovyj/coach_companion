import 'dart:convert';

import 'package:coach_companion/models/prep_plan.dart';
import 'package:coach_companion/services/prep_plan_pdf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

/// Anzahl der Seiten-Objekte (`/Type /Page`, nicht `/Pages`) im PDF.
int _pageCount(List<int> bytes) {
  final s = latin1.decode(bytes);
  return RegExp(r'/Type\s*/Page(?!s)').allMatches(s).length;
}

List<PrepPlanEntry> _entries(int n) => [
  for (var i = 0; i < n; i++)
    PrepPlanEntry(
      id: 'e$i',
      date: DateTime(
        2027,
        1,
        14,
      ).add(Duration(days: i * 3)).toString().substring(0, 10),
      time: '19:30',
      anlass: i.isEven ? PrepAnlass.training : PrepAnlass.spiel,
      opponent: i.isEven ? null : 'Gegner $i',
      venue: i.isEven ? null : (i % 4 == 1 ? PrepVenue.home : PrepVenue.away),
      meetTime: '19:15',
      meetLocation: 'Garather SV',
      address: i % 4 == 3 ? 'Frans-Hals Weg 2A, 40724 Hilden' : null,
    ),
];

void main() {
  setUpAll(() async {
    await initializeDateFormatting('de_DE');
  });

  test('Winterplan (13 Termine) passt auf eine Seite', () async {
    final plan = PrepPlan(
      id: 'plan-winter-2027',
      title: 'Vorbereitungsplan Winter',
      subtitle: 'Winter 2027 · Garather SV Herren',
      entries: _entries(13),
    );
    final bytes = await PrepPlanPdf.build(plan: plan, teamName: 'Garather SV');
    expect(_pageCount(bytes), 1);
  });

  test(
    'Auch ein sehr langer Plan bleibt auf einer Seite (verkleinert)',
    () async {
      final plan = PrepPlan(
        id: 'plan-lang',
        title: 'Langer Plan',
        entries: _entries(40),
      );
      final bytes = await PrepPlanPdf.build(plan: plan);
      expect(_pageCount(bytes), 1);
    },
  );
}
