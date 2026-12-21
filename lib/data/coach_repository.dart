import 'package:sqflite/sqflite.dart';

import '../models/stat_group.dart';
import '../models/stat_template.dart';
import '../models/card_entry.dart';
import '../models/enums.dart';
import '../models/lineup.dart';
import '../models/match.dart';
import '../models/match_event.dart';
import '../models/nomination.dart';
import '../models/player.dart';
import '../models/note_category.dart';
import '../models/player_absence.dart';
import '../models/player_note.dart';
import '../models/player_rating.dart';
import '../models/player_stat.dart';
import '../models/team.dart';
import '../models/team_event.dart';
import '../models/graphic_preset.dart';
import '../models/graphic_settings.dart';
import '../models/match_rating.dart';
import '../models/player_of_month.dart';
import '../models/activity.dart';
import '../models/inbox_message.dart';
import '../models/exercise.dart';
import '../models/training_session.dart';
import '../models/survey.dart';
import '../models/player_talk.dart';
import '../models/scouting.dart';
import '../models/prep_plan.dart';
import '../models/sponsor.dart';
import '../models/todo.dart';
import '../models/todo_topic.dart';
import '../services/player_photos.dart' show kPlayerPhotoKind;
import 'app_database.dart';

/// Spiegel-Haken: wird nach jeder team-relevanten Schreiboperation gerufen,
/// damit AppState die Zeile in die Cloud spiegeln kann. Genau einer von
/// [upsertRow]/[deleteFilter] ist gesetzt: [upsertRow] = volle Spalten-Map
/// (Insert/Update), [deleteFilter] = Spalten-Filter der Löschung.
typedef CloudSyncHook =
    void Function(
      String table,
      Map<String, Object?>? upsertRow,
      Map<String, Object?>? deleteFilter,
    );

/// `kind` eines gelöschten Grafik-Designs (Grabstein, damit andere Geräte es
/// nicht wieder hochladen).
const String kDeletedDesignKind = 'deleted';

/// Einziger Zugang zur Persistenz. Gruppiert nach Entität; jede Entität
/// hat ihr eigenes Datenmodell und ihre eigene Tabelle.
class CoachRepository {
  CoachRepository({AppDatabase? db}) : _appDb = db ?? AppDatabase.instance;

  final AppDatabase _appDb;

  Future<Database> get _db async => _appDb.database;

  /// Von AppState gesetzt; spiegelt Schreibzugriffe in die Cloud. Lesevorgänge
  /// und die Pull-Helfer ([insertRawForPull]/[upsertRawById]) lösen ihn NICHT
  /// aus, damit aus der Cloud geladene Daten nicht zurückgespiegelt werden.
  CloudSyncHook? onCloudSync;

  void _syncUpsert(String table, Map<String, Object?> row) =>
      onCloudSync?.call(table, row, null);
  void _syncDelete(String table, Map<String, Object?> filter) =>
      onCloudSync?.call(table, null, filter);

