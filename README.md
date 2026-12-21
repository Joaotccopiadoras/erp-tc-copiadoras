# ERP TC Copiadoras

ERP interno da TC Copiadoras: Administrativo, Comercial, Técnico, Comunicação Visual.

Interface, mensagens e documentos em **pt-BR** (moeda R$, datas DD/MM/AAAA, fuso `America/Belem`).

---

## Stack e arquitetura

### Frontend
- **React + TypeScript (strict) + Vite**, Tailwind CSS e componentes shadcn/Radix (`src/shared/components/ui`).
- **TanStack Query** para cache e invalidação (chaves por domínio: `["osr", ...]`, `["requisicoes", ...]`).
- **Feature-Sliced Design (FSD)** nos módulos novos e refatorados (OSR, Requisições), com dependência sempre de cima para baixo:

  ```
  src/
  ├── app/        rotas, providers e layout global
  ├── pages/      composição de telas (ex.: recondicionamento/, Requisicoes.tsx)
  ├── widgets/    blocos de tela (osr-painel, osr-detalhe-ordem, osr-indicadores, requisicoes-painel...)
  ├── features/   uma ação de usuário por slice (osr-abrir-ordem, osr-gerar-pdf, req-atender, req-nova...)
  ├── entities/   modelo, API e UI básica do domínio (osr, requisicao, produto, cliente, ost...)
  └── shared/     UI, hooks (usePaginatedSearch), cliente Supabase, formatação
  ```

  Os módulos legados seguem em `src/modules/` e `src/pages/` e são migrados para FSD aos poucos.
- **Padrões de interface:**
  - toda lista pagina no servidor, de 15 em 15 (`.range()` + `count: 'exact'`, `PAGE_SIZE`), com busca também no servidor;
  - clientes, produtos e equipamentos são escolhidos em modais pesquisáveis paginados;
  - menus e overlays são opacos e seguem uma escala única de z-index.

### Backend e banco
- **Supabase / PostgreSQL** com **RLS multi-tenant** (`tenant_id` + `fn_tenant_atual()`) nas tabelas novas.
- Regras de negócio em **RPCs transacionais `SECURITY INVOKER`**, que respeitam a RLS do usuário.
  - `SECURITY DEFINER` só em casos pontuais e auditáveis, sempre com `search_path` fixo.
  - `anon` não tem acesso às tabelas e funções novas.
- **Storage privado** (`osr-anexos`): fotos, laudos e PDFs só são abertos por **URLs assinadas** de curta duração.
- **Edge Functions (Deno)** em `supabase/functions/`:
  - `osr-n8n` (JWT obrigatório): proxy autenticado entre o ERP e o n8n, que trata a geração de PDF, a notificação ao cliente e a remoção de arquivos;
  - `osr-eventos-dispatch` (segredo `x-tc-dispatch-secret`): entrega a fila `osr_eventos` aos webhooks, com novas tentativas e espera crescente;
  - `_shared/n8n.ts`: assinatura HMAC, CORS e respostas padronizadas.

### Automações e documentos
- **n8n:** recebe as chamadas sempre assinadas com **HMAC-SHA256**.
  - Os cabeçalhos são `X-TC-Timestamp` e `X-TC-Signature: sha256=hex(HMAC(segredo, "timestamp.corpo"))`.
  - O workflow deve validar a assinatura e recusar timestamps fora de uma janela de **5 minutos**, o que bloqueia reenvio de chamadas antigas.
- **Gotenberg:** gera os PDFs no servidor; exportações pesadas nunca são feitas no navegador.
- **Resend** (via n8n): e-mails transacionais com **modelos configuráveis por evento** (`sistema_email_templates`).

---

## Status dos módulos

### Recondicionamento — OSR (Fases 1 a 4 concluídas)
Rota `/recondicionamento`, com as abas Painel de OSR, Demandas, Ativos & Histórico, Bancada, Fichas técnicas e Indicadores.

**Ciclo da ordem e rastreabilidade**
- Status da OSR: Pendente → Em Andamento → Concluída, ou Cancelada (com motivo). A coluna "Concluída" do Kanban carrega só a contagem e abre uma grade paginada.
- **Nº de série de 16 caracteres** gerado automaticamente: empresa, origem, técnico, cliente, MMAA e sequência. A etiqueta tem QR code, e a ficha do ativo pode ser aberta por `/recondicionamento/ativo/:numeroSerie`.
- Histórico por ativo, **reincidência** e marcação de "sem condições para novo recondicionamento".
- **Descarte e condenação na triagem** exigem laudo fotográfico (`LAUDO_DESCARTE`). Os laudos são imutáveis.

