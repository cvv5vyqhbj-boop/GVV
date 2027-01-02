-- Testes de acompanhamento, discipulado e treinamento. SÓ em banco local (ROLLBACK no fim).
\set ON_ERROR_STOP 1
\pset tuples_only on
BEGIN;
CREATE FUNCTION pg_temp.ok(c boolean, m text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'FALHOU: %', m; END IF; RAISE NOTICE 'ok  %', m; END $$;
CREATE FUNCTION pg_temp.err(q text, m text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  BEGIN EXECUTE q; EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'ok  % (%)', m, SQLERRM; RETURN; END; RAISE EXCEPTION 'FALHOU (deveria recusar): %', m; END $$;
CREATE TEMP TABLE v(k text primary key, id uuid); GRANT ALL ON v TO anon, authenticated;
CREATE FUNCTION pg_temp.g(x text) RETURNS uuid LANGUAGE sql AS $$ SELECT id FROM v WHERE k = x $$;
CREATE FUNCTION pg_temp.as_user(x text) RETURNS text LANGUAGE sql AS $$ SELECT set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.g(x), 'role','authenticated','app_metadata', CASE WHEN x='u_adm' THEN '{}'::jsonb ELSE '{"kind":"membro"}'::jsonb END)::text, true) $$;

INSERT INTO v VALUES ('u_adm', gen_random_uuid()), ('u_men', gen_random_uuid()), ('u_dis', gen_random_uuid()), ('u_out', gen_random_uuid()), ('u_lid', gen_random_uuid());
INSERT INTO auth.users(id,email,raw_app_meta_data) SELECT id, k||'@teste.x', CASE WHEN k='u_adm' THEN '{}'::jsonb ELSE '{"kind":"membro"}'::jsonb END FROM v;
ALTER TABLE profiles DISABLE TRIGGER trg_guard_profile_self_update;
UPDATE profiles SET role='secretaria_igreja', active=true, name='Secretaria Teste' WHERE email='u_adm@teste.x';
ALTER TABLE profiles ENABLE TRIGGER trg_guard_profile_self_update;
WITH n AS (INSERT INTO church_members(full_name,cpf,sex,birth_date,baptism_date,mobile,user_id) VALUES
  ('Zmentor Silva','90000000001','Masculino','1980-01-01','2000-01-01','41999990001',pg_temp.g('u_men')), ('Zdiscipulo Lima','90000000002','Masculino','2001-01-01',NULL,'41999990002',pg_temp.g('u_dis')),
  ('Zfora Reis','90000000003','Feminino','1990-01-01','2010-01-01','41999990003',pg_temp.g('u_out')), ('Zlider Costa','90000000004','Masculino','1985-01-01','2005-01-01','41999990004',pg_temp.g('u_lid')),
  ('Zaniver Souza','90000000005','Feminino',(church_today() + 2 - interval '30 years')::date,'2010-01-01','',NULL) RETURNING id, cpf)
INSERT INTO v SELECT (ARRAY['men','dis','out','lid','ani'])[right(cpf,1)::int], id FROM n;
INSERT INTO v SELECT 'mus', id FROM church_departments WHERE NOT (auto_sex <> '' OR auto_min IS NOT NULL OR auto_max IS NOT NULL) ORDER BY name LIMIT 1;
INSERT INTO church_dept_members(dept_id,member_id,role,status) VALUES (pg_temp.g('mus'),pg_temp.g('lid'),'lider','ativo'), (pg_temp.g('mus'),pg_temp.g('dis'),'membro','ativo') ON CONFLICT (dept_id,member_id) DO UPDATE SET role=excluded.role, status='ativo';
INSERT INTO church_presence_ext(member_id, day, label, source, ref) VALUES (pg_temp.g('out'), church_today() - 90, 'Teste', 'teste', 'teste-1');

