-- Mídia dentro do sistema da igreja — 29/12/2026
-- Rodar uma vez no Supabase → SQL Editor, DEPOIS de app-membro-2026-12-28.sql. Pode rodar de novo sem estragar.
-- As tabelas do sistema antigo (midiaadvec.site) ganham o prefixo midia_ e passam a ter permissão de verdade:
--   equipe da mídia = ADM geral, Pastor, papel "Mídia", líder do departamento Mídia e quem for liberado em midia_admins
--   voluntário      = membro da igreja aprovado na mídia
--   departamento    = líder de departamento (só enxerga os pedidos do departamento dele)
-- Nenhuma senha do sistema antigo vem para cá: o login é o mesmo do sistema da igreja.
BEGIN;

-- ============================================================
-- 1) TABELAS
-- ============================================================
CREATE TABLE IF NOT EXISTS public.midia_departments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name text NOT NULL UNIQUE,
  church_dept_id uuid REFERENCES public.church_departments(id) ON DELETE SET NULL, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.midia_admins (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL UNIQUE, name text NOT NULL, username text NOT NULL, email text,
  role text NOT NULL DEFAULT 'coordinator' CHECK (role IN ('super_admin','coordinator')), areas text[] NOT NULL DEFAULT '{}', created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.midia_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), department text,
  department_id uuid REFERENCES public.midia_departments(id) ON DELETE SET NULL ON UPDATE CASCADE,
  service_types text[] NOT NULL DEFAULT '{}', title text, responsible_name text, responsible_phone text, responsible_email text,
  event_date date, event_time time, event_end_date date, event_end_time time, event_location text,
  guests jsonb NOT NULL DEFAULT '[]', briefing text, reference_files jsonb NOT NULL DEFAULT '[]', status text NOT NULL DEFAULT 'pendente',
  deliveries jsonb NOT NULL DEFAULT '[]', notes text DEFAULT '', activity jsonb NOT NULL DEFAULT '[]', comments jsonb NOT NULL DEFAULT '[]',
  created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS midia_requests_created ON public.midia_requests(created_at DESC);
CREATE INDEX IF NOT EXISTS midia_requests_dept ON public.midia_requests(department_id);
CREATE TABLE IF NOT EXISTS public.midia_contents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), title text NOT NULL, type text NOT NULL DEFAULT 'post', url text, description text,
  scheduled_date date, scheduled_time time, thumbnail_url text, attachments jsonb NOT NULL DEFAULT '[]', created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.midia_ai_styles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), nome text NOT NULL, tipo text NOT NULL DEFAULT 'arte', departamento text,
  prompt_base text NOT NULL DEFAULT '', refs jsonb NOT NULL DEFAULT '[]', created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.midia_volunteers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), member_id uuid UNIQUE REFERENCES public.church_members(id) ON DELETE SET NULL,
  name text NOT NULL, email text, phone text, areas text[] NOT NULL DEFAULT '{}',
  status text NOT NULL DEFAULT 'pendente' CHECK (status IN ('pendente','ativo','inativo','rejeitado')),
  xp int NOT NULL DEFAULT 0, level int NOT NULL DEFAULT 1, notes text, whatsapp text, notify boolean NOT NULL DEFAULT true,
  training_stage int NOT NULL DEFAULT 0 CHECK (training_stage BETWEEN 0 AND 4), qualified_roles text[] NOT NULL DEFAULT '{}',
  avatar_url text, avatar_preset text, hobby text, curiosity text, skills jsonb NOT NULL DEFAULT '[]', ranking_optout boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.midia_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), event_date date NOT NULL, title text NOT NULL, content_idea text, notes text,
  areas_needed text[] NOT NULL DEFAULT '{}', area_notes jsonb NOT NULL DEFAULT '{}', roles_needed text[] NOT NULL DEFAULT '{}',
  status text NOT NULL DEFAULT 'aberto', is_training boolean NOT NULL DEFAULT false, training_stage int CHECK (training_stage BETWEEN 1 AND 4),
  min_rating numeric(3,1) NOT NULL DEFAULT 0 CHECK (min_rating BETWEEN 0 AND 10),
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS midia_events_date ON public.midia_events(event_date);
CREATE TABLE IF NOT EXISTS public.midia_event_signups (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), event_id uuid NOT NULL REFERENCES public.midia_events(id) ON DELETE CASCADE,
  volunteer_id uuid NOT NULL REFERENCES public.midia_volunteers(id) ON DELETE CASCADE, area text NOT NULL, role text, volunteer_idea text,
  status text NOT NULL DEFAULT 'proposto', attended_at timestamptz, attended_by text, volunteer_confirmed_at timestamptz, checked_in_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(), UNIQUE (event_id, volunteer_id, area));
CREATE INDEX IF NOT EXISTS midia_signups_vol ON public.midia_event_signups(volunteer_id);
CREATE TABLE IF NOT EXISTS public.midia_availability (
  volunteer_id uuid NOT NULL REFERENCES public.midia_volunteers(id) ON DELETE CASCADE, day date NOT NULL, created_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (volunteer_id, day));
CREATE TABLE IF NOT EXISTS public.midia_feedbacks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), volunteer_id uuid NOT NULL REFERENCES public.midia_volunteers(id) ON DELETE CASCADE,
  event_id uuid REFERENCES public.midia_events(id) ON DELETE SET NULL, area text, rating smallint NOT NULL CHECK (rating BETWEEN 0 AND 10), note text, author text, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.midia_announcements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), message text NOT NULL, areas text[] NOT NULL DEFAULT '{}', pinned boolean NOT NULL DEFAULT true, author text, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.midia_volunteer_area_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), volunteer_id uuid NOT NULL REFERENCES public.midia_volunteers(id) ON DELETE CASCADE, area text NOT NULL,
  status text NOT NULL DEFAULT 'pendente', reason text, created_at timestamptz NOT NULL DEFAULT now(), reviewed_at timestamptz, reviewed_by text, UNIQUE (volunteer_id, area, status));
CREATE TABLE IF NOT EXISTS public.midia_whatsapp_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), volunteer_id uuid NOT NULL REFERENCES public.midia_volunteers(id) ON DELETE CASCADE, kind text NOT NULL, reference text,
  message text, ok boolean NOT NULL DEFAULT true, error text, created_at timestamptz NOT NULL DEFAULT now(), UNIQUE (volunteer_id, kind, reference));