**Bancada e custos**
- **Fichas técnicas** (carcaça → produto final, com insumos sugeridos). Ao concluir o item, a baixa da carcaça e a entrada do produto final acontecem numa transação só (atômica).
- **Cronômetro de bancada** por item e técnico, e bancada fracionada com lotes de insumo (requisição → recebimento → consumo/estorno).
- **Custo real** (insumos + mão de obra) é apurado separado do **custo de oportunidade**, que é apenas informativo e não entra no custo real.

**Integrações**
- **OST:** abertura de OSR a partir da OST e vínculos entre as duas.
- **Comercial:** encaminhamento gera **orçamento de serviço** sem baixa indevida de estoque.
- **Requisições:** demandas de recondicionamento e insumos com referência `OSR-xxxxxx`.

**Documentos e comunicação**
- PDF em três vias, cada uma com histórico de versões:
  - `OPERACIONAL`;
  - `GERENCIAL`, que mostra custos e só pode ser gerada por quem tem permissão de custos;
  - `COMPROVANTE_ENTREGA`, que aceita **entrega parcial** e inclui apenas as fotos marcadas para o cliente.
- Retenção automática e **lixeira de arquivos** (`osr_arquivos_remover`): a remoção do Storage é feita fora da transação.
- **Notificação assistida por e-mail:** o usuário vê uma prévia com assunto e texto editáveis, pode anexar o comprovante e escolher se atualiza o e-mail no CRM. O histórico de envios é paginado.
- Os modelos de e-mail ficam em **Configurações > Gatilhos e Webhooks** ("Configurar modelo de e-mail"), com variáveis `{{...}}`.
- Fila de eventos `osr_eventos`: o evento `osr_concluida` é gerado por trigger e entregue pela `osr-eventos-dispatch`.

**Indicadores gerenciais** (aba restrita a quem tem `fn_osr_pode_ver_custos()`)
- Período: mês atual, 30 dias, 90 dias ou personalizado, no fuso de Belém.
- Cartões de resumo: sucesso × descarte, custo real, perda líquida de descarte, tempo médio e reincidência. O custo de oportunidade fica num bloco separado.
- Listas paginadas no servidor:
  - **Make or Buy** (custo real médio × custo de compra, com os alertas primeiro);
  - **ranking de defeitos**;
  - **reincidências** (nº de série);
  - **desempenho por técnico × tipo de item**.
- `fn_osr_resumo_executivo` devolve um JSON consolidado para resumo por IA no n8n.

### Requisições internas (refatorado em FSD)
Rota `/requisicoes`.
- **Painel do estoquista** com abas por status (Pendentes, Em compras, Atendidas, Recondicionamento, Negadas, Todas), 15 por página, busca no servidor e referência `OSR-xxxxxx`.
- **Entregar e baixar** via `fn_req_atender`: trava a requisição e o produto, valida o saldo, baixa o estoque, registra `log_movimentacoes` e atualiza a requisição, tudo numa transação.
- **Enviar p/ Compras** e **Negar** (com motivo) via `fn_req_alterar_status`. As confirmações usam `AlertDialog` e toast.
- **Nova solicitação:** produto escolhido no modal pesquisável do catálogo, com opção de item não cadastrado.

### Demais módulos
Comercial, CRM, Compras, Entradas de produtos, Fornecedores, Logística, Financeiro, Comissões, Departamento Pessoal, Patrimônio, Gestão de Contratos e Equipamentos, Ordens de Serviço (OST), Agenda/Programação técnica, Processos e Gráfica. São módulos legados, que serão migrados para FSD aos poucos.

---

## Segurança e governança

- **Nenhuma chave secreta no frontend:**
  - não há chaves `sb_secret_` nem `service_role` no navegador; o front usa apenas a chave publicável (`VITE_SUPABASE_PUBLISHABLE_KEY`);
  - toda chamada ao n8n passa pelo proxy autenticado `osr-n8n`, e os segredos ficam nas *secrets* das Edge Functions.
- **RLS ativa em todas as tabelas novas**, com isolamento por empresa.
  - Escrita sensível só por RPC.
  - Tabelas de auditoria e de fila são somente leitura para `authenticated`.
