import { useMemo, useState } from "react";
import { ChevronLeft, ChevronRight, Loader2, PackageSearch, Search, ShoppingCart, Truck, Wrench, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Checkbox } from "@/shared/components/ui/checkbox";
import { Input } from "@/shared/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarMoeda, formatarQuantidade, parseDecimalBR } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { FornecedorSearchModal, nomeFornecedor } from "@/entities/fornecedor";
import { FabricanteTag, ImagemProduto, TIPOS_ITEM } from "@/entities/produto";
import { buscarReposicao } from "../api/reposicaoApi";
import { quantidadeValida, useGerarPedidoReposicao } from "../model/useGerarPedidoReposicao";
import {
  MOTIVOS_REPOSICAO,
  infoMotivo,
  type FiltrosReposicao,
  type ItemReposicao,
  type MotivoReposicao,
  type SelecaoReposicao,
} from "../model/types";

interface Props {
  /** Ordem gerada (rascunho): o pai abre a ordem. */
  onGerado: (pedidoId: string) => void;
}

const TODOS = "TODOS";
const paraCampo = (v: number) => String(v).replace(".", ",");

/**
 * Assistente de Reposição: produtos com saldo negativo, abaixo do mínimo ou no
 * ponto de pedido (já descontado o que está em compra), 15 por página. A
 * seleção vale entre páginas e vira um rascunho de ordem de compra num clique.
 */
