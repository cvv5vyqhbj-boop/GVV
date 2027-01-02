-- Testes de cruzamento de dados e visitantes. SÓ em banco local (ROLLBACK no fim).
\set ON_ERROR_STOP 1
\pset tuples_only on
BEGIN;
CREATE FUNCTION pg_temp.ok(c boolean, m text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'FALHOU: %', m; END IF; RAISE NOTICE 'ok  %', m; END $$;
CREATE FUNCTION pg_temp.err(q text, m text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  BEGIN EXECUTE q; EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'ok  % (%)', m, SQLERRM; RETURN; END; RAISE EXCEPTION 'FALHOU (deveria recusar): %', m; END $$;
CREATE TEMP TABLE v(k text primary key, id uuid); GRANT ALL ON v TO anon, authenticated;
CREATE FUNCTION pg_temp.g(x text) RETURNS uuid LANGUAGE sql AS $$ SELECT id FROM v WHERE k = x $$;
CREATE FUNCTION pg_temp.as_user(x text) RETURNS text LANGUAGE sql AS $$ SELECT set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.g(x), 'role','authenticated','app_metadata', CASE WHEN x='u_adm' THEN '{}'::jsonb ELSE '{"kind":"membro"}'::jsonb END)::text, true) $$;
CREATE FUNCTION pg_temp.has(kind text, who text) RETURNS boolean LANGUAGE sql AS $$ SELECT EXISTS (SELECT 1 FROM jsonb_array_elements(church_cross_list(kind)->'rows') x WHERE x->>'id' = pg_temp.g(who)::text) $$;

INSERT INTO v VALUES ('u_adm', gen_random_uuid()), ('u_aco', gen_random_uuid()), ('u_out', gen_random_uuid());
INSERT INTO auth.users(id,email,raw_app_meta_data) SELECT id, k||'@teste.x', CASE WHEN k='u_adm' THEN '{}'::jsonb ELSE '{"kind":"membro"}'::jsonb END FROM v;
ALTER TABLE profiles DISABLE TRIGGER trg_guard_profile_self_update;
UPDATE profiles SET role='secretaria_igreja', active=true, name='Secretaria Teste' WHERE email='u_adm@teste.x';
ALTER TABLE profiles ENABLE TRIGGER trg_guard_profile_self_update;
WITH n AS (INSERT INTO church_members(full_name,cpf,sex,birth_date,baptism_date,mobile,user_id,marital_status,spouse_name,spouse_member,father_name,neighborhood,street,number) VALUES
  ('Zacolhe Silva','90000000001','Feminino','1980-01-01','2000-01-01','41988880001',pg_temp.g('u_aco'),'Casado(a)','Zpedro  da Silva',true,'','Zbairro','Rua A','1'),
  ('Zpedro da Silva','90000000002','Masculino','1978-01-01','2000-01-01','41988880002',NULL,'Casado(a)','Zacolhe Silva',true,'','Zbairro','Rua A','1'),
  ('Zfilho da Silva','90000000003','Masculino','2005-01-01',NULL,'41988880003',NULL,'Solteiro(a)','',NULL,'ZPEDRO DA SILVA','Zbairro','Rua A','1'),
  ('Zdupla Costa','90000000004','Feminino','1990-01-01','2010-01-01','41988880004',pg_temp.g('u_out'),'Casado(a)','Fulano',false,'','Zbairro','Rua B','2'),
  ('Zdúpla Costa','','Feminino','1990-01-01',NULL,'',NULL,'','',NULL,'','','',''),
  ('Zhomo Reis','90000000006','Masculino','1950-01-01','1990-01-01','41988880006',NULL,'','',NULL,'','','',''),
  ('Zhomo Reis','90000000007','Masculino','1985-01-01','2005-01-01','41988880007',NULL,'','',NULL,'','','','') RETURNING id, full_name, cpf)
