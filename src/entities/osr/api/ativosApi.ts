import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { OsrAtivo, OsrReincidencia } from "../model/types";

const SELECT_ATIVO =
  "*, produto:log_produtos!produto_id(id, nome, sku), cliente:log_clientes!cliente_origem_id(id, nome_fantasia, razao_social, codigo_sequencial)";

/** Ativos paginados. Por padrão oculta os descartados (não podem entrar em nova OSR). */
export function buscarAtivos(incluirDescartados = false): BuscaPaginada<OsrAtivo> {
  return async ({ termo, from, to }) => {
    let q = db
      .from("osr_ativos")
      .select(SELECT_ATIVO, { count: "exact" })
      .order("criado_em", { ascending: false })
      .range(from, to);

    // Para abertura de OSR: oculta descartados e carcaças sem condições de novo recondicionamento
    if (!incluirDescartados) q = q.neq("status", "Descartado").eq("sem_condicoes_novo_recond", false);

    const t = sanitizarTermoBusca(termo);
    if (t) {
      q = q.or(
        `numero_serie.ilike.%${t.toUpperCase()}%,numero_serie_original.ilike.%${t}%,descricao.ilike.%${t}%,patrimonio.ilike.%${t}%`,
      );
    }

    const { data, count, error } = await q;
    if (error) throw error;
    return { rows: (data ?? []) as unknown as OsrAtivo[], total: count ?? 0 };
  };
}

export async function buscarAtivo(id: string): Promise<OsrAtivo> {
  const { data, error } = await db.from("osr_ativos").select(SELECT_ATIVO).eq("id", id).single();
  if (error) throw error;
  return data as unknown as OsrAtivo;
}

/** Ativo pelo nº de série (rota da ficha aberta pelo QR Code da etiqueta). null se não existir. */
export async function buscarAtivoPorNumeroSerie(numeroSerie: string): Promise<OsrAtivo | null> {
  const ns = numeroSerie.trim().toUpperCase();
  if (!ns) return null;
  const { data, error } = await db.from("osr_ativos").select(SELECT_ATIVO).eq("numero_serie", ns).maybeSingle();
  if (error) throw error;
  return (data as unknown as OsrAtivo | null) ?? null;
}

export async function atualizarAtivo(id: string, patch: Partial<OsrAtivo>): Promise<void> {
  const { error } = await db.from("osr_ativos").update(patch).eq("id", id);
  if (error) throw error;
}

/** Indicadores de reincidência (view vw_osr_reincidencia) para uma lista de ativos. */
export async function buscarReincidencia(ativoIds: string[]): Promise<Record<string, OsrReincidencia>> {
  if (ativoIds.length === 0) return {};
  const { data, error } = await db
    .from("vw_osr_reincidencia")
    .select("ativo_id, total_osr, osr_ultimos_90d, ultima_conclusao, defeitos_distintos, recondicionamentos_concluidos")
    .in("ativo_id", ativoIds);
  if (error) throw error;
  const mapa: Record<string, OsrReincidencia> = {};
  for (const r of (data ?? []) as OsrReincidencia[]) mapa[r.ativo_id] = r;
  return mapa;
}

/** Descrição legível do ativo: produto do catálogo ou descrição livre. */
export function descricaoAtivo(a: Pick<OsrAtivo, "descricao" | "produto"> | null | undefined): string {
  return a?.produto?.nome || a?.descricao || "Ativo sem descrição";
}
