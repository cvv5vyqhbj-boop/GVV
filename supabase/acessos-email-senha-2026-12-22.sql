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
