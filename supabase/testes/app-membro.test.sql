-- Testes do app do membro. SÓ em banco local de teste (cria e desfaz tudo: ROLLBACK no fim).
\set ON_ERROR_STOP 1
\pset tuples_only on
BEGIN;
CREATE FUNCTION pg_temp.ok(c boolean, m text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'FALHOU: %', m; END IF; RAISE NOTICE 'ok  %', m; END $$;
CREATE FUNCTION pg_temp.err(q text, m text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  BEGIN EXECUTE q; EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'ok  % (%)', m, SQLERRM; RETURN; END; RAISE EXCEPTION 'FALHOU (deveria recusar): %', m; END $$;
CREATE FUNCTION pg_temp.as_user(u uuid, k text) RETURNS void LANGUAGE sql AS $$ SELECT set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role','authenticated','app_metadata', CASE WHEN k='membro' THEN '{"kind":"membro"}'::jsonb ELSE '{}'::jsonb END)::text, true) $$;
CREATE TEMP TABLE v(k text primary key, id uuid, t text); GRANT ALL ON v TO anon, authenticated;
CREATE FUNCTION pg_temp.g(x text) RETURNS uuid LANGUAGE sql AS $$ SELECT id FROM v WHERE k = x $$;
CREATE FUNCTION pg_temp.ficha(n text, c text, m text, pw text) RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_object('full_name',n,'cpf',c,'mobile',m,'email',lower(split_part(n,' ',1))||'@x.com','app_password',pw,'photo','data:image/webp;base64,'||repeat('A',400),'thumb','data:image/webp;base64,'||repeat('A',200)) $$;

INSERT INTO auth.users(id,email) VALUES ('00000000-0000-0000-0000-0000000000aa','adm@x.com');
ALTER TABLE profiles DISABLE TRIGGER trg_guard_profile_self_update;
UPDATE profiles SET role='secretaria_igreja', active=true, name='Secretaria Teste' WHERE email='adm@x.com';
ALTER TABLE profiles ENABLE TRIGGER trg_guard_profile_self_update;

-- Fichas (sem login)
SET LOCAL ROLE anon;
INSERT INTO v SELECT 'f1', church_submit_ficha(pg_temp.ficha('Ana Souza','52998224725','(41) 99999-0001','segredo1'));
INSERT INTO v SELECT 'f2', church_submit_ficha(pg_temp.ficha('Bruno Lima','11144477735','(41) 99999-0002',''));
SELECT pg_temp.err($q$SELECT church_submit_ficha(pg_temp.ficha('Caio Reis','12345678909','(41) 99999-0003','123456'))$q$,'senha fraca');
SELECT pg_temp.err($q$SELECT church_submit_ficha(pg_temp.ficha('Caio Reis','12345678909','(41) 99999-0003','boa-senha')||'{"photo":"javascript:alert(1)"}')$q$,'foto que não é foto');
SELECT pg_temp.err('SELECT church_set_login(gen_random_uuid(), ''x'')','anon não cria login');
SELECT pg_temp.err('SELECT church_radar()','anon não vê radar');
SELECT pg_temp.err('SELECT * FROM church_form_extras','anon não lê hash de senha');
SELECT pg_temp.err('SELECT dump_table(''church_members'')','anon não baixa tabelas'); SELECT pg_temp.err('SELECT limpar_demo()','anon não chama limpar_demo');
RESET ROLE;

-- Equipe aprova
SELECT pg_temp.as_user('00000000-0000-0000-0000-0000000000aa',''); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok((church_form_photo(pg_temp.g('f1'))->>'login')::boolean,'equipe vê a foto da ficha e que cria login');
INSERT INTO v SELECT 'ana', church_approve_member_form(pg_temp.g('f1')); INSERT INTO v SELECT 'bru', church_approve_member_form(pg_temp.g('f2'));
SELECT pg_temp.err('SELECT * FROM church_form_extras','equipe não lê hash de senha');
RESET ROLE;
SELECT pg_temp.ok((SELECT user_id IS NOT NULL FROM church_members WHERE id=pg_temp.g('ana')),'aprovação criou o login da Ana');
SELECT pg_temp.ok((SELECT user_id IS NULL FROM church_members WHERE id=pg_temp.g('bru')),'Bruno sem senha fica sem login');
SELECT pg_temp.ok((SELECT encrypted_password = extensions.crypt('segredo1',encrypted_password) AND raw_app_meta_data->>'kind'='membro' FROM auth.users WHERE email='52998224725@membro.cadastroadveccuritiba.site'),'senha confere e login marcado como membro');
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM profiles WHERE email LIKE '%@membro.%'),'membro não aparece em Acessos');
SELECT pg_temp.ok((SELECT count(*)=2 FROM church_photos),'fotos gravadas'); SELECT pg_temp.ok((SELECT count(*)=0 FROM church_form_extras),'extras apagados após aprovação');

