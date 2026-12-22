# SPEC 1.8 — Segurança de questões, respostas e notas

- **Fase:** 1 · **Conceitos:** #5, #6, #12, #13, #15 · **Status:** escopo aprovado pelo dono em 22/12/2026 (correções de segurança do banco apontadas na auditoria de 21/12/2026)

## Contexto
A auditoria mostrou, num Postgres de teste, que o aluno lia o gabarito antes de responder, gravava a própria nota e ligava a resposta ao simulado de outro aluno; que o revisor publicava questão própria, em nome de outra pessoa e sem fonte; e que excluir a conta de um revisor dava erro.

## Tarefa
1. **Gabarito separado.** `gabarito`, `comentario` e o trecho da fonte ficam em `questao_gabarito`. O aluno só os lê depois de responder. Em simulado, só depois da entrega.
2. **Correção no banco.** Um gatilho preenche `resposta.correta`. O aluno só envia a alternativa escolhida e não altera nem apaga respostas; a exceção é trocar a alternativa em simulado aberto.
3. **Nota só pelo servidor.** O aluno cria o simulado, mas não grava acertos, nota nem entrega.
4. **Vínculos da mesma matrícula.** Resposta, sessão, simulado e bloco do plano ligados entre si pertencem à mesma matrícula. Só se responde questão publicada.
5. **Publicação com revisor de verdade.** O banco grava quem publicou e quando; autor não publica a própria questão; questão publicada não muda de conteúdo (é preciso suspender, corrigir e publicar de novo).
6. **Fonte obrigatória para publicar.** Toda questão: fonte e data da versão da fonte. Questão real: banca, ano, órgão e cargo (ADR-11). Questão gerada: trecho da fonte. O gabarito precisa existir entre as alternativas.
7. **Exclusão de conta de revisor ou autor.** Funciona, e o registro da revisão continua (só o identificador, sem nome nem e-mail).

## Arquivos
`supabase/migrations/20261222000001_seguranca_questoes_e_notas.sql`, `supabase/tests/rls_test.sql` e os documentos vivos (`ARCHITECTURE`, `SECURITY`, `DECISIONS`, `TASKS`, `MEMORY`).

## Constraints
- Não editar migrações já aplicadas. Não aplicar na nuvem sem autorização do dono.
- Fórmula e pesos da nota não mudam e continuam só em `packages/core`.
- Questão que já estiver publicada quando a migração rodar vira `suspensa` até nova revisão.

## Critérios de aceitação (em `rls_test.sql`)
1. Aluno não lê o gabarito antes de responder; lê depois; em simulado aberto, não lê.
2. Aluno não grava `correta`, `nota_final` nem `entregue_em`, e a resposta errada fica `correta = false`.
3. Resposta ligada a sessão ou simulado de outro aluno e resposta a rascunho são recusadas.
4. Autor não publica a própria questão; `revisor_id` e `revisada_em` são os do usuário logado, mesmo que ele envie outros.
5. Publicar sem fonte, sem versão, sem trecho (gerada), sem os dados da prova (real) ou com gabarito inexistente é recusado.
6. Excluir a conta do revisor funciona e a questão segue publicada, com o registro da revisão.
7. Cada tabela com dados de aluno tem teste de leitura, criação, alteração e exclusão por outro aluno.

## Out of scope
- Entrega e nota do simulado pelo servidor (Fase 5) e telas.
- Conferência por segundo modelo sem ver o gabarito e aviso automático de lei alterada (Fase 3).
- Aplicar no Supabase.

## Limites conhecidos
- O aluno pode responder uma questão fora do simulado, ver o gabarito e depois usá-la num simulado. Só se resolve quando o servidor sortear as questões do simulado (Fase 5).
- Se o gabarito de uma questão for corrigido, as respostas antigas não são recorrigidas.
- Quem edita uma questão de outro autor pode publicá-la: o banco registra essa pessoa como responsável.
