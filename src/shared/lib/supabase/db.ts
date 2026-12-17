import type { SupabaseClient } from "@supabase/supabase-js";
import { supabase } from "./client";

/**
 * Cliente Supabase sem tipagem gerada.
 * O arquivo `types.ts` está desatualizado em relação ao banco (ver supabase/schema.json);
 * use este cliente nas camadas novas (entities/features) até a tipagem ser regenerada.
 */
export const db = supabase as unknown as SupabaseClient;

/** Remove caracteres que quebram filtros `.or()` / `.ilike()` do PostgREST. */
export function sanitizarTermoBusca(termo: string): string {
  return termo.replace(/[,()%*\\:"]/g, " ").replace(/\s+/g, " ").trim();
}

/** Converte erros do Supabase/PostgreSQL em mensagens pt-BR para o usuário. */
export function mensagemErro(erro: unknown): string {
  const e = erro as { code?: string; message?: string } | null;
  if (!e) return "Erro desconhecido.";
  switch (e.code) {
    case "23505":
      return "Registro duplicado: já existe um cadastro com este valor.";
    case "23503":
      return "Registro vinculado a outro cadastro inexistente ou em uso.";
    case "23514":
      return "Valor fora do formato permitido.";
    case "42501":
      return e.message && !e.message.startsWith("permission denied")
        ? e.message
        : "Sem permissão para esta operação.";
    default:
      return e.message || "Erro desconhecido.";
  }
}
