import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import {
  executarAcaoPedidoCompra,
  formatarNumeroPedido,
  infoStatusPedido,
  type AcaoPedidoCompra,
} from "@/entities/pedido-compra";

const TITULO_ERRO: Record<AcaoPedidoCompra, string> = {
  ENVIAR: "Não foi possível enviar a ordem",
  VOLTAR_RASCUNHO: "Não foi possível voltar para rascunho",
  CANCELAR: "Não foi possível cancelar a ordem",
  ENCERRAR: "Não foi possível encerrar a ordem",
};

export function useAcaoPedidoCompra() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: ({ pedidoId, acao, motivo }: { pedidoId: string; acao: AcaoPedidoCompra; motivo?: string }) =>
      executarAcaoPedidoCompra(pedidoId, acao, motivo),
    onSuccess: (r) => {
      toast({
        title: `${formatarNumeroPedido(r.numero_pedido)}: ${infoStatusPedido(r.status).rotulo}`,
        description:
          r.status === "ENVIADO"
            ? "Os itens passam a contar como “em compra” no catálogo."
            : r.status === "CANCELADO" || r.status === "CONCLUIDO"
              ? "O saldo a receber deixou de contar como “em compra”."
              : undefined,
      });
      queryClient.invalidateQueries({ queryKey: ["pedidos-compra"] });
      // em compra (catálogo e reposição)
      queryClient.invalidateQueries({ queryKey: ["produtos"] });
      queryClient.invalidateQueries({ queryKey: ["reposicao"] });
    },
    onError: (e, v) => toast({ title: TITULO_ERRO[v.acao], description: mensagemErro(e), variant: "destructive" }),
  });
}
