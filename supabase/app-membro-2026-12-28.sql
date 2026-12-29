-- App do membro, departamentos, eventos/check-in, escalas, notícias e radar — 28/12/2026
-- Rodar uma vez no Supabase → SQL Editor. Pode rodar de novo sem estragar.
-- Precisa antes: membros-ficha-2026-12-21.sql e acessos-email-senha-2026-12-22.sql
-- Plano completo: docs/PLANO-APP-MEMBRO.md
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

-- ============================================================
-- 1) TABELAS
-- ============================================================
ALTER TABLE public.church_members
  ADD COLUMN IF NOT EXISTS user_id uuid,
  ADD COLUMN IF NOT EXISTS gvv_candidate_id uuid REFERENCES public.gvv_candidates(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS manual_tag text,
  ADD COLUMN IF NOT EXISTS manual_tag_reason text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS manual_tag_until date;
CREATE UNIQUE INDEX IF NOT EXISTS church_members_user_unique ON public.church_members(user_id) WHERE user_id IS NOT NULL;
ALTER TABLE public.gvv_members ADD COLUMN IF NOT EXISTS church_member_id uuid REFERENCES public.church_members(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS gvv_members_church ON public.gvv_members(church_member_id) WHERE church_member_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.church_settings (
  id int PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  green int NOT NULL DEFAULT 14, yellow int NOT NULL DEFAULT 20, orange int NOT NULL DEFAULT 29,
  CHECK (green > 0 AND yellow > green AND orange > yellow)
);
INSERT INTO public.church_settings(id) VALUES (1) ON CONFLICT DO NOTHING;

-- Foto do membro (já comprimida no aparelho)
CREATE TABLE IF NOT EXISTS public.church_photos (
  member_id uuid PRIMARY KEY REFERENCES public.church_members(id) ON DELETE CASCADE,
  photo text NOT NULL, thumb text NOT NULL, updated_at timestamptz NOT NULL DEFAULT now()
);
-- Foto e senha (hash) que vieram na ficha, até a aprovação
CREATE TABLE IF NOT EXISTS public.church_form_extras (
  form_id uuid PRIMARY KEY REFERENCES public.church_member_forms(id) ON DELETE CASCADE,
  photo text, thumb text, pass_hash text
);
CREATE TABLE IF NOT EXISTS public.church_app_codes (
  member_id uuid PRIMARY KEY REFERENCES public.church_members(id) ON DELETE CASCADE,
  code_hash text NOT NULL, expires_at timestamptz NOT NULL, attempts int NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS public.church_departments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL CHECK (char_length(btrim(name)) BETWEEN 2 AND 60),
  color text NOT NULL DEFAULT '#2B77E4' CHECK (color ~ '^#[0-9A-Fa-f]{6}$'),
  description text NOT NULL DEFAULT '',
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS church_departments_name ON public.church_departments(lower(name));
CREATE TABLE IF NOT EXISTS public.church_dept_members (
  dept_id uuid NOT NULL REFERENCES public.church_departments(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.church_members(id) ON DELETE CASCADE,
  role text NOT NULL DEFAULT 'membro' CHECK (role IN ('membro','lider')),
  status text NOT NULL DEFAULT 'ativo' CHECK (status IN ('ativo','pendente')),
  func text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (dept_id, member_id)
);
-- Departamento por idade/sexo: a pessoa entra e sai sozinha
ALTER TABLE public.church_departments ADD COLUMN IF NOT EXISTS auto_sex text NOT NULL DEFAULT '' CHECK (auto_sex IN ('','m','f'));
ALTER TABLE public.church_departments ADD COLUMN IF NOT EXISTS auto_min int CHECK (auto_min BETWEEN 0 AND 120);
ALTER TABLE public.church_departments ADD COLUMN IF NOT EXISTS auto_max int CHECK (auto_max BETWEEN 0 AND 120);
ALTER TABLE public.church_dept_members ADD COLUMN IF NOT EXISTS auto boolean NOT NULL DEFAULT false;
ALTER TABLE public.church_settings ADD COLUMN IF NOT EXISTS dept_sync date;
CREATE INDEX IF NOT EXISTS church_dept_members_member ON public.church_dept_members(member_id);

CREATE TABLE IF NOT EXISTS public.church_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  dept_id uuid REFERENCES public.church_departments(id) ON DELETE CASCADE, -- NULL = igreja toda
  kind text NOT NULL DEFAULT 'evento' CHECK (kind IN ('culto','evento','ensaio','reuniao')),
  title text NOT NULL CHECK (char_length(btrim(title)) BETWEEN 2 AND 120),
  description text NOT NULL DEFAULT '', place text NOT NULL DEFAULT '',
  starts_at timestamptz NOT NULL, ends_at timestamptz,
  audience text NOT NULL DEFAULT 'todos' CHECK (audience IN ('todos','departamento')),
  code text NOT NULL DEFAULT lpad((floor(random()*9000)+1000)::int::text, 4, '0'),
  series_id uuid, created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (ends_at IS NULL OR ends_at > starts_at)
);
CREATE INDEX IF NOT EXISTS church_events_when ON public.church_events(starts_at);
CREATE TABLE IF NOT EXISTS public.church_checkins (
  event_id uuid NOT NULL REFERENCES public.church_events(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.church_members(id) ON DELETE CASCADE,
  method text NOT NULL DEFAULT 'codigo' CHECK (method IN ('codigo','lideranca')),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (event_id, member_id)
);
CREATE INDEX IF NOT EXISTS church_checkins_member ON public.church_checkins(member_id);
CREATE TABLE IF NOT EXISTS public.church_scales (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  event_id uuid NOT NULL REFERENCES public.church_events(id) ON DELETE CASCADE,
  dept_id uuid NOT NULL REFERENCES public.church_departments(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.church_members(id) ON DELETE CASCADE,
  func text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'pendente' CHECK (status IN ('pendente','confirmado','recusado')),
  reason text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(), answered_at timestamptz,
  UNIQUE (event_id, dept_id, member_id)
);
CREATE INDEX IF NOT EXISTS church_scales_member ON public.church_scales(member_id);
CREATE TABLE IF NOT EXISTS public.church_unavailable (
  member_id uuid NOT NULL REFERENCES public.church_members(id) ON DELETE CASCADE,
  day date NOT NULL, PRIMARY KEY (member_id, day)
);
-- Presença vinda de fora (sistema da mídia)
CREATE TABLE IF NOT EXISTS public.church_presence_ext (
  source text NOT NULL, ref text NOT NULL,
  member_id uuid NOT NULL REFERENCES public.church_members(id) ON DELETE CASCADE,
  day date NOT NULL, label text NOT NULL DEFAULT '', PRIMARY KEY (source, ref)
);

CREATE TABLE IF NOT EXISTS public.church_posts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  dept_id uuid REFERENCES public.church_departments(id) ON DELETE CASCADE, -- NULL = igreja toda
  title text NOT NULL CHECK (char_length(btrim(title)) BETWEEN 2 AND 140),
  body text NOT NULL DEFAULT '', image_url text NOT NULL DEFAULT '', link text NOT NULL DEFAULT '',
  only_dept boolean NOT NULL DEFAULT false, pinned boolean NOT NULL DEFAULT false,
  comments_on boolean NOT NULL DEFAULT true, author text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS church_posts_when ON public.church_posts(created_at DESC);
CREATE TABLE IF NOT EXISTS public.church_post_likes (
  post_id uuid NOT NULL REFERENCES public.church_posts(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.church_members(id) ON DELETE CASCADE,
  PRIMARY KEY (post_id, member_id)
);
CREATE TABLE IF NOT EXISTS public.church_post_comments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id uuid NOT NULL REFERENCES public.church_posts(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.church_members(id) ON DELETE CASCADE,
  body text NOT NULL CHECK (char_length(btrim(body)) BETWEEN 1 AND 600),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS church_post_comments_post ON public.church_post_comments(post_id, created_at);
-- Cuidado: contatos feitos com o membro
CREATE TABLE IF NOT EXISTS public.church_followups (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  member_id uuid NOT NULL REFERENCES public.church_members(id) ON DELETE CASCADE,
  kind text NOT NULL DEFAULT 'mensagem' CHECK (kind IN ('mensagem','ligacao','visita','outro')),
  note text NOT NULL DEFAULT '', by_name text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS church_followups_member ON public.church_followups(member_id, created_at DESC);

-- Ninguém lê nem grava nestas tabelas direto: tudo passa pelas funções abaixo.
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['church_settings','church_photos','church_form_extras','church_app_codes','church_departments',
    'church_dept_members','church_events','church_checkins','church_scales','church_unavailable','church_presence_ext',
    'church_posts','church_post_likes','church_post_comments','church_followups'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
  END LOOP;
END $$;

-- Departamentos (os mesmos do sistema da mídia, mais a própria Mídia). Só cria os que faltam.
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.church_departments) THEN
    INSERT INTO public.church_departments(name, color) VALUES
      ('Acolhimento','#F59E0B'),('Artes','#D946EF'),('Comunicação ADVEC','#0EA5E9'),('Connect','#6366F1'),
      ('EDP','#14B8A6'),('Empreendedores','#84A315'),('Família','#EF6C4D'),('Homens','#2563EB'),
      ('Intercessão','#8B5CF6'),('Interligados','#F97316'),('Interligados Kids','#EAB308'),('LC 15','#10B981'),
      ('Manhã do Espírito Santo','#FB923C'),('Mídia','#C935AC'),('Mulheres','#EC4899'),('Música','#7C3AED'),
      ('Obreiros','#475569'),('Recomeço','#22A06B'),('Renovo','#06B6D4'),('Sobrenatural','#4F46E5'),
      ('Socioambiental','#16A34A'),('Somos Um no Tatame','#DC2626'),('Start','#E11D48'),('Tarde da Bênção','#CA8A04'),
      ('UNA - Uma Nova Aliança','#BE185D'),('Vencedores Renovados','#0F766E');
  END IF;
  -- Regras de idade: só na primeira vez. Depois a equipe muda em Departamentos → Editar.
  IF NOT EXISTS (SELECT 1 FROM public.church_departments WHERE auto_sex <> '' OR auto_min IS NOT NULL OR auto_max IS NOT NULL) THEN
    INSERT INTO public.church_departments(name, color, description) VALUES ('Jovens','#0284C7','De 18 a 30 anos') ON CONFLICT DO NOTHING;
    UPDATE public.church_departments SET auto_sex = 'f', auto_min = 12 WHERE lower(name) = 'mulheres';
    UPDATE public.church_departments SET auto_sex = 'm', auto_min = 12 WHERE lower(name) = 'homens';
    UPDATE public.church_departments SET auto_min = 18, auto_max = 30 WHERE lower(name) = 'jovens';
    UPDATE public.church_departments SET auto_min = 60 WHERE lower(name) = 'vencedores renovados';
    -- adolescentes: "Interligados" é o departamento de 12 a 17 (se existir um chamado "Adolescentes", vale ele)
    UPDATE public.church_departments d SET auto_min = 12, auto_max = 17 WHERE lower(name) = 'adolescentes'
      OR (lower(name) = 'interligados' AND NOT EXISTS (SELECT 1 FROM public.church_departments WHERE lower(name) = 'adolescentes'));
  END IF;
END $$;

-- ============================================================
-- 2) QUEM É QUEM
-- ============================================================
-- Login de membro (marca posta por nós em app_metadata; o usuário não consegue mudar)
-- Hoje, no horário de Brasília (as funções de baixo usam)
CREATE OR REPLACE FUNCTION public.church_today() RETURNS date LANGUAGE sql STABLE AS $$ SELECT (now() AT TIME ZONE 'America/Sao_Paulo')::date $$;
CREATE OR REPLACE FUNCTION public.church_is_app_user() RETURNS boolean
LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT coalesce(auth.jwt()->'app_metadata'->>'kind' = 'membro', false)
$$;
CREATE OR REPLACE FUNCTION public.church_me() RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT id FROM church_members WHERE user_id = auth.uid() AND auth.uid() IS NOT NULL AND status = 'ativo' LIMIT 1
$$;
-- Equipe, ou líder daquele departamento. p_dept NULL (igreja toda) = só equipe.
CREATE OR REPLACE FUNCTION public.church_can_manage(p_dept uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT public.church_is_staff() OR EXISTS (SELECT 1 FROM church_dept_members d
    WHERE d.dept_id = p_dept AND d.member_id = public.church_me() AND d.role = 'lider' AND d.status = 'ativo')
$$;
CREATE OR REPLACE FUNCTION public.church_leads_any() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT public.church_is_staff() OR EXISTS (SELECT 1 FROM church_dept_members d
    WHERE d.member_id = public.church_me() AND d.role = 'lider' AND d.status = 'ativo')
$$;
-- Esta pessoa está em algum departamento que eu cuido? (líder não enxerga o resto da igreja)
CREATE OR REPLACE FUNCTION public.church_my_person(p_member uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT public.church_is_staff() OR EXISTS (SELECT 1 FROM church_dept_members l JOIN church_dept_members x ON x.dept_id = l.dept_id AND x.status = 'ativo'
    WHERE l.member_id = public.church_me() AND l.role = 'lider' AND l.status = 'ativo' AND x.member_id = p_member)
$$;
-- Põe e tira gente dos departamentos por idade. Sem argumento = igreja toda.
CREATE OR REPLACE FUNCTION public.church_dept_sync(p_member uuid DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  INSERT INTO church_dept_members(dept_id, member_id, status, auto)
    SELECT d.id, m.id, 'ativo', true FROM church_departments d JOIN church_members m ON public.church_dept_fits(d, m)
    WHERE d.active AND (p_member IS NULL OR m.id = p_member)
  ON CONFLICT (dept_id, member_id) DO UPDATE SET status = 'ativo', auto = true WHERE NOT church_dept_members.auto;
  -- saiu da faixa: sai do departamento. Líder fica até a equipe trocar.
  DELETE FROM church_dept_members x USING church_departments d, church_members m
    WHERE x.auto AND x.role = 'membro' AND d.id = x.dept_id AND m.id = x.member_id AND (p_member IS NULL OR m.id = p_member) AND NOT public.church_dept_fits(d, m);
  IF p_member IS NULL THEN UPDATE church_settings SET dept_sync = public.church_today() WHERE id = 1; END IF;
END $$;
CREATE OR REPLACE FUNCTION public.church_dept_fits(d public.church_departments, m public.church_members) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT (d.auto_sex <> '' OR d.auto_min IS NOT NULL OR d.auto_max IS NOT NULL) AND m.status = 'ativo'
    AND (d.auto_sex = '' OR lower(left(coalesce(m.sex,''),1)) = d.auto_sex)
    AND ((d.auto_min IS NULL AND d.auto_max IS NULL) OR (m.birth_date IS NOT NULL
      AND extract(year FROM age(public.church_today(), m.birth_date)) BETWEEN coalesce(d.auto_min,0) AND coalesce(d.auto_max,200)))
$$;
-- Aniversário muda a faixa: confere a igreja toda uma vez por dia, no primeiro uso
CREATE OR REPLACE FUNCTION public.church_dept_daily() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN IF (SELECT dept_sync IS DISTINCT FROM public.church_today() FROM church_settings WHERE id = 1) THEN PERFORM public.church_dept_sync(); END IF; END $$;
CREATE OR REPLACE FUNCTION public.church_member_dept_sync() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN PERFORM public.church_dept_sync(NEW.id); RETURN NEW; END $$;
DROP TRIGGER IF EXISTS church_member_dept_sync ON public.church_members;
CREATE TRIGGER church_member_dept_sync AFTER INSERT OR UPDATE OF birth_date, sex, status ON public.church_members FOR EACH ROW EXECUTE FUNCTION public.church_member_dept_sync();

-- A pessoa pode ver este evento?
CREATE OR REPLACE FUNCTION public.church_sees_event(e public.church_events, p_member uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT e.dept_id IS NULL OR e.audience = 'todos'
    OR EXISTS (SELECT 1 FROM church_dept_members d WHERE d.dept_id = e.dept_id AND d.member_id = p_member AND d.status = 'ativo')
    OR EXISTS (SELECT 1 FROM church_scales s WHERE s.event_id = e.id AND s.member_id = p_member)
$$;
CREATE OR REPLACE FUNCTION public.church_sees_post(p public.church_posts, p_member uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT p.dept_id IS NULL OR NOT p.only_dept
    OR EXISTS (SELECT 1 FROM church_dept_members d WHERE d.dept_id = p.dept_id AND d.member_id = p_member AND d.status = 'ativo')
$$;
CREATE OR REPLACE FUNCTION public.church_who() RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT coalesce((SELECT full_name FROM church_members WHERE id = public.church_me()),
                  (SELECT name FROM profiles WHERE user_id = auth.uid() LIMIT 1), 'Equipe')
$$;
CREATE OR REPLACE FUNCTION public.church_phone_key(t text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN length(d) >= 10 THEN right(d, 8) ELSE '' END FROM (SELECT regexp_replace(coalesce(t,''), '\D', '', 'g') d) x
$$;
CREATE OR REPLACE FUNCTION public.church_first_name(t text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT translate(lower(split_part(btrim(coalesce(t,'')), ' ', 1)), 'áàâãäéêèëíïìóôõòöúüùç', 'aaaaaeeeeiiiooooouuuc')
$$;
CREATE OR REPLACE FUNCTION public.church_norm(t text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT translate(lower(coalesce(t,'')), 'áàâãäéêèëíïìóôõòöúüùç', 'aaaaaeeeeiiiooooouuuc')
$$;

-- Trava: login de membro não enxerga nenhuma tabela do sistema antigo (perfis, finanças, GVV, kids...).
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'public' AND c.relkind IN ('r','p') AND c.relrowsecurity AND c.relname NOT LIKE 'midia\_%' LOOP -- midia_ tem regras próprias
    EXECUTE format('DROP POLICY IF EXISTS sem_login_de_membro ON public.%I', r.relname);
    EXECUTE format('CREATE POLICY sem_login_de_membro ON public.%I AS RESTRICTIVE FOR ALL TO authenticated USING (NOT (SELECT public.church_is_app_user())) WITH CHECK (NOT (SELECT public.church_is_app_user()))', r.relname);
  END LOOP;
END $$;

-- ============================================================
-- 3) FOTO E LOGIN DO MEMBRO
-- ============================================================
CREATE OR REPLACE FUNCTION public.church_img_ok(t text, p_max int) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
  SELECT t IS NOT NULL AND length(t) BETWEEN 100 AND p_max AND t ~ '^data:image/(webp|jpeg);base64,[A-Za-z0-9+/]+=*$'
$$;
CREATE OR REPLACE FUNCTION public.church_login_email(p_cpf text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT regexp_replace(coalesce(p_cpf,''), '\D', '', 'g') || '@membro.cadastroadveccuritiba.site' $$;

-- Cria ou atualiza o login (uso interno)
CREATE OR REPLACE FUNCTION public.church_set_login(p_member uuid, p_hash text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, extensions AS $$
DECLARE m church_members; uid uuid; mail text;
BEGIN
  SELECT * INTO m FROM church_members WHERE id = p_member FOR UPDATE;
  IF m.id IS NULL OR m.cpf !~ '^\d{11}$' THEN RAISE EXCEPTION 'O cadastro precisa ter CPF para criar o acesso.'; END IF;
  mail := public.church_login_email(m.cpf);
  uid := m.user_id;
  IF uid IS NOT NULL AND NOT EXISTS (SELECT 1 FROM auth.users WHERE id = uid) THEN uid := NULL; END IF;
  IF uid IS NULL THEN SELECT id INTO uid FROM auth.users WHERE lower(email) = mail; END IF;
  -- cinto e suspensório: nunca mexe num login que tenha perfil da equipe
  IF uid IS NOT NULL AND EXISTS (SELECT 1 FROM profiles WHERE user_id = uid AND active) THEN RAISE EXCEPTION 'Este login é da equipe.'; END IF;
  IF uid IS NULL THEN
    uid := gen_random_uuid();
    INSERT INTO auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
      created_at, updated_at, confirmation_token, recovery_token, email_change_token_new, email_change)
    VALUES ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', mail, p_hash, now(),
      '{"provider":"email","providers":["email"],"kind":"membro"}'::jsonb, '{}'::jsonb, now(), now(), '', '', '', '');
    INSERT INTO auth.identities (provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
    VALUES (uid::text, uid, jsonb_build_object('sub', uid::text, 'email', mail, 'email_verified', true), 'email', now(), now(), now());
  ELSE
    UPDATE auth.users SET encrypted_password = p_hash, email = mail, banned_until = NULL, updated_at = now(),
      raw_app_meta_data = coalesce(raw_app_meta_data,'{}'::jsonb) || '{"kind":"membro"}'::jsonb WHERE id = uid;
    UPDATE auth.identities SET identity_data = identity_data || jsonb_build_object('email', mail) WHERE user_id = uid AND provider = 'email';
    DELETE FROM auth.sessions WHERE user_id = uid; -- senha nova derruba aparelhos antigos
  END IF;
  -- o gatilho antigo cria um perfil "aguardando aprovação" para todo login novo; membro não usa
  DELETE FROM profiles WHERE user_id = uid AND NOT active;
  UPDATE church_members SET user_id = uid WHERE id = p_member;
END $$;

-- Senha fraca demais?
CREATE OR REPLACE FUNCTION public.church_pass_error(p text, p_cpf text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN char_length(coalesce(p,'')) < 6 THEN 'A senha precisa ter pelo menos 6 caracteres.'
    WHEN char_length(p) > 72 THEN 'Senha longa demais.'
    WHEN p ~ '^(.)\1+$' OR p IN ('123456','1234567','12345678','123456789','654321','abc123','senha123')
      OR position(p IN regexp_replace(coalesce(p_cpf,''), '\D', '', 'g')) > 0 THEN 'Senha fácil demais. Escolha outra.'
    ELSE NULL END
$$;

-- Ficha pública com foto e senha do app
CREATE OR REPLACE FUNCTION public.church_submit_ficha(p jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, extensions AS $$
DECLARE fid uuid; pw text := nullif(p->>'app_password',''); e text;
BEGIN
  IF NOT public.church_img_ok(p->>'photo', 70000) OR NOT public.church_img_ok(p->>'thumb', 12000) THEN RAISE EXCEPTION 'Envie a foto do rosto.'; END IF;
  IF pw IS NOT NULL THEN e := public.church_pass_error(pw, p->>'cpf'); IF e IS NOT NULL THEN RAISE EXCEPTION '%', e; END IF; END IF;
  fid := public.church_submit_member_form(p - 'photo' - 'thumb' - 'app_password');
  INSERT INTO church_form_extras(form_id, photo, thumb, pass_hash)
  VALUES (fid, p->>'photo', p->>'thumb', CASE WHEN pw IS NOT NULL THEN extensions.crypt(pw, extensions.gen_salt('bf')) END)
  ON CONFLICT (form_id) DO UPDATE SET photo = excluded.photo, thumb = excluded.thumb, pass_hash = excluded.pass_hash;
  RETURN fid;
END $$;

-- Liga o membro ao GVV: mesmo WhatsApp e mesmo primeiro nome
CREATE OR REPLACE FUNCTION public.church_link_gvv(p_member uuid DEFAULT NULL) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE n int := 0; k int;
BEGIN
  UPDATE gvv_members g SET church_member_id = m.id FROM church_members m
   WHERE g.church_member_id IS NULL AND g.status = 'ativo' AND m.status = 'ativo' AND (p_member IS NULL OR m.id = p_member)
     AND public.church_phone_key(m.mobile) <> '' AND public.church_phone_key(g.phone) = public.church_phone_key(m.mobile)
     AND public.church_first_name(g.full_name) = public.church_first_name(m.full_name);
  GET DIAGNOSTICS n = ROW_COUNT;
  UPDATE church_members m SET gvv_candidate_id = c.id FROM gvv_candidates c
   WHERE m.gvv_candidate_id IS NULL AND m.status = 'ativo' AND (p_member IS NULL OR m.id = p_member) AND c.archived_at IS NULL
     AND public.church_phone_key(m.mobile) <> '' AND public.church_phone_key(c.phone) = public.church_phone_key(m.mobile)
     AND public.church_first_name(c.name) = public.church_first_name(m.full_name);
  GET DIAGNOSTICS k = ROW_COUNT;
  RETURN n + k;
END $$;

-- Ao aprovar a ficha: leva a foto, cria o login e tenta ligar ao GVV
CREATE OR REPLACE FUNCTION public.church_form_approved() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE x church_form_extras;
BEGIN
  IF NEW.status = 'aprovada' AND OLD.status IS DISTINCT FROM 'aprovada' AND NEW.member_id IS NOT NULL THEN
    SELECT * INTO x FROM church_form_extras WHERE form_id = NEW.id;
    IF x.photo IS NOT NULL THEN
      INSERT INTO church_photos(member_id, photo, thumb) VALUES (NEW.member_id, x.photo, x.thumb)
      ON CONFLICT (member_id) DO UPDATE SET photo = excluded.photo, thumb = excluded.thumb, updated_at = now();
    END IF;
    -- Quem já tem login não perde a senha por causa de uma ficha nova
    IF x.pass_hash IS NOT NULL AND EXISTS (SELECT 1 FROM church_members WHERE id = NEW.member_id AND user_id IS NULL AND cpf ~ '^\d{11}$') THEN
      PERFORM public.church_set_login(NEW.member_id, x.pass_hash);
    END IF;
    PERFORM public.church_link_gvv(NEW.member_id);
  END IF;
  IF NEW.status IN ('aprovada','recusada') THEN DELETE FROM church_form_extras WHERE form_id = NEW.id; END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS church_form_approved ON public.church_member_forms;
CREATE TRIGGER church_form_approved AFTER UPDATE OF status ON public.church_member_forms FOR EACH ROW EXECUTE FUNCTION public.church_form_approved();

-- CPF corrigido no cadastro → login acompanha. Membro excluído → login some. Inativado → sai do app.
CREATE OR REPLACE FUNCTION public.church_member_login_sync() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.user_id IS NOT NULL THEN
      DELETE FROM auth.users u WHERE u.id = OLD.user_id AND u.raw_app_meta_data->>'kind' = 'membro';
    END IF;
    RETURN OLD;
  END IF;
  IF NEW.user_id IS NOT NULL AND NEW.cpf IS DISTINCT FROM OLD.cpf AND NEW.cpf ~ '^\d{11}$' THEN
    UPDATE auth.users SET email = public.church_login_email(NEW.cpf) WHERE id = NEW.user_id AND raw_app_meta_data->>'kind' = 'membro';
    UPDATE auth.identities SET identity_data = identity_data || jsonb_build_object('email', public.church_login_email(NEW.cpf)) WHERE user_id = NEW.user_id AND provider = 'email';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS church_member_login_sync ON public.church_members;
CREATE TRIGGER church_member_login_sync AFTER UPDATE OF cpf OR DELETE ON public.church_members FOR EACH ROW EXECUTE FUNCTION public.church_member_login_sync();

-- Equipe gera o código de acesso (serve para primeiro acesso e para senha esquecida)
CREATE OR REPLACE FUNCTION public.church_app_code(p_member uuid) RETURNS text
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = public, extensions AS $$
DECLARE a text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; c text := ''; b bytea := extensions.gen_random_bytes(8); i int;
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  IF NOT EXISTS (SELECT 1 FROM church_members WHERE id = p_member AND status = 'ativo' AND cpf ~ '^\d{11}$') THEN RAISE EXCEPTION 'O membro precisa estar ativo e ter CPF.'; END IF;
  FOR i IN 0..7 LOOP c := c || substr(a, 1 + get_byte(b, i) % length(a), 1); END LOOP;
  INSERT INTO church_app_codes(member_id, code_hash, expires_at) VALUES (p_member, extensions.crypt(c, extensions.gen_salt('bf')), now() + interval '7 days')
  ON CONFLICT (member_id) DO UPDATE SET code_hash = excluded.code_hash, expires_at = excluded.expires_at, attempts = 0;
  RETURN c;
END $$;
-- Devolve {ok,error} em vez de exceção, para a contagem de tentativas ficar gravada
CREATE OR REPLACE FUNCTION public.church_app_activate(p_cpf text, p_code text, p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, extensions AS $$
DECLARE k church_app_codes; e text; d text := regexp_replace(coalesce(p_cpf,''), '\D', '', 'g');
BEGIN
  e := public.church_pass_error(p_password, d);
  IF e IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'error', e); END IF;
  SELECT c.* INTO k FROM church_app_codes c JOIN church_members m ON m.id = c.member_id
   WHERE m.cpf = d AND d <> '' AND m.status = 'ativo' FOR UPDATE OF c;
  IF k.member_id IS NULL OR k.expires_at < now() OR k.attempts >= 8 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'CPF ou código não confere, ou o código venceu. Peça um código novo à secretaria.'); END IF;
  IF extensions.crypt(upper(regexp_replace(coalesce(p_code,''), '\s|-', '', 'g')), k.code_hash) <> k.code_hash THEN
    UPDATE church_app_codes SET attempts = attempts + 1 WHERE member_id = k.member_id;
    RETURN jsonb_build_object('ok', false, 'error', 'CPF ou código não confere, ou o código venceu. Peça um código novo à secretaria.');
  END IF;
  PERFORM public.church_set_login(k.member_id, extensions.crypt(p_password, extensions.gen_salt('bf')));
  DELETE FROM church_app_codes WHERE member_id = k.member_id;
  RETURN jsonb_build_object('ok', true);
END $$;

-- ============================================================
-- 4) PRESENÇA E COR
-- ============================================================
-- Todas as presenças num lugar só. side: igreja | gvv | depto
CREATE OR REPLACE VIEW public.church_presence AS
  SELECT c.member_id, (e.starts_at AT TIME ZONE 'America/Sao_Paulo')::date AS day,
         CASE WHEN e.dept_id IS NULL THEN 'igreja' ELSE 'depto' END AS side, e.title AS label
    FROM public.church_checkins c JOIN public.church_events e ON e.id = c.event_id
  UNION ALL -- serviu escalado num culto: conta também como departamento
  SELECT c.member_id, (e.starts_at AT TIME ZONE 'America/Sao_Paulo')::date, 'depto', 'Serviu: ' || e.title
    FROM public.church_checkins c JOIN public.church_events e ON e.id = c.event_id AND e.dept_id IS NULL
   WHERE EXISTS (SELECT 1 FROM public.church_scales s WHERE s.event_id = e.id AND s.member_id = c.member_id AND s.status <> 'recusado')
  UNION ALL
  SELECT g.church_member_id, r.meeting_date, 'gvv', 'Encontro do GVV'
    FROM public.gvv_reports r JOIN public.gvv_members g ON g.id = ANY (r.present_ids)
   WHERE r.happened AND g.church_member_id IS NOT NULL
  UNION ALL -- líder, vice e anfitrião: vieram se o encontro aconteceu
  SELECT m.id, r.meeting_date, 'gvv', 'Encontro do GVV (liderança)'
    FROM public.gvv_reports r JOIN public.gvv_connections k ON k.id = r.connection_id
    JOIN public.church_members m ON m.gvv_candidate_id IN (k.leader_candidate_id, k.vice_candidate_id, k.host_candidate_id)
   WHERE r.happened
  UNION ALL
  SELECT x.member_id, x.day, 'depto', x.label FROM public.church_presence_ext x;
REVOKE ALL ON public.church_presence FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.church_auto_tag(p_last date) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT CASE WHEN p_last IS NULL THEN 'azul'
    WHEN public.church_today() - p_last <= s.green THEN 'verde'
    WHEN public.church_today() - p_last <= s.yellow THEN 'amarelo'
    WHEN public.church_today() - p_last <= s.orange THEN 'laranja' ELSE 'vermelho' END
  FROM church_settings s WHERE s.id = 1
$$;
-- GVV do membro (como participante ou como liderança)
CREATE OR REPLACE FUNCTION public.church_gvv_of(p_member uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT jsonb_build_object('id', k.id, 'house_no', h.house_no, 'network', h.network, 'network_no', h.network_no, 'role', x.role,
    'leader', coalesce(l.name, ''), 'leader_phone', coalesce(l.phone, ''), 'day', k.meeting_day, 'time', k.meeting_time, 'address', h.address)
  FROM (
    SELECT g.connection_id cid, 'participante' AS role, 2 AS o FROM gvv_members g WHERE g.church_member_id = p_member AND g.status = 'ativo'
    UNION ALL
    SELECT c.id, CASE WHEN m.gvv_candidate_id = c.leader_candidate_id THEN 'líder' WHEN m.gvv_candidate_id = c.vice_candidate_id THEN 'vice-líder' ELSE 'anfitrião' END, 1
      FROM church_members m JOIN gvv_connections c ON m.gvv_candidate_id IN (c.leader_candidate_id, c.vice_candidate_id, c.host_candidate_id) WHERE m.id = p_member
  ) x JOIN gvv_connections k ON k.id = x.cid
  LEFT JOIN gvv_candidates h ON h.id = k.host_candidate_id LEFT JOIN gvv_candidates l ON l.id = k.leader_candidate_id
  ORDER BY x.o LIMIT 1
$$;

-- ============================================================
-- 5) APP DO MEMBRO
-- ============================================================
CREATE OR REPLACE FUNCTION public.church_event_json(e public.church_events, p_member uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT jsonb_build_object('id', e.id, 'dept_id', e.dept_id, 'dept', d.name, 'color', d.color, 'kind', e.kind, 'title', e.title,
    'description', e.description, 'place', e.place, 'starts_at', e.starts_at, 'ends_at', e.ends_at, 'audience', e.audience, 'series_id', e.series_id,
    'open', now() BETWEEN e.starts_at - interval '90 minutes' AND coalesce(e.ends_at, e.starts_at + interval '3 hours') + interval '1 hour',
    'checked', EXISTS (SELECT 1 FROM church_checkins c WHERE c.event_id = e.id AND c.member_id = p_member))
  FROM (SELECT 1) z LEFT JOIN church_departments d ON d.id = e.dept_id
$$;

CREATE OR REPLACE FUNCTION public.church_app_home() RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = public AS $$
DECLARE me uuid := public.church_me(); m church_members;
BEGIN
  IF me IS NULL THEN RETURN jsonb_build_object('me', NULL); END IF;
  PERFORM public.church_dept_daily();
  SELECT * INTO m FROM church_members WHERE id = me;
  RETURN jsonb_build_object(
    'me', jsonb_build_object('id', m.id, 'full_name', m.full_name, 'email', m.email, 'mobile', m.mobile, 'phone', m.phone, 'cep', m.cep, 'street', m.street,
      'number', m.number, 'complement', m.complement, 'neighborhood', m.neighborhood, 'city', m.city, 'uf', m.uf, 'birth_date', m.birth_date,
      'baptism_date', m.baptism_date, 'received_date', m.received_date, 'photo', (SELECT thumb FROM church_photos WHERE member_id = me), 'photo_at', (SELECT extract(epoch FROM updated_at)::bigint FROM church_photos WHERE member_id = me)),
    'gvv', public.church_gvv_of(me),
    'departments', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'color', d.color, 'description', d.description,
        'role', x.role, 'status', x.status, 'func', x.func, 'n', (SELECT count(*) FROM church_dept_members y WHERE y.dept_id = d.id AND y.status = 'ativo')) ORDER BY d.name), '[]')
      FROM church_departments d LEFT JOIN church_dept_members x ON x.dept_id = d.id AND x.member_id = me WHERE d.active),
    'events', (SELECT coalesce(jsonb_agg(public.church_event_json(e, me) ORDER BY e.starts_at), '[]') FROM church_events e
      WHERE coalesce(e.ends_at, e.starts_at + interval '3 hours') + interval '1 hour' > now() AND e.starts_at < now() + interval '75 days' AND public.church_sees_event(e, me)),
    'scales', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'func', s.func, 'status', s.status, 'reason', s.reason, 'dept', d.name, 'color', d.color,
        'event_id', e.id, 'title', e.title, 'place', e.place, 'starts_at', e.starts_at) ORDER BY e.starts_at), '[]')
      FROM church_scales s JOIN church_events e ON e.id = s.event_id JOIN church_departments d ON d.id = s.dept_id
      WHERE s.member_id = me AND coalesce(e.ends_at, e.starts_at + interval '3 hours') > now()),
    'unavailable', (SELECT coalesce(jsonb_agg(day ORDER BY day), '[]') FROM church_unavailable WHERE member_id = me AND day >= public.church_today()),
    'posts', (SELECT coalesce(jsonb_agg(j ORDER BY pinned DESC, created_at DESC), '[]') FROM (
      SELECT p.pinned, p.created_at, jsonb_build_object('id', p.id, 'dept', d.name, 'color', d.color, 'title', p.title, 'body', p.body, 'image_url', p.image_url,
        'link', p.link, 'pinned', p.pinned, 'comments_on', p.comments_on, 'author', p.author, 'created_at', p.created_at,
        'likes', (SELECT count(*) FROM church_post_likes l WHERE l.post_id = p.id),
        'liked', EXISTS (SELECT 1 FROM church_post_likes l WHERE l.post_id = p.id AND l.member_id = me),
        'comments', (SELECT count(*) FROM church_post_comments c WHERE c.post_id = p.id)) j
      FROM church_posts p LEFT JOIN church_departments d ON d.id = p.dept_id WHERE public.church_sees_post(p, me)
      ORDER BY p.pinned DESC, p.created_at DESC LIMIT 40) q),
    'history', (SELECT coalesce(jsonb_agg(jsonb_build_object('day', day, 'side', side, 'label', label) ORDER BY day DESC), '[]')
      FROM (SELECT DISTINCT day, side, label FROM church_presence WHERE member_id = me ORDER BY day DESC LIMIT 20) h)
  );
END $$;

CREATE OR REPLACE FUNCTION public.church_app_checkin(p_event uuid, p_code text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE me uuid := public.church_me(); e church_events; c text := regexp_replace(coalesce(p_code,''), '\D', '', 'g');
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Entre com seu CPF e senha.'; END IF;
  SELECT x.* INTO e FROM church_events x
   WHERE (p_event IS NULL OR x.id = p_event) AND x.code = c AND public.church_sees_event(x, me)
     AND now() BETWEEN x.starts_at - interval '90 minutes' AND coalesce(x.ends_at, x.starts_at + interval '3 hours') + interval '1 hour'
   ORDER BY abs(extract(epoch FROM x.starts_at - now())) LIMIT 1;
  IF e.id IS NULL THEN RAISE EXCEPTION 'Código não confere ou o check-in está fechado agora.'; END IF;
  INSERT INTO church_checkins(event_id, member_id) VALUES (e.id, me) ON CONFLICT DO NOTHING;
  UPDATE church_scales SET status = 'confirmado', answered_at = coalesce(answered_at, now()) WHERE event_id = e.id AND member_id = me AND status <> 'confirmado';
  RETURN jsonb_build_object('event_id', e.id, 'title', e.title);
END $$;

CREATE OR REPLACE FUNCTION public.church_app_scale_answer(p_scale uuid, p_ok boolean, p_reason text DEFAULT '') RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  UPDATE church_scales s SET status = CASE WHEN p_ok THEN 'confirmado' ELSE 'recusado' END, reason = CASE WHEN p_ok THEN '' ELSE left(btrim(coalesce(p_reason,'')), 200) END, answered_at = now()
    FROM church_events e WHERE s.id = p_scale AND s.member_id = public.church_me() AND e.id = s.event_id AND e.starts_at > now() - interval '3 hours';
  IF NOT FOUND THEN RAISE EXCEPTION 'Escala não encontrada ou já passou.'; END IF;
END $$;
CREATE OR REPLACE FUNCTION public.church_app_unavailable(p_day date, p_on boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE me uuid := public.church_me();
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Entre de novo.'; END IF;
  IF p_day IS NULL OR p_day < public.church_today() OR p_day > public.church_today() + 365 THEN RAISE EXCEPTION 'Data inválida.'; END IF;
  IF p_on THEN INSERT INTO church_unavailable VALUES (me, p_day) ON CONFLICT DO NOTHING;
  ELSE DELETE FROM church_unavailable WHERE member_id = me AND day = p_day; END IF;
END $$;
-- Pedir para entrar (fica pendente até o líder aceitar) ou sair
CREATE OR REPLACE FUNCTION public.church_app_dept(p_dept uuid, p_on boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE me uuid := public.church_me();
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Entre de novo.'; END IF;
  IF p_on THEN
    INSERT INTO church_dept_members(dept_id, member_id, status) SELECT id, me, 'pendente' FROM church_departments WHERE id = p_dept AND active ON CONFLICT DO NOTHING;
  ELSE
    IF EXISTS (SELECT 1 FROM church_dept_members WHERE dept_id = p_dept AND member_id = me AND auto) THEN RAISE EXCEPTION 'Neste departamento você entra pela idade. Não dá para sair por aqui.'; END IF;
    DELETE FROM church_dept_members WHERE dept_id = p_dept AND member_id = me; END IF;
END $$;
-- Página do departamento: só quem é de dentro vê os colegas (nome, foto e função)
CREATE OR REPLACE FUNCTION public.church_app_dept_page(p_dept uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE me uuid := public.church_me(); inside boolean; big boolean;
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Entre de novo.'; END IF;
  inside := EXISTS (SELECT 1 FROM church_dept_members WHERE dept_id = p_dept AND member_id = me AND status = 'ativo');
  -- departamento por idade tem meia igreja: a lista completa é só do líder
  big := (SELECT auto_sex <> '' OR auto_min IS NOT NULL OR auto_max IS NOT NULL FROM church_departments WHERE id = p_dept) AND NOT public.church_can_manage(p_dept);
  RETURN jsonb_build_object('inside', inside, 'auto', EXISTS (SELECT 1 FROM church_dept_members WHERE dept_id = p_dept AND member_id = me AND auto), 'only_leaders', big, 'people', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.full_name, 'role', x.role, 'func', x.func, 'thumb', p.thumb) ORDER BY x.role = 'lider' DESC, m.full_name), '[]')
    FROM church_dept_members x JOIN church_members m ON m.id = x.member_id AND m.status = 'ativo' LEFT JOIN church_photos p ON p.member_id = m.id
    WHERE x.dept_id = p_dept AND x.status = 'ativo' AND ((inside AND NOT big) OR x.role = 'lider')));
END $$;
CREATE OR REPLACE FUNCTION public.church_app_like(p_post uuid, p_on boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE me uuid := public.church_me();
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Entre de novo.'; END IF;
  IF p_on THEN INSERT INTO church_post_likes SELECT p.id, me FROM church_posts p WHERE p.id = p_post AND public.church_sees_post(p, me) ON CONFLICT DO NOTHING;
  ELSE DELETE FROM church_post_likes WHERE post_id = p_post AND member_id = me; END IF;
END $$;
CREATE OR REPLACE FUNCTION public.church_comments(p_post uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE me uuid := public.church_me(); p church_posts; mg boolean;
BEGIN
  SELECT * INTO p FROM church_posts WHERE id = p_post;
  mg := public.church_can_manage(p.dept_id);
  IF p.id IS NULL OR NOT (mg OR (me IS NOT NULL AND public.church_sees_post(p, me))) THEN RAISE EXCEPTION 'Notícia não encontrada.'; END IF;
  RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', m.full_name, 'thumb', f.thumb, 'body', c.body, 'created_at', c.created_at, 'mine', c.member_id = me, 'can_delete', mg OR c.member_id = me) ORDER BY c.created_at), '[]')
    FROM church_post_comments c JOIN church_members m ON m.id = c.member_id LEFT JOIN church_photos f ON f.member_id = m.id WHERE c.post_id = p_post);
END $$;
CREATE OR REPLACE FUNCTION public.church_app_comment(p_post uuid, p_body text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE me uuid := public.church_me(); p church_posts;
BEGIN
  SELECT * INTO p FROM church_posts WHERE id = p_post;
  IF me IS NULL OR p.id IS NULL OR NOT p.comments_on OR NOT public.church_sees_post(p, me) THEN RAISE EXCEPTION 'Comentários fechados.'; END IF;
  IF char_length(btrim(coalesce(p_body,''))) NOT BETWEEN 1 AND 600 THEN RAISE EXCEPTION 'Escreva até 600 letras.'; END IF;
  IF (SELECT count(*) FROM church_post_comments WHERE member_id = me AND created_at > now() - interval '1 minute') >= 5 THEN RAISE EXCEPTION 'Espere um pouco para comentar de novo.'; END IF;
  INSERT INTO church_post_comments(post_id, member_id, body) VALUES (p_post, me, btrim(p_body));
END $$;
CREATE OR REPLACE FUNCTION public.church_comment_delete(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  DELETE FROM church_post_comments c USING church_posts p WHERE c.id = p_id AND p.id = c.post_id AND (c.member_id = public.church_me() OR public.church_can_manage(p.dept_id));
END $$;
-- Membro atualiza contato, endereço e foto. Nome, CPF e datas só pela secretaria.
CREATE OR REPLACE FUNCTION public.church_app_update(p jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE me uuid := public.church_me();
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Entre de novo.'; END IF;
  IF p ? 'mobile' AND length(regexp_replace(p->>'mobile', '\D', '', 'g')) NOT BETWEEN 10 AND 13 THEN RAISE EXCEPTION 'Celular com DDD, por favor.'; END IF;
  UPDATE church_members SET mobile = left(coalesce(p->>'mobile', mobile), 20), phone = left(coalesce(p->>'phone', phone), 20), email = lower(left(coalesce(p->>'email', email), 200)),
    cep = left(coalesce(p->>'cep', cep), 9), street = left(coalesce(p->>'street', street), 200), number = left(coalesce(p->>'number', number), 20),
    complement = left(coalesce(p->>'complement', complement), 100), neighborhood = left(coalesce(p->>'neighborhood', neighborhood), 100),
    city = left(coalesce(p->>'city', city), 100), uf = upper(left(coalesce(p->>'uf', uf), 2)), updated_at = now() WHERE id = me;
  IF p ? 'photo' THEN PERFORM public.church_save_photo(me, p->>'photo', p->>'thumb'); END IF;
END $$;
-- Foto grande: a tela baixa uma vez e guarda no aparelho
CREATE OR REPLACE FUNCTION public.church_app_photo() RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT photo FROM church_photos WHERE member_id = public.church_me() $$;
CREATE OR REPLACE FUNCTION public.church_save_photo(p_member uuid, p_photo text, p_thumb text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.church_img_ok(p_photo, 70000) OR NOT public.church_img_ok(p_thumb, 12000) THEN RAISE EXCEPTION 'Foto inválida. Tente outra.'; END IF;
  INSERT INTO church_photos(member_id, photo, thumb) VALUES (p_member, p_photo, p_thumb)
  ON CONFLICT (member_id) DO UPDATE SET photo = excluded.photo, thumb = excluded.thumb, updated_at = now();
END $$;

-- ============================================================
-- 6) GESTÃO (equipe em tudo; líder só no departamento dele)
-- ============================================================
CREATE OR REPLACE FUNCTION public.church_mg_boot() RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = public AS $$
DECLARE st boolean := public.church_is_staff();
BEGIN
  IF NOT public.church_leads_any() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  PERFORM public.church_dept_daily();
  RETURN jsonb_build_object('staff', st, 'departments', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'color', d.color, 'description', d.description, 'active', d.active, 'auto_sex', d.auto_sex, 'auto_min', d.auto_min, 'auto_max', d.auto_max,
      'n', (SELECT count(*) FROM church_dept_members x JOIN church_members m ON m.id = x.member_id AND m.status = 'ativo' WHERE x.dept_id = d.id AND x.status = 'ativo'),
      'pending', (SELECT count(*) FROM church_dept_members x WHERE x.dept_id = d.id AND x.status = 'pendente'),
      'leaders', (SELECT coalesce(string_agg(split_part(m.full_name,' ',1), ', '), '') FROM church_dept_members x JOIN church_members m ON m.id = x.member_id WHERE x.dept_id = d.id AND x.role = 'lider' AND x.status = 'ativo')) ORDER BY d.active DESC, d.name), '[]')
    FROM church_departments d WHERE public.church_can_manage(d.id)));
END $$;
CREATE OR REPLACE FUNCTION public.church_mg_dept_save(p jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE i uuid := nullif(p->>'id','')::uuid; a int := nullif(p->>'auto_min','')::int; b int := nullif(p->>'auto_max','')::int;
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  IF char_length(btrim(coalesce(p->>'name',''))) < 2 THEN RAISE EXCEPTION 'Escreva o nome do departamento.'; END IF;
  IF EXISTS (SELECT 1 FROM church_departments WHERE lower(name) = lower(btrim(p->>'name')) AND id IS DISTINCT FROM i) THEN RAISE EXCEPTION 'Já existe um departamento com esse nome.'; END IF;
  IF i IS NULL THEN INSERT INTO church_departments(name, color, description) VALUES (btrim(p->>'name'), coalesce(p->>'color','#2B77E4'), left(coalesce(p->>'description',''), 500)) RETURNING id INTO i;
  ELSE UPDATE church_departments SET name = btrim(p->>'name'), color = coalesce(p->>'color', color), description = left(coalesce(p->>'description', description), 500), active = coalesce((p->>'active')::boolean, active) WHERE id = i; END IF;
  IF p ? 'auto_sex' THEN
    IF a > b THEN RAISE EXCEPTION 'A idade inicial é maior que a final.'; END IF;
    UPDATE church_departments SET auto_sex = coalesce(p->>'auto_sex',''), auto_min = a, auto_max = b WHERE id = i;
  END IF;
  PERFORM public.church_dept_sync();
  RETURN i;
END $$;
CREATE OR REPLACE FUNCTION public.church_mg_people(p_dept uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF p_dept IS NULL OR NOT public.church_can_manage(p_dept) THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.full_name, 'mobile', m.mobile, 'role', x.role, 'status', x.status, 'func', x.func, 'thumb', f.thumb, 'auto', x.auto, 'age', extract(year FROM age(public.church_today(), m.birth_date))::int,
      'last', (SELECT max((e.starts_at AT TIME ZONE 'America/Sao_Paulo')::date) FROM church_checkins c JOIN church_events e ON e.id = c.event_id
               WHERE c.member_id = m.id AND (e.dept_id = p_dept OR EXISTS (SELECT 1 FROM church_scales s WHERE s.event_id = e.id AND s.member_id = m.id AND s.dept_id = p_dept)))
      ) ORDER BY x.status = 'pendente' DESC, x.role = 'lider' DESC, m.full_name), '[]')
    FROM church_dept_members x JOIN church_members m ON m.id = x.member_id AND m.status = 'ativo' LEFT JOIN church_photos f ON f.member_id = m.id WHERE x.dept_id = p_dept);
END $$;
-- p_action: adicionar | aceitar | remover | lider | membro | funcao
CREATE OR REPLACE FUNCTION public.church_mg_person(p_dept uuid, p_member uuid, p_action text, p_func text DEFAULT '') RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF p_dept IS NULL OR NOT public.church_can_manage(p_dept) THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  IF p_action IN ('lider','membro') AND NOT public.church_is_staff() THEN RAISE EXCEPTION 'Só a equipe da igreja escolhe os líderes.'; END IF;
  IF p_action = 'adicionar' THEN
    IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'A pessoa pede para entrar pelo app, ou a secretaria adiciona.'; END IF;
    INSERT INTO church_dept_members(dept_id, member_id, func) SELECT p_dept, id, left(coalesce(p_func,''),80) FROM church_members WHERE id = p_member AND status = 'ativo'
    ON CONFLICT (dept_id, member_id) DO UPDATE SET status = 'ativo';
  ELSIF p_action = 'aceitar' THEN UPDATE church_dept_members SET status = 'ativo' WHERE dept_id = p_dept AND member_id = p_member;
  ELSIF p_action = 'remover' THEN
    IF NOT public.church_is_staff() AND EXISTS (SELECT 1 FROM church_dept_members WHERE dept_id = p_dept AND member_id = p_member AND role = 'lider') THEN RAISE EXCEPTION 'Só a equipe da igreja remove um líder.'; END IF;
    IF EXISTS (SELECT 1 FROM church_dept_members x JOIN church_departments d ON d.id = x.dept_id JOIN church_members m ON m.id = x.member_id WHERE x.dept_id = p_dept AND x.member_id = p_member AND x.auto AND public.church_dept_fits(d, m))
      THEN RAISE EXCEPTION 'Essa pessoa entra sozinha pela idade. Para tirar, confira a data de nascimento na ficha.'; END IF;
    DELETE FROM church_dept_members WHERE dept_id = p_dept AND member_id = p_member;
    DELETE FROM church_scales s USING church_events e WHERE s.dept_id = p_dept AND s.member_id = p_member AND e.id = s.event_id AND e.starts_at > now();
  ELSIF p_action IN ('lider','membro') THEN UPDATE church_dept_members SET role = p_action, status = 'ativo' WHERE dept_id = p_dept AND member_id = p_member;
  ELSIF p_action = 'funcao' THEN UPDATE church_dept_members SET func = left(btrim(coalesce(p_func,'')),80) WHERE dept_id = p_dept AND member_id = p_member;
  ELSE RAISE EXCEPTION 'Ação inválida.'; END IF;
END $$;
CREATE OR REPLACE FUNCTION public.church_mg_search(p_q text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE q text := replace(replace(public.church_norm(btrim(p_q)), '%', ''), '_', '');
BEGIN
  IF NOT public.church_leads_any() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  IF length(q) < 3 THEN RETURN '[]'; END IF;
  RETURN (SELECT coalesce(jsonb_agg(j), '[]') FROM (SELECT jsonb_build_object('id', m.id, 'name', m.full_name, 'thumb', f.thumb) j FROM church_members m LEFT JOIN church_photos f ON f.member_id = m.id
    WHERE m.status = 'ativo' AND public.church_my_person(m.id) AND public.church_norm(m.full_name) LIKE '%' || q || '%' ORDER BY m.full_name LIMIT 12) x);
END $$;

-- Eventos. p_dept NULL + equipe = todos. Líder também recebe os cultos gerais (para escalar).
CREATE OR REPLACE FUNCTION public.church_mg_events(p_dept uuid, p_past boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.church_can_manage(p_dept) THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  RETURN (SELECT coalesce(jsonb_agg(j), '[]') FROM (
    SELECT public.church_event_json(e, NULL) || jsonb_build_object('can_edit', public.church_can_manage(e.dept_id),
      'checkins', (SELECT count(*) FROM church_checkins c WHERE c.event_id = e.id),
      'scaled', (SELECT count(*) FROM church_scales s WHERE s.event_id = e.id AND (p_dept IS NULL OR s.dept_id = p_dept)),
      'confirmed', (SELECT count(*) FROM church_scales s WHERE s.event_id = e.id AND s.status = 'confirmado' AND (p_dept IS NULL OR s.dept_id = p_dept)),
      'refused', (SELECT count(*) FROM church_scales s WHERE s.event_id = e.id AND s.status = 'recusado' AND (p_dept IS NULL OR s.dept_id = p_dept))) j
    FROM church_events e WHERE (p_dept IS NULL OR e.dept_id = p_dept OR e.dept_id IS NULL)
      AND CASE WHEN p_past THEN e.starts_at < now() - interval '4 hours' AND e.starts_at > now() - interval '120 days' ELSE e.starts_at >= now() - interval '4 hours' END
    ORDER BY CASE WHEN p_past THEN -extract(epoch FROM e.starts_at) ELSE extract(epoch FROM e.starts_at) END LIMIT 80) x);
END $$;
CREATE OR REPLACE FUNCTION public.church_mg_event_save(p jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE i uuid := nullif(p->>'id','')::uuid; d uuid := nullif(p->>'dept_id','')::uuid; old church_events; s timestamptz := (p->>'starts_at')::timestamptz; f timestamptz := nullif(p->>'ends_at','')::timestamptz;
  n int := least(greatest(coalesce((p->>'repeat')::int, 1), 1), 52); ser uuid; k int; r uuid; au text;
BEGIN
  IF i IS NOT NULL THEN SELECT * INTO old FROM church_events WHERE id = i; IF old.id IS NULL THEN RAISE EXCEPTION 'Evento não encontrado.'; END IF; d := old.dept_id; END IF;
  IF NOT public.church_can_manage(d) THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  IF char_length(btrim(coalesce(p->>'title',''))) < 2 THEN RAISE EXCEPTION 'Escreva o nome do evento.'; END IF;
  IF s IS NULL THEN RAISE EXCEPTION 'Escolha dia e hora.'; END IF;
  IF f IS NOT NULL AND f <= s THEN RAISE EXCEPTION 'O fim precisa ser depois do início.'; END IF;
  au := CASE WHEN d IS NULL THEN 'todos' ELSE coalesce(p->>'audience','departamento') END;
  IF i IS NOT NULL THEN
    UPDATE church_events SET kind = coalesce(p->>'kind', kind), title = btrim(p->>'title'), description = left(coalesce(p->>'description',''),2000), place = left(coalesce(p->>'place',''),200), starts_at = s, ends_at = f, audience = au WHERE id = i;
    RETURN i;
  END IF;
  ser := CASE WHEN n > 1 THEN gen_random_uuid() END;
  FOR k IN 0..n-1 LOOP
    INSERT INTO church_events(dept_id, kind, title, description, place, starts_at, ends_at, audience, series_id)
    VALUES (d, coalesce(p->>'kind','evento'), btrim(p->>'title'), left(coalesce(p->>'description',''),2000), left(coalesce(p->>'place',''),200), s + k * interval '7 days', f + k * interval '7 days', au, ser) RETURNING id INTO r;
    i := coalesce(i, r);
  END LOOP;
  RETURN i;
END $$;
-- p_series: apaga este e os próximos da repetição. Evento com presença não some sem aviso (o site confirma antes).
CREATE OR REPLACE FUNCTION public.church_mg_event_delete(p_event uuid, p_series boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE e church_events;
BEGIN
  SELECT * INTO e FROM church_events WHERE id = p_event;
  IF e.id IS NULL THEN RETURN; END IF;
  IF NOT public.church_can_manage(e.dept_id) THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  DELETE FROM church_events WHERE id = p_event OR (p_series AND e.series_id IS NOT NULL AND series_id = e.series_id AND starts_at >= e.starts_at);
END $$;
CREATE OR REPLACE FUNCTION public.church_mg_event(p_event uuid, p_dept uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE e church_events; ed boolean; st boolean := public.church_is_staff(); dd uuid; dy date;
BEGIN
  SELECT * INTO e FROM church_events WHERE id = p_event;
  IF e.id IS NULL THEN RAISE EXCEPTION 'Evento não encontrado.'; END IF;
  ed := public.church_can_manage(e.dept_id); dd := coalesce(p_dept, e.dept_id);
  IF NOT ed AND NOT (dd IS NOT NULL AND public.church_can_manage(dd) AND e.dept_id IS NULL) THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  dy := (e.starts_at AT TIME ZONE 'America/Sao_Paulo')::date;
  RETURN jsonb_build_object('event', public.church_event_json(e, NULL) || jsonb_build_object('can_edit', ed) || CASE WHEN ed THEN jsonb_build_object('code', e.code) ELSE '{}'::jsonb END,
    'checkins', CASE WHEN ed THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.full_name, 'thumb', f.thumb, 'method', c.method, 'at', c.created_at) ORDER BY c.created_at DESC), '[]')
      FROM church_checkins c JOIN church_members m ON m.id = c.member_id LEFT JOIN church_photos f ON f.member_id = m.id WHERE c.event_id = e.id AND public.church_my_person(m.id)) ELSE '[]'::jsonb END,
    'outside', CASE WHEN ed THEN (SELECT count(*) FROM church_checkins c WHERE c.event_id = e.id AND NOT public.church_my_person(c.member_id)) ELSE 0 END,
    'roster', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.full_name, 'func', x.func, 'thumb', f.thumb,
        'away', EXISTS (SELECT 1 FROM church_unavailable u WHERE u.member_id = m.id AND u.day = dy),
        'busy', (SELECT string_agg(DISTINCT d2.name, ', ') FROM church_scales s2 JOIN church_events e2 ON e2.id = s2.event_id JOIN church_departments d2 ON d2.id = s2.dept_id
                 WHERE s2.member_id = m.id AND s2.status <> 'recusado' AND (e2.starts_at AT TIME ZONE 'America/Sao_Paulo')::date = dy AND NOT (s2.event_id = e.id AND s2.dept_id = dd))) ORDER BY m.full_name), '[]')
      FROM church_dept_members x JOIN church_members m ON m.id = x.member_id AND m.status = 'ativo' LEFT JOIN church_photos f ON f.member_id = m.id WHERE x.dept_id = dd AND x.status = 'ativo'),
    'scales', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'member_id', m.id, 'name', m.full_name, 'mobile', m.mobile, 'thumb', f.thumb, 'dept_id', s.dept_id, 'dept', d.name, 'func', s.func, 'status', s.status, 'reason', s.reason,
        'present', EXISTS (SELECT 1 FROM church_checkins c WHERE c.event_id = e.id AND c.member_id = m.id)) ORDER BY d.name, s.created_at), '[]')
      FROM church_scales s JOIN church_members m ON m.id = s.member_id JOIN church_departments d ON d.id = s.dept_id LEFT JOIN church_photos f ON f.member_id = m.id
      WHERE s.event_id = e.id AND (st OR s.dept_id = dd OR ed)));