CREATE TABLE IF NOT EXISTS public.midia_study_materials (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), title text NOT NULL, description text, url text, kind text NOT NULL DEFAULT 'link', areas text[] NOT NULL DEFAULT '{}', author text, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.midia_forum_posts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), area text, parent_id uuid REFERENCES public.midia_forum_posts(id) ON DELETE CASCADE,
  author_type text NOT NULL DEFAULT 'volunteer', author_id text, author_name text, body text NOT NULL, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.midia_agenda_categories (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name text NOT NULL UNIQUE, color text NOT NULL DEFAULT '#2B77E4', position int NOT NULL DEFAULT 0, kind text NOT NULL DEFAULT 'evento', created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.midia_agenda_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), category_id uuid REFERENCES public.midia_agenda_categories(id) ON DELETE SET NULL ON UPDATE CASCADE,
  title text NOT NULL, item_date date NOT NULL, start_time time, end_time time, description text, links jsonb NOT NULL DEFAULT '[]', files jsonb NOT NULL DEFAULT '[]',
  people jsonb NOT NULL DEFAULT '[]', created_by text, created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS midia_agenda_items_date ON public.midia_agenda_items(item_date);
CREATE TABLE IF NOT EXISTS public.midia_scale_swaps (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), signup_id uuid NOT NULL REFERENCES public.midia_event_signups(id) ON DELETE CASCADE,
  event_id uuid REFERENCES public.midia_events(id) ON DELETE CASCADE, area text, role text, from_volunteer_id uuid REFERENCES public.midia_volunteers(id) ON DELETE CASCADE,
  to_volunteer_id uuid REFERENCES public.midia_volunteers(id) ON DELETE SET NULL, reason text, status text NOT NULL DEFAULT 'aberta', created_at timestamptz NOT NULL DEFAULT now(), taken_at timestamptz);
CREATE TABLE IF NOT EXISTS public.midia_event_uploads (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), event_id uuid REFERENCES public.midia_events(id) ON DELETE SET NULL, volunteer_id uuid REFERENCES public.midia_volunteers(id) ON DELETE SET NULL,
  area text, note text, files jsonb NOT NULL DEFAULT '[]', created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.midia_gamif_config (
  id int PRIMARY KEY DEFAULT 1 CHECK (id = 1), xp_rules jsonb NOT NULL DEFAULT '{"escala_presenca":50,"escala_antecedencia":10,"treinamento":100,"feedback_por_estrela":20}',
  level_base int NOT NULL DEFAULT 50 CHECK (level_base > 0), notify_gamif boolean NOT NULL DEFAULT false, updated_at timestamptz NOT NULL DEFAULT now(), updated_by text);
INSERT INTO public.midia_gamif_config(id) VALUES (1) ON CONFLICT DO NOTHING;
CREATE TABLE IF NOT EXISTS public.midia_xp_ledger (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), volunteer_id uuid NOT NULL REFERENCES public.midia_volunteers(id) ON DELETE CASCADE, points int NOT NULL CHECK (points <> 0),
  reason text NOT NULL, source text NOT NULL, signup_id uuid, reverses_id uuid REFERENCES public.midia_xp_ledger(id), created_by text, created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (source NOT IN ('ajuste','reconhecimento','estorno') OR coalesce(created_by,'') <> ''));
CREATE INDEX IF NOT EXISTS midia_xp_vol ON public.midia_xp_ledger(volunteer_id, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS midia_xp_reverses ON public.midia_xp_ledger(reverses_id) WHERE reverses_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS midia_xp_signup ON public.midia_xp_ledger(signup_id, source) WHERE signup_id IS NOT NULL AND reverses_id IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS midia_xp_treino ON public.midia_xp_ledger(volunteer_id) WHERE source = 'treinamento';
CREATE TABLE IF NOT EXISTS public.midia_achievements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), volunteer_id uuid NOT NULL REFERENCES public.midia_volunteers(id) ON DELETE CASCADE, code text NOT NULL, title text NOT NULL, earned_at timestamptz NOT NULL DEFAULT now(), UNIQUE (volunteer_id, code));
CREATE TABLE IF NOT EXISTS public.midia_recognitions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), volunteer_id uuid NOT NULL REFERENCES public.midia_volunteers(id) ON DELETE CASCADE, message text NOT NULL CHECK (btrim(message) <> ''),
  bonus_xp int NOT NULL DEFAULT 0 CHECK (bonus_xp BETWEEN 0 AND 200), created_by text NOT NULL, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.midia_rewards (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), volunteer_id uuid NOT NULL REFERENCES public.midia_volunteers(id) ON DELETE CASCADE, item text NOT NULL CHECK (btrim(item) <> ''), note text, delivered_by text NOT NULL, delivered_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.midia_swap_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), signup_id uuid NOT NULL REFERENCES public.midia_event_signups(id) ON DELETE CASCADE, volunteer_id uuid NOT NULL REFERENCES public.midia_volunteers(id) ON DELETE CASCADE,
  event_id uuid NOT NULL REFERENCES public.midia_events(id) ON DELETE CASCADE, reason text, status text NOT NULL DEFAULT 'pendente', resolved_by text, created_at timestamptz NOT NULL DEFAULT now(), resolved_at timestamptz);
CREATE UNIQUE INDEX IF NOT EXISTS midia_swap_pending ON public.midia_swap_requests(signup_id) WHERE status = 'pendente';

INSERT INTO public.midia_agenda_categories(name, color, position, kind) SELECT * FROM (VALUES
  ('Post','#EC4899',0,'post'),('Vídeo gravado','#2B77E4',1,'evento'),('Live','#EF4444',2,'evento'),('Gravação de conteúdo','#C1ED28',3,'evento'),
  ('Ideia de conteúdo p/ culto','#0EA5E9',4,'evento'),('Fotografia','#06B6D4',6,'evento')) x WHERE NOT EXISTS (SELECT 1 FROM public.midia_agenda_categories);
INSERT INTO public.midia_departments(name, church_dept_id) SELECT name, id FROM public.church_departments WHERE active AND public.church_norm(name) <> 'midia'
  AND NOT EXISTS (SELECT 1 FROM public.midia_departments) ON CONFLICT DO NOTHING;

-- ============================================================
-- 2) QUEM É QUEM
-- ============================================================
CREATE OR REPLACE FUNCTION public.midia_is_admin() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT coalesce(public.my_role() IN ('super_admin','pastor','midia'), false)
    OR EXISTS (SELECT 1 FROM midia_admins WHERE user_id = auth.uid() AND role = 'super_admin')
    OR EXISTS (SELECT 1 FROM church_dept_members x JOIN church_departments d ON d.id = x.dept_id WHERE x.member_id = public.church_me() AND x.role = 'lider' AND x.status = 'ativo' AND public.church_norm(d.name) = 'midia')
