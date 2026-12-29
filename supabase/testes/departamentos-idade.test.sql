-- Departamentos por idade. SÓ em banco local (ROLLBACK no fim).
\set ON_ERROR_STOP 1
\pset tuples_only on
BEGIN;
CREATE FUNCTION pg_temp.ok(c boolean, m text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'FALHOU: %', m; END IF; RAISE NOTICE 'ok  %', m; END $$;
CREATE FUNCTION pg_temp.err(q text, m text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  BEGIN EXECUTE q; EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'ok  % (%)', m, SQLERRM; RETURN; END; RAISE EXCEPTION 'FALHOU (deveria recusar): %', m; END $$;
CREATE FUNCTION pg_temp.nas(anos int, dias int DEFAULT 0) RETURNS date LANGUAGE sql AS $$ SELECT (church_today() - make_interval(years => anos))::date + dias $$;
CREATE FUNCTION pg_temp.p(n text, sx text, d date) RETURNS uuid LANGUAGE sql AS $$ INSERT INTO church_members(full_name,cpf,sex,birth_date,mobile) VALUES (n||' Teste', lpad((random()*1e10)::bigint::text,11,'0'), sx, d, '(41) 90000-0000') RETURNING id $$;
CREATE FUNCTION pg_temp.em(n text) RETURNS text LANGUAGE sql AS $$ SELECT coalesce(string_agg(d.name, ',' ORDER BY d.name),'') FROM church_dept_members x JOIN church_departments d ON d.id=x.dept_id JOIN church_members m ON m.id=x.member_id WHERE m.full_name=n||' Teste' $$;
CREATE FUNCTION pg_temp.go(u text, k text) RETURNS void LANGUAGE sql AS $$ SELECT set_config('request.jwt.claims', jsonb_build_object('sub', md5(u)::uuid, 'role','authenticated','app_metadata', CASE WHEN k='membro' THEN '{"kind":"membro"}'::jsonb ELSE '{}'::jsonb END)::text, true) $$;
SELECT pg_temp.p('Menina11','Feminino',pg_temp.nas(12,1)), pg_temp.p('Menina12','Feminino',pg_temp.nas(12)), pg_temp.p('Moço17','Masculino',pg_temp.nas(18,1)), pg_temp.p('Moço18','masculino',pg_temp.nas(18)),
  pg_temp.p('Moça30','Feminino',pg_temp.nas(31,1)), pg_temp.p('Mulher31','Feminino',pg_temp.nas(31)), pg_temp.p('Homem59','Masculino',pg_temp.nas(60,1)), pg_temp.p('Homem60','Masculino',pg_temp.nas(60)), pg_temp.p('SemData','Masculino',NULL), pg_temp.p('SemSexo','',pg_temp.nas(20));
SELECT pg_temp.ok(pg_temp.em('Menina11')='','11 anos: nenhum'); SELECT pg_temp.ok(pg_temp.em('Menina12')='Interligados,Mulheres','menina faz 12 hoje: Mulheres e adolescentes');
SELECT pg_temp.ok(pg_temp.em('Moço17')='Homens,Interligados','17 anos: Homens e adolescentes'); SELECT pg_temp.ok(pg_temp.em('Moço18')='Homens,Jovens','18 anos: Homens e Jovens');
SELECT pg_temp.ok(pg_temp.em('Moça30')='Jovens,Mulheres','30 anos ainda é Jovens'); SELECT pg_temp.ok(pg_temp.em('Mulher31')='Mulheres','31 já não é Jovens');
SELECT pg_temp.ok(pg_temp.em('Homem59')='Homens','59: ainda não é Vencedores'); SELECT pg_temp.ok(pg_temp.em('Homem60')='Homens,Vencedores Renovados','60: Vencedores Renovados');
SELECT pg_temp.ok(pg_temp.em('SemData')='' AND pg_temp.em('SemSexo')='Jovens','sem data ou sexo não entra onde precisa disso');
-- aniversário sozinho: finge que ontem era outra faixa
ALTER TABLE church_members DISABLE TRIGGER church_member_dept_sync; UPDATE church_members SET birth_date=pg_temp.nas(18) WHERE full_name='Moço17 Teste'; ALTER TABLE church_members ENABLE TRIGGER church_member_dept_sync;
UPDATE church_settings SET dept_sync = church_today()-1; SELECT church_dept_daily();
SELECT pg_temp.ok(pg_temp.em('Moço17')='Homens,Jovens','fez 18: troca de adolescentes para Jovens sozinho');
UPDATE church_members SET status='inativo' WHERE full_name='Homem60 Teste'; SELECT pg_temp.ok(pg_temp.em('Homem60')='','inativo sai');
-- líder das Mulheres (login de membro)
INSERT INTO auth.users(id,email,raw_app_meta_data) VALUES (md5('lid')::uuid,'lid@membro.cadastroadveccuritiba.site','{"kind":"membro"}'),(md5('moca')::uuid,'moca@membro.cadastroadveccuritiba.site','{"kind":"membro"}');
UPDATE church_members SET user_id=md5('lid')::uuid WHERE full_name='Mulher31 Teste'; UPDATE church_members SET user_id=md5('moca')::uuid WHERE full_name='Moça30 Teste';
UPDATE church_dept_members x SET role='lider' FROM church_members m, church_departments d WHERE m.id=x.member_id AND d.id=x.dept_id AND m.full_name='Mulher31 Teste' AND d.name='Mulheres';
CREATE TEMP TABLE k AS SELECT (SELECT id FROM church_departments WHERE name='Mulheres') mul, (SELECT id FROM church_departments WHERE name='Homens') hom, (SELECT id FROM church_departments WHERE name='Jovens') jov, (SELECT id FROM church_members WHERE full_name='Moço18 Teste') moco, (SELECT id FROM church_members WHERE full_name='Moça30 Teste') moca; GRANT SELECT ON k TO authenticated;
SELECT pg_temp.go('lid','membro'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok((SELECT jsonb_array_length(church_mg_boot()->'departments')=1),'líder das Mulheres vê só Mulheres');
SELECT pg_temp.ok((SELECT count(*)=3 FROM k, jsonb_array_elements(church_mg_people(mul))),'e só as mulheres de 12 anos para cima'); SELECT pg_temp.err((SELECT format('SELECT church_mg_people(%L)',hom) FROM k),'não abre Homens');
SELECT pg_temp.ok(church_mg_search('teste')::text NOT LIKE '%Moço%' AND jsonb_array_length(church_mg_search('teste'))=3,'busca não mostra gente de fora');
SELECT pg_temp.err((SELECT format('SELECT church_mg_person(%L,%L,''remover'')',mul,moca) FROM k),'não tira quem entra pela idade'); SELECT pg_temp.ok((SELECT count(*)=0 FROM church_members),'não lê o banco de membros');
SELECT pg_temp.go('moca','membro');
SELECT pg_temp.ok((SELECT (p->>'only_leaders')::boolean AND jsonb_array_length(p->'people')=1 FROM k, church_app_dept_page(mul) p),'membro comum vê só a líder, não a lista'); SELECT pg_temp.err((SELECT format('SELECT church_app_dept(%L,false)',mul) FROM k),'não sai de departamento por idade');
SELECT pg_temp.err('SELECT church_dept_sync()','membro não chama a rotina interna');
RESET ROLE;
-- equipe muda a regra; mídia não é equipe dos membros
INSERT INTO auth.users(id,email) VALUES (md5('sec')::uuid,'sec@x.com'),(md5('mid')::uuid,'mid@x.com'); ALTER TABLE profiles DISABLE TRIGGER trg_guard_profile_self_update;
UPDATE profiles SET active=true, role=CASE email WHEN 'sec@x.com' THEN 'super_admin' ELSE 'midia' END WHERE email IN ('sec@x.com','mid@x.com'); ALTER TABLE profiles ENABLE TRIGGER trg_guard_profile_self_update;
SELECT pg_temp.go('sec',''); SET LOCAL ROLE authenticated;
SELECT church_mg_dept_save(jsonb_build_object('id',jov,'name','Jovens','auto_sex','','auto_min','18','auto_max','35')) FROM k; RESET ROLE; SELECT pg_temp.ok(pg_temp.em('Mulher31')='Jovens,Mulheres','mudar Jovens para 35 puxa quem tem 31'); SET LOCAL ROLE authenticated;
SELECT pg_temp.err($q$SELECT church_mg_dept_save('{"name":"Errado","auto_sex":"","auto_min":"30","auto_max":"10"}')$q$,'idade invertida é recusada');
SELECT pg_temp.ok(gvv_admin_set_access('nova@x.com','Nova Midia','midia','segredo1') IS NOT NULL,'ADM cria login de Mídia');
SELECT pg_temp.go('mid',''); SELECT pg_temp.ok(midia_is_staff() AND (SELECT count(*)>1 FROM profiles),'mídia entra na mídia e vê a lista de acessos');
UPDATE profiles SET role='super_admin' WHERE email='nova@x.com'; SELECT pg_temp.ok((SELECT role='midia' FROM profiles WHERE email='nova@x.com'),'mas não muda papel'); SELECT pg_temp.err($q$SELECT gvv_admin_set_access('z@x.com','Z','super_admin','segredo1')$q$,'nem cria acesso');
RESET ROLE; ROLLBACK;
