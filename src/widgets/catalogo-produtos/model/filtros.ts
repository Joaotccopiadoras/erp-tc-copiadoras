import type { DominioCatalogo, TipoDominio } from "@/entities/catalogo-dominio";
import type { CondicaoProduto, FiltrosCatalogo, TipoItem } from "@/entities/produto";

/** Estado da tela de filtros (domínios guardam o nome para mostrar no chip). */
export interface EstadoFiltros {
  tipos: TipoItem[];
  condicoes: CondicaoProduto[];
  dominios: Partial<Record<TipoDominio, DominioCatalogo>>;
  localId: string | null;
  apenasComSaldo: boolean;
  apenasNegativo: boolean;
  emRecondicionamento: boolean;
  emCompra: boolean;
  status: NonNullable<FiltrosCatalogo["status"]>;
}

export const FILTROS_INICIAIS: EstadoFiltros = {
  tipos: [],
  condicoes: [],
  dominios: {},
  localId: null,
  apenasComSaldo: false,
  apenasNegativo: false,
  emRecondicionamento: false,
  emCompra: false,
  status: "ATIVOS",
};

/** Converte o estado da tela em p_filtros de fn_log_catalogo_buscar (só o que estiver ligado). */
export function paraFiltrosRpc(e: EstadoFiltros): FiltrosCatalogo {
  const f: FiltrosCatalogo = { status: e.status };
  if (e.tipos.length) f.tipo_item = e.tipos;
  if (e.condicoes.length) f.condicao = e.condicoes;
  if (e.dominios.MARCA_FABRICANTE) f.marca_id = e.dominios.MARCA_FABRICANTE.id;
  if (e.dominios.CATEGORIA) f.categoria_id = e.dominios.CATEGORIA.id;
  if (e.dominios.FAMILIA) f.familia_id = e.dominios.FAMILIA.id;
  if (e.dominios.PERFIL) f.perfil_id = e.dominios.PERFIL.id;
  if (e.localId) f.local_id = e.localId;
  if (e.apenasComSaldo) f.apenas_com_saldo = true;
  if (e.apenasNegativo) f.apenas_negativo = true;
  if (e.emRecondicionamento) f.em_recondicionamento = true;
  if (e.emCompra) f.em_compra = true;
  return f;
}

/** Quantos filtros diferem do inicial (para o contador do botão). */
export function contarFiltrosAtivos(e: EstadoFiltros): number {
  return (
    e.tipos.length +
    e.condicoes.length +
    Object.values(e.dominios).filter(Boolean).length +
    (e.localId ? 1 : 0) +
    [e.apenasComSaldo, e.apenasNegativo, e.emRecondicionamento, e.emCompra].filter(Boolean).length +
    (e.status !== "ATIVOS" ? 1 : 0)
  );
}

/** Liga/desliga um valor numa lista (multi-seleção de tipo e condição). */
export function alternar<T>(lista: T[], valor: T): T[] {
  return lista.includes(valor) ? lista.filter((v) => v !== valor) : [...lista, valor];
}