$$;
CREATE OR REPLACE FUNCTION public.midia_is_staff() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT public.midia_is_admin() OR EXISTS (SELECT 1 FROM midia_admins WHERE user_id = auth.uid())
$$;
CREATE OR REPLACE FUNCTION public.midia_me() RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT id FROM midia_volunteers WHERE member_id = public.church_me() AND status = 'ativo'
$$;
CREATE OR REPLACE FUNCTION public.midia_my_depts() RETURNS uuid[] LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT coalesce(array_agg(md.id), '{}') FROM midia_departments md JOIN church_dept_members x ON x.dept_id = md.church_dept_id
   WHERE x.member_id = public.church_me() AND x.role = 'lider' AND x.status = 'ativo'
$$;
-- equipe ou voluntário ativo
CREATE OR REPLACE FUNCTION public.midia_team_ok() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT public.midia_is_staff() OR public.midia_me() IS NOT NULL $$;
CREATE OR REPLACE FUNCTION public.midia_any() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT public.midia_team_ok() OR cardinality(public.midia_my_depts()) > 0 $$;
-- true = mudança feita pelo próprio banco (importação, troca de escala)
CREATE OR REPLACE FUNCTION public.midia_flag() RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT coalesce(current_setting('midia.interno', true), '') = '1' $$;

-- ============================================================
-- 3) XP E CONQUISTAS (mesmas regras do sistema antigo)
-- ============================================================
CREATE OR REPLACE FUNCTION public.midia_level(p_xp int) RETURNS int LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT 1 + floor(sqrt(greatest(coalesce(p_xp,0),0)::numeric / coalesce((SELECT level_base FROM midia_gamif_config WHERE id = 1), 50)))::int $$;
CREATE OR REPLACE FUNCTION public.midia_rule(p_key text, p_default int) RETURNS int LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT coalesce((SELECT (xp_rules->>p_key)::int FROM midia_gamif_config WHERE id = 1), p_default) $$;
CREATE OR REPLACE FUNCTION public.midia_xp(p_vol uuid, p_points int, p_reason text, p_source text, p_signup uuid, p_by text) RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  INSERT INTO midia_xp_ledger(volunteer_id, points, reason, source, signup_id, created_by) SELECT p_vol, p_points, p_reason, p_source, p_signup, p_by WHERE coalesce(p_points,0) <> 0 ON CONFLICT DO NOTHING $$;
CREATE OR REPLACE FUNCTION public.midia_grant(p_vol uuid, p_code text, p_title text) RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  INSERT INTO midia_achievements(volunteer_id, code, title) VALUES (p_vol, p_code, p_title) ON CONFLICT DO NOTHING $$;

CREATE OR REPLACE FUNCTION public.midia_xp_apply() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v0 int; l0 int; v1 int; l1 int;
BEGIN
  IF NEW.source = 'inicial' OR public.midia_flag() THEN RETURN NEW; END IF;
  SELECT xp, level INTO v0, l0 FROM midia_volunteers WHERE id = NEW.volunteer_id FOR UPDATE;
  IF NOT FOUND THEN RETURN NEW; END IF;
  v1 := greatest(0, v0 + NEW.points); l1 := public.midia_level(v1);
  UPDATE midia_volunteers SET xp = v1, level = l1 WHERE id = NEW.volunteer_id;
  IF l1 > l0 THEN PERFORM public.midia_grant(NEW.volunteer_id, 'nivel_' || n, 'Chegou ao nível ' || n) FROM generate_series(l0 + 1, l1) n; END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS midia_xp_apply ON public.midia_xp_ledger;
CREATE TRIGGER midia_xp_apply AFTER INSERT ON public.midia_xp_ledger FOR EACH ROW EXECUTE FUNCTION public.midia_xp_apply();

