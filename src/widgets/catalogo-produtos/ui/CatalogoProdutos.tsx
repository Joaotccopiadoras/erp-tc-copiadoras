import { useMemo, useState } from "react";
import {
  ArrowRightLeft,
  ChevronLeft,
  ChevronRight,
  ClipboardCheck,
  FileText,
  Loader2,
  MoreVertical,
  Package,
  PackagePlus,
  Pencil,
  Plus,
  Search,
  SlidersHorizontal,
} from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from "@/shared/components/ui/dropdown-menu";
import { Input } from "@/shared/components/ui/input";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarMoeda } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { ExtratoProdutoDialog } from "@/entities/estoque";
import {
  buscarCatalogo,
  FabricanteTag,
  ImagemProduto,
  IndicadoresCatalogo,
  rotuloCondicao,
  rotuloTipoItem,
  SaldosCatalogo,
  type ProdutoCatalogo,
} from "@/entities/produto";
import { InventarioDialog, MovimentacaoManualDialog, TransferirEstoqueDialog } from "@/features/estoque-movimentar";
import { contarFiltrosAtivos, FILTROS_INICIAIS, paraFiltrosRpc, type EstadoFiltros } from "../model/filtros";
import { FiltrosCatalogoPainel } from "./FiltrosCatalogoPainel";

type Acao = "extrato" | "transferir" | "movimentar" | "inventario";

interface Props {
  onNovo: () => void;
  onEditar: (produto: ProdutoCatalogo) => void;
}

/**
 * Catálogo de produtos: 15 por página em fn_log_catalogo_buscar (busca trigram por
 * nome, SKU, PN, códigos alternativos, modelos compatíveis e marca), filtros
 * combinados no servidor e ações de estoque pelo motor do ledger.
 */
