-- stage75: Kapitän je Aufstellung (lineups.captain_player_id).
-- Spieler-ID des Kapitäns für dieses Spiel; null = keiner gewählt. Additiv und
-- nullable, ohne Datenverlust.

alter table public.lineups add column if not exists captain_player_id text;
