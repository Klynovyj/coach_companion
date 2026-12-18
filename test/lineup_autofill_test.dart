import 'package:coach_companion/models/player.dart';
import 'package:coach_companion/services/lineup_autofill.dart';
import 'package:flutter_test/flutter_test.dart';

/// Slot-Labels für 4-4-2 (TW + 4 ABW + 4 MIT + 2 ANG), wie `slotsForFormation`.
const _slots = [
  'TW',
  'ABW',
  'ABW',
  'ABW',
  'ABW',
  'MIT',
  'MIT',
  'MIT',
  'MIT',
  'ANG',
  'ANG',
];

Player _p(
  String id, {
  int? number,
  bool starter = false,
  String? role,
  List<String> positions = const [],
}) => Player(
  id: id,
  teamId: 't1',
  firstName: id,
  lastName: 'Test',
  number: number,
  isStarter: starter,
  startRole: role,
  positions: positions,
  createdAt: DateTime(2026),
);

void main() {
  group('autofillLineup', () {
    test('Startrolle bestimmt den Feldplatz', () {
      final r = autofillLineup(
        nominated: [
          _p('tw', number: 1, starter: true, role: 'TW'),
          _p('st', number: 9, starter: true, role: 'ST'),
          _p('rv', number: 2, starter: true, role: 'RV'),
        ],
        slotLabels: _slots,
      );
      expect(r.slotOf['tw'], 0);
      expect(_slots[r.slotOf['st']!], 'ANG');
      expect(_slots[r.slotOf['rv']!], 'ABW');
      expect(r.bench, isEmpty);
    });

    test('Ohne Startrolle greift „Kann spielen“ als Ausweich', () {
      final r = autofillLineup(
        nominated: [
          _p('zm', number: 8, starter: true, positions: const ['ZM']),
        ],
        slotLabels: _slots,
      );
      expect(_slots[r.slotOf['zm']!], 'MIT');
    });

    test('Nicht-Stammspieler kommen alle auf die Bank', () {
      final r = autofillLineup(
        nominated: [
          _p('s1', number: 1, starter: true, role: 'TW'),
          _p('b1', number: 12),
          _p('b2', number: 13),
        ],
        slotLabels: _slots,
      );
      expect(r.slotOf.keys, ['s1']);
      expect(r.bench, containsAll(['b1', 'b2']));
      expect(r.bench, hasLength(2));
    });

    test('Überzählige Stammspieler (über 11 Plätze) landen auf der Bank', () {
      final starters = [
        for (var i = 1; i <= 12; i++)
          _p('s$i', number: i, starter: true, role: 'MIT'),
      ];
      final r = autofillLineup(nominated: starters, slotLabels: _slots);
      expect(r.slotOf, hasLength(11));
      expect(r.bench, hasLength(1));
      expect(r.bench.single, 's12');
    });

    test('Ohne Nominierte gibt es nichts zu verteilen', () {
      final r = autofillLineup(nominated: const [], slotLabels: _slots);
      expect(r.slotOf, isEmpty);
      expect(r.bench, isEmpty);
    });
  });
}
