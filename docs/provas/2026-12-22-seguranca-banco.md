# Prova — Segurança do banco (SPEC 1.8), 22/12/2026

> Ambiente local: PGlite (Postgres embutido) com `stub_auth_supabase.sql`. O CI repete os testes num Postgres completo. **Nada foi testado no Supabase real.**

## 1. Falhas reproduzidas antes da correção (migrações 1–3)
- Aluno leu `gabarito` e `comentario` de questão publicada sem responder.
- Aluno gravou `nota_final = 10` com 999 acertos e `correta = true` em resposta errada.
- Aluno ligou resposta ao simulado de outro aluno e respondeu questão em rascunho.
- Revisor publicou questão própria, em nome de um aluno, sem data e, sendo questão real, sem fonte.
- Excluir a conta do revisor falhou em `publicada_exige_revisor`.

## 2. Depois da correção
`rls_test.sql` → `RLS: todos os testes passaram`.
Questão publicada pelas regras antigas: virou `suspensa`, com gabarito, comentário e revisor preservados.

## 3. Mordidas
30 mutações, uma por vez, na migração 4; cada uma só conta se o texto do arquivo realmente mudou. **As 30 deixaram a suíte vermelha.**
- 28 falharam na asserção esperada ou em outra asserção da mesma regra.
- 2 pararam antes, por erro do próprio banco: tirar o registro automático do revisor (`publicada_exige_revisor` recusou) e manter o vínculo com a conta (a exclusão da conta falhou).
- Numa rodada anterior, 2 mutações sobreviveram. Uma mostrou uma condição redundante, que foi removida. A outra mostrou falta de teste (revisor respondendo rascunho), que foi acrescentado.

## 4. Revisão por outros modelos
Dois modelos diferentes do autor revisaram a migração, a spec e o teste. O único furo alegado, responder no simulado de outro aluno, já é recusado: há um teste para isso, e o banco responde com erro de permissão. Os demais apontamentos não se confirmaram.

## Não comprovado ainda
- Aplicação no Supabase real, que está pausado.
- Duas pessoas agindo ao mesmo tempo (publicar enquanto o gabarito muda): há trava no código, mas sem teste automático.
