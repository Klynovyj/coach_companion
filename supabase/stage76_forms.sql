-- stage76: Formular-Modul (Umfragen/Fragebögen für Spieler und Trainer).
-- Trainer legen Formulare an (Fragen mit Typ, Optionen, Pflicht); jede Person
-- bekommt ihren bestehenden persönlichen Link (peer_rating_links für Spieler,
-- coach_rating_links für Trainer) und füllt darüber aus. Antworten werden
-- namentlich ausgewertet (Trainer sehen alles).
--
-- Additiv: neue Tabellen + neue Funktionen, nichts Bestehendes wird geändert.

-- ------------------------------------------------------------------ Tabellen
create table if not exists public.forms (
  id text primary key,
  team_id uuid not null references public.teams(id) on delete cascade,
  title text not null default '',
  intro text not null default '',
  audience text not null default 'players'
    check (audience in ('players', 'coaches')),
  deadline timestamptz,
  archived integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists idx_forms_team on public.forms(team_id);

create table if not exists public.form_questions (
  id text primary key,
  form_id text not null references public.forms(id) on delete cascade,
  team_id uuid not null references public.teams(id) on delete cascade,
  position integer not null default 0,
  type text not null
    check (type in ('choice', 'multi', 'scale', 'yesno', 'number', 'text', 'players')),
  prompt text not null default '',
  options text not null default '[]', -- JSON-Array als Text (wie andere Tabellen)
  required integer not null default 0,
  max_picks integer not null default 0, -- Wahl „Spieler wählen“: max. Stimmen (0 = alle)
  updated_at timestamptz not null default now()
);
create index if not exists idx_form_questions_form on public.form_questions(form_id);

create table if not exists public.form_responses (
  id text primary key,
  form_id text not null references public.forms(id) on delete cascade,
  team_id uuid not null references public.teams(id) on delete cascade,
  respondent_id text not null,
  respondent_name text not null default '',
  submitted_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (form_id, respondent_id)
);
create index if not exists idx_form_responses_form on public.form_responses(form_id);

create table if not exists public.form_answers (
  id text primary key,
  response_id text not null references public.form_responses(id) on delete cascade,
  form_id text not null references public.forms(id) on delete cascade,
  question_id text not null references public.form_questions(id) on delete cascade,
  team_id uuid not null references public.teams(id) on delete cascade,
  value text not null default 'null', -- JSON-Wert als Text
  updated_at timestamptz not null default now(),
  unique (response_id, question_id)
);
create index if not exists idx_form_answers_response on public.form_answers(response_id);

-- ------------------------------------------------------------------ RLS
alter table public.forms enable row level security;
alter table public.form_questions enable row level security;
alter table public.form_responses enable row level security;
alter table public.form_answers enable row level security;

drop policy if exists "trainer forms" on public.forms;
create policy "trainer forms" on public.forms
  for all using (public.is_team_trainer(team_id))
  with check (public.is_team_trainer(team_id));

drop policy if exists "trainer form questions" on public.form_questions;
create policy "trainer form questions" on public.form_questions
  for all using (public.is_team_trainer(team_id))
  with check (public.is_team_trainer(team_id));

drop policy if exists "trainer form responses" on public.form_responses;
create policy "trainer form responses" on public.form_responses
  for all using (public.is_team_trainer(team_id))
  with check (public.is_team_trainer(team_id));

drop policy if exists "trainer form answers" on public.form_answers;
create policy "trainer form answers" on public.form_answers
  for all using (public.is_team_trainer(team_id))
  with check (public.is_team_trainer(team_id));

-- ------------------------------------------- Identität über den Persönlichen Link
-- Ein Token gehört entweder einem Spieler (peer_rating_links) oder einem
-- Trainer (coach_rating_links). Nur intern von den RPCs unten genutzt.
create or replace function public.form_identity(p_token text)
returns table(kind text, team_id uuid, respondent_id text, respondent_name text)
language sql security definer stable
set search_path = public as $$
  select 'players'::text, l.team_id, l.player_id,
         coalesce((select trim(p.first_name || ' ' || p.last_name)
                     from public.players p
                    where p.id::text = l.player_id), '')
    from public.peer_rating_links l
   where l.token = p_token
  union all
  select 'coaches'::text, c.team_id, c.rater_id, c.name
    from public.coach_rating_links c
   where c.token = p_token
$$;
revoke all on function public.form_identity(text) from public, anon, authenticated;

-- ------------------------------------------------------ Webseite (anon, Token)
-- Alle Formulare, die für diesen Link offen oder abgeschlossen sind, mit dem
-- eigenen Status (ausgefüllt / offen / geschlossen).
create or replace function public.form_portal(p_token text)
returns jsonb language plpgsql security definer stable
set search_path = public as $$
declare
  me record;
  team_name text;
  result jsonb;
begin
  select * into me from public.form_identity(p_token) limit 1;
  if not found then
    raise exception 'Link ungültig oder abgelaufen';
  end if;
  select t.name into team_name from public.teams t where t.id = me.team_id;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', f.id,
           'title', f.title,
           'intro', f.intro,
           'deadline', f.deadline,
           'closed', (f.archived = 1 or (f.deadline is not null and f.deadline < now())),
           'done', (r.id is not null),
           'submitted_at', r.submitted_at
         ) order by f.created_at desc), '[]'::jsonb)
    into result
    from public.forms f
    left join public.form_responses r
      on r.form_id = f.id and r.respondent_id = me.respondent_id
   where f.team_id = me.team_id
     and f.archived = 0
     and f.audience = me.kind;

  return jsonb_build_object(
    'name', me.respondent_name,
    'team', coalesce(team_name, ''),
    'kind', me.kind,
    'forms', result
  );