INSERT INTO v SELECT CASE WHEN cpf='' THEN 'dup' ELSE (ARRAY['aco','ped','fil','ori','x','h1','h2'])[right(cpf,1)::int] END, id FROM n;
INSERT INTO church_presence_ext(member_id, day, label, source, ref) SELECT pg_temp.g(k), church_today() - d, 'T', 'tz', k||d FROM (VALUES ('aco'),('fil')) q(k), generate_series(1, 50, 7) d;
INSERT INTO church_presence_ext(member_id, day, label, source, ref) SELECT pg_temp.g('ped'), church_today() - d, 'T', 'tz', 'p'||d FROM generate_series(40, 90, 7) d;
INSERT INTO church_presence_ext(member_id, day, label, source, ref) VALUES (pg_temp.g('dup'), church_today() - 3, 'T', 'tz', 'dup');
INSERT INTO church_followups(member_id, kind, note, by_name) VALUES (pg_temp.g('dup'), 'mensagem', 'da repetida', 'x');
DO $$ DECLARE l uuid; h uuid; c uuid; BEGIN
  INSERT INTO gvv_candidates(name,kind,leader_status,host_status,phone,neighborhood) VALUES ('Zlider GVV','leader','approved','pending','41977770001','Zbairro') RETURNING id INTO l;
  INSERT INTO gvv_candidates(name,kind,leader_status,host_status,phone,neighborhood,address) VALUES ('Zcasa GVV','host','pending','approved','41977770002','Zbairro','Rua A, 9, Zbairro') RETURNING id INTO h;
  INSERT INTO gvv_connections(leader_candidate_id,host_candidate_id,created_at) VALUES (l,h,now() - interval '60 days') RETURNING id INTO c; INSERT INTO v VALUES ('conn', c);
  INSERT INTO gvv_members(connection_id,full_name,phone) VALUES (c,'Zpedro da Silva','41900001111') RETURNING id INTO l; INSERT INTO v VALUES ('gm', l);
END $$;

-- De fora
SELECT set_config('request.jwt.claims','{"role":"anon"}',true); SET LOCAL ROLE anon;
SELECT pg_temp.err('SELECT church_cross_board()','anon sem cruzamento'); SELECT pg_temp.err('SELECT church_cross_search(''{}'')','anon sem busca'); SELECT pg_temp.err('SELECT church_visit_board(30)','anon sem visitantes'); SELECT pg_temp.err('SELECT * FROM church_visitors','anon não lê visitantes'); SELECT pg_temp.err('SELECT * FROM cruz_people()','função interna fechada');
SELECT pg_temp.err($q$SELECT visita_enviar('{"name":"Ana","phone":"41999","consent":true}')$q$,'telefone errado'); SELECT pg_temp.err($q$SELECT visita_enviar('{"name":"Ana Lima","phone":"41966660001"}')$q$,'sem consentimento');
SELECT pg_temp.err($q$SELECT visita_enviar('{"name":"Ana Lima","phone":"41966660001","consent":true,"age":"menor"}')$q$,'menor sem responsável'); SELECT pg_temp.err($q$SELECT visita_enviar('{"name":"Ana Lima","phone":"41966660001","consent":true,"sex":"x"}')$q$,'sexo inválido');
SELECT pg_temp.ok(visita_enviar('{"name":"Robo","phone":"41966669999","site":"x","consent":true}'),'robô recebe ok');
RESET ROLE; SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM church_visitors WHERE full_name='Robo'),'mas robô não grava');

