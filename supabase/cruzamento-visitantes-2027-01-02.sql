-- ============================================================
-- CRUZAMENTO DE DADOS E VISITANTES
-- Rode no Supabase (SQL Editor) depois de cuidado-2027-01-02.sql.
-- Pode rodar mais de uma vez: não apaga nada do que já foi lançado.
-- ============================================================
BEGIN;
DO $$ BEGIN IF to_regclass('public.church_care_tasks') IS NULL THEN RAISE EXCEPTION 'Rode antes o arquivo cuidado-2027-01-02.sql'; END IF; END $$;

-- ---------- Tabelas ----------
-- conjuge: a e b são casados · filho: a é pai ou mãe de b
CREATE TABLE IF NOT EXISTS public.church_family (
  a_id uuid NOT NULL REFERENCES public.church_members(id) ON DELETE CASCADE,
  b_id uuid NOT NULL REFERENCES public.church_members(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('conjuge','filho')),
  by_name text NOT NULL DEFAULT '', created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (a_id, b_id), CHECK (a_id <> b_id));
CREATE INDEX IF NOT EXISTS church_family_b ON public.church_family(b_id);
-- o que a equipe mandou esconder de uma lista (until vazio = para sempre)
CREATE TABLE IF NOT EXISTS public.church_cross_hidden (
  kind text NOT NULL, key text NOT NULL, until date, by_name text NOT NULL DEFAULT '', created_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (kind, key));
