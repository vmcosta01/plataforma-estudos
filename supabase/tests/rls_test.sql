-- SPEC 1.4 e 1.8 — Testes de acesso. Rodar contra um banco com as migrações e o seed aplicados:
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/rls_test.sql
-- Tudo roda numa transação e é desfeito no final. Qualquer falha aborta com erro.

begin;

-- ===== Ajudantes (temporários) =====
-- Exige recusa com o código esperado: 42501 permissão, 23514 regra, 23503 vínculo, 23505 repetido.
create function pg_temp.deve_negar(rotulo text, esperado text, comando text) returns void
language plpgsql as $$
begin
  begin
    execute comando;
  exception when others then
    if sqlstate = esperado then return; end if;
    raise exception 'FALHA %: esperava recusa %, veio % (%)', rotulo, esperado, sqlstate, sqlerrm;
  end;
  raise exception 'FALHA %: comando foi aceito', rotulo;
end $$;

-- Exige que o comando altere exatamente n linhas.
create function pg_temp.deve_afetar(rotulo text, n int, comando text) returns void
language plpgsql as $$
declare feitas int;
begin
  execute comando;
  get diagnostics feitas = row_count;
  if feitas <> n then raise exception 'FALHA %: esperava % linha(s), veio %', rotulo, n, feitas; end if;
end $$;

create function pg_temp.deve_ser(rotulo text, condicao boolean) returns void
language plpgsql as $$
begin
  if condicao is not true then raise exception 'FALHA %', rotulo; end if;
end $$;

create function pg_temp.entrar_como(letra text) returns text
language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', '00000000-0000-0000-0000-00000000000' || letra, 'role', 'authenticated')::text, true)
$$;

-- ===== Dados: alunos A e B, revisores C e D =====
insert into auth.users (id, raw_user_meta_data) values
  ('00000000-0000-0000-0000-00000000000a', '{"nome":"Aluno A"}'),
  ('00000000-0000-0000-0000-00000000000b', '{"nome":"Aluno B"}'),
  ('00000000-0000-0000-0000-00000000000c', '{"nome":"Revisor C"}'),
  ('00000000-0000-0000-0000-00000000000d', '{"nome":"Revisor D"}');
update public.perfil set papel = 'revisor'
 where id in ('00000000-0000-0000-0000-00000000000c', '00000000-0000-0000-0000-00000000000d');

-- Critério SPEC 1.3: perfil criado pelo trigger com papel aluno
select pg_temp.deve_ser('perfil do aluno A criado com papel aluno',
  (select papel = 'aluno' from public.perfil where id = '00000000-0000-0000-0000-00000000000a'));

insert into public.matricula (id, usuario_id, concurso_id)
  select ('10000000-0000-0000-0000-00000000000' || l)::uuid, ('00000000-0000-0000-0000-00000000000' || l)::uuid, c.id
  from public.concurso c, unnest(array['a', 'b']) l where c.slug = 'banestes-2026-tecnico-bancario';
insert into public.bloco_plano (id, matricula_id, data, tipo, minutos) values
  ('40000000-0000-0000-0000-00000000000b', '10000000-0000-0000-0000-00000000000b', '2026-12-15', 'teoria', 40);
insert into public.sessao (id, matricula_id) values
  ('50000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-00000000000a'),
  ('50000000-0000-0000-0000-00000000000b', '10000000-0000-0000-0000-00000000000b');
insert into public.simulado (id, matricula_id) values
  ('30000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-00000000000a'),
  ('30000000-0000-0000-0000-00000000000b', '10000000-0000-0000-0000-00000000000b');
insert into public.notificacao (id, matricula_id, tipo, titulo, corpo, agendada_para) values
  ('60000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-00000000000a', 'revisao', 't', 'c', now()),
  ('60000000-0000-0000-0000-00000000000b', '10000000-0000-0000-0000-00000000000b', 'revisao', 't', 'c', now());
insert into public.dispositivo (usuario_id, plataforma, push_token) values
  ('00000000-0000-0000-0000-00000000000b', 'web', 'token-b');

