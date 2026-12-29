-- ADVEC Curitiba: arquivo único (acessos + app do membro + departamentos por idade + mídia), 29/12/2026
-- Supabase, SQL Editor: colar tudo e clicar em Run. Pode rodar de novo sem estragar.
-- Gerado juntando os 3 arquivos abaixo, nesta ordem.

-- ########## acessos-email-senha-2026-12-22 ##########
-- Acessos com e-mail e senha + papel "só membros da igreja" (22/12/2026)
-- Rodar uma vez no Supabase → SQL Editor. Pode rodar de novo sem estragar.
--
-- Papéis:
--   super_admin / pastor      → ADM supremo: tudo
--   coordenador               → Supervisor geral: todos os GVVs + membros da igreja (fichas e banco)
--   lider                     → Supervisor de rede: só a rede dele (GVV)
--   membro                    → Líder de GVV: só o GVV dele
--   secretaria_igreja (NOVO)  → só membros da igreja (fichas e banco), sem GVV
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

-- 1) Papel novo
ALTER TABLE public.profiles DROP CONSTRAINT IF EXISTS profiles_role_check;
ALTER TABLE public.profiles ADD CONSTRAINT profiles_role_check
  CHECK (role IN ('super_admin','pastor','lider_projetos','financeiro','secretaria',
                  'administrativo','lider','membro','midia','coordenador','secretaria_igreja'));

-- 2) Quem cuida das fichas e do banco de membros
CREATE OR REPLACE FUNCTION public.church_is_staff() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT coalesce(public.my_role() IN ('super_admin','pastor','secretaria','administrativo','coordenador','secretaria_igreja'), false)
$$;

-- 3) ADM cria/atualiza o acesso de alguém (e-mail + senha + papel).
--    Se o e-mail ainda não tem login, cria aqui mesmo (já confirmado, sem mandar e-mail).
--    Se já tem, troca a senha, confirma o e-mail e libera com o papel.
CREATE OR REPLACE FUNCTION public.gvv_admin_set_access(
  p_email text, p_name text, p_role text, p_password text DEFAULT NULL,
  p_network text DEFAULT NULL, p_candidate uuid DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, extensions AS $$
DECLARE uid uuid; mail text := lower(btrim(coalesce(p_email,''))); pid uuid;
BEGIN
  IF public.my_role() NOT IN ('super_admin','pastor') THEN RAISE EXCEPTION 'Só o ADM supremo cria acessos.'; END IF;
  IF p_role NOT IN ('super_admin','pastor','coordenador','lider','membro','secretaria_igreja','midia') THEN RAISE EXCEPTION 'Papel inválido.'; END IF;
  IF p_role = 'lider' AND p_network IS NULL THEN RAISE EXCEPTION 'Escolha a rede do supervisor.'; END IF;
  IF p_role = 'membro' AND p_candidate IS NULL THEN RAISE EXCEPTION 'Escolha o cadastro do líder de GVV.'; END IF;
  IF p_password IS NOT NULL AND char_length(p_password) < 6 THEN RAISE EXCEPTION 'A senha precisa ter pelo menos 6 caracteres.'; END IF;
  IF mail !~ '^[^@\s]+@[^@\s]+\.[^@\s]{2,}$' THEN RAISE EXCEPTION 'E-mail inválido.'; END IF;
  SELECT id INTO uid FROM auth.users WHERE lower(email) = mail LIMIT 1;
  IF uid IS NULL THEN
    IF p_password IS NULL THEN RAISE EXCEPTION 'Informe a senha.'; END IF;
    uid := gen_random_uuid();
    INSERT INTO auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, recovery_token, email_change_token_new, email_change)
    VALUES ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', mail,
      extensions.crypt(p_password, extensions.gen_salt('bf')), now(),
      '{"provider":"email","providers":["email"]}'::jsonb, jsonb_build_object('name', btrim(coalesce(p_name,''))), now(), now(),
      '', '', '', '');
    INSERT INTO auth.identities (provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
    VALUES (uid::text, uid, jsonb_build_object('sub', uid::text, 'email', mail, 'email_verified', true), 'email', now(), now(), now());
  END IF;

  UPDATE auth.users SET
    encrypted_password = CASE WHEN p_password IS NULL THEN encrypted_password ELSE extensions.crypt(p_password, extensions.gen_salt('bf')) END,
    email_confirmed_at = coalesce(email_confirmed_at, now()), banned_until = NULL, updated_at = now()
  WHERE id = uid;

  ALTER TABLE profiles DISABLE TRIGGER trg_guard_profile_self_update;
  SELECT id INTO pid FROM profiles WHERE user_id = uid;
  IF pid IS NULL THEN
    INSERT INTO profiles(user_id, name, email, role, active) VALUES (uid, coalesce(nullif(btrim(p_name),''), split_part(mail,'@',1)), mail, p_role, true) RETURNING id INTO pid;
  END IF;
  UPDATE profiles SET
    name = coalesce(nullif(btrim(p_name),''), name), email = mail, role = p_role, active = true,
    gvv_network = CASE WHEN p_role = 'lider' THEN p_network ELSE NULL END,
    gvv_candidate_id = CASE WHEN p_role = 'membro' THEN p_candidate ELSE NULL END
  WHERE id = pid;
  ALTER TABLE profiles ENABLE TRIGGER trg_guard_profile_self_update;
  RETURN pid;
END $$;
REVOKE ALL ON FUNCTION public.gvv_admin_set_access(text,text,text,text,text,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.gvv_admin_set_access(text,text,text,text,text,uuid) TO authenticated;

-- 4) ADM troca a senha de um acesso existente
CREATE OR REPLACE FUNCTION public.gvv_admin_set_password(p_profile uuid, p_password text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, extensions AS $$
DECLARE uid uuid;
BEGIN
  IF public.my_role() NOT IN ('super_admin','pastor') THEN RAISE EXCEPTION 'Só o ADM supremo troca senhas.'; END IF;
  IF char_length(coalesce(p_password,'')) < 6 THEN RAISE EXCEPTION 'A senha precisa ter pelo menos 6 caracteres.'; END IF;
  SELECT user_id INTO uid FROM profiles WHERE id = p_profile;
  IF uid IS NULL THEN RAISE EXCEPTION 'Acesso não encontrado.'; END IF;
  UPDATE auth.users SET encrypted_password = extensions.crypt(p_password, extensions.gen_salt('bf')),
         email_confirmed_at = coalesce(email_confirmed_at, now()), banned_until = NULL, updated_at = now()
   WHERE id = uid;
END $$;
REVOKE ALL ON FUNCTION public.gvv_admin_set_password(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.gvv_admin_set_password(uuid,text) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;

-- ########## app-membro-2026-12-28 ##########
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

-- ########## midia-integrada-2026-12-29 ##########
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