CREATE OR REPLACE FUNCTION public.midia_check_achievements(p_vol uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE s int; c int; k int; r record;
BEGIN
  SELECT count(*), count(checked_in_at) INTO s, c FROM midia_event_signups WHERE volunteer_id = p_vol AND attended_at IS NOT NULL;
  FOR r IN SELECT * FROM (VALUES (1,'primeira_escala','Primeira escala servida'),(5,'escalas_5','5 escalas servidas'),(10,'escalas_10','10 escalas servidas'),(25,'escalas_25','25 escalas servidas')) x(n, code, title) WHERE s >= n LOOP
    PERFORM public.midia_grant(p_vol, r.code, r.title); END LOOP;
  IF c >= 5 THEN PERFORM public.midia_grant(p_vol, 'checkin_5', 'Sempre presente: 5 check-ins no dia'); END IF;
  SELECT coalesce(max(n),0) INTO k FROM (SELECT count(*) n FROM (SELECT wk - row_number() OVER (ORDER BY wk) g FROM (
    SELECT DISTINCT ((date_trunc('week', e.event_date::timestamp)::date - date '2001-01-01') / 7)::bigint wk FROM midia_event_signups x JOIN midia_events e ON e.id = x.event_id WHERE x.volunteer_id = p_vol AND x.attended_at IS NOT NULL) w) z GROUP BY g) y;
  IF k >= 4 THEN PERFORM public.midia_grant(p_vol, 'sequencia_4', '4 semanas seguidas servindo'); END IF;
END $$;

CREATE OR REPLACE FUNCTION public.midia_signup_after() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE d date; t text; o midia_xp_ledger; m uuid;
BEGIN
  SELECT event_date, title INTO d, t FROM midia_events WHERE id = NEW.event_id;
  IF TG_OP = 'UPDATE' AND NOT public.midia_flag() THEN
    IF NEW.volunteer_confirmed_at IS NOT NULL AND OLD.volunteer_confirmed_at IS NULL AND NEW.status <> 'recusado' AND d > public.church_today() THEN
      PERFORM public.midia_xp(NEW.volunteer_id, public.midia_rule('escala_antecedencia',10), 'Confirmou a escala com antecedência', 'antecedencia', NEW.id, 'sistema'); END IF;
    IF NEW.attended_at IS NOT NULL AND OLD.attended_at IS NULL THEN
      PERFORM public.midia_xp(NEW.volunteer_id, public.midia_rule('escala_presenca',50), 'Serviu na escala (presença confirmada)', 'escala', NEW.id, coalesce(NEW.attended_by,'líder'));
      PERFORM public.midia_check_achievements(NEW.volunteer_id); END IF;
    IF NEW.attended_at IS NULL AND OLD.attended_at IS NOT NULL THEN
      SELECT * INTO o FROM midia_xp_ledger l WHERE l.signup_id = NEW.id AND l.source = 'escala' AND NOT EXISTS (SELECT 1 FROM midia_xp_ledger r WHERE r.reverses_id = l.id) LIMIT 1;
      IF o.id IS NOT NULL THEN -- libera o lançamento para poder marcar presença de novo
        INSERT INTO midia_xp_ledger(volunteer_id, points, reason, source, reverses_id, created_by) VALUES (o.volunteer_id, -o.points, 'Estorno: presença desmarcada', 'estorno', o.id, coalesce(OLD.attended_by,'líder'));
        UPDATE midia_xp_ledger SET signup_id = NULL WHERE id = o.id; END IF; END IF;
  END IF;
  -- quem serviu na mídia aparece como presente no Radar da igreja
  SELECT member_id INTO m FROM midia_volunteers WHERE id = NEW.volunteer_id;
  IF m IS NOT NULL AND (NEW.attended_at IS NOT NULL OR NEW.checked_in_at IS NOT NULL) AND d <= public.church_today() THEN
    INSERT INTO church_presence_ext(source, ref, member_id, day, label) VALUES ('midia', NEW.id::text, m, d, 'Mídia: ' || left(t,100)) ON CONFLICT (source, ref) DO UPDATE SET member_id = excluded.member_id, day = excluded.day, label = excluded.label;
  ELSE DELETE FROM church_presence_ext WHERE source = 'midia' AND ref = NEW.id::text; END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS midia_signup_after ON public.midia_event_signups;
CREATE TRIGGER midia_signup_after AFTER INSERT OR UPDATE ON public.midia_event_signups FOR EACH ROW EXECUTE FUNCTION public.midia_signup_after();

CREATE OR REPLACE FUNCTION public.midia_feedback_after() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$ BEGIN
  IF NOT public.midia_flag() THEN PERFORM public.midia_xp(NEW.volunteer_id, NEW.rating * public.midia_rule('feedback_por_estrela',20), 'Retorno do líder (' || NEW.rating || ' estrelas)', 'feedback', NULL, coalesce(NEW.author,'líder')); END IF; RETURN NEW; END $$;
DROP TRIGGER IF EXISTS midia_feedback_after ON public.midia_feedbacks;
CREATE TRIGGER midia_feedback_after AFTER INSERT ON public.midia_feedbacks FOR EACH ROW EXECUTE FUNCTION public.midia_feedback_after();
CREATE OR REPLACE FUNCTION public.midia_recognition_after() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$ BEGIN
  IF NOT public.midia_flag() THEN PERFORM public.midia_xp(NEW.volunteer_id, NEW.bonus_xp, 'Reconhecimento: ' || left(NEW.message,80), 'reconhecimento', NULL, NEW.created_by);
    PERFORM public.midia_grant(NEW.volunteer_id, 'reconhecido', 'Reconhecido pela liderança'); END IF; RETURN NEW; END $$;
DROP TRIGGER IF EXISTS midia_recognition_after ON public.midia_recognitions;
CREATE TRIGGER midia_recognition_after AFTER INSERT ON public.midia_recognitions FOR EACH ROW EXECUTE FUNCTION public.midia_recognition_after();

-- Voluntário: trava o que ele não pode mudar; aprovado entra no departamento Mídia
CREATE OR REPLACE FUNCTION public.midia_volunteer_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE keep midia_volunteers := OLD; BEGIN
  NEW.updated_at := now();
  IF auth.uid() IS NULL OR public.midia_flag() OR pg_trigger_depth() > 1 OR public.midia_is_staff() THEN RETURN NEW; END IF;
  keep.phone := NEW.phone; keep.whatsapp := NEW.whatsapp; keep.notify := NEW.notify; keep.hobby := NEW.hobby; keep.curiosity := NEW.curiosity; keep.skills := NEW.skills;
  keep.avatar_url := NEW.avatar_url; keep.avatar_preset := NEW.avatar_preset; keep.ranking_optout := NEW.ranking_optout; keep.updated_at := now();
  RETURN keep;
END $$;
DROP TRIGGER IF EXISTS midia_volunteer_guard ON public.midia_volunteers;
CREATE TRIGGER midia_volunteer_guard BEFORE UPDATE ON public.midia_volunteers FOR EACH ROW EXECUTE FUNCTION public.midia_volunteer_guard();
CREATE OR REPLACE FUNCTION public.midia_volunteer_after() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$ BEGIN
  IF TG_OP = 'UPDATE' AND NOT public.midia_flag() AND NEW.training_stage = 4 AND OLD.training_stage < 4 THEN
    PERFORM public.midia_xp(NEW.id, public.midia_rule('treinamento',100), 'Concluiu o treinamento', 'treinamento', NULL, 'sistema'); PERFORM public.midia_grant(NEW.id, 'treinamento', 'Formado no treinamento'); END IF;
  IF NEW.status = 'ativo' AND NEW.member_id IS NOT NULL AND (TG_OP = 'INSERT' OR OLD.status <> 'ativo' OR OLD.member_id IS DISTINCT FROM NEW.member_id) THEN
    INSERT INTO church_dept_members(dept_id, member_id, status) SELECT id, NEW.member_id, 'ativo' FROM church_departments WHERE public.church_norm(name) = 'midia'
    ON CONFLICT (dept_id, member_id) DO UPDATE SET status = 'ativo'; END IF;
  RETURN NEW; END $$;
DROP TRIGGER IF EXISTS midia_volunteer_after ON public.midia_volunteers;
CREATE TRIGGER midia_volunteer_after AFTER INSERT OR UPDATE ON public.midia_volunteers FOR EACH ROW EXECUTE FUNCTION public.midia_volunteer_after();

-- Escala: voluntário só pede vaga, confirma, faz check-in no dia e escreve a ideia dele
CREATE OR REPLACE FUNCTION public.midia_signup_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE keep midia_event_signups; BEGIN
  IF auth.uid() IS NULL OR public.midia_flag() OR pg_trigger_depth() > 1 OR public.midia_is_staff() THEN RETURN NEW; END IF;
  IF TG_OP = 'INSERT' THEN NEW.status := 'proposto'; NEW.attended_at := NULL; NEW.attended_by := NULL; NEW.volunteer_confirmed_at := NULL; NEW.checked_in_at := NULL; NEW.created_at := now(); RETURN NEW; END IF;
  keep := OLD; keep.volunteer_idea := NEW.volunteer_idea;
  IF OLD.volunteer_confirmed_at IS NULL AND NEW.volunteer_confirmed_at IS NOT NULL AND OLD.status = 'confirmado' THEN keep.volunteer_confirmed_at := now(); END IF;
  IF OLD.checked_in_at IS NULL AND NEW.checked_in_at IS NOT NULL THEN
    IF OLD.status <> 'confirmado' OR (SELECT event_date FROM midia_events WHERE id = OLD.event_id) <> public.church_today() THEN RAISE EXCEPTION 'O check-in abre só no dia da escala.'; END IF;
    keep.checked_in_at := now(); END IF;
  RETURN keep;
END $$;
DROP TRIGGER IF EXISTS midia_signup_guard ON public.midia_event_signups;
CREATE TRIGGER midia_signup_guard BEFORE INSERT OR UPDATE ON public.midia_event_signups FOR EACH ROW EXECUTE FUNCTION public.midia_signup_guard();
-- Pedido do departamento: ele manda e conversa; situação e entregas são da equipe
CREATE OR REPLACE FUNCTION public.midia_request_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$ BEGIN
  IF auth.uid() IS NULL OR public.midia_flag() OR public.midia_is_staff() THEN RETURN NEW; END IF;
  SELECT name INTO NEW.department FROM midia_departments WHERE id = NEW.department_id;
  IF TG_OP = 'INSERT' THEN NEW.status := 'pendente'; NEW.deliveries := '[]'; NEW.notes := ''; NEW.created_at := now();
  ELSE NEW.status := OLD.status; NEW.deliveries := OLD.deliveries; NEW.notes := OLD.notes; NEW.created_at := OLD.created_at; END IF;
  RETURN NEW; END $$;
DROP TRIGGER IF EXISTS midia_request_guard ON public.midia_requests;
CREATE TRIGGER midia_request_guard BEFORE INSERT OR UPDATE ON public.midia_requests FOR EACH ROW EXECUTE FUNCTION public.midia_request_guard();
CREATE OR REPLACE FUNCTION public.midia_forum_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$ BEGIN
  IF auth.uid() IS NULL OR public.midia_flag() OR public.midia_is_staff() THEN RETURN NEW; END IF;
  NEW.author_type := 'volunteer'; NEW.author_id := public.midia_me()::text; SELECT name INTO NEW.author_name FROM midia_volunteers WHERE id = public.midia_me(); RETURN NEW; END $$;
DROP TRIGGER IF EXISTS midia_forum_guard ON public.midia_forum_posts;
CREATE TRIGGER midia_forum_guard BEFORE INSERT ON public.midia_forum_posts FOR EACH ROW EXECUTE FUNCTION public.midia_forum_guard();

-- ============================================================
-- 4) PERMISSÕES POR LINHA
-- ============================================================
DO $$ DECLARE t text; p text; BEGIN
  FOR t IN SELECT tablename FROM pg_tables WHERE schemaname = 'public' AND tablename LIKE 'midia\_%' LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    FOR p IN SELECT policyname FROM pg_policies WHERE schemaname = 'public' AND tablename = t LOOP EXECUTE format('DROP POLICY %I ON public.%I', p, t); END LOOP;
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon', t);
    EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON public.%I TO authenticated', t);
    IF t NOT IN ('midia_admins','midia_gamif_config','midia_xp_ledger','midia_achievements') THEN
      EXECUTE format('CREATE POLICY equipe ON public.%I FOR ALL TO authenticated USING ((SELECT public.midia_is_staff())) WITH CHECK ((SELECT public.midia_is_staff()))', t); END IF;
    BEGIN EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', t); EXCEPTION WHEN OTHERS THEN NULL; END;
  END LOOP;
  -- leitura de toda a equipe e dos voluntários ativos
  FOREACH t IN ARRAY ARRAY['events','event_signups','availability','announcements','study_materials','forum_posts','agenda_categories','agenda_items','scale_swaps','achievements','recognitions','rewards','contents'] LOOP
    EXECUTE format('CREATE POLICY ler ON public.midia_%s FOR SELECT TO authenticated USING ((SELECT public.midia_team_ok()))', t); END LOOP;
  FOREACH t IN ARRAY ARRAY['departments','ai_styles','gamif_config'] LOOP
    EXECUTE format('CREATE POLICY ler ON public.midia_%s FOR SELECT TO authenticated USING ((SELECT public.midia_any()))', t); END LOOP;