-- Visitante não entra em nada
SELECT set_config('request.jwt.claims','{"role":"anon"}',true); SET LOCAL ROLE anon;
SELECT pg_temp.err('SELECT church_care_board()','anon sem acompanhamento'); SELECT pg_temp.err('SELECT church_disc_board()','anon sem discipulado'); SELECT pg_temp.err('SELECT church_app_grow()','anon sem app');
SELECT pg_temp.err('SELECT * FROM church_disc_meetings','anon não lê encontros'); SELECT pg_temp.err('SELECT church_train_list()','anon sem cursos');
RESET ROLE;

-- Discipulado
SELECT pg_temp.as_user('u_dis'); SET LOCAL ROLE authenticated;
SELECT church_app_disc_ask(true); SELECT church_app_disc_ask(true);
SELECT pg_temp.ok(church_app_grow()->'disc'->>'status' = 'pedido','membro pede discipulado');
SELECT pg_temp.err('SELECT church_disc_board()','membro não vê o quadro'); SELECT pg_temp.err('SELECT church_care_board()','membro não vê acompanhamento');
SELECT pg_temp.err(format('SELECT church_disc_save(%L)', jsonb_build_object('member_id',pg_temp.g('out'),'mentor_id',pg_temp.g('men'))),'membro não cria discipulado');
SELECT pg_temp.err('SELECT cuid_active(gen_random_uuid())','função interna fechada');
RESET ROLE; SELECT pg_temp.as_user('u_adm'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok(EXISTS (SELECT 1 FROM jsonb_array_elements(church_disc_board()->'pairs') x WHERE x->>'status'='pedido' AND x->>'member_id'=pg_temp.g('dis')::text),'equipe vê o pedido');
SELECT pg_temp.err(format('SELECT church_disc_save(%L)', jsonb_build_object('member_id',pg_temp.g('dis'),'mentor_id',pg_temp.g('dis'))),'ninguém discipula a si mesmo');
SELECT pg_temp.err(format('SELECT church_disc_save(%L)', jsonb_build_object('member_id',pg_temp.g('dis'))),'precisa de discipulador');
INSERT INTO v SELECT 'd1', church_disc_save(jsonb_build_object('member_id',pg_temp.g('dis'),'mentor_id',pg_temp.g('men'),'goal','Batismo'));
SELECT pg_temp.err(format('SELECT church_disc_save(%L)', jsonb_build_object('member_id',pg_temp.g('dis'),'mentor_id',pg_temp.g('out'))),'um discipulado aberto por pessoa');
SELECT pg_temp.ok((SELECT count(*)=1 FROM jsonb_array_elements(church_disc_board()->'pairs') x WHERE x->>'member_id'=pg_temp.g('dis')::text),'pedido virou discipulado');
RESET ROLE; SELECT pg_temp.as_user('u_men'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok(jsonb_array_length(church_app_grow()->'disciples')=1,'discipulador vê o discípulo no app');
SELECT church_disc_meet_save(jsonb_build_object('disc_id',pg_temp.g('d1'),'day',church_today(),'attended',true,'topic','Oração','next_step','Orar 10 min','private_note','SEGREDO'));
SELECT pg_temp.err(format('SELECT church_disc_meet_save(%L)', jsonb_build_object('disc_id',pg_temp.g('d1'),'day',church_today()+1,'topic','x')),'encontro no futuro');
SELECT pg_temp.ok(church_disc_page(pg_temp.g('d1'))->'meetings'->0->>'private_note'='SEGREDO','discipulador lê a anotação');
SELECT pg_temp.ok(church_disc_page(pg_temp.g('d1'))->>'stage'='em_discipulado','primeiro encontro muda a etapa');
SELECT church_disc_save(jsonb_build_object('id',pg_temp.g('d1'),'stage','pronto_batismo','status','concluido'));
SELECT pg_temp.ok(church_disc_page(pg_temp.g('d1'))->>'stage'='pronto_batismo' AND church_disc_page(pg_temp.g('d1'))->>'status'='ativo','discipulador muda etapa, mas não encerra');
RESET ROLE; SELECT pg_temp.as_user('u_dis'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok(church_disc_page(pg_temp.g('d1'))::text NOT LIKE '%SEGREDO%' AND church_disc_page(pg_temp.g('d1'))::text NOT LIKE '%private_note%' AND church_app_grow()::text NOT LIKE '%SEGREDO%','discípulo não lê a anotação reservada');
SELECT pg_temp.err(format('SELECT church_disc_meet_save(%L)', jsonb_build_object('disc_id',pg_temp.g('d1'),'day',church_today(),'topic','x')),'discípulo não lança encontro');
RESET ROLE; SELECT pg_temp.as_user('u_out'); SET LOCAL ROLE authenticated;
SELECT pg_temp.err(format('SELECT church_disc_page(%L)', pg_temp.g('d1')),'terceiro não abre o discipulado');
SELECT pg_temp.err(format('SELECT church_disc_meet_delete(%L)', (SELECT id FROM v WHERE k='d1')),'terceiro não apaga encontro');
RESET ROLE; SELECT pg_temp.as_user('u_lid'); SET LOCAL ROLE authenticated;
SELECT pg_temp.err(format('SELECT church_disc_page(%L)', pg_temp.g('d1')),'líder de departamento não lê discipulado alheio');
SELECT pg_temp.err('SELECT church_disc_board()','líder não vê o quadro');

-- Treinamento: líder só no departamento dele
SELECT pg_temp.err('SELECT church_train_save(''{"title":"Curso geral"}'')','líder não cria curso da igreja toda');
INSERT INTO v SELECT 'c1', church_train_save(jsonb_build_object('title','Curso da equipe','dept_id',pg_temp.g('mus')));
SELECT pg_temp.err(format('SELECT church_train_save(%L)', jsonb_build_object('id',pg_temp.g('c1'),'title','Curso da equipe','dept_id',pg_temp.g('mus'),'published',true)),'não publica sem aula');
SELECT church_train_lesson_save(jsonb_build_object('course_id',pg_temp.g('c1'),'title','Aula A','body','Texto A')); SELECT church_train_lesson_save(jsonb_build_object('course_id',pg_temp.g('c1'),'title','Aula B','link','https://youtu.be/x'));
SELECT pg_temp.err(format('SELECT church_train_lesson_save(%L)', jsonb_build_object('course_id',pg_temp.g('c1'),'title','Mau','link','javascript:alert(1)')),'link perigoso recusado');
INSERT INTO v SELECT 'l'||(x->>'title'), (x->>'id')::uuid FROM jsonb_array_elements(church_train_course(pg_temp.g('c1'))->'lessons') x;
SELECT church_train_lesson_move(pg_temp.g('lAula B'), true); SELECT pg_temp.ok(church_train_course(pg_temp.g('c1'))->'lessons'->0->>'title'='Aula B','ordem das aulas muda');
SELECT church_train_save(jsonb_build_object('id',pg_temp.g('c1'),'title','Curso da equipe','dept_id',pg_temp.g('mus'),'published',true));
SELECT pg_temp.err(format('SELECT church_train_person(%L,%L,''matricular'')',pg_temp.g('c1'),pg_temp.g('out')),'líder não matricula quem é de fora');
SELECT pg_temp.ok((SELECT count(*)=0 FROM jsonb_array_elements(church_train_list()->'courses') x WHERE x->>'dept_id' IS NULL),'líder não gere curso geral');
RESET ROLE; SELECT pg_temp.as_user('u_out'); SET LOCAL ROLE authenticated;
SELECT pg_temp.err(format('SELECT church_app_course(%L,true)',pg_temp.g('c1')),'curso de departamento fechado para fora');
SELECT pg_temp.err(format('SELECT church_train_course(%L)',pg_temp.g('c1')),'membro não gere curso');
SELECT pg_temp.ok((SELECT count(*)=0 FROM jsonb_array_elements(church_app_grow()->'courses')),'rascunho não aparece no app');
RESET ROLE; SELECT pg_temp.as_user('u_dis'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok(NOT (church_app_course(pg_temp.g('c1'))->'lessons'->1 ? 'body'),'texto da aula só depois de começar');
SELECT pg_temp.err(format('SELECT church_app_lesson(%L,true)',pg_temp.g('lAula A')),'precisa começar o curso');
SELECT pg_temp.ok((church_app_course(pg_temp.g('c1'),true)->>'joined')::boolean,'membro começa o curso');
SELECT church_app_lesson(pg_temp.g('lAula A'),true); SELECT pg_temp.ok(church_app_course(pg_temp.g('c1'))->>'done_at' IS NULL,'meio curso não conclui');
SELECT church_app_lesson(pg_temp.g('lAula B'),true); SELECT pg_temp.ok(church_app_course(pg_temp.g('c1'))->>'done_at' IS NOT NULL,'todas as aulas concluem o curso');
RESET ROLE; SELECT pg_temp.as_user('u_adm'); SET LOCAL ROLE authenticated;
INSERT INTO v SELECT 'c2', church_train_save(jsonb_build_object('title','Curso dois','requires',pg_temp.g('c1'),'needs_ok',true)); SELECT church_train_lesson_save(jsonb_build_object('course_id',pg_temp.g('c2'),'title','Única'));
INSERT INTO v SELECT 'lU', (church_train_course(pg_temp.g('c2'))->'lessons'->0->>'id')::uuid;
SELECT church_train_save(jsonb_build_object('id',pg_temp.g('c2'),'title','Curso dois','requires',pg_temp.g('c1'),'needs_ok',true,'published',true));
SELECT pg_temp.err(format('SELECT church_train_save(%L)', jsonb_build_object('id',pg_temp.g('c1'),'title','Curso um','requires',pg_temp.g('c2'))),'pré-requisito em círculo');
SELECT church_train_person(pg_temp.g('c2'),pg_temp.g('men'),'matricular'); SELECT church_train_roll(pg_temp.g('lU'), ARRAY[pg_temp.g('men'),pg_temp.g('out')]);
SELECT pg_temp.ok((SELECT x->>'done_at' IS NULL AND jsonb_array_length(x->'did')=1 FROM jsonb_array_elements(church_train_course(pg_temp.g('c2'))->'people') x),'chamada marca só matriculado e espera confirmação');
SELECT church_train_person(pg_temp.g('c2'),pg_temp.g('men'),'concluir'); SELECT pg_temp.ok((church_train_course(pg_temp.g('c2'))->'people'->0->>'done_at') IS NOT NULL,'equipe confirma conclusão');
SELECT pg_temp.err(format('SELECT church_train_delete(%L)',pg_temp.g('c2')),'não apaga curso com gente'); SELECT pg_temp.ok(church_train_dept(pg_temp.g('c2'),pg_temp.g('mus'))>=2,'matricula departamento inteiro');
RESET ROLE; SELECT pg_temp.as_user('u_out'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok((SELECT (x->>'locked')::boolean FROM jsonb_array_elements(church_app_grow()->'courses') x WHERE x->>'title'='Curso dois'),'curso com pré-requisito aparece trancado');
SELECT pg_temp.err(format('SELECT church_app_course(%L,true)',pg_temp.g('c2')),'não fura pré-requisito');

-- Acompanhamento
RESET ROLE; SELECT pg_temp.as_user('u_adm'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok(EXISTS (SELECT 1 FROM jsonb_array_elements(church_care_board()->'people') x WHERE x->>'k'='ausente' AND x->>'id'=pg_temp.g('out')::text),'ausente aparece para cuidar');
SELECT pg_temp.ok((SELECT (x->>'bday')::int=2 FROM jsonb_array_elements(church_care_board()->'people') x WHERE x->>'k'='aniversario' AND x->>'id'=pg_temp.g('ani')::text),'aniversário em 2 dias');
SELECT pg_temp.err(format('SELECT church_care_task_save(%L)', jsonb_build_object('member_id',pg_temp.g('out'),'reason','x','due',church_today()-1)),'prazo no passado');
SELECT pg_temp.ok((church_care_task_save(jsonb_build_object('member_id',pg_temp.g('out'),'assignee_id',pg_temp.g('men'),'reason','Ligar','due',church_today()))->>'assignee_app')::boolean,'tarefa passada a alguém com app');
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM jsonb_array_elements(church_care_board()->'people') x WHERE x->>'k'='ausente' AND x->>'id'=pg_temp.g('out')::text),'com tarefa aberta sai da lista');
INSERT INTO v SELECT 't1', (x->>'id')::uuid FROM jsonb_array_elements(church_care_board()->'tasks') x WHERE x->>'member_id'=pg_temp.g('out')::text;
RESET ROLE; SELECT pg_temp.as_user('u_dis'); SET LOCAL ROLE authenticated;
SELECT pg_temp.err(format('SELECT church_care_task_done(%L,''ligacao'','''')',pg_temp.g('t1')),'outro membro não fecha a tarefa');
SELECT pg_temp.err(format('SELECT church_care_task_save(%L)', jsonb_build_object('member_id',pg_temp.g('out'),'reason','x','due',church_today())),'membro não cria tarefa');
SELECT pg_temp.err(format('SELECT church_member_journey(%L)',pg_temp.g('out')),'membro não vê caminhada alheia');
RESET ROLE; SELECT pg_temp.as_user('u_men'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok(jsonb_array_length(church_app_grow()->'tasks')=1,'responsável vê no app'); SELECT church_care_task_back(pg_temp.g('t1'),'viajando'); SELECT pg_temp.ok(jsonb_array_length(church_app_grow()->'tasks')=0,'devolveu a tarefa');
RESET ROLE; SELECT pg_temp.as_user('u_adm'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok((SELECT x->>'returned' LIKE '%viajando%' FROM jsonb_array_elements(church_care_board()->'tasks') x WHERE x->>'id'=pg_temp.g('t1')::text),'equipe vê que foi devolvida');
SELECT church_care_task_save(jsonb_build_object('id',pg_temp.g('t1'),'assignee_id',pg_temp.g('men'),'reason','Ligar','due',church_today()));
RESET ROLE; SELECT pg_temp.as_user('u_men'); SET LOCAL ROLE authenticated; SELECT church_care_task_done(pg_temp.g('t1'),'ligacao','Conversamos'); SELECT pg_temp.err(format('SELECT church_care_task_done(%L,''ligacao'','''')',pg_temp.g('t1')),'não fecha duas vezes');
RESET ROLE; SELECT pg_temp.as_user('u_adm'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok(church_member_extra(pg_temp.g('out'))->'care'->0->>'note'='Conversamos','contato entrou no histórico');
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM jsonb_array_elements(church_care_board()->'people') x WHERE x->>'k'='ausente' AND x->>'id'=pg_temp.g('out')::text),'quem foi cuidado há pouco não volta à lista');
SELECT pg_temp.ok(church_member_journey(pg_temp.g('dis'))->'disc'->>'mentor'='Zmentor Silva' AND jsonb_array_length(church_member_journey(pg_temp.g('dis'))->'courses')=2,'caminhada do membro');
SELECT church_disc_save(jsonb_build_object('id',pg_temp.g('d1'),'mentor_id',pg_temp.g('men'),'status','concluido','stage','integrado')); SELECT pg_temp.ok(church_disc_page(pg_temp.g('d1'))->>'ended_on'=church_today()::text,'equipe conclui');
SELECT pg_temp.err(format('SELECT church_disc_delete(%L)',pg_temp.g('d1')),'não apaga com encontros');
RESET ROLE;
ROLLBACK;