CREATE TABLE IF NOT EXISTS public.church_cross_saved (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name text NOT NULL, filters jsonb NOT NULL, by_name text NOT NULL DEFAULT '', created_at timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS public.church_visitors (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  full_name text NOT NULL, phone text NOT NULL, guardian text NOT NULL DEFAULT '',
  sex text NOT NULL DEFAULT '' CHECK (sex IN ('','masculino','feminino')),
  age_band text NOT NULL DEFAULT '' CHECK (age_band IN ('','menor','18-29','30-44','45-59','60+')),
  neighborhood text NOT NULL DEFAULT '', how text NOT NULL DEFAULT '', invited_by text NOT NULL DEFAULT '',
  wants text[] NOT NULL DEFAULT '{}', prayer text NOT NULL DEFAULT '',
  source text NOT NULL DEFAULT 'qr', consent_at timestamptz,
  assignee_id uuid REFERENCES public.church_members(id) ON DELETE SET NULL,
  next_at timestamptz, contacted_at timestamptz, returned text NOT NULL DEFAULT '',
  gvv_member_id uuid REFERENCES public.gvv_members(id) ON DELETE SET NULL, gvv_at date,
  member_id uuid REFERENCES public.church_members(id) ON DELETE SET NULL, member_at date, was_member boolean NOT NULL DEFAULT false,
  baptized_on date, archived_at timestamptz, archived_why text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS church_visitors_phone ON public.church_visitors(public.church_phone_key(phone));
CREATE INDEX IF NOT EXISTS church_visitors_at ON public.church_visitors(created_at DESC);
CREATE INDEX IF NOT EXISTS church_visitors_who ON public.church_visitors(assignee_id) WHERE next_at IS NOT NULL;
CREATE INDEX IF NOT EXISTS church_visitors_member ON public.church_visitors(member_id);
CREATE TABLE IF NOT EXISTS public.church_visits (
  visitor_id uuid NOT NULL REFERENCES public.church_visitors(id) ON DELETE CASCADE, day date NOT NULL, PRIMARY KEY (visitor_id, day));
CREATE TABLE IF NOT EXISTS public.church_visit_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), visitor_id uuid NOT NULL REFERENCES public.church_visitors(id) ON DELETE CASCADE,
  kind text NOT NULL, note text NOT NULL DEFAULT '', by_name text NOT NULL DEFAULT '', created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS church_visit_log_v ON public.church_visit_log(visitor_id, created_at DESC);
-- equipe de acolhimento: recebe os visitantes em rodízio
CREATE TABLE IF NOT EXISTS public.church_visit_team (
  member_id uuid PRIMARY KEY REFERENCES public.church_members(id) ON DELETE CASCADE, created_at timestamptz NOT NULL DEFAULT now());

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['church_family','church_cross_hidden','church_cross_saved','church_visitors','church_visits','church_visit_log','church_visit_team'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', t);
  END LOOP; END $$;

-- ============================================================
-- 1) CRUZAMENTO
-- ============================================================
CREATE OR REPLACE FUNCTION public.cruz_name(t text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = public AS $$
  SELECT btrim(regexp_replace(public.church_norm(t), '[^a-z0-9]+', ' ', 'g')) $$;
CREATE OR REPLACE FUNCTION public.cruz_staff() RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN IF NOT public.church_is_staff() THEN RAISE EXCEPTION 'Sem permissão.'; END IF; END $$;
CREATE OR REPLACE FUNCTION public.cruz_hidden(p_kind text, p_key text) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM church_cross_hidden WHERE kind = p_kind AND key = p_key AND (until IS NULL OR until >= public.church_today())) $$;

-- Uma linha por membro ativo, com tudo que o sistema sabe dele, e as listas em que ele entra
CREATE OR REPLACE FUNCTION public.cruz_people() RETURNS TABLE (id uuid, name text, mobile text, sex text, age int, hood text, hood_key text, marital text, baptism date, received date, birth date, app boolean,
  last date, n8 int, tag text, in_gvv boolean, serves boolean, leads boolean, jobs text[], scales30 int, disc text, courses uuid[], task boolean, kinds text[])
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  WITH t AS (SELECT public.church_today() d),
  pr AS MATERIALIZED (SELECT member_id, max(day) l, count(DISTINCT day) FILTER (WHERE day > t.d - 56) n8, count(DISTINCT day) FILTER (WHERE day > t.d - 30) n30, count(DISTINCT day) FILTER (WHERE day BETWEEN t.d - 100 AND t.d - 31) nb
      FROM church_presence, t WHERE day <= t.d GROUP BY member_id),
  gl AS MATERIALIZED (SELECT m.id, min(CASE WHEN m.gvv_candidate_id = c.leader_candidate_id THEN 'Lidera GVV' WHEN m.gvv_candidate_id = c.vice_candidate_id THEN 'Vice de GVV' ELSE 'Anfitrião de GVV' END) job, bool_or(m.gvv_candidate_id IN (c.leader_candidate_id, c.vice_candidate_id)) lead
      FROM church_members m JOIN gvv_connections c ON m.gvv_candidate_id IN (c.leader_candidate_id, c.vice_candidate_id, c.host_candidate_id) WHERE m.gvv_candidate_id IS NOT NULL GROUP BY m.id),
  gm AS MATERIALIZED (SELECT DISTINCT church_member_id id FROM gvv_members WHERE status = 'ativo' AND church_member_id IS NOT NULL),
  dp AS MATERIALIZED (SELECT x.member_id, array_agg(CASE WHEN x.role = 'lider' THEN 'Lidera ' ELSE '' END || d.name ORDER BY d.name) names, bool_or(x.role = 'lider') lead
      FROM church_dept_members x JOIN church_departments d ON d.id = x.dept_id AND d.active WHERE x.status = 'ativo' AND (NOT x.auto OR x.role = 'lider' OR x.func <> '') GROUP BY x.member_id), -- entrar pela idade não é servir
  ds AS MATERIALIZED (SELECT DISTINCT ON (member_id) member_id, CASE WHEN status = 'concluido' THEN 'concluido' ELSE stage END s FROM church_disciples WHERE status <> 'pedido' ORDER BY member_id, status = 'concluido', created_at DESC),
  mt AS MATERIALIZED (SELECT mentor_id, count(*) n FROM church_disciples WHERE status = 'ativo' AND mentor_id IS NOT NULL GROUP BY mentor_id),
  sc AS MATERIALIZED (SELECT s.member_id, count(*) n FROM church_scales s JOIN church_events e ON e.id = s.event_id WHERE s.status <> 'recusado' AND e.starts_at BETWEEN now() - interval '30 days' AND now() GROUP BY s.member_id),
  co AS MATERIALIZED (SELECT member_id, array_agg(course_id) ids FROM church_course_members WHERE done_at IS NOT NULL GROUP BY member_id),
  tk AS MATERIALIZED (SELECT DISTINCT member_id FROM church_care_tasks WHERE done_at IS NULL),
  md AS MATERIALIZED (SELECT member_id FROM midia_volunteers WHERE member_id IS NOT NULL AND status = 'ativo'),
  b AS (SELECT m.id, m.full_name, m.mobile, lower(left(m.sex, 1)) sx, extract(year FROM age(t.d, m.birth_date))::int a, btrim(m.neighborhood) hood, public.cruz_name(m.neighborhood) hk, m.marital_status ms, m.spouse_member sm, m.baptism_date bp, m.received_date rc, m.birth_date bd, m.user_id IS NOT NULL app,
      pr.l, coalesce(pr.n8, 0)::int n8, coalesce(pr.n30, 0) n30, coalesce(pr.nb, 0) nb,
      CASE WHEN m.manual_tag IS NOT NULL AND (m.manual_tag_until IS NULL OR m.manual_tag_until >= t.d) THEN m.manual_tag
        WHEN pr.l IS NULL THEN 'azul' WHEN t.d - pr.l <= s.green THEN 'verde' WHEN t.d - pr.l <= s.yellow THEN 'amarelo' WHEN t.d - pr.l <= s.orange THEN 'laranja' ELSE 'vermelho' END tag,
      gm.id IS NOT NULL OR gl.id IS NOT NULL g, dp.member_id IS NOT NULL OR md.member_id IS NOT NULL sv, coalesce(dp.lead, false) OR coalesce(gl.lead, false) ld,
      coalesce(dp.names, '{}') || CASE WHEN gl.id IS NOT NULL THEN ARRAY[gl.job] ELSE '{}' END || CASE WHEN mt.n > 0 THEN ARRAY['Discipula ' || mt.n] ELSE '{}' END jobs,
      coalesce(sc.n, 0)::int sc, ds.s ds, coalesce(co.ids, '{}') co, tk.member_id IS NOT NULL tk
    FROM church_members m CROSS JOIN t CROSS JOIN (SELECT * FROM church_settings WHERE id = 1) s LEFT JOIN pr ON pr.member_id = m.id LEFT JOIN gl ON gl.id = m.id LEFT JOIN gm ON gm.id = m.id LEFT JOIN dp ON dp.member_id = m.id LEFT JOIN md ON md.member_id = m.id
      LEFT JOIN ds ON ds.member_id = m.id LEFT JOIN mt ON mt.mentor_id = m.id LEFT JOIN sc ON sc.member_id = m.id LEFT JOIN co ON co.member_id = m.id LEFT JOIN tk ON tk.member_id = m.id
    WHERE m.status = 'ativo')
  SELECT b.id, b.full_name, b.mobile, b.sx, b.a, b.hood, b.hk, b.ms, b.bp, b.rc, b.bd, b.app, b.l, b.n8, b.tag, b.g, b.sv, b.ld, b.jobs, b.sc, b.ds, b.co, b.tk,
    CASE WHEN b.tk THEN '{}' ELSE array_remove(ARRAY[ -- quem já tem tarefa de cuidado aberta não aparece de novo
      CASE WHEN b.bp IS NOT NULL AND NOT b.g AND coalesce(b.a, 99) >= 12 THEN 'sem_gvv' END,
      CASE WHEN b.tag = 'verde' AND b.n8 >= 4 AND NOT b.sv AND b.a >= 16 THEN 'nao_serve' END,
      CASE WHEN b.tag = 'verde' AND b.n8 >= 4 AND NOT b.ld AND b.a >= 18 AND b.bp IS NOT NULL AND cardinality(b.co) > 0 AND coalesce(b.ds, 'concluido') IN ('concluido', 'integrado') THEN 'pode_liderar' END,
      CASE WHEN b.bp IS NULL AND b.a >= 12 AND (b.ds = 'pronto_batismo' OR (b.tag = 'verde' AND b.n8 >= 4)) THEN 'batismo' END,
      CASE WHEN b.ms ILIKE 'casad%' AND b.sm IS FALSE THEN 'conjuge_fora' END,
      CASE WHEN b.nb >= 4 AND b.n30 = 0 THEN 'sumiu' END,
      CASE WHEN cardinality(b.jobs) >= 4 OR b.sc >= 8 THEN 'carga' END,
      CASE WHEN public.church_phone_key(b.mobile) = '' OR b.bd IS NULL OR b.sx = '' OR b.hood = '' THEN 'incompleta' END], NULL) END
  FROM b
$$;

-- Parentesco sugerido pelos nomes da ficha. Junta tabelas inteiras por nome: sem laço aninhado, 5.000 fichas saem em menos de 1 segundo
CREATE OR REPLACE FUNCTION public.cruz_family_rows() RETURNS SETOF jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public SET enable_nestloop = off SET jit = off AS $$
    WITH m AS MATERIALIZED (SELECT x.id, x.full_name, x.birth_date bd, lower(left(x.sex, 1)) sx, public.cruz_name(x.full_name) nm, public.cruz_name(x.spouse_name) sp, public.cruz_name(x.father_name) fa, public.cruz_name(x.mother_name) mo, public.cruz_name(x.street || ' ' || x.number) ad, x.street <> '' AND x.number <> '' ok FROM church_members x WHERE x.status = 'ativo'),
    u AS MATERIALIZED (SELECT nm, min(id::text)::uuid id FROM m WHERE nm LIKE '% %' GROUP BY nm HAVING count(*) = 1), -- nome repetido na igreja não serve de prova
    s AS (
      SELECT least(m.id, u.id) a, greatest(m.id, u.id) b, 'conjuge' k, bool_or(x.sp = m.nm OR (m.ok AND m.ad = x.ad)) sure FROM m JOIN u ON u.nm = m.sp JOIN m x ON x.id = u.id WHERE m.id <> u.id GROUP BY 1, 2
      UNION ALL SELECT u.id, m.id, 'filho', bool_or(x.sx = z.sx AND (m.bd - x.bd) > 5000) FROM m CROSS JOIN LATERAL (VALUES (m.fa, 'm'), (m.mo, 'f')) z(nm, sx) JOIN u ON u.nm = z.nm JOIN m x ON x.id = u.id WHERE m.id <> u.id AND (m.bd IS NULL OR x.bd IS NULL OR m.bd - x.bd > 4300) GROUP BY u.id, m.id)
    SELECT jsonb_build_object('key', s.a || '|' || s.b || '|' || s.k, 'kind', s.k, 'sure', coalesce(s.sure, false), 'a', jsonb_build_object('id', a.id, 'name', a.full_name), 'b', jsonb_build_object('id', b.id, 'name', b.full_name))
      FROM s JOIN m a ON a.id = s.a JOIN m b ON b.id = s.b WHERE NOT EXISTS (SELECT 1 FROM church_family f WHERE least(f.a_id, f.b_id) = least(s.a, s.b) AND greatest(f.a_id, f.b_id) = greatest(s.a, s.b))
        AND NOT EXISTS (SELECT 1 FROM church_cross_hidden h WHERE h.kind = 'familia' AND h.key = s.a || '|' || s.b || '|' || s.k)
      ORDER BY coalesce(s.sure, false) DESC, a.full_name, b.full_name
$$;
-- Listas que comparam uma coisa com outra. Cada linha traz "key": é ela que some quando a equipe esconde
CREATE OR REPLACE FUNCTION public.cruz_rows(p_kind text) RETURNS SETOF jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE t date := public.church_today();
BEGIN
  IF p_kind = 'duplicado' THEN RETURN QUERY
    WITH m AS MATERIALIZED (SELECT x.id, x.full_name, x.cpf, x.mobile, x.birth_date bd, x.user_id, x.created_at, public.cruz_name(x.full_name) nm, public.church_first_name(x.full_name) fn, public.church_phone_key(x.mobile) ph FROM church_members x WHERE x.status = 'ativo'),
    p AS (SELECT a.id a, b.id b, 'Mesmo nome' w FROM m a JOIN m b ON a.nm = b.nm AND a.id < b.id WHERE a.bd IS NULL OR b.bd IS NULL OR a.bd = b.bd OR (a.ph <> '' AND a.ph = b.ph)
      UNION ALL SELECT a.id, b.id, 'Mesmo primeiro nome e nascimento' FROM m a JOIN m b ON a.bd = b.bd AND a.fn = b.fn AND a.id < b.id WHERE split_part(reverse(a.nm), ' ', 1) = split_part(reverse(b.nm), ' ', 1)
      UNION ALL SELECT a.id, b.id, 'Mesmo primeiro nome e celular' FROM m a JOIN m b ON a.ph = b.ph AND a.fn = b.fn AND a.id < b.id WHERE a.ph <> ''),
    q AS (SELECT a, b, string_agg(w, ' · ' ORDER BY w) w FROM (SELECT DISTINCT * FROM p) z GROUP BY a, b)
    SELECT jsonb_build_object('key', q.a || '|' || q.b, 'why', q.w, 'a', jsonb_build_object('id', a.id, 'name', a.full_name, 'mobile', a.mobile, 'birth', a.bd, 'cpf', a.cpf, 'app', a.user_id IS NOT NULL, 'at', a.created_at),
        'b', jsonb_build_object('id', b.id, 'name', b.full_name, 'mobile', b.mobile, 'birth', b.bd, 'cpf', b.cpf, 'app', b.user_id IS NOT NULL, 'at', b.created_at))
      FROM q JOIN m a ON a.id = q.a JOIN m b ON b.id = q.b WHERE NOT public.cruz_hidden(p_kind, q.a || '|' || q.b) ORDER BY a.full_name;
  ELSIF p_kind = 'gvv_sem_ficha' THEN RETURN QUERY
    SELECT jsonb_build_object('key', g.id, 'id', g.id, 'name', g.full_name, 'mobile', g.phone, 'leader', l.name, 'sug', (SELECT jsonb_build_object('id', m.id, 'name', m.full_name) FROM church_members m WHERE m.status = 'ativo'
          AND ((public.church_phone_key(g.phone) <> '' AND public.church_phone_key(m.mobile) = public.church_phone_key(g.phone)) OR public.cruz_name(m.full_name) = public.cruz_name(g.full_name)) ORDER BY public.church_first_name(m.full_name) = public.church_first_name(g.full_name) DESC LIMIT 1))
      FROM gvv_members g JOIN gvv_connections c ON c.id = g.connection_id LEFT JOIN gvv_candidates l ON l.id = c.leader_candidate_id WHERE g.status = 'ativo' AND g.kind = 'membro' AND g.church_member_id IS NULL AND NOT public.cruz_hidden(p_kind, g.id::text) ORDER BY g.full_name;
  ELSIF p_kind = 'midia_sem_ficha' THEN RETURN QUERY
    SELECT jsonb_build_object('key', v.id, 'id', v.id, 'name', v.name, 'mobile', coalesce(nullif(v.whatsapp, ''), v.phone), 'sug', (SELECT jsonb_build_object('id', m.id, 'name', m.full_name) FROM church_members m WHERE m.status = 'ativo'
          AND NOT EXISTS (SELECT 1 FROM midia_volunteers z WHERE z.member_id = m.id) AND ((public.church_phone_key(coalesce(nullif(v.whatsapp, ''), v.phone)) <> '' AND public.church_phone_key(m.mobile) = public.church_phone_key(coalesce(nullif(v.whatsapp, ''), v.phone))) OR public.cruz_name(m.full_name) = public.cruz_name(v.name))
          ORDER BY public.church_first_name(m.full_name) = public.church_first_name(v.name) DESC LIMIT 1))
      FROM midia_volunteers v WHERE v.member_id IS NULL AND v.status = 'ativo' AND NOT public.cruz_hidden(p_kind, v.id::text) ORDER BY v.name;
  ELSIF p_kind = 'telefone' THEN RETURN QUERY
    SELECT jsonb_build_object('key', g.id, 'id', g.id, 'member_id', m.id, 'name', m.full_name, 'mobile', m.mobile, 'other', g.phone, 'leader', l.name)
      FROM gvv_members g JOIN church_members m ON m.id = g.church_member_id AND m.status = 'ativo' JOIN gvv_connections c ON c.id = g.connection_id LEFT JOIN gvv_candidates l ON l.id = c.leader_candidate_id
      WHERE g.status = 'ativo' AND public.church_phone_key(g.phone) <> '' AND public.church_phone_key(m.mobile) <> '' AND public.church_phone_key(g.phone) <> public.church_phone_key(m.mobile) AND NOT public.cruz_hidden(p_kind, g.id::text) ORDER BY m.full_name;
  ELSIF p_kind = 'familia' THEN RETURN QUERY
    SELECT * FROM public.cruz_family_rows();
  ELSIF p_kind = 'casa' THEN RETURN QUERY
    WITH p AS MATERIALIZED (SELECT * FROM public.cruz_people()), f AS (SELECT a_id a, b_id b, kind k, false inv FROM church_family UNION ALL SELECT b_id, a_id, kind, true FROM church_family)
    SELECT jsonb_build_object('key', x.id, 'id', x.id, 'name', x.name, 'mobile', x.mobile, 'tag', x.tag, 'last', x.last, 'kin', jsonb_agg(jsonb_build_object('name', y.name, 'rel', CASE WHEN f.k = 'conjuge' THEN 'cônjuge' WHEN f.inv THEN 'pai ou mãe' ELSE 'filho(a)' END) ORDER BY f.k, y.name))
      FROM f JOIN p x ON x.id = f.a AND x.tag IN ('laranja', 'vermelho') AND NOT x.task JOIN p y ON y.id = f.b AND y.tag IN ('verde', 'amarelo')
      WHERE NOT public.cruz_hidden(p_kind, x.id::text) GROUP BY x.id, x.name, x.mobile, x.tag, x.last ORDER BY x.last DESC NULLS LAST, x.name;
  ELSIF p_kind = 'gvv_relatorio' THEN RETURN QUERY
    SELECT jsonb_build_object('key', c.id, 'id', c.id, 'name', coalesce(l.name, 'GVV sem líder'), 'mobile', l.phone, 'network', h.network, 'network_no', h.network_no, 'house_no', h.house_no, 'last', r.d, 'n', (SELECT count(*) FROM gvv_members g WHERE g.connection_id = c.id AND g.status = 'ativo'))
      FROM gvv_connections c LEFT JOIN gvv_candidates l ON l.id = c.leader_candidate_id LEFT JOIN gvv_candidates h ON h.id = c.host_candidate_id LEFT JOIN LATERAL (SELECT max(meeting_date) d FROM gvv_reports q WHERE q.connection_id = c.id AND q.meeting_date <= t) r ON true
      WHERE coalesce(r.d, c.start_date, (c.created_at AT TIME ZONE 'America/Sao_Paulo')::date) < t - 21 AND NOT public.cruz_hidden(p_kind, c.id::text) ORDER BY r.d NULLS FIRST, l.name;
  ELSIF p_kind = 'bairro' THEN RETURN QUERY
    WITH p AS (SELECT hood_key k, mode() WITHIN GROUP (ORDER BY hood) nm, count(*) n, count(*) FILTER (WHERE in_gvv) g FROM public.cruz_people() WHERE hood_key <> '' GROUP BY hood_key),
    h AS MATERIALIZED (SELECT public.cruz_name(x.neighborhood) hood, ' ' || public.cruz_name(x.address) || ' ' ad FROM gvv_connections c JOIN gvv_candidates x ON x.id = c.host_candidate_id),
    q AS (SELECT p.*, (SELECT count(*) FROM h WHERE h.hood = p.k OR (h.hood = '' AND h.ad LIKE '% ' || p.k || ' %')) gvvs FROM p)
    SELECT jsonb_build_object('key', k, 'name', nm, 'n', n, 'in_gvv', g, 'gvvs', gvvs) FROM q WHERE n - g >= 5 AND n - g > gvvs * 12 AND NOT public.cruz_hidden(p_kind, k) ORDER BY gvvs = 0 DESC, n - g DESC, nm;
  ELSE RETURN QUERY -- listas de pessoas
    SELECT jsonb_build_object('key', p.id, 'id', p.id, 'name', p.name, 'mobile', p.mobile, 'tag', p.tag, 'last', p.last, 'n8', p.n8, 'age', p.age, 'hood', p.hood, 'sex', p.sex, 'jobs', p.jobs, 'scales', p.scales30, 'disc', p.disc, 'birth', p.birth, 'courses', (SELECT jsonb_agg(c.title) FROM church_courses c WHERE c.id = ANY (p.courses)))
      FROM public.cruz_people() p WHERE p_kind = ANY (p.kinds) AND NOT public.cruz_hidden(p_kind, p.id::text)
      ORDER BY CASE p_kind WHEN 'batismo' THEN (p.disc IS DISTINCT FROM 'pronto_batismo')::int WHEN 'carga' THEN -cardinality(p.jobs) - p.scales30 ELSE 0 END, CASE WHEN p_kind = 'sumiu' THEN p.last END DESC NULLS LAST, p.n8 DESC, p.name;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.church_cross_board() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public SET jit = off AS $$
DECLARE c jsonb; k text; n int;
BEGIN
  PERFORM public.cruz_staff();
  -- as listas de pessoas saem todas de uma leitura só
  SELECT coalesce(jsonb_object_agg(q.k, q.n), '{}') INTO c FROM (SELECT u.k, count(*) n FROM public.cruz_people() p CROSS JOIN LATERAL unnest(p.kinds) u(k) LEFT JOIN church_cross_hidden h ON h.kind = u.k AND h.key = p.id::text AND (h.until IS NULL OR h.until >= public.church_today()) WHERE h.key IS NULL GROUP BY u.k) q;
  FOREACH k IN ARRAY ARRAY['duplicado','gvv_sem_ficha','midia_sem_ficha','telefone','familia','casa','gvv_relatorio','bairro'] LOOP
    SELECT count(*) INTO n FROM public.cruz_rows(k); c := c || jsonb_build_object(k, n);
  END LOOP;
  RETURN jsonb_build_object('counts', c, 'total', (SELECT count(*) FROM church_members WHERE status = 'ativo'), 'family', (SELECT count(*) FROM church_family),
    'hidden', (SELECT coalesce(jsonb_object_agg(q.kind, q.n), '{}') FROM (SELECT kind, count(*) n FROM church_cross_hidden WHERE until IS NULL OR until >= public.church_today() GROUP BY kind) q));
END $$;
CREATE OR REPLACE FUNCTION public.church_cross_list(p_kind text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public SET jit = off AS $$
BEGIN PERFORM public.cruz_staff();
  RETURN (WITH r AS (SELECT x, row_number() OVER () i FROM public.cruz_rows(p_kind) x) SELECT jsonb_build_object('n', (SELECT count(*) FROM r), 'rows', coalesce((SELECT jsonb_agg(x ORDER BY i) FROM r WHERE i <= 100), '[]'))); END $$;
-- Pares errados somem para sempre; pessoas e GVVs voltam depois de 90 dias
CREATE OR REPLACE FUNCTION public.church_cross_hide(p_kind text, p_key text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN PERFORM public.cruz_staff();
  INSERT INTO church_cross_hidden(kind, key, until, by_name) VALUES (left(p_kind, 40), left(p_key, 120), CASE WHEN p_kind IN ('duplicado','familia','telefone') THEN NULL ELSE public.church_today() + 90 END, public.church_who())
    ON CONFLICT (kind, key) DO UPDATE SET until = excluded.until, by_name = excluded.by_name, created_at = now(); END $$;
CREATE OR REPLACE FUNCTION public.church_cross_unhide(p_kind text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$ BEGIN PERFORM public.cruz_staff(); DELETE FROM church_cross_hidden WHERE kind = p_kind; END $$;

-- Junta duas fichas da mesma pessoa. A que sai vira inativa; o histórico passa para a que fica.
CREATE OR REPLACE FUNCTION public.church_cross_merge(p_keep uuid, p_drop uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE k church_members; d church_members; r record; c record; g uuid;
BEGIN
  PERFORM public.cruz_staff();
  SELECT * INTO k FROM church_members WHERE id = p_keep AND status = 'ativo' FOR UPDATE; SELECT * INTO d FROM church_members WHERE id = p_drop AND status = 'ativo' FOR UPDATE;
  IF k.id IS NULL OR d.id IS NULL OR k.id = d.id THEN RAISE EXCEPTION 'Uma das fichas não está mais ativa. Atualize a tela.'; END IF;
  IF d.user_id IS NOT NULL AND k.user_id IS NULL THEN RAISE EXCEPTION 'A ficha que já usa o app precisa ser a que fica.'; END IF;
  IF k.cpf = '' AND d.cpf <> '' THEN RAISE EXCEPTION 'A ficha com CPF precisa ser a que fica.'; END IF;
  FOR r IN SELECT x.conrelid::regclass::text t, a.attname col FROM pg_constraint x JOIN pg_attribute a ON a.attrelid = x.conrelid AND a.attnum = x.conkey[1]
      WHERE x.contype = 'f' AND x.confrelid = 'public.church_members'::regclass AND cardinality(x.conkey) = 1 AND x.conrelid::regclass::text !~ 'church_app_codes$' LOOP
    FOR c IN EXECUTE format('SELECT ctid FROM %s WHERE %I = $1', r.t, r.col) USING p_drop LOOP
      BEGIN EXECUTE format('UPDATE %s SET %I = $1 WHERE ctid = $2', r.t, r.col) USING p_keep, c.ctid;
      EXCEPTION WHEN unique_violation OR check_violation THEN NULL; END; -- a que fica já tem essa linha
    END LOOP;
  END LOOP;
  UPDATE church_family f SET a_id = f.b_id, b_id = f.a_id WHERE f.kind = 'conjuge' AND f.a_id > f.b_id AND NOT EXISTS (SELECT 1 FROM church_family z WHERE z.a_id = f.b_id AND z.b_id = f.a_id);
  -- ficou em dois GVVs? vale o mais recente
  SELECT id INTO g FROM gvv_members WHERE church_member_id = p_keep AND status = 'ativo' ORDER BY joined_at DESC NULLS LAST, created_at DESC LIMIT 1;
  UPDATE gvv_members SET status = 'inativo' WHERE church_member_id = p_keep AND status = 'ativo' AND id <> g;
  UPDATE church_members SET status = 'inativo', gvv_candidate_id = NULL, notes = btrim(notes || E'\n' || 'Ficha repetida: juntada com a outra de ' || k.full_name || ' em ' || to_char(public.church_today(), 'DD/MM/YYYY') || ' por ' || public.church_who() || '.') WHERE id = p_drop;
  UPDATE church_members SET mobile = coalesce(nullif(mobile, ''), d.mobile), phone = coalesce(nullif(phone, ''), d.phone), email = coalesce(nullif(email, ''), d.email), sex = coalesce(nullif(sex, ''), d.sex), birth_date = coalesce(birth_date, d.birth_date), baptism_date = coalesce(baptism_date, d.baptism_date),
      received_date = coalesce(received_date, d.received_date), father_name = coalesce(nullif(father_name, ''), d.father_name), mother_name = coalesce(nullif(mother_name, ''), d.mother_name), marital_status = coalesce(nullif(marital_status, ''), d.marital_status), spouse_name = coalesce(nullif(spouse_name, ''), d.spouse_name), spouse_member = coalesce(spouse_member, d.spouse_member),
      cep = CASE WHEN street = '' THEN d.cep ELSE cep END, number = CASE WHEN street = '' THEN d.number ELSE number END, complement = CASE WHEN street = '' THEN d.complement ELSE complement END, neighborhood = CASE WHEN street = '' OR neighborhood = '' THEN coalesce(nullif(d.neighborhood, ''), neighborhood) ELSE neighborhood END,
      city = CASE WHEN street = '' THEN coalesce(nullif(d.city, ''), city) ELSE city END, uf = CASE WHEN street = '' THEN coalesce(nullif(d.uf, ''), uf) ELSE uf END, street = coalesce(nullif(street, ''), d.street), gvv_candidate_id = coalesce(gvv_candidate_id, d.gvv_candidate_id), updated_at = now() WHERE id = p_keep;
END $$;
-- Liga quem está no GVV ou na mídia à ficha certa
CREATE OR REPLACE FUNCTION public.church_cross_link(p_kind text, p_id uuid, p_member uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE g gvv_members;
BEGIN PERFORM public.cruz_staff(); PERFORM public.cuid_active(p_member);
  IF p_kind = 'gvv_sem_ficha' THEN
    SELECT * INTO g FROM gvv_members WHERE id = p_id AND church_member_id IS NULL; IF g.id IS NULL THEN RAISE EXCEPTION 'Esta pessoa já foi ligada. Atualize a tela.'; END IF;
    IF EXISTS (SELECT 1 FROM gvv_members WHERE church_member_id = p_member AND status = 'ativo') THEN RAISE EXCEPTION 'Esse membro já está em um GVV. Confira no cartão dele.'; END IF;
    UPDATE gvv_members SET church_member_id = p_member WHERE id = p_id;
  ELSIF p_kind = 'midia_sem_ficha' THEN
    IF EXISTS (SELECT 1 FROM midia_volunteers WHERE member_id = p_member) THEN RAISE EXCEPTION 'Esse membro já está ligado a outra pessoa da mídia.'; END IF;
    UPDATE midia_volunteers SET member_id = p_member WHERE id = p_id AND member_id IS NULL; IF NOT FOUND THEN RAISE EXCEPTION 'Esta pessoa já foi ligada. Atualize a tela.'; END IF;
  ELSE RAISE EXCEPTION 'Lista inválida.'; END IF; END $$;
-- Telefone diferente: escolhe qual vale ('ficha' ou 'gvv')
CREATE OR REPLACE FUNCTION public.church_cross_phone(p_id uuid, p_use text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN PERFORM public.cruz_staff();
  IF p_use = 'ficha' THEN UPDATE gvv_members g SET phone = m.mobile FROM church_members m WHERE g.id = p_id AND m.id = g.church_member_id;
  ELSIF p_use = 'gvv' THEN UPDATE church_members m SET mobile = g.phone, updated_at = now() FROM gvv_members g WHERE g.id = p_id AND m.id = g.church_member_id;
  ELSE RAISE EXCEPTION 'Escolha um dos telefones.'; END IF; END $$;

-- Família
CREATE OR REPLACE FUNCTION public.church_family_set(p_a uuid, p_b uuid, p_kind text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN PERFORM public.cruz_staff();
  IF p_a = p_b THEN RAISE EXCEPTION 'Escolha outra pessoa.'; END IF;
  IF p_kind IS NULL OR p_kind = '' THEN DELETE FROM church_family WHERE (a_id, b_id) IN ((p_a, p_b), (p_b, p_a)); RETURN; END IF;
  PERFORM public.cuid_active(p_a); PERFORM public.cuid_active(p_b);
  DELETE FROM church_family WHERE (a_id, b_id) IN ((p_a, p_b), (p_b, p_a));
  INSERT INTO church_family(a_id, b_id, kind, by_name) VALUES (CASE WHEN p_kind = 'conjuge' THEN least(p_a, p_b) ELSE p_a END, CASE WHEN p_kind = 'conjuge' THEN greatest(p_a, p_b) ELSE p_b END, p_kind, public.church_who()); END $$;
CREATE OR REPLACE FUNCTION public.church_family_sure() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE n int;
BEGIN PERFORM public.cruz_staff();
  INSERT INTO church_family(a_id, b_id, kind, by_name) SELECT (x->'a'->>'id')::uuid, (x->'b'->>'id')::uuid, x->>'kind', public.church_who() FROM public.cruz_rows('familia') x WHERE (x->>'sure')::boolean ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT; RETURN n; END $$;
CREATE OR REPLACE FUNCTION public.church_family_of(p_member uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE t date := public.church_today();
BEGIN PERFORM public.cruz_staff();
  RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.full_name, 'rel', q.rel, 'thumb', f.thumb, 'last', (SELECT max(day) FROM church_presence p WHERE p.member_id = m.id AND p.day <= t)) ORDER BY q.o, m.birth_date), '[]')
    FROM (SELECT CASE WHEN a_id = p_member THEN b_id ELSE a_id END o_id, CASE WHEN kind = 'conjuge' THEN 'cônjuge' WHEN a_id = p_member THEN 'filho(a)' ELSE 'pai ou mãe' END rel, CASE WHEN kind = 'conjuge' THEN 0 WHEN a_id = p_member THEN 2 ELSE 1 END o FROM church_family WHERE p_member IN (a_id, b_id)) q
    JOIN church_members m ON m.id = q.o_id AND m.status = 'ativo' LEFT JOIN church_photos f ON f.member_id = m.id); END $$;

-- Busca livre: cruza quantos filtros quiser
CREATE OR REPLACE FUNCTION public.church_cross_options() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN PERFORM public.cruz_staff();
  RETURN jsonb_build_object('hoods', (SELECT coalesce(jsonb_agg(jsonb_build_object('k', k, 'name', nm, 'n', n) ORDER BY nm), '[]') FROM (SELECT public.cruz_name(neighborhood) k, mode() WITHIN GROUP (ORDER BY btrim(neighborhood)) nm, count(*) n FROM church_members WHERE status = 'ativo' AND btrim(neighborhood) <> '' GROUP BY 1) q),
    'depts', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name) ORDER BY name), '[]') FROM church_departments WHERE active),
    'courses', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', title) ORDER BY title), '[]') FROM church_courses),
    'saved', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'filters', filters) ORDER BY name), '[]') FROM church_cross_saved)); END $$;