-- Código de acesso
SET LOCAL ROLE authenticated; INSERT INTO v(k,t) SELECT 'code', church_app_code(pg_temp.g('bru')); RESET ROLE; SET LOCAL ROLE anon;
SELECT pg_temp.ok(NOT (church_app_activate('11144477735','ERRADO99','minhasenha')->>'ok')::boolean,'código errado recusado');
SELECT pg_temp.ok((church_app_activate('111.444.777-35',(SELECT lower(t) FROM v WHERE k='code'),'minhasenha')->>'ok')::boolean,'código certo ativa');
SELECT pg_temp.ok(NOT (church_app_activate('11144477735',(SELECT t FROM v WHERE k='code'),'outrasenha')->>'ok')::boolean,'código não serve duas vezes');
RESET ROLE; SET LOCAL ROLE authenticated; UPDATE v SET t = church_app_code(pg_temp.g('bru')) WHERE k='code'; RESET ROLE; SET LOCAL ROLE anon;
DO $$ BEGIN FOR i IN 1..8 LOOP PERFORM church_app_activate('11144477735','ERRADO99','minhasenha'); END LOOP; END $$;
SELECT pg_temp.ok(NOT (church_app_activate('11144477735',(SELECT t FROM v WHERE k='code'),'outrasenha')->>'ok')::boolean,'trava depois de 8 erros');
RESET ROLE;
INSERT INTO v SELECT 'uana', user_id FROM church_members WHERE id=pg_temp.g('ana'); INSERT INTO v SELECT 'ubru', user_id FROM church_members WHERE id=pg_temp.g('bru');
INSERT INTO v SELECT 'mus', id FROM church_departments WHERE name='Música'; INSERT INTO v SELECT 'mid', id FROM church_departments WHERE name='Mídia';