export function CatalogoProdutos({ onNovo, onEditar }: Props) {
  const [filtros, setFiltros] = useState<EstadoFiltros>(FILTROS_INICIAIS);
  const [mostrarFiltros, setMostrarFiltros] = useState(false);
  const [acao, setAcao] = useState<{ tipo: Acao; produto: ProdutoCatalogo } | null>(null);

  const filtrosRpc = useMemo(() => paraFiltrosRpc(filtros), [filtros]);
  const fetcher = useMemo(() => buscarCatalogo(filtrosRpc), [filtrosRpc]);
  const busca = usePaginatedSearch<ProdutoCatalogo>({ queryKey: ["produtos", "catalogo", "lista", filtrosRpc], fetcher });
  const qtdFiltros = contarFiltrosAtivos(filtros);

  const mudarFiltros = (f: EstadoFiltros) => {
    setFiltros(f);
    busca.primeiraPagina();
  };

  const abrir = (tipo: Acao, produto: ProdutoCatalogo) => setAcao({ tipo, produto });
  const produtoDe = (tipo: Acao) => (acao?.tipo === tipo ? acao.produto : null);
  const fecharAcao = () => setAcao(null);

  const menuAcoes = (p: ProdutoCatalogo) => (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <Button variant="ghost" size="sm" className="h-8 w-8 p-0" aria-label={`Ações de ${p.nome}`}>
          <MoreVertical className="w-4 h-4" />
        </Button>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end" className="w-52">
        <DropdownMenuItem onClick={() => onEditar(p)}>
          <Pencil className="w-4 h-4 mr-2" /> Editar cadastro
        </DropdownMenuItem>
        <DropdownMenuItem onClick={() => abrir("extrato", p)}>
          <FileText className="w-4 h-4 mr-2" /> Extrato e saldos
        </DropdownMenuItem>
        <DropdownMenuSeparator />
        <DropdownMenuItem onClick={() => abrir("transferir", p)} disabled={p.saldo_disponivel_total <= 0}>
          <ArrowRightLeft className="w-4 h-4 mr-2" /> Transferir entre locais
        </DropdownMenuItem>
        <DropdownMenuItem onClick={() => abrir("movimentar", p)}>
          <PackagePlus className="w-4 h-4 mr-2" /> Movimentação manual
        </DropdownMenuItem>
        <DropdownMenuItem onClick={() => abrir("inventario", p)}>
          <ClipboardCheck className="w-4 h-4 mr-2" /> Inventário
        </DropdownMenuItem>
      </DropdownMenuContent>
    </DropdownMenu>
  );

  const identificacao = (p: ProdutoCatalogo) => (
    <div className="flex items-start gap-3 min-w-0">
      <ImagemProduto url={p.thumbUrl} nome={p.nome} tamanhoClasse="w-11 h-11" />
      <div className="min-w-0">
        <p className="font-semibold text-slate-800 leading-tight line-clamp-2">
          {p.nome}
          {!p.ativo && (
            <span className="ml-2 text-[10px] font-bold uppercase text-slate-500 bg-slate-100 border border-slate-200 rounded px-1.5 py-0.5">
              Inativo
            </span>
          )}
        </p>
        <p className="text-[11px] text-slate-500 font-mono mt-0.5 truncate">
          {p.sku || "Sem SKU"}
          {p.part_number ? ` · PN ${p.part_number}` : ""}
        </p>
        <div className="flex flex-wrap items-center gap-1 mt-1">
          <FabricanteTag nome={p.marca_fabricante_nome} />
          {p.categoria_nome && <span className="text-[10px] text-slate-500">{p.categoria_nome}</span>}
          {p.familia_nome && <span className="text-[10px] text-slate-400">· {p.familia_nome}</span>}
        </div>
      </div>
    </div>
  );

  const classificacao = (p: ProdutoCatalogo) => (
    <div className="space-y-0.5 text-xs">
      <p className="font-medium text-slate-700">{rotuloTipoItem(p.tipo_item) || "—"}</p>
      {p.condicao && <p className="text-slate-500">{rotuloCondicao(p.condicao)}</p>}
      {p.perfil_nome && <p className="text-slate-400">{p.perfil_nome}</p>}
    </div>
  );

  const abaixoMinimo = (p: ProdutoCatalogo) => p.estoque_minimo > 0 && p.saldo_disponivel_total < p.estoque_minimo;

  return (
    <div className="space-y-4">
      <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
        <div>
          <h1 className="text-2xl font-black text-slate-800 flex items-center gap-2">
            <Package className="w-6 h-6 text-indigo-600" /> Catálogo de produtos
          </h1>
          <p className="text-sm text-slate-500">Saldos por local, indicadores e movimentações pelo ledger.</p>
        </div>
        <Button onClick={onNovo} className="gap-2">
          <Plus className="w-4 h-4" /> Novo produto
        </Button>
      </div>

      <div className="flex flex-col sm:flex-row gap-2">
        <div className="relative flex-1">
          <Search className="w-4 h-4 absolute left-3 top-1/2 -translate-y-1/2 text-slate-400" />
          <Input
            value={busca.termo}
            onChange={(e) => busca.setTermo(e.target.value)}
            placeholder="Nome, SKU, part number, código alternativo, modelo compatível ou fabricante"
            className="pl-9 bg-white"
          />
          {busca.carregando && <Loader2 className="w-4 h-4 animate-spin absolute right-3 top-1/2 -translate-y-1/2 text-slate-400" />}
        </div>
        <Button variant="outline" onClick={() => setMostrarFiltros((v) => !v)} className="gap-2 bg-white" aria-expanded={mostrarFiltros}>
          <SlidersHorizontal className="w-4 h-4" /> Filtros
          {qtdFiltros > 0 && <span className="ml-1 rounded-full bg-indigo-600 text-white text-[10px] font-bold px-1.5 py-0.5">{qtdFiltros}</span>}
        </Button>
      </div>

      {mostrarFiltros && <FiltrosCatalogoPainel filtros={filtros} onChange={mudarFiltros} />}

      {busca.erro ? (
        <p className="p-6 text-center text-red-700 bg-red-50 border border-red-200 rounded-xl">{mensagemErro(busca.erro)}</p>
      ) : busca.carregando && busca.rows.length === 0 ? (
        <div className="p-12 flex justify-center">
          <Loader2 className="w-6 h-6 animate-spin text-slate-400" />
        </div>
      ) : busca.rows.length === 0 ? (
        <p className="p-12 text-center text-slate-400 italic bg-white border border-slate-200 rounded-xl">
          Nenhum produto encontrado{busca.termo || qtdFiltros ? " com essa busca e filtros" : ""}.
        </p>
      ) : (
        <>
          {/* Tabela (telas médias e grandes) */}
          <div className="hidden md:block bg-white border border-slate-200 rounded-xl overflow-x-auto">
            <table className="w-full text-sm text-left">
              <thead className="bg-slate-50 text-[10px] uppercase tracking-wider text-slate-500">
                <tr>
                  <th className="p-3 font-semibold">Produto</th>
                  <th className="p-3 font-semibold">Classificação</th>
                  <th className="p-3 font-semibold">Saldo</th>
                  <th className="p-3 font-semibold text-right">Preço / custo médio</th>
                  <th className="p-3 w-12" />
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {busca.rows.map((p) => (
                  <tr key={p.id} className={`hover:bg-slate-50 align-top ${p.ativo ? "" : "opacity-70"}`}>
                    <td className="p-3 max-w-md">{identificacao(p)}</td>
                    <td className="p-3">{classificacao(p)}</td>
                    <td className="p-3 space-y-1.5 min-w-[180px]">
                      <SaldosCatalogo produto={p} />
                      {abaixoMinimo(p) && (
                        <p className="text-[10px] font-semibold text-amber-700">Abaixo do mínimo ({p.estoque_minimo})</p>
                      )}
                      <IndicadoresCatalogo produto={p} />
                    </td>
                    <td className="p-3 text-right whitespace-nowrap">
                      <p className="font-semibold text-slate-800">{formatarMoeda(p.preco_venda)}</p>
                      <p className="text-[11px] text-slate-500">custo {formatarMoeda(p.custo_medio)}</p>
                    </td>
                    <td className="p-3 text-right">{menuAcoes(p)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>

          {/* Cards (celular) */}
          <div className="md:hidden space-y-2">
            {busca.rows.map((p) => (
              <div key={p.id} className={`bg-white border border-slate-200 rounded-xl p-3 space-y-2 ${p.ativo ? "" : "opacity-70"}`}>
                <div className="flex items-start justify-between gap-2">
                  {identificacao(p)}
                  {menuAcoes(p)}
                </div>
                <div className="flex items-center justify-between gap-2">
                  {classificacao(p)}
                  <div className="text-right">
                    <p className="font-semibold text-slate-800 text-sm">{formatarMoeda(p.preco_venda)}</p>
                    <p className="text-[11px] text-slate-500">custo {formatarMoeda(p.custo_medio)}</p>
                  </div>
                </div>
                <SaldosCatalogo produto={p} compacto />
                {abaixoMinimo(p) && <p className="text-[10px] font-semibold text-amber-700">Abaixo do mínimo ({p.estoque_minimo})</p>}
                <IndicadoresCatalogo produto={p} />
              </div>
            ))}
          </div>
        </>
      )}

      <div className="flex items-center justify-between text-xs text-slate-500">
        <span>
          {busca.total} produto(s) · Página {busca.pagina + 1} de {busca.totalPaginas}
        </span>
        <div className="flex gap-2">
          <Button variant="outline" size="sm" onClick={busca.paginaAnterior} disabled={busca.pagina === 0 || busca.carregando}>
            <ChevronLeft className="w-4 h-4" /> Anterior
          </Button>
          <Button
            variant="outline"
            size="sm"
            onClick={busca.proximaPagina}
            disabled={busca.pagina + 1 >= busca.totalPaginas || busca.carregando}
          >
            Próxima <ChevronRight className="w-4 h-4" />
          </Button>
        </div>
      </div>

      <ExtratoProdutoDialog produto={produtoDe("extrato")} onFechar={fecharAcao} />
      <TransferirEstoqueDialog produto={produtoDe("transferir")} onFechar={fecharAcao} />
      <MovimentacaoManualDialog produto={produtoDe("movimentar")} onFechar={fecharAcao} />
      <InventarioDialog produto={produtoDe("inventario")} onFechar={fecharAcao} />
    </div>
  );
}
