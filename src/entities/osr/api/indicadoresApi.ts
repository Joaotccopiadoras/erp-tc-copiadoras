import { db } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";

/** Período dos indicadores: datas ISO (AAAA-MM-DD) no fuso de Belém, ambas inclusivas. */
export interface PeriodoIndicadores {
  inicio: string;
  fim: string;
}

export interface OsrIndResumo {
  periodo: { inicio: string; fim: string; inicio_formatado: string; fim_formatado: string };
  volume: {
    ordens_concluidas: number;
    itens_finalizados: number;
    itens_concluidos: number;
    itens_descartados: number;
    condenados_triagem: number;
    taxa_sucesso_pct: number | null;
    taxa_descarte_pct: number | null;
    itens_custo_parcial: number;
  };
  custo_real: { total: number; medio: number | null; insumos: number; mao_obra: number };
  oportunidade: { total: number; medio: number | null; observacao: string };
  perda_descarte: { total: number; insumos: number; mao_obra: number; itens: number };
  tempo: { medio_min: number | null; medio_descarte_min: number | null };
  reincidencia: { ativos_reincidentes: number; ativos_finalizados: number; taxa_pct: number | null };
}

export interface OsrIndMakeOrBuy {
  produto_id: string;
  produto_nome: string;
  sku: string | null;
  quantidade: number;
  custo_real_medio: number;
  custo_base: number | null;
  diferenca: number | null;
  diferenca_pct: number | null;
  alerta: boolean;
}

export interface OsrIndDefeito {
  defeito_id: string | null;
  defeito: string;
  codigo: string | null;
  categoria: string | null;
  ocorrencias: number;
  descartes: number;
  pct_descarte: number;
  custo_real_medio: number | null;
}

export interface OsrIndReincidencia {
  ativo_id: string;
  numero_serie: string;
  descricao: string | null;
  cliente_nome: string;
  passagens_periodo: number;
  passagens_total: number;
  ultima_entrada: string;
  dias_desde_anterior: number | null;
  defeitos: string | null;
  custo_real_total: number | null;
  descartado: boolean;
}

export interface OsrIndTecnico {
  tecnico_id: string | null;
  tecnico_nome: string;
  sigla: string | null;
  tipo_item: string;
  itens: number;
  concluidos: number;
  descartados: number;
  custo_real_medio: number | null;
  oportunidade_media: number | null;
  tempo_medio_min: number | null;
}

/** Resumo do período (cartões). Recusa (42501) sem permissão de ver custos. */
export async function buscarResumoIndicadores(periodo: PeriodoIndicadores): Promise<OsrIndResumo> {
  const { data, error } = await db.rpc("fn_osr_ind_resumo", { p_inicio: periodo.inicio, p_fim: periodo.fim });
  if (error) throw error;
  return data as OsrIndResumo;
}

/** Lista paginada no servidor (15 por página, busca no servidor) de uma função de indicador. */
function listaIndicador<T>(funcao: string, periodo: PeriodoIndicadores): BuscaPaginada<T> {
  return async ({ termo, from, to }) => {
    const { data, error } = await db.rpc(funcao, {
      p_inicio: periodo.inicio,
      p_fim: periodo.fim,
      p_termo: termo || null,
      p_offset: from,
      p_limit: to - from + 1,
    });
    if (error) throw error;
    const linhas = (data ?? []) as (T & { total_count: number })[];
    return { rows: linhas, total: Number(linhas[0]?.total_count ?? 0) };
  };
}

export const buscarMakeOrBuy = (p: PeriodoIndicadores) => listaIndicador<OsrIndMakeOrBuy>("fn_osr_ind_make_or_buy", p);
export const buscarDefeitosIndicador = (p: PeriodoIndicadores) => listaIndicador<OsrIndDefeito>("fn_osr_ind_defeitos", p);
export const buscarReincidenciasIndicador = (p: PeriodoIndicadores) =>
  listaIndicador<OsrIndReincidencia>("fn_osr_ind_reincidencias", p);
export const buscarTecnicosIndicador = (p: PeriodoIndicadores) => listaIndicador<OsrIndTecnico>("fn_osr_ind_tecnicos", p);
