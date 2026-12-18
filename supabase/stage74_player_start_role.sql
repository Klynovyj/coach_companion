-- stage74: Stamm-11-Markierung und Rolle der Stamm-11-Spieler in der Cloud.
-- is_starter: bisher nur lokal (fehlte in der Cloud, daher ging die Markierung
-- nicht auf andere Geräte). start_role: eine Position (z.B. RV, ZM, ST), auf
-- der der Stamm-11-Spieler startet. Beides additiv und nullable/Default, ohne
-- Datenverlust.

alter table public.players add column if not exists is_starter integer not null default 0;
alter table public.players add column if not exists start_role text;
