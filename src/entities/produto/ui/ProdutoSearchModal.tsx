import { useMemo } from "react";
import { AlertTriangle, Package } from "lucide-react";
import { PaginatedSearchModal } from "@/shared/components/ui/PaginatedSearchModal";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { buscarCatalogo } from "../api/catalogoApi";
import type { FiltrosCatalogo, ProdutoCatalogo, TipoItem } from "../model/catalogo";
import { rotuloCondicao } from "../model/condicao";
import { ImagemProduto } from "./ImagemProduto";
import { FabricanteTag, IndicadoresCatalogo, SaldosCatalogo } from "./SaldosCatalogo";

interface Props {
  isOpen: boolean;
  onClose: () => void;
  onSelect: (produto: ProdutoCatalogo) => void;
  titulo?: string;
  /** Restringe o tipo do item (ex.: INSUMO e PECA na bancada). */
  tipoItem?: TipoItem | TipoItem[];
  /** Só produtos com saldo positivo (o item sem saldo nem aparece). */
  apenasComSaldo?: boolean;
  /**
   * Destaca o item sem saldo suficiente (aviso visual) sem impedir a escolha,
   * ex.: venda e OST, que podem deixar saldo negativo controlado.
   */
  avisoSemSaldo?: boolean;
  /** Filtros extras do catálogo (marca, categoria, local...). */
  filtros?: FiltrosCatalogo;
}

/**
 * Busca de produto do catálogo, 15 por página no servidor (fn_log_catalogo_buscar):
 * acha também por código alternativo, modelo compatível, marca e nota de
 * identificação técnica. Mostra miniatura, saldo por local (negativo em
 * vermelho), em recondicionamento, em compra e média das avaliações.
 */
export function ProdutoSearchModal({
  isOpen,
  onClose,
  onSelect,
  titulo = "Selecionar produto do catálogo",
  tipoItem,
  apenasComSaldo = false,
  avisoSemSaldo = false,
  filtros,
}: Props) {
  const filtrosEfetivos = useMemo<FiltrosCatalogo>(
    () => ({ ...filtros, ...(tipoItem ? { tipo_item: tipoItem } : {}), ...(apenasComSaldo ? { apenas_com_saldo: true } : {}) }),
    [filtros, tipoItem, apenasComSaldo],
  );
  const fetcher = useMemo(() => buscarCatalogo(filtrosEfetivos), [filtrosEfetivos]);

  const busca = usePaginatedSearch<ProdutoCatalogo>({
    queryKey: ["produtos", "catalogo", "modal", filtrosEfetivos],
    fetcher,
    enabled: isOpen,
  });

  const fechar = () => {
    busca.limpar();
    onClose();
  };

  return (
    <PaginatedSearchModal
      isOpen={isOpen}
      onClose={fechar}
      title={titulo}
      placeholder="Nome, SKU, part number, código alternativo, modelo da impressora, marca..."
      icon={<Package className="w-5 h-5" />}
      busca={busca}
      getKey={(p) => p.id}
      vazio="Nenhum produto encontrado. Tente o código alternativo, o modelo da impressora ou parte do nome."
      renderItem={(p) => {
        const semSaldo = avisoSemSaldo && p.saldo_disponivel_total <= 0;
        return (
          <button
            type="button"
            onClick={() => {
              onSelect(p);
              fechar();
            }}
            className={`w-full text-left flex gap-3 p-3 rounded-xl border bg-white transition-colors hover:border-emerald-300 hover:bg-emerald-50/40 focus:outline-none focus:ring-2 focus:ring-emerald-300 ${
              semSaldo ? "border-amber-200" : "border-slate-200"
            }`}
          >
            <ImagemProduto url={p.thumbUrl} nome={p.nome} />
            <div className="min-w-0 flex-1 space-y-1">
              <div className="flex items-start justify-between gap-2">
                <p className="font-semibold text-slate-800 text-sm leading-tight truncate" title={p.nome}>
                  {p.nome}
                </p>
                {p.condicao && (
                  <span className="shrink-0 text-[10px] font-bold uppercase px-1.5 py-0.5 rounded bg-indigo-50 text-indigo-700 border border-indigo-100">
                    {rotuloCondicao(p.condicao)}
                  </span>
                )}
              </div>
              <div className="flex flex-wrap items-center gap-x-3 gap-y-0.5 text-[11px] text-slate-500">
                <span className="font-mono">{p.sku || "S/ SKU"}</span>
                {p.part_number && <span className="font-mono">PN {p.part_number}</span>}
                <FabricanteTag nome={p.marca_fabricante_nome} />
                {p.categoria_nome && <span className="uppercase">{p.categoria_nome}</span>}
              </div>
              <SaldosCatalogo produto={p} />
              <IndicadoresCatalogo produto={p} />
              {semSaldo && (
                <p className="flex items-center gap-1 text-[11px] text-amber-700">
                  <AlertTriangle className="w-3 h-3" />
                  {p.saldo_disponivel_total < 0 ? "Saldo já negativo" : "Sem saldo"}: a baixa deixará o estoque negativo até a NF de entrada.
                </p>
              )}
            </div>
          </button>
        );
      }}
    />
  );
}