CREATE OR REPLACE FUNCTION public.church_cross_search(p jsonb, p_all boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public SET jit = off AS $$
DECLARE
  sx text := coalesce(p->>'sex', ''); mi int := nullif(p->>'min', '')::int; ma int := nullif(p->>'max', '')::int; hd text := coalesce(p->>'hood', ''); ms text := coalesce(p->>'marital', ''); bp text := coalesce(p->>'baptized', ''); gv text := coalesce(p->>'gvv', ''); sv text := coalesce(p->>'serves', '');
  dp uuid := nullif(p->>'dept', '')::uuid; ds text := coalesce(p->>'disc', ''); co uuid := nullif(p->>'course', '')::uuid; cn text := coalesce(p->>'course_not', ''); tg text := coalesce(p->>'tag', ''); ap text := coalesce(p->>'app', ''); mo int := nullif(p->>'month', '')::int; kd text := coalesce(p->>'kids', ''); nw int := nullif(p->>'new', '')::int; t date := public.church_today();
BEGIN PERFORM public.cruz_staff();
  RETURN (WITH q AS MATERIALIZED (SELECT x.* FROM public.cruz_people() x WHERE (sx = '' OR x.sex = sx) AND (mi IS NULL OR x.age >= mi) AND (ma IS NULL OR x.age <= ma) AND (hd = '' OR x.hood_key = hd) AND (ms = '' OR public.church_norm(x.marital) LIKE ms || '%')
      AND (bp = '' OR (x.baptism IS NOT NULL) = (bp = 'sim')) AND (gv = '' OR x.in_gvv = (gv = 'sim')) AND (sv = '' OR x.serves = (sv = 'sim')) AND (dp IS NULL OR EXISTS (SELECT 1 FROM church_dept_members z WHERE z.dept_id = dp AND z.member_id = x.id AND z.status = 'ativo'))
      AND (ds = '' OR (x.disc IS NOT NULL) = (ds = 'sim')) AND (co IS NULL OR (co = ANY (x.courses)) = (cn <> 'sim')) AND (tg = '' OR x.tag = tg) AND (ap = '' OR x.app = (ap = 'sim')) AND (mo IS NULL OR extract(month FROM x.birth) = mo)
      AND (kd = '' OR EXISTS (SELECT 1 FROM church_family f WHERE f.a_id = x.id AND f.kind = 'filho') = (kd = 'sim')) AND (nw IS NULL OR x.received > t - nw))
    SELECT jsonb_build_object('n', (SELECT count(*) FROM q), 'phones', (SELECT count(*) FROM q WHERE public.church_phone_key(mobile) <> ''), 'rows', coalesce((SELECT jsonb_agg(jsonb_build_object('id', id, 'name', name, 'mobile', mobile, 'age', age, 'hood', hood, 'tag', tag, 'last', last, 'birth', birth, 'baptism', baptism, 'gvv', in_gvv, 'jobs', jobs) ORDER BY name)
      FROM (SELECT * FROM q ORDER BY name LIMIT CASE WHEN p_all THEN 10000 ELSE 200 END) z), '[]'))); END $$;
CREATE OR REPLACE FUNCTION public.church_cross_save(p_name text, p_filters jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN PERFORM public.cruz_staff(); IF btrim(coalesce(p_name, '')) = '' THEN RAISE EXCEPTION 'Dê um nome para a busca.'; END IF;
  INSERT INTO church_cross_saved(name, filters, by_name) VALUES (left(btrim(p_name), 80), p_filters, public.church_who()); END $$;
CREATE OR REPLACE FUNCTION public.church_cross_unsave(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$ BEGIN PERFORM public.cruz_staff(); DELETE FROM church_cross_saved WHERE id = p_id; END $$;

-- GVVs para escolher: primeiro os do mesmo bairro
CREATE OR REPLACE FUNCTION public.church_gvv_options(p_hood text DEFAULT '') RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE k text := public.cruz_name(p_hood);
BEGIN PERFORM public.cruz_staff();
  RETURN (SELECT coalesce(jsonb_agg(j ORDER BY near DESC, full_, nm), '[]') FROM (SELECT near, cap > 0 AND n >= cap full_, nm, jsonb_build_object('id', id, 'network', network, 'network_no', network_no, 'leader', nm, 'leader_phone', phone, 'day', meeting_day, 'time', meeting_time, 'place', place, 'n', n, 'capacity', cap, 'near', near) j FROM (
    SELECT c.id, h.network, h.network_no, coalesce(l.name, '') nm, coalesce(l.phone, '') phone, c.meeting_day, c.meeting_time, coalesce(nullif(h.neighborhood, ''), h.address, '') place, (SELECT count(*) FROM gvv_members g WHERE g.connection_id = c.id AND g.status = 'ativo') n, coalesce(h.capacity, 0) cap,
      k <> '' AND (public.cruz_name(h.neighborhood) = k OR ' ' || public.cruz_name(h.address) || ' ' LIKE '% ' || k || ' %') near
      FROM gvv_connections c LEFT JOIN gvv_candidates h ON h.id = c.host_candidate_id LEFT JOIN gvv_candidates l ON l.id = c.leader_candidate_id) x) y); END $$;

-- ============================================================
-- 2) VISITANTES
-- ============================================================
-- Quem acolhe o próximo: mesmo sexo primeiro, depois quem está com menos gente
CREATE OR REPLACE FUNCTION public.cruz_welcomer(p_sex text, p_phone text) RETURNS uuid LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = public AS $$
  SELECT m.id FROM church_visit_team x JOIN church_members m ON m.id = x.member_id AND m.status = 'ativo' WHERE public.church_phone_key(m.mobile) = '' OR public.church_phone_key(m.mobile) <> public.church_phone_key(p_phone)
    ORDER BY (p_sex <> '' AND lower(left(m.sex, 1)) = left(p_sex, 1)) DESC, (SELECT count(*) FROM church_visitors v WHERE v.assignee_id = m.id AND v.created_at > now() - interval '60 days'), random() LIMIT 1 $$;
CREATE OR REPLACE FUNCTION public.cruz_visit_put(p jsonb, p_source text, p_day date) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v church_visitors; i uuid; m uuid; nm text := left(btrim(regexp_replace(coalesce(p->>'name', ''), '\s+', ' ', 'g')), 120); ph text := regexp_replace(coalesce(p->>'phone', ''), '\D', '', 'g'); sx text := coalesce(p->>'sex', ''); ag text := coalesce(p->>'age', ''); gd text := left(btrim(coalesce(p->>'guardian', '')), 120); w text[]; pr text := left(btrim(coalesce(p->>'prayer', '')), 600); new_day boolean;
BEGIN
  IF length(ph) IN (12, 13) AND left(ph, 2) = '55' THEN ph := substr(ph, 3); END IF;
  IF length(nm) < 3 THEN RAISE EXCEPTION 'Escreva seu nome.'; END IF;
  IF length(ph) NOT IN (10, 11) THEN RAISE EXCEPTION 'Confira o WhatsApp: DDD e número.'; END IF;
  IF sx NOT IN ('', 'masculino', 'feminino') OR ag NOT IN ('', 'menor', '18-29', '30-44', '45-59', '60+') THEN RAISE EXCEPTION 'Confira os dados e tente de novo.'; END IF;
  IF ag = 'menor' AND length(gd) < 3 THEN RAISE EXCEPTION 'Para menor de 18 anos, escreva o nome do responsável.'; END IF;
  SELECT coalesce(array_agg(DISTINCT x), '{}') INTO w FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(p->'wants') = 'array' THEN p->'wants' ELSE '[]' END) x WHERE x IN ('gvv', 'oracao', 'batismo', 'visita', 'jesus');
  PERFORM pg_advisory_xact_lock(hashtext('visita' || right(ph, 8))); -- dois toques no botão não criam duas pessoas
  SELECT * INTO v FROM church_visitors x WHERE public.church_phone_key(x.phone) = public.church_phone_key(ph) AND public.church_first_name(x.full_name) = public.church_first_name(nm) ORDER BY x.created_at LIMIT 1;
  IF v.id IS NOT NULL THEN
    INSERT INTO church_visits(visitor_id, day) VALUES (v.id, p_day) ON CONFLICT DO NOTHING; new_day := FOUND;
    UPDATE church_visitors SET wants = (SELECT coalesce(array_agg(DISTINCT x), '{}') FROM unnest(wants || w) x), prayer = CASE WHEN pr = '' OR position(pr IN prayer) > 0 THEN prayer ELSE left(btrim(prayer || E'\n' || pr), 1500) END,
      archived_at = CASE WHEN new_day THEN NULL ELSE archived_at END, next_at = CASE WHEN new_day AND member_id IS NULL THEN least(coalesce(next_at, now() + interval '48 hours'), now() + interval '48 hours') ELSE next_at END WHERE id = v.id;
    RETURN v.id;
  END IF;
  SELECT x.id INTO m FROM church_members x WHERE x.status = 'ativo' AND public.church_phone_key(x.mobile) = public.church_phone_key(ph) AND public.church_first_name(x.full_name) = public.church_first_name(nm) LIMIT 1;
  INSERT INTO church_visitors(full_name, phone, guardian, sex, age_band, neighborhood, how, invited_by, wants, prayer, source, consent_at, member_id, was_member, assignee_id, next_at)
    VALUES (nm, ph, CASE WHEN ag = 'menor' THEN gd ELSE '' END, sx, ag, left(btrim(coalesce(p->>'neighborhood', '')), 80), left(btrim(coalesce(p->>'how', '')), 40), left(btrim(coalesce(p->>'invited_by', '')), 120), w, pr, p_source, CASE WHEN p_source = 'qr' THEN now() END,
      m, m IS NOT NULL, CASE WHEN m IS NULL THEN public.cruz_welcomer(sx, ph) END, CASE WHEN m IS NULL THEN now() + interval '48 hours' END) RETURNING id INTO i;
  INSERT INTO church_visits(visitor_id, day) VALUES (i, p_day);
  RETURN i;
END $$;
-- Ficha do visitante (pública). Não conta para quem envia se a pessoa já é conhecida.
CREATE OR REPLACE FUNCTION public.visita_enviar(p jsonb) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF length(p::text) > 4000 THEN RAISE EXCEPTION 'Texto grande demais.'; END IF;
  IF coalesce(p->>'site', '') <> '' THEN RETURN true; END IF; -- campo escondido: só robô preenche
  IF (p->>'consent') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Marque que podemos falar com você.'; END IF;
  IF (SELECT count(*) FROM church_visitors WHERE created_at > now() - interval '1 minute') >= 300 THEN RAISE EXCEPTION 'Muita gente enviando agora. Espere um minuto.'; END IF;
  PERFORM public.cruz_visit_put(p, 'qr', public.church_today()); RETURN true;
END $$;

-- Virou membro? Quando a ficha é aprovada com o mesmo celular e primeiro nome, o visitante é ligado sozinho
CREATE OR REPLACE FUNCTION public.cruz_visitor_member() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NEW.status = 'ativo' AND public.church_phone_key(NEW.mobile) <> '' THEN
    UPDATE church_visitors SET member_id = NEW.id, member_at = public.church_today(), next_at = NULL WHERE member_id IS NULL AND public.church_phone_key(phone) = public.church_phone_key(NEW.mobile) AND public.church_first_name(full_name) = public.church_first_name(NEW.full_name);
  END IF; RETURN NULL; END $$;
DROP TRIGGER IF EXISTS cruz_visitor_member ON public.church_members;
CREATE TRIGGER cruz_visitor_member AFTER INSERT OR UPDATE OF mobile, full_name, status ON public.church_members FOR EACH ROW EXECUTE FUNCTION public.cruz_visitor_member();

CREATE OR REPLACE FUNCTION public.cruz_visit_can(p_visitor uuid) RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN IF NOT EXISTS (SELECT 1 FROM church_visitors WHERE id = p_visitor AND (public.church_is_staff() OR (assignee_id = public.church_me() AND next_at IS NOT NULL))) THEN RAISE EXCEPTION 'Visitante não encontrado ou já passado para outra pessoa.'; END IF; END $$;
CREATE OR REPLACE FUNCTION public.cruz_visit_json(v church_visitors) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT jsonb_build_object('id', v.id, 'name', v.full_name, 'mobile', v.phone, 'guardian', v.guardian, 'sex', v.sex, 'age', v.age_band, 'hood', v.neighborhood, 'how', v.how, 'invited_by', v.invited_by, 'wants', v.wants, 'prayer', v.prayer, 'source', v.source,
    'next_at', v.next_at, 'contacted_at', v.contacted_at, 'returned', v.returned, 'archived_at', v.archived_at, 'archived_why', v.archived_why, 'was_member', v.was_member, 'member_id', v.member_id, 'assignee_id', a.id, 'assignee', a.full_name, 'assignee_mobile', a.mobile, 'assignee_app', a.user_id IS NOT NULL,
    'first', q.f, 'last', q.l, 'n', q.n, 'stage', CASE WHEN v.member_id IS NOT NULL THEN 'membro' WHEN b.d IS NOT NULL THEN 'batismo' WHEN v.gvv_member_id IS NOT NULL THEN 'gvv' WHEN q.n > 1 THEN 'voltou' ELSE 'visitou' END, 'baptized', b.d, 'gvv', v.gvv_member_id IS NOT NULL,
    'note', (SELECT l.note FROM church_visit_log l WHERE l.visitor_id = v.id AND l.note <> '' ORDER BY l.created_at DESC LIMIT 1))
  FROM (SELECT min(day) f, max(day) l, count(*) n FROM church_visits WHERE visitor_id = v.id) q LEFT JOIN church_members a ON a.id = v.assignee_id AND a.status = 'ativo' LEFT JOIN church_members m ON m.id = v.member_id
    CROSS JOIN LATERAL (SELECT coalesce(v.baptized_on, CASE WHEN m.baptism_date >= q.f THEN m.baptism_date END) d) b $$;

CREATE OR REPLACE FUNCTION public.church_visit_board(p_days int DEFAULT 90) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public SET jit = off AS $$
DECLARE t date := public.church_today(); d0 date := public.church_today() - least(greatest(p_days, 1), 3650);
BEGIN PERFORM public.cruz_staff();
  RETURN (WITH v AS MATERIALIZED (SELECT x.*, public.cruz_visit_json(x) j FROM church_visitors x), p AS MATERIALIZED (SELECT * FROM v WHERE (j->>'first')::date > d0 AND NOT was_member)
    SELECT jsonb_build_object('days', p_days,
      'funnel', (SELECT jsonb_build_object('visitou', count(*), 'voltou', count(*) FILTER (WHERE (j->>'n')::int > 1 OR gvv_at IS NOT NULL OR member_id IS NOT NULL), 'gvv', count(*) FILTER (WHERE gvv_at IS NOT NULL), 'batismo', count(*) FILTER (WHERE j->>'baptized' IS NOT NULL), 'membro', count(*) FILTER (WHERE member_id IS NOT NULL),
          'due', count(*) FILTER (WHERE created_at < now() - interval '48 hours' OR contacted_at IS NOT NULL), 'in48', count(*) FILTER (WHERE contacted_at <= created_at + interval '48 hours')) FROM p),
      'how', (SELECT coalesce(jsonb_object_agg(h, n), '{}') FROM (SELECT how h, count(*) n FROM p WHERE how <> '' GROUP BY how) q),
      'people', (SELECT coalesce(jsonb_agg(j ORDER BY created_at DESC), '[]') FROM (SELECT * FROM v WHERE NOT was_member AND ((j->>'first')::date > d0 OR next_at IS NOT NULL OR (j->>'last')::date > d0) ORDER BY next_at IS NULL, created_at DESC LIMIT 1500) q),
      'team', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.full_name, 'app', m.user_id IS NOT NULL, 'open', (SELECT count(*) FROM church_visitors z WHERE z.assignee_id = m.id AND z.next_at IS NOT NULL)) ORDER BY m.full_name), '[]') FROM church_visit_team x JOIN church_members m ON m.id = x.member_id AND m.status = 'ativo'))); END $$;