END $$;
CREATE POLICY ler ON public.midia_admins FOR SELECT TO authenticated USING ((SELECT public.midia_is_staff()));
CREATE POLICY equipe ON public.midia_gamif_config FOR ALL TO authenticated USING ((SELECT public.midia_is_admin())) WITH CHECK ((SELECT public.midia_is_admin()));
-- histórico de XP: só entra linha, nunca muda (voluntário lê pela função midia_ledger, sem o motivo dos colegas)
CREATE POLICY ler ON public.midia_xp_ledger FOR SELECT TO authenticated USING ((SELECT public.midia_is_staff()) OR volunteer_id = (SELECT public.midia_me()));
CREATE POLICY lancar ON public.midia_xp_ledger FOR INSERT TO authenticated WITH CHECK ((SELECT public.midia_is_staff()));
-- o que é do próprio voluntário
CREATE POLICY meu ON public.midia_volunteers FOR SELECT TO authenticated USING (member_id = (SELECT public.church_me()));
CREATE POLICY meu_muda ON public.midia_volunteers FOR UPDATE TO authenticated USING (id = (SELECT public.midia_me())) WITH CHECK (id = (SELECT public.midia_me()));
CREATE POLICY meu ON public.midia_event_signups FOR INSERT TO authenticated WITH CHECK (volunteer_id = (SELECT public.midia_me()));
CREATE POLICY meu_muda ON public.midia_event_signups FOR UPDATE TO authenticated USING (volunteer_id = (SELECT public.midia_me())) WITH CHECK (volunteer_id = (SELECT public.midia_me()));
CREATE POLICY meu_sai ON public.midia_event_signups FOR DELETE TO authenticated USING (volunteer_id = (SELECT public.midia_me()) AND attended_at IS NULL);
CREATE POLICY meu ON public.midia_availability FOR ALL TO authenticated USING (volunteer_id = (SELECT public.midia_me())) WITH CHECK (volunteer_id = (SELECT public.midia_me()));
CREATE POLICY meu ON public.midia_feedbacks FOR SELECT TO authenticated USING (volunteer_id = (SELECT public.midia_me()));
CREATE POLICY meu ON public.midia_volunteer_area_requests FOR SELECT TO authenticated USING (volunteer_id = (SELECT public.midia_me()));
CREATE POLICY meu_pede ON public.midia_volunteer_area_requests FOR INSERT TO authenticated WITH CHECK (volunteer_id = (SELECT public.midia_me()) AND status = 'pendente');
CREATE POLICY meu ON public.midia_forum_posts FOR INSERT TO authenticated WITH CHECK (author_id = (SELECT public.midia_me())::text);
CREATE POLICY meu_sai ON public.midia_forum_posts FOR DELETE TO authenticated USING (author_type = 'volunteer' AND author_id = (SELECT public.midia_me())::text);
CREATE POLICY meu ON public.midia_scale_swaps FOR INSERT TO authenticated WITH CHECK (from_volunteer_id = (SELECT public.midia_me()) AND status = 'aberta' AND to_volunteer_id IS NULL
  AND EXISTS (SELECT 1 FROM public.midia_event_signups s WHERE s.id = signup_id AND s.volunteer_id = (SELECT public.midia_me()) AND s.event_id = midia_scale_swaps.event_id AND s.area IS NOT DISTINCT FROM midia_scale_swaps.area));
