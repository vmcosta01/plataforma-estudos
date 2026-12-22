-- SPEC 1.8 — Segurança de questões, respostas e notas (auditoria de 21/12/2026).

-- ---------- 1. Fonte da questão (ADR-11 e ADR-12) ----------
alter table public.questao
  add column banca text,
  add column ano smallint check (ano between 1900 and 2200),
  add column orgao text,
  add column cargo text,
  -- data da versão da fonte usada (lei, edital, material)
  add column fonte_versao_em date;

-- O que foi publicado pelas regras antigas volta para revisão.
update public.questao set status = 'suspensa' where status = 'publicada';

alter table public.questao
  add constraint publicada_exige_fonte check (
    status <> 'publicada' or (coalesce(btrim(fonte), '') <> '' and fonte_versao_em is not null)),
  add constraint publicada_real_exige_prova check (
    status <> 'publicada' or origem <> 'real' or (
      coalesce(btrim(banca), '') <> '' and ano is not null
      and coalesce(btrim(orgao), '') <> '' and coalesce(btrim(cargo), '') <> ''));

-- ---------- 2. Gabarito separado do enunciado ----------
create table public.questao_gabarito (
  questao_id uuid primary key references public.questao (id) on delete cascade,
  gabarito char(1) not null check (gabarito in ('A','B','C','D','E')),
  comentario jsonb,   -- {"A":"por que está errada", ...}
  trecho_fonte text,  -- trecho literal da fonte que sustenta o gabarito
  updated_at timestamptz not null default now()
);
insert into public.questao_gabarito (questao_id, gabarito, comentario)
  select id, gabarito, comentario from public.questao;
alter table public.questao drop column gabarito, drop column comentario;

create trigger tocar_questao_gabarito before update on public.questao_gabarito
  for each row execute function public.tocar_updated_at();

alter table public.questao_gabarito enable row level security;
-- Revisor e admin leem tudo. Aluno lê depois de responder; em simulado, só depois da entrega.
-- As subconsultas passam pela RLS de resposta e simulado: só contam as linhas do próprio aluno.
create policy gabarito_ler on public.questao_gabarito for select to authenticated
  using (
    (select privado.papel_atual()) in ('revisor', 'admin')
    or (
      exists (select 1 from public.resposta r where r.questao_id = questao_gabarito.questao_id)
      and not exists (
        select 1 from public.resposta r join public.simulado s on s.id = r.simulado_id
        where r.questao_id = questao_gabarito.questao_id and s.entregue_em is null)
    )
  );
create policy gabarito_inserir on public.questao_gabarito for insert to authenticated
  with check ((select privado.papel_atual()) in ('revisor', 'admin'));
create policy gabarito_alterar on public.questao_gabarito for update to authenticated
  using ((select privado.papel_atual()) in ('revisor', 'admin'))
  with check ((select privado.papel_atual()) in ('revisor', 'admin'));
create policy gabarito_excluir on public.questao_gabarito for delete to authenticated
  using ((select privado.papel_atual()) in ('revisor', 'admin'));

-- ---------- 3. Publicação com revisor de verdade ----------
-- O registro da revisão guarda só o identificador e sobrevive à exclusão da conta.
alter table public.questao
  drop constraint questao_autor_id_fkey,
  drop constraint questao_revisor_id_fkey;

create function privado.proteger_questao() returns trigger
language plpgsql set search_path = '' as $$
declare
  usuario uuid := (select auth.uid());  -- nulo quando é o servidor
  g public.questao_gabarito;
begin
  if tg_op = 'UPDATE' and old.status = 'publicada' and new.status = 'publicada' then
    if to_jsonb(new) - 'updated_at' is distinct from to_jsonb(old) - 'updated_at' then
      raise exception 'Questão publicada não pode ser alterada: suspenda, corrija e publique de novo.'
        using errcode = 'check_violation';
    end if;
    return new;
  end if;

  -- Autoria e revisão vêm do login, nunca do que o cliente envia.
  if usuario is not null then
    if tg_op = 'INSERT' then
      new.autor_id := usuario;
      new.revisor_id := null;
      new.revisada_em := null;
    else
      new.autor_id := old.autor_id;
      new.revisor_id := old.revisor_id;
      new.revisada_em := old.revisada_em;
    end if;
    if new.status = 'publicada' then new.revisor_id := usuario; end if;
  end if;

  if new.status = 'publicada' then
    new.revisada_em := now();
    if new.revisor_id = new.autor_id then
      raise exception 'Quem escreveu a questão não pode publicá-la.' using errcode = 'check_violation';
    end if;
    select * into g from public.questao_gabarito where questao_id = new.id;
    if not found or not new.alternativas @> jsonb_build_array(jsonb_build_object('letra', g.gabarito)) then
      raise exception 'O gabarito precisa existir e ser uma das alternativas.' using errcode = 'check_violation';
    end if;
    if new.origem = 'gerada' and coalesce(btrim(g.trecho_fonte), '') = '' then
      raise exception 'Questão gerada precisa do trecho da fonte.' using errcode = 'check_violation';
    end if;
  end if;
  return new;
end $$;
create trigger proteger_questao before insert or update on public.questao
  for each row execute function privado.proteger_questao();

