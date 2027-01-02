-- ============================================================
-- CUIDADO: acompanhamento, discipulado e treinamento dos membros
-- Rode no Supabase (SQL Editor) depois dos arquivos de 28 e 29/12/2026.
-- Pode rodar mais de uma vez: não apaga nada do que já foi lançado.
-- ============================================================
BEGIN;
DO $$ BEGIN IF to_regclass('public.church_followups') IS NULL OR to_regprocedure('public.church_my_person(uuid)') IS NULL THEN
  RAISE EXCEPTION 'Rode antes o arquivo RODAR-ESTE-2026-12-29.sql'; END IF; END $$;

-- ---------- Tabelas ----------
CREATE TABLE IF NOT EXISTS public.church_disciples (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  member_id uuid NOT NULL REFERENCES public.church_members(id) ON DELETE CASCADE,
  mentor_id uuid REFERENCES public.church_members(id) ON DELETE SET NULL,
  stage text NOT NULL DEFAULT 'novo_convertido' CHECK (stage IN ('novo_convertido','em_discipulado','pronto_batismo','integrado')),
  status text NOT NULL DEFAULT 'ativo' CHECK (status IN ('pedido','ativo','pausado','concluido')),
  goal text NOT NULL DEFAULT '', started_on date, ended_on date,
  created_by text NOT NULL DEFAULT '', created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (mentor_id IS DISTINCT FROM member_id));
CREATE UNIQUE INDEX IF NOT EXISTS church_disciples_um_aberto ON public.church_disciples(member_id) WHERE status <> 'concluido';
CREATE INDEX IF NOT EXISTS church_disciples_mentor ON public.church_disciples(mentor_id);

CREATE TABLE IF NOT EXISTS public.church_disc_meetings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  disc_id uuid NOT NULL REFERENCES public.church_disciples(id) ON DELETE CASCADE,
  day date NOT NULL, attended boolean NOT NULL DEFAULT true,
  topic text NOT NULL DEFAULT '', next_step text NOT NULL DEFAULT '', private_note text NOT NULL DEFAULT '',
  by_name text NOT NULL DEFAULT '', created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS church_disc_meetings_disc ON public.church_disc_meetings(disc_id, day DESC);

CREATE TABLE IF NOT EXISTS public.church_courses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL, description text NOT NULL DEFAULT '', color text NOT NULL DEFAULT '#2B77E4',
  dept_id uuid REFERENCES public.church_departments(id) ON DELETE CASCADE,
  requires uuid REFERENCES public.church_courses(id) ON DELETE SET NULL,
  published boolean NOT NULL DEFAULT false, needs_ok boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.church_lessons (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  course_id uuid NOT NULL REFERENCES public.church_courses(id) ON DELETE CASCADE,
  pos int NOT NULL, title text NOT NULL, body text NOT NULL DEFAULT '', link text NOT NULL DEFAULT '');