  /// Fügt eine aus der Cloud geladene Zeile direkt ein (ersetzend, OHNE
  /// Sync-Haken). Nur für den vollständigen Pull/Download nach einem Wipe –
  /// `replace` würde bei Eltern-Tabellen Kinddaten per CASCADE löschen.
  Future<void> insertRawForPull(String table, Map<String, Object?> map) async {
    final db = await _db;
    await db.insert(table, map, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Update-oder-Insert per id OHNE Sync-Haken und OHNE Kaskaden-Löschung
  /// (für den inkrementellen Realtime-Abgleich bestehender Daten).
  Future<void> upsertRawById(String table, Map<String, Object?> map) async {
    final db = await _db;
    final updated = await db.update(
      table,
      map,
      where: 'id = ?',
      whereArgs: [map['id']],
    );
    if (updated == 0) await db.insert(table, map);
  }

  /// Löscht eine Zeile per id (generisch, ohne Sync-Haken) – für den per-Zeile-
  /// Realtime-Abgleich (DELETE eines anderen Geräts übernehmen).
  Future<void> deleteByIdRaw(String table, String id) async {
    final db = await _db;
    await db.delete(table, where: 'id = ?', whereArgs: [id]);
  }

  /// Löscht lokale Zeilen, deren id NICHT in [keepIds] steht (für den Realtime-
  /// Abgleich: in der Cloud gelöschte Datensätze auch lokal entfernen). Der
  /// lokale Cache hält genau ein Team, daher team-weit sicher.
  Future<void> deleteRowsNotIn(String table, List<String> keepIds) async {
    final db = await _db;
    if (keepIds.isEmpty) {
      await db.delete(table);
      return;
    }
    final ph = List.filled(keepIds.length, '?').join(',');
    await db.delete(table, where: 'id NOT IN ($ph)', whereArgs: keepIds);
  }

  /// Echtes Upsert per Primärschlüssel OHNE Löschen: erst UPDATE, sonst INSERT.
  ///
  /// Wichtig für Eltern-Tabellen (teams/players/matches/lineups/team_events):
  /// `ConflictAlgorithm.replace` würde die Zeile löschen und neu einfügen und
  /// dabei via `ON DELETE CASCADE` alle Kinddaten (Events, Nominierungen,
  /// Karten, Notizen, Aufstellungen …) mitlöschen.
  Future<void> _upsertById(String table, Map<String, Object?> map) async {
    final db = await _db;
    final updated = await db.update(
      table,
      map,
      where: 'id = ?',
      whereArgs: [map['id']],
    );
    if (updated == 0) {
      await db.insert(table, map);
    }
    _syncUpsert(table, map);
  }

  /// Löscht eine Zeile per id (lokal) UND spiegelt die Löschung in die Cloud.
  Future<void> _deleteById(String table, String id) async {
    final db = await _db;
    await db.delete(table, where: 'id = ?', whereArgs: [id]);
    _syncDelete(table, {'id': id});
  }

  // -------------------------------------------- Spielankündigungs-Design
  /// Speichert das Design einer Spielankündigung (JSON) je Spiel – lokal UND in
  /// die Cloud gespiegelt (team-weit via `_upsertById`). [id] = `match.id`.
  Future<void> saveAnnouncementDesign(
    String id,
    String? matchId,
    String data, {
    String? title,
    String? kind,
    String? thumb,
  }) async {
    // Gelöschtes Design (Grabstein) nie durch ein noch offenes Fenster
    // wiederbeleben.
    if (await _isDeletedDesign(id)) return;
    await _upsertById('announcement_designs', {
      'id': id,
      'match_id': matchId,
      'data': data,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      // Designer-Felder nur mitschreiben, wenn gesetzt (sonst bleiben sie).
      'title': ?title,
      'kind': ?kind,
      'thumb': ?thumb,
    });
  }

  /// Komplette lokale Design-Zeile (für das erneute Hochladen), oder null.
  Future<Map<String, Object?>?> getAnnouncementDesignRow(String id) async {
    final db = await _db;
    final rows = await db.query(
      'announcement_designs',
      columns: ['id', 'match_id', 'updated_at', 'title', 'kind', 'thumb'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return {...rows.first, 'data': await _readDesignData(id)};
  }

  /// Design-JSON in Stücken lesen: Android liest aus SQLite höchstens ~2 MB
  /// pro Zeile am Stück („Row too big to fit into CursorWindow") – große
  /// Designs (Fotos + Hintergrund) ließen sich sonst gar nicht öffnen.
  Future<String?> _readDesignData(String id) async {
    final db = await _db;
    final meta = await db.rawQuery(
      'SELECT length(data) AS n FROM announcement_designs WHERE id = ?',
      [id],
    );
    if (meta.isEmpty || meta.first['n'] == null) return null;
    final n = (meta.first['n'] as num).toInt();
    const chunk = 400000; // Zeichen (Base64/JSON = 1 Byte je Zeichen)
    final sb = StringBuffer();
    for (var i = 1; i <= n; i += chunk) {
      final r = await db.rawQuery(
        'SELECT substr(data, ?, ?) AS c FROM announcement_designs WHERE id = ?',
        [i, chunk, id],
      );
      if (r.isEmpty) break;
      sb.write(r.first['c'] as String? ?? '');
    }
    return sb.toString();
  }

  /// „Meine Designs": alle Designer-Grafiken (id beginnt mit `designer:`),
  /// neueste zuerst – OHNE das große Design-JSON.
  Future<List<Map<String, Object?>>> listDesignerDesigns() async {
    final db = await _db;
    return db.query(
      'announcement_designs',
      columns: [
        'id',
        'match_id',
        'title',
        'kind',
        'thumb',
        'folder',
        'updated_at',
      ],
      where:
          "id LIKE 'designer:%' AND (kind IS NULL OR kind != '$kDeletedDesignKind')",
      orderBy: 'updated_at DESC',
    );
  }

  Future<bool> _isDeletedDesign(String id) async {
    final db = await _db;
    final rows = await db.query(
      'announcement_designs',
      columns: ['kind'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isNotEmpty && rows.first['kind'] == kDeletedDesignKind;
  }

  /// Designer-Design umbenennen (nur Titel + Zeitstempel; lokal + Cloud).
  Future<void> renameAnnouncementDesign(String id, String title) =>
      _upsertById('announcement_designs', {
        'id': id,
        'title': title,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });

  /// Spielerfoto (Data-URL im Originalformat) speichern – lokal + Cloud. Nutzt
  /// die Design-Tabelle als synchronisierten Bildspeicher; überschreibt auch
  /// einen früheren „Grabstein" (Foto wurde entfernt und neu gesetzt).
  Future<void> savePlayerPhoto(String id, String slot, String data) =>
      _upsertById('announcement_designs', {
        'id': id,
        'match_id': null,
        'data': data,
        'title': slot,
        'kind': kPlayerPhotoKind,
        'thumb': null,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });

  /// Designer-Design in einen eigenen Ordner legen ([folder] = null → zurück
  /// in den automatischen Ordner seiner Vorlage).
  Future<void> setAnnouncementDesignFolder(String id, String? folder) =>
      _upsertById('announcement_designs', {
        'id': id,
        'folder': folder,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });

  /// Design löschen (lokal + Cloud) als „Grabstein": Bilddaten weg, Zeile als
  /// gelöscht markiert und mit NEUEM Zeitstempel synchronisiert. Ein echtes
  /// Löschen würde ein anderes Gerät mit älterer Kopie beim nächsten Abgleich
  /// wieder hochladen (Design taucht wieder auf).
  Future<void> deleteAnnouncementDesign(String id) =>
      _upsertById('announcement_designs', {
        'id': id,
        'data': '',
        'title': 'Gelöscht',
        'kind': kDeletedDesignKind,
        'thumb': null,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });

  /// Zeitstempel (UTC) der lokal gespeicherten Design-Version (oder null).
  Future<DateTime?> getAnnouncementDesignUpdatedAt(String id) async {
    final db = await _db;
    final rows = await db.query(
      'announcement_designs',
      columns: ['updated_at'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return DateTime.tryParse(rows.first['updated_at'] as String? ?? '');
  }

  /// Liefert das gespeicherte Design-JSON eines Spiels (oder null).
  Future<String?> getAnnouncementDesign(String id) => _readDesignData(id);

  // ---------------------------------------------------------------- Settings
  Future<String?> getSetting(String key) async {
    final db = await _db;
    final rows = await db.query(
      'settings',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<void> setSetting(String key, String? value) async {
    final db = await _db;
    await db.insert('settings', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ------------------------------------------------------------------- Teams
  Future<List<Team>> getTeams() async {
    final db = await _db;
    final rows = await db.query('teams', orderBy: 'is_own_team DESC, name ASC');
    return rows.map(Team.fromMap).toList();
  }

  Future<Team?> getTeam(String id) async {
    final db = await _db;
    final rows = await db.query(
      'teams',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : Team.fromMap(rows.first);
  }

  Future<Team?> getOwnTeam() async {
    final db = await _db;
    final rows = await db.query(
      'teams',
      where: 'is_own_team = 1',
      orderBy: 'created_at ASC',
      limit: 1,
    );
    return rows.isEmpty ? null : Team.fromMap(rows.first);
  }

  /// Findet einen Gegner anhand von FuPa-Ref oder normalisiertem Namen.
  Future<Team?> findOpponentTeam({String? fupaRef, String? name}) async {
    final db = await _db;
    if (fupaRef != null && fupaRef.isNotEmpty) {
      final rows = await db.query(
        'teams',
        where: 'is_own_team = 0 AND fupa_ref = ?',
        whereArgs: [fupaRef],
        limit: 1,
      );
      if (rows.isNotEmpty) return Team.fromMap(rows.first);
    }
    if (name != null && name.trim().isNotEmpty) {
      final rows = await db.query(
        'teams',
        where: 'is_own_team = 0 AND LOWER(name) = ?',
        whereArgs: [name.trim().toLowerCase()],
        limit: 1,
      );
      if (rows.isNotEmpty) return Team.fromMap(rows.first);
    }
    return null;
  }

  Future<void> upsertTeam(Team team) => _upsertById('teams', team.toMap());

  /// Leert alle lokalen Teamdaten (Teams → Spieler/Spiele/… via CASCADE).
  /// Für den cloud-first-Cache: lokales Abbild eines Cloud-Teams neu aufbauen.
  Future<void> wipeTeams() async {
    final db = await _db;
    await db.delete('teams');
  }

  Future<void> deleteTeam(String id) async {
    final db = await _db;
    await db.delete('teams', where: 'id = ?', whereArgs: [id]);
  }

  // ----------------------------------------------------------------- Players
  Future<List<Player>> getPlayers(
    String teamId, {
    bool onlyActive = false,
  }) async {
    final db = await _db;
    final rows = await db.query(
      'players',
      where: onlyActive ? 'team_id = ? AND active = 1' : 'team_id = ?',
      whereArgs: [teamId],
      orderBy: 'number IS NULL, number ASC, last_name ASC',
    );
    return rows.map(Player.fromMap).toList();
  }

  Future<Player?> getPlayer(String id) async {
    final db = await _db;
    final rows = await db.query(
      'players',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : Player.fromMap(rows.first);
  }

  Future<void> upsertPlayer(Player player) =>
      _upsertById('players', player.toMap());

  Future<void> deletePlayer(String id) async {
    final db = await _db;
    await db.delete('players', where: 'id = ?', whereArgs: [id]);
  }

  // ----------------------------------------------------------------- Matches
  Future<List<GameMatch>> getMatches(String ownTeamId) async {
    final db = await _db;
    final rows = await db.query(
      'matches',
      where: 'own_team_id = ?',
      whereArgs: [ownTeamId],
      orderBy: 'kickoff IS NULL, kickoff ASC',
    );
    return rows.map(GameMatch.fromMap).toList();
  }

  Future<GameMatch?> getMatch(String id) async {
    final db = await _db;
    final rows = await db.query(
      'matches',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : GameMatch.fromMap(rows.first);
  }

  Future<void> upsertMatch(GameMatch match) =>
      _upsertById('matches', match.toMap());

  Future<void> deleteMatch(String id) async {
    final db = await _db;
    await db.delete('matches', where: 'id = ?', whereArgs: [id]);
  }

  /// Anzahl der Inhalte, die an einem Spiel hängen (Nominierung, Aufstellung,
  /// Ereignisse, Karten, Bewertungen, Notizen, Grafiken). 0 = leeres Spiel,
  /// das als Duplikat gefahrlos entfernt werden kann.
  Future<int> matchContentCount(String matchId) async {
    final db = await _db;
    var n = 0;
    for (final t in const [
      'match_nominations',
      'match_events',
      'card_entries',
      'match_ratings',
      'player_ratings',
      'player_notes',
      'announcement_designs',
    ]) {
      try {
        final r = await db.rawQuery(
          'SELECT COUNT(*) AS c FROM $t WHERE match_id = ?',
          [matchId],
        );
        n += (r.first['c'] as num?)?.toInt() ?? 0;
      } catch (_) {
        // Tabelle fehlt in alter DB – ignorieren.
      }
    }
    // Leere Aufstellungs-Zeilen entstehen schon beim Öffnen – nur Einträge
    // zählen.
    final r = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM lineup_entries e '
      'JOIN lineups l ON l.id = e.lineup_id WHERE l.match_id = ?',
      [matchId],
    );
    n += (r.first['c'] as num?)?.toInt() ?? 0;
    return n;
  }

  // ----------------------------------------------------------------- Lineups
  /// Beste Aufstellung für Anzeige/Live: freigegebene zuerst, sonst die mit den
  /// meisten Einträgen (damit eine leere lokale Zeile die übernommene volle
  /// Aufstellung nicht verdeckt).
  Future<Lineup?> getLineup(String matchId, String teamId) async {
    final db = await _db;
    final rows = await db.rawQuery(
      '''
      SELECT l.* FROM lineups l
      LEFT JOIN (
        SELECT lineup_id, COUNT(*) AS c FROM lineup_entries GROUP BY lineup_id
      ) e ON e.lineup_id = l.id
      WHERE l.match_id = ? AND l.team_id = ?
      ORDER BY l.released DESC, COALESCE(e.c, 0) DESC, l.created_at ASC
      LIMIT 1
    ''',
      [matchId, teamId],
    );
    return rows.isEmpty ? null : Lineup.fromMap(rows.first);
  }

  /// Alle Aufstellungen eines Spiels/Teams in Anzeige-Reihenfolge. Die oberste
  /// (kleinstes sort_index) ist die Start-11.
  Future<List<Lineup>> getLineupsForMatch(String matchId, String teamId) async {
    final db = await _db;
    final rows = await db.query(
      'lineups',
      where: 'match_id = ? AND team_id = ?',
      whereArgs: [matchId, teamId],
      orderBy: 'sort_index ASC, created_at ASC',
    );
    return rows.map(Lineup.fromMap).toList();
  }

  Future<Lineup?> getLineupById(String id) async {
    final db = await _db;
    final rows = await db.query(
      'lineups',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : Lineup.fromMap(rows.first);
  }

  /// Die gültige Start-11 (für Live & Bericht): die oberste Aufstellung
  /// (kleinstes sort_index). Vorschläge zählen nicht. Fallback: beste vorhandene.
  Future<Lineup?> getReleasedLineup(String matchId, String teamId) async {
    final db = await _db;
    final rows = await db.query(
      'lineups',
      where: 'match_id = ? AND team_id = ? AND suggestion_of IS NULL',
      whereArgs: [matchId, teamId],
      orderBy: 'sort_index ASC, created_at ASC',
      limit: 1,
    );
    if (rows.isNotEmpty) return Lineup.fromMap(rows.first);
    return getLineup(matchId, teamId);
  }

  /// Schreibt die Reihenfolge der Aufstellungen neu (0 = oben = Start-11) und
  /// hält das released-Flag synchron (nur die oberste ist freigegeben), damit
  /// Live/Bericht ohne weitere Änderung die Start-11 bekommen.
  Future<void> reorderLineups(
    String matchId,
    String teamId,
    List<String> orderedIds,
  ) async {
    final all = await getLineupsForMatch(matchId, teamId);
    final byId = {for (final l in all) l.id: l};
    for (var i = 0; i < orderedIds.length; i++) {
      final l = byId[orderedIds[i]];
      if (l == null) continue;
      final wantReleased = i == 0;
      if (l.sortIndex != i || l.released != wantReleased) {
        await upsertLineup(l.copyWith(sortIndex: i, released: wantReleased));
      }
    }
  }

  /// Die eigene Aufstellung eines Trainers (createdBy) – oder null.
  Future<Lineup?> getMyLineup(
    String matchId,
    String teamId,
    String? createdBy,
  ) async {
    final db = await _db;
    // WICHTIG: Vorschläge (suggestion_of != null) ausschließen – sonst gilt der
    // eigene Vorschlag zu einer fremden Aufstellung faelschlich als „meine
    // eigene Aufstellung" und „Meine Aufstellung" legt nie eine neue an.
    final where = createdBy == null
        ? 'match_id = ? AND team_id = ? AND created_by IS NULL AND suggestion_of IS NULL'
        : 'match_id = ? AND team_id = ? AND created_by = ? AND suggestion_of IS NULL';
    final args = createdBy == null
        ? [matchId, teamId]
        : [matchId, teamId, createdBy];
    final rows = await db.query(
      'lineups',
      where: where,
      whereArgs: args,
      limit: 1,
    );
    return rows.isEmpty ? null : Lineup.fromMap(rows.first);
  }

  /// Eine (Alt-)Aufstellung ohne Ersteller – zum Übernehmen beim ersten Öffnen.
  /// Vorschläge sind hier ausgenommen (sie sind nie „unbesitzt").
  Future<Lineup?> getUnownedLineup(String matchId, String teamId) async {
    final db = await _db;
    final rows = await db.query(
      'lineups',
      where:
          'match_id = ? AND team_id = ? AND created_by IS NULL AND suggestion_of IS NULL',
      whereArgs: [matchId, teamId],
      limit: 1,
    );
    return rows.isEmpty ? null : Lineup.fromMap(rows.first);
  }

  /// Gibt genau diese Aufstellung frei (released=1) und setzt alle anderen des
  /// Spiels/Teams auf released=0. Änderungen werden gespiegelt.
  Future<void> releaseLineup(
    String lineupId,
    String matchId,
    String teamId,
  ) async {
    final all = await getLineupsForMatch(matchId, teamId);
    for (final l in all) {
      final want = l.id == lineupId;
      if (l.released != want) await upsertLineup(l.copyWith(released: want));
    }
  }

  Future<void> upsertLineup(Lineup lineup) =>
      _upsertById('lineups', lineup.toMap());

  /// Vorschläge zu einer Aufstellung (suggestion_of = lineupId).
  Future<List<Lineup>> getSuggestionsFor(String lineupId) async {
    final db = await _db;
    final rows = await db.query(
      'lineups',
      where: 'suggestion_of = ?',
      whereArgs: [lineupId],
      orderBy: 'created_at ASC',
    );
    return rows.map(Lineup.fromMap).toList();
  }

  /// Mein Vorschlag zu einer Aufstellung – oder null.
  Future<Lineup?> getMySuggestionOf(String lineupId, String? createdBy) async {
    final db = await _db;
    final where = createdBy == null
        ? 'suggestion_of = ? AND created_by IS NULL'
        : 'suggestion_of = ? AND created_by = ?';
    final args = createdBy == null ? [lineupId] : [lineupId, createdBy];
    final rows = await db.query(
      'lineups',
      where: where,
      whereArgs: args,
      limit: 1,
    );
    return rows.isEmpty ? null : Lineup.fromMap(rows.first);
  }

  /// Löscht eine Aufstellung (per id) inkl. Einträge – lokal + Cloud.
  Future<void> deleteLineupById(String id) async {
    final db = await _db;
    final entries = await getLineupEntries(id);
    await db.delete('lineups', where: 'id = ?', whereArgs: [id]);
    _syncDelete('lineups', {'id': id});
    for (final e in entries) {
      _syncDelete('lineup_entries', {'id': e.id});
    }
  }

  /// Löscht die Aufstellung eines Teams für ein Spiel (inkl. Einträge).
  Future<void> deleteLineup(String matchId, String teamId) async {
    final db = await _db;
    await db.delete(
      'lineups',
      where: 'match_id = ? AND team_id = ?',
      whereArgs: [matchId, teamId],
    );
    _syncDelete('lineups', {'match_id': matchId, 'team_id': teamId});
  }

  /// Löscht alle Nominierungen eines Spiels.
  Future<void> deleteNominationsForMatch(String matchId) async {
    final db = await _db;
    await db.delete(
      'match_nominations',
      where: 'match_id = ?',
      whereArgs: [matchId],
    );
    _syncDelete('match_nominations', {'match_id': matchId});
  }

  Future<List<LineupEntry>> getLineupEntries(String lineupId) async {
    final db = await _db;
    final rows = await db.query(
      'lineup_entries',
      where: 'lineup_id = ?',
      whereArgs: [lineupId],
      orderBy: 'order_index ASC',
    );
    return rows.map(LineupEntry.fromMap).toList();
  }

  /// Ersetzt die Einträge einer Aufstellung. Lokal atomar; der Cloud-Spiegel
  /// löscht NUR tatsächlich entfernte Einträge gezielt (statt Bulk-Delete nach
  /// lineup_id) und upsertet die aktuellen. So kann eine nachlaufende DELETE-
  /// Anfrage nicht die frisch eingefügten Einträge wieder entfernen (Race →
  /// leere Aufstellung bei allen); die Ziele der Deletes/Upserts sind disjunkt.
  Future<void> replaceLineupEntries(
    String lineupId,
    List<LineupEntry> entries,
  ) async {
    final db = await _db;
    final old = await getLineupEntries(lineupId);
    final keep = {for (final e in entries) e.id};
    final removed = [
      for (final e in old)
        if (!keep.contains(e.id)) e.id,
    ];
    await db.transaction((txn) async {
      for (final id in removed) {
        await txn.delete('lineup_entries', where: 'id = ?', whereArgs: [id]);
      }
      for (final e in entries) {
        await txn.insert(
          'lineup_entries',
          e.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
    for (final id in removed) {
      _syncDelete('lineup_entries', {'id': id});
    }
    for (final e in entries) {
      _syncUpsert('lineup_entries', e.toMap());
    }
  }

  // ------------------------------------------------------------------ Events
  Future<List<MatchEvent>> getEvents(String matchId) async {
    final db = await _db;
    final rows = await db.query(
      'match_events',
      where: 'match_id = ?',
      whereArgs: [matchId],
      orderBy: 'minute ASC, created_at ASC',
    );
    return rows.map(MatchEvent.fromMap).toList();
  }

  /// Alle Ereignisse aller Spiele (für die Saison-Gesamtstatistik). Der lokale
  /// Cache hält genau ein Team, daher gehören alle Ereignisse zu unseren Spielen.
  Future<List<MatchEvent>> getAllEvents() async {
    final db = await _db;
    final rows = await db.query('match_events');
    return rows.map(MatchEvent.fromMap).toList();
  }

  Future<void> upsertEvent(MatchEvent event) async {
    final db = await _db;
    await db.insert(
      'match_events',
      event.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteEvent(String id) async {
    final db = await _db;
    await db.delete('match_events', where: 'id = ?', whereArgs: [id]);
  }

  /// Löscht alle Ereignisse eines Spiels und die daran verknüpften Karten.
  Future<void> resetMatchEvents(String matchId) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.rawDelete(
        'DELETE FROM card_entries WHERE match_event_id IN '
        '(SELECT id FROM match_events WHERE match_id = ?)',
        [matchId],
      );
      await txn.delete(
        'match_events',
        where: 'match_id = ?',
        whereArgs: [matchId],
      );
    });
  }

  /// Alle Spiel-Ereignisse eines Spielers (als Schütze oder Vorlagengeber),
  /// über alle Spiele hinweg.
  Future<List<MatchEvent>> getPlayerMatchEvents(String playerId) async {
    final db = await _db;
    final rows = await db.query(
      'match_events',
      where: 'player_id = ? OR assist_player_id = ?',
      whereArgs: [playerId, playerId],
      orderBy: 'created_at DESC',
    );
    return rows.map(MatchEvent.fromMap).toList();
  }

  /// Erwähnte Spieler eines Ereignisses setzen (ersetzt vorhandene).
  Future<void> setEventMentions(String eventId, List<String> playerIds) async {
    final db = await _db;
    final unique = playerIds.toSet();
    await db.transaction((txn) async {
      await txn.delete(
        'event_mentions',
        where: 'event_id = ?',
        whereArgs: [eventId],
      );
      for (final pid in unique) {
        await txn.insert('event_mentions', {
          'event_id': eventId,
          'player_id': pid,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });
    _syncDelete('event_mentions', {'event_id': eventId});
    for (final pid in unique) {
      _syncUpsert('event_mentions', {'event_id': eventId, 'player_id': pid});
    }
  }

  /// Kommentare, in denen der Spieler erwähnt wurde.
  Future<List<MatchEvent>> getMentionComments(String playerId) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT e.* FROM match_events e '
      'JOIN event_mentions m ON m.event_id = e.id '
      'WHERE m.player_id = ? AND e.type = ? '
      'ORDER BY e.created_at DESC',
      [playerId, MatchEventType.comment.storageKey],
    );
    return rows.map(MatchEvent.fromMap).toList();
  }

  /// Zählt die Tore je Team für ein Spiel (Grundlage des Spielstands).
  Future<Map<String, int>> goalCountByTeam(String matchId) async {
    final db = await _db;
    // Tore und verwandelte Elfmeter zählen für den Spielstand.
    final rows = await db.rawQuery(
      'SELECT team_id, COUNT(*) AS c FROM match_events '
      'WHERE match_id = ? AND type IN (?, ?) GROUP BY team_id',
      [
        matchId,
        MatchEventType.goal.storageKey,
        MatchEventType.penalty.storageKey,
      ],
    );
    return {for (final r in rows) r['team_id'] as String: r['c'] as int};
  }

  // ----------------------------------------------------------------- Ratings
  Future<List<PlayerRating>> getRatings(String matchId) async {
    final db = await _db;
    final rows = await db.query(
      'player_ratings',
      where: 'match_id = ?',
      whereArgs: [matchId],
    );
    return rows.map(PlayerRating.fromMap).toList();
  }

  Future<void> upsertRating(PlayerRating rating) async {
    final db = await _db;
    await db.insert(
      'player_ratings',
      rating.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _syncUpsert('player_ratings', rating.toMap());
  }

  Future<void> deleteRating(String id) async {
    final db = await _db;
    await db.delete('player_ratings', where: 'id = ?', whereArgs: [id]);
    _syncDelete('player_ratings', {'id': id});
  }

  /// Entfernt verwaiste Bewertungen ohne Benutzer (zählen nicht, verfälschen den
  /// Schnitt). Gibt die Anzahl gelöschter Zeilen zurück. Ohne Cloud-Sync.
  Future<int> deleteNullUserRatings() async {
    final db = await _db;
    return db.delete(
      'player_ratings',
      where: "user_id IS NULL OR user_id = ''",
    );
  }

  /// Bewertungen eines Spielers je Spiel: matchId -> Schnitt (über alle Benutzer).
  Future<Map<String, double>> ratingsByPlayer(String playerId) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT match_id, AVG(rating) AS a FROM player_ratings '
      'WHERE player_id = ? GROUP BY match_id',
      [playerId],
    );
    return {
      for (final r in rows) r['match_id'] as String: (r['a'] as num).toDouble(),
    };
  }

  /// Vollständige Bewertungen eines Spielers je Spiel (inkl. Kommentar). Mit
  /// [userId] nur die Zeilen dieses Benutzers (für die eigene Bearbeitung).
  Future<Map<String, PlayerRating>> ratingsFullByPlayer(
    String playerId, {
    String? userId,
  }) async {
    final db = await _db;
    final where = userId == null
        ? 'player_id = ?'
        : 'player_id = ? AND user_id = ?';
    final args = userId == null ? [playerId] : [playerId, userId];
    final rows = await db.query(
      'player_ratings',
      where: where,
      whereArgs: args,
    );
    return {
      for (final r in rows) r['match_id'] as String: PlayerRating.fromMap(r),
    };
  }

  /// Schnitt + Anzahl je Spieler für EIN Spiel (über alle Benutzer).
  Future<Map<String, (double, int)>> ratingAveragesForMatch(
    String matchId,
  ) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT player_id AS pid, AVG(rating) AS a, COUNT(*) AS c '
      'FROM player_ratings WHERE match_id = ? GROUP BY player_id',
      [matchId],
    );
    return {
      for (final r in rows)
        r['pid'] as String: ((r['a'] as num).toDouble(), (r['c'] as int?) ?? 0),
    };
  }

  // ------------------------------------------------- Spiel-Gesamtbewertung
  Future<List<MatchRating>> getMatchRatings(String matchId) async {
    final db = await _db;
    final rows = await db.query(
      'match_ratings',
      where: 'match_id = ?',
      whereArgs: [matchId],
    );
    return rows.map(MatchRating.fromMap).toList();
  }

  Future<void> upsertMatchRating(MatchRating r) =>
      _upsertById('match_ratings', r.toMap());

  // -------------------------------------------------- Spieler des Monats
  /// Schnitt + Anzahl je Spieler für einen Kalendermonat („YYYY-MM"), über alle
  /// Benutzer, anhand des Spieldatums (matches.kickoff).
  Future<Map<String, (double, int)>> ratingAveragesForTeamInMonth(
    String teamId,
    String yearMonth,
  ) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT r.player_id AS pid, AVG(r.rating) AS a, COUNT(*) AS c '
      'FROM player_ratings r '
      'JOIN players p ON p.id = r.player_id '
      'JOIN matches m ON m.id = r.match_id '
      'WHERE p.team_id = ? AND substr(m.kickoff,1,7) = ? '
      'GROUP BY r.player_id',
      [teamId, yearMonth],
    );
    return {
      for (final r in rows)
        r['pid'] as String: ((r['a'] as num).toDouble(), (r['c'] as int?) ?? 0),
    };
  }

  /// Monate (YYYY-MM, neueste zuerst), in denen bewertete Spiele liegen.
  Future<List<String>> monthsWithRatings(String teamId) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT DISTINCT substr(m.kickoff,1,7) AS ym '
      'FROM player_ratings r '
      'JOIN players p ON p.id = r.player_id '
      'JOIN matches m ON m.id = r.match_id '
      'WHERE p.team_id = ? AND m.kickoff IS NOT NULL '
      'ORDER BY ym DESC',
      [teamId],
    );
    return [for (final r in rows) r['ym'] as String];
  }

  Future<List<PlayerOfMonth>> getPlayersOfMonth() async {
    final db = await _db;
    final rows = await db.query('player_of_month', orderBy: 'year_month DESC');
    return rows.map(PlayerOfMonth.fromMap).toList();
  }

  Future<void> upsertPlayerOfMonth(PlayerOfMonth p) =>
      _upsertById('player_of_month', p.toMap());

  Future<void> deletePlayerOfMonth(String id) async {
    final db = await _db;
    await db.delete('player_of_month', where: 'id = ?', whereArgs: [id]);
    _syncDelete('player_of_month', {'id': id});
  }

  /// Gesamt-Bewertung eines Spielers: (Durchschnitt, Anzahl). Durchschnitt
  /// ist null, wenn noch keine Bewertung vorliegt.
  Future<(double?, int)> ratingAverage(String playerId) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT AVG(rating) AS a, COUNT(*) AS c FROM player_ratings '
      'WHERE player_id = ?',
      [playerId],
    );
    final c = (rows.first['c'] as int?) ?? 0;
    final a = (rows.first['a'] as num?)?.toDouble();
    return (c == 0 ? null : a, c);
  }

  /// Schnitt + Anzahl eines Spielers in einem Monat (YYYY-MM) – nach Spieldatum.
  Future<(double?, int)> ratingAverageInMonth(
    String playerId,
    String yearMonth,
  ) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT AVG(r.rating) AS a, COUNT(*) AS c FROM player_ratings r '
      'JOIN matches m ON m.id = r.match_id '
      'WHERE r.player_id = ? AND substr(m.kickoff,1,7) = ?',
      [playerId, yearMonth],
    );
    final c = (rows.first['c'] as int?) ?? 0;
    final a = (rows.first['a'] as num?)?.toDouble();
    return (c == 0 ? null : a, c);
  }

  /// Durchschnittsbewertung aller Spieler eines Teams: pid -> (Schnitt, Anzahl).
  Future<Map<String, (double, int)>> ratingAveragesForTeam(
    String teamId,
  ) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT r.player_id AS pid, AVG(r.rating) AS a, COUNT(*) AS c '
      'FROM player_ratings r JOIN players p ON p.id = r.player_id '
      'WHERE p.team_id = ? GROUP BY r.player_id',
      [teamId],
    );
    return {
      for (final r in rows)
        r['pid'] as String: ((r['a'] as num).toDouble(), (r['c'] as int?) ?? 0),
    };
  }

  // ------------------------------------------------------------ Player stats
  Future<List<PlayerStat>> getStats(String teamId) async {
    final db = await _db;
    final rows = await db.query(
      'player_stats',
      where: 'team_id = ?',
      whereArgs: [teamId],
    );
    return rows.map(PlayerStat.fromMap).toList();
  }

  /// Ersetzt die Statistik eines Teams atomar (ein Import = ein Stand).
  Future<void> replaceStats(String teamId, List<PlayerStat> stats) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.delete(
        'player_stats',
        where: 'team_id = ?',
        whereArgs: [teamId],
      );
      for (final s in stats) {
        await txn.insert('player_stats', s.toMap());
      }
    });
  }

  // -------------------------------------------------------------- Activities
  /// Schreibt einen Aktivitäts-Eintrag (lokal + Cloud-Spiegelung über den
  /// Sync-Haken) und hält die Tabelle schlank (nur die neuesten behalten).
  Future<void> addActivity(Activity a) async {
    await _upsertById('activities', a.toMap());
    await _pruneActivities();
  }

  /// Die neuesten Aktivitäten (für den Start-Feed), neueste zuerst.
  Future<List<Activity>> recentActivities({int limit = 30}) async {
    final db = await _db;
    final rows = await db.query(
      'activities',
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return rows.map(Activity.fromMap).toList();
  }

  /// Behält nur die neuesten [keep] Einträge (lokaler Cache soll nicht wachsen).
  Future<void> _pruneActivities({int keep = 200}) async {
    final db = await _db;
    await db.execute(
      'DELETE FROM activities WHERE id NOT IN '
      '(SELECT id FROM activities ORDER BY created_at DESC LIMIT ?)',
      [keep],
    );
  }

  // -------------------------------------------------------- Trainings-Planer
  Future<List<Exercise>> getExercises() async {
    final db = await _db;
    final rows = await db.query('exercises', orderBy: 'updated_at DESC');
    return rows.map(Exercise.fromMap).toList();
  }

  Future<Exercise?> getExercise(String id) async {
    final db = await _db;
    final rows = await db.query('exercises', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Exercise.fromMap(rows.first);
  }

  Future<void> upsertExercise(Exercise e) =>
      _upsertById('exercises', e.toMap());

  Future<void> deleteExercise(String id) => _deleteById('exercises', id);

  Future<List<TrainingSession>> getTrainingSessions() async {
    final db = await _db;
    final rows = await db.query('training_sessions', orderBy: 'date DESC');
    return rows.map(TrainingSession.fromMap).toList();
  }

  Future<void> upsertTrainingSession(TrainingSession s) =>
      _upsertById('training_sessions', s.toMap());

  Future<void> deleteTrainingSession(String id) async {
    for (final it in await getSessionItems(id)) {
      await _deleteById('session_items', it.id);
    }
    await _deleteById('training_sessions', id);
  }

  Future<List<SessionItem>> getSessionItems(String sessionId) async {
    final db = await _db;
    final rows = await db.query(
      'session_items',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'order_index ASC',
    );
    return rows.map(SessionItem.fromMap).toList();
  }

  Future<void> upsertSessionItem(SessionItem i) =>
      _upsertById('session_items', i.toMap());

  Future<void> deleteSessionItem(String id) => _deleteById('session_items', id);

  // ---------------------------------------------------------- Formulare
  Future<List<SurveyForm>> getSurveys() async {
    final db = await _db;
    final rows = await db.query('forms', orderBy: 'created_at DESC');
    return rows.map(SurveyForm.fromMap).toList();
  }

  Future<void> upsertSurvey(SurveyForm f) =>
      _upsertById('forms', f.toMap());

  /// Löscht ein Formular samt Fragen, Abgaben und Antworten (lokal + Cloud).
  Future<void> deleteSurvey(String id) async {
    final db = await _db;
    await db.delete('form_answers', where: 'form_id = ?', whereArgs: [id]);
    await db.delete('form_responses', where: 'form_id = ?', whereArgs: [id]);
    await db.delete('form_questions', where: 'form_id = ?', whereArgs: [id]);
    await _deleteById('forms', id);
  }

  Future<List<SurveyQuestion>> getSurveyQuestions(String formId) async {
    final db = await _db;
    final rows = await db.query(
      'form_questions',
      where: 'form_id = ?',
      whereArgs: [formId],
      orderBy: 'position ASC',
    );
    return rows.map(SurveyQuestion.fromMap).toList();
  }

  /// Ersetzt alle Fragen eines Formulars (Reihenfolge/Typ/Text geändert,
  /// entfernte Fragen werden in der Cloud gelöscht).
  Future<void> replaceSurveyQuestions(
    String formId,
    List<SurveyQuestion> questions,
  ) async {
    final db = await _db;
    final keep = {for (final q in questions) q.id};
    final old = await db.query(
      'form_questions',
      columns: ['id'],
      where: 'form_id = ?',
      whereArgs: [formId],
    );
    for (final r in old) {
      final id = r['id'] as String;
      if (!keep.contains(id)) await _deleteById('form_questions', id);
    }
    for (final q in questions) {
      await _upsertById('form_questions', q.toMap());
    }
  }

  Future<List<SurveyResponse>> getSurveyResponses(String formId) async {
    final db = await _db;
    final rows = await db.query(
      'form_responses',
      where: 'form_id = ?',
      whereArgs: [formId],
      orderBy: 'submitted_at DESC',
    );
    return rows.map(SurveyResponse.fromMap).toList();
  }

  Future<List<SurveyAnswer>> getSurveyAnswers(String formId) async {
    final db = await _db;
    final rows = await db.query(
      'form_answers',
      where: 'form_id = ?',
      whereArgs: [formId],
    );
    return rows.map(SurveyAnswer.fromMap).toList();
  }

  // ----------------------------------------------------------------- Inbox
  /// Meine Posteingang-Einträge (lokal nur die eigenen), neueste zuerst.
  Future<List<InboxMessage>> getInbox({int limit = 100}) async {
    final db = await _db;
    final rows = await db.query(
      'inbox',
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return rows.map(InboxMessage.fromMap).toList();
  }

  /// Anzahl ungelesener Einträge.
  Future<int> unreadInboxCount() async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM inbox WHERE read_at IS NULL',
    );
    return (rows.first['c'] as int?) ?? 0;
  }

  /// Markiert einen Eintrag als gelesen (Cloud-Spiegelung über den Sync-Haken).
  Future<void> markInboxRead(String id) async {
    final db = await _db;
    final rows = await db.query('inbox', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return;
    final msg = InboxMessage.fromMap(rows.first);
    if (!msg.unread) return;
    await _upsertById('inbox', msg.copyWith(readAt: DateTime.now()).toMap());
  }

  /// Markiert alle ungelesenen Einträge als gelesen.
  Future<void> markAllInboxRead() async {
    final db = await _db;
    final rows = await db.query('inbox', where: 'read_at IS NULL');
    final now = DateTime.now();
    for (final r in rows) {
      await _upsertById(
        'inbox',
        InboxMessage.fromMap(r).copyWith(readAt: now).toMap(),
      );
    }
  }

  // ------------------------------------------------------------- Nominations
  Future<List<Nomination>> getNominations(String matchId) async {
    final db = await _db;
    final rows = await db.query(
      'match_nominations',
      where: 'match_id = ?',
      whereArgs: [matchId],
    );
    return rows.map(Nomination.fromMap).toList();
  }

  Future<void> upsertNomination(Nomination nomination) async {
    final db = await _db;
    await db.insert(
      'match_nominations',
      nomination.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _syncUpsert('match_nominations', nomination.toMap());
  }

  Future<void> deleteNomination(String matchId, String playerId) async {
    final db = await _db;
    await db.delete(
      'match_nominations',
      where: 'match_id = ? AND player_id = ?',
      whereArgs: [matchId, playerId],
    );
    _syncDelete('match_nominations', {
      'match_id': matchId,
      'player_id': playerId,
    });
  }

  // ------------------------------------------------------------------- Cards
  Future<List<CardEntry>> getCards(String playerId) async {
    final db = await _db;
    final rows = await db.query(
      'card_entries',
      where: 'player_id = ?',
      whereArgs: [playerId],
      orderBy: 'date DESC',
    );
    return rows.map(CardEntry.fromMap).toList();
  }

  Future<void> upsertCard(CardEntry card) async {
    final db = await _db;
    await db.insert(
      'card_entries',
      card.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _syncUpsert('card_entries', card.toMap());
  }

  Future<void> deleteCard(String id) async {
    final db = await _db;
    await db.delete('card_entries', where: 'id = ?', whereArgs: [id]);
    _syncDelete('card_entries', {'id': id});
  }

  /// Löscht die zu einem Live-Ereignis gehörende Karte (falls vorhanden).
  Future<void> deleteCardByEvent(String matchEventId) async {
    final db = await _db;
    await db.delete(
      'card_entries',
      where: 'match_event_id = ?',
      whereArgs: [matchEventId],
    );
    _syncDelete('card_entries', {'match_event_id': matchEventId});
  }

  /// Kartenzahl je Spieler eines Teams, als Map playerId -> {type: count}.
  Future<Map<String, Map<CardType, int>>> cardCountsForTeam(
    String teamId,
  ) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT c.player_id AS pid, c.type AS type, COUNT(*) AS c '
      'FROM card_entries c JOIN players p ON p.id = c.player_id '
      'WHERE p.team_id = ? GROUP BY c.player_id, c.type',
      [teamId],
    );
    final out = <String, Map<CardType, int>>{};
    for (final r in rows) {
      final pid = r['pid'] as String;
      final type = CardType.fromKey(r['type'] as String?);
      out.putIfAbsent(pid, () => {})[type] = r['c'] as int;
    }
    return out;
  }

  // ------------------------------------------------------------- Player notes
  Future<List<PlayerNote>> getNotes(String playerId) async {
    final db = await _db;
    final rows = await db.query(
      'player_notes',
      where: 'player_id = ?',
      whereArgs: [playerId],
      orderBy: 'created_at DESC',
    );
    return rows.map(PlayerNote.fromMap).toList();
  }

  Future<void> upsertNote(PlayerNote note) async {
    final db = await _db;
    await db.insert(
      'player_notes',
      note.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _syncUpsert('player_notes', note.toMap());
  }

  Future<void> deleteNote(String id) async {
    final db = await _db;
    await db.delete('player_notes', where: 'id = ?', whereArgs: [id]);
    _syncDelete('player_notes', {'id': id});
  }

  /// Neuester Notiz-/Kommentartext je Spieler eines Teams (für Gegner-Scouting).
  Future<Map<String, String>> commentsForTeam(String teamId) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT n.player_id AS pid, n.text AS txt FROM player_notes n '
      'JOIN players p ON p.id = n.player_id '
      'WHERE p.team_id = ? ORDER BY n.created_at DESC',
      [teamId],
    );
    final out = <String, String>{};
    for (final r in rows) {
      out.putIfAbsent(r['pid'] as String, () => r['txt'] as String);
    }
    return out;
  }

  // -------------------------------------------------------- Note categories
  Future<List<NoteCategory>> getNoteCategories() async {
    final db = await _db;
    final rows = await db.query(
      'note_categories',
      orderBy: 'sort_order ASC, name ASC',
    );
    return rows.map(NoteCategory.fromMap).toList();
  }

  Future<void> upsertNoteCategory(NoteCategory cat) =>
      _upsertById('note_categories', cat.toMap());

  /// Löscht eine Rubrik und entkoppelt alle Notizen, die sie nutzen
  /// (Notizen bleiben erhalten, landen aber unter „Ohne Rubrik").
  Future<void> deleteNoteCategory(String id) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.update(
        'player_notes',
        {'category_id': null},
        where: 'category_id = ?',
        whereArgs: [id],
      );
      await txn.delete('note_categories', where: 'id = ?', whereArgs: [id]);
    });
    _syncDelete('note_categories', {'id': id});
  }

  // ---------------------------------------------------------- Scout markers
  Future<Set<String>> getMarkers(String playerId) async {
    final db = await _db;
    final rows = await db.query(
      'player_markers',
      columns: ['marker'],
      where: 'player_id = ?',
      whereArgs: [playerId],
    );
    return {for (final r in rows) r['marker'] as String};
  }

  /// Marker aller Spieler eines Teams: playerId -> Menge der Marker-Keys.
  Future<Map<String, Set<String>>> markersForTeam(String teamId) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT m.player_id AS pid, m.marker AS marker '
      'FROM player_markers m JOIN players p ON p.id = m.player_id '
      'WHERE p.team_id = ?',
      [teamId],
    );
    final out = <String, Set<String>>{};
    for (final r in rows) {
      out.putIfAbsent(r['pid'] as String, () => {}).add(r['marker'] as String);
    }
    return out;
  }

  Future<void> setMarker(String playerId, String marker) async {
    final db = await _db;
    await db.insert('player_markers', {
      'player_id': playerId,
      'marker': marker,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> removeMarker(String playerId, String marker) async {
    final db = await _db;
    await db.delete(
      'player_markers',
      where: 'player_id = ? AND marker = ?',
      whereArgs: [playerId, marker],
    );
  }

  // ----------------------------------------------------------------- To-Dos
  /// Aktive To-Dos (nicht archiviert): offene zuerst, dann nach Fälligkeit
  /// (frühestes zuerst, ohne Datum zuletzt), sonst nach Anlagedatum.
  Future<List<Todo>> getTodos() async {
    final db = await _db;
    final rows = await db.query(
      'todos',
      where: 'archived = 0',
      orderBy:
          'done ASC, (due_date IS NULL) ASC, due_date ASC, created_at DESC',
    );
    return rows.map(Todo.fromMap).toList();
  }

  /// Archivierte To-Dos (zuletzt erledigte/angelegte zuerst).
  Future<List<Todo>> getArchivedTodos() async {
    final db = await _db;
    final rows = await db.query(
      'todos',
      where: 'archived = 1',
      orderBy: 'completed_at DESC, created_at DESC',
    );
    return rows.map(Todo.fromMap).toList();
  }

  Future<int> openTodoCount() async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM todos WHERE done = 0 AND archived = 0',
    );
    return (rows.first['c'] as int?) ?? 0;
  }

  Future<void> upsertTodo(Todo todo) => _upsertById('todos', todo.toMap());

  Future<void> deleteTodo(String id) async {
    final db = await _db;
    await db.delete('todos', where: 'id = ?', whereArgs: [id]);
    _syncDelete('todos', {'id': id});
  }

  // ----------------------------------------------------- Aufgaben-Themen
  Future<List<TodoTopic>> getTodoTopics() async {
    final db = await _db;
    final rows = await db.query(
      'todo_topics',
      orderBy: 'sort_order ASC, created_at ASC',
    );
    return rows.map(TodoTopic.fromMap).toList();
  }

  Future<void> upsertTodoTopic(TodoTopic topic) =>
      _upsertById('todo_topics', topic.toMap());

  /// Löscht ein Thema; zugeordnete Aufgaben werden auf „ohne Thema" gesetzt.
  Future<void> deleteTodoTopic(String id) async {
    final db = await _db;
    await db.update(
      'todos',
      {'topic_id': null},
      where: 'topic_id = ?',
      whereArgs: [id],
    );
    await db.delete('todo_topics', where: 'id = ?', whereArgs: [id]);
    _syncDelete('todo_topics', {'id': id});
  }

  // ------------------------------------------------------ Vorbereitungspläne
  /// Alle Vorbereitungspläne (zuletzt bearbeitete zuerst).
  Future<List<PrepPlan>> getPrepPlans() async {
    final db = await _db;
    final rows = await db.query('prep_plans', orderBy: 'updated_at DESC');
    return [for (final r in rows) ?PrepPlan.fromRow(r)];
  }

  Future<void> upsertPrepPlan(PrepPlan p) =>
      _upsertById('prep_plans', p.toRow());

  Future<void> deletePrepPlan(String id) async {
    final db = await _db;
    await db.delete('prep_plans', where: 'id = ?', whereArgs: [id]);
    _syncDelete('prep_plans', {'id': id});
  }

  // ------------------------------------------------- Statistik-Baukasten
  Future<List<StatGroup>> getStatGroups() async {
    final db = await _db;
    final rows = await db.query('stat_groups', orderBy: 'name COLLATE NOCASE');
    return [for (final r in rows) ?StatGroup.fromRow(r)];
  }

  Future<void> upsertStatGroup(StatGroup g) =>
      _upsertById('stat_groups', g.toRow());

  Future<void> deleteStatGroup(String id) => _deleteById('stat_groups', id);

  Future<List<StatTemplate>> getStatTemplates() async {
    final db = await _db;
    final rows = await db.query(
      'stat_templates',
      orderBy: 'name COLLATE NOCASE',
    );
    return [for (final r in rows) ?StatTemplate.fromRow(r)];
  }

  Future<void> upsertStatTemplate(StatTemplate t) =>
      _upsertById('stat_templates', t.toRow());

  Future<void> deleteStatTemplate(String id) =>
      _deleteById('stat_templates', id);

  // ------------------------------------------------------------- Sponsoren
  /// Sponsoren (teamweit) – Haupt-Sponsor zuerst, dann nach Reihenfolge.
  Future<List<Sponsor>> getSponsors() async {
    final db = await _db;
    final rows = await db.query(
      'sponsors',
      orderBy: 'is_main DESC, sort_order ASC, name ASC',
    );
    return rows.map(Sponsor.fromMap).toList();
  }

  Future<void> upsertSponsor(Sponsor s) => _upsertById('sponsors', s.toMap());

  Future<void> deleteSponsor(String id) async {
    final db = await _db;
    await db.delete('sponsors', where: 'id = ?', whereArgs: [id]);
    _syncDelete('sponsors', {'id': id});
  }

  // --------------------------------------------------- Startelf-Grafik-Stil
  /// Die (einzige) Grafik-Einstellung des aktiven Teams, oder null.
  Future<GraphicSettings?> getGraphicSettings() async {
    final db = await _db;
    final rows = await db.query('graphic_settings', limit: 1);
    return rows.isEmpty ? null : GraphicSettings.fromMap(rows.first);
  }

  Future<void> saveGraphicSettings(GraphicSettings s) async {
    final db = await _db;
    // Singleton je Team: evtl. alte Zeile mit anderer id lokal entfernen (ohne
    // Sync, damit keine fremde Cloud-Zeile gelöscht wird).
    await db.delete('graphic_settings', where: 'id != ?', whereArgs: [s.id]);
    await _upsertById('graphic_settings', s.toMap()); // Hook → Cloud-Upsert
  }

  // ------------------------------------------- Hintergrund-Vorlagen (Presets)
  Future<List<GraphicPreset>> getGraphicPresets() async {
    final db = await _db;
    final rows = await db.query('graphic_presets', orderBy: 'created_at DESC');
    return rows.map(GraphicPreset.fromMap).toList();
  }

  Future<void> upsertGraphicPreset(GraphicPreset p) =>
      _upsertById('graphic_presets', p.toMap()); // Hook → Cloud-Upsert

  Future<void> deleteGraphicPreset(String id) async {
    final db = await _db;
    await db.delete('graphic_presets', where: 'id = ?', whereArgs: [id]);
    _syncDelete('graphic_presets', {'id': id}); // Hook → Cloud-Delete
  }

  // --------------------------------------------------- Spielergespräche
  Future<List<PlayerTalk>> getTalks() async {
    final db = await _db;
    final rows = await db.query('player_talks', orderBy: 'scheduled_at DESC');
    return rows.map(PlayerTalk.fromMap).toList();
  }

  Future<List<PlayerTalk>> getTalksForPlayer(String playerId) async {
    final db = await _db;
    final rows = await db.query(
      'player_talks',
      where: 'player_id = ?',
      whereArgs: [playerId],
      orderBy: 'scheduled_at DESC',
    );
    return rows.map(PlayerTalk.fromMap).toList();
  }

  Future<void> upsertTalk(PlayerTalk talk) =>
      _upsertById('player_talks', talk.toMap());

  Future<void> deleteTalk(String id) async {
    final db = await _db;
    await db.delete('player_talks', where: 'id = ?', whereArgs: [id]);
    _syncDelete('player_talks', {'id': id});
  }

  // --------------------------------------------------------------- Scouting
  Future<List<ScoutPlayer>> getScoutPlayers() async {
    final db = await _db;
    final rows = await db.query('scouting', orderBy: 'created_at DESC');
    return rows.map(ScoutPlayer.fromMap).toList();
  }

  Future<ScoutPlayer?> getScoutPlayer(String id) async {
    final db = await _db;
    final rows = await db.query(
      'scouting',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : ScoutPlayer.fromMap(rows.first);
  }

  Future<void> upsertScoutPlayer(ScoutPlayer p) =>
      _upsertById('scouting', p.toMap());

  Future<void> deleteScoutPlayer(String id) async {
    final db = await _db;
    // Verlaufs-/Notiz-Einträge mitnehmen (lokal + Cloud).
    final entries = await getScoutEntries(id);
    await db.delete('scouting', where: 'id = ?', whereArgs: [id]);
    _syncDelete('scouting', {'id': id});
    for (final e in entries) {
      await db.delete('scouting_entries', where: 'id = ?', whereArgs: [e.id]);
      _syncDelete('scouting_entries', {'id': e.id});
    }
  }

  Future<List<ScoutEntry>> getScoutEntries(String scoutId) async {
    final db = await _db;
    final rows = await db.query(
      'scouting_entries',
      where: 'scout_id = ?',
      whereArgs: [scoutId],
      orderBy: 'entry_date DESC, created_at DESC',
    );
    return rows.map(ScoutEntry.fromMap).toList();
  }

  Future<void> upsertScoutEntry(ScoutEntry e) =>
      _upsertById('scouting_entries', e.toMap());

  Future<void> deleteScoutEntry(String id) async {
    final db = await _db;
    await db.delete('scouting_entries', where: 'id = ?', whereArgs: [id]);
    _syncDelete('scouting_entries', {'id': id});
  }

  // ------------------------------------------------------------ Absences
  Future<List<PlayerAbsence>> getAbsences(String playerId) async {
    final db = await _db;
    final rows = await db.query(
      'player_absences',
      where: 'player_id = ?',
      whereArgs: [playerId],
      orderBy: 'from_date DESC',
    );
    return rows.map(PlayerAbsence.fromMap).toList();
  }

  Future<void> upsertAbsence(PlayerAbsence a) =>
      _upsertById('player_absences', a.toMap());

  /// Alle Abwesenheiten der Spieler eines Teams, optional nach Status.
  Future<List<PlayerAbsence>> absencesForTeam(
    String teamId, {
    PlayerStatus? status,
  }) async {
    final db = await _db;
    final args = <Object?>[teamId];
    var sql =
        'SELECT a.* FROM player_absences a '
        'JOIN players p ON p.id = a.player_id WHERE p.team_id = ?';
    if (status != null) {
      sql += ' AND a.status = ?';
      args.add(status.storageKey);
    }
    final rows = await db.rawQuery(sql, args);
    return rows.map(PlayerAbsence.fromMap).toList();
  }

  Future<void> deleteAbsence(String id) async {
    final db = await _db;
    await db.delete('player_absences', where: 'id = ?', whereArgs: [id]);
    _syncDelete('player_absences', {'id': id});
  }

  // ------------------------------------------------------------- Team events
  Future<List<TeamEvent>> getTeamEvents(String teamId) async {
    final db = await _db;
    final rows = await db.query(
      'team_events',
      where: 'team_id = ?',
      whereArgs: [teamId],
      orderBy: 'date ASC',
    );
    return rows.map(TeamEvent.fromMap).toList();
  }

  Future<TeamEvent?> getTeamEvent(String id) async {
    final db = await _db;
    final rows = await db.query(
      'team_events',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : TeamEvent.fromMap(rows.first);
  }

  Future<void> upsertTeamEvent(TeamEvent event) =>
      _upsertById('team_events', event.toMap());

  Future<void> deleteTeamEvent(String id) async {
    final db = await _db;
    await db.delete('team_events', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<EventAttendance>> getEventAttendance(String eventId) async {
    final db = await _db;
    final rows = await db.query(
      'event_attendance',
      where: 'event_id = ?',
      whereArgs: [eventId],
    );
    return rows.map(EventAttendance.fromMap).toList();
  }

  Future<void> upsertEventAttendance(EventAttendance a) async {
    final db = await _db;
    await db.insert(
      'event_attendance',
      a.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteEventAttendance(String eventId, String playerId) async {
    final db = await _db;
    await db.delete(
      'event_attendance',
      where: 'event_id = ? AND player_id = ?',
      whereArgs: [eventId, playerId],
    );
  }
}