CREATE POLICY meu_muda ON public.midia_scale_swaps FOR UPDATE TO authenticated USING (from_volunteer_id = (SELECT public.midia_me()) AND status = 'aberta') WITH CHECK (from_volunteer_id = (SELECT public.midia_me()) AND status = 'cancelada');
CREATE POLICY meu ON public.midia_swap_requests FOR SELECT TO authenticated USING (volunteer_id = (SELECT public.midia_me()));
CREATE POLICY meu_pede ON public.midia_swap_requests FOR INSERT TO authenticated WITH CHECK (volunteer_id = (SELECT public.midia_me()) AND status = 'pendente'
  AND EXISTS (SELECT 1 FROM public.midia_event_signups s WHERE s.id = signup_id AND s.volunteer_id = (SELECT public.midia_me())));
CREATE POLICY meu_muda ON public.midia_swap_requests FOR UPDATE TO authenticated USING (volunteer_id = (SELECT public.midia_me()) AND status = 'pendente') WITH CHECK (volunteer_id = (SELECT public.midia_me()) AND status = 'cancelado');
CREATE POLICY meu ON public.midia_event_uploads FOR SELECT TO authenticated USING (volunteer_id = (SELECT public.midia_me()));
CREATE POLICY meu_manda ON public.midia_event_uploads FOR INSERT TO authenticated WITH CHECK (volunteer_id = (SELECT public.midia_me()));
-- líder de departamento: só os pedidos do departamento dele
CREATE POLICY depto ON public.midia_requests FOR SELECT TO authenticated USING (department_id = ANY ((SELECT public.midia_my_depts())::uuid[]));
CREATE POLICY depto_manda ON public.midia_requests FOR INSERT TO authenticated WITH CHECK (department_id = ANY ((SELECT public.midia_my_depts())::uuid[]));
CREATE POLICY depto_muda ON public.midia_requests FOR UPDATE TO authenticated USING (department_id = ANY ((SELECT public.midia_my_depts())::uuid[])) WITH CHECK (department_id = ANY ((SELECT public.midia_my_depts())::uuid[]));

-- ============================================================
-- 5) FUNÇÕES QUE A TELA USA
-- ============================================================
-- Liga voluntário antigo ao cadastro de membro (e-mail igual, ou celular + primeiro nome). Só quando não há dúvida.
CREATE OR REPLACE FUNCTION public.midia_link() RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE n int; BEGIN
  PERFORM set_config('midia.interno','1',true);
  WITH c AS (SELECT v.id vid, m.id mid FROM midia_volunteers v JOIN church_members m ON m.status = 'ativo' AND public.church_first_name(v.name) = public.church_first_name(m.full_name)
      AND ((m.email LIKE '%@%' AND lower(v.email) = lower(m.email)) OR (public.church_phone_key(m.mobile) <> '' AND public.church_phone_key(m.mobile) IN (public.church_phone_key(v.whatsapp), public.church_phone_key(v.phone))))
    WHERE v.member_id IS NULL AND NOT EXISTS (SELECT 1 FROM midia_volunteers z WHERE z.member_id = m.id)),
  u AS (SELECT * FROM c WHERE (SELECT count(*) FROM c a WHERE a.vid = c.vid) = 1 AND (SELECT count(*) FROM c b WHERE b.mid = c.mid) = 1)
  UPDATE midia_volunteers v SET member_id = u.mid FROM u WHERE v.id = u.vid;
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n > 0 THEN UPDATE midia_event_signups s SET volunteer_id = s.volunteer_id WHERE attended_at IS NOT NULL OR checked_in_at IS NOT NULL; END IF;
  PERFORM set_config('midia.interno','',true); RETURN n;
END $$;

-- Primeira chamada da tela: quem é a pessoa na mídia
CREATE OR REPLACE FUNCTION public.midia_boot() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE a midia_admins; v midia_volunteers; me uuid := public.church_me(); r record; BEGIN
  IF auth.uid() IS NULL THEN RETURN jsonb_build_object('kind','fora'); END IF;
  -- todo departamento que a pessoa lidera precisa existir na lista da mídia
  FOR r IN SELECT d.id, d.name FROM church_dept_members x JOIN church_departments d ON d.id = x.dept_id WHERE me IS NOT NULL AND x.member_id = me AND x.role = 'lider' AND x.status = 'ativo' AND d.active
      AND public.church_norm(d.name) <> 'midia' AND NOT EXISTS (SELECT 1 FROM midia_departments z WHERE z.church_dept_id = d.id) LOOP
    UPDATE midia_departments SET church_dept_id = r.id WHERE id = (SELECT id FROM midia_departments WHERE church_dept_id IS NULL AND public.church_norm(name) = public.church_norm(r.name) LIMIT 1);
    IF NOT FOUND THEN INSERT INTO midia_departments(name, church_dept_id) VALUES (r.name, r.id) ON CONFLICT DO NOTHING; END IF;
  END LOOP;
  SELECT * INTO a FROM midia_admins WHERE user_id = auth.uid();
  SELECT * INTO v FROM midia_volunteers WHERE member_id = me AND me IS NOT NULL;
  RETURN jsonb_build_object('name', public.church_who(), 'member', me IS NOT NULL,
    'admin', CASE WHEN public.midia_is_staff() THEN jsonb_build_object('id', coalesce(a.id, auth.uid()), 'name', public.church_who(), 'username', coalesce(a.username,''), 'email', coalesce(a.email,''),
        'role', CASE WHEN public.midia_is_admin() THEN 'super_admin' ELSE 'coordinator' END, 'areas', CASE WHEN public.midia_is_admin() THEN '[]'::jsonb ELSE to_jsonb(a.areas) END) END,
    'volunteer', v.id, 'volunteer_status', v.status,
    'departments', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'created_at', created_at) ORDER BY name), '[]') FROM midia_departments WHERE id = ANY (public.midia_my_depts())),
    'empty', public.midia_is_admin() AND NOT EXISTS (SELECT 1 FROM midia_events) AND NOT EXISTS (SELECT 1 FROM midia_volunteers) AND NOT EXISTS (SELECT 1 FROM midia_requests));