CREATE INDEX IF NOT EXISTS church_lessons_course ON public.church_lessons(course_id, pos);
CREATE TABLE IF NOT EXISTS public.church_course_members (
  course_id uuid NOT NULL REFERENCES public.church_courses(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.church_members(id) ON DELETE CASCADE,
  joined_at timestamptz NOT NULL DEFAULT now(), done_at timestamptz, PRIMARY KEY (course_id, member_id));
CREATE INDEX IF NOT EXISTS church_course_members_m ON public.church_course_members(member_id);
CREATE TABLE IF NOT EXISTS public.church_lesson_done (
  lesson_id uuid NOT NULL REFERENCES public.church_lessons(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.church_members(id) ON DELETE CASCADE,
  at timestamptz NOT NULL DEFAULT now(), by_name text NOT NULL DEFAULT '', PRIMARY KEY (lesson_id, member_id));
CREATE INDEX IF NOT EXISTS church_lesson_done_m ON public.church_lesson_done(member_id);

CREATE TABLE IF NOT EXISTS public.church_care_tasks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  member_id uuid NOT NULL REFERENCES public.church_members(id) ON DELETE CASCADE,
  assignee_id uuid REFERENCES public.church_members(id) ON DELETE SET NULL,
  reason text NOT NULL, due date NOT NULL, returned text NOT NULL DEFAULT '',
  created_by text NOT NULL DEFAULT '', created_at timestamptz NOT NULL DEFAULT now(),
  done_at timestamptz, done_by text NOT NULL DEFAULT '');
CREATE INDEX IF NOT EXISTS church_care_tasks_open ON public.church_care_tasks(due) WHERE done_at IS NULL;
CREATE INDEX IF NOT EXISTS church_care_tasks_who ON public.church_care_tasks(assignee_id) WHERE done_at IS NULL;
CREATE INDEX IF NOT EXISTS church_care_tasks_member ON public.church_care_tasks(member_id);
CREATE INDEX IF NOT EXISTS church_followups_member_at ON public.church_followups(member_id, created_at DESC);

-- Ninguém lê as tabelas direto: só pelas funções abaixo
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['church_disciples','church_disc_meetings','church_courses','church_lessons','church_course_members','church_lesson_done','church_care_tasks'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', t);
  END LOOP; END $$;

-- ---------- Internas (ninguém chama de fora) ----------
CREATE OR REPLACE FUNCTION public.cuid_train_can(p_course uuid) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE c church_courses;
BEGIN
  SELECT * INTO c FROM church_courses WHERE id = p_course;
  IF c.id IS NULL THEN RAISE EXCEPTION 'Curso não encontrado.'; END IF;
  IF NOT public.church_can_manage(c.dept_id) THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
END $$;
-- Fez todas as aulas? Conclui sozinho, a não ser que o curso peça confirmação da equipe
CREATE OR REPLACE FUNCTION public.cuid_train_check(p_course uuid, p_member uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE full_ boolean;
BEGIN
  full_ := EXISTS (SELECT 1 FROM church_lessons WHERE course_id = p_course) AND NOT EXISTS (
    SELECT 1 FROM church_lessons l WHERE l.course_id = p_course AND NOT EXISTS (SELECT 1 FROM church_lesson_done d WHERE d.lesson_id = l.id AND d.member_id = p_member));
  UPDATE church_course_members x SET done_at = CASE WHEN full_ THEN coalesce(x.done_at, now()) END
    FROM church_courses c WHERE c.id = x.course_id AND NOT c.needs_ok AND x.course_id = p_course AND x.member_id = p_member;
END $$;
-- Curso que este membro pode fazer: publicado e da igreja toda, ou do departamento dele, ou em que já foi matriculado
CREATE OR REPLACE FUNCTION public.cuid_course_sees(c church_courses, p_me uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT c.published AND (c.dept_id IS NULL OR EXISTS (SELECT 1 FROM church_dept_members x WHERE x.dept_id = c.dept_id AND x.member_id = p_me AND x.status = 'ativo')
    OR EXISTS (SELECT 1 FROM church_course_members x WHERE x.course_id = c.id AND x.member_id = p_me))
$$;
CREATE OR REPLACE FUNCTION public.cuid_course_locked(c church_courses, p_me uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT c.requires IS NOT NULL AND NOT EXISTS (SELECT 1 FROM church_course_members x WHERE x.course_id = c.requires AND x.member_id = p_me AND x.done_at IS NOT NULL)
    AND NOT EXISTS (SELECT 1 FROM church_course_members x WHERE x.course_id = c.id AND x.member_id = p_me)
$$;
CREATE OR REPLACE FUNCTION public.cuid_active(p_member uuid) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN IF NOT EXISTS (SELECT 1 FROM church_members WHERE id = p_member AND status = 'ativo') THEN RAISE EXCEPTION 'Membro não encontrado ou inativo.'; END IF; END $$;

-- ============================================================
-- 1) ACOMPANHAMENTO
-- ============================================================
CREATE OR REPLACE FUNCTION public.church_care_board() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE t date := public.church_today(); r jsonb;
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  WITH pr AS (SELECT member_id, max(day) l FROM church_presence WHERE day <= t GROUP BY member_id),
    fu AS (SELECT member_id, max(a) a FROM (SELECT member_id, (created_at AT TIME ZONE 'America/Sao_Paulo')::date a FROM church_followups
        UNION ALL SELECT d.member_id, m.day FROM church_disc_meetings m JOIN church_disciples d ON d.id = m.disc_id WHERE m.attended) z GROUP BY member_id),
    pp AS MATERIALIZED (SELECT m.id, m.full_name, m.mobile, m.birth_date, m.baptism_date, m.received_date, pr.l, fu.a contact,
        CASE WHEN m.manual_tag IS NOT NULL AND (m.manual_tag_until IS NULL OR m.manual_tag_until >= t) THEN m.manual_tag
          WHEN pr.l IS NULL THEN 'azul' WHEN t - pr.l <= s.green THEN 'verde' WHEN t - pr.l <= s.yellow THEN 'amarelo' WHEN t - pr.l <= s.orange THEN 'laranja' ELSE 'vermelho' END tag,
        -- dias até o próximo aniversário (29/02 conta em 01/03)
        (SELECT min(x.d - t) FROM (SELECT (date_trunc('year', t)::date + interval '1 year' * y + (m.birth_date - date_trunc('year', m.birth_date)::date) * interval '1 day')::date d FROM generate_series(0,1) y) x WHERE x.d >= t) bday,
        EXISTS (SELECT 1 FROM church_care_tasks k WHERE k.member_id = m.id AND k.done_at IS NULL) has_task
      FROM church_members m CROSS JOIN (SELECT * FROM church_settings WHERE id = 1) s LEFT JOIN pr ON pr.member_id = m.id LEFT JOIN fu ON fu.member_id = m.id WHERE m.status = 'ativo'),
    sug AS (
      SELECT 'ausente' k, pp.*, row_number() OVER (ORDER BY tag = 'laranja' DESC, l DESC NULLS LAST, full_name) n FROM pp WHERE tag IN ('laranja','vermelho') AND NOT has_task AND (contact IS NULL OR contact < t - 14)
      UNION ALL SELECT 'novo', pp.*, row_number() OVER (ORDER BY greatest(baptism_date, received_date) DESC, full_name) FROM pp WHERE greatest(baptism_date, received_date) BETWEEN t - 60 AND t AND NOT has_task AND (contact IS NULL OR contact < t - 14)
      UNION ALL SELECT 'aniversario', pp.*, row_number() OVER (ORDER BY bday, full_name) FROM pp WHERE bday <= 6)
  SELECT jsonb_build_object(
    'total', (SELECT count(*) FROM pp),
    'tags', (SELECT coalesce(jsonb_object_agg(tag, n), '{}') FROM (SELECT tag, count(*) n FROM pp GROUP BY tag) q),
    'counts', (SELECT coalesce(jsonb_object_agg(k, n), '{}') FROM (SELECT k, count(*) n FROM sug GROUP BY k) q),
    'people', (SELECT coalesce(jsonb_agg(jsonb_build_object('k', k, 'id', id, 'name', full_name, 'mobile', mobile, 'tag', tag, 'last', l, 'contact', contact, 'bday', bday, 'since', greatest(baptism_date, received_date)) ORDER BY k, n), '[]') FROM sug WHERE n <= 60)
  ) INTO r;
  RETURN r || jsonb_build_object(
    'contacts7', (SELECT count(*) FROM church_followups WHERE created_at > now() - interval '7 days'),
    'disc', (SELECT count(*) FROM church_disciples d JOIN church_members m ON m.id = d.member_id AND m.status = 'ativo' WHERE d.status = 'ativo'),
    'train', (SELECT count(DISTINCT x.member_id) FROM church_course_members x JOIN church_members m ON m.id = x.member_id AND m.status = 'ativo' WHERE x.done_at IS NULL),
    'tasks', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'member_id', m.id, 'name', m.full_name, 'mobile', m.mobile, 'reason', k.reason, 'due', k.due, 'returned', k.returned, 'by', k.created_by,
        'assignee_id', a.id, 'assignee', a.full_name, 'assignee_mobile', a.mobile, 'assignee_app', a.user_id IS NOT NULL) ORDER BY k.due, k.created_at), '[]')
      FROM church_care_tasks k JOIN church_members m ON m.id = k.member_id AND m.status = 'ativo' LEFT JOIN church_members a ON a.id = k.assignee_id WHERE k.done_at IS NULL));
END $$;

