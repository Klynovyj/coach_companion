-- Stufe 73: Trainings-Planung im Browser (Trainer-Link wie bei den Bewertungen).
-- Zugang nur ueber coach_rating_links.token (Trainer, kein Spieler-Link).
-- Alle Schreibzugriffe bleiben im Team des Links. Spalten wie in der App:
-- Listen und Skizze als JSON-Text, Flags als integer, Zeitstempel als Text.
-- Voraussetzung: Stufe 35 (Tabellen), Stufe 36 (Flags), Stufe 60 (coach_rating_links).
-- Im Supabase SQL-Editor ausfuehren (idempotent).
--
-- Berechtigung: Alle Trainer des Teams sehen und aendern alle Uebungen und
-- Einheiten. Jede Einheit merkt sich, welcher Trainer sie angelegt hat
-- (created_by), das wird beim Aendern nicht ueberschrieben.

alter table public.training_sessions
  add column if not exists created_by text;

-- Stand des Teams: alle Uebungen, Einheiten und Einheiten-Positionen.
create or replace function public.training_web_state(p_token text)
returns jsonb language plpgsql security definer stable
set search_path = public as $$
declare
  l public.coach_rating_links;
begin
  select * into l from public.coach_rating_links where token = p_token;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  return jsonb_build_object(
    'ok', true,
    'name', l.name,
    'team', (select name from public.teams where id = l.team_id),
    'exercises', coalesce((select jsonb_agg(to_jsonb(e) order by e.title)
        from public.exercises e where e.team_id = l.team_id), '[]'::jsonb),
    'sessions', coalesce((select jsonb_agg(to_jsonb(s) order by s.date desc)
        from public.training_sessions s where s.team_id = l.team_id), '[]'::jsonb),
    'items', coalesce((select jsonb_agg(to_jsonb(i) order by i.session_id, i.order_index)
        from public.session_items i where i.team_id = l.team_id), '[]'::jsonb)
  );
end; $$;

-- Uebung anlegen oder aendern (Upsert per id). Fremde Uebungen bleiben unberuehrt.
create or replace function public.training_web_save_exercise(p_token text, p jsonb)
returns jsonb language plpgsql security definer volatile
set search_path = public as $$
declare
  l public.coach_rating_links;
  eid text := nullif(p->>'id', '');
  ts text := to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"');
  cats text;
  vids text;
  diag text;
  n int;
begin
  select * into l from public.coach_rating_links where token = p_token;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  if eid is null then
    return jsonb_build_object('ok', false, 'error', 'bad_id');
  end if;
  cats := case when jsonb_typeof(p->'categories') = 'array'
            and jsonb_array_length(p->'categories') > 0
            then (p->'categories')::text end;
  vids := case when jsonb_typeof(p->'video_links') = 'array'
            and jsonb_array_length(p->'video_links') > 0
            then (p->'video_links')::text end;
  diag := case when jsonb_typeof(p->'diagram') = 'object'
            then (p->'diagram')::text end;

  insert into public.exercises as x (
    id, team_id, title, categories, aufbau, ablauf, coaching_points, varianten,
    min_players, needs_goalkeeper, goalkeepers, duration_min, material,
    diagram, video_links, sketch_photo, source, created_by, created_at,
    updated_at, favorite, archived)
  values (
    eid, l.team_id, coalesce(p->>'title', ''), cats,
    coalesce(p->>'aufbau', ''), coalesce(p->>'ablauf', ''),
    coalesce(p->>'coaching_points', ''), coalesce(p->>'varianten', ''),
    (p->>'min_players')::int, coalesce((p->>'needs_goalkeeper')::int, 0),
    (p->>'goalkeepers')::int, (p->>'duration_min')::int,
    coalesce(p->>'material', ''), diag, vids, p->>'sketch_photo',
    coalesce(p->>'source', 'manual'), coalesce(p->>'created_by', l.name),
    coalesce(p->>'created_at', ts), ts,
    coalesce((p->>'favorite')::int, 0), coalesce((p->>'archived')::int, 0))
  on conflict (id) do update set
    title = excluded.title,
    categories = excluded.categories,
    aufbau = excluded.aufbau,
    ablauf = excluded.ablauf,
    coaching_points = excluded.coaching_points,
    varianten = excluded.varianten,
    min_players = excluded.min_players,
    needs_goalkeeper = excluded.needs_goalkeeper,
    goalkeepers = excluded.goalkeepers,
    duration_min = excluded.duration_min,
    material = excluded.material,
    diagram = excluded.diagram,
    video_links = excluded.video_links,
    sketch_photo = excluded.sketch_photo,
    updated_at = excluded.updated_at,
    favorite = excluded.favorite,
    archived = excluded.archived
  where x.team_id = l.team_id;
  get diagnostics n = row_count;
  if n = 0 then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  return jsonb_build_object('ok', true, 'id', eid, 'updated_at', ts);