END $$;
-- Membro se oferece para servir na mídia
CREATE OR REPLACE FUNCTION public.midia_join(p_areas text[]) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE m church_members; BEGIN
  SELECT * INTO m FROM church_members WHERE id = public.church_me();
  IF m.id IS NULL THEN RAISE EXCEPTION 'Entre com o seu acesso de membro.'; END IF;
  IF coalesce(cardinality(p_areas),0) NOT BETWEEN 1 AND 10 THEN RAISE EXCEPTION 'Escolha pelo menos uma área.'; END IF;
  INSERT INTO midia_volunteers(member_id, name, email, phone, whatsapp, areas) VALUES (m.id, m.full_name, nullif(m.email,''), m.mobile, m.mobile, p_areas)
  ON CONFLICT (member_id) DO UPDATE SET areas = excluded.areas WHERE midia_volunteers.status = 'pendente';
END $$;
-- Time: colega não vê telefone, e-mail nem anotação do outro
CREATE OR REPLACE FUNCTION public.midia_team() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE st boolean := public.midia_is_staff(); me uuid := public.midia_me(); BEGIN
  IF NOT public.midia_team_ok() THEN RETURN '[]'; END IF;
  RETURN (SELECT coalesce(jsonb_agg(CASE WHEN st THEN to_jsonb(v) WHEN v.id = me THEN to_jsonb(v) - 'notes' ELSE to_jsonb(v) - ARRAY['notes','phone','whatsapp','email','member_id'] END ORDER BY v.created_at DESC), '[]')
    FROM midia_volunteers v WHERE st OR v.status = 'ativo');
END $$;
CREATE OR REPLACE FUNCTION public.midia_ledger() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE st boolean := public.midia_is_staff(); me uuid := public.midia_me(); BEGIN
  IF NOT public.midia_team_ok() THEN RETURN '[]'; END IF;
  RETURN (SELECT coalesce(jsonb_agg(CASE WHEN st OR l.volunteer_id = me THEN to_jsonb(l) ELSE jsonb_build_object('id', l.id, 'volunteer_id', l.volunteer_id, 'points', l.points, 'source', l.source, 'created_at', l.created_at) END ORDER BY l.created_at DESC), '[]')
    FROM (SELECT * FROM midia_xp_ledger ORDER BY created_at DESC LIMIT 1500) l);
END $$;
-- Colega assume a vaga oferecida
CREATE OR REPLACE FUNCTION public.midia_take_swap(p_swap uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE s midia_scale_swaps; me uuid := public.midia_me(); v midia_volunteers; BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Só voluntário ativo pode assumir.'; END IF;
  SELECT * INTO v FROM midia_volunteers WHERE id = me; SELECT * INTO s FROM midia_scale_swaps WHERE id = p_swap FOR UPDATE;
  IF s.id IS NULL OR s.status <> 'aberta' OR NOT EXISTS (SELECT 1 FROM midia_event_signups WHERE id = s.signup_id AND volunteer_id = s.from_volunteer_id) THEN RAISE EXCEPTION 'Alguém já assumiu essa vaga.'; END IF;
  IF s.from_volunteer_id = me OR NOT (s.area = ANY (v.areas)) OR (coalesce(s.role,'') <> '' AND NOT (s.role = ANY (v.qualified_roles))) THEN RAISE EXCEPTION 'Você não está habilitado nesta função.'; END IF;
  IF (SELECT event_date FROM midia_events WHERE id = s.event_id) < public.church_today() THEN RAISE EXCEPTION 'Essa escala já passou.'; END IF;
  IF EXISTS (SELECT 1 FROM midia_event_signups WHERE event_id = s.event_id AND volunteer_id = me AND status = 'confirmado') THEN RAISE EXCEPTION 'Você já está nesta escala.'; END IF;
  PERFORM set_config('midia.interno','1',true);
  DELETE FROM midia_event_signups WHERE event_id = s.event_id AND volunteer_id = me AND area = s.area;
  UPDATE midia_event_signups SET volunteer_id = me, status = 'confirmado', volunteer_confirmed_at = NULL, checked_in_at = NULL WHERE id = s.signup_id;
  UPDATE midia_scale_swaps SET status = 'assumida', to_volunteer_id = me, taken_at = now() WHERE id = s.id;
  UPDATE midia_swap_requests SET status = 'resolvido', resolved_by = v.name, resolved_at = now() WHERE signup_id = s.signup_id AND status = 'pendente';
  PERFORM set_config('midia.interno','',true);
END $$;
-- Libera alguém na equipe da mídia pelo login que a pessoa já tem (e-mail de Acessos, ou CPF de membro)
CREATE OR REPLACE FUNCTION public.midia_admin_save(p_id uuid, p_login text, p_name text, p_role text, p_areas text[], p_email text DEFAULT NULL) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE l text := lower(btrim(coalesce(p_login,''))); u uuid; BEGIN
  IF NOT public.midia_is_admin() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  IF p_role NOT IN ('super_admin','coordinator') THEN RAISE EXCEPTION 'Grau inválido.'; END IF;
  IF l LIKE '%@%' THEN SELECT user_id INTO u FROM profiles WHERE lower(email) = l AND active;
  ELSE l := regexp_replace(l, '\D', '', 'g'); SELECT user_id INTO u FROM church_members WHERE cpf = l AND status = 'ativo'; END IF;
  IF u IS NULL THEN RAISE EXCEPTION 'Não achei esse login. Use o e-mail de Acessos ou o CPF de um membro que já entra no app.'; END IF;
  IF p_id IS NULL THEN INSERT INTO midia_admins(user_id, name, username, email, role, areas) VALUES (u, btrim(p_name), l, nullif(btrim(p_email),''), p_role, coalesce(p_areas,'{}'))
    ON CONFLICT (user_id) DO UPDATE SET name = excluded.name, email = excluded.email, role = excluded.role, areas = excluded.areas;
  ELSE UPDATE midia_admins SET user_id = u, name = btrim(p_name), username = l, email = nullif(btrim(p_email),''), role = p_role, areas = coalesce(p_areas,'{}') WHERE id = p_id; END IF;
END $$;
CREATE OR REPLACE FUNCTION public.midia_admin_delete(p_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN IF NOT public.midia_is_admin() THEN RAISE EXCEPTION 'Sem permissão.'; END IF; DELETE FROM midia_admins WHERE id = p_id; END $$;

-- App do membro: minhas escalas da mídia
CREATE OR REPLACE FUNCTION public.midia_my_shifts() RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT jsonb_build_object('open', public.midia_any(), 'status', (SELECT status FROM midia_volunteers WHERE member_id = public.church_me()), 'shifts', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'area', s.area, 'role', s.role, 'status', s.status,
      'volunteer_confirmed_at', s.volunteer_confirmed_at, 'events', jsonb_build_object('event_date', e.event_date, 'title', e.title)) ORDER BY e.event_date), '[]')
    FROM midia_event_signups s JOIN midia_events e ON e.id = s.event_id WHERE s.volunteer_id = public.midia_me() AND s.status <> 'recusado' AND e.event_date >= public.church_today()))