END $$;
CREATE OR REPLACE FUNCTION public.church_mg_presence(p_event uuid, p_member uuid, p_on boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE e church_events;
BEGIN
  SELECT * INTO e FROM church_events WHERE id = p_event;
  -- líder também confirma quem serviu na escala dele num culto geral
  IF e.id IS NULL OR NOT (public.church_can_manage(e.dept_id) OR EXISTS (SELECT 1 FROM church_scales s WHERE s.event_id = p_event AND s.member_id = p_member AND public.church_can_manage(s.dept_id))) THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  IF NOT public.church_my_person(p_member) THEN RAISE EXCEPTION 'Essa pessoa não é do seu departamento.'; END IF;
  IF e.starts_at > now() + interval '2 hours' THEN RAISE EXCEPTION 'A chamada abre no dia do evento.'; END IF;
  IF p_on THEN INSERT INTO church_checkins(event_id, member_id, method) VALUES (p_event, p_member, 'lideranca') ON CONFLICT DO NOTHING;
  ELSE DELETE FROM church_checkins WHERE event_id = p_event AND member_id = p_member; END IF;
END $$;
CREATE OR REPLACE FUNCTION public.church_mg_scale(p_event uuid, p_dept uuid, p_member uuid, p_func text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF p_dept IS NULL OR NOT public.church_can_manage(p_dept) THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  IF NOT EXISTS (SELECT 1 FROM church_events WHERE id = p_event AND (dept_id IS NULL OR dept_id = p_dept)) THEN RAISE EXCEPTION 'Evento de outro departamento.'; END IF;
  IF NOT EXISTS (SELECT 1 FROM church_dept_members WHERE dept_id = p_dept AND member_id = p_member AND status = 'ativo') THEN RAISE EXCEPTION 'A pessoa precisa estar no departamento.'; END IF;
  INSERT INTO church_scales(event_id, dept_id, member_id, func) VALUES (p_event, p_dept, p_member, left(btrim(coalesce(p_func,'')),80))
  ON CONFLICT (event_id, dept_id, member_id) DO UPDATE SET func = excluded.func;
END $$;
CREATE OR REPLACE FUNCTION public.church_mg_scale_remove(p_scale uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN DELETE FROM church_scales WHERE id = p_scale AND public.church_can_manage(dept_id); IF NOT FOUND THEN RAISE EXCEPTION 'Sem permissão.'; END IF; END $$;

CREATE OR REPLACE FUNCTION public.church_mg_posts(p_dept uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.church_can_manage(p_dept) THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  RETURN (SELECT coalesce(jsonb_agg(j), '[]') FROM (SELECT to_jsonb(p) || jsonb_build_object('dept', d.name, 'color', d.color, 'likes', (SELECT count(*) FROM church_post_likes l WHERE l.post_id = p.id), 'comments', (SELECT count(*) FROM church_post_comments c WHERE c.post_id = p.id)) j
    FROM church_posts p LEFT JOIN church_departments d ON d.id = p.dept_id WHERE p_dept IS NULL OR p.dept_id = p_dept ORDER BY p.pinned DESC, p.created_at DESC LIMIT 60) x);
END $$;
CREATE OR REPLACE FUNCTION public.church_mg_post_save(p jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE i uuid := nullif(p->>'id','')::uuid; d uuid := nullif(p->>'dept_id','')::uuid; o church_posts; pin boolean;
BEGIN
  IF i IS NOT NULL THEN SELECT * INTO o FROM church_posts WHERE id = i; IF o.id IS NULL THEN RAISE EXCEPTION 'Notícia não encontrada.'; END IF; d := o.dept_id; END IF;
  IF NOT public.church_can_manage(d) THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  IF char_length(btrim(coalesce(p->>'title',''))) < 2 THEN RAISE EXCEPTION 'Escreva o título.'; END IF;
  IF coalesce(p->>'link','') <> '' AND p->>'link' !~* '^https?://' THEN RAISE EXCEPTION 'O link precisa começar com https://'; END IF;
  IF coalesce(p->>'image_url','') <> '' AND p->>'image_url' !~ '^https://[a-z0-9]+\.supabase\.co/storage/v1/object/public/church-news/' THEN RAISE EXCEPTION 'Imagem inválida.'; END IF;
  pin := public.church_is_staff() AND coalesce((p->>'pinned')::boolean, false); -- só a equipe fixa no topo
  IF i IS NULL THEN
    INSERT INTO church_posts(dept_id, title, body, image_url, link, only_dept, pinned, comments_on, author)
    VALUES (d, left(btrim(p->>'title'),140), left(coalesce(p->>'body',''),6000), coalesce(p->>'image_url',''), coalesce(p->>'link',''), d IS NOT NULL AND coalesce((p->>'only_dept')::boolean,false), pin, coalesce((p->>'comments_on')::boolean,true), public.church_who()) RETURNING id INTO i;
  ELSE
    UPDATE church_posts SET title = left(btrim(p->>'title'),140), body = left(coalesce(p->>'body',''),6000), image_url = coalesce(p->>'image_url',''), link = coalesce(p->>'link',''),
      only_dept = d IS NOT NULL AND coalesce((p->>'only_dept')::boolean,false), pinned = CASE WHEN public.church_is_staff() THEN pin ELSE pinned END, comments_on = coalesce((p->>'comments_on')::boolean,true) WHERE id = i;
  END IF;
  RETURN i;
END $$;
CREATE OR REPLACE FUNCTION public.church_mg_post_delete(p_post uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN DELETE FROM church_posts WHERE id = p_post AND public.church_can_manage(dept_id); IF NOT FOUND THEN RAISE EXCEPTION 'Sem permissão.'; END IF; END $$;

-- ============================================================
-- 7) EQUIPE: radar, ficha completa, foto, GVV
-- ============================================================
CREATE OR REPLACE FUNCTION public.church_radar() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  RETURN jsonb_build_object('settings', (SELECT to_jsonb(s) - 'id' FROM church_settings s WHERE id = 1), 'people', (
    WITH pr AS (SELECT member_id, max(day) l, max(day) FILTER (WHERE side='igreja') li, max(day) FILTER (WHERE side='gvv') lg, max(day) FILTER (WHERE side='depto') ld,
        count(DISTINCT day) FILTER (WHERE day > public.church_today() - 56) n8 FROM church_presence WHERE day <= public.church_today() GROUP BY member_id),
      fu AS (SELECT DISTINCT ON (member_id) member_id, created_at, kind, by_name FROM church_followups ORDER BY member_id, created_at DESC),
      gv AS (SELECT DISTINCT church_member_id id FROM gvv_members WHERE status='ativo' AND church_member_id IS NOT NULL
             UNION SELECT m.id FROM church_members m JOIN gvv_connections c ON m.gvv_candidate_id IN (c.leader_candidate_id, c.vice_candidate_id, c.host_candidate_id)),
      dp AS (SELECT x.member_id, jsonb_agg(d.name ORDER BY d.name) names FROM church_dept_members x JOIN church_departments d ON d.id = x.dept_id AND d.active WHERE x.status='ativo' GROUP BY x.member_id)
    SELECT coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.full_name, 'mobile', m.mobile, 'birth_date', m.birth_date,
      'last', pr.l, 'igreja', pr.li, 'gvv', pr.lg, 'depto', pr.ld, 'n8', coalesce(pr.n8, 0), 'in_gvv', gv.id IS NOT NULL, 'depts', coalesce(dp.names, '[]'),
      'tag', CASE WHEN m.manual_tag IS NOT NULL AND (m.manual_tag_until IS NULL OR m.manual_tag_until >= public.church_today()) THEN m.manual_tag ELSE public.church_auto_tag(pr.l) END,
      'manual', m.manual_tag IS NOT NULL AND (m.manual_tag_until IS NULL OR m.manual_tag_until >= public.church_today()), 'reason', m.manual_tag_reason,
      'app', m.user_id IS NOT NULL, 'has_photo', EXISTS (SELECT 1 FROM church_photos f WHERE f.member_id = m.id),
      'care', CASE WHEN fu.member_id IS NOT NULL THEN jsonb_build_object('at', fu.created_at, 'kind', fu.kind, 'by', fu.by_name) END) ORDER BY m.full_name), '[]')
    FROM church_members m LEFT JOIN pr ON pr.member_id = m.id LEFT JOIN fu ON fu.member_id = m.id LEFT JOIN gv ON gv.id = m.id LEFT JOIN dp ON dp.member_id = m.id
    WHERE m.status = 'ativo'));
END $$;
CREATE OR REPLACE FUNCTION public.church_thumbs(p_ids uuid[]) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  RETURN (SELECT coalesce(jsonb_object_agg(member_id, thumb), '{}') FROM church_photos WHERE member_id = ANY (p_ids[1:200]));
END $$;
CREATE OR REPLACE FUNCTION public.church_form_photo(p_form uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  RETURN (SELECT jsonb_build_object('photo', coalesce(x.photo, p.photo), 'login', x.pass_hash IS NOT NULL, 'has_login', m.user_id IS NOT NULL)
    FROM church_member_forms f LEFT JOIN church_form_extras x ON x.form_id = f.id LEFT JOIN church_members m ON m.id = f.member_id LEFT JOIN church_photos p ON p.member_id = f.member_id WHERE f.id = p_form);
END $$;
CREATE OR REPLACE FUNCTION public.church_member_extra(p_member uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE m church_members; l date;
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  SELECT * INTO m FROM church_members WHERE id = p_member;
  IF m.id IS NULL THEN RAISE EXCEPTION 'Membro não encontrado.'; END IF;
  SELECT max(day) INTO l FROM church_presence WHERE member_id = p_member AND day <= public.church_today();
  RETURN jsonb_build_object('id', m.id, 'name', m.full_name, 'mobile', m.mobile, 'photo', (SELECT photo FROM church_photos WHERE member_id = p_member), 'app', m.user_id IS NOT NULL,
    'auto_tag', public.church_auto_tag(l), 'last', l,
    'manual_tag', CASE WHEN m.manual_tag_until IS NULL OR m.manual_tag_until >= public.church_today() THEN m.manual_tag END, 'manual_reason', m.manual_tag_reason, 'manual_until', m.manual_tag_until,
    'gvv', public.church_gvv_of(p_member),
    'gvvs', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'house_no', h.house_no, 'network', h.network, 'network_no', h.network_no, 'leader', coalesce(le.name,'sem líder'), 'bairro', h.address) ORDER BY h.house_no), '[]')
      FROM gvv_connections k JOIN gvv_candidates h ON h.id = k.host_candidate_id LEFT JOIN gvv_candidates le ON le.id = k.leader_candidate_id WHERE h.archived_at IS NULL),
    'departments', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'color', d.color, 'role', x.role, 'status', x.status) ORDER BY d.name), '[]') FROM church_departments d LEFT JOIN church_dept_members x ON x.dept_id = d.id AND x.member_id = p_member WHERE d.active),
    'presence', (SELECT coalesce(jsonb_agg(jsonb_build_object('day', day, 'side', side, 'label', label) ORDER BY day DESC), '[]') FROM (SELECT DISTINCT day, side, label FROM church_presence WHERE member_id = p_member ORDER BY day DESC LIMIT 15) z),
    'care', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'note', note, 'by', by_name, 'at', created_at) ORDER BY created_at DESC), '[]') FROM (SELECT * FROM church_followups WHERE member_id = p_member ORDER BY created_at DESC LIMIT 20) c));
