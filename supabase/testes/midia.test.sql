-- Testes da mídia integrada. SÓ em banco local de teste (ROLLBACK no fim).
\set ON_ERROR_STOP 1
\pset tuples_only on
BEGIN;
CREATE FUNCTION pg_temp.ok(c boolean, m text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'FALHOU: %', m; END IF; RAISE NOTICE 'ok  %', m; END $$;
CREATE FUNCTION pg_temp.err(q text, m text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  BEGIN EXECUTE q; EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'ok  % (%)', m, SQLERRM; RETURN; END; RAISE EXCEPTION 'FALHOU (deveria recusar): %', m; END $$;
CREATE FUNCTION pg_temp.n(q text) RETURNS int LANGUAGE plpgsql AS $$ DECLARE n int; BEGIN EXECUTE q; GET DIAGNOSTICS n = ROW_COUNT; RETURN n; END $$;
CREATE FUNCTION pg_temp.go(k text) RETURNS void LANGUAGE sql AS $$ SELECT set_config('request.jwt.claims', jsonb_build_object('sub', md5(k)::uuid, 'role','authenticated','app_metadata', CASE WHEN k LIKE 'm%' THEN '{"kind":"membro"}'::jsonb ELSE '{}'::jsonb END)::text, true) $$;
CREATE FUNCTION pg_temp.u(k text) RETURNS uuid LANGUAGE sql AS $$ SELECT md5(k)::uuid $$;
INSERT INTO auth.users(id,email) SELECT md5(k)::uuid, k||'@x.com' FROM unnest(ARRAY['adm','pastor','sec','coord']) k;
ALTER TABLE profiles DISABLE TRIGGER trg_guard_profile_self_update;
UPDATE profiles SET active=true, role=CASE split_part(email,'@',1) WHEN 'adm' THEN 'super_admin' WHEN 'pastor' THEN 'pastor' ELSE 'secretaria_igreja' END WHERE email LIKE '%@x.com';
ALTER TABLE profiles ENABLE TRIGGER trg_guard_profile_self_update;
INSERT INTO auth.users(id,email,raw_app_meta_data) SELECT md5(k)::uuid, k||'@membro.cadastroadveccuritiba.site','{"kind":"membro"}' FROM unnest(ARRAY['mana','mbru','mcai','mdan']) k;
INSERT INTO church_members(id,full_name,cpf,mobile,email,user_id) VALUES (pg_temp.u('mana'),'Ana Souza','52998224725','(41) 99999-0001','ana@z.com',pg_temp.u('mana')),(pg_temp.u('mbru'),'Bruno Lima','11144477735','(41) 99999-0002','bru@z.com',pg_temp.u('mbru')),
 (pg_temp.u('mcai'),'Caio Reis','12345678909','(41) 99999-0003','caio@z.com',pg_temp.u('mcai')),(pg_temp.u('mdan'),'Dani Melo','98765432100','(41) 99999-0004','dani@z.com',pg_temp.u('mdan'));
INSERT INTO church_dept_members(dept_id,member_id,role,status) SELECT id, pg_temp.u('mcai'),'lider','ativo' FROM church_departments WHERE church_norm(name)='musica';

-- ADM importa (sem senha; repetir não duplica nem dobra XP)
SELECT pg_temp.go('sec'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok(NOT midia_is_staff(),'secretaria comum não é equipe da mídia'); SELECT pg_temp.ok((SELECT count(*)=0 FROM midia_departments),'e não lê nada de lá'); SELECT pg_temp.err('SELECT midia_import(''{}'')','nem importa');
SELECT pg_temp.go('adm');
CREATE TEMP TABLE imp AS SELECT jsonb_build_object(
 'departments', jsonb_build_array(jsonb_build_object('id',pg_temp.u('dj'),'name','Música','password','naovem')),
 'volunteers', jsonb_build_array(jsonb_build_object('id',pg_temp.u('va'),'name','Ana Souza','whatsapp','5541999990001','areas',jsonb_build_array('video'),'status','ativo','xp',120,'level',2,'qualified_roles',jsonb_build_array('camera1'),'password_hash','x'),
   jsonb_build_object('id',pg_temp.u('vz'),'name','Zeca Sem Cadastro','whatsapp','5541988887777','areas',jsonb_build_array('video'),'status','ativo','xp',0,'level',1,'qualified_roles',jsonb_build_array())),
 'events', jsonb_build_array(jsonb_build_object('id',pg_temp.u('e1'),'event_date',church_today()-3,'title','Culto passado','areas_needed',jsonb_build_array('video')),jsonb_build_object('id',pg_temp.u('e2'),'event_date',church_today(),'title','Culto de hoje','areas_needed',jsonb_build_array('video')),jsonb_build_object('id',pg_temp.u('e3'),'event_date',church_today()+4,'title','Culto que vem','areas_needed',jsonb_build_array('video'))),
 'event_signups', jsonb_build_array(jsonb_build_object('id',pg_temp.u('s1'),'event_id',pg_temp.u('e1'),'volunteer_id',pg_temp.u('va'),'area','video','status','confirmado','attended_at',now()),jsonb_build_object('id',pg_temp.u('s3'),'event_id',pg_temp.u('e3'),'volunteer_id',pg_temp.u('va'),'area','video','role','camera1','status','confirmado')),
 'requests', jsonb_build_array(jsonb_build_object('id',pg_temp.u('r1'),'department','Música','department_id',pg_temp.u('dj'),'title','Arte do retiro','service_types',jsonb_build_array('arte'),'status','pendente')),
 'feedbacks', jsonb_build_array(jsonb_build_object('id',pg_temp.u('f1'),'volunteer_id',pg_temp.u('va'),'rating',5))) j;
SELECT pg_temp.ok((SELECT (midia_import(j)->>'ligados')::int=1 FROM imp),'importa e liga a Ana ao cadastro de membro');
SELECT pg_temp.ok((SELECT (midia_import(j)->>'volunteers')::int=0 FROM imp),'repetir não duplica');
SELECT pg_temp.ok((SELECT xp=120 AND level=2 AND member_id=pg_temp.u('mana') FROM midia_volunteers WHERE id=pg_temp.u('va')),'XP veio igual, sem somar de novo');
SELECT pg_temp.ok((SELECT member_id IS NULL FROM midia_volunteers WHERE id=pg_temp.u('vz')),'quem não tem cadastro fica sem ligação');
SELECT pg_temp.ok((SELECT church_dept_id IS NOT NULL AND id=pg_temp.u('dj') FROM midia_departments WHERE name='Música'),'departamento ligado ao da igreja, com o id antigo');
SELECT pg_temp.ok(midia_boot()->'admin'->>'role'='super_admin','ADM geral entra como equipe');
SELECT pg_temp.go('pastor'); SELECT pg_temp.ok(midia_boot()->'admin'->>'role'='super_admin','pastor também');
RESET ROLE; SELECT pg_temp.ok((SELECT count(*)=1 FROM church_presence_ext WHERE source='midia' AND member_id=pg_temp.u('mana') AND day=church_today()-3),'quem serviu conta como presente no Radar');
SELECT pg_temp.ok(EXISTS(SELECT 1 FROM church_dept_members x JOIN church_departments d ON d.id=x.dept_id WHERE church_norm(d.name)='midia' AND x.member_id=pg_temp.u('mana') AND x.status='ativo'),'e entrou no departamento Mídia');

-- Voluntária
SELECT pg_temp.go('mana'); SET LOCAL ROLE authenticated;
SELECT pg_temp.ok(midia_boot()->>'volunteer_status'='ativo' AND midia_boot()->'admin'='null','voluntária entra só como voluntária');
SELECT pg_temp.ok(jsonb_array_length(midia_my_shifts()->'shifts')=1,'app do membro mostra a escala dela');
SELECT pg_temp.ok((SELECT count(*)=0 FROM midia_requests),'não vê pedidos'); SELECT pg_temp.ok((SELECT count(*)=0 FROM midia_admins),'nem a equipe');
SELECT pg_temp.ok((SELECT count(*)=1 FROM midia_volunteers),'tabela: só a própria linha');
SELECT pg_temp.ok((SELECT bool_and(NOT x ? 'whatsapp' AND NOT x ? 'notes') FROM jsonb_array_elements(midia_team()) x WHERE x->>'name' LIKE 'Zeca%'),'telefone do colega escondido');
UPDATE midia_volunteers SET xp=9999, status='inativo', areas='{telao}', hobby='violão' WHERE id=pg_temp.u('va');
SELECT pg_temp.ok((SELECT xp=120 AND status='ativo' AND areas='{video}' AND hobby='violão' FROM midia_volunteers WHERE id=pg_temp.u('va')),'só muda o que é dela');
SELECT pg_temp.err($q$INSERT INTO midia_xp_ledger(volunteer_id,points,reason,source) VALUES (pg_temp.u('va'),500,'x','escala')$q$,'não se dá XP');
SELECT pg_temp.err($q$INSERT INTO midia_event_signups(event_id,volunteer_id,area) VALUES (pg_temp.u('e2'),pg_temp.u('vz'),'video')$q$,'não escala outro');
INSERT INTO midia_event_signups(id,event_id,volunteer_id,area,status,attended_at) VALUES (pg_temp.u('s2'),pg_temp.u('e2'),pg_temp.u('va'),'video','confirmado',now());
SELECT pg_temp.ok((SELECT status='proposto' AND attended_at IS NULL FROM midia_event_signups WHERE id=pg_temp.u('s2')),'pedido de vaga entra como proposto');
SELECT pg_temp.err($q$UPDATE midia_event_signups SET checked_in_at=now() WHERE id=pg_temp.u('s3')$q$,'check-in só no dia');
UPDATE midia_event_signups SET volunteer_confirmed_at=now() WHERE id=pg_temp.u('s3');
SELECT pg_temp.ok((SELECT xp=130 FROM midia_volunteers WHERE id=pg_temp.u('va')),'confirmar antes dá 10 de XP');
SELECT pg_temp.err($q$INSERT INTO midia_scale_swaps(signup_id,event_id,area,from_volunteer_id) VALUES (pg_temp.u('s3'),pg_temp.u('e2'),'video',pg_temp.u('va'))$q$,'troca com evento trocado é recusada');
INSERT INTO midia_scale_swaps(id,signup_id,event_id,area,role,from_volunteer_id) VALUES (pg_temp.u('t1'),pg_temp.u('s3'),pg_temp.u('e3'),'video','camera1',pg_temp.u('va'));
SELECT pg_temp.err(format('SELECT midia_take_swap(%L)',pg_temp.u('t1')),'não assume a própria troca');
SELECT pg_temp.err('SELECT midia_admin_save(NULL,''52998224725'',''Ana'',''super_admin'',''{}'')','não se promove');
SELECT pg_temp.err($q$INSERT INTO midia_admins(user_id,name,username,role) VALUES (pg_temp.u('mana'),'A','a','super_admin')$q$,'nem pela tabela');
INSERT INTO midia_forum_posts(author_id,author_name,author_type,body) VALUES (pg_temp.u('va')::text,'Pastor','admin','oi');
SELECT pg_temp.ok((SELECT author_name='Ana Souza' AND author_type='volunteer' FROM midia_forum_posts),'não escreve no fórum com nome de outro');
SELECT pg_temp.ok((SELECT count(*)=0 FROM church_members),'segue sem ler o banco de membros');

-- Novo voluntário
SELECT pg_temp.go('mbru'); SELECT pg_temp.ok((SELECT count(*)=0 FROM midia_events),'membro de fora não vê escala'); SELECT midia_join(ARRAY['video']);
SELECT pg_temp.ok(midia_boot()->>'volunteer_status'='pendente','pedido fica pendente'); SELECT pg_temp.ok((SELECT count(*)=0 FROM midia_events),'e ainda não vê nada');
SELECT pg_temp.ok(pg_temp.n($q$UPDATE midia_volunteers SET status='ativo'$q$)=0,'não se aprova sozinho');
SELECT pg_temp.go('adm'); UPDATE midia_volunteers SET status='ativo', qualified_roles='{camera1}' WHERE member_id=pg_temp.u('mbru');
SELECT pg_temp.go('mbru'); SELECT midia_take_swap(pg_temp.u('t1'));
SELECT pg_temp.ok((SELECT v.member_id=pg_temp.u('mbru') AND s.status='confirmado' AND s.volunteer_confirmed_at IS NULL FROM midia_event_signups s JOIN midia_volunteers v ON v.id=s.volunteer_id WHERE s.id=pg_temp.u('s3')),'colega habilitado assume a vaga');
SELECT pg_temp.err(format('SELECT midia_take_swap(%L)',pg_temp.u('t1')),'vaga não é assumida duas vezes');

-- Líder de departamento
SELECT pg_temp.go('mcai'); SELECT pg_temp.ok(jsonb_array_length(midia_boot()->'departments')=1 AND midia_boot()->>'volunteer' IS NULL,'líder da Música entra pelo departamento');
SELECT pg_temp.ok((SELECT count(*)=1 FROM midia_requests),'vê os pedidos da Música');
INSERT INTO midia_requests(id,department,department_id,title,status) VALUES (pg_temp.u('r2'),'Falso',pg_temp.u('dj'),'Convite','concluido');
SELECT pg_temp.ok((SELECT department='Música' AND status='pendente' FROM midia_requests WHERE id=pg_temp.u('r2')),'pedido nasce pendente e com o nome certo');
SELECT pg_temp.err($q$INSERT INTO midia_requests(department_id,title) SELECT id,'x' FROM midia_departments WHERE name<>'Música' LIMIT 1$q$,'não pede por outro departamento');
SELECT pg_temp.ok((SELECT count(*)=0 FROM midia_events) AND midia_team()='[]'::jsonb,'não vê escala nem time');
SELECT pg_temp.go('mdan'); SELECT pg_temp.ok((SELECT count(*)=0 FROM midia_requests) AND midia_boot()->'departments'='[]'::jsonb,'membro comum não vê pedidos');

-- Coordenador
SELECT pg_temp.go('adm'); SELECT midia_admin_save(NULL,'coord@x.com','Coordenadora','coordinator',ARRAY['video']); SELECT pg_temp.err('SELECT midia_admin_save(NULL,''nao@existe.com'',''X'',''coordinator'',''{}'')','login inexistente é recusado');
SELECT pg_temp.go('coord'); SELECT pg_temp.ok(midia_boot()->'admin'->>'role'='coordinator' AND midia_is_staff(),'coordenadora entra na equipe');
SELECT pg_temp.err('SELECT midia_admin_save(NULL,''coord@x.com'',''C'',''super_admin'',''{}'')','coordenadora não vira geral'); SELECT pg_temp.ok(pg_temp.n('UPDATE midia_gamif_config SET level_base=1')=0,'nem mexe nas regras de XP');
UPDATE midia_event_signups SET status='confirmado' WHERE id=pg_temp.u('s2'); UPDATE midia_event_signups SET attended_at=now(), attended_by='Coord' WHERE id=pg_temp.u('s2');
SELECT pg_temp.ok((SELECT xp=180 FROM midia_volunteers WHERE id=pg_temp.u('va')),'presença dá 50 de XP');
UPDATE midia_event_signups SET attended_at=NULL WHERE id=pg_temp.u('s2'); UPDATE midia_event_signups SET attended_at=now() WHERE id=pg_temp.u('s2');
SELECT pg_temp.ok((SELECT xp=180 FROM midia_volunteers WHERE id=pg_temp.u('va')),'desmarcar e marcar de novo não some nem dobra XP');
SELECT pg_temp.ok(pg_temp.n('DELETE FROM midia_xp_ledger')=0,'histórico de XP não se apaga');

-- Arquivos e visitante
SELECT pg_temp.go('mdan'); SELECT pg_temp.err($q$INSERT INTO storage.objects(bucket_id,name) VALUES ('midia','x.jpg')$q$,'membro de fora não sobe arquivo na mídia');
SELECT pg_temp.go('mana'); INSERT INTO storage.objects(bucket_id,name) VALUES ('midia','a.jpg'); SELECT pg_temp.err($q$INSERT INTO storage.objects(bucket_id,name) VALUES ('outro','a.jpg')$q$,'voluntária só sobe no lugar da mídia');
RESET ROLE; SET LOCAL ROLE anon; SELECT set_config('request.jwt.claims','{"role":"anon"}',true);
SELECT pg_temp.err('SELECT * FROM midia_volunteers','visitante não lê voluntários'); SELECT pg_temp.err('SELECT midia_boot()','nem chama funções'); RESET ROLE;
ROLLBACK;
