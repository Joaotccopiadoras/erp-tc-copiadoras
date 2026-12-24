import { useQuery } from "@tanstack/react-query";
import { FileText, Loader2, Lock, ShoppingCart } from "lucide-react";
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from "@/shared/components/ui/dialog";
import { formatarData, formatarDataHora, formatarMoeda, formatarQuantidade } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { carregarItensDocumento, type DocumentoEntradaResumo } from "@/entities/documento-entrada";
import { formatarNumeroPedido } from "@/entities/pedido-compra";

interface Props {
  documento: DocumentoEntradaResumo | null;
  onFechar: () => void;
}

/** Nota lançada, somente leitura: o estoque já foi movimentado (ledger imutável). */
export function DetalheEntradaDialog({ documento: d, onFechar }: Props) {
  const itens = useQuery({
    queryKey: ["entradas", "itens", d?.id],
    queryFn: () => carregarItensDocumento(d?.id as string),
    enabled: !!d,
  });

  const valor = (rotulo: string, v: number) => (
    <div>
      <p className="text-[10px] font-bold uppercase text-slate-400">{rotulo}</p>
      <p className="text-xs font-semibold text-slate-700">{formatarMoeda(v)}</p>
    </div>
  );

  return (
    <Dialog open={!!d} onOpenChange={(v) => !v && onFechar()}>
      <DialogContent className="grid-cols-[minmax(0,1fr)] w-[calc(100vw-2rem)] sm:max-w-4xl max-h-[90vh] overflow-y-auto overflow-x-hidden">
        {d && (
          <>
            <DialogHeader>
              <DialogTitle className="flex items-center gap-2 min-w-0">
                <FileText className="w-5 h-5 text-indigo-600 shrink-0" />
                <span className="truncate">
                  {d.tipo_documento || "NF"} {d.documento} · {d.fornecedor_nome}
                </span>
              </DialogTitle>
              <DialogDescription className="flex items-center gap-1">
                <Lock className="w-3 h-3" /> Lançada em {formatarDataHora(d.data_lancamento)}. Somente leitura: correções de quantidade são feitas
                por inventário no Catálogo.
              </DialogDescription>
            </DialogHeader>

            <div className="space-y-4 min-w-0">
              <div className="grid grid-cols-2 md:grid-cols-4 gap-3 p-3 rounded-lg bg-slate-50 border border-slate-100 text-sm">
                <div>
                  <p className="text-[10px] font-bold uppercase text-slate-400">Emissão</p>
                  <p className="font-semibold text-slate-800">{formatarData(d.data_emissao)}</p>
                </div>
                <div>
                  <p className="text-[10px] font-bold uppercase text-slate-400">Local</p>
                  <p className="font-semibold text-slate-800">{d.local_nome ?? "—"}</p>
                </div>
                <div>
                  <p className="text-[10px] font-bold uppercase text-slate-400">Ordem de compra</p>
                  <p className="font-semibold text-indigo-700 flex items-center gap-1">
                    {d.numero_pedido ? (
                      <>
                        <ShoppingCart className="w-3.5 h-3.5" /> {formatarNumeroPedido(d.numero_pedido)}
                      </>
                    ) : (
                      <span className="text-slate-400 font-normal">Avulsa</span>
                    )}
                  </p>
                </div>
                <div>
                  <p className="text-[10px] font-bold uppercase text-slate-400">Total da nota</p>
                  <p className="font-black text-emerald-600">{formatarMoeda(d.valor_total)}</p>
                </div>
                {d.chave_acesso && (
                  <div className="col-span-2 md:col-span-4 min-w-0">
                    <p className="text-[10px] font-bold uppercase text-slate-400">Chave de acesso</p>
                    <p className="font-mono text-xs text-slate-700 break-all">{d.chave_acesso}</p>
                  </div>
                )}
                <div className="col-span-2 md:col-span-4 grid grid-cols-3 md:grid-cols-6 gap-2 border-t border-slate-200 pt-2">
                  {valor("Frete", d.valor_frete)}
                  {valor("ICMS", d.valor_icms)}
                  {valor("ICMS ST", d.valor_icms_st)}
                  {valor("IPI", d.valor_ipi)}
                  {valor("PIS + COFINS", d.valor_pis + d.valor_cofins)}
                  {valor("Outros", d.valor_impostos)}
                </div>
              </div>

              {itens.isLoading ? (
                <div className="p-8 flex justify-center">
                  <Loader2 className="w-6 h-6 animate-spin text-slate-400" />
                </div>
              ) : itens.error ? (
                <p className="p-4 text-sm text-red-700 bg-red-50 border border-red-200 rounded-lg">{mensagemErro(itens.error)}</p>
              ) : (
                <div className="border border-slate-200 rounded-lg overflow-x-auto">
                  {itens.data?.doLedger && (
                    <p className="px-3 py-2 text-[11px] text-slate-500 bg-slate-50 border-b border-slate-200">
                      Nota anterior ao novo recebimento: itens lidos do extrato de movimentações.
                    </p>
                  )}
                  <table className="w-full text-sm text-left">
                    <thead className="bg-slate-50 text-[10px] uppercase tracking-wider text-slate-500">
                      <tr>
                        <th className="p-2 font-semibold">Produto</th>
                        <th className="p-2 font-semibold">Na nota</th>
                        <th className="p-2 font-semibold text-right">Quantidade</th>
                        <th className="p-2 font-semibold text-right">Custo un.</th>
                        <th className="p-2 font-semibold text-right">Total</th>
                      </tr>
                    </thead>
                    <tbody className="divide-y divide-slate-100">
                      {(itens.data?.itens ?? []).map((i) => (
                        <tr key={i.id} className="align-top">
                          <td className="p-2 min-w-[180px]">
                            <p className="font-semibold text-slate-800">{i.produto_nome}</p>
                            <p className="text-[10px] font-mono text-slate-500">
                              {i.sku || "Sem SKU"}
                              {i.local_nome ? ` · ${i.local_nome}` : ""}
                            </p>
                            <div className="flex flex-wrap gap-1 mt-0.5">
                              {i.vinculado_pedido && (
                                <span className="text-[10px] px-1.5 rounded bg-indigo-50 text-indigo-700 border border-indigo-100">Item da OC</span>
                              )}
                              {i.saldo_total_anterior !== null && i.saldo_total_anterior < 0 && (
                                <span className="text-[10px] px-1.5 rounded bg-emerald-50 text-emerald-700 border border-emerald-100">
                                  Regularizou saldo {formatarQuantidade(i.saldo_total_anterior)}
                                </span>
                              )}
                            </div>
                          </td>
                          <td className="p-2 text-[11px] text-slate-500 max-w-[220px]">
                            {i.codigo_fornecedor && <p className="font-mono">{i.codigo_fornecedor}</p>}
                            {i.descricao_fornecedor && <p className="truncate" title={i.descricao_fornecedor}>{i.descricao_fornecedor}</p>}
                            {i.quantidade_embalagem !== null && i.fator_conversao !== 1 && (
                              <p>
                                {formatarQuantidade(i.quantidade_embalagem)} emb. × {formatarQuantidade(i.fator_conversao)}
                              </p>
                            )}
                          </td>
                          <td className="p-2 text-right font-bold text-indigo-700 whitespace-nowrap">
                            {formatarQuantidade(i.quantidade)} {i.unidade_medida || "un"}
                          </td>
                          <td className="p-2 text-right text-xs whitespace-nowrap">
                            {i.custo_unitario.toLocaleString("pt-BR", { style: "currency", currency: "BRL", maximumFractionDigits: 4 })}
                          </td>
                          <td className="p-2 text-right font-semibold whitespace-nowrap">{formatarMoeda(i.quantidade * i.custo_unitario)}</td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
              {d.observacoes && <p className="text-xs text-slate-600 whitespace-pre-wrap">Obs.: {d.observacoes}</p>}
            </div>
          </>
        )}
      </DialogContent>
    </Dialog>
  );
}
