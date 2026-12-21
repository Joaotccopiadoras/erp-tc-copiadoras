import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { OsrNotificacao, OsrPreparoNotificacao, StatusEnvioNotificacao } from "../model/types";

const STATUS_ENVIO: StatusEnvioNotificacao[] = ["PENDENTE", "ENVIADO", "FALHA"];

/** Prévia da notificação ao cliente: e-mail do CRM, texto pt-BR, comprovante e bloqueios. */
export async function prepararNotificacaoOsr(ordemId: string): Promise<OsrPreparoNotificacao> {
  const { data, error } = await db.rpc("fn_osr_preparar_notificacao", { p_ordem_id: ordemId });
  if (error) throw error;
  return data as OsrPreparoNotificacao;
}

/** Último envio da OSR (linha do cabeçalho); null se nunca houve envio. */
export async function ultimaNotificacaoOsr(ordemId: string): Promise<OsrNotificacao | null> {
  const { data, error } = await db
    .from("osr_notificacoes")
    .select("*")
    .eq("ordem_id", ordemId)
    .order("criado_em", { ascending: false })
    .limit(1)
    .maybeSingle();
  if (error) throw error;
  return (data as OsrNotificacao | null) ?? null;
}

/**
 * Histórico de envios da OSR, 15 por página no servidor. O termo filtra por
 * e-mail do destinatário ou, se for um status (ENVIADO, FALHA, PENDENTE), pelo status.
 */
export function buscarNotificacoesOsr(ordemId: string): BuscaPaginada<OsrNotificacao> {
  return async ({ termo, from, to }) => {
    let q = db
      .from("osr_notificacoes")
      .select("*", { count: "exact" })
      .eq("ordem_id", ordemId)
      .order("criado_em", { ascending: false })
      .range(from, to);
    const t = termo.trim();
    const status = STATUS_ENVIO.find((s) => s === t.toUpperCase());
    if (status) q = q.eq("status_envio", status);
    else if (t) q = q.ilike("email_destinatario", `%${sanitizarTermoBusca(t)}%`);
    const { data, count, error } = await q;
    if (error) throw error;
    return { rows: (data ?? []) as OsrNotificacao[], total: count ?? 0 };
  };
}