$$;

-- Traz os dados do sistema antigo. A tela lê lá (sem senhas) e manda para cá. Pode repetir: não duplica.
CREATE OR REPLACE FUNCTION public.midia_import(p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE t text; cols text; n int; res jsonb := '{}'; BEGIN
  IF NOT public.midia_is_admin() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  PERFORM set_config('midia.interno','1',true);
  FOREACH t IN ARRAY ARRAY['departments','agenda_categories','volunteers','events','event_signups','availability','feedbacks','announcements','volunteer_area_requests','study_materials','forum_posts',
      'contents','ai_styles','requests','agenda_items','scale_swaps','event_uploads','swap_requests','recognitions','rewards','achievements','whatsapp_log','xp_ledger','gamif_config'] LOOP
    CONTINUE WHEN jsonb_typeof(p->t) IS DISTINCT FROM 'array' OR jsonb_array_length(p->t) = 0;
    SELECT string_agg(quote_ident(c.column_name), ',') INTO cols FROM information_schema.columns c WHERE c.table_schema = 'public' AND c.table_name = 'midia_' || t
      AND c.column_name NOT IN ('member_id','church_dept_id') AND (p->t->0) ? c.column_name;
    EXECUTE format('INSERT INTO midia_%s(%s) SELECT %s FROM jsonb_populate_recordset(NULL::midia_%s, $1) ', t, cols, cols, t)
      || CASE WHEN t IN ('departments','agenda_categories') THEN 'ON CONFLICT (name) DO UPDATE SET id = excluded.id'
              WHEN t = 'gamif_config' THEN 'ON CONFLICT (id) DO UPDATE SET xp_rules = excluded.xp_rules, level_base = excluded.level_base' ELSE 'ON CONFLICT DO NOTHING' END USING p->t;
    GET DIAGNOSTICS n = ROW_COUNT; res := res || jsonb_build_object(t, n);
  END LOOP;
  INSERT INTO midia_xp_ledger(volunteer_id, points, reason, source, created_by) SELECT v.id, v.xp, 'XP acumulado antes do histórico', 'inicial', 'sistema' FROM midia_volunteers v WHERE v.xp > 0 AND NOT EXISTS (SELECT 1 FROM midia_xp_ledger l WHERE l.volunteer_id = v.id);
  UPDATE midia_departments md SET church_dept_id = d.id FROM church_departments d WHERE md.church_dept_id IS NULL AND public.church_norm(d.name) = public.church_norm(md.name) AND NOT EXISTS (SELECT 1 FROM midia_departments z WHERE z.church_dept_id = d.id);
  n := public.midia_link();
  RETURN res || jsonb_build_object('ligados', n);
END $$;

-- ============================================================
-- 6) ARQUIVOS E LIBERAÇÃO DAS FUNÇÕES
-- ============================================================
INSERT INTO storage.buckets (id, name, public, file_size_limit) VALUES ('midia','midia', true, 52428800) ON CONFLICT (id) DO UPDATE SET public = true, file_size_limit = 52428800;
DROP POLICY IF EXISTS midia_ver ON storage.objects;    CREATE POLICY midia_ver ON storage.objects FOR SELECT TO authenticated USING (bucket_id = 'midia' AND (SELECT public.midia_any()));
DROP POLICY IF EXISTS midia_enviar ON storage.objects; CREATE POLICY midia_enviar ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id = 'midia' AND (SELECT public.midia_any()));
DROP POLICY IF EXISTS midia_apagar ON storage.objects; CREATE POLICY midia_apagar ON storage.objects FOR DELETE TO authenticated USING (bucket_id = 'midia' AND ((SELECT public.midia_is_staff()) OR owner = auth.uid()));
DROP POLICY IF EXISTS sem_login_de_membro ON storage.objects;
CREATE POLICY sem_login_de_membro ON storage.objects AS RESTRICTIVE FOR ALL TO authenticated
  USING (bucket_id IN ('church-news','midia') OR NOT (SELECT public.church_is_app_user())) WITH CHECK (bucket_id IN ('church-news','midia') OR NOT (SELECT public.church_is_app_user()));

DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT p.oid::regprocedure AS f, p.proname AS n FROM pg_proc p JOIN pg_namespace s ON s.oid = p.pronamespace WHERE s.nspname = 'public' AND p.proname LIKE 'midia\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', r.f);
    IF r.n IN ('midia_is_admin','midia_is_staff','midia_me','midia_my_depts','midia_team_ok','midia_any','midia_boot','midia_join','midia_team','midia_ledger','midia_take_swap','midia_admin_save','midia_admin_delete','midia_my_shifts','midia_import') THEN
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', r.f); END IF;
  END LOOP;
END $$;
NOTIFY pgrst, 'reload schema';
COMMIT;
