import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { parseDecimalBR } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { formatarNumeroPedido, salvarPedidoCompra } from "@/entities/pedido-compra";
import type { SelecaoReposicao } from "./types";

/** Quantidade aceita para o item (> 0; inteira quando a unidade é "un"). */
export function quantidadeValida(s: SelecaoReposicao) {
  const q = parseDecimalBR(s.quantidade);
  return q > 0 && ((s.unidade_medida ?? "un") !== "un" || Number.isInteger(q));
}

export function useGerarPedidoReposicao() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: ({ itens, fornecedorId }: { itens: SelecaoReposicao[]; fornecedorId: string | null }) => {
      if (itens.length === 0) throw new Error("Selecione ao menos um produto.");
      const invalido = itens.find((i) => !quantidadeValida(i));
      if (invalido) throw new Error(`Quantidade inválida para "${invalido.nome}".`);
      return salvarPedidoCompra({
        fornecedor_id: fornecedorId,
        previsao_entrega: null,
        condicao_pagamento: null,
        observacoes: "Gerada pelo Assistente de Reposição.",
        valor_frete: 0,
        itens: itens.map((i) => ({
          produto_id: i.produto_id,
          quantidade_pedida: parseDecimalBR(i.quantidade),
          custo_unitario_previsto: i.custo,
        })),
      });
    },
    onSuccess: (r, v) => {
      toast({
        title: `${formatarNumeroPedido(r.numero_pedido)} criada em rascunho`,
        description: `${v.itens.length} item(ns). Revise custos e envie ao fornecedor.`,
      });
      queryClient.invalidateQueries({ queryKey: ["pedidos-compra"] });
    },
    onError: (e) => toast({ title: "Não foi possível gerar a ordem", description: mensagemErro(e), variant: "destructive" }),
  });
}