SELECT pg_temp.as_user('u_adm'); SET LOCAL ROLE authenticated; SELECT church_visit_team_set(pg_temp.g('aco'), true); RESET ROLE; DELETE FROM church_visit_team WHERE member_id <> pg_temp.g('aco');
SELECT set_config('request.jwt.claims','{"role":"anon"}',true); SET LOCAL ROLE anon;
SELECT visita_enviar('{"name":" Zvisita  Prado ","phone":"+55 (41) 96666-0001","consent":true,"sex":"feminino","age":"18-29","wants":["gvv","hack"],"prayer":"saúde","neighborhood":"Zbairro"}');
SELECT visita_enviar('{"name":"Zvisita Prado","phone":"41966660001","consent":true,"prayer":"saúde"}'); SELECT visita_enviar('{"name":"Zirmao Prado","phone":"41966660001","consent":true}'); SELECT visita_enviar('{"name":"Zdupla Costa","phone":"41988880004","consent":true}');
RESET ROLE;
INSERT INTO v SELECT 'vis', id FROM church_visitors WHERE full_name = 'Zvisita Prado'; INSERT INTO v SELECT 'irm', id FROM church_visitors WHERE full_name = 'Zirmao Prado';
SELECT pg_temp.ok((SELECT count(*) FROM church_visitors WHERE full_name='Zvisita Prado') = 1,'mesma pessoa não duplica'); SELECT pg_temp.ok((SELECT wants = '{gvv}' AND prayer = 'saúde' AND phone = '41966660001' AND assignee_id = pg_temp.g('aco') AND next_at BETWEEN now() + interval '47 hours' AND now() + interval '49 hours' FROM church_visitors WHERE id = pg_temp.g('vis')),'limpa dados, 48 horas e quem acolhe');
SELECT pg_temp.ok(pg_temp.g('irm') IS NOT NULL,'família no mesmo celular entra separada'); SELECT pg_temp.ok((SELECT was_member AND next_at IS NULL FROM church_visitors WHERE full_name = 'Zdupla Costa'),'quem já é membro não vira visitante');