CREATE OR REPLACE FUNCTION public.church_care_task_save(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE i uuid := nullif(p->>'id','')::uuid; m uuid := nullif(p->>'member_id','')::uuid; a uuid := nullif(p->>'assignee_id','')::uuid; d date := nullif(p->>'due','')::date;
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  IF btrim(coalesce(p->>'reason','')) = '' THEN RAISE EXCEPTION 'Escreva o que precisa ser feito.'; END IF;
  IF d IS NULL OR d > public.church_today() + 365 OR (i IS NULL AND d < public.church_today()) THEN RAISE EXCEPTION 'Escolha um prazo de hoje em diante.'; END IF;
  IF a IS NOT NULL THEN PERFORM public.cuid_active(a); END IF;
  IF i IS NULL THEN
    PERFORM public.cuid_active(m);
    IF a = m THEN RAISE EXCEPTION 'Escolha outra pessoa para cuidar.'; END IF;
    INSERT INTO church_care_tasks(member_id, assignee_id, reason, due, created_by) VALUES (m, a, left(btrim(p->>'reason'),300), d, public.church_who()) RETURNING id INTO i;
  ELSE
    UPDATE church_care_tasks SET assignee_id = a, reason = left(btrim(p->>'reason'),300), due = d, returned = CASE WHEN a IS NULL THEN returned ELSE '' END WHERE id = i AND done_at IS NULL AND a IS DISTINCT FROM member_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Não deu para salvar. Confira a pessoa escolhida.'; END IF;
  END IF;
  RETURN (SELECT jsonb_build_object('id', k.id, 'name', m2.full_name, 'assignee', x.full_name, 'assignee_mobile', x.mobile, 'assignee_app', x.user_id IS NOT NULL, 'reason', k.reason, 'due', k.due)
    FROM church_care_tasks k JOIN church_members m2 ON m2.id = k.member_id LEFT JOIN church_members x ON x.id = k.assignee_id WHERE k.id = i);
END $$;
-- Feito: fecha e entra no histórico de cuidado da pessoa
CREATE OR REPLACE FUNCTION public.church_care_task_done(p_task uuid, p_kind text, p_note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE k church_care_tasks;
BEGIN
  IF p_kind NOT IN ('mensagem','ligacao','visita','outro') THEN RAISE EXCEPTION 'Escolha o tipo de contato.'; END IF;
  UPDATE church_care_tasks SET done_at = now(), done_by = public.church_who() WHERE id = p_task AND done_at IS NULL AND (public.church_is_staff() OR assignee_id = public.church_me()) RETURNING * INTO k;
  IF k.id IS NULL THEN RAISE EXCEPTION 'Tarefa não encontrada ou já concluída.'; END IF;
  INSERT INTO church_followups(member_id, kind, note, by_name) VALUES (k.member_id, p_kind, left(coalesce(p_note,''),1000), public.church_who());
END $$;
CREATE OR REPLACE FUNCTION public.church_care_task_back(p_task uuid, p_why text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  UPDATE church_care_tasks SET assignee_id = NULL, returned = left(split_part(public.church_who(),' ',1) || ' devolveu' || CASE WHEN btrim(coalesce(p_why,'')) <> '' THEN ': ' || btrim(p_why) ELSE '' END, 300)
    WHERE id = p_task AND done_at IS NULL AND assignee_id = public.church_me();
  IF NOT FOUND THEN RAISE EXCEPTION 'Tarefa não encontrada.'; END IF;
END $$;
CREATE OR REPLACE FUNCTION public.church_care_task_delete(p_task uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF; DELETE FROM church_care_tasks WHERE id = p_task AND done_at IS NULL; END $$;

-- Caminhada de um membro (mostrada no cartão dele)
CREATE OR REPLACE FUNCTION public.church_member_journey(p_member uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE m church_members;
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  SELECT * INTO m FROM church_members WHERE id = p_member;
  IF m.id IS NULL THEN RAISE EXCEPTION 'Membro não encontrado.'; END IF;
  RETURN jsonb_build_object('baptism', m.baptism_date,
    'disc', (SELECT jsonb_build_object('id', d.id, 'stage', d.stage, 'status', d.status, 'mentor', x.full_name, 'n', (SELECT count(*) FROM church_disc_meetings q WHERE q.disc_id = d.id AND q.attended), 'last', (SELECT max(day) FROM church_disc_meetings q WHERE q.disc_id = d.id AND q.attended))
      FROM church_disciples d LEFT JOIN church_members x ON x.id = d.mentor_id WHERE d.member_id = p_member ORDER BY d.status = 'concluido', d.created_at DESC LIMIT 1),
    'mentors', (SELECT count(*) FROM church_disciples WHERE mentor_id = p_member AND status = 'ativo'),
    'courses', (SELECT coalesce(jsonb_agg(jsonb_build_object('title', c.title, 'done_at', x.done_at, 'n', (SELECT count(*) FROM church_lessons l WHERE l.course_id = c.id), 'd', (SELECT count(*) FROM church_lessons l JOIN church_lesson_done z ON z.lesson_id = l.id AND z.member_id = p_member WHERE l.course_id = c.id)) ORDER BY x.joined_at DESC), '[]')
      FROM church_course_members x JOIN church_courses c ON c.id = x.course_id WHERE x.member_id = p_member),
    'tasks', (SELECT coalesce(jsonb_agg(jsonb_build_object('reason', k.reason, 'due', k.due, 'assignee', a.full_name) ORDER BY k.due), '[]') FROM church_care_tasks k LEFT JOIN church_members a ON a.id = k.assignee_id WHERE k.member_id = p_member AND k.done_at IS NULL));
END $$;

-- ============================================================
-- 2) DISCIPULADO
-- ============================================================
CREATE OR REPLACE FUNCTION public.church_disc_board() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE t date := public.church_today();
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  RETURN jsonb_build_object(
    'pairs', (WITH mt AS (SELECT disc_id, max(day) FILTER (WHERE attended) l, count(*) FILTER (WHERE attended) n FROM church_disc_meetings GROUP BY disc_id)
      SELECT coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'member_id', m.id, 'name', m.full_name, 'mobile', m.mobile, 'mentor_id', x.id, 'mentor', x.full_name, 'mentor_mobile', x.mobile, 'mentor_app', x.user_id IS NOT NULL,
        'stage', d.stage, 'status', d.status, 'goal', d.goal, 'started_on', d.started_on, 'ended_on', d.ended_on, 'last', mt.l, 'n', coalesce(mt.n, 0), 'minor', m.birth_date > t - interval '18 years') ORDER BY d.status = 'pedido' DESC, m.full_name), '[]')
      FROM church_disciples d JOIN church_members m ON m.id = d.member_id AND m.status = 'ativo' LEFT JOIN church_members x ON x.id = d.mentor_id AND x.status = 'ativo' LEFT JOIN mt ON mt.disc_id = d.id
      WHERE d.status <> 'concluido' OR d.ended_on > t - 365),
    -- quem ainda não tem: sem batismo ou batizado/recebido há menos de um ano
    'without', (WITH w AS (SELECT m.id, m.full_name, m.baptism_date, m.received_date, m.birth_date FROM church_members m WHERE m.status = 'ativo' AND (m.baptism_date IS NULL OR m.baptism_date > t - 365 OR m.received_date > t - 365)
          AND (m.birth_date IS NULL OR m.birth_date <= t - interval '12 years') AND NOT EXISTS (SELECT 1 FROM church_disciples d WHERE d.member_id = m.id))
      SELECT jsonb_build_object('n', (SELECT count(*) FROM w), 'people', coalesce((SELECT jsonb_agg(jsonb_build_object('id', id, 'name', full_name, 'baptism', baptism_date) ORDER BY greatest(baptism_date, received_date) DESC NULLS LAST, full_name) FROM (SELECT * FROM w ORDER BY greatest(baptism_date, received_date) DESC NULLS LAST, full_name LIMIT 60) q), '[]'))));
END $$;
CREATE OR REPLACE FUNCTION public.church_disc_save(p jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE i uuid := nullif(p->>'id','')::uuid; m uuid := nullif(p->>'member_id','')::uuid; x uuid := nullif(p->>'mentor_id','')::uuid; d church_disciples; st text := coalesce(nullif(p->>'status',''),'ativo'); sg text := nullif(p->>'stage',''); staff boolean := public.church_is_staff();
BEGIN
  IF i IS NOT NULL THEN SELECT * INTO d FROM church_disciples WHERE id = i; IF d.id IS NULL THEN RAISE EXCEPTION 'Discipulado não encontrado.'; END IF; END IF;
  IF NOT staff THEN -- o discipulador muda só a etapa e o alvo
    IF d.id IS NULL OR d.mentor_id IS DISTINCT FROM public.church_me() OR d.status = 'concluido' THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
    UPDATE church_disciples SET stage = coalesce(sg, stage), goal = left(coalesce(p->>'goal', goal), 500) WHERE id = i; RETURN i;
  END IF;
  IF st NOT IN ('ativo','pausado','concluido') THEN RAISE EXCEPTION 'Situação inválida.'; END IF;
  IF x IS NULL AND st <> 'concluido' THEN RAISE EXCEPTION 'Escolha quem vai discipular.'; END IF;
  IF x IS NOT NULL AND (i IS NULL OR x IS DISTINCT FROM d.mentor_id) THEN PERFORM public.cuid_active(x); END IF;
  IF x = coalesce(d.member_id, m) THEN RAISE EXCEPTION 'A pessoa não pode discipular a si mesma.'; END IF;
  IF i IS NULL THEN
    PERFORM public.cuid_active(m);
    IF EXISTS (SELECT 1 FROM church_disciples WHERE member_id = m AND status IN ('ativo','pausado')) THEN RAISE EXCEPTION 'Essa pessoa já está em discipulado.'; END IF;
    DELETE FROM church_disciples WHERE member_id = m AND status = 'pedido';
    INSERT INTO church_disciples(member_id, mentor_id, stage, status, goal, started_on, created_by) VALUES (m, x, coalesce(sg,'novo_convertido'), 'ativo', left(coalesce(p->>'goal',''),500), public.church_today(), public.church_who()) RETURNING id INTO i;
  ELSE
    IF st <> 'concluido' AND EXISTS (SELECT 1 FROM church_disciples WHERE member_id = d.member_id AND id <> i AND status <> 'concluido') THEN RAISE EXCEPTION 'Essa pessoa já tem outro discipulado aberto.'; END IF;
    UPDATE church_disciples SET mentor_id = coalesce(x, mentor_id), stage = coalesce(sg, stage), status = st, goal = left(coalesce(p->>'goal', goal), 500), started_on = coalesce(started_on, public.church_today()),
      ended_on = CASE WHEN st = 'concluido' THEN coalesce(ended_on, public.church_today()) END WHERE id = i;
  END IF;
  RETURN i;
END $$;
-- Equipe e discipulador veem tudo. O discípulo vê assuntos e combinados, nunca a anotação reservada.
CREATE OR REPLACE FUNCTION public.church_disc_page(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE d church_disciples; me uuid := public.church_me(); lead boolean;
BEGIN
  SELECT * INTO d FROM church_disciples WHERE id = p_id;
  lead := public.church_is_staff() OR (me IS NOT NULL AND d.mentor_id = me);
  IF d.id IS NULL OR NOT coalesce(lead OR d.member_id = me, false) THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  RETURN (SELECT jsonb_build_object('id', d.id, 'lead', lead, 'staff', public.church_is_staff(), 'member_id', m.id, 'name', m.full_name, 'mobile', m.mobile, 'thumb', f.thumb, 'mentor_id', x.id, 'mentor', x.full_name, 'mentor_mobile', x.mobile, 'mentor_app', x.user_id IS NOT NULL,
      'stage', d.stage, 'status', d.status, 'goal', d.goal, 'started_on', d.started_on, 'ended_on', d.ended_on, 'minor', m.birth_date > public.church_today() - interval '18 years',
      'meetings', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'day', q.day, 'attended', q.attended, 'topic', q.topic, 'next_step', q.next_step, 'by', q.by_name) || CASE WHEN lead THEN jsonb_build_object('private_note', q.private_note) ELSE '{}' END ORDER BY q.day DESC, q.created_at DESC), '[]') FROM church_disc_meetings q WHERE q.disc_id = d.id))
    FROM church_members m LEFT JOIN church_photos f ON f.member_id = m.id LEFT JOIN church_members x ON x.id = d.mentor_id WHERE m.id = d.member_id);