export function AssistenteReposicao({ onGerado }: Props) {
  const [filtros, setFiltros] = useState<FiltrosReposicao>({});
  const [selecao, setSelecao] = useState<Map<string, SelecaoReposicao>>(new Map());
  const [fornecedor, setFornecedor] = useState<{ id: string; nome: string } | null>(null);
  const [modalFornecedor, setModalFornecedor] = useState(false);
  const gerar = useGerarPedidoReposicao();

  const fetcher = useMemo(() => buscarReposicao(filtros), [filtros]);
  const busca = usePaginatedSearch<ItemReposicao>({ queryKey: ["reposicao", filtros], fetcher });

  const mudarFiltro = (parcial: Partial<FiltrosReposicao>) => {
    setFiltros((f) => {
      const novo = { ...f, ...parcial };
      (Object.keys(novo) as (keyof FiltrosReposicao)[]).forEach((k) => novo[k] === undefined && delete novo[k]);
      return novo;
    });
    busca.primeiraPagina();
  };

  const alternar = (p: ItemReposicao, marcado: boolean) =>
    setSelecao((atual) => {
      const novo = new Map(atual);
      if (marcado) {
        novo.set(p.produto_id, {
          produto_id: p.produto_id,
          nome: p.nome,
          sku: p.sku,
          unidade_medida: p.unidade_medida,
          quantidade: paraCampo(p.qtd_sugerida),
          custo: p.custo_sugerido,
        });
      } else novo.delete(p.produto_id);
      return novo;
    });

  const mudarQuantidade = (produtoId: string, quantidade: string) =>
    setSelecao((atual) => {
      const item = atual.get(produtoId);
      if (!item) return atual;
      return new Map(atual).set(produtoId, { ...item, quantidade });
    });

  const todosDaPagina = busca.rows.length > 0 && busca.rows.every((p) => selecao.has(p.produto_id));
  const marcarPagina = (marcado: boolean) => busca.rows.forEach((p) => alternar(p, marcado));

  const itens = [...selecao.values()];
  const totalEstimado = itens.reduce((s, i) => s + parseDecimalBR(i.quantidade) * i.custo, 0);
  const invalidos = itens.filter((i) => !quantidadeValida(i)).length;

  const gerarPedido = () =>
    gerar.mutate(
      { itens, fornecedorId: fornecedor?.id ?? null },
      {
        onSuccess: (r) => {
          setSelecao(new Map());
          onGerado(r.id);
        },
      },
    );

  const indicadores = (p: ItemReposicao) => (
    <div className="grid grid-cols-2 sm:grid-cols-4 gap-x-3 gap-y-1 text-[11px]">
      <span className="text-slate-500">
        Saldo{" "}
        <strong className={p.saldo_disponivel_total < 0 ? "text-red-600" : "text-slate-800"}>
          {formatarQuantidade(p.saldo_disponivel_total)}
        </strong>
      </span>
      <span className="text-slate-500">
        Em compra <strong className="text-blue-700">{formatarQuantidade(p.qtd_em_compra)}</strong>
      </span>
      <span className="text-slate-500 inline-flex items-center gap-1" title="Carcaças em recondicionamento (OSR) que viram este produto">
        <Wrench className="w-3 h-3" /> Recond. <strong className="text-purple-700">{p.qtd_em_recondicionamento}</strong>
      </span>
      <span className="text-slate-500">
        Mín. <strong className="text-slate-700">{formatarQuantidade(p.estoque_minimo)}</strong>
        {p.ponto_pedido > 0 && <> · PP <strong className="text-slate-700">{formatarQuantidade(p.ponto_pedido)}</strong></>}
      </span>
    </div>
  );

  const campoQuantidade = (p: ItemReposicao) => {
    const s = selecao.get(p.produto_id);
    return (
      <div className="w-28 space-y-0.5">
        <Input
          inputMode="decimal"
          value={s?.quantidade ?? paraCampo(p.qtd_sugerida)}
          disabled={!s}
          onChange={(e) => mudarQuantidade(p.produto_id, e.target.value)}
          className={`h-8 bg-white text-right ${s && !quantidadeValida(s) ? "border-red-400" : ""}`}
          aria-label={`Quantidade de ${p.nome}`}
        />
        <p className="text-[10px] text-slate-400 text-right">sugerido {formatarQuantidade(p.qtd_sugerida)}</p>
      </div>
    );
  };

  return (
    <div className="space-y-4">
      <div>
        <h2 className="text-lg font-black text-slate-800 flex items-center gap-2">
          <PackageSearch className="w-5 h-5 text-indigo-600" /> Assistente de Reposição
        </h2>
        <p className="text-sm text-slate-500">
          Saldo projetado = saldo atual + em compra. Recondicionamento é informativo (não entra na conta).
        </p>
      </div>

      <div className="flex flex-col md:flex-row gap-2">
        <div className="relative flex-1">
          <Search className="w-4 h-4 absolute left-3 top-1/2 -translate-y-1/2 text-slate-400" />
          <Input
            value={busca.termo}
            onChange={(e) => busca.setTermo(e.target.value)}
            placeholder="Nome, SKU ou part number"
            className="pl-9 bg-white"
          />
          {busca.carregando && <Loader2 className="w-4 h-4 animate-spin absolute right-3 top-1/2 -translate-y-1/2 text-slate-400" />}
        </div>
        <Select value={filtros.motivo ?? TODOS} onValueChange={(v) => mudarFiltro({ motivo: v === TODOS ? undefined : (v as MotivoReposicao) })}>
          <SelectTrigger className="bg-white md:w-52 min-w-0 [&>span]:truncate">
            <SelectValue />
          </SelectTrigger>
          <SelectContent>
            <SelectItem value={TODOS}>Todos os motivos</SelectItem>
            {MOTIVOS_REPOSICAO.map((m) => (
              <SelectItem key={m.valor} value={m.valor}>
                {m.rotulo}
              </SelectItem>
            ))}
          </SelectContent>
        </Select>
        <Select value={filtros.tipo_item ?? TODOS} onValueChange={(v) => mudarFiltro({ tipo_item: v === TODOS ? undefined : v })}>
          <SelectTrigger className="bg-white md:w-44 min-w-0 [&>span]:truncate">
            <SelectValue />
          </SelectTrigger>
          <SelectContent>
            <SelectItem value={TODOS}>Todos os tipos</SelectItem>
            {TIPOS_ITEM.map((t) => (
              <SelectItem key={t.valor} value={t.valor}>
                {t.rotulo}
              </SelectItem>
            ))}
          </SelectContent>
        </Select>
      </div>

      {busca.erro ? (
        <p className="p-6 text-center text-red-700 bg-red-50 border border-red-200 rounded-xl">{mensagemErro(busca.erro)}</p>
      ) : busca.carregando && busca.rows.length === 0 ? (
        <div className="p-12 flex justify-center">
          <Loader2 className="w-6 h-6 animate-spin text-slate-400" />
        </div>
      ) : busca.rows.length === 0 ? (
        <p className="p-12 text-center text-slate-400 italic bg-white border border-slate-200 rounded-xl">
          Nada a repor{busca.termo || Object.keys(filtros).length ? " com essa busca e filtros" : ""}: saldos e pedidos em andamento cobrem os mínimos.
        </p>
      ) : (
        <div className="bg-white border border-slate-200 rounded-xl divide-y divide-slate-100">
          <label className="flex items-center gap-3 px-3 py-2 bg-slate-50 text-[11px] font-bold uppercase text-slate-500 rounded-t-xl">
            <Checkbox checked={todosDaPagina} onCheckedChange={(v) => marcarPagina(v === true)} aria-label="Selecionar a página" />
            Selecionar todos desta página
          </label>
          {busca.rows.map((p) => {
            const m = infoMotivo(p.motivo);
            const marcado = selecao.has(p.produto_id);
            return (
              <div key={p.produto_id} className={`p-3 flex flex-col sm:flex-row gap-3 ${marcado ? "bg-indigo-50/40" : ""}`}>
                <div className="flex items-start gap-3 flex-1 min-w-0">
                  <Checkbox
                    checked={marcado}
                    onCheckedChange={(v) => alternar(p, v === true)}
                    className="mt-1"
                    aria-label={`Selecionar ${p.nome}`}
                  />
                  <ImagemProduto url={p.thumbUrl} nome={p.nome} tamanhoClasse="w-11 h-11" />
                  <div className="min-w-0 flex-1 space-y-1">
                    <div className="flex flex-wrap items-center gap-2">
                      <p className="font-semibold text-slate-800 text-sm leading-tight truncate max-w-full" title={p.nome}>
                        {p.nome}
                      </p>
                      <span className={`text-[10px] font-bold uppercase px-1.5 py-0.5 rounded border ${m.classe}`}>{m.rotulo}</span>
                    </div>
                    <p className="text-[11px] text-slate-500 font-mono truncate">
                      {p.sku || "Sem SKU"}
                      {p.part_number ? ` · PN ${p.part_number}` : ""} · {p.unidade_medida || "un"}
                    </p>
                    <FabricanteTag nome={p.marca_fabricante_nome} />
                    {indicadores(p)}
                  </div>
                </div>
                <div className="flex items-start justify-between sm:justify-end gap-3 pl-8 sm:pl-0">
                  <div className="text-right text-[11px] text-slate-500 pt-1">
                    custo ref.
                    <p className="text-sm font-semibold text-slate-800">{formatarMoeda(p.custo_sugerido)}</p>
                  </div>
                  {campoQuantidade(p)}
                </div>
              </div>
            );
          })}
        </div>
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

      {itens.length > 0 && (
        <div className="sticky bottom-3 z-10 bg-white border border-indigo-200 shadow-lg rounded-xl p-3 flex flex-col lg:flex-row lg:items-center gap-3">
          <div className="flex-1 min-w-0 text-sm text-slate-700">
            <strong>{itens.length}</strong> produto(s) selecionado(s) · estimado <strong>{formatarMoeda(totalEstimado)}</strong>
            {invalidos > 0 && <span className="ml-2 text-red-600 text-xs">({invalidos} com quantidade inválida)</span>}
            <Button variant="link" size="sm" onClick={() => setSelecao(new Map())} className="h-auto p-0 ml-2 text-xs">
              Limpar seleção
            </Button>
          </div>
          <div className="flex flex-col sm:flex-row gap-2 min-w-0">
            <div className="flex gap-1 min-w-0">
              <Button variant="outline" onClick={() => setModalFornecedor(true)} className="gap-2 bg-white min-w-0 max-w-[260px] justify-start font-normal">
                <Truck className="w-4 h-4 shrink-0 text-indigo-500" />
                <span className="truncate">{fornecedor?.nome ?? "Fornecedor (opcional)"}</span>
              </Button>
              {fornecedor && (
                <Button variant="ghost" size="icon" onClick={() => setFornecedor(null)} aria-label="Remover fornecedor">
                  <X className="w-4 h-4" />
                </Button>
              )}
            </div>
            <Button onClick={gerarPedido} disabled={gerar.isPending || invalidos > 0} className="gap-2">
              {gerar.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <ShoppingCart className="w-4 h-4" />}
              Gerar ordem em rascunho
            </Button>
          </div>
        </div>
      )}

      <FornecedorSearchModal
        isOpen={modalFornecedor}
        onClose={() => setModalFornecedor(false)}
        onSelect={(f) => setFornecedor({ id: f.id, nome: nomeFornecedor(f) })}
      />
    </div>
  );
}