- **`permissoes`:** RLS própria e **proteção contra lockout**. A migration aborta se alguma empresa ficaria sem administrador, e o trigger bloqueia remover ou rebaixar o último admin.
- **`sistema_webhooks`:** URL nova obrigatoriamente `https://`, por constraint no banco e validação na tela.
- Autenticação somente por e-mail corporativo no Supabase Auth.
- **Riscos conhecidos:** tabelas legadas sem `tenant_id`/RLS por empresa, entre elas `log_requisicoes`, `log_produtos`, `log_movimentacoes`, `log_clientes`, `com_pedidos_venda` e `srv_ordens_servico`. Elas estão listadas para migração.

---

## Desenvolvimento

### Comandos essenciais
```bash
npm install
npm run dev          # servidor de desenvolvimento (Vite)
npm run build        # build de produção
npm run lint         # ESLint (ou: npx eslint <arquivos alterados>)

npx supabase functions deploy osr-n8n
npx supabase functions deploy osr-eventos-dispatch
```

### Variáveis de ambiente
- **Front (`.env`):** `VITE_SUPABASE_URL`, `VITE_SUPABASE_PUBLISHABLE_KEY` e `VITE_RECAPTCHA_SITE_KEY`.
- **Edge Functions** (`npx supabase secrets set ...`):
  - `N8N_SHARED_SECRET` (segredo do HMAC);
  - `OSR_EVENTOS_SECRET`;
  - opcionais `N8N_URL_<EVENTO>` (ex.: `N8N_URL_OSR_GERAR_PDF`, `N8N_URL_OSR_NOTIFICAR_CLIENTE_EMAIL`, `N8N_URL_OSR_CONCLUIDA`), usadas quando o gatilho não está cadastrado em Configurações.

### Banco de dados
- `supabase/schema.json`: retrato do schema (tabelas, colunas, RLS, funções e views). Consulte-o antes de criar ou alterar consultas.
- `supabase/migrations/`: toda mudança de banco é uma **migration incremental e idempotente**, com script de rollback comentado no final. Aplique em ordem de nome, pelo SQL Editor ou pela CLI:

  | Migration | Conteúdo |
  |---|---|
  | `20261213_rls_permissoes.sql` | RLS de `permissoes` |
  | `20261216_osr_fase1*.sql` | OSR fase 1: ordens, itens, ativos, nº de série, reincidência |
  | `20261217_osr_fase2.sql` | Cancelamento, edição, cronômetro, anexos e etiqueta QR |
  | `20261217_osr_fase3*.sql` | Fichas técnicas, bancada, custos e PDFs (incl. via gerencial) |
  | `20261218_osr_fase4_e1_seguranca.sql` | Segurança: anti-lockout, webhooks HTTPS, Storage privado |
  | `20261218_osr_fase4_e2_ost_garantia.sql` | Vínculo com OST e triagem rápida |
  | `20261218_osr_fase4_e3_comprovante_orcamento.sql` | Comprovante de entrega, orçamento comercial, lixeira |
  | `20261218_osr_fase4_e4_notificacao_eventos.sql` | Notificação por e-mail e fila `osr_eventos` |
  | `20261220_osr_fase4_e3_comprovante_parcial.sql` | Comprovante com entrega parcial |
  | `20261221_sistema_email_templates.sql` | Modelos de e-mail por evento |
  | `20261221_osr_fase4_e5_indicadores.sql` | Indicadores gerenciais |
  | `20261221_osr_fase4_sem_garantia.sql` | Retirada da garantia do comprovante e do e-mail |
  | `20261221_osr_fase4_e6_requisicoes.sql` | `fn_req_atender` / `fn_req_alterar_status` |

- `supabase/tests/`: um teste de verificação por migration (`*_check.sql`), para rodar no SQL Editor **depois** de aplicar.
  - **Seção 1:** consultas somente leitura; espera-se `ok = true` em todas as linhas.
  - **Demais seções:** simulações com um usuário real, dentro de transação que termina em `ROLLBACK`. O resultado aparece em *Messages*, e cada linha deve começar com "ok".

### Convenções de contribuição
- Tarefas que alteram mais de 2 arquivos começam por um plano objetivo.
- Antes de entregar, valide com `npm run build` e com o lint dos arquivos alterados.
- Consulte o `CLAUDE.md` para as regras completas de arquitetura, interface e segurança.