end; $$;

-- Uebung loeschen. Eine Uebung, die in einer Einheit steckt, bleibt stehen
-- (sonst fehlen Positionen in der Einheit) – dann ist Archivieren der Weg.
create or replace function public.training_web_delete_exercise(p_token text, p_id text)
returns jsonb language plpgsql security definer volatile
set search_path = public as $$
declare
  l public.coach_rating_links;
  n int;
begin
  select * into l from public.coach_rating_links where token = p_token;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  if exists (select 1 from public.session_items
             where exercise_id = p_id and team_id = l.team_id) then
    return jsonb_build_object('ok', false, 'error', 'in_use');
  end if;
  delete from public.exercises where id = p_id and team_id = l.team_id;
  get diagnostics n = row_count;
  if n = 0 then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  return jsonb_build_object('ok', true);
end; $$;

-- Einheit anlegen oder aendern. p_items = Positionen in Reihenfolge; sie werden
-- komplett ersetzt. Fehler rollen die ganze Einheit zurueck.
create or replace function public.training_web_save_session(
  p_token text, p jsonb, p_items jsonb)
returns jsonb language plpgsql security definer volatile
set search_path = public as $$
declare
  l public.coach_rating_links;
  sid text := nullif(p->>'id', '');
  ts text := to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"');
  cats text;
  it jsonb;
  n int;
begin
  select * into l from public.coach_rating_links where token = p_token;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  if sid is null then
    return jsonb_build_object('ok', false, 'error', 'bad_id');
  end if;
  if jsonb_typeof(coalesce(p_items, '[]'::jsonb)) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'bad_items');
  end if;
  cats := case when jsonb_typeof(p->'categories') = 'array'
            and jsonb_array_length(p->'categories') > 0
            then (p->'categories')::text end;

  insert into public.training_sessions as s (
    id, team_id, date, field_players, goalkeepers, categories, note,
    created_at, archived, created_by)
  values (
    sid, l.team_id, coalesce(p->>'date', ts),
    coalesce((p->>'field_players')::int, 0), coalesce((p->>'goalkeepers')::int, 0),
    cats, coalesce(p->>'note', ''), coalesce(p->>'created_at', ts),
    coalesce((p->>'archived')::int, 0), coalesce(p->>'created_by', l.name))
  on conflict (id) do update set
    date = excluded.date,
    field_players = excluded.field_players,
    goalkeepers = excluded.goalkeepers,
    categories = excluded.categories,
    note = excluded.note,
    archived = excluded.archived
  where s.team_id = l.team_id;
  get diagnostics n = row_count;
  if n = 0 then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;

  delete from public.session_items where session_id = sid and team_id = l.team_id;
  for it in select value from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) loop
    if nullif(it->>'id', '') is null or nullif(it->>'exercise_id', '') is null then
      raise exception 'bad_item';
    end if;
    if not exists (select 1 from public.exercises
                   where id = it->>'exercise_id' and team_id = l.team_id) then
      raise exception 'bad_exercise';
    end if;
    insert into public.session_items (
      id, team_id, session_id, exercise_id, order_index, duration_min, note)
    values (
      it->>'id', l.team_id, sid, it->>'exercise_id',
      coalesce((it->>'order_index')::int, 0), (it->>'duration_min')::int,
      coalesce(it->>'note', ''));
  end loop;
  return jsonb_build_object('ok', true, 'id', sid, 'updated_at', ts);
end; $$;

-- Einheit loeschen (mit ihren Positionen).
create or replace function public.training_web_delete_session(p_token text, p_id text)
returns jsonb language plpgsql security definer volatile
set search_path = public as $$
declare
  l public.coach_rating_links;
  n int;
begin
  select * into l from public.coach_rating_links where token = p_token;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  delete from public.session_items where session_id = p_id and team_id = l.team_id;
  delete from public.training_sessions where id = p_id and team_id = l.team_id;
  get diagnostics n = row_count;
  if n = 0 then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  return jsonb_build_object('ok', true);
end; $$;

revoke all on function public.training_web_state(text) from public;
revoke all on function public.training_web_save_exercise(text, jsonb) from public;
revoke all on function public.training_web_delete_exercise(text, text) from public;
revoke all on function public.training_web_save_session(text, jsonb, jsonb) from public;
revoke all on function public.training_web_delete_session(text, text) from public;
grant execute on function public.training_web_state(text) to anon, authenticated;
grant execute on function public.training_web_save_exercise(text, jsonb) to anon, authenticated;
grant execute on function public.training_web_delete_exercise(text, text) to anon, authenticated;
grant execute on function public.training_web_save_session(text, jsonb, jsonb) to anon, authenticated;
grant execute on function public.training_web_delete_session(text, text) to anon, authenticated;