-- Isolamento do membro
SELECT pg_temp.as_user(pg_temp.g('uana'),'membro'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok((SELECT count(*)=0 FROM profiles),'membro não lê perfis da equipe'); SELECT pg_temp.ok((SELECT count(*)=0 FROM departments),'membro não lê tabela antiga');
SELECT pg_temp.ok((SELECT count(*)=0 FROM church_members),'membro não lê o banco de membros');
SELECT pg_temp.err('SELECT * FROM church_events','membro não lê tabela de eventos direto (código)');
SELECT pg_temp.err('SELECT church_radar()','membro não vê radar'); SELECT pg_temp.err('SELECT dump_table(''church_members'')','membro não baixa tabelas'); SELECT pg_temp.ok((SELECT count(*)=0 FROM gvv_leader_logins()),'membro não lista logins de líder'); SELECT pg_temp.err('SELECT make_backup(''manual'',false)','membro não gera backup'); SELECT pg_temp.err('SELECT church_mg_boot()','membro comum não abre gestão');
SELECT pg_temp.err(format('SELECT church_member_extra(%L)',pg_temp.g('bru')),'membro não abre ficha alheia');
SELECT pg_temp.err(format('SELECT church_app_code(%L)',pg_temp.g('bru')),'membro não gera código');
SELECT pg_temp.err(format('SELECT church_mg_person(%L,%L,''lider'')',pg_temp.g('mus'),pg_temp.g('ana')),'membro não vira líder sozinho');
SELECT church_app_dept(pg_temp.g('mus'), true);
SELECT pg_temp.ok((SELECT x->>'status'='pendente' FROM jsonb_array_elements(church_app_home()->'departments') x WHERE x->>'name'='Música'),'pedido para entrar fica pendente');
SELECT pg_temp.ok(NOT (church_app_dept_page(pg_temp.g('mus'))->>'inside')::boolean,'pendente ainda não vê colegas');
RESET ROLE;

-- Equipe: Ana líder da Música, culto semanal
SELECT pg_temp.as_user('00000000-0000-0000-0000-0000000000aa',''); SET LOCAL ROLE authenticated;
SELECT church_mg_person(pg_temp.g('mus'),pg_temp.g('ana'),'lider');
INSERT INTO v SELECT 'culto', church_mg_event_save(jsonb_build_object('kind','culto','title','Culto da noite','starts_at',now()-interval '10 minutes','repeat',4));
SELECT pg_temp.ok((SELECT count(*)=4 FROM jsonb_array_elements(church_mg_events(NULL))),'culto repetido 4 semanas');
INSERT INTO v SELECT 'fut', church_mg_event_save(jsonb_build_object('kind','culto','title','Culto futuro','starts_at',now()+interval '10 days'));
INSERT INTO v(k,t) SELECT 'cc', church_mg_event(pg_temp.g('culto'))->'event'->>'code'; INSERT INTO v(k,t) SELECT 'cf', church_mg_event(pg_temp.g('fut'))->'event'->>'code';
INSERT INTO v SELECT 'ger', church_mg_post_save('{"title":"Aviso geral","body":"oi","pinned":true}');
RESET ROLE;

-- Ana lidera só a Música
SELECT pg_temp.as_user(pg_temp.g('uana'),'membro'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok((SELECT jsonb_array_length(church_mg_boot()->'departments')=1 AND NOT (church_mg_boot()->>'staff')::boolean),'líder só gere o dele');
SELECT pg_temp.err(format('SELECT church_mg_people(%L)',pg_temp.g('mid')),'líder não abre outro departamento');
SELECT pg_temp.err($q$SELECT church_mg_event_save(jsonb_build_object('title','Culto falso','starts_at',now()))$q$,'líder não cria evento da igreja toda');
SELECT pg_temp.err($q$SELECT church_mg_post_save('{"title":"Aviso falso"}')$q$,'líder não publica para a igreja toda');
SELECT pg_temp.ok(church_mg_search('BRUNO')='[]'::jsonb,'líder não acha quem não é do departamento dele');
SELECT pg_temp.err(format('SELECT church_mg_person(%L,%L,''adicionar'')',pg_temp.g('mus'),pg_temp.g('bru')),'nem puxa pessoa de fora');
RESET ROLE; INSERT INTO church_dept_members(dept_id,member_id,func) VALUES (pg_temp.g('mus'),pg_temp.g('bru'),'Violão'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok(church_mg_search('BRUNO')->0->>'name'='Bruno Lima','depois que entrou, o líder acha');
SELECT church_mg_scale(pg_temp.g('culto'),pg_temp.g('mus'),pg_temp.g('bru'),'Violão'); SELECT church_mg_scale(pg_temp.g('fut'),pg_temp.g('mus'),pg_temp.g('bru'),'Violão');
SELECT pg_temp.ok((SELECT church_mg_event(pg_temp.g('culto'),pg_temp.g('mus'))->'event'->>'code' IS NULL),'líder não vê o código do culto geral');
SELECT pg_temp.err(format('SELECT church_mg_presence(%L,%L,true)',pg_temp.g('culto'),pg_temp.g('ana')),'líder não dá presença de culto a quem não está na escala');
INSERT INTO v SELECT 'ens', church_mg_event_save(jsonb_build_object('dept_id',pg_temp.g('mus'),'kind','ensaio','title','Ensaio secreto','starts_at',now()+interval '2 days','audience','departamento'));
INSERT INTO v SELECT 'int', church_mg_post_save(jsonb_build_object('dept_id',pg_temp.g('mus'),'title','Só da música','only_dept',true,'pinned',true));
SELECT pg_temp.ok((SELECT NOT (x->>'pinned')::boolean FROM jsonb_array_elements(church_mg_posts(pg_temp.g('mus'))) x),'líder não fixa notícia no topo');
RESET ROLE;

-- Bruno usa o app
SELECT pg_temp.as_user(pg_temp.g('ubru'),'membro'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok((SELECT jsonb_array_length(h->'scales')=2 AND jsonb_array_length(h->'posts')=2 AND jsonb_array_length(h->'events')=6 FROM (SELECT church_app_home() h) z),'início traz escalas, notícias e eventos');
SELECT pg_temp.ok(church_app_home()::text NOT LIKE '%"code"%','app não entrega o código do check-in');
SELECT church_app_scale_answer((SELECT (x->>'id')::uuid FROM jsonb_array_elements(church_app_home()->'scales') x WHERE x->>'title'='Culto futuro'),false,'viagem');
SELECT church_app_unavailable(church_today()+10,true);
SELECT pg_temp.err('SELECT church_app_checkin(NULL,''0000'')','código errado no check-in');
SELECT pg_temp.err(format('SELECT church_app_checkin(%L,%L)',pg_temp.g('fut'),(SELECT t FROM v WHERE k='cf')),'check-in fora do horário');
SELECT pg_temp.ok(church_app_checkin(NULL,(SELECT t FROM v WHERE k='cc'))->>'title'='Culto da noite','check-in com código');
SELECT church_app_like(pg_temp.g('ger'),true); SELECT church_app_comment(pg_temp.g('ger'),'Amém!');
SELECT pg_temp.ok((SELECT jsonb_array_length(church_comments(pg_temp.g('ger')))=1),'comentário publicado');
SELECT church_app_update('{"mobile":"(41) 98888-7777","full_name":"Hacker","cpf":"0"}');
SELECT pg_temp.err(format('SELECT church_mg_scale(%L,%L,%L,'''')',pg_temp.g('culto'),pg_temp.g('mus'),pg_temp.g('ana')),'membro não escala ninguém');
RESET ROLE;
SELECT pg_temp.ok((SELECT full_name='Bruno Lima' AND cpf='11144477735' AND mobile='(41) 98888-7777' FROM church_members WHERE id=pg_temp.g('bru')),'membro só muda contato, não nome nem CPF');

-- Radar e GVV
INSERT INTO gvv_candidates(id,name,kind,host_status,address,phone) VALUES ('10000000-0000-0000-0000-000000000001','Casa Um','host','approved','Rua A','41900000001');
INSERT INTO gvv_candidates(id,name,kind,leader_status,phone) VALUES ('10000000-0000-0000-0000-000000000002','Ana Souza','leader','approved','41 99999-0001');
INSERT INTO gvv_connections(id,leader_candidate_id,host_candidate_id,meeting_day) VALUES ('20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','Quinta');
SELECT pg_temp.as_user('00000000-0000-0000-0000-0000000000aa',''); SET LOCAL ROLE authenticated;
SELECT church_set_gvv(pg_temp.g('bru'),'20000000-0000-0000-0000-000000000001'); SELECT pg_temp.ok(church_autolink()=1,'liga a Ana ao GVV que ela lidera');
RESET ROLE;
INSERT INTO gvv_reports(connection_id,meeting_date,present_ids) SELECT connection_id, church_today()-20, ARRAY[id] FROM gvv_members WHERE church_member_id=pg_temp.g('bru');
CREATE FUNCTION pg_temp.tag(m text) RETURNS text LANGUAGE sql AS $$ SELECT x->>'tag' FROM jsonb_array_elements(church_radar()->'people') x WHERE x->>'id'=pg_temp.g(m)::text $$;
SET LOCAL ROLE authenticated;
SELECT pg_temp.ok(pg_temp.tag('bru')='verde','Bruno verde (veio hoje)'); SELECT pg_temp.ok(pg_temp.tag('ana')='amarelo','Ana amarela (só GVV, 20 dias)');
SELECT pg_temp.ok((SELECT x->>'igreja' IS NOT NULL AND x->>'gvv' IS NOT NULL AND x->>'depto' IS NOT NULL FROM jsonb_array_elements(church_radar()->'people') x WHERE x->>'id'=pg_temp.g('bru')::text),'os três lados contam (culto servindo + GVV)');
SELECT church_settings_save(5,10,15); SELECT pg_temp.ok(pg_temp.tag('ana')='vermelho','dias ajustáveis'); SELECT church_settings_save(14,20,29);
SELECT pg_temp.err(format('SELECT church_set_tag(%L,''verde'','''')',pg_temp.g('ana')),'cor manual exige motivo');
SELECT church_set_tag(pg_temp.g('ana'),'laranja','em tratamento',church_today()+5); SELECT pg_temp.ok(pg_temp.tag('ana')='laranja','cor manual vale');
SELECT church_care_add(pg_temp.g('ana'),'ligacao','Falei com ela');
SELECT pg_temp.ok((SELECT jsonb_array_length(e->'care')=1 AND e->'gvv'->>'role'='líder' AND e->>'manual_tag'='laranja' FROM (SELECT church_member_extra(pg_temp.g('ana')) e) z),'ficha completa');
SELECT pg_temp.ok((SELECT (x->>'away')::boolean FROM jsonb_array_elements(church_mg_event(pg_temp.g('fut'),pg_temp.g('mus'))->'roster') x WHERE x->>'name'='Bruno Lima'),'escala avisa quem não pode no dia');
SELECT pg_temp.ok(church_media_sync(jsonb_build_array(jsonb_build_object('ref','a1','day',church_today()-1,'label','Culto','name','Ana','phone','5541999990001','email','')))=1,'puxa presença da mídia');
SELECT pg_temp.ok(church_media_sync(jsonb_build_array(jsonb_build_object('ref','a1','day',church_today()-1,'label','Culto','name','Ana','phone','5541999990001','email','')))=0,'não duplica a mídia');
SELECT church_mg_event_delete((SELECT (x->>'id')::uuid FROM jsonb_array_elements(church_mg_events(NULL)) x WHERE x->>'title'='Culto da noite' ORDER BY x->>'starts_at' OFFSET 1 LIMIT 1), true);
SELECT pg_temp.ok((SELECT count(*)=1 FROM jsonb_array_elements(church_mg_events(NULL)) x WHERE x->>'title'='Culto da noite'),'apagar série mantém o que já passou');
RESET ROLE;
-- Atualização por ficha não troca senha de quem já tem login; CPF corrigido acompanha; inativo sai
SET LOCAL ROLE anon; INSERT INTO v SELECT 'f3', church_submit_ficha(pg_temp.ficha('Ana Souza','52998224725','(41) 99999-0001','invasor99')); RESET ROLE;
SET LOCAL ROLE authenticated; SELECT church_approve_member_form(pg_temp.g('f3')); RESET ROLE;
SELECT pg_temp.ok((SELECT encrypted_password = extensions.crypt('segredo1',encrypted_password) FROM auth.users WHERE id=pg_temp.g('uana')),'ficha nova não troca a senha existente');
UPDATE church_members SET cpf='12345678909' WHERE id=pg_temp.g('ana'); SELECT pg_temp.ok((SELECT email LIKE '12345678909@%' FROM auth.users WHERE id=pg_temp.g('uana')),'CPF corrigido muda o login');
UPDATE church_members SET status='inativo' WHERE id=pg_temp.g('ana'); SELECT pg_temp.as_user(pg_temp.g('uana'),'membro'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok(church_app_home()->>'me' IS NULL,'inativo não entra'); SELECT pg_temp.err('SELECT church_mg_boot()','líder inativo perde a gestão'); RESET ROLE;
DELETE FROM church_members WHERE id=pg_temp.g('ana'); SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM auth.users WHERE id=pg_temp.g('uana')),'excluir membro apaga o login');
ROLLBACK;