-- Questões sem autor (geradas pelo servidor). 1 fica em rascunho; 2 e 3 serão publicadas pelo revisor C.
insert into public.questao (id, topico_id, enunciado, alternativas, fonte, fonte_versao_em)
  select ('20000000-0000-0000-0000-00000000000' || n)::uuid, t.id, 'Questão ' || n,
         '[{"letra":"A","texto":"a"},{"letra":"B","texto":"b"}]', 'Lei de teste, art. 1º', '2026-10-15'
  from (select id from public.topico limit 1) t, unnest(array['1', '2', '3']) n;
insert into public.questao_gabarito (questao_id, gabarito, comentario, trecho_fonte)
  select id, 'B', '{"A":"errada"}', 'Art. 1º Texto de teste.' from public.questao;

-- ===== Como revisor: publicação =====
set local role authenticated;
select pg_temp.entrar_como('c');

select pg_temp.deve_ser('revisor lê gabarito', (select count(*) = 3 from public.questao_gabarito));

-- Tenta registrar outra pessoa e outra data: o banco grava quem está logado, agora.
select pg_temp.deve_afetar('revisor publica', 2, $q$
  update public.questao set status = 'publicada', revisor_id = '00000000-0000-0000-0000-00000000000a',
    revisada_em = '2020-01-01' where enunciado in ('Questão 2', 'Questão 3') $q$);
select pg_temp.deve_ser('publicação registra o revisor logado e a hora real', (
  select bool_and(revisor_id = '00000000-0000-0000-0000-00000000000c' and revisada_em = now())
  from public.questao where status = 'publicada'));

-- Autor não publica a própria questão, nem fingindo que ela é de outra pessoa.
insert into public.questao (id, topico_id, enunciado, alternativas, fonte, fonte_versao_em, autor_id)
  select '20000000-0000-0000-0000-000000000004', id, 'Do revisor C', '[{"letra":"A","texto":"a"}]', 'Lei', '2026-10-15',
         '00000000-0000-0000-0000-00000000000a' from public.topico limit 1;
insert into public.questao_gabarito (questao_id, gabarito, trecho_fonte)
  values ('20000000-0000-0000-0000-000000000004', 'A', 'Trecho.');
select pg_temp.deve_ser('autor é o usuário logado', (
  select autor_id = '00000000-0000-0000-0000-00000000000c'
  from public.questao where id = '20000000-0000-0000-0000-000000000004'));
select pg_temp.deve_negar('autor publica a própria questão', '23514', $q$
  update public.questao set status = 'publicada' where id = '20000000-0000-0000-0000-000000000004' $q$);
select pg_temp.deve_negar('autor troca a autoria para publicar', '23514', $q$
  update public.questao set status = 'publicada', autor_id = null
   where id = '20000000-0000-0000-0000-000000000004' $q$);
select pg_temp.entrar_como('d');
select pg_temp.deve_afetar('outro revisor publica', 1, $q$
  update public.questao set status = 'publicada' where id = '20000000-0000-0000-0000-000000000004' $q$);
select pg_temp.deve_afetar('revisor suspende', 1, $q$
  update public.questao set status = 'suspensa' where id = '20000000-0000-0000-0000-000000000004' $q$);

-- Requisitos para publicar: cada caso tira um só requisito da questão 1, que continua em rascunho.
select pg_temp.deve_negar('publica sem fonte', '23514', $q$
  update public.questao set status = 'publicada', fonte = ' ' where id = '20000000-0000-0000-0000-000000000001' $q$);
select pg_temp.deve_negar('publica sem versão da fonte', '23514', $q$
  update public.questao set status = 'publicada', fonte_versao_em = null
   where id = '20000000-0000-0000-0000-000000000001' $q$);
select pg_temp.deve_negar('publica questão real sem o cargo da prova', '23514', $q$
  update public.questao set status = 'publicada', origem = 'real', banca = 'FCC', ano = 2024, orgao = 'X'
   where id = '20000000-0000-0000-0000-000000000001' $q$);