create function privado.proteger_gabarito() returns trigger
language plpgsql set search_path = '' as $$
declare situacao public.status_questao;
begin
  if tg_op = 'UPDATE' and new.questao_id <> old.questao_id then
    raise exception 'O gabarito não muda de questão.' using errcode = 'check_violation';
  end if;
  -- A trava (for share) impede publicar a questão enquanto o gabarito muda.
  select status into situacao from public.questao
   where id = case when tg_op = 'DELETE' then old.questao_id else new.questao_id end for share;
  if situacao = 'publicada' then
    raise exception 'Gabarito de questão publicada não pode ser alterado: suspenda a questão antes.'
      using errcode = 'check_violation';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;
create trigger proteger_gabarito before insert or update or delete on public.questao_gabarito
  for each row execute function privado.proteger_gabarito();

-- ---------- 4. Vínculos sempre da mesma matrícula ----------
alter table public.bloco_plano add constraint bloco_plano_id_matricula unique (id, matricula_id);
alter table public.sessao add constraint sessao_id_matricula unique (id, matricula_id);
alter table public.simulado add constraint simulado_id_matricula unique (id, matricula_id);

alter table public.bloco_plano
  drop constraint bloco_plano_origem_compensacao_fkey,
  add constraint bloco_plano_origem_compensacao_fkey foreign key (origem_compensacao, matricula_id)
    references public.bloco_plano (id, matricula_id) on delete set null (origem_compensacao);
alter table public.sessao
  drop constraint sessao_bloco_plano_id_fkey,
  add constraint sessao_bloco_plano_id_fkey foreign key (bloco_plano_id, matricula_id)
    references public.bloco_plano (id, matricula_id) on delete set null (bloco_plano_id);
-- Apagar a sessão não apaga as respostas: elas são o histórico do aluno.
alter table public.resposta
  drop constraint resposta_sessao_id_fkey,
  drop constraint resposta_simulado_id_fkey,
  add constraint resposta_sessao_id_fkey foreign key (sessao_id, matricula_id)
    references public.sessao (id, matricula_id) on delete set null (sessao_id),
  add constraint resposta_simulado_id_fkey foreign key (simulado_id, matricula_id)
    references public.simulado (id, matricula_id) on delete cascade;
create unique index resposta_uma_por_questao_no_simulado on public.resposta (simulado_id, questao_id)
  where simulado_id is not null;

-- ---------- 5. Respostas: o aluno escolhe, o banco corrige ----------
create function privado.corrigir_resposta() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.simulado_id is not null then
    new.correta := null;  -- o servidor corrige na entrega (Fase 5)
  else
    if exists (
      select 1 from public.resposta r join public.simulado s on s.id = r.simulado_id
      where r.matricula_id = new.matricula_id and r.questao_id = new.questao_id and s.entregue_em is null
    ) then
      raise exception 'Esta questão está num simulado em andamento.' using errcode = 'check_violation';
    end if;
    new.correta := coalesce(
      new.escolhida = (select g.gabarito from public.questao_gabarito g where g.questao_id = new.questao_id), false);
  end if;
  new.respondida_em := now();
  return new;
end $$;
create trigger corrigir_resposta before insert or update of escolhida on public.resposta
  for each row execute function privado.corrigir_resposta();

drop policy resposta_dono on public.resposta;
create policy resposta_ler on public.resposta for select to authenticated
  using ((select privado.eh_dono_da_matricula(matricula_id)));
create policy resposta_inserir on public.resposta for insert to authenticated
  with check (
    (select privado.eh_dono_da_matricula(matricula_id))
    and exists (select 1 from public.questao q where q.id = questao_id and q.status = 'publicada')
    and (simulado_id is null
         or exists (select 1 from public.simulado s where s.id = simulado_id and s.entregue_em is null)));
-- Só dá para trocar a alternativa enquanto o simulado está aberto.
create policy resposta_trocar on public.resposta for update to authenticated
  using (
    (select privado.eh_dono_da_matricula(matricula_id))
    and exists (select 1 from public.simulado s where s.id = simulado_id and s.entregue_em is null))
  with check ((select privado.eh_dono_da_matricula(matricula_id)));
revoke insert, update, delete on public.resposta from authenticated;
grant insert (id, matricula_id, questao_id, sessao_id, simulado_id, escolhida, chave_idempotencia)
  on public.resposta to authenticated;
grant update (escolhida) on public.resposta to authenticated;

-- ---------- 6. Simulado: nota e entrega só pelo servidor ----------
alter table public.simulado
  add constraint simulado_valores_validos check (
    acertos_gerais >= 0 and acertos_especificos >= 0 and nota_final between 0 and 10);
drop policy simulado_dono on public.simulado;
create policy simulado_ler on public.simulado for select to authenticated
  using ((select privado.eh_dono_da_matricula(matricula_id)));
create policy simulado_criar on public.simulado for insert to authenticated
  with check ((select privado.eh_dono_da_matricula(matricula_id)));
revoke insert, update, delete on public.simulado from authenticated;
grant insert (id, matricula_id, tipo) on public.simulado to authenticated;

-- Funções de gatilho: ninguém chama direto.
revoke all on function privado.proteger_questao() from public;
revoke all on function privado.proteger_gabarito() from public;
revoke all on function privado.corrigir_resposta() from public;