END $$;
CREATE OR REPLACE FUNCTION public.church_disc_meet_save(p jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE i uuid := nullif(p->>'id','')::uuid; d church_disciples; dy date := nullif(p->>'day','')::date; ok boolean := coalesce((p->>'attended')::boolean, true);
BEGIN
  SELECT x.* INTO d FROM church_disciples x WHERE x.id = coalesce((SELECT disc_id FROM church_disc_meetings WHERE id = i), nullif(p->>'disc_id','')::uuid);
  IF d.id IS NULL OR NOT coalesce(public.church_is_staff() OR d.mentor_id = public.church_me(), false) THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  IF i IS NULL AND d.status <> 'ativo' THEN RAISE EXCEPTION 'Este discipulado não está ativo.'; END IF;
  IF dy IS NULL OR dy > public.church_today() OR dy < public.church_today() - 3650 THEN RAISE EXCEPTION 'Confira a data do encontro.'; END IF;
  IF ok AND btrim(coalesce(p->>'topic','')) = '' THEN RAISE EXCEPTION 'Escreva o assunto do encontro.'; END IF;
  IF i IS NULL THEN
    INSERT INTO church_disc_meetings(disc_id, day, attended, topic, next_step, private_note, by_name) VALUES (d.id, dy, ok, left(btrim(coalesce(p->>'topic','')),200), left(btrim(coalesce(p->>'next_step','')),300), left(btrim(coalesce(p->>'private_note','')),2000), public.church_who());
    IF ok AND d.stage = 'novo_convertido' THEN UPDATE church_disciples SET stage = 'em_discipulado' WHERE id = d.id; END IF;
  ELSE
    UPDATE church_disc_meetings SET day = dy, attended = ok, topic = left(btrim(coalesce(p->>'topic','')),200), next_step = left(btrim(coalesce(p->>'next_step','')),300), private_note = left(btrim(coalesce(p->>'private_note','')),2000) WHERE id = i;
  END IF;
END $$;
CREATE OR REPLACE FUNCTION public.church_disc_meet_delete(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  DELETE FROM church_disc_meetings q USING church_disciples d WHERE q.id = p_id AND d.id = q.disc_id AND (public.church_is_staff() OR d.mentor_id = public.church_me());
  IF NOT FOUND THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
END $$;
-- Recusar um pedido ou apagar um lançamento feito por engano (só sem encontros)
CREATE OR REPLACE FUNCTION public.church_disc_delete(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  IF EXISTS (SELECT 1 FROM church_disc_meetings WHERE disc_id = p_id) THEN RAISE EXCEPTION 'Já existem encontros lançados. Use Pausar ou Concluir.'; END IF;
  DELETE FROM church_disciples WHERE id = p_id;
END $$;

-- ============================================================
-- 3) TREINAMENTO (equipe em tudo; líder nos cursos do departamento dele)
-- ============================================================
CREATE OR REPLACE FUNCTION public.church_train_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.church_leads_any() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  RETURN jsonb_build_object('staff', public.church_is_staff(),
    'departments', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name) ORDER BY name), '[]') FROM church_departments WHERE active AND public.church_can_manage(id)),
    'courses', (SELECT coalesce(jsonb_agg(to_jsonb(c) || jsonb_build_object('dept', d.name, 'requires_title', (SELECT title FROM church_courses r WHERE r.id = c.requires),
        'lessons', (SELECT count(*) FROM church_lessons l WHERE l.course_id = c.id),
        'n', (SELECT count(*) FROM church_course_members x JOIN church_members m ON m.id = x.member_id AND m.status = 'ativo' WHERE x.course_id = c.id),
        'done', (SELECT count(*) FROM church_course_members x JOIN church_members m ON m.id = x.member_id AND m.status = 'ativo' WHERE x.course_id = c.id AND x.done_at IS NOT NULL)) ORDER BY c.published DESC, c.created_at, c.title), '[]')
      FROM church_courses c LEFT JOIN church_departments d ON d.id = c.dept_id WHERE public.church_can_manage(c.dept_id)));