select pg_temp.deve_negar('publica com gabarito fora das alternativas', '23514', $q$
  update public.questao set status = 'publicada', alternativas = '[{"letra":"A","texto":"a"}]'
   where id = '20000000-0000-0000-0000-000000000001' $q$);
select pg_temp.deve_negar('insere questão já publicada, sem gabarito', '23514', $q$
  insert into public.questao (topico_id, enunciado, alternativas, fonte, fonte_versao_em, status)
    select id, 'x', '[{"letra":"A","texto":"a"}]', 'Lei', '2026-10-15', 'publicada' from public.topico limit 1 $q$);
update public.questao_gabarito set trecho_fonte = null where questao_id = '20000000-0000-0000-0000-000000000001';
select pg_temp.deve_negar('publica questão gerada sem trecho da fonte', '23514', $q$
  update public.questao set status = 'publicada' where id = '20000000-0000-0000-0000-000000000001' $q$);

-- Questão publicada não muda por baixo do aluno.
select pg_temp.deve_negar('altera enunciado de questão publicada', '23514', $q$
  update public.questao set enunciado = 'outro' where id = '20000000-0000-0000-0000-000000000002' $q$);
select pg_temp.deve_negar('altera gabarito de questão publicada', '23514', $q$
  update public.questao_gabarito set gabarito = 'A' where questao_id = '20000000-0000-0000-0000-000000000002' $q$);
select pg_temp.deve_negar('apaga gabarito de questão publicada', '23514', $q$
  delete from public.questao_gabarito where questao_id = '20000000-0000-0000-0000-000000000002' $q$);

-- Revisor enxerga rascunhos, mas nem ele responde questão não publicada.
insert into public.matricula (id, usuario_id, concurso_id)
  select '10000000-0000-0000-0000-00000000000d', '00000000-0000-0000-0000-00000000000d', id from public.concurso limit 1;
select pg_temp.deve_negar('revisor responde rascunho', '42501', $q$
  insert into public.resposta (matricula_id, questao_id, escolhida)
    values ('10000000-0000-0000-0000-00000000000d', '20000000-0000-0000-0000-000000000001', 'A') $q$);

-- ===== Como aluno A: dados do aluno B =====
select pg_temp.entrar_como('a');

select pg_temp.deve_ser('A só lê a própria matrícula', (select count(*) = 1 from public.matricula));
select pg_temp.deve_ser('A só lê o próprio perfil', (select count(*) = 1 from public.perfil));
select pg_temp.deve_ser('A não lê plano de B', (select count(*) = 0 from public.bloco_plano));
select pg_temp.deve_ser('A só lê as próprias sessões', (select count(*) = 1 from public.sessao));
select pg_temp.deve_ser('A só lê os próprios simulados', (select count(*) = 1 from public.simulado));
select pg_temp.deve_ser('A só lê os próprios avisos', (select count(*) = 1 from public.notificacao));
select pg_temp.deve_ser('A não lê dispositivo de B', (select count(*) = 0 from public.dispositivo));

select pg_temp.deve_negar('A cria matrícula para B', '42501', $q$
  insert into public.matricula (usuario_id, concurso_id)
    select '00000000-0000-0000-0000-00000000000b', id from public.concurso limit 1 $q$);
select pg_temp.deve_negar('A cria bloco no plano de B', '42501', $q$
  insert into public.bloco_plano (matricula_id, data, tipo, minutos)
    values ('10000000-0000-0000-0000-00000000000b', '2026-12-20', 'teoria', 10) $q$);
select pg_temp.deve_negar('A cria sessão para B', '42501', $q$
  insert into public.sessao (matricula_id) values ('10000000-0000-0000-0000-00000000000b') $q$);
select pg_temp.deve_negar('A cria simulado para B', '42501', $q$
  insert into public.simulado (matricula_id) values ('10000000-0000-0000-0000-00000000000b') $q$);
select pg_temp.deve_negar('A cria resposta para B', '42501', $q$
  insert into public.resposta (matricula_id, questao_id, escolhida)
    values ('10000000-0000-0000-0000-00000000000b', '20000000-0000-0000-0000-000000000002', 'A') $q$);
