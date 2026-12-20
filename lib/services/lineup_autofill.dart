import '../models/enums.dart';
import '../models/player.dart';
import 'stats_engine.dart' show positionGroupOf;

/// Kapitän einer Aufstellung. Der gespeicherte Wert gilt, solange der Spieler
/// zu [candidates] gehört (nominiert bzw. wählbar). Sonst fällt er auf den
/// Team-Kapitän zurück, falls der nominiert ist. Sonst null.
String? resolveLineupCaptain({
  required String? stored,
  required List<Player> teamPlayers,
  required List<Player> candidates,
}) {
  final ids = {for (final p in candidates) p.id};
  if (stored != null && ids.contains(stored)) return stored;
  for (final p in teamPlayers) {
    if (p.captainRole == CaptainRole.captain && ids.contains(p.id)) {
      return p.id;
    }
  }
  return null;
}

/// Höchstens so viele Spieler pro Team dürfen als Stammelf markiert sein.
const int kMaxStarterFlags = 11;

/// Ergebnis der Vorbefüllung einer Aufstellung.
class LineupAutofill {
  const LineupAutofill({required this.slotOf, required this.bench});

  /// Spieler-ID → Index des Feldplatzes (Index in der Slot-Liste).
  final Map<String, int> slotOf;

  /// Übrige nominierte Spieler (Nicht-Stammspieler, überzählige Stammspieler).
  final List<String> bench;
}

/// Feldplatz-Label (aus `slotsForFormation`) → Positionsgruppe.
const Map<String, String> _labelGroup = {
  'TW': 'pos:tw',
  'ABW': 'pos:abw',
  'MIT': 'pos:mf',
  'ANG': 'pos:st',
};

/// Positionsgruppe der gewählten Startrolle (oder null).
String? _roleGroup(Player p) {
  final r = p.startRole;
  if (r == null || r.trim().isEmpty) return null;
  return positionGroupOf([r], null);
}

/// Alle Positionsgruppen, auf denen der Spieler spielen kann („Kann spielen“).
Set<String> _playGroups(Player p) {
  final out = <String>{};
  for (final raw in p.positions) {
    final g = positionGroupOf([raw], null);
    if (g != null) out.add(g);
  }
  return out;
}

/// Verteilt die nominierten Stammspieler auf die Feldplätze und setzt alle
/// übrigen nominierten Spieler auf die Ersatzbank.
///
/// Reihenfolge je freiem Platz (Slot-Reihenfolge, Trikotnummer zuerst):
/// 1. Stammspieler, deren gewählte Startrolle auf den Platz passt.
/// 2. Stammspieler, die auf dem Platz spielen können („Kann spielen“).
/// 3. Übrige Stammspieler auf irgendeinen freien Platz.
/// Was danach noch übrig ist, kommt auf die Bank.
///
/// [slotLabels] sind die Labels der Plätze in Slot-Reihenfolge (TW, ABW, MIT, ANG).
LineupAutofill autofillLineup({
  required List<Player> nominated,
  required List<String> slotLabels,
}) {
  final starters = nominated.where((p) => p.isStarter).toList()
    ..sort(_byNumber);
  final others = nominated.where((p) => !p.isStarter).toList()..sort(_byNumber);

  final slotOf = <String, int>{};
  final pending = [...starters];
  final free = List<bool>.filled(slotLabels.length, true);

  void place(int slot, int pendingIndex) {
    slotOf[pending[pendingIndex].id] = slot;
    free[slot] = false;
    pending.removeAt(pendingIndex);
  }

  // 1) Gewählte Startrolle.
  for (var i = 0; i < slotLabels.length && pending.isNotEmpty; i++) {
    if (!free[i]) continue;
    final group = _labelGroup[slotLabels[i]];
    final idx = pending.indexWhere((p) => _roleGroup(p) == group);
    if (idx >= 0) place(i, idx);
  }

  // 2) Ausweich: Kann spielen auf dem Platz.
  for (var i = 0; i < slotLabels.length && pending.isNotEmpty; i++) {
    if (!free[i]) continue;
    final group = _labelGroup[slotLabels[i]];
    final idx = pending.indexWhere((p) => _playGroups(p).contains(group));
    if (idx >= 0) place(i, idx);
  }

  // 3) Rest auf freie Plätze.
  for (var i = 0; i < slotLabels.length && pending.isNotEmpty; i++) {
    if (!free[i]) continue;
    place(i, 0);
  }

  // 4) Alles andere (inkl. überzählige Stammspieler) auf die Bank.
  final bench = [for (final p in pending) p.id, for (final p in others) p.id];

  return LineupAutofill(slotOf: slotOf, bench: bench);
}

int _byNumber(Player a, Player b) {
  final na = a.number ?? 999;
  final nb = b.number ?? 999;
  if (na != nb) return na.compareTo(nb);
  return a.fullName.compareTo(b.fullName);
}
