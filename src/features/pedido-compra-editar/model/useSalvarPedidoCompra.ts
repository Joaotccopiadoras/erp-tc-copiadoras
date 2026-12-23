import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { formatarNumeroPedido, salvarPedidoCompra, type PayloadPedidoCompra } from "@/entities/pedido-compra";

export function useSalvarPedidoCompra() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: (payload: PayloadPedidoCompra) => salvarPedidoCompra(payload),
    onSuccess: (r) => {
      toast({
        title: r.criado ? `${formatarNumeroPedido(r.numero_pedido)} criada` : `${formatarNumeroPedido(r.numero_pedido)} salva`,
        description: "Ordem de compra em rascunho.",
      });
      queryClient.invalidateQueries({ queryKey: ["pedidos-compra"] });
    },
    onError: (e) => toast({ title: "Não foi possível salvar a ordem", description: mensagemErro(e), variant: "destructive" }),
  });
}