END $$;
CREATE OR REPLACE FUNCTION public.church_set_tag(p_member uuid, p_tag text, p_reason text DEFAULT '', p_until date DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  IF p_tag IS NOT NULL AND p_tag NOT IN ('verde','amarelo','laranja','vermelho','azul') THEN RAISE EXCEPTION 'Cor inválida.'; END IF;
  IF p_tag IS NOT NULL AND btrim(coalesce(p_reason,'')) = '' THEN RAISE EXCEPTION 'Escreva o motivo.'; END IF;
  UPDATE church_members SET manual_tag = p_tag, manual_tag_reason = CASE WHEN p_tag IS NULL THEN '' ELSE left(p_reason,200) END, manual_tag_until = CASE WHEN p_tag IS NULL THEN NULL ELSE p_until END WHERE id = p_member;
END $$;
CREATE OR REPLACE FUNCTION public.church_care_add(p_member uuid, p_kind text, p_note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  INSERT INTO church_followups(member_id, kind, note, by_name) VALUES (p_member, p_kind, left(coalesce(p_note,''),1000), public.church_who());
END $$;
-- Coloca o membro num GVV (NULL = tira). Reaproveita a pessoa se ela já estava na lista daquele GVV.
CREATE OR REPLACE FUNCTION public.church_set_gvv(p_member uuid, p_conn uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE m church_members; g uuid;
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  SELECT * INTO m FROM church_members WHERE id = p_member;
  IF m.id IS NULL THEN RAISE EXCEPTION 'Membro não encontrado.'; END IF;
  -- sai dos outros GVVs sem apagar o histórico de presença
  UPDATE gvv_members SET status = 'inativo' WHERE church_member_id = p_member AND status = 'ativo' AND connection_id IS DISTINCT FROM p_conn;
  IF p_conn IS NULL THEN RETURN; END IF;
  IF NOT EXISTS (SELECT 1 FROM gvv_connections WHERE id = p_conn) THEN RAISE EXCEPTION 'GVV não encontrado.'; END IF;
  SELECT id INTO g FROM gvv_members WHERE connection_id = p_conn AND (church_member_id = p_member OR (church_member_id IS NULL AND public.church_first_name(full_name) = public.church_first_name(m.full_name)
      AND public.church_phone_key(phone) <> '' AND public.church_phone_key(phone) = public.church_phone_key(m.mobile))) ORDER BY church_member_id NULLS LAST LIMIT 1;
  IF g IS NOT NULL THEN UPDATE gvv_members SET church_member_id = p_member, status = 'ativo' WHERE id = g;
  ELSE INSERT INTO gvv_members(connection_id, church_member_id, full_name, phone, age, sex) VALUES (p_conn, p_member, left(m.full_name,120), m.mobile,
      CASE WHEN m.birth_date IS NOT NULL THEN extract(year FROM age(m.birth_date))::int END, lower(m.sex)); END IF;
END $$;
CREATE OR REPLACE FUNCTION public.church_set_photo(p_member uuid, p_photo text, p_thumb text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF; PERFORM public.church_save_photo(p_member, p_photo, p_thumb); END $$;
CREATE OR REPLACE FUNCTION public.church_autolink() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF; RETURN public.church_link_gvv(NULL); END $$;
CREATE OR REPLACE FUNCTION public.church_settings_save(p_green int, p_yellow int, p_orange int) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  IF NOT (p_green > 0 AND p_yellow > p_green AND p_orange > p_yellow) THEN RAISE EXCEPTION 'Os dias precisam ir aumentando: verde, amarelo, laranja.'; END IF;
  UPDATE church_settings SET green = p_green, yellow = p_yellow, orange = p_orange WHERE id = 1;
END $$;
-- Presenças da mídia: [{ref, day, label, name, phone, email}]. Liga por WhatsApp+primeiro nome ou por e-mail.
CREATE OR REPLACE FUNCTION public.church_media_sync(p jsonb) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE n int;
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  INSERT INTO church_presence_ext(source, ref, member_id, day, label)
  SELECT DISTINCT ON (x.ref) 'midia', x.ref, m.id, x.day, 'Mídia: ' || left(coalesce(x.label,''),100)
    FROM jsonb_to_recordset(p) AS x(ref text, day date, label text, name text, phone text, email text)
    JOIN church_members m ON m.status = 'ativo' AND ((m.email <> '' AND m.email LIKE '%@%' AND lower(x.email) = m.email)
      OR (public.church_phone_key(x.phone) <> '' AND public.church_phone_key(x.phone) = public.church_phone_key(m.mobile) AND public.church_first_name(x.name) = public.church_first_name(m.full_name)))
   WHERE x.ref IS NOT NULL AND x.day IS NOT NULL AND x.day <= public.church_today()
   ORDER BY x.ref, (lower(x.email) = m.email) DESC
  ON CONFLICT (source, ref) DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT; RETURN n;
END $$;

-- ============================================================
-- 8) IMAGENS DAS NOTÍCIAS (públicas) E PERMISSÕES
-- ============================================================
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('church-news','church-news', true, 600000, ARRAY['image/webp','image/jpeg'])
ON CONFLICT (id) DO UPDATE SET public = true, file_size_limit = 600000, allowed_mime_types = excluded.allowed_mime_types;
DROP POLICY IF EXISTS church_news_insert ON storage.objects;
CREATE POLICY church_news_insert ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id = 'church-news' AND public.church_leads_any());
-- membro não abre comprovantes nem outros arquivos do sistema
DROP POLICY IF EXISTS sem_login_de_membro ON storage.objects;
CREATE POLICY sem_login_de_membro ON storage.objects AS RESTRICTIVE FOR ALL TO authenticated
  USING (bucket_id IN ('church-news','midia') OR NOT (SELECT public.church_is_app_user())) WITH CHECK (bucket_id IN ('church-news','midia') OR NOT (SELECT public.church_is_app_user()));

DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT p.oid::regprocedure AS f, p.proname AS n FROM pg_proc p JOIN pg_namespace s ON s.oid = p.pronamespace
            WHERE s.nspname = 'public' AND p.proname LIKE 'church\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', r.f);
    IF r.n IN ('church_submit_ficha','church_submit_member_form','church_app_activate') THEN
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO anon, authenticated', r.f);
    ELSIF r.n NOT IN ('church_set_login','church_link_gvv','church_save_photo','church_form_approved','church_member_login_sync','church_event_json','church_gvv_of',
                      'church_sees_event','church_sees_post','church_auto_tag','church_login_email','church_pass_error','church_img_ok','church_dept_sync','church_dept_fits','church_dept_daily','church_member_dept_sync','church_my_person') THEN
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', r.f);
    END IF;
  END LOOP;
END $$;

-- Fecha funções internas que estavam liberadas para visitante (mesmo conteúdo do arquivo URGENTE)
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT p.oid::regprocedure AS f, p.proname AS n FROM pg_proc p JOIN pg_namespace s ON s.oid = p.pronamespace
            WHERE s.nspname = 'public' AND p.proname IN ('dump_table','make_backup','seed_demo','limpar_demo','gvv_leader_logins') LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', r.f);
    IF r.n = 'dump_table' THEN EXECUTE format('REVOKE ALL ON FUNCTION %s FROM authenticated', r.f);
    ELSE EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', r.f); END IF; -- estas conferem o papel por dentro
  END LOOP;
END $$;

SELECT public.church_dept_sync();
NOTIFY pgrst, 'reload schema';
COMMIT;
