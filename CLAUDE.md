# CLAUDE.md — ERP TC Copiadoras

## Stack e Idioma
- Stack: React, Vite, TypeScript (strict), Tailwind CSS, Supabase (PostgreSQL + RLS), n8n + Gotenberg.
- Interface, mensagens de erro e respostas: Português do Brasil (pt-BR), moeda R$ e datas DD/MM/AAAA.

## Arquitetura (Feature-Sliced Design)
- Seguir estritamente a hierarquia FSD: `app -> pages -> widgets -> features -> entities -> shared`.
- Nunca importar camadas superiores a partir de camadas inferiores nem duplicar utilitários existentes.

## Padrões de Interface e Performance
- Paginação obrigatória: toda interface que exibe registros (tabelas, grades, listas, históricos e modais de busca) pagina no servidor de 15 em 15 (`.range()` + `count: 'exact'`, constante `PAGE_SIZE` de `@/shared/hooks/usePaginatedSearch`), com busca direta no servidor (nunca carregar tudo e filtrar no cliente).
- Nunca usar `<select>` nativo longo para clientes, produtos, equipamentos ou unidades; reutilizar os modais pesquisáveis paginados (limite de 15 registros por página).
- Exportações pesadas de PDF e planilhas devem continuar delegadas ao servidor externo (n8n/Gotenberg).
- Menus e overlays sempre opacos (`Select`, `Popover`, `DropdownMenu`, `Dialog`, `Sheet`, `AlertDialog`, `Tooltip`): fundo sólido explícito (`bg-white`), borda (`border-slate-200`), sombra (`shadow-lg`) e escala de z-index única, sem vazamento de elementos de fundo. Overlays de tela (Dialog, Sheet, AlertDialog, painéis laterais próprios) usam `z-[10000]`; flutuantes (Select, Popover, DropdownMenu, Tooltip, HoverCard, ContextMenu) usam `z-[100000]`, acima dos modais pesquisáveis (`z-[99999]`). Os componentes de `src/shared/components/ui/` já aplicam isso: não repetir `bg-white z-[99999]` nas chamadas.
- Colunas "Concluído" / "Concluída" em Kanbans carregam inicialmente apenas a contagem (`count: 'exact', head: true`), em estado colapsado com botão de visualização. Ao clicar, abrem uma grade ampla paginada no servidor (15 registros por página) com busca direta no servidor. Padrão aplicado na OSR e a seguir na OSG.

## Segurança e Supabase (Multi-Tenant)
- Autenticação exclusivamente por e-mail corporativo real no Supabase Auth.
- Preservar isolamento multi-tenant via Row Level Security (RLS); nunca desabilitar RLS nem expor `service_role` no frontend.
- Consultar `supabase/schema.json` antes de criar ou alterar queries; toda alteração de banco deve ser proposta como migration SQL revisável.

## Fluxo de Trabalho
- Em tarefas que alterem mais de 2 arquivos, apresentar primeiro o plano objetivo e aguardar confirmação.
- Após aplicar alterações, validar com `npm run build`.
