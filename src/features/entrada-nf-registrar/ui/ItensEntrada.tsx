import { AlertTriangle, Barcode, CheckCircle2, Link2, Search, ShoppingCart, Trash2, TrendingUp } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Checkbox } from "@/shared/components/ui/checkbox";
import { Input } from "@/shared/components/ui/input";
import { formatarMoeda, formatarQuantidade } from "@/shared/lib/format";
import { custoUnitarioItem, quantidadeItem, totalItem, type ItemEntradaForm } from "../model/formulario";

interface Props {
  itens: ItemEntradaForm[];
  numeroPedido: string | null;
  onAlterar: (uid: string, parcial: Partial<ItemEntradaForm>) => void;
  onRemover: (uid: string) => void;
  onVincular: (uid: string) => void;
  onSeries: (uid: string) => void;
}

const ROTULO_VINCULO: Record<string, string> = {
  SKU: "achado pelo SKU",
  PART_NUMBER: "achado pelo part number",
  CODIGO_ALT: "achado pelo código alternativo",
  PEDIDO: "da ordem de compra",
  MANUAL: "escolhido no catálogo",
};

/** Linhas da nota (lista da própria NF, sem paginação). */
export function ItensEntrada({ itens, numeroPedido, onAlterar, onRemover, onVincular, onSeries }: Props) {
  if (itens.length === 0) {
    return (
      <p className="p-8 text-center text-sm text-slate-400 italic border border-dashed border-slate-200 rounded-lg">
        Nenhum item. Importe o XML/PDF da nota, receba uma ordem de compra ou adicione produtos do catálogo.
      </p>
    );
  }

  return (
    <div className="space-y-2">
      {itens.map((i) => {
        const p = i.produto;
        const qtd = quantidadeItem(i);
        const custoUn = custoUnitarioItem(i);
        const negativo = !!p && p.estoque_atual < 0;
        const excedente = !!i.pedidoItem && qtd > i.pedidoItem.restante;
        const seriesOk = !!p?.rastreia_serie && i.series.length === qtd;
        return (
          <div
            key={i.uid}
            className={`rounded-xl border p-3 space-y-3 ${!p ? "border-amber-300 bg-amber-50/50" : negativo ? "border-red-200 bg-red-50/30" : "border-slate-200 bg-white"}`}
          >
            {/* Produto / vínculo */}
            <div className="flex items-start justify-between gap-2">
              <div className="min-w-0 flex-1 space-y-1">
                {p ? (
                  <>
                    <p className="font-semibold text-slate-800 text-sm truncate" title={p.nome}>
                      {p.nome}
                    </p>
                    <p className="text-[11px] text-slate-500 font-mono truncate">
                      {p.sku || "Sem SKU"} · {p.unidade_medida || "un"}
                      {i.vinculo && <span className="font-sans text-emerald-700"> · {ROTULO_VINCULO[i.vinculo]}</span>}
                    </p>
                  </>
                ) : (
                  <p className="text-sm font-semibold text-amber-800 flex items-center gap-1">
                    <AlertTriangle className="w-4 h-4 shrink-0" /> Item da nota sem produto no catálogo
                  </p>
                )}
                {(i.codigo_fornecedor || i.descricao_fornecedor) && (
                  <p className="text-[11px] text-slate-500 truncate" title={i.descricao_fornecedor}>
                    Na nota: <span className="font-mono">{i.codigo_fornecedor || "s/ código"}</span>
                    {i.descricao_fornecedor && ` · ${i.descricao_fornecedor}`}
                  </p>
                )}
                <div className="flex flex-wrap gap-1.5">
                  {i.pedidoItem && (
                    <span
                      className={`inline-flex items-center gap-1 text-[10px] font-semibold px-1.5 py-0.5 rounded border ${
                        excedente ? "bg-amber-50 text-amber-800 border-amber-200" : "bg-indigo-50 text-indigo-700 border-indigo-200"
                      }`}
                    >
                      <ShoppingCart className="w-3 h-3" /> {numeroPedido}: pendente {formatarQuantidade(i.pedidoItem.restante)}
                      {excedente && ` · acima em ${formatarQuantidade(qtd - i.pedidoItem.restante)}`}
                    </span>
                  )}
                  {negativo && p && (
                    <span className="inline-flex items-center gap-1 text-[10px] font-semibold px-1.5 py-0.5 rounded border bg-red-50 text-red-700 border-red-200">
                      <TrendingUp className="w-3 h-3" /> Saldo {formatarQuantidade(p.estoque_atual)} → {formatarQuantidade(p.estoque_atual + qtd)}
                      {p.estoque_atual + qtd >= 0 ? " (regulariza o negativo)" : " (continua negativo)"}
                    </span>
                  )}
                </div>
              </div>
              <div className="flex items-center gap-1 shrink-0">
                <Button
                  type="button"
                  variant={p ? "ghost" : "outline"}
                  size="sm"
                  onClick={() => onVincular(i.uid)}
                  className={p ? "h-8 text-xs text-slate-500" : "h-8 text-xs border-amber-300 text-amber-800 hover:bg-amber-100 bg-white"}
                >
                  {p ? <Link2 className="w-3.5 h-3.5 mr-1" /> : <Search className="w-3.5 h-3.5 mr-1" />}
                  {p ? "Trocar" : "Vincular ao catálogo"}
                </Button>
                <Button
                  type="button"
                  variant="ghost"
                  size="icon"
                  onClick={() => onRemover(i.uid)}
                  className="h-8 w-8 text-red-500 hover:text-red-700 hover:bg-red-50"
                  aria-label="Remover item"
                >
                  <Trash2 className="w-4 h-4" />
                </Button>
              </div>
            </div>

            {/* Quantidades e custos */}
            <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)_minmax(0,1fr)_minmax(0,1.2fr)_minmax(0,1fr)_minmax(0,1fr)] gap-2 items-end">
              <label className="space-y-1 min-w-0">
                <span className="text-[10px] font-bold uppercase text-slate-500">Qtd. na nota</span>
                <Input inputMode="decimal" value={i.qtdEmbalagem} onChange={(e) => onAlterar(i.uid, { qtdEmbalagem: e.target.value })} className="h-9 bg-white" />
              </label>
              <label className="space-y-1 min-w-0">
                <span className="text-[10px] font-bold uppercase text-slate-500" title="Unidades de estoque por embalagem da nota">
                  Un. / emb.
                </span>
                <Input inputMode="decimal" value={i.fator} onChange={(e) => onAlterar(i.uid, { fator: e.target.value })} className="h-9 bg-white" />
              </label>
              <div className="space-y-1 min-w-0">
                <span className="text-[10px] font-bold uppercase text-indigo-600">Entra no estoque</span>
                <p className="h-9 flex items-center font-bold text-indigo-700">
                  {formatarQuantidade(qtd)} <span className="ml-1 text-xs font-normal text-slate-500">{p?.unidade_medida || "un"}</span>
                </p>
              </div>
              <label className="space-y-1 min-w-0">
                <span className="text-[10px] font-bold uppercase text-slate-500">Preço emb. (R$)</span>
                <Input inputMode="decimal" value={i.custoEmbalagem} onChange={(e) => onAlterar(i.uid, { custoEmbalagem: e.target.value })} className="h-9 bg-white" />
              </label>
              <div className="space-y-1 min-w-0">
                <span className="text-[10px] font-bold uppercase text-indigo-600">Custo un.</span>
                <p className="h-9 flex items-center text-sm font-semibold text-indigo-700 italic">
                  {custoUn.toLocaleString("pt-BR", { style: "currency", currency: "BRL", maximumFractionDigits: 4 })}
                </p>
              </div>
              <div className="space-y-1 min-w-0">
                <span className="text-[10px] font-bold uppercase text-slate-500">Total</span>
                <p className="h-9 flex items-center text-sm font-bold text-slate-800">{formatarMoeda(totalItem(i))}</p>
              </div>
            </div>

            {/* Código do fornecedor e séries */}
            <div className="flex flex-wrap items-center justify-between gap-2">
              <div className="flex items-center gap-2 min-w-0">
                <Input
                  value={i.codigo_fornecedor}
                  onChange={(e) => onAlterar(i.uid, { codigo_fornecedor: e.target.value })}
                  placeholder="Código do fornecedor"
                  className="h-8 w-44 bg-white text-xs font-mono"
                />
                <label className={`flex items-center gap-1.5 text-xs ${i.codigo_fornecedor.trim() && p ? "text-slate-700" : "text-slate-400"}`}>
                  <Checkbox
                    checked={i.gravar_codigo}
                    disabled={!i.codigo_fornecedor.trim() || !p}
                    onCheckedChange={(v) => onAlterar(i.uid, { gravar_codigo: v === true })}
                  />
                  Gravar como código alternativo
                </label>
              </div>
              {p?.rastreia_serie && (
                <Button
                  type="button"
                  size="sm"
                  variant="outline"
                  onClick={() => onSeries(i.uid)}
                  className={`h-8 text-xs gap-1 ${seriesOk ? "border-emerald-300 text-emerald-700 bg-emerald-50" : "border-blue-300 text-blue-700 bg-blue-50"}`}
                >
                  {seriesOk ? <CheckCircle2 className="w-3.5 h-3.5" /> : <Barcode className="w-3.5 h-3.5" />}
                  Séries {i.series.length}/{formatarQuantidade(qtd)}
                </Button>
              )}
            </div>
          </div>
        );
      })}
    </div>
  );
}
