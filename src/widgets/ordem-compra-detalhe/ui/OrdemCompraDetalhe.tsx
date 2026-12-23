import { useState, type ReactNode } from "react";
import { useQuery } from "@tanstack/react-query";
import { ArrowLeft, Loader2 } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { formatarData, formatarDataHora, formatarMoeda, formatarQuantidade } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import {
  ProgressoRecebimento,
  StatusPedidoBadge,
  carregarPedidoCompra,
  formatarNumeroPedido,
  type PedidoCompraDetalhe,
} from "@/entities/pedido-compra";
import { AcoesPedidoCompra } from "@/features/pedido-compra-acoes";
import { PedidoCompraForm } from "@/features/pedido-compra-editar";

interface Props {
  /** null = nova ordem */
  pedidoId: string | null;
  onVoltar: () => void;
  onCriado: (pedidoId: string) => void;
  onReceberNf: (pedidoId: string) => void;
}

function Leitura({ pedido }: { pedido: PedidoCompraDetalhe }) {
  const campo = (rotulo: string, valor: ReactNode) => (
    <div className="min-w-0">
      <p className="text-[10px] font-bold uppercase text-slate-500">{rotulo}</p>
      <div className="text-sm text-slate-800 break-words">{valor || <span className="text-slate-400">—</span>}</div>
    </div>
  );
  const totalItens = pedido.itens.reduce((s, i) => s + i.total_item, 0);
  return (
    <div className="space-y-4">
      <section className="bg-white border border-slate-200 rounded-xl p-4 grid grid-cols-2 lg:grid-cols-4 gap-4">
        {campo("Fornecedor", pedido.fornecedor_nome)}
        {campo("Data do pedido", formatarData(pedido.data_pedido))}
        {campo("Previsão de entrega", pedido.previsao_entrega ? formatarData(pedido.previsao_entrega) : null)}
        {campo("Condição de pagamento", pedido.condicao_pagamento)}
        {campo("Enviado em", pedido.enviado_em ? formatarDataHora(pedido.enviado_em) : null)}
        {pedido.status === "CONCLUIDO" && campo("Concluído em", formatarDataHora(pedido.concluido_em))}
        {pedido.status === "CANCELADO" && campo("Cancelado em", formatarDataHora(pedido.cancelado_em))}
        {pedido.motivo_cancelamento && campo(pedido.status === "CANCELADO" ? "Motivo do cancelamento" : "Motivo do encerramento", pedido.motivo_cancelamento)}
        {pedido.observacoes && <div className="col-span-2 lg:col-span-4">{campo("Observações", pedido.observacoes)}</div>}
      </section>

      <section className="bg-white border border-slate-200 rounded-xl overflow-hidden">
        <h2 className="text-sm font-bold text-slate-700 p-4 pb-2">Itens ({pedido.itens.length})</h2>
        <div className="hidden md:block overflow-x-auto">
          <table className="w-full text-sm text-left">
            <thead className="bg-slate-50 text-[10px] uppercase tracking-wider text-slate-500">
              <tr>
                <th className="p-3 font-semibold">Produto</th>
                <th className="p-3 font-semibold">Recebido / pedido</th>
                <th className="p-3 font-semibold text-right">Custo previsto</th>
                <th className="p-3 font-semibold text-right">Total</th>
                <th className="p-3 font-semibold">Previsão</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100">
              {pedido.itens.map((i) => (
                <tr key={i.id} className="align-top">
                  <td className="p-3 max-w-md">
                    <p className="font-semibold text-slate-800 truncate" title={i.produto_nome ?? ""}>{i.produto_nome}</p>
                    <p className="text-[11px] text-slate-500 font-mono">
                      {i.sku || "Sem SKU"} · {i.unidade_medida || "un"}
                    </p>
                    {i.observacao && <p className="text-[11px] text-slate-500 italic">{i.observacao}</p>}
                  </td>
                  <td className="p-3">
                    <ProgressoRecebimento recebido={i.quantidade_recebida} pedido={i.quantidade_pedida} />
                  </td>
                  <td className="p-3 text-right whitespace-nowrap">{formatarMoeda(i.custo_unitario_previsto)}</td>
                  <td className="p-3 text-right whitespace-nowrap font-semibold">{formatarMoeda(i.total_item)}</td>
                  <td className="p-3 text-xs whitespace-nowrap">{i.previsao_entrega ? formatarData(i.previsao_entrega) : "—"}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        <div className="md:hidden divide-y divide-slate-100">
          {pedido.itens.map((i) => (
            <div key={i.id} className="p-3 space-y-1">
              <p className="font-semibold text-slate-800 text-sm truncate">{i.produto_nome}</p>
              <p className="text-[11px] text-slate-500 font-mono">
                {i.sku || "Sem SKU"} · {formatarQuantidade(i.quantidade_pedida)} {i.unidade_medida || "un"} × {formatarMoeda(i.custo_unitario_previsto)}
              </p>
              <div className="flex items-end justify-between">
                <ProgressoRecebimento recebido={i.quantidade_recebida} pedido={i.quantidade_pedida} />
                <p className="font-semibold text-sm">{formatarMoeda(i.total_item)}</p>
              </div>
            </div>
          ))}
        </div>
        <div className="border-t border-slate-200 p-4 text-sm text-slate-600 flex flex-wrap justify-end gap-x-6 gap-y-1">
          <span>Itens: {formatarMoeda(totalItens)}</span>
          <span>Frete: {formatarMoeda(pedido.valor_frete)}</span>
          <span>
            Total previsto: <strong className="text-slate-900">{formatarMoeda(pedido.valor_total)}</strong>
          </span>
        </div>
      </section>
    </div>
  );
}

/** Ordem de compra: rascunho editável; demais status em leitura com as ações do fluxo. */
export function OrdemCompraDetalhe({ pedidoId, onVoltar, onCriado, onReceberNf }: Props) {
  const [alterado, setAlterado] = useState(false);
  // Só recria o formulário depois de salvar (refetch não apaga edições em andamento)
  const [versao, setVersao] = useState(0);
  const consulta = useQuery({
    queryKey: ["pedidos-compra", "detalhe", pedidoId],
    queryFn: () => carregarPedidoCompra(pedidoId as string),
    enabled: !!pedidoId,
  });
  const pedido = consulta.data ?? null;

  const cabecalho = (
    <div className="flex flex-col md:flex-row md:items-center justify-between gap-3">
      <div className="flex items-center gap-3 min-w-0">
        <Button variant="ghost" size="icon" onClick={onVoltar} aria-label="Voltar para a lista">
          <ArrowLeft className="w-5 h-5" />
        </Button>
        <div className="min-w-0">
          <h2 className="text-lg font-black text-slate-800 flex flex-wrap items-center gap-2">
            {pedido ? formatarNumeroPedido(pedido.numero_pedido) : "Nova ordem de compra"}
            {pedido && <StatusPedidoBadge status={pedido.status} />}
          </h2>
          {pedido && (
            <p className="text-xs text-slate-500">
              Criada em {formatarDataHora(pedido.criado_em)}
              {pedido.status === "RASCUNHO" && " · rascunho: edite, salve e envie ao fornecedor"}
            </p>
          )}
        </div>
      </div>
      {pedido && <AcoesPedidoCompra pedido={pedido} alteracoesPendentes={alterado} onReceberNf={onReceberNf} />}
    </div>
  );

  if (pedidoId && consulta.isLoading) {
    return (
      <div className="space-y-4">
        {cabecalho}
        <div className="p-12 flex justify-center">
          <Loader2 className="w-6 h-6 animate-spin text-slate-400" />
        </div>
      </div>
    );
  }
  if (pedidoId && consulta.error) {
    return (
      <div className="space-y-4">
        {cabecalho}
        <p className="p-6 text-center text-red-700 bg-red-50 border border-red-200 rounded-xl">{mensagemErro(consulta.error)}</p>
      </div>
    );
  }

  return (
    <div className="space-y-4">
      {cabecalho}
      {!pedido || pedido.status === "RASCUNHO" ? (
        <PedidoCompraForm
          key={`${pedido?.id ?? "nova"}-${versao}`}
          pedido={pedido}
          onAlterado={setAlterado}
          onSalvo={(id, criado) => {
            setAlterado(false);
            if (criado) onCriado(id);
            else void consulta.refetch().then(() => setVersao((v) => v + 1));
          }}
        />
      ) : (
        <Leitura pedido={pedido} />
      )}
    </div>
  );
}
