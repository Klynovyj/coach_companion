-- Stufe 78: Ergebnisse aller Formulare auf einer Seite (für Trainer).
-- form_results(p_token) nimmt nur Trainer-Links an (coach_rating_links) und liefert
-- je aktivem Formular: Fragen, alle Antworten namentlich und die Liste der Personen
-- (wer abgegeben hat, wer noch offen ist). Spieler-Links werden abgewiesen.
-- Nur Ergänzung, idempotent.

create or replace function public.form_results(p_token text)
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
  if me.kind <> 'coaches' then
    raise exception 'Nur für Trainer';
  end if;
  select t.name into team_name from public.teams t where t.id = me.team_id;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', f.id,
           'title', f.title,
           'intro', f.intro,
           'audience', f.audience,
           'deadline', f.deadline,
           'closed', (f.archived = 1 or (f.deadline is not null and f.deadline < now())),
           'questions', (
             select coalesce(jsonb_agg(jsonb_build_object(
                      'id', q.id,
                      'position', q.position,
                      'type', q.type,
                      'prompt', q.prompt,
                      'options', q.options::jsonb,
                      'required', q.required = 1,
                      'max_picks', q.max_picks
                    ) order by q.position), '[]'::jsonb)
               from public.form_questions q
              where q.form_id = f.id),
           'responses', (
             select coalesce(jsonb_agg(jsonb_build_object(
                      'respondent_id', r.respondent_id,
                      'name', r.respondent_name,
                      'submitted_at', r.submitted_at,
                      'answers', (
                        select coalesce(jsonb_object_agg(a.question_id, a.value::jsonb), '{}'::jsonb)
                          from public.form_answers a
                         where a.response_id = r.id)
                    ) order by r.respondent_name), '[]'::jsonb)
               from public.form_responses r
              where r.form_id = f.id),
           'people', case when f.audience = 'players' then (
             select coalesce(jsonb_agg(jsonb_build_object(
                      'id', p.id::text,
                      'name', trim(p.first_name || ' ' || p.last_name),
                      'number', p.number,
                      'photo', p.photo_fupa
                    ) order by p.number nulls last, p.last_name), '[]'::jsonb)
               from public.players p
              where p.team_id = f.team_id and p.active
                and coalesce(p.status, '') <> 'inaktiv')
           else (
             select coalesce(jsonb_agg(jsonb_build_object(
                      'id', c.rater_id,
                      'name', c.name
                    ) order by c.name), '[]'::jsonb)
               from public.coach_rating_links c
              where c.team_id = f.team_id)
           end
         ) order by f.created_at desc), '[]'::jsonb)
    into result
    from public.forms f
   where f.team_id = me.team_id
     and f.archived = 0;

  return jsonb_build_object(
    'team', coalesce(team_name, ''),
    'name', me.respondent_name,
    'forms', result
  );
end $$;

grant execute on function public.form_results(text) to anon, authenticated;
