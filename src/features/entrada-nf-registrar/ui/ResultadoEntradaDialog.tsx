import { AlertTriangle, CheckCircle2, ShoppingCart, TrendingUp } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/shared/components/ui/dialog";
import { formatarMoeda, formatarQuantidade } from "@/shared/lib/format";
import type { ResultadoEntradaNf } from "@/entities/documento-entrada";
import { formatarNumeroPedido, infoStatusPedido } from "@/entities/pedido-compra";

interface Props {
  resultado: ResultadoEntradaNf | null;
  onFechar: () => void;
  onVerHistorico?: () => void;
}

/** Resumo após gravar: negativos regularizados, locais ainda negativos, pedido e financeiro. */
export function ResultadoEntradaDialog({ resultado: r, onFechar, onVerHistorico }: Props) {
  const regularizados = r?.itens.filter((i) => i.regularizou_negativo) ?? [];
  return (
    <Dialog open={!!r} onOpenChange={(v) => !v && onFechar()}>
      <DialogContent className="grid-cols-[minmax(0,1fr)] w-[calc(100vw-2rem)] sm:max-w-xl max-h-[90vh] overflow-y-auto overflow-x-hidden">
        {r && (
          <>
            <DialogHeader>
              <DialogTitle className="flex items-center gap-2">
                <CheckCircle2 className="w-5 h-5 text-emerald-600" /> NF {r.documento} lançada
              </DialogTitle>
              <DialogDescription>
                Entrada nº {r.sequencial}: {r.itens.length} item(ns) no local {r.local.nome}, total {formatarMoeda(r.valor_total)}.
              </DialogDescription>
            </DialogHeader>

            <div className="space-y-3 min-w-0 text-sm">
              {regularizados.length > 0 && (
                <div className="p-3 rounded-lg border border-emerald-200 bg-emerald-50 space-y-1">
                  <p className="font-semibold text-emerald-800 flex items-center gap-1">
                    <TrendingUp className="w-4 h-4" /> Saldo negativo regularizado ({regularizados.length})
                  </p>
                  {regularizados.map((i) => (
                    <p key={i.produto_id} className="text-xs text-emerald-900 truncate">
                      {i.produto}: {formatarQuantidade(i.saldo_total_anterior)} → {formatarQuantidade(i.saldo_total_atual)} · custo médio{" "}
                      {formatarMoeda(i.custo_medio)}
                    </p>
                  ))}
                </div>
              )}
              {r.locais_negativos.length > 0 && (
                <div className="p-3 rounded-lg border border-amber-200 bg-amber-50 space-y-1">
                  <p className="font-semibold text-amber-800 flex items-center gap-1">
                    <AlertTriangle className="w-4 h-4" /> Locais que continuam negativos
                  </p>
                  {r.locais_negativos.map((l) => (
                    <p key={`${l.produto_id}-${l.local}`} className="text-xs text-amber-900 truncate">
                      {l.produto} em {l.local}: {formatarQuantidade(l.saldo)}
                    </p>
                  ))}
                  <p className="text-[11px] text-amber-700">
                    A NF entrou em {r.local.nome}; transfira para o local negativo pelo Catálogo para zerá-lo.
                  </p>
                </div>
              )}
              {r.pedido && (
                <p className="flex items-center gap-2 text-slate-700">
                  <ShoppingCart className="w-4 h-4 text-indigo-600" /> {formatarNumeroPedido(r.pedido.numero_pedido)}:{" "}
                  {infoStatusPedido(r.pedido.status_anterior).rotulo} → <strong>{infoStatusPedido(r.pedido.status).rotulo}</strong>
                </p>
              )}
              <ul className="text-xs text-slate-600 space-y-0.5">
                {r.parcelas > 0 && <li>{r.parcelas} parcela(s) a pagar no Financeiro.</li>}
                {r.diferenca_financeiro !== null && r.diferenca_financeiro !== 0 && (
                  <li className="text-amber-700">
                    Parcelas diferem do total da nota em {formatarMoeda(r.diferenca_financeiro)}: confira no Financeiro.
                  </li>
                )}
                {r.codigos_gravados > 0 && <li>{r.codigos_gravados} código(s) do fornecedor gravado(s) como código alternativo.</li>}
              </ul>
            </div>

            <DialogFooter className="gap-2">
              {onVerHistorico && (
                <Button variant="outline" onClick={onVerHistorico}>
                  Ver no histórico
                </Button>
              )}
              <Button onClick={onFechar}>Nova entrada</Button>
            </DialogFooter>
          </>
        )}
      </DialogContent>
    </Dialog>
  );
}