END $$;
CREATE OR REPLACE FUNCTION public.church_train_course(p_course uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM public.cuid_train_can(p_course);
  RETURN (SELECT to_jsonb(c) || jsonb_build_object('dept', d.name, 'requires_title', (SELECT title FROM church_courses r WHERE r.id = c.requires),
      'lessons', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'pos', l.pos, 'title', l.title, 'body', l.body, 'link', l.link) ORDER BY l.pos), '[]') FROM church_lessons l WHERE l.course_id = c.id),
      'people', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.full_name, 'mobile', CASE WHEN public.church_my_person(m.id) THEN m.mobile END, 'joined_at', x.joined_at, 'done_at', x.done_at, 'app', m.user_id IS NOT NULL,
          'did', (SELECT coalesce(jsonb_agg(z.lesson_id), '[]') FROM church_lesson_done z JOIN church_lessons l ON l.id = z.lesson_id AND l.course_id = c.id WHERE z.member_id = m.id)) ORDER BY m.full_name), '[]')
        FROM church_course_members x JOIN church_members m ON m.id = x.member_id AND m.status = 'ativo' WHERE x.course_id = c.id))
    FROM church_courses c LEFT JOIN church_departments d ON d.id = c.dept_id WHERE c.id = p_course);
END $$;
CREATE OR REPLACE FUNCTION public.church_train_save(p jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE i uuid := nullif(p->>'id','')::uuid; d uuid := nullif(p->>'dept_id','')::uuid; r uuid := nullif(p->>'requires','')::uuid; pub boolean := coalesce((p->>'published')::boolean,false); cl text := coalesce(nullif(p->>'color',''),'#2B77E4');
BEGIN
  IF i IS NOT NULL THEN PERFORM public.cuid_train_can(i); END IF;
  IF NOT public.church_can_manage(d) THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  IF char_length(btrim(coalesce(p->>'title',''))) < 3 THEN RAISE EXCEPTION 'Escreva o nome do curso.'; END IF;
  IF cl !~ '^#[0-9A-Fa-f]{6}$' THEN RAISE EXCEPTION 'Cor inválida.'; END IF;
  IF pub AND (i IS NULL OR NOT EXISTS (SELECT 1 FROM church_lessons WHERE course_id = i)) THEN RAISE EXCEPTION 'Crie pelo menos uma aula antes de publicar.'; END IF;
  -- um curso não pode, direta ou indiretamente, exigir a si mesmo
  IF r IS NOT NULL AND (NOT EXISTS (SELECT 1 FROM church_courses WHERE id = r) OR EXISTS (WITH RECURSIVE up AS (SELECT id, requires FROM church_courses WHERE id = r UNION SELECT c.id, c.requires FROM church_courses c JOIN up ON c.id = up.requires) SELECT 1 FROM up WHERE id = i)) THEN RAISE EXCEPTION 'Esse pré-requisito fecha um círculo. Escolha outro curso.'; END IF;
  IF i IS NULL THEN
    INSERT INTO church_courses(title, description, color, dept_id, requires, needs_ok) VALUES (left(btrim(p->>'title'),120), left(coalesce(p->>'description',''),1000), cl, d, r, coalesce((p->>'needs_ok')::boolean,false)) RETURNING id INTO i;
  ELSE
    UPDATE church_courses SET title = left(btrim(p->>'title'),120), description = left(coalesce(p->>'description',''),1000), color = cl, dept_id = d, requires = r, published = pub, needs_ok = coalesce((p->>'needs_ok')::boolean,false) WHERE id = i;
  END IF;
  RETURN i;
END $$;
CREATE OR REPLACE FUNCTION public.church_train_delete(p_course uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM public.cuid_train_can(p_course);
  IF EXISTS (SELECT 1 FROM church_course_members WHERE course_id = p_course) THEN RAISE EXCEPTION 'Já tem gente matriculada. Tire de “publicado” em vez de apagar.'; END IF;
  DELETE FROM church_courses WHERE id = p_course;
END $$;
CREATE OR REPLACE FUNCTION public.church_train_lesson_save(p jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE i uuid := nullif(p->>'id','')::uuid; c uuid := coalesce((SELECT course_id FROM church_lessons WHERE id = i), nullif(p->>'course_id','')::uuid); l text := btrim(coalesce(p->>'link',''));
BEGIN
  PERFORM public.cuid_train_can(c);
  IF char_length(btrim(coalesce(p->>'title',''))) < 2 THEN RAISE EXCEPTION 'Escreva o título da aula.'; END IF;
  IF l <> '' AND l !~* '^https?://' THEN RAISE EXCEPTION 'O link precisa começar com https://'; END IF;
  IF i IS NULL THEN INSERT INTO church_lessons(course_id, pos, title, body, link) VALUES (c, coalesce((SELECT max(pos) FROM church_lessons WHERE course_id = c), 0) + 1, left(btrim(p->>'title'),140), left(coalesce(p->>'body',''),12000), left(l,500));
  ELSE UPDATE church_lessons SET title = left(btrim(p->>'title'),140), body = left(coalesce(p->>'body',''),12000), link = left(l,500) WHERE id = i; END IF;
END $$;
CREATE OR REPLACE FUNCTION public.church_train_lesson_delete(p_lesson uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE c uuid := (SELECT course_id FROM church_lessons WHERE id = p_lesson);
BEGIN
  PERFORM public.cuid_train_can(c);
  IF (SELECT published FROM church_courses WHERE id = c) AND (SELECT count(*) FROM church_lessons WHERE course_id = c) = 1 THEN RAISE EXCEPTION 'É a única aula de um curso publicado. Tire de “publicado” antes.'; END IF;
  DELETE FROM church_lessons WHERE id = p_lesson;
  PERFORM public.cuid_train_check(c, member_id) FROM church_course_members WHERE course_id = c AND done_at IS NULL;
END $$;
CREATE OR REPLACE FUNCTION public.church_train_lesson_move(p_lesson uuid, p_up boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE a church_lessons; b church_lessons;
BEGIN
  SELECT * INTO a FROM church_lessons WHERE id = p_lesson; PERFORM public.cuid_train_can(a.course_id);
  SELECT * INTO b FROM church_lessons WHERE course_id = a.course_id AND CASE WHEN p_up THEN pos < a.pos ELSE pos > a.pos END ORDER BY CASE WHEN p_up THEN -pos ELSE pos END LIMIT 1;
  IF b.id IS NULL THEN RETURN; END IF;
  UPDATE church_lessons SET pos = CASE WHEN id = a.id THEN b.pos ELSE a.pos END WHERE id IN (a.id, b.id);
END $$;
-- p_action: matricular | tirar | concluir | reabrir
CREATE OR REPLACE FUNCTION public.church_train_person(p_course uuid, p_member uuid, p_action text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM public.cuid_train_can(p_course);
  IF p_action = 'matricular' THEN
    IF NOT public.church_my_person(p_member) THEN RAISE EXCEPTION 'Essa pessoa não é do seu departamento.'; END IF;
    PERFORM public.cuid_active(p_member);
    INSERT INTO church_course_members(course_id, member_id) VALUES (p_course, p_member) ON CONFLICT DO NOTHING;
  ELSIF p_action = 'tirar' THEN DELETE FROM church_course_members WHERE course_id = p_course AND member_id = p_member;
  ELSIF p_action = 'concluir' THEN UPDATE church_course_members SET done_at = coalesce(done_at, now()) WHERE course_id = p_course AND member_id = p_member;
  ELSIF p_action = 'reabrir' THEN UPDATE church_course_members SET done_at = NULL WHERE course_id = p_course AND member_id = p_member;
  ELSE RAISE EXCEPTION 'Ação inválida.'; END IF;
END $$;
CREATE OR REPLACE FUNCTION public.church_train_dept(p_course uuid, p_dept uuid) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE n int;
BEGIN
  PERFORM public.cuid_train_can(p_course);
  IF p_dept IS NULL OR NOT public.church_can_manage(p_dept) THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  INSERT INTO church_course_members(course_id, member_id) SELECT p_course, x.member_id FROM church_dept_members x JOIN church_members m ON m.id = x.member_id AND m.status = 'ativo' WHERE x.dept_id = p_dept AND x.status = 'ativo' ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT; RETURN n;
END $$;
-- Chamada da aula presencial: marca de uma vez quem veio
CREATE OR REPLACE FUNCTION public.church_train_roll(p_lesson uuid, p_members uuid[]) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE c uuid := (SELECT course_id FROM church_lessons WHERE id = p_lesson); ids uuid[] := coalesce(p_members, '{}');
BEGIN
  PERFORM public.cuid_train_can(c);
  DELETE FROM church_lesson_done WHERE lesson_id = p_lesson AND NOT member_id = ANY (ids) AND member_id IN (SELECT x.member_id FROM church_course_members x JOIN church_members m ON m.id = x.member_id AND m.status = 'ativo' WHERE x.course_id = c);
  INSERT INTO church_lesson_done(lesson_id, member_id, by_name) SELECT p_lesson, member_id, public.church_who() FROM church_course_members WHERE course_id = c AND member_id = ANY (ids) ON CONFLICT DO NOTHING;
  PERFORM public.cuid_train_check(c, member_id) FROM church_course_members WHERE course_id = c;
END $$;

-- ============================================================
-- 4) APP DO MEMBRO (aba Crescer)
-- ============================================================
CREATE OR REPLACE FUNCTION public.church_app_grow() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE me uuid := public.church_me(); t date := public.church_today();
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Entre de novo.'; END IF;
  RETURN jsonb_build_object(
    'disc', (SELECT jsonb_build_object('id', d.id, 'status', d.status, 'stage', d.stage, 'goal', d.goal, 'mentor', x.full_name, 'mentor_mobile', x.mobile, 'mentor_thumb', f.thumb, 'ended_on', d.ended_on,
        'n', (SELECT count(*) FROM church_disc_meetings q WHERE q.disc_id = d.id AND q.attended), 'last', (SELECT jsonb_build_object('day', q.day, 'topic', q.topic, 'next_step', q.next_step) FROM church_disc_meetings q WHERE q.disc_id = d.id AND q.attended ORDER BY q.day DESC, q.created_at DESC LIMIT 1))
      FROM church_disciples d LEFT JOIN church_members x ON x.id = d.mentor_id AND x.status = 'ativo' LEFT JOIN church_photos f ON f.member_id = x.id WHERE d.member_id = me ORDER BY d.status = 'concluido', d.created_at DESC LIMIT 1),
    'disciples', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'name', m.full_name, 'mobile', m.mobile, 'thumb', f.thumb, 'stage', d.stage, 'status', d.status, 'started_on', d.started_on, 'last', (SELECT max(day) FROM church_disc_meetings q WHERE q.disc_id = d.id AND q.attended)) ORDER BY m.full_name), '[]')
      FROM church_disciples d JOIN church_members m ON m.id = d.member_id AND m.status = 'ativo' LEFT JOIN church_photos f ON f.member_id = m.id WHERE d.mentor_id = me AND d.status IN ('ativo','pausado')),
    'tasks', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'name', m.full_name, 'mobile', m.mobile, 'thumb', f.thumb, 'reason', k.reason, 'due', k.due, 'by', k.created_by) ORDER BY k.due), '[]')
      FROM church_care_tasks k JOIN church_members m ON m.id = k.member_id AND m.status = 'ativo' LEFT JOIN church_photos f ON f.member_id = m.id WHERE k.assignee_id = me AND k.done_at IS NULL),
    'courses', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'title', c.title, 'description', c.description, 'color', c.color, 'dept', e.name, 'needs_ok', c.needs_ok, 'joined', x.member_id IS NOT NULL, 'done_at', x.done_at,
        'locked', public.cuid_course_locked(c, me), 'requires_title', (SELECT title FROM church_courses r WHERE r.id = c.requires),
        'n', (SELECT count(*) FROM church_lessons l WHERE l.course_id = c.id), 'd', (SELECT count(*) FROM church_lessons l JOIN church_lesson_done z ON z.lesson_id = l.id AND z.member_id = me WHERE l.course_id = c.id)) ORDER BY c.created_at, c.title), '[]')
      FROM church_courses c LEFT JOIN church_departments e ON e.id = c.dept_id LEFT JOIN church_course_members x ON x.course_id = c.id AND x.member_id = me WHERE public.cuid_course_sees(c, me)));