end $$;

-- Ein Formular mit Fragen und den bisherigen eigenen Antworten.
create or replace function public.form_fill(p_token text, p_form text)
returns jsonb language plpgsql security definer stable
set search_path = public as $$
declare
  me record;
  f public.forms;
  qs jsonb;
  ans jsonb;
  cands jsonb;
begin
  select * into me from public.form_identity(p_token) limit 1;
  if not found then
    raise exception 'Link ungültig oder abgelaufen';
  end if;
  select * into f from public.forms
   where id = p_form and team_id = me.team_id and audience = me.kind
     and archived = 0;
  if not found then
    raise exception 'Formular nicht gefunden';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', q.id,
           'position', q.position,
           'type', q.type,
           'prompt', q.prompt,
           'options', q.options::jsonb,
           'required', q.required = 1,
           'max_picks', q.max_picks
         ) order by q.position), '[]'::jsonb)
    into qs
    from public.form_questions q
   where q.form_id = f.id;

  -- Kandidaten für „Spieler wählen“: aktiver Kader (ohne Inaktive).
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', p.id::text,
           'name', trim(p.first_name || ' ' || p.last_name),
           'number', p.number
         ) order by p.number nulls last, p.last_name), '[]'::jsonb)
    into cands
    from public.players p
   where p.team_id = f.team_id
     and p.active
     and coalesce(p.status, '') <> 'inaktiv';

  select coalesce(jsonb_object_agg(a.question_id, a.value::jsonb), '{}'::jsonb)
    into ans
    from public.form_answers a
    join public.form_responses r on r.id = a.response_id
   where r.form_id = f.id and r.respondent_id = me.respondent_id;

  return jsonb_build_object(
    'form', jsonb_build_object(
      'id', f.id,
      'title', f.title,
      'intro', f.intro,
      'deadline', f.deadline,
      'closed', (f.archived = 1 or (f.deadline is not null and f.deadline < now()))
    ),
    'questions', qs,
    'answers', ans,
    'candidates', cands,
    'name', me.respondent_name
  );
end $$;

-- Abgabe (oder Änderung bis zur Frist). p_answers = { question_id: value }.
create or replace function public.form_submit(
  p_token text, p_form text, p_answers jsonb)
returns jsonb language plpgsql security definer volatile
set search_path = public as $$
declare
  me record;
  f public.forms;
  qq record;
  rid text;
  val jsonb;
begin
  select * into me from public.form_identity(p_token) limit 1;
  if not found then
    raise exception 'Link ungültig oder abgelaufen';
  end if;
  select * into f from public.forms
   where id = p_form and team_id = me.team_id and audience = me.kind
     and archived = 0;
  if not found then
    raise exception 'Formular nicht gefunden';
  end if;
  if f.deadline is not null and f.deadline < now() then
    raise exception 'Die Frist ist abgelaufen';
  end if;

  -- Pflichtfelder und Stimmenzahl prüfen.
  for qq in select * from public.form_questions where form_id = f.id loop
    val := coalesce(p_answers -> qq.id, 'null'::jsonb);
    if qq.required = 1 and (val is null or val = 'null'::jsonb
        or val = '{}'::jsonb or val = '""'::jsonb or val = '[]'::jsonb) then
      raise exception 'Pflichtfeld fehlt: %', qq.prompt;
    end if;
    if qq.type = 'players' and jsonb_typeof(val) = 'array' then
      if qq.max_picks > 0 and jsonb_array_length(val) > qq.max_picks then
        raise exception 'Zu viele Stimmen bei „%“ (max. %)', qq.prompt, qq.max_picks;
      end if;
    end if;
  end loop;

  insert into public.form_responses
    (id, form_id, team_id, respondent_id, respondent_name, submitted_at, updated_at)
  values
    (gen_random_uuid()::text, f.id, me.team_id, me.respondent_id,
     me.respondent_name, now(), now())
  on conflict (form_id, respondent_id) do update
    set respondent_name = excluded.respondent_name,
        submitted_at = now(), updated_at = now()
  returning id into rid;

  -- Antworten ersetzen (nur Fragen dieses Formulars).
  delete from public.form_answers where response_id = rid;
  insert into public.form_answers
    (id, response_id, form_id, question_id, team_id, value, updated_at)
  select gen_random_uuid()::text, rid, f.id, fq.id, me.team_id,
         (p_answers -> fq.id)::text, now()
    from public.form_questions fq
   where fq.form_id = f.id
     and p_answers ? fq.id
     and p_answers -> fq.id is not null
     and p_answers -> fq.id <> 'null'::jsonb;

  return jsonb_build_object('ok', true, 'response_id', rid);
end $$;

grant execute on function public.form_portal(text) to anon, authenticated;
grant execute on function public.form_fill(text, text) to anon, authenticated;
grant execute on function public.form_submit(text, text, jsonb) to anon, authenticated;