select pg_temp.deve_negar('A cria aviso', '42501', $q$
  insert into public.notificacao (matricula_id, tipo, titulo, corpo, agendada_para)
    values ('10000000-0000-0000-0000-00000000000a', 'revisao', 't', 'c', now()) $q$);
select pg_temp.deve_negar('A cria dispositivo para B', '42501', $q$
  insert into public.dispositivo (usuario_id, plataforma, push_token)
    values ('00000000-0000-0000-0000-00000000000b', 'web', 'x') $q$);

select pg_temp.deve_afetar('A altera matrícula de B', 0, $q$
  update public.matricula set polo = 'x' where usuario_id <> '00000000-0000-0000-0000-00000000000a' $q$);
select pg_temp.deve_afetar('A altera perfil de B', 0, $q$
  update public.perfil set nome = 'x' where id <> '00000000-0000-0000-0000-00000000000a' $q$);
select pg_temp.deve_afetar('A altera plano de B', 0, 'update public.bloco_plano set minutos = 1');
select pg_temp.deve_afetar('A altera sessão de B', 0, $q$
  update public.sessao set minutos_estudados = 1 where id = '50000000-0000-0000-0000-00000000000b' $q$);
select pg_temp.deve_afetar('A marca aviso de B como lido', 0, $q$
  update public.notificacao set lida_em = now() where id = '60000000-0000-0000-0000-00000000000b' $q$);
select pg_temp.deve_afetar('A marca o próprio aviso como lido', 1, $q$
  update public.notificacao set lida_em = now() where id = '60000000-0000-0000-0000-00000000000a' $q$);
select pg_temp.deve_negar('A muda o texto de aviso', '42501', $q$ update public.notificacao set titulo = 'x' $q$);
select pg_temp.deve_afetar('A altera dispositivo de B', 0, $q$ update public.dispositivo set push_token = 'x' $q$);

select pg_temp.deve_afetar('A apaga matrícula de B', 0, $q$
  delete from public.matricula where usuario_id <> '00000000-0000-0000-0000-00000000000a' $q$);
select pg_temp.deve_afetar('A apaga perfil', 0, 'delete from public.perfil');
select pg_temp.deve_afetar('A apaga plano de B', 0, 'delete from public.bloco_plano');
select pg_temp.deve_afetar('A apaga sessão de B', 0, $q$
  delete from public.sessao where id = '50000000-0000-0000-0000-00000000000b' $q$);
select pg_temp.deve_afetar('A apaga aviso', 0, 'delete from public.notificacao');
select pg_temp.deve_afetar('A apaga dispositivo de B', 0, 'delete from public.dispositivo');

-- Papel e catálogo
select pg_temp.deve_negar('A troca o próprio papel', '42501', $q$
  update public.perfil set papel = 'admin' where id = '00000000-0000-0000-0000-00000000000a' $q$);
select pg_temp.deve_ser('A lê as 9 disciplinas', (select count(*) = 9 from public.disciplina));
select pg_temp.deve_negar('A insere concurso', '42501', $q$
  insert into public.concurso (slug, nome, cargo, banca, data_prova, alternativas_por_questao, duracao_minutos,
    questoes_gerais, peso_gerais, questoes_especificos, peso_especificos, nota_minima, fonte)
    values ('x', 'x', 'x', 'x', '2027-01-01', 5, 60, 1, 1, 1, 1, 6, 'x') $q$);

-- ===== Como aluno A: questões, respostas e notas =====
select pg_temp.deve_ser('A só lê questões publicadas', (
  select count(*) = 2 and bool_and(status = 'publicada') from public.questao));
select pg_temp.deve_ser('A não lê gabarito antes de responder', (select count(*) = 0 from public.questao_gabarito));
select pg_temp.deve_negar('A cria questão', '42501', $q$
  insert into public.questao (topico_id, enunciado, alternativas) select id, 'x', '[]' from public.topico limit 1 $q$);
