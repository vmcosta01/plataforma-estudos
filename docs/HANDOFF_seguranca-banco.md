# HANDOFF — Segurança do banco (SPEC 1.8)

> Conceito #8 · 22/12/2026 · De: Claude · Para: dono (Victor Costa) e próximo agente.

## 1. Contexto aprovado
O dono aprovou em 22/12/2026 preparar as correções de segurança do banco apontadas na auditoria de 21/12/2026 e abrir a proposta no GitHub. Aplicar na nuvem não foi autorizado.

## 2. Artefatos gerados
| Caminho | O que é |
| --- | --- |
| `docs/specs/SPEC-1.8-seguranca-questoes-e-notas.md` | Escopo, critérios e limites conhecidos |
| `supabase/migrations/20261222000001_seguranca_questoes_e_notas.sql` | A correção |
| `supabase/tests/rls_test.sql` | Testes de acesso ampliados |
| `docs/provas/2026-12-22-seguranca-banco.md` | Saída dos testes e mordidas |

## 3. Blockers conhecidos
- O projeto Supabase está pausado; precisa ser religado para receber a migração.
- Não há dado real para testar a migração contra a nuvem.

## 4. Próximo passo esperado
1. Dono revisa e aprova o PR.
2. Com autorização: religar o Supabase, conferir se há questões ou respostas gravadas, aplicar a migração 4, rodar `rls_test.sql` e o Security Advisor.
3. Todo código novo que cadastra questão segue a ordem: criar rascunho → gravar `questao_gabarito` → publicar com outro revisor.

## 5. Perguntas abertas
- Quem será o segundo revisor? Questão escrita por uma pessoa logada só é publicada por outra. Questão gerada pelo servidor pode ser publicada pelo dono.
