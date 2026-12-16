# CLAUDE.md — ERP TC Copiadoras

## Stack e Idioma
- Stack: React, Vite, TypeScript (strict), Tailwind CSS, Supabase (PostgreSQL + RLS), n8n + Gotenberg.
- Interface, mensagens de erro e respostas: Português do Brasil (pt-BR), moeda R$ e datas DD/MM/AAAA.

## Arquitetura (Feature-Sliced Design)
- Seguir estritamente a hierarquia FSD: `app -> pages -> widgets -> features -> entities -> shared`.
- Nunca importar camadas superiores a partir de camadas inferiores nem duplicar utilitários existentes.

## Padrões de Interface e Performance
- Nunca usar `<select>` nativo longo para clientes, produtos, equipamentos ou unidades; reutilizar os modais pesquisáveis paginados (limite de 15 registros por página).
- Exportações pesadas de PDF e planilhas devem continuar delegadas ao servidor externo (n8n/Gotenberg).

## Segurança e Supabase (Multi-Tenant)
- Autenticação exclusivamente por e-mail corporativo real no Supabase Auth.
- Preservar isolamento multi-tenant via Row Level Security (RLS); nunca desabilitar RLS nem expor `service_role` no frontend.
- Consultar `supabase/schema.json` antes de criar ou alterar queries; toda alteração de banco deve ser proposta como migration SQL revisável.

## Fluxo de Trabalho
- Em tarefas que alterem mais de 2 arquivos, apresentar primeiro o plano objetivo e aguardar confirmação.
- Após aplicar alterações, validar com `npm run build`.