END $$;
CREATE OR REPLACE FUNCTION public.church_app_disc_ask(p_on boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE me uuid := public.church_me();
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Entre de novo.'; END IF;
  IF p_on THEN INSERT INTO church_disciples(member_id, status, created_by) VALUES (me, 'pedido', public.church_who()) ON CONFLICT DO NOTHING;
  ELSE DELETE FROM church_disciples WHERE member_id = me AND status = 'pedido'; END IF;
END $$;
CREATE OR REPLACE FUNCTION public.church_app_course(p_course uuid, p_join boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = public AS $$
DECLARE me uuid := public.church_me(); c church_courses;
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Entre de novo.'; END IF;
  SELECT * INTO c FROM church_courses WHERE id = p_course;
  IF c.id IS NULL OR NOT public.cuid_course_sees(c, me) THEN RAISE EXCEPTION 'Curso não disponível.'; END IF;
  IF public.cuid_course_locked(c, me) THEN RAISE EXCEPTION 'Termine antes: %', (SELECT title FROM church_courses WHERE id = c.requires); END IF;
  IF p_join THEN INSERT INTO church_course_members(course_id, member_id) VALUES (c.id, me) ON CONFLICT DO NOTHING; END IF;
  RETURN jsonb_build_object('id', c.id, 'title', c.title, 'description', c.description, 'needs_ok', c.needs_ok, 'dept', (SELECT name FROM church_departments WHERE id = c.dept_id),
    'joined', EXISTS (SELECT 1 FROM church_course_members WHERE course_id = c.id AND member_id = me), 'done_at', (SELECT done_at FROM church_course_members WHERE course_id = c.id AND member_id = me),
    'lessons', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'title', l.title, 'done', z.member_id IS NOT NULL) || CASE WHEN EXISTS (SELECT 1 FROM church_course_members WHERE course_id = c.id AND member_id = me) THEN jsonb_build_object('body', l.body, 'link', l.link) ELSE '{}' END ORDER BY l.pos), '[]')
      FROM church_lessons l LEFT JOIN church_lesson_done z ON z.lesson_id = l.id AND z.member_id = me WHERE l.course_id = c.id));