-- Quem acolhe, pelo app
SELECT pg_temp.as_user('u_out'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok(jsonb_array_length(church_app_crescer()->'visitors') = 0,'outro membro não vê visitante'); SELECT pg_temp.err(format('SELECT church_visit_page(%L)', pg_temp.g('vis')),'nem abre a página'); SELECT pg_temp.err(format('SELECT church_visit_contact(%L,''mensagem'','''',7)', pg_temp.g('vis')),'nem registra contato'); SELECT pg_temp.err('SELECT church_visit_board(30)','membro não vê o quadro'); SELECT pg_temp.err('SELECT church_cross_search(''{}'')','membro não busca'); SELECT pg_temp.err(format('SELECT church_cross_merge(%L,%L)', pg_temp.g('ori'), pg_temp.g('dup')),'membro não junta fichas'); SELECT pg_temp.err(format('SELECT church_family_of(%L)', pg_temp.g('ori')),'membro não lê família');
RESET ROLE; SELECT pg_temp.as_user('u_aco'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok(jsonb_array_length(church_app_crescer()->'visitors') = 2 AND church_app_crescer() ? 'courses','quem acolhe vê os dois'); SELECT church_visit_contact(pg_temp.g('vis'),'ligacao','Gostou muito',7); SELECT church_app_visit_back(pg_temp.g('irm'),'viajando');
SELECT pg_temp.ok(jsonb_array_length(church_app_crescer()->'visitors') = 1,'devolvido sai da lista'); SELECT pg_temp.err(format('SELECT church_visit_page(%L)', pg_temp.g('irm')),'e perde o acesso'); SELECT pg_temp.err(format('SELECT church_visit_delete(%L)', pg_temp.g('vis')),'quem acolhe não apaga');
SELECT pg_temp.ok(church_visit_page(pg_temp.g('vis'))->'log'->0->>'note' = 'Gostou muito','histórico');
-- Equipe
RESET ROLE; SELECT pg_temp.as_user('u_adm'); SET LOCAL ROLE authenticated;
CREATE TEMP TABLE b0 AS SELECT church_visit_board(30)->'funnel' f; SELECT pg_temp.ok(EXISTS (SELECT 1 FROM jsonb_array_elements(church_visit_board(30)->'people') x WHERE x->>'id' = pg_temp.g('irm')::text AND x->>'returned' LIKE '%viajando' AND x->>'assignee' IS NULL),'devolução aparece para a equipe');
SELECT church_visit_day(pg_temp.g('vis'), church_today() - 7); SELECT pg_temp.ok(church_visit_page(pg_temp.g('vis'))->>'stage' = 'voltou','duas visitas = voltou'); SELECT pg_temp.err(format('SELECT church_visit_day(%L,%L)', pg_temp.g('vis'), church_today()+1),'visita no futuro');
SELECT pg_temp.ok((church_gvv_options('ZBAIRRO')->0->>'near')::boolean,'GVV do bairro primeiro'); SELECT church_visit_gvv(pg_temp.g('vis'), pg_temp.g('conn')); SELECT church_visit_gvv(pg_temp.g('vis'), pg_temp.g('conn'));
SELECT pg_temp.ok(church_visit_page(pg_temp.g('vis'))->>'stage' = 'gvv' AND church_visit_page(pg_temp.g('vis'))->'gvv_info'->>'leader' = 'Zlider GVV','entrou no GVV');
RESET ROLE; SELECT pg_temp.ok((SELECT count(*) FROM gvv_members WHERE full_name='Zvisita Prado' AND kind='frequentante') = 1,'uma vez só, como frequentante');
INSERT INTO church_members(full_name,cpf,mobile,baptism_date) VALUES ('Zvisita Prado Souza','90000000010','(41) 96666-0001',church_today()); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok(church_visit_page(pg_temp.g('vis'))->>'stage' = 'membro' AND church_visit_page(pg_temp.g('vis'))->>'baptized' IS NOT NULL,'ficha aprovada liga sozinha');
SELECT pg_temp.ok((church_visit_board(30)->'funnel'->>'membro')::int = (SELECT (f->>'membro')::int + 1 FROM b0) AND (church_visit_board(30)->'funnel'->>'in48')::int >= 1,'funil conta');
SELECT church_visit_archive(pg_temp.g('irm'),'Mudou de cidade'); SELECT pg_temp.ok(church_visit_page(pg_temp.g('irm'))->>'archived_why' = 'Mudou de cidade','arquiva'); SELECT church_visit_archive(pg_temp.g('irm'),'',false); SELECT church_visit_delete(pg_temp.g('irm')); SELECT pg_temp.err(format('SELECT church_visit_page(%L)', pg_temp.g('irm')),'apagar some com tudo');
SELECT pg_temp.ok(church_visit_add(jsonb_build_object('name','Zmanual Dias','phone','4133330000','day',church_today()-3)) IS NOT NULL,'equipe lança à mão'); SELECT pg_temp.err($q$SELECT visita_enviar(jsonb_build_object('name',repeat('a',5000)))$q$,'texto gigante');

-- Cruzamento
SELECT pg_temp.ok(EXISTS (SELECT 1 FROM jsonb_array_elements(church_cross_list('duplicado')->'rows') x WHERE x->>'key' LIKE '%'||pg_temp.g('dup')||'%' AND x->>'key' LIKE '%'||pg_temp.g('ori')||'%'),'acha ficha repetida, mesmo com acento'); SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM jsonb_array_elements(church_cross_list('duplicado')->'rows') x WHERE x->>'key' LIKE '%'||pg_temp.g('h1')||'%'),'pai e filho com o mesmo nome não são repetidos');
SELECT pg_temp.ok(pg_temp.has('sem_gvv','ori') AND pg_temp.has('conjuge_fora','ori') AND pg_temp.has('sumiu','ped') AND pg_temp.has('nao_serve','aco') AND pg_temp.has('batismo','fil') AND pg_temp.has('incompleta','dup'),'listas de pessoas'); SELECT pg_temp.ok(NOT pg_temp.has('sumiu','aco') AND NOT pg_temp.has('batismo','aco') AND NOT pg_temp.has('conjuge_fora','aco'),'e quem não deve fica fora');
SELECT pg_temp.ok((SELECT bool_and((church_cross_board()->'counts'->>k)::int = (church_cross_list(k)->>'n')::int) FROM unnest(ARRAY['sem_gvv','nao_serve','batismo','sumiu','incompleta','duplicado','familia','gvv_sem_ficha']) k),'número do quadro bate com a lista');
SELECT church_cross_hide('sem_gvv', pg_temp.g('ori')::text); SELECT pg_temp.ok(NOT pg_temp.has('sem_gvv','ori') AND (church_cross_board()->'counts'->>'sem_gvv')::int = (church_cross_list('sem_gvv')->>'n')::int,'esconder'); SELECT church_cross_unhide('sem_gvv'); SELECT pg_temp.ok(pg_temp.has('sem_gvv','ori'),'mostrar de novo');
SELECT pg_temp.ok((SELECT count(*) FROM jsonb_array_elements(church_cross_list('familia')->'rows') x WHERE x->'a'->>'name' LIKE 'Z%' AND (x->>'sure')::boolean) = 2,'família: casal e filho'); SELECT pg_temp.ok(church_family_sure() >= 2,'confirma as certas'); SELECT pg_temp.ok((SELECT string_agg(x->>'rel', ',') FROM jsonb_array_elements(church_family_of(pg_temp.g('ped'))) x) = 'cônjuge,filho(a)','família no cartão');
SELECT pg_temp.ok(pg_temp.has('casa','ped') AND NOT pg_temp.has('casa','aco'),'casa em que só um vem'); SELECT church_family_set(pg_temp.g('fil'), pg_temp.g('ped'), ''); SELECT pg_temp.ok(jsonb_array_length(church_family_of(pg_temp.g('fil'))) = 0,'desfaz parentesco');
SELECT pg_temp.ok((SELECT x->'sug'->>'id' FROM jsonb_array_elements(church_cross_list('gvv_sem_ficha')->'rows') x WHERE x->>'id' = pg_temp.g('gm')::text) = pg_temp.g('ped')::text,'sugere a ficha de quem está no GVV'); SELECT church_cross_link('gvv_sem_ficha', pg_temp.g('gm'), pg_temp.g('ped')); SELECT pg_temp.err(format('SELECT church_cross_link(''gvv_sem_ficha'',%L,%L)', pg_temp.g('gm'), pg_temp.g('ori')),'não liga duas vezes');
SELECT pg_temp.ok(pg_temp.has('telefone','gm'),'telefone diferente'); SELECT church_cross_phone(pg_temp.g('gm'),'ficha'); SELECT pg_temp.ok(NOT pg_temp.has('telefone','gm'),'resolvido'); SELECT pg_temp.ok(pg_temp.has('gvv_relatorio','conn'),'GVV sem relatório');
SELECT pg_temp.ok((church_cross_search(jsonb_build_object('hood','zbairro','sex','m','min','30','gvv','sim'))->>'n')::int = 1,'busca cruza filtros'); SELECT pg_temp.ok((church_cross_search('{}')->>'n')::int = (church_cross_board()->>'total')::int,'busca vazia traz todos'); SELECT church_cross_save('Teste Z','{"sex":"m"}'); SELECT pg_temp.ok(church_cross_options()->'saved' @> '[{"name":"Teste Z"}]','guarda busca');
SELECT pg_temp.err(format('SELECT church_cross_merge(%L,%L)', pg_temp.g('dup'), pg_temp.g('ori')),'não perde quem tem app e CPF'); SELECT pg_temp.err(format('SELECT church_cross_merge(%L,%L)', pg_temp.g('ori'), pg_temp.g('ori')),'não junta com ela mesma'); SELECT church_cross_merge(pg_temp.g('ori'), pg_temp.g('dup'));
RESET ROLE; SELECT pg_temp.ok((SELECT status = 'inativo' AND notes LIKE '%Ficha repetida%' FROM church_members WHERE id = pg_temp.g('dup')) AND EXISTS (SELECT 1 FROM church_followups WHERE member_id = pg_temp.g('ori') AND note = 'da repetida') AND EXISTS (SELECT 1 FROM church_presence WHERE member_id = pg_temp.g('ori')),'junta e leva o histórico');
ROLLBACK;
