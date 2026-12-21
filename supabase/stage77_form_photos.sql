-- Stufe 77: Spielerfotos für die Auswahl „Spieler wählen“ auf der Umfrage-Seite.
-- rating_media liefert Fotos nur für die Spieler einer laufenden Bewertungsrunde,
-- die Umfrage-Seite hat aber keine Runde. Deshalb liefert form_fill die Fotos der
-- Kandidaten direkt mit (Feld „photo“ = players.photo_fupa, wie auf den Bewertungsseiten).
-- Nur Ergänzung: die Funktion ist identisch zu stage76, plus Feld „photo“.
-- Im Supabase SQL-Editor oder per Migration ausführen (idempotent).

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

  -- Kandidaten für „Spieler wählen“: aktiver Kader (ohne Inaktive), mit Foto.
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', p.id::text,
           'name', trim(p.first_name || ' ' || p.last_name),
           'number', p.number,
           'photo', p.photo_fupa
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

grant execute on function public.form_fill(text, text) to anon, authenticated;