END $$;
CREATE OR REPLACE FUNCTION public.church_app_lesson(p_lesson uuid, p_on boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE me uuid := public.church_me(); c church_courses;
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Entre de novo.'; END IF;
  SELECT x.* INTO c FROM church_courses x JOIN church_lessons l ON l.course_id = x.id WHERE l.id = p_lesson;
  IF c.id IS NULL OR NOT c.published OR NOT EXISTS (SELECT 1 FROM church_course_members WHERE course_id = c.id AND member_id = me) THEN RAISE EXCEPTION 'Comece o curso antes.'; END IF;
  IF EXISTS (SELECT 1 FROM church_course_members WHERE course_id = c.id AND member_id = me AND done_at IS NOT NULL) THEN RETURN; END IF; -- curso concluído não volta atrás por aqui
  IF p_on THEN INSERT INTO church_lesson_done(lesson_id, member_id) VALUES (p_lesson, me) ON CONFLICT DO NOTHING;
  ELSE DELETE FROM church_lesson_done WHERE lesson_id = p_lesson AND member_id = me AND by_name = ''; END IF; -- o que o professor marcou só ele desmarca
  PERFORM public.cuid_train_check(c.id, me);
END $$;

-- ---------- Permissões ----------
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT p.oid::regprocedure AS f, p.proname AS n FROM pg_proc p JOIN pg_namespace s ON s.oid = p.pronamespace WHERE s.nspname = 'public'
      AND (p.proname LIKE 'cuid\_%' OR p.proname LIKE 'church\_disc\_%' OR p.proname LIKE 'church\_train\_%' OR p.proname LIKE 'church\_care\_%' OR p.proname IN ('church_member_journey','church_app_grow','church_app_disc_ask','church_app_course','church_app_lesson')) LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', r.f);
    IF r.n NOT LIKE 'cuid\_%' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', r.f); END IF;
  END LOOP; END $$;

-- ---------- Modelos de curso: entram como RASCUNHO. O pastor revisa e publica. ----------
DO $$ DECLARE a uuid; b uuid; c uuid; BEGIN
  IF EXISTS (SELECT 1 FROM church_courses) THEN RETURN; END IF;
  INSERT INTO church_courses(title, description, color, created_at) VALUES ('Primeiros passos na fé', 'Para quem acabou de decidir por Cristo ou está voltando. Seis aulas curtas.', '#16A34A', now()) RETURNING id INTO a;
  INSERT INTO church_lessons(course_id, pos, title, body) VALUES
    (a,1,'O que aconteceu comigo',E'Leia: João 3.16, Romanos 10.9-10 e 2 Coríntios 5.17.\n\nPara conversar:\n1) O que mudou desde a sua decisão?\n2) O que é ser nova criatura?\n\nNa semana: conte a sua decisão para uma pessoa.'),
    (a,2,'Falar com Deus: oração',E'Leia: Mateus 6.6-13.\n\nPara conversar:\n1) O que é difícil na hora de orar?\n2) O que Jesus ensina sobre o lugar e o jeito de orar?\n\nNa semana: separe dez minutos por dia, sempre no mesmo horário.'),
    (a,3,'Ouvir Deus: a Bíblia',E'Leia: 2 Timóteo 3.16-17 e Salmo 119.105.\n\nPara conversar:\n1) Para que serve a Bíblia, segundo o texto?\n2) Como começar a ler?\n\nNa semana: leia o Evangelho de João, um capítulo por dia.'),
    (a,4,'Quando eu erro',E'Leia: 1 João 1.8-9 e Provérbios 28.13.\n\nPara conversar:\n1) O que fazer quando eu caio?\n2) Com quem posso conversar sem medo?\n\nNa semana: converse com o seu discipulador sobre uma luta sua.'),
    (a,5,'Por que preciso da igreja',E'Leia: Hebreus 10.24-25 e Atos 2.42-47.\n\nPara conversar:\n1) O que a primeira igreja fazia junta?\n2) O que é um GVV e como participar?\n\nNa semana: visite um GVV perto da sua casa.'),
    (a,6,'E agora? Meu próximo passo',E'Leia: Mateus 28.19-20.\n\nPara conversar:\n1) Você já foi batizado nas águas?\n2) Em que gostaria de servir?\n\nNa semana: fale com a secretaria sobre o batismo.');
  INSERT INTO church_courses(title, description, color, requires, needs_ok, created_at) VALUES ('Preparação para o batismo', 'Quatro encontros antes das águas. A liderança confirma a conclusão.', '#0EA5E9', a, true, now() + interval '1 second') RETURNING id INTO b;
  INSERT INTO church_lessons(course_id, pos, title, body) VALUES
    (b,1,'O que é o batismo',E'Leia: Romanos 6.3-4 e Mateus 3.13-17.\n\nPara conversar:\n1) O que o batismo representa?\n2) Por que Jesus foi batizado?'),
    (b,2,'Quem pode ser batizado',E'Leia: Atos 2.38-41 e Atos 8.34-38.\n\nPara conversar:\n1) O que vem antes do batismo?\n2) Como está a sua decisão por Cristo?'),
    (b,3,'A vida depois das águas',E'Leia: Colossenses 3.1-17.\n\nPara conversar:\n1) O que o texto manda deixar?\n2) O que manda vestir?'),
    (b,4,'O dia do batismo',E'Combine com a secretaria: horário, roupa, convidados e o que levar.\n\nPrepare também o seu testemunho em poucas palavras.');
  INSERT INTO church_courses(title, description, color, needs_ok, created_at) VALUES ('Como cuidar de pessoas', 'Para discipuladores, líderes de GVV e líderes de departamento.', '#C935AC', true, now() + interval '2 seconds') RETURNING id INTO c;
  INSERT INTO church_lessons(course_id, pos, title, body) VALUES
    (c,1,'O coração de quem cuida',E'Leia: 1 Pedro 5.2-3 e Filipenses 2.3-4.\n\nPara conversar:\n1) Qual a diferença entre cuidar e controlar?\n2) Quem já cuidou de você?'),
    (c,2,'Ouvir antes de falar',E'Leia: Tiago 1.19.\n\nPratique: em dupla, uma pessoa conta a semana dela por cinco minutos. A outra só ouve e depois repete o que entendeu.'),
    (c,3,'Segredo e limites',E'O que a pessoa conta fica com você. Procure o pastor quando houver risco para a vida, violência ou abuso, e avise a pessoa de que vai procurar.\n\nCom menor de idade: o responsável sabe dos encontros, e eles acontecem em lugar aberto.'),
    (c,4,'Usando o sistema',E'No app do membro, abra a aba Crescer.\n\n1) Em Meus discípulos, toque no nome e em Lançar encontro.\n2) Em Pessoas para cuidar, ligue ou visite e toque em Já cuidei.\n\nA anotação reservada só você e a equipe veem.');
END $$;
COMMIT;
NOTIFY pgrst, 'reload schema';