select pg_temp.deve_negar('A cria gabarito', '42501', $q$
  insert into public.questao_gabarito (questao_id, gabarito) values ('20000000-0000-0000-0000-000000000001', 'A') $q$);

select pg_temp.deve_negar('A grava a própria correção', '42501', $q$
  insert into public.resposta (matricula_id, questao_id, escolhida, correta)
    values ('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-000000000002', 'A', true) $q$);
select pg_temp.deve_negar('A responde rascunho', '42501', $q$
  insert into public.resposta (matricula_id, questao_id, escolhida)
    values ('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-000000000001', 'A') $q$);
select pg_temp.deve_negar('A liga resposta à sessão de B', '23503', $q$
  insert into public.resposta (matricula_id, questao_id, sessao_id, escolhida)
    values ('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-000000000002',
            '50000000-0000-0000-0000-00000000000b', 'A') $q$);
select pg_temp.deve_negar('A liga resposta ao simulado de B', '42501', $q$
  insert into public.resposta (matricula_id, questao_id, simulado_id, escolhida)
    values ('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-000000000002',
            '30000000-0000-0000-0000-00000000000b', 'A') $q$);
select pg_temp.deve_negar('A liga sessão ao bloco de B', '23503', $q$
  insert into public.sessao (matricula_id, bloco_plano_id)
    values ('10000000-0000-0000-0000-00000000000a', '40000000-0000-0000-0000-00000000000b') $q$);
select pg_temp.deve_negar('A liga compensação ao bloco de B', '23503', $q$
  insert into public.bloco_plano (matricula_id, data, tipo, minutos, origem_compensacao)
    values ('10000000-0000-0000-0000-00000000000a', '2026-12-20', 'teoria', 10,
            '40000000-0000-0000-0000-00000000000b') $q$);

-- Fora de simulado: corrige na hora e libera só o gabarito da questão respondida.
insert into public.resposta (matricula_id, questao_id, sessao_id, escolhida) values
  ('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-000000000002',
   '50000000-0000-0000-0000-00000000000a', 'A');
select pg_temp.deve_ser('resposta errada fica errada', (select correta = false from public.resposta));
select pg_temp.deve_ser('gabarito liberado só da questão respondida', (
  select count(*) = 1 and bool_and(questao_id = '20000000-0000-0000-0000-000000000002') from public.questao_gabarito));
insert into public.resposta (matricula_id, questao_id, escolhida) values
  ('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-000000000002', 'B');
select pg_temp.deve_ser('resposta certa fica certa', (select correta from public.resposta where escolhida = 'B'));
select pg_temp.deve_negar('A altera a correção', '42501', 'update public.resposta set correta = true');
select pg_temp.deve_afetar('A troca resposta já corrigida', 0, $q$ update public.resposta set escolhida = 'B' $q$);
select pg_temp.deve_negar('A apaga respostas', '42501', 'delete from public.resposta');
delete from public.sessao where id = '50000000-0000-0000-0000-00000000000a';
select pg_temp.deve_ser('apagar a sessão não apaga as respostas', (select count(*) = 2 from public.resposta));

-- Simulado aberto: sem correção nem gabarito até a entrega.
insert into public.resposta (matricula_id, questao_id, simulado_id, escolhida) values
  ('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-000000000003',
   '30000000-0000-0000-0000-00000000000a', 'B');
select pg_temp.deve_afetar('A troca a alternativa no simulado aberto', 1, $q$
  update public.resposta set escolhida = 'A' where simulado_id is not null $q$);
select pg_temp.deve_ser('simulado aberto não mostra correção', (
  select correta is null from public.resposta where simulado_id is not null));
select pg_temp.deve_ser('simulado aberto não mostra gabarito', (
  select count(*) = 0 from public.questao_gabarito where questao_id = '20000000-0000-0000-0000-000000000003'));
select pg_temp.deve_negar('A responde por fora para ver o gabarito do simulado', '23514', $q$
  insert into public.resposta (matricula_id, questao_id, escolhida)
    values ('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-000000000003', 'A') $q$);