CREATE OR REPLACE FUNCTION public.church_visit_page(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v church_visitors;
BEGIN PERFORM public.cruz_visit_can(p_id); SELECT * INTO v FROM church_visitors WHERE id = p_id;
  RETURN public.cruz_visit_json(v) || jsonb_build_object('staff', public.church_is_staff(), 'visits', (SELECT jsonb_agg(day ORDER BY day DESC) FROM church_visits WHERE visitor_id = p_id),
    'log', (SELECT coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'note', note, 'by', by_name, 'at', created_at) ORDER BY created_at DESC), '[]') FROM church_visit_log WHERE visitor_id = p_id),
    'gvv_info', (SELECT jsonb_build_object('network', h.network, 'network_no', h.network_no, 'leader', l.name, 'leader_phone', l.phone, 'day', c.meeting_day, 'time', c.meeting_time) FROM gvv_members g JOIN gvv_connections c ON c.id = g.connection_id LEFT JOIN gvv_candidates h ON h.id = c.host_candidate_id LEFT JOIN gvv_candidates l ON l.id = c.leader_candidate_id WHERE g.id = v.gvv_member_id)); END $$;
CREATE OR REPLACE FUNCTION public.church_visit_add(p jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE d date := coalesce(nullif(p->>'day', '')::date, public.church_today());
BEGIN PERFORM public.cruz_staff(); IF d > public.church_today() OR d < public.church_today() - 365 THEN RAISE EXCEPTION 'Confira o dia da visita.'; END IF; RETURN public.cruz_visit_put(p, 'equipe', d); END $$;
-- Falou com a pessoa: registra e marca quando falar de novo (0 = não precisa mais)
CREATE OR REPLACE FUNCTION public.church_visit_contact(p_id uuid, p_kind text, p_note text, p_next int) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN PERFORM public.cruz_visit_can(p_id);
  IF p_kind NOT IN ('mensagem', 'ligacao', 'visita', 'outro') THEN RAISE EXCEPTION 'Escolha o tipo de contato.'; END IF;
  INSERT INTO church_visit_log(visitor_id, kind, note, by_name) VALUES (p_id, p_kind, left(btrim(coalesce(p_note, '')), 1000), public.church_who());
  UPDATE church_visitors SET contacted_at = coalesce(contacted_at, now()), returned = '', next_at = CASE WHEN coalesce(p_next, 0) > 0 THEN now() + make_interval(days => least(p_next, 90)) END WHERE id = p_id; END $$;
CREATE OR REPLACE FUNCTION public.church_visit_assign(p_id uuid, p_member uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN PERFORM public.cruz_staff(); PERFORM public.cuid_active(p_member);
  UPDATE church_visitors SET assignee_id = p_member, returned = '', next_at = CASE WHEN next_at IS NULL OR next_at < now() THEN now() + interval '48 hours' ELSE next_at END WHERE id = p_id AND archived_at IS NULL; IF NOT FOUND THEN RAISE EXCEPTION 'Visitante não encontrado.'; END IF;
  RETURN (SELECT public.cruz_visit_json(v) FROM church_visitors v WHERE v.id = p_id); END $$;
CREATE OR REPLACE FUNCTION public.church_app_visit_back(p_id uuid, p_why text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN UPDATE church_visitors SET assignee_id = NULL, returned = left(public.church_who() || ' devolveu' || CASE WHEN btrim(coalesce(p_why, '')) <> '' THEN ': ' || btrim(p_why) ELSE '' END, 300) WHERE id = p_id AND assignee_id = public.church_me() AND next_at IS NOT NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Visitante não encontrado.'; END IF; END $$;
CREATE OR REPLACE FUNCTION public.church_visit_day(p_id uuid, p_day date, p_on boolean DEFAULT true) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN PERFORM public.cruz_staff(); IF p_day IS NULL OR p_day > public.church_today() THEN RAISE EXCEPTION 'Escolha um dia até hoje.'; END IF;
  IF p_on THEN INSERT INTO church_visits(visitor_id, day) VALUES (p_id, p_day) ON CONFLICT DO NOTHING;
  ELSE IF (SELECT count(*) FROM church_visits WHERE visitor_id = p_id) < 2 THEN RAISE EXCEPTION 'É a única visita. Para tirar a pessoa, use Arquivar ou Apagar.'; END IF; DELETE FROM church_visits WHERE visitor_id = p_id AND day = p_day; END IF; END $$;
CREATE OR REPLACE FUNCTION public.church_visit_gvv(p_id uuid, p_conn uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v church_visitors; g uuid;
BEGIN PERFORM public.cruz_staff(); SELECT * INTO v FROM church_visitors WHERE id = p_id; IF v.id IS NULL THEN RAISE EXCEPTION 'Visitante não encontrado.'; END IF;
  IF NOT EXISTS (SELECT 1 FROM gvv_connections WHERE id = p_conn) THEN RAISE EXCEPTION 'GVV não encontrado.'; END IF;
  UPDATE gvv_members SET status = 'inativo' WHERE id = v.gvv_member_id AND connection_id <> p_conn;
  SELECT id INTO g FROM gvv_members WHERE connection_id = p_conn AND (id = v.gvv_member_id OR (public.church_first_name(full_name) = public.church_first_name(v.full_name) AND public.church_phone_key(phone) = public.church_phone_key(v.phone))) LIMIT 1;
  IF g IS NULL THEN INSERT INTO gvv_members(connection_id, full_name, phone, sex, kind, church_member_id) VALUES (p_conn, v.full_name, v.phone, v.sex, 'frequentante', v.member_id) RETURNING id INTO g; ELSE UPDATE gvv_members SET status = 'ativo' WHERE id = g; END IF;
  UPDATE church_visitors SET gvv_member_id = g, gvv_at = coalesce(gvv_at, public.church_today()) WHERE id = p_id;
  INSERT INTO church_visit_log(visitor_id, kind, note, by_name) SELECT p_id, 'gvv', 'Encaminhado para o GVV de ' || coalesce(l.name, 'líder a definir'), public.church_who() FROM gvv_connections c LEFT JOIN gvv_candidates l ON l.id = c.leader_candidate_id WHERE c.id = p_conn; END $$;
CREATE OR REPLACE FUNCTION public.church_visit_member(p_id uuid, p_member uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN PERFORM public.cruz_staff(); PERFORM public.cuid_active(p_member); UPDATE church_visitors SET member_id = p_member, member_at = public.church_today(), next_at = NULL, archived_at = NULL WHERE id = p_id; IF NOT FOUND THEN RAISE EXCEPTION 'Visitante não encontrado.'; END IF;
  UPDATE gvv_members g SET church_member_id = p_member FROM church_visitors v WHERE v.id = p_id AND g.id = v.gvv_member_id AND g.church_member_id IS NULL; END $$;
CREATE OR REPLACE FUNCTION public.church_visit_baptized(p_id uuid, p_day date) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN PERFORM public.cruz_staff(); IF p_day > public.church_today() THEN RAISE EXCEPTION 'Este dia ainda não chegou.'; END IF; UPDATE church_visitors SET baptized_on = p_day WHERE id = p_id; END $$;
CREATE OR REPLACE FUNCTION public.church_visit_archive(p_id uuid, p_why text, p_on boolean DEFAULT true) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN PERFORM public.cruz_staff(); UPDATE church_visitors SET archived_at = CASE WHEN p_on THEN now() END, archived_why = CASE WHEN p_on THEN left(btrim(coalesce(p_why, '')), 200) ELSE '' END, next_at = CASE WHEN p_on THEN NULL ELSE now() + interval '48 hours' END WHERE id = p_id; END $$;
CREATE OR REPLACE FUNCTION public.church_visit_delete(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$ BEGIN PERFORM public.cruz_staff(); DELETE FROM church_visitors WHERE id = p_id; END $$;
CREATE OR REPLACE FUNCTION public.church_visit_team_set(p_member uuid, p_on boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN PERFORM public.cruz_staff(); IF p_on THEN PERFORM public.cuid_active(p_member); INSERT INTO church_visit_team(member_id) VALUES (p_member) ON CONFLICT DO NOTHING; ELSE DELETE FROM church_visit_team WHERE member_id = p_member; END IF; END $$;
-- Aba Crescer do app, agora com os visitantes de quem acolhe
CREATE OR REPLACE FUNCTION public.church_app_crescer() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN RETURN public.church_app_grow() || jsonb_build_object('visitors', (SELECT coalesce(jsonb_agg(public.cruz_visit_json(v) ORDER BY v.next_at), '[]') FROM church_visitors v WHERE v.assignee_id = public.church_me() AND v.next_at IS NOT NULL AND v.archived_at IS NULL)); END $$;

-- ---------- Permissões ----------
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT p.oid::regprocedure AS f, p.proname AS n FROM pg_proc p JOIN pg_namespace s ON s.oid = p.pronamespace WHERE s.nspname = 'public'
      AND (p.proname LIKE 'cruz\_%' OR p.proname LIKE 'church\_cross\_%' OR p.proname LIKE 'church\_visit\_%' OR p.proname LIKE 'church\_family\_%' OR p.proname IN ('church_gvv_options', 'church_app_crescer', 'church_app_visit_back', 'visita_enviar')) LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', r.f);
    IF r.n = 'visita_enviar' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO anon, authenticated', r.f);
    ELSIF r.n NOT LIKE 'cruz\_%' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', r.f); END IF;
  END LOOP; END $$;
COMMIT;
NOTIFY pgrst, 'reload schema';
