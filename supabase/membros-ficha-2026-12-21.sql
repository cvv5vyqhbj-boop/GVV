-- Ficha de Recepção de Membro (recadastramento da igreja) — 21/12/2026
-- Rodar uma vez no Supabase → SQL Editor. Pode rodar de novo sem estragar.
--
-- Fluxo:
--   1) Pessoa preenche a ficha em /ficha (sem login)  → church_member_forms (status 'pendente')
--   2) ADM aprova no painel "Fichas de membro"        → grava/atualiza church_members (pelo CPF)
--   3) "Banco de membros" lista church_members, com busca por nome/CPF/telefone.
-- Se o CPF já existe no banco, a ficha nova entra como "atualização" e, ao aprovar, atualiza o cadastro.
BEGIN;

-- Quem cuida das fichas
CREATE OR REPLACE FUNCTION public.church_is_staff() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT coalesce(public.my_role() IN ('super_admin','pastor','secretaria','administrativo'), false)
$$;

-- 1) Banco de membros (cadastro oficial)
CREATE TABLE IF NOT EXISTS public.church_members (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  full_name text NOT NULL CHECK (char_length(btrim(full_name)) BETWEEN 3 AND 150),
  rg text NOT NULL DEFAULT '', rg_issuer text NOT NULL DEFAULT '', rg_date date,
  cpf text NOT NULL DEFAULT '',
  email text NOT NULL DEFAULT '',
  sex text NOT NULL DEFAULT '',
  birth_date date,
  blood_type text NOT NULL DEFAULT '',
  organ_donor boolean,
  father_name text NOT NULL DEFAULT '', mother_name text NOT NULL DEFAULT '',
  education text NOT NULL DEFAULT '', profession text NOT NULL DEFAULT '',
  marital_status text NOT NULL DEFAULT '', wedding_date date,
  spouse_name text NOT NULL DEFAULT '', spouse_member boolean,
  cep text NOT NULL DEFAULT '', street text NOT NULL DEFAULT '', number text NOT NULL DEFAULT '',
  complement text NOT NULL DEFAULT '', neighborhood text NOT NULL DEFAULT '',
  city text NOT NULL DEFAULT '', uf text NOT NULL DEFAULT '',
  phone text NOT NULL DEFAULT '', mobile text NOT NULL DEFAULT '',
  baptism_date date, received_date date,
  origin_church text NOT NULL DEFAULT '',
  guardian_name text NOT NULL DEFAULT '',
  notes text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'ativo' CHECK (status IN ('ativo','inativo')),
  last_form_id uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS church_members_cpf_unique ON public.church_members(cpf) WHERE cpf <> '';
CREATE INDEX IF NOT EXISTS church_members_name ON public.church_members(lower(full_name));

-- 2) Fichas enviadas (aguardando aprovação / histórico)
CREATE TABLE IF NOT EXISTS public.church_member_forms (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  full_name text NOT NULL,
  cpf text NOT NULL DEFAULT '',
  data jsonb NOT NULL DEFAULT '{}'::jsonb,
  kind text NOT NULL DEFAULT 'nova' CHECK (kind IN ('nova','atualizacao')),
  member_id uuid REFERENCES public.church_members(id) ON DELETE SET NULL,
  status text NOT NULL DEFAULT 'pendente' CHECK (status IN ('pendente','aprovada','recusada')),
  review_notes text NOT NULL DEFAULT '',
  reviewed_by uuid,
  reviewed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS church_member_forms_status ON public.church_member_forms(status, created_at DESC);

ALTER TABLE public.church_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.church_member_forms ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS church_members_staff ON public.church_members;
CREATE POLICY church_members_staff ON public.church_members FOR ALL TO authenticated
  USING (public.church_is_staff()) WITH CHECK (public.church_is_staff());
DROP POLICY IF EXISTS church_member_forms_staff ON public.church_member_forms;
CREATE POLICY church_member_forms_staff ON public.church_member_forms FOR ALL TO authenticated
  USING (public.church_is_staff()) WITH CHECK (public.church_is_staff());
GRANT SELECT, INSERT, UPDATE, DELETE ON public.church_members, public.church_member_forms TO authenticated;

-- Data "aaaa-mm-dd" válida ou NULL
CREATE OR REPLACE FUNCTION public.church_date(t text) RETURNS date
LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
  IF t ~ '^\d{4}-\d{2}-\d{2}$' THEN RETURN t::date; END IF;
  RETURN NULL;
EXCEPTION WHEN others THEN RETURN NULL;
END $$;

-- 3) Envio público da ficha (sem login)
CREATE OR REPLACE FUNCTION public.church_submit_member_form(p jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  nm text := btrim(coalesce(p->>'full_name',''));
  cpf_d text := regexp_replace(coalesce(p->>'cpf',''), '\D', '', 'g');
  mob text := regexp_replace(coalesce(p->>'mobile',''), '\D', '', 'g');
  clean jsonb := '{}'::jsonb;
  k text;
  mid uuid;
  new_id uuid;
  allowed text[] := ARRAY['full_name','rg','rg_issuer','rg_date','cpf','email','sex','birth_date','blood_type','organ_donor',
    'father_name','mother_name','education','profession','marital_status','wedding_date','spouse_name','spouse_member',
    'cep','street','number','complement','neighborhood','city','uf','phone','mobile','baptism_date','received_date',
    'origin_church','guardian_name','notes'];
BEGIN
  IF char_length(nm) < 5 OR char_length(nm) > 150 THEN RAISE EXCEPTION 'Escreva o nome completo.'; END IF;
  IF char_length(cpf_d) <> 11 THEN RAISE EXCEPTION 'CPF inválido.'; END IF;
  IF char_length(mob) NOT BETWEEN 10 AND 13 THEN RAISE EXCEPTION 'Celular inválido.'; END IF;

  -- Só os campos da ficha, texto curto
  FOREACH k IN ARRAY allowed LOOP
    IF p ? k THEN
      IF jsonb_typeof(p->k) = 'boolean' THEN clean := clean || jsonb_build_object(k, p->k);
      ELSE clean := clean || jsonb_build_object(k, left(btrim(coalesce(p->>k,'')), CASE WHEN k = 'notes' THEN 1000 ELSE 200 END));
      END IF;
    END IF;
  END LOOP;
  clean := clean || jsonb_build_object('full_name', nm, 'cpf', cpf_d);

  -- Mesmo CPF em menos de 10 minutos: não duplica
  SELECT id INTO new_id FROM church_member_forms
   WHERE cpf = cpf_d AND status = 'pendente' AND created_at > now() - interval '10 minutes' LIMIT 1;
  IF new_id IS NOT NULL THEN
    UPDATE church_member_forms SET data = clean, full_name = nm WHERE id = new_id;
    RETURN new_id;
  END IF;

  SELECT id INTO mid FROM church_members WHERE cpf = cpf_d LIMIT 1;
  INSERT INTO church_member_forms(full_name, cpf, data, kind, member_id)
  VALUES (nm, cpf_d, clean, CASE WHEN mid IS NULL THEN 'nova' ELSE 'atualizacao' END, mid)
  RETURNING id INTO new_id;
  RETURN new_id;
END $$;
REVOKE ALL ON FUNCTION public.church_submit_member_form(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.church_submit_member_form(jsonb) TO anon, authenticated;

-- 4) Aprovar ficha → cria ou atualiza o membro (pelo CPF). p_data = dados conferidos pelo ADM (ou NULL = como veio).
CREATE OR REPLACE FUNCTION public.church_approve_member_form(p_form uuid, p_data jsonb DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE f church_member_forms; d jsonb; mid uuid; cpf_d text;
BEGIN
  IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF;
  SELECT * INTO f FROM church_member_forms WHERE id = p_form FOR UPDATE;
  IF f.id IS NULL THEN RAISE EXCEPTION 'Ficha não encontrada.'; END IF;
  IF f.status = 'aprovada' THEN RETURN f.member_id; END IF;
  d := coalesce(p_data, f.data);
  cpf_d := regexp_replace(coalesce(d->>'cpf', f.cpf), '\D', '', 'g');
  IF char_length(btrim(coalesce(d->>'full_name',''))) < 3 THEN RAISE EXCEPTION 'Nome inválido.'; END IF;

  SELECT id INTO mid FROM church_members WHERE cpf <> '' AND cpf = cpf_d LIMIT 1;
  IF mid IS NULL AND f.member_id IS NOT NULL AND EXISTS (SELECT 1 FROM church_members WHERE id = f.member_id) THEN mid := f.member_id; END IF;

  IF mid IS NULL THEN
    INSERT INTO church_members(full_name, cpf) VALUES (btrim(d->>'full_name'), cpf_d) RETURNING id INTO mid;
  END IF;

  UPDATE church_members SET
    full_name = btrim(d->>'full_name'), cpf = cpf_d,
    rg = coalesce(d->>'rg',''), rg_issuer = coalesce(d->>'rg_issuer',''), rg_date = public.church_date(d->>'rg_date'),
    email = lower(coalesce(d->>'email','')), sex = coalesce(d->>'sex',''), birth_date = public.church_date(d->>'birth_date'),
    blood_type = coalesce(d->>'blood_type',''),
    organ_donor = CASE WHEN d->>'organ_donor' IN ('true','false') THEN (d->>'organ_donor')::boolean ELSE NULL END,
    father_name = coalesce(d->>'father_name',''), mother_name = coalesce(d->>'mother_name',''),
    education = coalesce(d->>'education',''), profession = coalesce(d->>'profession',''),
    marital_status = coalesce(d->>'marital_status',''), wedding_date = public.church_date(d->>'wedding_date'),
    spouse_name = coalesce(d->>'spouse_name',''),
    spouse_member = CASE WHEN d->>'spouse_member' IN ('true','false') THEN (d->>'spouse_member')::boolean ELSE NULL END,
    cep = coalesce(d->>'cep',''), street = coalesce(d->>'street',''), number = coalesce(d->>'number',''),
    complement = coalesce(d->>'complement',''), neighborhood = coalesce(d->>'neighborhood',''),
    city = coalesce(d->>'city',''), uf = upper(coalesce(d->>'uf','')),
    phone = coalesce(d->>'phone',''), mobile = coalesce(d->>'mobile',''),
    baptism_date = public.church_date(d->>'baptism_date'), received_date = public.church_date(d->>'received_date'),
    origin_church = coalesce(d->>'origin_church',''), guardian_name = coalesce(d->>'guardian_name',''),
    notes = coalesce(d->>'notes',''),
    status = 'ativo', last_form_id = f.id, updated_at = now()
  WHERE id = mid;

  UPDATE church_member_forms SET status = 'aprovada', data = d, member_id = mid,
    reviewed_by = auth.uid(), reviewed_at = now() WHERE id = f.id;
  RETURN mid;
END $$;
REVOKE ALL ON FUNCTION public.church_approve_member_form(uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.church_approve_member_form(uuid, jsonb) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