select pg_temp.deve_negar('A responde duas vezes no mesmo simulado', '23505', $q$
  insert into public.resposta (matricula_id, questao_id, simulado_id, escolhida)
    values ('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-000000000003',
            '30000000-0000-0000-0000-00000000000a', 'B') $q$);
-- Questão 2 já foi respondida antes; ao entrar no simulado aberto, o gabarito dela some de novo.
insert into public.resposta (matricula_id, questao_id, simulado_id, escolhida) values
  ('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-000000000002',
   '30000000-0000-0000-0000-00000000000a', 'A');
select pg_temp.deve_ser('gabarito já visto some durante o simulado', (select count(*) = 0 from public.questao_gabarito));

select pg_temp.deve_negar('A cria simulado com nota', '42501', $q$
  insert into public.simulado (matricula_id, nota_final) values ('10000000-0000-0000-0000-00000000000a', 10) $q$);
select pg_temp.deve_negar('A grava a própria nota', '42501', 'update public.simulado set nota_final = 10');
select pg_temp.deve_negar('A entrega sem passar pelo servidor', '42501', 'update public.simulado set entregue_em = now()');
select pg_temp.deve_negar('A apaga simulado', '42501', 'delete from public.simulado');
select pg_temp.deve_afetar('A cria o próprio simulado', 1, $q$
  insert into public.simulado (matricula_id, tipo) values ('10000000-0000-0000-0000-00000000000a', 'diagnostico') $q$);

-- ===== Como servidor (sem usuário logado) =====
reset role;
select set_config('request.jwt.claims', '{}', true);
select pg_temp.deve_negar('nota acima de 10', '23514', 'update public.simulado set nota_final = 11');
select pg_temp.deve_negar('servidor publica sem revisor', '23514', $q$
  update public.questao set status = 'publicada', revisor_id = null
   where id = '20000000-0000-0000-0000-000000000004' $q$);
select pg_temp.deve_negar('servidor publica com o autor como revisor', '23514', $q$
  update public.questao set status = 'publicada', revisor_id = autor_id
   where id = '20000000-0000-0000-0000-000000000004' $q$);
-- Entrega do simulado: o gabarito aparece e a resposta não muda mais.
update public.simulado set entregue_em = now(), nota_final = 0 where id = '30000000-0000-0000-0000-00000000000a';
update public.resposta set correta = false where simulado_id = '30000000-0000-0000-0000-00000000000a';

set local role authenticated;
select pg_temp.entrar_como('a');
select pg_temp.deve_ser('a correção do servidor fica gravada', (
  select bool_and(correta = false) from public.resposta where simulado_id is not null));
select pg_temp.deve_ser('gabarito aparece depois da entrega', (select count(*) = 2 from public.questao_gabarito));
select pg_temp.deve_afetar('A troca resposta depois da entrega', 0, $q$
  update public.resposta set escolhida = 'B' where simulado_id is not null $q$);
select pg_temp.deve_negar('A responde simulado já entregue', '42501', $q$
  insert into public.resposta (matricula_id, questao_id, simulado_id, escolhida)
    values ('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-000000000002',
            '30000000-0000-0000-0000-00000000000a', 'B') $q$);

-- B não vê as respostas de A nem ganha o gabarito por causa delas.
select pg_temp.entrar_como('b');
select pg_temp.deve_ser('B não lê respostas de A', (select count(*) = 0 from public.resposta));
select pg_temp.deve_ser('B não lê gabarito por causa de A', (select count(*) = 0 from public.questao_gabarito));

-- ===== Exclusão de conta =====
reset role;
select set_config('request.jwt.claims', '{}', true);
delete from auth.users where id in ('00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-00000000000c');
select pg_temp.deve_ser('dados do aluno excluído somem', (
  select count(*) = 0 from public.resposta where matricula_id = '10000000-0000-0000-0000-00000000000a'));
select pg_temp.deve_ser('questão segue publicada com o registro da revisão', (
  select count(*) = 2 from public.questao
  where status = 'publicada' and revisor_id = '00000000-0000-0000-0000-00000000000c'));

select 'RLS: todos os testes passaram' as resultado;
rollback;
